// Encerramento da conversa quando o cliente não responde ao atendente inteligente.
const ESPERA_MS = 10 * 60000;
const MSG_ENCERRAMENTO = 'Como não tivemos resposta, encerrei este atendimento. Quando quiser, é só mandar uma mensagem que começamos de novo. 🙂';

const MSG_RETORNO = 'O pessoal da barbearia não conseguiu responder agora, então voltei a atender você. Se quiser, é só me dizer como posso ajudar. 🙂';

/** O cliente está esperando uma pessoa (chamada pela IA ou que já atendia) e ninguém da barbearia respondeu a tempo. */
function deveVoltarIA(chat, agora) {
  const comPessoa = chat.precisaHumano === true || (!!chat.humanoAte && chat.humanoAte.toMillis() > agora);
  return comPessoa && !!chat.esperandoPessoaDesde && agora - chat.esperandoPessoaDesde.toMillis() >= ESPERA_MS;
}

/** Não encerra quando há uma pessoa da barbearia atendendo (ou sendo esperada). */
function deveEncerrar(chat, agora) {
  if (chat.precisaHumano === true) return false;
  if (chat.humanoAte && chat.humanoAte.toMillis() > agora) return false;
  return !!chat.iaAguardandoDesde && agora - chat.iaAguardandoDesde.toMillis() >= ESPERA_MS;
}

module.exports = { ESPERA_MS, MSG_ENCERRAMENTO, MSG_RETORNO, deveEncerrar, deveVoltarIA };
