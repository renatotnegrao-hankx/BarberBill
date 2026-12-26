// BarberBills — WhatsApp de cada barbearia + atendente inteligente (plano Premium).
//
// Como funciona:
// 1) A barbearia conecta o PRÓPRIO número pelo "Cadastro incorporado" da Meta (Embedded Signup):
//    Empresa › WhatsApp › Conectar → página whatsapp.html do site → janela oficial da Meta.
//    O servidor troca o código por um token da barbearia (guardado criptografado em
//    barbearias/{bid}/privado/whatsapp — o app nunca lê), inscreve o app na conta de WhatsApp
//    dela e registra o número. As mensagens são cobradas pela Meta no cartão da barbearia.
// 2) O cliente manda mensagem → a Meta chama o webhook (whatsappWebhook) → a conversa aparece
//    no "Atendimento" do app (chats/wa_<número>).
// 3) Atendente inteligente ligado (Premium ou teste grátis): a IA responde com os dados reais da
//    barbearia e agenda, cancela ou consulta horários/pacotes pelas mesmas regras do app
//    (travas de horário, aceite do barbeiro ou aceite automático).
//    A IA continua respondendo mesmo depois de pedirem uma pessoa ou de a barbearia responder.
// 4) A barbearia responde pelo Atendimento do app → o servidor envia pelo WhatsApp.
// 5) Barbeiro aceita/recusa um horário marcado pelo WhatsApp → o cliente recebe o aviso no WhatsApp.
const { onCall, onRequest, HttpsError } = require('firebase-functions/v2/https');
const { onDocumentCreated, onDocumentUpdated } = require('firebase-functions/v2/firestore');
const { defineSecret } = require('firebase-functions/params');
const { logger } = require('firebase-functions');
const admin = require('firebase-admin');
const crypto = require('crypto');
const { escolherNumero, textoDaMensagem, contatosDaAgenda, conversasDoHistorico } = require('./whatsapp_coexistencia');

if (!admin.apps.length) admin.initializeApp();
const db = admin.firestore();
const FieldValue = admin.firestore.FieldValue;
const Timestamp = admin.firestore.Timestamp;

const WA_APP_SECRET = defineSecret('WA_APP_SECRET'); // "Chave secreta do app" (Meta › Configurações do app › Básico)
const WA_VERIFY_TOKEN = defineSecret('WA_VERIFY_TOKEN'); // senha combinada com a Meta na configuração do webhook
const WA_TOKEN_KEY = defineSecret('WA_TOKEN_KEY'); // 64 hex: criptografia dos tokens das barbearias
const ANTHROPIC_API_KEY = defineSecret('ANTHROPIC_API_KEY'); // chave da IA do atendente
const SEGREDOS = [WA_APP_SECRET, WA_VERIFY_TOKEN, WA_TOKEN_KEY, ANTHROPIC_API_KEY];

const { onSchedule } = require('firebase-functions/v2/scheduler');
const { ESPERA_MS, MSG_ENCERRAMENTO, MSG_RETORNO, deveEncerrar, deveVoltarIA } = require('./whatsapp_inatividade');
const { contaDoTelefone } = require('./whatsapp_conta');
const REGIAO = 'southamerica-east1';
const APP_ID = '1445206400676920'; // app "BarberBills" da Kidsbill Tecnologia Ltda na Meta
const GRAPH = 'https://graph.facebook.com/v23.0';
const SITE = 'https://www.barberbills.com.br';
const MODELO_IA = 'claude-haiku-5-5';
const PAUSA_HUMANO_MS = 12 * 3600 * 1000;
const FUSO_MIN = -180; // Brasília (sem horário de verão desde 2019)
const configurado = (s) => { try { const v = s.value().trim(); return !!v && v !== '-'; } catch (_) { return false; } };

// ---------- criptografia dos tokens (AES-256-GCM) ----------
function chave() {
  const k = Buffer.from(WA_TOKEN_KEY.value().trim(), 'hex');
  if (k.length !== 32) throw new Error('WA_TOKEN_KEY inválida (precisa de 64 caracteres hex)');
  return k;
}
function cifrar(texto) {
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv('aes-256-gcm', chave(), iv);
  const dados = Buffer.concat([c.update(String(texto), 'utf8'), c.final()]);
  return [iv, c.getAuthTag(), dados].map((b) => b.toString('base64')).join('.');
}
function decifrar(pacote) {
  const [iv, tag, dados] = String(pacote).split('.').map((s) => Buffer.from(s, 'base64'));
  const d = crypto.createDecipheriv('aes-256-gcm', chave(), iv);
  d.setAuthTag(tag);
  return Buffer.concat([d.update(dados), d.final()]).toString('utf8');
}

const refPrivado = (bid) => db.doc(`barbearias/${bid}/privado/whatsapp`);
const col = (bid, nome) => db.collection(`barbearias/${bid}/${nome}`);

async function graph(caminho, { token, metodo = 'GET', corpo } = {}) {
  const headers = { Authorization: `Bearer ${token}` };
  if (corpo) headers['Content-Type'] = 'application/json';
  const r = await fetch(GRAPH + caminho, { method: metodo, headers, body: corpo ? JSON.stringify(corpo) : undefined });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) {
    const e = new Error(`Meta ${r.status} em ${caminho}: ${j.error?.message || 'erro'}`);
    e.status = r.status;
    throw e;
  }
  return j;
}

async function exigirDono(uid, bid) {
  const b = await db.doc(`barbearias/${bid}`).get();
  if (!b.exists || b.data().donoUid !== uid) throw new HttpsError('permission-denied', 'Só o dono da barbearia pode fazer isso.');
  return b.data();
}

/** Premium + WhatsApp (ou teste grátis em andamento): o atendente inteligente pode responder.
 *  O administrador do sistema pode forçar: iaAdmin 'liberada' (cortesia em qualquer plano) ou 'desligada'. */
function temAtendente(b) {
  const agora = Date.now();
  if (b.iaAdmin === 'desligada') return false;
  const pago = b.assinaturaAte && b.assinaturaAte.toMillis() > agora;
  const teste = !!(b.trialAte && b.trialAte.toMillis() > agora);
  if (b.iaAdmin === 'liberada') return pago || teste;
  if (pago) return b.assinaturaPlano === 'premium_wa';
  return teste;
}

