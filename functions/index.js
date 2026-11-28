// BarberBill — validação das assinaturas do Google Play no servidor.
// O app só grava o token da compra em "compras/{id}". Aqui o token é conferido na
// Google Play Developer API; só então a barbearia recebe "assinaturaAte".
// As regras do Firestore impedem o app de mexer nesses campos.
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { onMessagePublished } = require('firebase-functions/v2/pubsub');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { logger } = require('firebase-functions');
const admin = require('firebase-admin');
const { google } = require('googleapis');
const crypto = require('crypto');

admin.initializeApp();
const db = admin.firestore();
const PACOTE = 'com.barberbill.pro';
const PRODUTOS = { barberbill_pro_mensal: 'mensal', barberbill_pro_anual: 'anual' };
const TOPICO = 'play-billing'; // tópico Pub/Sub das notificações em tempo real (RTDN) do Play Console

const hash = (t) => crypto.createHash('sha256').update(t).digest('hex');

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

async function aplicar(barbeariaId, token, s) {
  const ate = liberadoAte(s);
  await db.collection('barbearias').doc(barbeariaId).update({
    assinaturaAte: ate ? admin.firestore.Timestamp.fromMillis(ate) : admin.firestore.Timestamp.fromMillis(Date.now() - 1000),
    assinaturaOrigem: 'google_play',
    assinaturaPlano: PRODUTOS[s.produto] || s.produto || null,
    assinaturaStatus: s.estado,
    assinaturaRenova: s.renova,
    assinaturaTokenId: hash(token).slice(0, 20),
    assinaturaVerificadaEm: admin.firestore.FieldValue.serverTimestamp(),
  });
}

// 1) O app registrou uma compra: conferir e liberar.
exports.validarCompra = onDocumentCreated('compras/{id}', async (event) => {
  const c = event.data.data();
  const ref = event.data.ref;
  try {
    if (!PRODUTOS[c.produto]) throw new Error('produto desconhecido');
    const barb = await db.collection('barbearias').doc(c.barbeariaId).get();
    if (!barb.exists || barb.data().donoUid !== c.uid) throw new Error('compra não pertence ao dono da barbearia');
    const vinc = db.collection('assinaturasPlay').doc(hash(c.token));
    const atual = await vinc.get();
    if (atual.exists && atual.data().barbeariaId !== c.barbeariaId) throw new Error('assinatura já usada por outra barbearia');
    const s = await consultar(c.token);
    if (!s.reconhecida && s.estado === 'SUBSCRIPTION_STATE_ACTIVE') {
      const play = await api();
      await play.purchases.subscriptions.acknowledge({ packageName: PACOTE, subscriptionId: s.produto, token: c.token });
    }
    await vinc.set({ barbeariaId: c.barbeariaId, uid: c.uid, token: c.token, produto: s.produto, atualizadoEm: Date.now() });
    if (s.tokenAnterior) await db.collection('assinaturasPlay').doc(hash(s.tokenAnterior)).set({ substituidoPor: hash(c.token) }, { merge: true });
    await aplicar(c.barbeariaId, c.token, s);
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
  if (!vinc.exists || !vinc.data().barbeariaId) {
    logger.warn('notificação de token desconhecido', n.notificationType);
    return;
  }
  const s = await consultar(n.purchaseToken);
  await aplicar(vinc.data().barbeariaId, n.purchaseToken, s);
  await vinc.ref.update({ ultimoEvento: n.notificationType, atualizadoEm: Date.now() });
});

// 3) Conferência diária de todas as assinaturas (caso alguma notificação se perca).
exports.conferirAssinaturas = onSchedule({ schedule: 'every day 04:00', timeZone: 'America/Sao_Paulo' }, async () => {
  const snap = await db.collection('assinaturasPlay').where('token', '!=', null).get();
  for (const d of snap.docs) {
    if (d.data().substituidoPor) continue;
    try {
      const s = await consultar(d.data().token);
      await aplicar(d.data().barbeariaId, d.data().token, s);
    } catch (e) {
      logger.error('conferir', d.id, e.message);
    }
  }
});
