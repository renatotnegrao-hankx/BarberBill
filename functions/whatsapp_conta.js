// Liga o horário marcado pelo WhatsApp à conta do app que tem o mesmo telefone.
/** (11) 99611-9090, +55 11 99611-9090 e 5511996119090 viram 11996119090. */
function normalizarTelefone(t) {
  let d = String(t || '').replace(/\D/g, '');
  if (d.length >= 12 && d.startsWith('55')) d = d.slice(2);
  if (d.length === 10) d = d.slice(0, 2) + '9' + d.slice(2); // celular antigo sem o 9
  return d.length === 11 ? d : '';
}

/** uid da única conta com esse telefone; null se nenhuma ou se houver mais de uma (não dá para saber de quem é). */
function contaDoTelefone(usuarios, telefone) {
  const alvo = normalizarTelefone(telefone);
  if (!alvo) return null;
  const achadas = usuarios.filter((u) => normalizarTelefone(u.telefone) === alvo);
  return achadas.length === 1 ? achadas[0].uid : null;
}

module.exports = { normalizarTelefone, contaDoTelefone };
