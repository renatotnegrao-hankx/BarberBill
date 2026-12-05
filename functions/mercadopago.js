// BarberBills — pagamento antecipado pelo app com Mercado Pago (marketplace 1:1, Checkout Pro).
//
// Como funciona:
// 1) A barbearia conecta a PRÓPRIA conta Mercado Pago (OAuth). Os tokens dela ficam
//    criptografados em barbearias/{bid}/privado/mercadopago — o app nunca lê.
// 2) O cliente toca "Pagar agora": o servidor confere o agendamento, pega o preço do
//    serviço no banco (nunca do app) e cria a cobrança com o token DA BARBEARIA.
//    O dinheiro cai direto na conta dela. Comissão do BarberBills: 0 (marketplace_fee).
// 3) O Mercado Pago avisa o webhook; o servidor consulta o pagamento e grava o status
//    no agendamento. O app também pode pedir uma conferência (mpConferirPagamento).
// 4) Agendamento pago que é cancelado/recusado → estorno automático ao cliente.
// 5) Barbearia com pagamento obrigatório: horário não pago em 30 min é cancelado.
const { onCall, onRequest, HttpsError } = require('firebase-functions/v2/https');
const { onDocumentUpdated } = require('firebase-functions/v2/firestore');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { defineSecret } = require('firebase-functions/params');
const { logger } = require('firebase-functions');
const admin = require('firebase-admin');
const crypto = require('crypto');

if (!admin.apps.length) admin.initializeApp();
const db = admin.firestore();
const FieldValue = admin.firestore.FieldValue;
const Timestamp = admin.firestore.Timestamp;

const MP_APP_ID = defineSecret('MP_APP_ID');
const MP_CLIENT_SECRET = defineSecret('MP_CLIENT_SECRET');
const MP_TOKEN_KEY = defineSecret('MP_TOKEN_KEY'); // 64 hex (32 bytes) — criptografia dos tokens
const MP_WEBHOOK_SECRET = defineSecret('MP_WEBHOOK_SECRET'); // "Assinatura secreta" do painel; "-" = não configurado
const SEGREDOS = [MP_APP_ID, MP_CLIENT_SECRET, MP_TOKEN_KEY, MP_WEBHOOK_SECRET];

const REGIAO = 'southamerica-east1';
const PROJETO = process.env.GCLOUD_PROJECT || 'barberbill-4c64d';
const BASE_FUNCOES = `https://${REGIAO}-${PROJETO}.cloudfunctions.net`;
const REDIRECT_URI = `${BASE_FUNCOES}/mpOauthRetorno`;
const SITE = 'https://barberbills.com.br';
const API = 'https://api.mercadopago.com';
const PRAZO_PAGAMENTO_MIN = 30; // pagamento obrigatório: tempo para pagar antes de liberar o horário
const COMISSAO_BARBERBILLS = 0; // R$ por pagamento (0 por enquanto)
const MODOS = ['desligado', 'opcional', 'obrigatorio'];

