// BarberBills — validação das assinaturas do Google Play no servidor e limite de barbeiros por plano.
// O app só grava o token da compra em "compras/{id}". Aqui o token é conferido na
// Google Play Developer API; só então a barbearia (ou o barbeiro) recebe "assinaturaAte".
// As regras do Firestore impedem o app de mexer nesses campos.
const { onDocumentCreated, onDocumentWritten, onDocumentUpdated } = require('firebase-functions/v2/firestore');
const { onMessagePublished } = require('firebase-functions/v2/pubsub');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { logger } = require('firebase-functions');
const admin = require('firebase-admin');
const { google } = require('googleapis');
const crypto = require('crypto');

admin.initializeApp();
const db = admin.firestore();
const email = require('./email'); // depois do initializeApp
const PACOTE = 'com.barberbill.pro';
const TOPICO = 'play-billing'; // tópico Pub/Sub das notificações em tempo real (RTDN) do Play Console

// Produtos do Google Play → plano. "limite" = barbeiros ativos permitidos.
const PLANOS = {
  bb_basic_mensal: { tipo: 'barbearia', plano: 'basic', ciclo: 'mensal', limite: 1 },
  bb_basic_anual: { tipo: 'barbearia', plano: 'basic', ciclo: 'anual', limite: 1 },
  bb_standard_mensal: { tipo: 'barbearia', plano: 'standard', ciclo: 'mensal', limite: 3 },
  bb_standard_anual: { tipo: 'barbearia', plano: 'standard', ciclo: 'anual', limite: 3 },
  bb_premium_mensal: { tipo: 'barbearia', plano: 'premium', ciclo: 'mensal', limite: 10 },
  bb_premium_anual: { tipo: 'barbearia', plano: 'premium', ciclo: 'anual', limite: 10 },
  bb_premium_wa_mensal: { tipo: 'barbearia', plano: 'premium_wa', ciclo: 'mensal', limite: 10 },
  bb_premium_wa_anual: { tipo: 'barbearia', plano: 'premium_wa', ciclo: 'anual', limite: 10 },
  bb_barbeiro_mensal: { tipo: 'barbeiro', plano: 'barbeiro', ciclo: 'mensal' },
  bb_barbeiro_anual: { tipo: 'barbeiro', plano: 'barbeiro', ciclo: 'anual' },
};
const LIMITE_TESTE = 10;
const NOME_PLANO = { basic: 'Basic', standard: 'Standard', premium: 'Premium', premium_wa: 'Premium + WhatsApp', barbeiro: 'Barbeiro' };
const EVENTOS = {
  1: 'Assinatura recuperada', 2: 'Renovação paga', 3: 'Assinatura cancelada (vale até o vencimento)', 4: 'Assinatura contratada',
  5: 'Pagamento recusado: assinatura suspensa', 6: 'Período de carência (pagamento pendente)', 7: 'Assinatura reativada',
  8: 'Preço alterado', 9: 'Renovação adiada', 10: 'Assinatura pausada', 11: 'Pausa agendada', 12: 'Assinatura revogada',
  13: 'Assinatura expirada', 20: 'Pagamento pendente cancelado',
};

const hash = (t) => crypto.createHash('sha256').update(t).digest('hex');
const ts = (ms) => admin.firestore.Timestamp.fromMillis(ms);

async function api() {
  const auth = new google.auth.GoogleAuth({ scopes: ['https://www.googleapis.com/auth/androidpublisher'] });
  return google.androidpublisher({ version: 'v3', auth });
}

// Situação real da assinatura no Google.
async function consultar(token) {
  const play = await api();
  const { data } = await play.purchases.subscriptionsv2.get({ packageName: PACOTE, token });
  const itens = data.lineItems || [];
  const expira = itens.map((i) => Date.parse(i.expiryTime || 0)).reduce((a, b) => Math.max(a, b), 0);
  const produto = itens[0] && itens[0].productId;
  return {
    estado: data.subscriptionState, // ACTIVE, IN_GRACE_PERIOD, ON_HOLD, PAUSED, CANCELED, EXPIRED, PENDING...
    expira,
    produto,
    renova: !!(itens[0] && itens[0].autoRenewingPlan && itens[0].autoRenewingPlan.autoRenewEnabled),
    reconhecida: data.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED',
    tokenAnterior: data.linkedPurchaseToken || null,
    teste: !!data.testPurchase,
  };
}