const LIMITE_RESPOSTAS_IA = 3000; // por barbearia, por mês (mesmo valor do app: limiteRespostasIA)
function mesAtual() {
  const d = new Date(Date.now() + FUSO_MIN * 60000);
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
}
/** Reserva uma resposta no limite do mês. false = limite atingido. */
async function reservarResposta(bid) {
  const ref = db.doc(`barbearias/${bid}`);
  return db.runTransaction(async (t) => {
    const b = (await t.get(ref)).data() || {};
    const mes = mesAtual();
    const n = b.iaUso && b.iaUso.mes === mes ? Number(b.iaUso.n) || 0 : 0;
    if (n >= LIMITE_RESPOSTAS_IA) return false;
    t.update(ref, { iaUso: { mes, n: n + 1 } });
    return true;
  });
}

// ---------- horários (Brasília) ----------
const local = (ms) => new Date(ms + FUSO_MIN * 60000); // ler com getUTC*
const deLocal = (a, m, d, h = 0, mi = 0) => Date.UTC(a, m - 1, d, h, mi) - FUSO_MIN * 60000;
const diaSemana = (ms) => { const w = local(ms).getUTCDay(); return w === 0 ? 7 : w; }; // 1 = segunda ... 7 = domingo
const hhmm = (s) => { const [h, m] = String(s || '0:0').split(':').map(Number); return (h || 0) * 60 + (m || 0); };
const pad = (n) => String(n).padStart(2, '0');
const fmtHora = (ms) => { const d = local(ms); return `${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}`; };
const fmtData = (ms) => { const d = local(ms); return `${pad(d.getUTCDate())}/${pad(d.getUTCMonth() + 1)}/${d.getUTCFullYear()}`; };
const SEMANA = ['', 'segunda', 'terça', 'quarta', 'quinta', 'sexta', 'sábado', 'domingo'];
const fmtQuando = (ms) => `${SEMANA[diaSemana(ms)]}, ${fmtData(ms)} às ${fmtHora(ms)}`;

/** Mesma regra do app (lib/core/agenda_service.dart › periodosDoDia). */
function periodosDoDia(prof, b, weekday) {
  const j = prof?.jornada;
  if (j && typeof j === 'object') {
    const lista = j[String(weekday)];
    if (!Array.isArray(lista)) return [];
    return lista.filter((p) => p && typeof p === 'object').map((p) => [hhmm(p.ini), hhmm(p.fim)]);
  }
  const dias = Array.isArray(b.dias) ? b.dias : [2, 3, 4, 5, 6];
  if (!dias.includes(weekday)) return [];
  return [[hhmm(b.abre || '09:00'), hhmm(b.fecha || '19:00')]];
}

const MINUTOS_TRAVA = 5;
function travasDe(profId, iniMs, fimMs) {
  const passo = MINUTOS_TRAVA * 60000;
  const a = Math.floor(iniMs / passo);
  const z = Math.floor((fimMs - 1) / passo);
  const r = [];
  for (let i = a; i <= z; i++) r.push(`${profId}_${i}`);
  return r;
}

async function horariosLivres(bid, b, prof, profId, diaMs, duracao) {
  const periodos = periodosDoDia(prof, b, diaSemana(diaMs));
  if (!periodos.length) return [];
  const d = local(diaMs);
  const ini = deLocal(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate());
  const fim = ini + 24 * 3600000;
  const snap = await col(bid, 'ocupados').where('inicio', '>=', Timestamp.fromMillis(ini)).where('inicio', '<', Timestamp.fromMillis(fim)).get();
  const ocup = snap.docs.filter((o) => o.data().profissionalId === profId).map((o) => [o.data().inicio.toMillis(), o.data().fim.toMillis()]);
  const passo = Number(b.intervalo) > 0 ? Number(b.intervalo) : 30;
  const agora = Date.now();
  const livres = [];
  for (const [a, z] of periodos) {
    for (let m = a; m + duracao <= z; m += passo) {
      const s = ini + m * 60000;
      const e = s + duracao * 60000;
      if (s < agora) continue;
      if (!ocup.some(([oa, oz]) => s < oz && e > oa)) livres.push(s);
    }
  }
  return livres;
}

// ---------- envio pelo WhatsApp ----------
async function conexao(bid) {
  const s = await refPrivado(bid).get();
  if (!s.exists || !s.data().token) return null;
  return { token: decifrar(s.data().token), phoneNumberId: s.data().phoneNumberId };
}

async function enviarTexto(bid, para, texto) {
  const c = await conexao(bid);
  if (!c) throw new Error('WhatsApp da barbearia não conectado');
  await graph(`/${c.phoneNumberId}/messages`, {
    token: c.token,
    metodo: 'POST',
    corpo: { messaging_product: 'whatsapp', recipient_type: 'individual', to: para, type: 'text', text: { preview_url: false, body: String(texto).slice(0, 4000) } },
  });
}

/** Grava a resposta (IA ou sistema) na conversa já marcada como enviada e manda pelo WhatsApp. */
async function responder(bid, chatId, para, texto, origem) {
  await enviarTexto(bid, para, texto);
  const chat = col(bid, 'chats').doc(chatId);
  const batch = db.batch();
  batch.set(chat.collection('msgs').doc(), { texto, deAdmin: true, origem, enviadoWhatsapp: true, em: FieldValue.serverTimestamp() });
  batch.set(chat, {
    ultimaMsg: texto, atualizadoEm: FieldValue.serverTimestamp(),
    ...(origem === 'ia' ? { iaAguardandoDesde: FieldValue.serverTimestamp() } : {}), // começa a contar os 10 minutos
  }, { merge: true });
  await batch.commit();
}

// ---------- 1) conectar o número da barbearia (Cadastro incorporado) ----------
exports.waIniciarConexao = onCall({ region: REGIAO, secrets: SEGREDOS }, async (req) => {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Entre na sua conta.');
  const bid = String(req.data?.barbeariaId || '');
  await exigirDono(req.auth.uid, bid);
  const estado = crypto.randomBytes(24).toString('hex');
  await db.doc(`waEstados/${estado}`).set({ bid, uid: req.auth.uid, expira: Timestamp.fromMillis(Date.now() + 30 * 60000) });
  return { url: `${SITE}/whatsapp.html?s=${estado}` };
});

