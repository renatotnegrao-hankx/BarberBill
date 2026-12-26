const test = require('node:test');
const assert = require('node:assert');
const { deveEncerrar, deveVoltarIA } = require('../whatsapp_inatividade');

const t = (ms) => ({ toMillis: () => ms });
const agora = 3_600_000;

test('encerra depois de 10 minutos sem resposta', () => {
  assert.strictEqual(deveEncerrar({ iaAguardandoDesde: t(agora - 10 * 60000) }, agora), true);
});
test('não encerra antes de 10 minutos ou se o cliente já respondeu', () => {
  assert.strictEqual(deveEncerrar({ iaAguardandoDesde: t(agora - 9 * 60000) }, agora), false);
  assert.strictEqual(deveEncerrar({}, agora), false);
});
test('não encerra com atendimento humano', () => {
  const chat = { iaAguardandoDesde: t(0) };
  assert.strictEqual(deveEncerrar({ ...chat, precisaHumano: true }, agora), false);
  assert.strictEqual(deveEncerrar({ ...chat, humanoAte: t(agora + 1) }, agora), false);
});
test('a IA volta quando ninguém da barbearia responde em 10 minutos', () => {
  const chat = { precisaHumano: true, esperandoPessoaDesde: t(agora - 10 * 60000) };
  assert.strictEqual(deveVoltarIA(chat, agora), true);
  assert.strictEqual(deveVoltarIA({ ...chat, esperandoPessoaDesde: t(agora - 9 * 60000) }, agora), false);
  assert.strictEqual(deveVoltarIA({ ...chat, precisaHumano: false }, agora), false);
});
test('a IA volta também quando a barbearia já tinha respondido e parou', () => {
  const chat = { precisaHumano: false, humanoAte: t(agora + 3_600_000), esperandoPessoaDesde: t(agora - 10 * 60000) };
  assert.strictEqual(deveVoltarIA(chat, agora), true);
  assert.strictEqual(deveVoltarIA({ ...chat, esperandoPessoaDesde: undefined }, agora), false);
});