// ---------- criptografia dos tokens (AES-256-GCM) ----------
function chave() {
  const k = Buffer.from(MP_TOKEN_KEY.value().trim(), 'hex');
  if (k.length !== 32) throw new Error('MP_TOKEN_KEY inválida (precisa de 64 caracteres hex)');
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

const refPrivado = (bid) => db.doc(`barbearias/${bid}/privado/mercadopago`);

async function mpFetch(caminho, { token, metodo = 'GET', corpo, idem } = {}) {
  const headers = { Authorization: `Bearer ${token}` };
  if (corpo) headers['Content-Type'] = 'application/json';
  if (idem) headers['X-Idempotency-Key'] = idem;
  const r = await fetch(API + caminho, { method: metodo, headers, body: corpo ? JSON.stringify(corpo) : undefined });
  const texto = await r.text();
  let json = {};
  try { json = texto ? JSON.parse(texto) : {}; } catch (_) { json = { bruto: texto.slice(0, 300) }; }
  if (!r.ok) {
    const e = new Error(`Mercado Pago ${r.status} em ${caminho}: ${json.message || json.error || 'erro'}`);
    e.status = r.status;
    throw e;
  }
  return json;
}

async function trocarToken(params) {
  const corpo = new URLSearchParams({ client_id: MP_APP_ID.value().trim(), client_secret: MP_CLIENT_SECRET.value().trim(), ...params });
  const r = await fetch(`${API}/oauth/token`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
    body: corpo.toString(),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !j.access_token) throw new Error(`OAuth Mercado Pago recusou (${r.status}): ${j.message || j.error || 'sem token'}`);
  return j;
}

async function salvarTokens(bid, j) {
  await refPrivado(bid).set({
    userId: String(j.user_id || ''),
    accessToken: cifrar(j.access_token),
    refreshToken: cifrar(j.refresh_token || ''),
    escopo: j.scope || '',
    expiraEm: Timestamp.fromMillis(Date.now() + Number(j.expires_in || 15552000) * 1000),
    atualizadoEm: FieldValue.serverTimestamp(),
  });
}

/** Token da barbearia (renova antes de vencer). Sem conexão válida → erro (nunca usa outra conta). */
async function tokenDaBarbearia(bid) {
  const ref = refPrivado(bid);
  const s = await ref.get();
  if (!s.exists || !s.data().accessToken) throw new HttpsError('failed-precondition', 'A barbearia ainda não conectou a conta Mercado Pago.');
  const d = s.data();
  const faltaMs = d.expiraEm ? d.expiraEm.toMillis() - Date.now() : 0;
  if (faltaMs > 7 * 24 * 3600 * 1000) return decifrar(d.accessToken);
  try {
    const j = await trocarToken({ grant_type: 'refresh_token', refresh_token: decifrar(d.refreshToken) });
    await salvarTokens(bid, j);
    return j.access_token;
  } catch (e) {
    logger.error('renovação do token MP falhou', bid, e.message);
    await db.doc(`barbearias/${bid}`).update({ mpConectado: false, mpReconectar: true, pagamentoApp: 'desligado' });
    throw new HttpsError('failed-precondition', 'A conexão da barbearia com o Mercado Pago expirou. Peça para ela reconectar.');
  }
}

async function exigirDono(uid, bid) {
  const b = await db.doc(`barbearias/${bid}`).get();
  if (!b.exists || b.data().donoUid !== uid) throw new HttpsError('permission-denied', 'Só o dono da barbearia pode fazer isso.');
  return b.data();
}

// ---------- 1) conectar a conta da barbearia ----------
exports.mpIniciarConexao = onCall({ region: REGIAO, secrets: SEGREDOS }, async (req) => {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Entre na sua conta.');
  const bid = String(req.data?.barbeariaId || '');
  await exigirDono(req.auth.uid, bid);
  const estado = crypto.randomBytes(24).toString('hex');
  await db.doc(`mpOauthEstados/${estado}`).set({ bid, uid: req.auth.uid, expira: Timestamp.fromMillis(Date.now() + 15 * 60000) });
  const url = 'https://auth.mercadopago.com.br/authorization?' + new URLSearchParams({
    client_id: MP_APP_ID.value().trim(),
    response_type: 'code',
    platform_id: 'mp',
    state: estado,
    redirect_uri: REDIRECT_URI,
  }).toString();
  return { url };
});

exports.mpOauthRetorno = onRequest({ region: REGIAO, secrets: SEGREDOS }, async (req, res) => {
  const fim = (ok, msg) => res.redirect(302, `${SITE}/mercadopago.html?ok=${ok ? 1 : 0}&msg=${encodeURIComponent(msg || '')}`);
  try {
    if (req.query.error) return fim(false, 'Conexão cancelada no Mercado Pago.');
    const estado = String(req.query.state || '');
    const code = String(req.query.code || '');
    if (!/^[a-f0-9]{48}$/.test(estado) || !code) return fim(false, 'Link inválido. Tente conectar de novo pelo app.');
    const ref = db.doc(`mpOauthEstados/${estado}`);
    // consome o "state" uma única vez
    const dados = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      if (!s.exists) return null;
      t.delete(ref);
      return s.data();
    });
    if (!dados || dados.expira.toMillis() < Date.now()) return fim(false, 'Esse link expirou. Tente conectar de novo pelo app.');
    const j = await trocarToken({ grant_type: 'authorization_code', code, redirect_uri: REDIRECT_URI });
    await salvarTokens(dados.bid, j);
    let conta = '';
    try {
      const eu = await mpFetch('/users/me', { token: j.access_token });
      conta = eu.email || eu.nickname || '';
    } catch (_) {}
    await db.doc(`barbearias/${dados.bid}`).update({
      mpConectado: true, mpReconectar: false, mpConta: conta, mpUserId: String(j.user_id || ''), mpConectadoEm: FieldValue.serverTimestamp(),
    });
    return fim(true, conta ? `Conta ${conta} conectada.` : 'Conta conectada.');
  } catch (e) {
    logger.error('mpOauthRetorno', e.message);
    return fim(false, 'Não foi possível conectar agora. Tente de novo em alguns minutos.');
  }
});