/** Coexistência: descobre o número da conta (o que está no app WhatsApp Business). */
async function numeroDaConta(wabaId, token) {
  const j = await graph(`/${wabaId}/phone_numbers?fields=id,is_on_biz_app`, { token });
  const id = escolherNumero(j.data);
  if (!id) throw new Error(`não deu para saber qual número da conta ${wabaId} conectar`);
  return id;
}

exports.waConcluirConexao = onRequest({ region: REGIAO, secrets: SEGREDOS, cors: [SITE, 'https://barberbills.com.br'] }, async (req, res) => {
  if (req.method !== 'POST') return res.status(405).json({ ok: false });
  try {
    // no número que já está no app WhatsApp Business (coexistência) a Meta só informa a conta (waba_id)
    const { estado, code, wabaId, coexistencia } = req.body || {};
    let { phoneNumberId } = req.body || {};
    const semNumero = !/^\d+$/.test(String(phoneNumberId));
    if (!/^[a-f0-9]{48}$/.test(String(estado)) || !code || !/^\d+$/.test(String(wabaId)) || (semNumero && coexistencia !== true)) {
      return res.status(400).json({ ok: false, msg: 'Dados incompletos. Tente conectar de novo pelo app.' });
    }
    const ref = db.doc(`waEstados/${estado}`);
    const dados = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      if (!s.exists) return null;
      t.delete(ref);
      return s.data();
    });
    if (!dados || dados.expira.toMillis() < Date.now()) return res.status(400).json({ ok: false, msg: 'Esse link expirou. Tente conectar de novo pelo app.' });
    // código → token da barbearia (token de integração do negócio)
    const q = new URLSearchParams({ client_id: APP_ID, client_secret: WA_APP_SECRET.value().trim(), code: String(code) });
    const r = await fetch(`${GRAPH}/oauth/access_token?${q}`);
    const j = await r.json().catch(() => ({}));
    if (!r.ok || !j.access_token) throw new Error(`troca do código recusada: ${j.error?.message || r.status}`);
    const token = j.access_token;
    if (semNumero) phoneNumberId = await numeroDaConta(wabaId, token);
    // recebe as mensagens dessa conta no nosso webhook
    await graph(`/${wabaId}/subscribed_apps`, { token, metodo: 'POST' });
    // registra o número para a API (PIN de dois fatores guardado com o token).
    // Coexistência: o número já está registrado pelo app do celular — a Meta manda pular esta etapa.
    let pin = null;
    if (coexistencia !== true) {
      pin = String(crypto.randomInt(100000, 999999));
      try {
        await graph(`/${phoneNumberId}/register`, { token, metodo: 'POST', corpo: { messaging_product: 'whatsapp', pin } });
      } catch (e) {
        logger.warn('registro do número', dados.bid, e.message); // número já registrado: segue
      }
    }
    let numero = '', nome = '';
    try {
      const n = await graph(`/${phoneNumberId}?fields=display_phone_number,verified_name`, { token });
      numero = n.display_phone_number || '';
      nome = n.verified_name || '';
    } catch (_) {}
    // número que estava em outra barbearia sai de lá
    const antigo = await db.doc(`whatsappNumeros/${phoneNumberId}`).get();
    if (antigo.exists && antigo.data().barbeariaId !== dados.bid) {
      await db.doc(`barbearias/${antigo.data().barbeariaId}`).update({ 'whatsapp.conectado': false }).catch(() => {});
      await refPrivado(antigo.data().barbeariaId).delete().catch(() => {});
    }
    await refPrivado(dados.bid).set({ token: cifrar(token), phoneNumberId: String(phoneNumberId), wabaId: String(wabaId), ...(pin ? { pin: cifrar(pin) } : {}), coexistencia: coexistencia === true, atualizadoEm: FieldValue.serverTimestamp() });
    await db.doc(`whatsappNumeros/${phoneNumberId}`).set({ barbeariaId: dados.bid, wabaId: String(wabaId) });
    await db.doc(`barbearias/${dados.bid}`).update({
      whatsapp: { conectado: true, numero, nome, phoneNumberId: String(phoneNumberId), conectadoEm: FieldValue.serverTimestamp() },
    });
    // contatos e histórico do celular: só podem ser pedidos uma vez, em até 24 h (chegam pelo webhook)
    if (coexistencia === true) {
      for (const tipo of ['history', 'smb_app_state_sync']) {
        try {
          await graph(`/${phoneNumberId}/smb_app_data`, { token, metodo: 'POST', corpo: { messaging_product: 'whatsapp', sync_type: tipo } });
        } catch (e) {
          logger.error('sincronização', tipo, dados.bid, e.message); // a conexão vale mesmo sem o histórico
        }
      }
    }
    return res.json({ ok: true, msg: numero ? `WhatsApp ${numero} conectado.` : 'WhatsApp conectado.' });
  } catch (e) {
    logger.error('waConcluirConexao', e.message);
    return res.status(500).json({ ok: false, msg: 'Não foi possível conectar agora. Tente de novo em alguns minutos.' });
  }
});

exports.waDesconectar = onCall({ region: REGIAO, secrets: SEGREDOS }, async (req) => {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Entre na sua conta.');
  const bid = String(req.data?.barbeariaId || '');
  await exigirDono(req.auth.uid, bid);
  const p = await refPrivado(bid).get();
  if (p.exists) {
    const { phoneNumberId, wabaId } = p.data();
    try {
      await graph(`/${wabaId}/subscribed_apps`, { token: decifrar(p.data().token), metodo: 'DELETE' });
    } catch (e) {
      logger.warn('desinscrever', bid, e.message);
    }
    await db.doc(`whatsappNumeros/${phoneNumberId}`).delete().catch(() => {});
    await refPrivado(bid).delete();
  }
  await db.doc(`barbearias/${bid}`).update({ 'whatsapp.conectado': false });
  return { ok: true };
});

