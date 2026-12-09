// BarberBills — e-mails ao cliente: confirmação do agendamento (ao agendar e ao reagendar)
// e o envio dos lembretes por e-mail (chamado pelo agendador de lembretes em index.js).
//
// O e-mail sai por SMTP (Gmail com "senha de app", ou outro provedor). Os dados ficam no
// Secret Manager do Google (tool/email/configurar.sh). Enquanto não estiver configurado
// (segredos com "-"), nada é enviado e nada quebra.
//
// O cliente escolhe no app (Perfil › Lembretes e e-mails):
//   users/{uid}.emailConfirmacao  (padrão: sim) — e-mail ao agendar/reagendar
//   users/{uid}.lembretesEmail    (padrão: sim) — lembretes por e-mail
//   users/{uid}.lembretesPush     (padrão: sim) — lembretes por notificação no celular
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const { defineSecret } = require('firebase-functions/params');
const { logger } = require('firebase-functions');
const admin = require('firebase-admin');
const nodemailer = require('nodemailer');

if (!admin.apps.length) admin.initializeApp();
const db = admin.firestore();

const SMTP_HOST = defineSecret('SMTP_HOST'); // ex.: smtp.gmail.com
const SMTP_USER = defineSecret('SMTP_USER'); // e-mail que envia
const SMTP_PASS = defineSecret('SMTP_PASS'); // senha de app
const SEGREDOS_EMAIL = [SMTP_HOST, SMTP_USER, SMTP_PASS];
const TZ = 'America/Sao_Paulo';
const SITE = 'https://barberbills.com.br';

const configurado = () => {
  try {
    return SMTP_USER.value() && SMTP_USER.value() !== '-' && SMTP_PASS.value() && SMTP_PASS.value() !== '-';
  } catch (_) {
    return false;
  }
};

let _transporte = null;
function transporte() {
  if (!_transporte) {
    const host = SMTP_HOST.value() && SMTP_HOST.value() !== '-' ? SMTP_HOST.value() : 'smtp.gmail.com';
    _transporte = nodemailer.createTransport({
      host,
      port: 465,
      secure: true,
      auth: { user: SMTP_USER.value(), pass: SMTP_PASS.value() },
    });
  }
  return _transporte;
}

const esc = (t) => String(t == null ? '' : t).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

async function emailDoCliente(uid, user) {
  if (user && user.email) return String(user.email).trim();
  try {
    return (await admin.auth().getUser(uid)).email || '';
  } catch (_) {
    return '';
  }
}

function quandoTexto(d) {
  const dt = d.data.toDate();
  const dia = dt.toLocaleDateString('pt-BR', { timeZone: TZ, weekday: 'long', day: '2-digit', month: 'long' });
  const hora = dt.toLocaleTimeString('pt-BR', { timeZone: TZ, hour: '2-digit', minute: '2-digit' });
  return { dia, hora };
}

// Link "Adicionar ao Google Agenda"
function linkAgenda(d, barb) {
  const f = (x) => x.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, '');
  const ini = d.data.toDate();
  const fim = d.fim ? d.fim.toDate() : new Date(ini.getTime() + (Number(d.duracaoMin) || 30) * 60000);
  const p = new URLSearchParams({
    action: 'TEMPLATE',
    text: `${d.servicoNome || 'Atendimento'} — ${barb.nome || 'Barbearia'}`,
    dates: `${f(ini)}/${f(fim)}`,
    details: d.profissionalNome ? `Com ${d.profissionalNome}` : '',
    location: barb.endereco || '',
  });
  return `https://calendar.google.com/calendar/render?${p}`;
}