exports.mpDesconectar = onCall({ region: REGIAO, secrets: SEGREDOS }, async (req) => {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Entre na sua conta.');
  const bid = String(req.data?.barbeariaId || '');
  await exigirDono(req.auth.uid, bid);
  await refPrivado(bid).delete();
  await db.doc(`barbearias/${bid}`).update({ mpConectado: false, mpConta: '', mpUserId: '', pagamentoApp: 'desligado' });
  return { ok: true };
});

// ---------- 2) cliente paga um agendamento ----------
function statusInterno(s) {
  if (s === 'approved') return 'aprovado';
  if (['pending', 'in_process', 'authorized', 'in_mediation'].includes(s)) return 'pendente';
  if (['refunded', 'charged_back'].includes(s)) return 'estornado';
  return 'recusado'; // rejected, cancelled
}
const referencia = (bid, agId) => `bb:${bid}:${agId}`;

exports.mpCriarPagamento = onCall({ region: REGIAO, secrets: SEGREDOS }, async (req) => {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Entre na sua conta.');
  const bid = String(req.data?.barbeariaId || '');
  const agId = String(req.data?.agendamentoId || '');
  if (!bid || !agId) throw new HttpsError('invalid-argument', 'Agendamento não informado.');
  const [bSnap, aSnap] = await Promise.all([db.doc(`barbearias/${bid}`).get(), db.doc(`barbearias/${bid}/agendamentos/${agId}`).get()]);
  if (!bSnap.exists || !aSnap.exists) throw new HttpsError('not-found', 'Agendamento não encontrado.');
  const b = bSnap.data(), a = aSnap.data();
  if (a.clienteUid !== req.auth.uid) throw new HttpsError('permission-denied', 'Esse agendamento não é seu.');
  if (a.status !== 'agendado' || a.tipo !== 'atendimento') throw new HttpsError('failed-precondition', 'Esse horário não está mais ativo.');
  if (!a.data || a.data.toMillis() < Date.now()) throw new HttpsError('failed-precondition', 'Esse horário já passou.');
  if (!MODOS.includes(b.pagamentoApp) || b.pagamentoApp === 'desligado' || !b.mpConectado) {
    throw new HttpsError('failed-precondition', 'Essa barbearia não recebe pagamento pelo app.');
  }
  if (a.pagamento?.status === 'aprovado') throw new HttpsError('already-exists', 'Esse horário já está pago.');
  // preço sempre do cadastro do serviço (nunca do app)
  const sv = a.servicoId ? await db.doc(`barbearias/${bid}/servicos/${a.servicoId}`).get() : null;
  const preco = Math.round(Number(sv?.exists ? sv.data().preco : NaN) * 100) / 100;
  if (!Number.isFinite(preco) || preco <= 0) throw new HttpsError('failed-precondition', 'O serviço está sem preço cadastrado. Pague na barbearia.');
  const comissao = Math.min(COMISSAO_BARBERBILLS, preco - 0.01);

  const token = await tokenDaBarbearia(bid);
  const quando = a.data.toDate().toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
  const expira = new Date(Date.now() + PRAZO_PAGAMENTO_MIN * 60000);
  const pref = await mpFetch('/checkout/preferences', {
    token,
    metodo: 'POST',
    idem: `pref-${bid}-${agId}-${Math.floor(Date.now() / 60000)}`,
    corpo: {
      items: [{
        id: String(a.servicoId),
        title: `${a.servicoNome || 'Atendimento'} — ${b.nome || 'Barbearia'} (${quando})`.slice(0, 250),
        quantity: 1,
        unit_price: preco,
        currency_id: 'BRL',
      }],
      payer: req.auth.token.email ? { email: req.auth.token.email } : undefined,
      external_reference: referencia(bid, agId),
      notification_url: `${BASE_FUNCOES}/mpWebhook?bid=${encodeURIComponent(bid)}&source_news=webhooks`,
      back_urls: {
        success: `${SITE}/pagamento.html?r=ok`,
        pending: `${SITE}/pagamento.html?r=pendente`,
        failure: `${SITE}/pagamento.html?r=falhou`,
      },
      auto_return: 'approved',
      marketplace_fee: comissao,
      statement_descriptor: 'BARBEARIA',
      expires: true,
      expiration_date_to: expira.toISOString(),
      date_of_expiration: expira.toISOString(),
    },
  });
  await aSnap.ref.update({
    pagamento: {
      status: a.pagamento?.status === 'pendente' ? 'pendente' : 'iniciado',
      valor: preco,
      preferenciaId: pref.id,
      criadoEm: Timestamp.now(),
    },
  });
  return { url: pref.init_point, valor: preco };
});