// ---------- 2) mensagens que chegam (webhook da Meta) ----------
exports.whatsappWebhook = onRequest({ region: REGIAO, secrets: SEGREDOS, timeoutSeconds: 120, memory: '512MiB' }, async (req, res) => {
  if (req.method === 'GET') {
    const ok = req.query['hub.mode'] === 'subscribe' && configurado(WA_VERIFY_TOKEN) && req.query['hub.verify_token'] === WA_VERIFY_TOKEN.value().trim();
    return ok ? res.status(200).send(String(req.query['hub.challenge'] || '')) : res.sendStatus(403);
  }
  if (req.method !== 'POST') return res.sendStatus(405);
  // só aceita o que veio da Meta (assinatura com a chave secreta do app)
  const assinatura = String(req.get('x-hub-signature-256') || '');
  const esperado = 'sha256=' + crypto.createHmac('sha256', WA_APP_SECRET.value().trim()).update(req.rawBody || '').digest('hex');
  if (assinatura.length !== esperado.length || !crypto.timingSafeEqual(Buffer.from(assinatura), Buffer.from(esperado))) return res.sendStatus(401);
  try {
    for (const entrada of req.body?.entry || []) {
      for (const mudanca of entrada.changes || []) {
        const v = mudanca.value || {};
        // a barbearia desconectou pelo próprio celular (ou a Meta encerrou a conexão)
        if (mudanca.field === 'account_update') {
          if (v.event === 'PARTNER_REMOVED') await desconectadoPelaMeta(String(v.waba_info?.waba_id || entrada.id || ''));
          continue;
        }
        const phoneNumberId = v.metadata?.phone_number_id;
        if (!phoneNumberId) continue;
        // barbearia que usa o app WhatsApp Business no mesmo número (coexistência): o que ela responde
        // pelo celular chega como "eco" — vai para o Atendimento (a IA continua respondendo).
        if (mudanca.field === 'smb_message_echoes' && Array.isArray(v.message_echoes)) {
          const mp = await db.doc(`whatsappNumeros/${phoneNumberId}`).get();
          if (mp.exists) for (const m of v.message_echoes) await eco(mp.data().barbeariaId, m);
          continue;
        }
        if (mudanca.field === 'history' || mudanca.field === 'smb_app_state_sync') {
          const mp = await db.doc(`whatsappNumeros/${phoneNumberId}`).get();
          if (!mp.exists) continue;
          if (mudanca.field === 'history') await importarHistorico(mp.data().barbeariaId, v);
          else await atualizarContatos(mp.data().barbeariaId, v);
          continue;
        }
        if (!Array.isArray(v.messages)) continue;
        const mapa = await db.doc(`whatsappNumeros/${phoneNumberId}`).get();
        if (!mapa.exists) continue;
        const bid = mapa.data().barbeariaId;
        const contatos = Object.fromEntries((v.contacts || []).map((c) => [c.wa_id, c.profile?.name || '']));
        for (const m of v.messages) await receber(bid, m, contatos[m.from] || '');
      }
    }
  } catch (e) {
    logger.error('whatsappWebhook', e.message);
  }
  return res.sendStatus(200);
});

async function desconectadoPelaMeta(wabaId) {
  if (!wabaId) return;
  const s = await db.collection('whatsappNumeros').where('wabaId', '==', wabaId).get();
  for (const d of s.docs) {
    const bid = d.data().barbeariaId;
    await db.doc(`barbearias/${bid}`).update({ 'whatsapp.conectado': false }).catch(() => {});
    await refPrivado(bid).delete();
    await d.ref.delete();
  }
}

/** Nomes da agenda do celular: só atualiza quem já tem conversa (não importa a agenda inteira). */
async function atualizarContatos(bid, v) {
  for (const { numero, nome } of contatosDaAgenda(v)) {
    await col(bid, 'chats').doc(`wa_${numero}`).update({ clienteNome: nome }).catch(() => {}); // sem conversa: ignora
  }
}

/** Conversas antigas do celular: entram no Atendimento sem avisar, sem contar como não lidas e sem acionar a IA. */
async function importarHistorico(bid, v) {
  for (const t of conversasDoHistorico(v)) {
    const chat = col(bid, 'chats').doc(`wa_${t.numero}`);
    for (let i = 0; i < t.msgs.length; i += 400) {
      const batch = db.batch();
      for (const m of t.msgs.slice(i, i + 400)) {
        batch.set(chat.collection('msgs').doc(m.doc), {
          texto: m.texto, deAdmin: m.deAdmin, canal: 'whatsapp', waId: m.id, origem: 'historico', enviadoWhatsapp: true, em: Timestamp.fromMillis(m.ms),
        });
      }
      await batch.commit();
    }
    const ultima = t.msgs[t.msgs.length - 1];
    // os pedaços podem chegar fora de ordem: a conversa sempre fica com a mensagem mais nova
    await db.runTransaction(async (tr) => {
      const atual = (await tr.get(chat)).data();
      if (atual?.atualizadoEm && atual.atualizadoEm.toMillis() >= ultima.ms) return;
      tr.set(chat, { clienteUid: `wa_${t.numero}`, canal: 'whatsapp', whatsapp: t.numero, ultimaMsg: ultima.texto, atualizadoEm: Timestamp.fromMillis(ultima.ms) }, { merge: true });
    });
  }
}

async function eco(bid, m) {
  try {
    await db.doc(`waProcessadas/${m.id}`).create({ em: FieldValue.serverTimestamp(), bid });
  } catch (_) {
    return;
  }
  const texto = textoDaMensagem(m).trim();
  if (!texto || !m.to) return;
  const chat = col(bid, 'chats').doc(`wa_${m.to}`);
  const batch = db.batch();
  batch.set(chat.collection('msgs').doc(), { texto, deAdmin: true, origem: 'celular', enviadoWhatsapp: true, em: FieldValue.serverTimestamp() });
  batch.set(chat, { clienteUid: `wa_${m.to}`, canal: 'whatsapp', whatsapp: String(m.to), ultimaMsg: texto, atualizadoEm: FieldValue.serverTimestamp(),
    humanoAte: Timestamp.fromMillis(Date.now() + PAUSA_HUMANO_MS), precisaHumano: false, esperandoPessoaDesde: FieldValue.delete() }, { merge: true });
  await batch.commit();
}