function montarHtml({ titulo, intro, d, barb, rodape, semBotoes }) {
  const { dia, hora } = quandoTexto(d);
  const linhas = [
    ['Quando', `${dia} às ${hora}`],
    ['Serviço', d.servicoNome || 'Atendimento'],
    ['Barbeiro', d.profissionalNome],
    ['Barbearia', barb.nome],
    ['Endereço', barb.endereco],
  ].filter((l) => l[1]);
  const mapa = barb.endereco ? `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(barb.endereco)}` : '';
  return `<!doctype html><html><body style="margin:0;background:#f3f1ec;font-family:Arial,Helvetica,sans-serif;color:#1d1d1f">
<table width="100%" cellpadding="0" cellspacing="0" style="background:#f3f1ec;padding:24px 0"><tr><td align="center">
<table width="100%" cellpadding="0" cellspacing="0" style="max-width:520px;background:#ffffff;border-radius:16px;overflow:hidden">
<tr><td style="background:#14213d;color:#ffffff;padding:20px 24px;font-size:20px;font-weight:bold">💈 ${esc(barb.nome || 'BarberBills')}</td></tr>
<tr><td style="padding:24px">
<h1 style="margin:0 0 8px;font-size:22px">${esc(titulo)}</h1>
<p style="margin:0 0 18px;color:#555;font-size:15px">${esc(intro)}</p>
<table width="100%" cellpadding="0" cellspacing="0" style="border:1px solid #e6e2d8;border-radius:12px">
${linhas.map((l) => `<tr><td style="padding:10px 14px;color:#777;font-size:13px;width:90px;border-bottom:1px solid #f0ede6">${esc(l[0])}</td><td style="padding:10px 14px;font-size:15px;font-weight:bold;border-bottom:1px solid #f0ede6">${esc(l[1])}</td></tr>`).join('')}
</table>
${semBotoes ? '' : `<p style="margin:20px 0 0">
<a href="${esc(linkAgenda(d, barb))}" style="display:inline-block;background:#c9a227;color:#14213d;text-decoration:none;font-weight:bold;padding:12px 18px;border-radius:10px;margin:0 8px 8px 0">Adicionar à agenda</a>
${mapa ? `<a href="${esc(mapa)}" style="display:inline-block;background:#eef0f5;color:#14213d;text-decoration:none;font-weight:bold;padding:12px 18px;border-radius:10px;margin:0 0 8px 0">Como chegar</a>` : ''}
</p>`}
<p style="margin:16px 0 0;color:#777;font-size:13px">${esc(rodape)}</p>
</td></tr>
<tr><td style="padding:14px 24px;background:#faf9f6;color:#999;font-size:12px">Você recebe este e-mail porque agendou pelo app BarberBills. Para mudar ou desligar os e-mails, abra o app › Perfil › Lembretes e e-mails. <a href="${SITE}" style="color:#999">barberbills.com.br</a></td></tr>
</table></td></tr></table></body></html>`;
}

function montarTexto({ titulo, intro, d, barb, rodape }) {
  const { dia, hora } = quandoTexto(d);
  return [titulo, '', intro, '', `Quando: ${dia} às ${hora}`, `Serviço: ${d.servicoNome || 'Atendimento'}`,
    d.profissionalNome && `Barbeiro: ${d.profissionalNome}`, barb.nome && `Barbearia: ${barb.nome}`, barb.endereco && `Endereço: ${barb.endereco}`,
    '', rodape, '', 'Para mudar ou desligar os e-mails: app BarberBills › Perfil › Lembretes e e-mails.'].filter((x) => x !== undefined && x !== null && x !== false).join('\n');
}

async function enviar(para, assunto, partes, nomeRemetente) {
  const user = SMTP_USER.value();
  await transporte().sendMail({
    from: { name: nomeRemetente || 'BarberBills', address: user },
    to: para,
    subject: assunto,
    text: montarTexto(partes),
    html: montarHtml(partes),
  });
}

// Lembrete por e-mail (usado pelo agendador de lembretes). Devolve true se enviou.
async function enviarLembreteEmail({ uid, user, d, barb, textoAntes }) {
  if (!configurado()) return false;
  if (user.lembretesEmail === false) return false;
  const para = await emailDoCliente(uid, user);
  if (!para) return false;
  const { dia, hora } = quandoTexto(d);
  const nome = String(user.nome || '').split(' ')[0];
  await enviar(para, `Lembrete: seu horário ${textoAntes ? `é em ${textoAntes}` : `é ${dia}`} (${hora}) — ${barb.nome || 'BarberBills'}`, {
    titulo: textoAntes ? `Seu horário é em ${textoAntes}` : 'Lembrete do seu horário',
    intro: `${nome ? nome + ', e' : 'E'}ste é o lembrete do seu horário na ${barb.nome || 'barbearia'}.`,
    d,
    barb,
    rodape: 'Se não puder ir, cancele ou reagende pelo app, para liberar o horário.',
  }, barb.nome);
  return true;
}

// Esperando o barbeiro (ou a barbearia) aceitar: mesma regra do app (lib/core/pendentes.dart).
const aguardandoAceite = (d) => (d.status || 'agendado') === 'agendado' && d.confirmado !== true && d.origem !== 'balcao';