/** Busca o pagamento no Mercado Pago (com o token da barbearia) e grava no agendamento. */
async function aplicarPagamento(bid, pag) {
  const ref = String(pag.external_reference || '');
  const partes = ref.split(':');
  if (partes.length !== 3 || partes[0] !== 'bb' || partes[1] !== bid) {
    logger.warn('pagamento com referência de outra barbearia ignorado', bid, ref);
    return null;
  }
  const agRef = db.doc(`barbearias/${bid}/agendamentos/${partes[2]}`);
  const status = statusInterno(pag.status);
  let estornar = false;
  await db.runTransaction(async (t) => {
    const s = await t.get(agRef);
    if (!s.exists) return;
    const atual = s.data().pagamento || {};
    // um pagamento aprovado não é rebaixado por notificação de outra tentativa recusada
    if (atual.status === 'aprovado' && String(atual.mpPaymentId) !== String(pag.id) && status !== 'aprovado') return;
    if (atual.status === 'estornado' && status === 'aprovado' && String(atual.mpPaymentId) === String(pag.id)) return;
    t.update(agRef, {
      pagamento: {
        ...atual,
        status,
        valor: Number(pag.transaction_amount || atual.valor || 0),
        mpPaymentId: String(pag.id),
        metodo: pag.payment_type_id || '',
        atualizadoEm: Timestamp.now(),
        ...(status === 'aprovado' ? { aprovadoEm: pag.date_approved ? Timestamp.fromDate(new Date(pag.date_approved)) : Timestamp.now() } : {}),
      },
    });
    // pago depois que o horário já foi cancelado → devolve
    if (status === 'aprovado' && ['cancelado', 'recusado'].includes(s.data().status)) estornar = true;
  });
  if (estornar) await estornar_(bid, agRef.id, pag.id, 'pago após o cancelamento');
  return status;
}

async function conferirPorReferencia(bid, agId) {
  const token = await tokenDaBarbearia(bid);
  const r = await mpFetch(`/v1/payments/search?sort=date_created&criteria=desc&external_reference=${encodeURIComponent(referencia(bid, agId))}`, { token });
  const lista = r.results || [];
  const melhor = lista.find((p) => p.status === 'approved') || lista[0];
  if (!melhor) return null;
  return aplicarPagamento(bid, melhor);
}

exports.mpConferirPagamento = onCall({ region: REGIAO, secrets: SEGREDOS }, async (req) => {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Entre na sua conta.');
  const bid = String(req.data?.barbeariaId || '');
  const agId = String(req.data?.agendamentoId || '');
  const a = await db.doc(`barbearias/${bid}/agendamentos/${agId}`).get();
  if (!a.exists) throw new HttpsError('not-found', 'Agendamento não encontrado.');
  const b = await db.doc(`barbearias/${bid}`).get();
  if (a.data().clienteUid !== req.auth.uid && b.data()?.donoUid !== req.auth.uid) throw new HttpsError('permission-denied', 'Sem acesso.');
  const status = await conferirPorReferencia(bid, agId);
  return { status: status || a.data().pagamento?.status || 'sem pagamento' };
});

// ---------- 3) aviso do Mercado Pago ----------
function assinaturaValida(req, dataId) {
  const segredo = MP_WEBHOOK_SECRET.value().trim();
  if (!segredo || segredo === '-') return true; // assinatura não configurada: o pagamento é sempre conferido na API
  const partes = Object.fromEntries(String(req.headers['x-signature'] || '').split(',').map((p) => p.split('=').map((x) => x.trim())));
  const requestId = String(req.headers['x-request-id'] || '');
  if (!partes.ts || !partes.v1 || !requestId) return false;
  const id = /^[a-z0-9]+$/i.test(dataId) ? dataId.toLowerCase() : dataId;
  const canon = `id:${id};request-id:${requestId};ts:${partes.ts};`;
  const esperado = crypto.createHmac('sha256', segredo).update(canon).digest('hex');
  return esperado.length === partes.v1.length && crypto.timingSafeEqual(Buffer.from(esperado), Buffer.from(partes.v1));
}