async function receber(bid, m, nomePerfil) {
  // cada mensagem é tratada uma única vez (a Meta pode repetir o aviso)
  try {
    await db.doc(`waProcessadas/${m.id}`).create({ em: FieldValue.serverTimestamp(), bid });
  } catch (_) {
    return;
  }
  const para = String(m.from);
  const chatId = `wa_${para}`;
  const texto = textoDaMensagem(m).trim();
  if (!texto) return;
  const chat = col(bid, 'chats').doc(chatId);
  const batch = db.batch();
  batch.set(chat.collection('msgs').doc(), { texto, deAdmin: false, canal: 'whatsapp', waId: m.id, em: FieldValue.serverTimestamp() });
  batch.set(chat, {
    clienteUid: chatId, canal: 'whatsapp', whatsapp: para, ...(nomePerfil ? { clienteNome: nomePerfil } : {}),
    ultimaMsg: texto, atualizadoEm: FieldValue.serverTimestamp(), naoLidasAdmin: FieldValue.increment(1), ultimaDoClienteEm: FieldValue.serverTimestamp(),
    iaAguardandoDesde: FieldValue.delete(),
  }, { merge: true });
  await batch.commit();

  const b = (await db.doc(`barbearias/${bid}`).get()).data() || {};
  if (b.atendenteIA !== true || !temAtendente(b) || !configurado(ANTHROPIC_API_KEY)) return;
  const c = (await chat.get()).data() || {};
  // a IA responde sempre, mesmo que alguém da barbearia já tenha entrado na conversa
  if (!(await reservarResposta(bid))) {
    // limite do mês: a conversa fica para a barbearia responder pelo Atendimento
    await chat.set({ precisaHumano: true }, { merge: true });
    return;
  }
  try {
    const resposta = await atendente(bid, b, chatId, para, c.clienteNome || nomePerfil);
    if (resposta) await responder(bid, chatId, para, resposta, 'ia');
  } catch (e) {
    logger.error('atendente', bid, e.message);
    await chat.set({ humanoAte: Timestamp.fromMillis(Date.now() + PAUSA_HUMANO_MS), precisaHumano: true, esperandoPessoaDesde: FieldValue.serverTimestamp() }, { merge: true });
  }
}

// ---------- 3) atendente inteligente ----------
const FERRAMENTAS = [
  { name: 'listar_servicos', description: 'Serviços da barbearia (id, nome, preço, duração) e barbeiros que atendem (id, nome).', input_schema: { type: 'object', properties: {} } },
  {
    name: 'horarios_livres',
    description: 'Horários livres num dia para um serviço. Sem barbeiro informado, traz os horários de cada barbeiro.',
    input_schema: { type: 'object', properties: { servico_id: { type: 'string' }, data: { type: 'string', description: 'AAAA-MM-DD' }, barbeiro_id: { type: 'string' } }, required: ['servico_id', 'data'] },
  },
  {
    name: 'agendar',
    description: 'Marca o horário. Só use depois que o cliente confirmar serviço, barbeiro, dia e hora.',
    input_schema: {
      type: 'object',
      properties: { servico_id: { type: 'string' }, barbeiro_id: { type: 'string' }, data: { type: 'string', description: 'AAAA-MM-DD' }, hora: { type: 'string', description: 'HH:MM' }, nome_cliente: { type: 'string' } },
      required: ['servico_id', 'barbeiro_id', 'data', 'hora', 'nome_cliente'],
    },
  },
  { name: 'meus_agendamentos', description: 'Próximos horários marcados por este cliente (com id).', input_schema: { type: 'object', properties: {} } },
  {
    name: 'cancelar_agendamento',
    description: 'Cancela um horário deste cliente. Para remarcar: agende o novo horário e depois cancele o antigo.',
    input_schema: { type: 'object', properties: { agendamento_id: { type: 'string' } }, required: ['agendamento_id'] },
  },
  { name: 'pacotes', description: 'Pacotes à venda na barbearia e os créditos que este cliente já tem.', input_schema: { type: 'object', properties: {} } },
  {
    name: 'chamar_atendente',
    description: 'Passa a conversa para uma pessoa da barbearia (pedido do cliente, reclamação, pagamento, assunto que você não resolve).',
    input_schema: { type: 'object', properties: { motivo: { type: 'string' } }, required: ['motivo'] },
  },
];

function instrucoes(b, nomeCliente) {
  const dias = (Array.isArray(b.dias) ? b.dias : [2, 3, 4, 5, 6]).map((d) => SEMANA[d]).join(', ');
  return [
    `Você é o atendente virtual da barbearia "${b.nome || 'Barbearia'}" no WhatsApp. Fale em português do Brasil, com simpatia e mensagens curtas (é WhatsApp).`,
    `Agora: ${fmtQuando(Date.now())} (horário de Brasília).`,
    b.endereco ? `Endereço: ${b.endereco}.` : '',
    b.telefone ? `Telefone: ${b.telefone}.` : '',
    `Funcionamento: ${dias}, das ${b.abre || '09:00'} às ${b.fecha || '19:00'} (cada barbeiro pode ter horário próprio; confie nas ferramentas).`,
    nomeCliente ? `O cliente se chama ${nomeCliente} no WhatsApp.` : '',
    'Regras:',
    '- Só trate de assuntos da barbearia: serviços, preços, horários, agendamentos, pacotes, endereço. Para outros assuntos, diga educadamente que só pode ajudar com a barbearia.',
    '- Nunca invente preços, serviços, horários ou barbeiros: use as ferramentas.',
    '- Antes de agendar, confirme com o cliente serviço, barbeiro, dia e hora. Ofereça poucas opções de horário por vez (até 5).',
    '- Pagamento é feito na barbearia. Pacotes são comprados na barbearia; você pode informar preços e o saldo de créditos.',
    `- Cancelamento e remarcação seguem a antecedência mínima de ${Number(b.antecedenciaCancelHoras) || 0} hora(s).`,
    '- Se o cliente pedir para falar com uma pessoa, reclamar, ou você não conseguir resolver, use chamar_atendente.',
    '- Não use markdown; no máximo *negrito* do WhatsApp.',
  ].filter(Boolean).join('\n');
}