// E-mails do agendamento ao cliente:
// - CONFIRMADO: só depois que o barbeiro/barbearia aceita (ou na hora, se foi a própria barbearia que marcou).
//   Reagendou e foi aceito de novo → e-mail de "reagendado". Um e-mail por dia/horário (emailConfirmacaoEnviado).
// - CANCELADO ou RECUSADO: na hora, por quem quer que tenha cancelado (emailCancelamentoEnviado).
exports.emailAgendamento = onDocumentWritten({ document: 'barbearias/{bid}/agendamentos/{id}', secrets: SEGREDOS_EMAIL }, async (event) => {
  if (!configurado()) return;
  const antes = event.data.before.exists ? event.data.before.data() : null;
  const d = event.data.after.exists ? event.data.after.data() : null;
  if (!d || !d.clienteUid || d.tipo === 'bloqueio' || !d.data) return;
  const ref = event.data.after.ref;
  const status = d.status || 'agendado';
  const caiu = (status === 'cancelado' || status === 'recusado') && !d.emailCancelamentoEnviado
    && (!antes || !['cancelado', 'recusado'].includes(antes.status));
  const chave = String(d.data.toMillis());
  const confirmou = ['agendado', 'confirmado'].includes(status) && d.resposta !== 'recusado' && !aguardandoAceite(d)
    && d.emailConfirmacaoEnviado !== chave && d.data.toMillis() > Date.now();
  if (!caiu && !confirmou) return;

  // marca antes de enviar: evita e-mail repetido se a função rodar duas vezes
  const reagendado = confirmou && !!d.emailConfirmacaoEnviado;
  await ref.update(caiu ? { emailCancelamentoEnviado: true } : { emailConfirmacaoEnviado: chave });
  const user = (await db.collection('users').doc(d.clienteUid).get()).data() || {};
  if (user.emailConfirmacao === false) return;
  if (caiu && d.data.toMillis() < Date.now() - 3600000) return; // horário que já passou: sem e-mail
  const para = await emailDoCliente(d.clienteUid, user);
  if (!para) return;
  const barb = (await db.collection('barbearias').doc(event.params.bid).get()).data() || {};
  const { dia, hora } = quandoTexto(d);
  const nome = String(user.nome || '').split(' ')[0];
  const oi = nome ? nome + ', ' : '';
  let assunto, partes;
  if (caiu) {
    const recusado = status === 'recusado';
    const peloCliente = d.canceladoPor === 'cliente';
    assunto = `${recusado ? 'Horário não confirmado' : 'Agendamento cancelado'}: ${dia}, ${hora} — ${barb.nome || 'BarberBills'}`;
    partes = {
      titulo: recusado ? 'Seu horário não pôde ser confirmado' : 'Seu horário foi cancelado',
      intro: recusado
        ? `${oi}o barbeiro não pôde aceitar este horário${d.motivoRecusa ? ` (${d.motivoRecusa})` : ''}.`
        : peloCliente
          ? `${oi}o cancelamento do seu horário foi feito. Confira qual foi:`
          : `${oi}a barbearia cancelou este horário. Confira qual foi:`,
      d,
      barb,
      semBotoes: true,
      rodape: 'O horário está livre. Se quiser, é só agendar outro pelo app.',
    };
  } else {
    assunto = `${reagendado ? 'Horário reagendado' : 'Agendamento confirmado'}: ${dia}, ${hora} — ${barb.nome || 'BarberBills'}`;
    partes = {
      titulo: reagendado ? 'Seu novo horário está confirmado ✅' : 'Seu horário está confirmado ✅',
      intro: `${oi}${reagendado ? 'seu horário mudou e está confirmado. Confira o novo dia e horário:' : 'o seu horário foi confirmado. Confira os dados:'}`,
      d,
      barb,
      rodape: 'Se precisar, cancele ou reagende pelo app, respeitando a antecedência da barbearia.',
    };
  }
  try {
    await enviar(para, assunto, partes, barb.nome);
    logger.info(caiu ? 'e-mail de cancelamento enviado' : 'e-mail de confirmação enviado', event.params.bid, event.params.id);
  } catch (e) {
    logger.error('e-mail não enviado', event.params.id, e.message);
  }
});

module.exports.enviarLembreteEmail = enviarLembreteEmail;
module.exports.SEGREDOS_EMAIL = SEGREDOS_EMAIL;
module.exports.emailConfigurado = configurado;