exports.mpWebhook = onRequest({ region: REGIAO, secrets: SEGREDOS }, async (req, res) => {
  const bid = String(req.query.bid || '');
  const tipo = String(req.query.type || req.query.topic || req.body?.type || '');
  const dataId = String(req.query['data.id'] || req.query.id || req.body?.data?.id || '');
  if (!bid || !dataId || !/^[\w-]+$/.test(bid)) return res.status(200).send('ignorado');
  if (tipo !== 'payment') return res.status(200).send('ok');
  if (!assinaturaValida(req, dataId)) {
    logger.warn('webhook MP com assinatura inválida', bid, dataId);
    return res.status(401).send('assinatura inválida');
  }
  try {
    const token = await tokenDaBarbearia(bid);
    const pag = await mpFetch(`/v1/payments/${encodeURIComponent(dataId)}`, { token });
    await aplicarPagamento(bid, pag);
    return res.status(200).send('ok');
  } catch (e) {
    logger.error('mpWebhook', bid, dataId, e.message);
    return res.status(e.status === 404 ? 200 : 500).send('erro'); // 500 → o Mercado Pago tenta de novo
  }
});

// ---------- 4) estorno automático ----------
async function estornar_(bid, agId, paymentId, motivo) {
  const token = await tokenDaBarbearia(bid);
  const r = await mpFetch(`/v1/payments/${paymentId}/refunds`, { token, metodo: 'POST', corpo: {}, idem: `estorno-${bid}-${agId}-${paymentId}` });
  await db.doc(`barbearias/${bid}/agendamentos/${agId}`).update({
    'pagamento.status': 'estornado',
    'pagamento.estornoId': String(r.id || ''),
    'pagamento.estornadoEm': Timestamp.now(),
    'pagamento.motivoEstorno': motivo,
  });
  logger.info('estorno feito', bid, agId, paymentId);
}

exports.mpEstornoAutomatico = onDocumentUpdated({ document: 'barbearias/{bid}/agendamentos/{id}', region: REGIAO, secrets: SEGREDOS }, async (ev) => {
  const antes = ev.data.before.data() || {}, depois = ev.data.after.data() || {};
  if (antes.status === depois.status || !['cancelado', 'recusado'].includes(depois.status)) return;
  const pg = depois.pagamento || {};
  if (pg.status !== 'aprovado' || !pg.mpPaymentId) return;
  try {
    await estornar_(ev.params.bid, ev.params.id, pg.mpPaymentId, depois.status === 'recusado' ? 'horário recusado' : `cancelado por ${depois.canceladoPor || 'barbearia'}`);
  } catch (e) {
    logger.error('estorno automático falhou', ev.params.bid, ev.params.id, e.message);
    await ev.data.after.ref.update({ 'pagamento.estornoErro': e.message.slice(0, 200) });
  }
});

// ---------- 5) pagamento obrigatório não feito → libera o horário ----------
exports.mpPagamentosVencidos = onSchedule({ schedule: 'every 10 minutes', timeZone: 'America/Sao_Paulo', region: REGIAO, secrets: SEGREDOS }, async () => {
  const limite = Date.now() - PRAZO_PAGAMENTO_MIN * 60000;
  const snap = await db.collectionGroup('agendamentos').where('pagamentoExigido', '==', true).where('status', '==', 'agendado').get();
  for (const d of snap.docs) {
    const a = d.data();
    if (a.pagamento?.status === 'aprovado') continue;
    const criado = a.criadoEm ? a.criadoEm.toMillis() : 0;
    if (!criado || criado > limite) continue;
    const bid = d.ref.parent.parent.id;
    const barb = (await db.doc(`barbearias/${bid}`).get()).data() || {};
    if (!barb.mpConectado || barb.pagamentoApp !== 'obrigatorio') continue; // sem conexão: não cancela ninguém
    try {
      const st = await conferirPorReferencia(bid, d.id).catch(() => null);
      if (st === 'aprovado' || st === 'pendente') continue; // Pix em processamento ainda pode cair
    } catch (_) {}
    const lote = db.batch();
    lote.update(d.ref, {
      status: 'cancelado',
      canceladoEm: FieldValue.serverTimestamp(),
      canceladoPor: 'sistema',
      motivoCancelamento: `Pagamento não feito em ${PRAZO_PAGAMENTO_MIN} minutos`,
      historico: FieldValue.arrayUnion({ acao: 'cancelado', por: 'sistema (pagamento não feito)', em: Timestamp.now() }),
    });
    lote.delete(db.doc(`barbearias/${bid}/ocupados/${d.id}`));
    if (a.data && a.fim) {
      const passo = 5 * 60000;
      const ini = Math.floor(a.data.toMillis() / passo), fim = Math.floor((a.fim.toMillis() - 1) / passo);
      for (let i = ini; i <= fim; i++) lote.delete(db.doc(`barbearias/${bid}/travas/${a.profissionalId}_${i}`));
    }
    await lote.commit();
    logger.info('horário liberado por falta de pagamento', bid, d.id);
  }
});