// Libera até a data que o Google informa. Cancelada mas ainda dentro do período pago: continua liberada.
function liberadoAte(s) {
  if (['SUBSCRIPTION_STATE_ACTIVE', 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD', 'SUBSCRIPTION_STATE_CANCELED'].includes(s.estado)) {
    return s.expira;
  }
  return 0; // pendente, suspensa (ON_HOLD), pausada ou expirada: sem acesso pago
}

// Grava a assinatura no dono certo (barbearia ou conta do barbeiro) e registra o evento no histórico.
async function aplicar(alvo, token, s, descricao) {
  const ate = liberadoAte(s);
  const p = PLANOS[s.produto] || { plano: s.produto, ciclo: '' };
  const dados = {
    assinaturaAte: ate ? ts(ate) : ts(Date.now() - 1000),
    assinaturaOrigem: 'google_play',
    assinaturaPlano: p.plano || null,
    assinaturaCiclo: p.ciclo || null,
    assinaturaProduto: s.produto || null,
    assinaturaStatus: s.estado,
    assinaturaRenova: s.renova,
    assinaturaTokenId: hash(token).slice(0, 20),
    assinaturaVerificadaEm: admin.firestore.FieldValue.serverTimestamp(),
  };
  const ref = alvo.tipo === 'barbeiro' ? db.collection('barbeiros').doc(alvo.uid) : db.collection('barbearias').doc(alvo.barbeariaId);
  if (alvo.tipo === 'barbeiro') {
    await ref.set(dados, { merge: true });
  } else {
    await ref.update(dados);
  }
  await ref.collection('assinatura_eventos').add({
    descricao: descricao || 'Assinatura conferida no Google Play',
    plano: `${NOME_PLANO[p.plano] || p.plano || ''} ${p.ciclo || ''}`.trim(),
    estado: s.estado,
    validoAte: ate ? ts(ate) : null,
    em: admin.firestore.FieldValue.serverTimestamp(),
  });
  if (alvo.tipo !== 'barbeiro') await aplicarLimite(alvo.barbeariaId);
}

// Limite do plano: barbeiros ativos além do permitido ficam inativos (os dados são mantidos).
// A mesma pessoa (mesmo e-mail) conta uma vez só.
function limiteDe(b) {
  const agora = Date.now();
  const pago = b.assinaturaAte && b.assinaturaAte.toMillis() > agora;
  if (pago) {
    const p = Object.values(PLANOS).find((x) => x.tipo === 'barbearia' && x.plano === b.assinaturaPlano);
    if (p) return p.limite;
    if (b.assinaturaPlano === 'mensal' || b.assinaturaPlano === 'anual') return 10;
    return 10;
  }
  if (b.trialAte && b.trialAte.toMillis() > agora) return LIMITE_TESTE;
  return null; // vencida: as regras já deixam só para consulta
}

async function aplicarLimite(barbeariaId, ultimoId) {
  const bref = db.collection('barbearias').doc(barbeariaId);
  const b = (await bref.get()).data() || {};
  if (b.demo) return;
  const limite = limiteDe(b);
  if (limite == null) return;
  const profs = (await bref.collection('profissionais').get()).docs
    .filter((d) => d.data().ativo !== false)
    // quem acabou de ser cadastrado/reativado vai por último (é ele que fica inativo se passar do limite)
    .sort((x, y) => (x.id === ultimoId) - (y.id === ultimoId)
      || (x.data().criadoEm?.toMillis?.() || 0) - (y.data().criadoEm?.toMillis?.() || 0) || x.id.localeCompare(y.id));
  const vistos = new Set();
  const lote = db.batch();
  let mudou = false;
  for (const d of profs) {
    const chave = (d.data().email || '').trim().toLowerCase() || `id:${d.id}`;
    if (vistos.has(chave)) continue; // mesma pessoa cadastrada duas vezes não conta de novo
    if (vistos.size >= limite) {
      lote.update(d.ref, { ativo: false, bloqueadoPlano: true, bloqueadoEm: admin.firestore.FieldValue.serverTimestamp() });
      mudou = true;
      continue;
    }
    vistos.add(chave);
  }
  if (mudou) await lote.commit();
}

// 1) O app registrou uma compra: conferir e liberar.
exports.validarCompra = onDocumentCreated('compras/{id}', async (event) => {
  const c = event.data.data();
  const ref = event.data.ref;
  try {
    const p = PLANOS[c.produto];
    if (!p) throw new Error('produto desconhecido');
    const tipo = c.tipo || 'barbearia';
    if (p.tipo !== tipo) throw new Error('produto não corresponde ao tipo da compra');
    let alvo;
    if (tipo === 'barbeiro') {
      alvo = { tipo, uid: c.uid };
    } else {
      const barb = await db.collection('barbearias').doc(c.barbeariaId).get();
      if (!barb.exists || barb.data().donoUid !== c.uid) throw new Error('compra não pertence ao dono da barbearia');
      alvo = { tipo, barbeariaId: c.barbeariaId };
    }
    const vinc = db.collection('assinaturasPlay').doc(hash(c.token));
    const atual = await vinc.get();
    if (atual.exists) {
      const a = atual.data();
      if ((a.tipo || 'barbearia') !== tipo || (tipo === 'barbeiro' ? a.uid !== c.uid : a.barbeariaId !== c.barbeariaId)) {
        throw new Error('assinatura já usada por outra conta');
      }
    }
    const s = await consultar(c.token);
    if (!s.reconhecida && s.estado === 'SUBSCRIPTION_STATE_ACTIVE') {
      const play = await api();
      await play.purchases.subscriptions.acknowledge({ packageName: PACOTE, subscriptionId: s.produto, token: c.token });
    }
    await vinc.set({ ...alvo, token: c.token, produto: s.produto, atualizadoEm: Date.now() });
    if (s.tokenAnterior) await db.collection('assinaturasPlay').doc(hash(s.tokenAnterior)).set({ substituidoPor: hash(c.token) }, { merge: true });
    await aplicar(alvo, c.token, s, atual.exists ? 'Assinatura restaurada' : 'Assinatura contratada');
    await ref.update({ validacao: 'ok', estado: s.estado, expira: s.expira, teste: s.teste, token: admin.firestore.FieldValue.delete() });
  } catch (e) {
    logger.error('validarCompra', e);
    await ref.update({ validacao: 'erro', erro: String(e.message || e) });
  }
});

// 2) Notificações do Google (renovou, cancelou, pagamento recusado, expirou...).
exports.notificacaoPlay = onMessagePublished(TOPICO, async (event) => {
  const msg = event.data.message.json || {};
  const n = msg.subscriptionNotification;
  if (!n || !n.purchaseToken) return;
  const vinc = await db.collection('assinaturasPlay').doc(hash(n.purchaseToken)).get();
  if (!vinc.exists || (!vinc.data().barbeariaId && !vinc.data().uid)) {
    logger.warn('notificação de token desconhecido', n.notificationType);
    return;
  }
  const v = vinc.data();
  const alvo = v.tipo === 'barbeiro' ? { tipo: 'barbeiro', uid: v.uid } : { tipo: 'barbearia', barbeariaId: v.barbeariaId };
  const s = await consultar(n.purchaseToken);
  await aplicar(alvo, n.purchaseToken, s, EVENTOS[n.notificationType] || `Aviso do Google Play (${n.notificationType})`);
  await vinc.ref.update({ ultimoEvento: n.notificationType, atualizadoEm: Date.now() });
});

// 3) Conferência diária de todas as assinaturas (caso alguma notificação se perca).
exports.conferirAssinaturas = onSchedule({ schedule: 'every day 04:00', timeZone: 'America/Sao_Paulo' }, async () => {
  const snap = await db.collection('assinaturasPlay').where('token', '!=', null).get();
  for (const d of snap.docs) {
    if (d.data().substituidoPor) continue;
    try {
      const v = d.data();
      const alvo = v.tipo === 'barbeiro' ? { tipo: 'barbeiro', uid: v.uid } : { tipo: 'barbearia', barbeariaId: v.barbeariaId };
      const s = await consultar(v.token);
      const antes = alvo.tipo === 'barbeiro'
        ? (await db.collection('barbeiros').doc(v.uid).get()).data() || {}
        : (await db.collection('barbearias').doc(v.barbeariaId).get()).data() || {};
      // só registra no histórico se algo mudou
      const mudou = antes.assinaturaStatus !== s.estado || (antes.assinaturaAte && antes.assinaturaAte.toMillis() !== liberadoAte(s));
      if (mudou) await aplicar(alvo, v.token, s, 'Conferência diária: situação atualizada');
    } catch (e) {
      logger.error('conferir', d.id, e.message);
    }
  }
});

// 4) Limite de barbeiros no servidor: ao cadastrar/reativar um barbeiro acima do plano, ele fica inativo.
exports.limiteBarbeiros = onDocumentWritten('barbearias/{bid}/profissionais/{pid}', async (event) => {
  const depois = event.data.after.exists ? event.data.after.data() : null;
  const antes = event.data.before.exists ? event.data.before.data() : null;
  if (!depois || depois.ativo === false) return;
  if (antes && antes.ativo !== false && antes.email === depois.email) return; // nada que mude a contagem
  await aplicarLimite(event.params.bid, event.params.pid);
});

// 5) Aviso no celular do cliente quando o barbeiro (ou a barbearia) aceita ou recusa o agendamento.
exports.avisarCliente = onDocumentUpdated('barbearias/{bid}/agendamentos/{id}', async (event) => {
  const a = event.data.before.data() || {};
  const d = event.data.after.data() || {};
  if (!d.clienteUid) return;
  const aceitou = d.resposta === 'aceito' && a.resposta !== 'aceito';
  const recusou = d.status === 'recusado' && a.status !== 'recusado';
  if (!aceitou && !recusou) return;
  const user = (await db.collection('users').doc(d.clienteUid).get()).data() || {};
  const tokens = (user.fcmTokens || []).filter(Boolean);
  if (!tokens.length) return;
  const barb = (await db.collection('barbearias').doc(event.params.bid).get()).data() || {};
  const quando = d.data.toDate().toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo', weekday: 'short', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
  const barbeiro = String(d.profissionalNome || 'O barbeiro').split(' ')[0];
  const title = aceitou ? `${barbeiro} aceitou seu horário ✅` : `${barbeiro} não pôde aceitar seu horário`;
  const body = aceitou
    ? `${d.servicoNome || 'Atendimento'} · ${quando} · ${barb.nome || ''}`
    : `${d.servicoNome || 'Atendimento'} · ${quando}${d.motivoRecusa ? ' — ' + d.motivoRecusa : ''}. Agende outro horário pelo app.`;
  const r = await admin.messaging().sendEachForMulticast({
    tokens,
    notification: { title, body },
    data: { tipo: aceitou ? 'aceito' : 'recusado', barbeariaId: event.params.bid, agendamentoId: event.params.id },
    android: { priority: 'high', notification: { sound: 'default' } },
  });
  // tira da conta os aparelhos que não existem mais
  const invalidos = r.responses.map((x, i) => (!x.success && /registration-token-not-registered|invalid-argument/.test(x.error?.code || '')) ? tokens[i] : null).filter(Boolean);
  if (invalidos.length) await db.collection('users').doc(d.clienteUid).update({ fcmTokens: admin.firestore.FieldValue.arrayRemove(...invalidos) });
});

// 5a) Avisos no celular do DONO da barbearia: novo agendamento feito por um cliente e pacote vendido.
// (O app do dono guarda o endereço do aparelho em users/{uid}.fcmTokens, igual ao do cliente.)
async function avisarDono(bid, title, body, data) {
  const barb = (await db.collection('barbearias').doc(bid).get()).data() || {};
  if (!barb.donoUid) return;
  const user = (await db.collection('users').doc(barb.donoUid).get()).data() || {};
  const tokens = (user.fcmTokens || []).filter(Boolean);
  if (!tokens.length) return;
  const r = await admin.messaging().sendEachForMulticast({
    tokens,
    notification: { title, body },
    data: { ...data, barbeariaId: bid },
    android: { priority: 'high', notification: { sound: 'default' } },
  });
  const invalidos = r.responses.map((x, i) => (!x.success && /registration-token-not-registered|invalid-argument/.test(x.error?.code || '')) ? tokens[i] : null).filter(Boolean);
  if (invalidos.length) await db.collection('users').doc(barb.donoUid).update({ fcmTokens: admin.firestore.FieldValue.arrayRemove(...invalidos) });
}

exports.avisarNovoAgendamento = onDocumentCreated('barbearias/{bid}/agendamentos/{id}', async (event) => {
  const d = event.data.data() || {};
  if (!d.clienteUid || d.tipo === 'bloqueio' || d.origem === 'balcao' || !d.data) return; // só o que o cliente marcou pelo app
  const quando = d.data.toDate().toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo', weekday: 'short', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
  const barbeiro = d.profissionalNome ? ` com ${String(d.profissionalNome).split(' ')[0]}` : '';
  await avisarDono(event.params.bid, 'Novo agendamento 📅',
    `${d.clienteNome || 'Cliente'} · ${d.servicoNome || 'Atendimento'}${barbeiro} · ${quando}`,
    { tipo: 'novo_agendamento', agendamentoId: event.params.id });
});

exports.avisarPacoteVendido = onDocumentWritten('barbearias/{bid}/pacotes_vendidos/{id}', async (event) => {
  const d = event.data.after.exists ? event.data.after.data() : null;
  const a = event.data.before.exists ? event.data.before.data() : null;
  if (!d || d.status !== 'ativo' || (a && a.status === 'ativo')) return; // só na hora em que a venda vira ativa
  const valor = Number(d.valorVenda || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
  await avisarDono(event.params.bid, 'Pacote vendido 🎁',
    `${d.clienteNome || 'Cliente'} · ${d.pacoteNome || 'Pacote'} · ${valor}`,
    { tipo: 'pacote_vendido', vendaId: event.params.id });
});

// 5b) Aceite automático (Empresa › "Aceitar agendamentos automaticamente"): o agendamento feito pelo cliente
// já nasce aceito. A gravação abaixo é a mesma do botão "Aceitar" do app, então o cliente recebe na hora
// a notificação (avisarCliente) e o e-mail de confirmação (emailAgendamento). Vale também para reagendamentos.
exports.aceiteAutomatico = onDocumentWritten('barbearias/{bid}/agendamentos/{id}', async (event) => {
  const d = event.data.after.exists ? event.data.after.data() : null;
  if (!d || !d.clienteUid || d.tipo === 'bloqueio' || !d.data) return;
  if ((d.status || 'agendado') !== 'agendado' || d.confirmado === true || d.origem === 'balcao' || d.resposta === 'recusado') return;
  if (d.data.toMillis() <= Date.now()) return;
  const barb = (await db.collection('barbearias').doc(event.params.bid).get()).data() || {};
  if (barb.aceiteAutomatico !== true) return;
  const agora = admin.firestore.Timestamp.now();
  await db.runTransaction(async (t) => {
    const atual = (await t.get(event.data.after.ref)).data();
    if (!atual || atual.confirmado === true || (atual.status || 'agendado') !== 'agendado') return;
    t.update(event.data.after.ref, {
      confirmado: true,
      resposta: 'aceito',
      respondidoEm: agora,
      respondidoPor: 'automático',
      avisoCliente: true,
      historico: admin.firestore.FieldValue.arrayUnion({ acao: 'aceito', por: 'automático', em: agora }),
    });
  });
});

// 6) Lembretes do agendamento: o cliente escolhe até 3 avisos (users/{uid}.lembretes, em minutos;
// sem escolha = 1 hora antes). A cada 5 minutos o servidor procura os horários que estão chegando.
const LEMBRETE_PADRAO = [60];
const JANELA_MS = 15 * 60 * 1000; // tolerância: avisa se faltar entre (antecedência − 15 min) e a antecedência
const TEXTO_ANTES = { 15: '15 minutos', 30: '30 minutos', 60: '1 hora', 120: '2 horas', 180: '3 horas', 360: '6 horas', 720: '12 horas', 1440: '1 dia', 2880: '2 dias' };
const STATUS_ATIVOS = new Set(['agendado', 'confirmado']);

exports.lembretesAgendamento = onSchedule({ schedule: 'every 5 minutes', timeZone: 'America/Sao_Paulo', secrets: email.SEGREDOS_EMAIL }, async () => {
  const agora = Date.now();
  const snap = await db.collectionGroup('agendamentos')
    .where('data', '>', ts(agora))
    .where('data', '<=', ts(agora + 2880 * 60000 + 60000))
    .get();
  const usuarios = new Map();
  const barbearias = new Map();
  let enviados = 0;
  for (const doc of snap.docs) {
    const d = doc.data();
    if (!d.clienteUid || !STATUS_ATIVOS.has(d.status || 'agendado') || d.resposta === 'recusado') continue;
    const quandoMs = d.data.toMillis();
    const falta = quandoMs - agora;
    if (!usuarios.has(d.clienteUid)) usuarios.set(d.clienteUid, (await db.collection('users').doc(d.clienteUid).get()).data() || null);
    const user = usuarios.get(d.clienteUid);
    if (!user) continue;
    // por onde avisar (o cliente escolhe no app): celular e/ou e-mail
    const tokens = user.lembretesPush === false ? [] : (user.fcmTokens || []).filter(Boolean);
    const porEmail = user.lembretesEmail !== false && email.emailConfigurado();
    if (!tokens.length && !porEmail) continue;
    const escolhidos = Array.isArray(user.lembretes) ? user.lembretes.map(Number).filter((m) => TEXTO_ANTES[m]) : LEMBRETE_PADRAO;
    const jaFoi = new Set(d.lembretesEnviados || []);
    // o lembrete que vale agora: falta no máximo a antecedência escolhida e não passou da tolerância
    const devidos = escolhidos.filter((m) => falta <= m * 60000 && falta > m * 60000 - JANELA_MS && !jaFoi.has(`${quandoMs}:${m}`));
    if (!devidos.length) continue;
    const m = Math.min(...devidos);
    const bid = doc.ref.parent.parent.id;
    if (!barbearias.has(bid)) barbearias.set(bid, (await db.collection('barbearias').doc(bid).get()).data() || {});
    const barb = barbearias.get(bid);
    const hora = d.data.toDate().toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo', hour: '2-digit', minute: '2-digit' });
    const dia = d.data.toDate().toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo', weekday: 'short', day: '2-digit', month: '2-digit' });
    const barbeiro = String(d.profissionalNome || '').split(' ')[0];
    const title = m >= 1440 ? `Lembrete: seu horário é ${dia} às ${hora} 💈` : `Lembrete: seu horário é em ${TEXTO_ANTES[m]} (${hora}) 💈`;
    const body = [d.servicoNome || 'Atendimento', barbeiro && `com ${barbeiro}`, barb.nome, barb.endereco].filter(Boolean).join(' · ');
    // marca todos os devidos como enviados antes de avisar (não manda dois avisos juntos nem repete)
    try {
      await doc.ref.update({ lembretesEnviados: admin.firestore.FieldValue.arrayUnion(...devidos.map((x) => `${quandoMs}:${x}`)) });
    } catch (e) {
      logger.error('lembrete não marcado', doc.ref.path, e.message);
      continue;
    }
    if (tokens.length) {
      try {
        const r = await admin.messaging().sendEachForMulticast({
          tokens,
          notification: { title, body },
          data: { tipo: 'lembrete', barbeariaId: bid, agendamentoId: doc.id },
          android: { priority: 'high', notification: { sound: 'default' } },
        });
        enviados += r.successCount;
        const invalidos = r.responses.map((x, i) => (!x.success && /registration-token-not-registered|invalid-argument/.test(x.error?.code || '')) ? tokens[i] : null).filter(Boolean);
        if (invalidos.length) {
          await db.collection('users').doc(d.clienteUid).update({ fcmTokens: admin.firestore.FieldValue.arrayRemove(...invalidos) });
          user.fcmTokens = (user.fcmTokens || []).filter((t) => !invalidos.includes(t));
        }
      } catch (e) {
        logger.error('lembrete não enviado', doc.ref.path, e.message);
      }
    }
    if (porEmail) {
      try {
        if (await email.enviarLembreteEmail({ uid: d.clienteUid, user, d, barb, textoAntes: m >= 1440 ? '' : TEXTO_ANTES[m] })) enviados += 1;
      } catch (e) {
        logger.error('lembrete por e-mail não enviado', doc.ref.path, e.message);
      }
    }
  }
  if (enviados) logger.info(`lembretes enviados: ${enviados}`);
});

// Pagamento antecipado pelo app (Mercado Pago)
Object.assign(exports, require('./mercadopago'));
Object.assign(exports, require('./whatsapp'));

// E-mail de confirmação do agendamento (lembretes por e-mail saem no agendador acima)
exports.emailAgendamento = email.emailAgendamento;