async function historico(bid, chatId) {
  const chat = col(bid, 'chats').doc(chatId);
  // só a conversa atual: o que veio antes do último encerramento não vai para a IA
  const desde = (await chat.get()).data()?.sessaoDesde;
  let consulta = chat.collection('msgs').orderBy('em', 'desc');
  if (desde) consulta = consulta.where('em', '>', desde);
  const s = await consulta.limit(20).get();
  const msgs = [];
  for (const d of s.docs.reverse()) {
    const role = d.data().deAdmin ? 'assistant' : 'user';
    const texto = String(d.data().texto || '').trim();
    if (!texto) continue;
    if (msgs.length && msgs[msgs.length - 1].role === role) msgs[msgs.length - 1].content += '\n' + texto;
    else msgs.push({ role, content: texto });
  }
  while (msgs.length && msgs[0].role !== 'user') msgs.shift();
  return msgs;
}

async function chamarIA(sistema, mensagens) {
  const r = await fetch('https://api.anthropic.com/v1/messages', {
    method: 'POST',
    headers: { 'x-api-key': ANTHROPIC_API_KEY.value().trim(), 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
    body: JSON.stringify({ model: MODELO_IA, max_tokens: 700, system: sistema, tools: FERRAMENTAS, messages: mensagens }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`IA ${r.status}: ${j.error?.message || 'erro'}`);
  return j;
}

async function atendente(bid, b, chatId, para, nomeCliente) {
  const mensagens = await historico(bid, chatId);
  if (!mensagens.length) return '';
  const sistema = instrucoes(b, nomeCliente);
  for (let volta = 0; volta < 6; volta++) {
    const r = await chamarIA(sistema, mensagens);
    const usos = (r.content || []).filter((c) => c.type === 'tool_use');
    const texto = (r.content || []).filter((c) => c.type === 'text').map((c) => c.text).join('\n').trim();
    if (!usos.length) return texto;
    mensagens.push({ role: 'assistant', content: r.content });
    const resultados = [];
    for (const u of usos) {
      let saida;
      try {
        saida = await executar(bid, b, chatId, para, u.name, u.input || {});
      } catch (e) {
        saida = { erro: String(e.message || e) };
      }
      resultados.push({ type: 'tool_result', tool_use_id: u.id, content: JSON.stringify(saida) });
    }
    mensagens.push({ role: 'user', content: resultados });
  }
  return 'Vou chamar alguém da barbearia para continuar com você. 🙂';
}

function lerDataHora(data, hora = '00:00') {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(data || ''));
  const h = /^(\d{1,2}):(\d{2})$/.exec(String(hora || ''));
  if (!m || !h) throw new Error('Data ou hora inválida (use AAAA-MM-DD e HH:MM).');
  return deLocal(+m[1], +m[2], +m[3], +h[1], +h[2]);
}

async function servicosEBarbeiros(bid) {
  const [sv, pr] = await Promise.all([col(bid, 'servicos').get(), col(bid, 'profissionais').get()]);
  const servicos = sv.docs.filter((d) => d.data().ativo !== false).map((d) => ({ id: d.id, nome: d.data().nome, preco: Number(d.data().preco) || 0, duracaoMin: Number(d.data().duracaoMin) || 30 }));
  const barbeiros = pr.docs.filter((d) => d.data().ativo !== false && d.data().atende !== false).map((d) => ({ id: d.id, nome: d.data().nome, dados: d.data() }));
  return { servicos, barbeiros };
}

async function executar(bid, b, chatId, para, nome, e) {
  if (nome === 'listar_servicos') {
    const { servicos, barbeiros } = await servicosEBarbeiros(bid);
    return { servicos, barbeiros: barbeiros.map(({ id, nome: n }) => ({ id, nome: n })) };
  }
  if (nome === 'horarios_livres') {
    const { servicos, barbeiros } = await servicosEBarbeiros(bid);
    const sv = servicos.find((s) => s.id === e.servico_id);
    if (!sv) return { erro: 'Serviço não encontrado. Use listar_servicos.' };
    const dia = lerDataHora(e.data, '12:00');
    const lista = e.barbeiro_id ? barbeiros.filter((x) => x.id === e.barbeiro_id) : barbeiros;
    const r = [];
    for (const x of lista) {
      const livres = await horariosLivres(bid, b, x.dados, x.id, dia, sv.duracaoMin);
      r.push({ barbeiro_id: x.id, barbeiro: x.nome, horarios: livres.slice(0, 16).map(fmtHora) });
    }
    return { dia: fmtData(dia), servico: sv.nome, barbeiros: r };
  }
  if (nome === 'agendar') return agendar(bid, b, chatId, para, e);
  if (nome === 'meus_agendamentos') {
    // pelo número: os horários ligados à conta do app (whatsappChat) e os que não têm conta (clienteUid)
    const buscas = await Promise.all(['clienteUid', 'whatsappChat'].map((campo) => col(bid, 'agendamentos').where(campo, '==', chatId).get()));
    const docs = [...new Map(buscas.flatMap((q) => q.docs).map((d) => [d.id, d])).values()];
    const agora = Date.now();
    return {
      agendamentos: docs
        .filter((d) => ['agendado', 'confirmado'].includes(d.data().status || 'agendado') && d.data().data.toMillis() > agora)
        .sort((x, y) => x.data().data.toMillis() - y.data().data.toMillis())
        .map((d) => ({
          id: d.id, quando: fmtQuando(d.data().data.toMillis()), servico: d.data().servicoNome, barbeiro: d.data().profissionalNome,
          situacao: d.data().confirmado === true ? 'confirmado' : 'aguardando a barbearia confirmar',
        })),
    };
  }
  if (nome === 'cancelar_agendamento') return cancelar(bid, b, chatId, String(e.agendamento_id || ''));
  if (nome === 'pacotes') {
    const [pk, vend] = await Promise.all([col(bid, 'pacotes').get(), col(bid, 'pacotes_vendidos').where('clienteTelefone', 'in', telefonesPossiveis(para)).get()]);
    return {
      a_venda: pk.docs.filter((d) => d.data().ativo !== false).map((d) => ({
        nome: d.data().nome, preco: Number(d.data().preco) || 0, validadeDias: Number(d.data().validadeDias) || null,
        itens: (d.data().itens || []).map((i) => `${i.qtd}x ${i.nome}`).join(' + '),
      })),
      meus_creditos: vend.docs.filter((d) => d.data().status === 'ativo').map((d) => ({
        pacote: d.data().pacoteNome,
        saldo: (d.data().itens || []).map((i) => `${(Number(i.qtd) || 0) - (Number(i.usados) || 0)}x ${i.nome}`).join(', '),
        validoAte: d.data().validadeAte ? fmtData(d.data().validadeAte.toMillis()) : null,
      })),
    };
  }
  if (nome === 'chamar_atendente') {
    await col(bid, 'chats').doc(chatId).set({
      humanoAte: Timestamp.fromMillis(Date.now() + PAUSA_HUMANO_MS), precisaHumano: true, esperandoPessoaDesde: FieldValue.serverTimestamp(), motivoHumano: String(e.motivo || ''), naoLidasAdmin: FieldValue.increment(1),
    }, { merge: true });
    return { ok: true, aviso: 'A barbearia foi avisada e vai responder por aqui. Avise o cliente.' };
  }
  return { erro: 'ferramenta desconhecida' };
}

/** O cadastro do cliente na barbearia guarda o telefone de vários jeitos; o WhatsApp manda 55DDD9XXXXXXXX. */
function telefonesPossiveis(wa) {
  const d = String(wa).replace(/\D/g, '');
  const semPais = d.startsWith('55') ? d.slice(2) : d;
  const s = new Set([d, semPais, `+${d}`]);
  if (semPais.length === 10) s.add(semPais.slice(0, 2) + '9' + semPais.slice(2)); // celular antigo sem o 9
  return [...s].slice(0, 10);
}

async function agendar(bid, b, chatId, para, e) {
  const { servicos, barbeiros } = await servicosEBarbeiros(bid);
  const sv = servicos.find((s) => s.id === e.servico_id);
  const pr = barbeiros.find((x) => x.id === e.barbeiro_id);
  if (!sv || !pr) return { erro: 'Serviço ou barbeiro não encontrado. Use listar_servicos.' };
  const ini = lerDataHora(e.data, e.hora);
  const fim = ini + sv.duracaoMin * 60000;
  if (ini < Date.now() + 10 * 60000) return { erro: 'Esse horário já passou ou está muito em cima. Ofereça outro.' };
  const livres = await horariosLivres(bid, b, pr.dados, pr.id, ini, sv.duracaoMin);
  if (!livres.includes(ini)) return { erro: 'Horário indisponível para esse barbeiro. Consulte horarios_livres e ofereça outro.' };
  const ref = col(bid, 'agendamentos').doc();
  const travas = travasDe(pr.id, ini, fim).map((t) => col(bid, 'travas').doc(t));
  const nomeCli = String(e.nome_cliente || '').trim().slice(0, 80) || 'Cliente WhatsApp';
  // se o cliente tem conta no app com este telefone, o horário aparece na agenda dele
  const contas = await db.collection('users').select('telefone').get();
  const uid = contaDoTelefone(contas.docs.map((d) => ({ uid: d.id, telefone: d.data().telefone })), para) || chatId;
  await db.runTransaction(async (t) => {
    const ja = await t.getAll(...travas);
    if (ja.some((s) => s.exists)) throw new Error('Esse horário acabou de ser ocupado. Ofereça outro.');
    t.set(ref, {
      data: Timestamp.fromMillis(ini), fim: Timestamp.fromMillis(fim), tipo: 'atendimento',
      clienteUid: uid, whatsappChat: chatId, clienteNome: nomeCli, clienteTelefone: String(para),
      servicoId: sv.id, servicoNome: sv.nome, duracaoMin: sv.duracaoMin, valor: sv.preco,
      profissionalId: pr.id, profissionalNome: pr.nome, status: 'agendado', obs: 'Marcado pelo WhatsApp', origem: 'whatsapp',
      criadoEm: FieldValue.serverTimestamp(),
    });
    t.set(col(bid, 'ocupados').doc(ref.id), { inicio: Timestamp.fromMillis(ini), fim: Timestamp.fromMillis(fim), profissionalId: pr.id, clienteUid: uid });
    for (const tv of travas) t.set(tv, { agendamentoId: ref.id, profissionalId: pr.id, clienteUid: uid });
  });
  await col(bid, 'chats').doc(chatId).set({ clienteNome: nomeCli }, { merge: true });
  return {
    ok: true, id: ref.id, quando: fmtQuando(ini), servico: sv.nome, barbeiro: pr.nome, valor: sv.preco,
    situacao: b.aceiteAutomatico === true ? 'confirmado' : 'aguardando a barbearia confirmar (o cliente recebe a confirmação aqui no WhatsApp)',
  };
}

async function cancelar(bid, b, chatId, id) {
  if (!id) return { erro: 'Informe o id do agendamento (use meus_agendamentos).' };
  const ref = col(bid, 'agendamentos').doc(id);
  const s = await ref.get();
  if (!s.exists || (s.data().clienteUid !== chatId && s.data().whatsappChat !== chatId)) return { erro: 'Agendamento não encontrado para este cliente.' };
  const d = s.data();
  if (!['agendado', 'confirmado'].includes(d.status || 'agendado')) return { erro: 'Esse agendamento já não está ativo.' };
  const horas = Number(b.antecedenciaCancelHoras) || 0;
  if (horas > 0 && d.data.toMillis() - Date.now() < horas * 3600000) {
    return { erro: `Cancelamento só com ${horas} hora(s) de antecedência. Chame o atendente se o cliente insistir.` };
  }
  const batch = db.batch();
  batch.update(ref, {
    status: 'cancelado', canceladoEm: FieldValue.serverTimestamp(), canceladoPor: 'cliente',
    historico: FieldValue.arrayUnion({ acao: 'cancelado', por: 'cliente (WhatsApp)', em: Timestamp.now() }),
  });
  batch.delete(col(bid, 'ocupados').doc(id));
  for (const t of travasDe(d.profissionalId, d.data.toMillis(), d.fim.toMillis())) batch.delete(col(bid, 'travas').doc(t));
  await batch.commit();
  return { ok: true, cancelado: fmtQuando(d.data.toMillis()) };
}

// ---------- 4) a barbearia responde pelo Atendimento do app ----------
exports.waEnviarResposta = onDocumentCreated({ document: 'barbearias/{bid}/chats/{cid}/msgs/{mid}', region: REGIAO, secrets: SEGREDOS }, async (event) => {
  const { bid, cid } = event.params;
  const m = event.data?.data() || {};
  if (!cid.startsWith('wa_') || m.deAdmin !== true || m.enviadoWhatsapp === true) return;
  try {
    await enviarTexto(bid, cid.slice(3), m.texto || '');
    await event.data.ref.update({ enviadoWhatsapp: true });
    // uma pessoa respondeu: tira o aviso de que o cliente está esperando
    await col(bid, 'chats').doc(cid).set({ humanoAte: Timestamp.fromMillis(Date.now() + PAUSA_HUMANO_MS), precisaHumano: false, esperandoPessoaDesde: FieldValue.delete() }, { merge: true });
  } catch (e) {
    logger.error('waEnviarResposta', bid, e.message);
    await event.data.ref.update({ erroWhatsapp: 'Não foi enviado: fora da janela de 24 h do WhatsApp ou número desconectado.' }).catch(() => {});
  }
});

// ---------- 5) avisos do agendamento marcado pelo WhatsApp ----------
exports.waAvisarCliente = onDocumentUpdated({ document: 'barbearias/{bid}/agendamentos/{id}', region: REGIAO, secrets: SEGREDOS }, async (event) => {
  const a = event.data.before.data() || {};
  const d = event.data.after.data() || {};
  const conversa = String(d.whatsappChat || d.clienteUid || '');
  if (!conversa.startsWith('wa_') || !d.data) return;
  const aceitou = d.resposta === 'aceito' && a.resposta !== 'aceito';
  const recusou = d.status === 'recusado' && a.status !== 'recusado';
  const cancelou = d.status === 'cancelado' && a.status !== 'cancelado' && d.canceladoPor !== 'cliente';
  if (!aceitou && !recusou && !cancelou) return;
  const barbeiro = String(d.profissionalNome || 'O barbeiro').split(' ')[0];
  const quando = fmtQuando(d.data.toMillis());
  const texto = aceitou
    ? `✅ ${barbeiro} confirmou seu horário: ${d.servicoNome || 'atendimento'}, ${quando}. Até lá!`
    : recusou
      ? `${barbeiro} não pôde confirmar seu horário de ${quando}${d.motivoRecusa ? ` (${d.motivoRecusa})` : ''}. Quer escolher outro horário?`
      : `Seu horário de ${quando} foi cancelado pela barbearia. Quer marcar outro?`;
  try {
    await responder(event.params.bid, conversa, conversa.slice(3), texto, 'sistema');
  } catch (e) {
    logger.warn('waAvisarCliente', event.params.bid, e.message); // fora da janela de 24 h: o aviso fica para a barbearia
  }
});

// ---------- 6) encerrar por falta de resposta ----------
exports.waEncerrarInativas = onSchedule({ schedule: 'every 1 minutes', region: REGIAO, secrets: SEGREDOS }, async () => {
  const limite = Timestamp.fromMillis(Date.now() - ESPERA_MS);
  const paradas = await db.collectionGroup('chats').where('iaAguardandoDesde', '<=', limite).limit(200).get();
  for (const d of paradas.docs) {
    const bid = d.ref.parent.parent.id;
    try {
      // relê dentro da transação: o cliente pode ter acabado de responder
      const encerrar = await db.runTransaction(async (t) => {
        const c = (await t.get(d.ref)).data() || {};
        if (!c.iaAguardandoDesde || c.iaAguardandoDesde.toMillis() > limite.toMillis()) return false;
        const sim = deveEncerrar(c, Date.now());
        t.update(d.ref, { iaAguardandoDesde: FieldValue.delete(), ...(sim ? { sessaoDesde: FieldValue.serverTimestamp() } : {}) });
        return sim;
      });
      if (!encerrar) continue;
      const b = (await db.doc(`barbearias/${bid}`).get()).data() || {};
      if (b.atendenteIA !== true || !temAtendente(b)) continue;
      await responder(bid, d.id, d.id.slice(3), MSG_ENCERRAMENTO, 'sistema');
    } catch (e) {
      logger.warn('waEncerrarInativas', bid, e.message);
    }
  }
});

// ---------- 7) ninguém do salão respondeu: a IA volta ----------
exports.waVoltarIA = onSchedule({ schedule: 'every 1 minutes', region: REGIAO, secrets: SEGREDOS }, async () => {
  const limite = Timestamp.fromMillis(Date.now() - ESPERA_MS);
  const esperando = await db.collectionGroup('chats').where('esperandoPessoaDesde', '<=', limite).limit(200).get();
  for (const d of esperando.docs) {
    const bid = d.ref.parent.parent.id;
    try {
      const b = (await db.doc(`barbearias/${bid}`).get()).data() || {};
      const ligada = b.atendenteIA === true && temAtendente(b);
      // relê dentro da transação: o salão pode ter acabado de responder
      const voltar = await db.runTransaction(async (t) => {
        const c = (await t.get(d.ref)).data() || {};
        if (!c.esperandoPessoaDesde || c.esperandoPessoaDesde.toMillis() > limite.toMillis()) return false;
        const sim = ligada && deveVoltarIA(c, Date.now());
        t.update(d.ref, {
          esperandoPessoaDesde: FieldValue.delete(),
          ...(sim ? { humanoAte: FieldValue.delete(), precisaHumano: false, motivoHumano: FieldValue.delete(), sessaoDesde: FieldValue.serverTimestamp() } : {}),
        });
        return sim;
      });
      if (voltar) await responder(bid, d.id, d.id.slice(3), MSG_RETORNO, 'sistema');
    } catch (e) {
      logger.warn('waVoltarIA', bid, e.message);
    }
  }
});
