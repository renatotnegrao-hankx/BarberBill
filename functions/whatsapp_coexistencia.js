// Coexistência: número que continua no app WhatsApp Business do celular e também no BarberBills.
// Só leitura dos dados que a Meta manda (sem banco nem rede), para poder testar.

/** Número da conta que está no app do celular. Na dúvida (mais de um), não escolhe. */
function escolherNumero(lista) {
  const l = Array.isArray(lista) ? lista : [];
  const noApp = l.filter((n) => n.is_on_biz_app === true);
  if (noApp.length === 1) return String(noApp[0].id);
  return !noApp.length && l.length === 1 ? String(l[0].id) : null;
}

function textoDaMensagem(m) {
  if (m.type === 'text') return m.text?.body || '';
  if (m.type === 'interactive') return m.interactive?.button_reply?.title || m.interactive?.list_reply?.title || '';
  if (m.type === 'button') return m.button?.text || '';
  if (m.type === 'location') return '[localização enviada]';
  return `[${m.type} recebido]`;
}

const digitos = (s) => String(s || '').replace(/\D/g, '');

function contatosDaAgenda(v) {
  return (v?.state_sync || [])
    .filter((c) => c.type === 'contact' && c.action === 'add')
    .map((c) => ({ numero: digitos(c.contact?.phone_number), nome: String(c.contact?.full_name || c.contact?.first_name || '').trim() }))
    .filter((c) => c.numero && c.nome);
}

/** [{ numero, msgs: [{ id, doc, texto, deAdmin, ms }] }], da mais antiga para a mais nova.
 *  Se a barbearia não quis compartilhar o histórico, a Meta manda só um erro (2593109): volta vazio. */
function conversasDoHistorico(v) {
  const barbearia = digitos(v?.metadata?.display_phone_number);
  const r = [];
  for (const h of v?.history || []) {
    for (const t of h.threads || []) {
      const msgs = [];
      let numero = digitos(t.id) || digitos(t.context?.wa_id);
      for (const m of t.messages || []) {
        const deAdmin = !!barbearia && digitos(m.from) === barbearia;
        if (!numero) numero = digitos(deAdmin ? m.to : m.from);
        const texto = m.type === 'media_placeholder' ? '[mídia]' : textoDaMensagem(m).trim();
        const ms = Number(m.timestamp) * 1000;
        if (!m.id || !texto || !(ms > 0)) continue;
        // o mesmo id gera o mesmo documento: se a Meta repetir o aviso, nada duplica
        msgs.push({ id: String(m.id), doc: `h_${Buffer.from(String(m.id)).toString('base64url')}`, texto, deAdmin, ms });
      }
      msgs.sort((a, b) => a.ms - b.ms);
      if (numero && numero !== barbearia && msgs.length) r.push({ numero, msgs });
    }
  }
  return r;
}

module.exports = { escolherNumero, textoDaMensagem, contatosDaAgenda, conversasDoHistorico };
