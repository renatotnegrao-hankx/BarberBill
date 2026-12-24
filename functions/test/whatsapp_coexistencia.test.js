const test = require('node:test');
const assert = require('node:assert');
const { escolherNumero, contatosDaAgenda, conversasDoHistorico } = require('../whatsapp_coexistencia');

test('escolhe o número que está no app do celular e não adivinha na dúvida', () => {
  assert.equal(escolherNumero([{ id: '1', is_on_biz_app: false }, { id: '2', is_on_biz_app: true }]), '2');
  assert.equal(escolherNumero([{ id: '7' }]), '7');
  assert.equal(escolherNumero([{ id: '1' }, { id: '2' }]), null);
  assert.equal(escolherNumero([{ id: '1', is_on_biz_app: true }, { id: '2', is_on_biz_app: true }]), null);
  assert.equal(escolherNumero(undefined), null);
});

test('agenda: usa só contatos adicionados e com nome', () => {
  const v = { state_sync: [
    { type: 'contact', action: 'add', contact: { full_name: 'Ana Lima', phone_number: '+55 11 90000-0001' } },
    { type: 'contact', action: 'remove', contact: { phone_number: '5511900000002' } },
    { type: 'contact', action: 'add', contact: { phone_number: '5511900000003' } },
  ] };
  assert.deepEqual(contatosDaAgenda(v), [{ numero: '5511900000001', nome: 'Ana Lima' }]);
});

test('histórico: separa barbearia e cliente, ordena e não duplica', () => {
  const v = { metadata: { display_phone_number: '+55 11 98888-7777' }, history: [{ threads: [{ messages: [
    { id: 'b', from: '5511988887777', to: '5511900000001', timestamp: '200', type: 'text', text: { body: 'Oi, Ana' } },
    { id: 'a/+', from: '5511900000001', timestamp: '100', type: 'text', text: { body: 'Olá' } },
    { id: 'c', from: '5511900000001', timestamp: '300', type: 'media_placeholder' },
  ] }] }] };
  const [t] = conversasDoHistorico(v);
  assert.equal(t.numero, '5511900000001');
  assert.deepEqual(t.msgs.map((m) => [m.texto, m.deAdmin, m.ms]), [['Olá', false, 100000], ['Oi, Ana', true, 200000], ['[mídia]', false, 300000]]);
  assert.ok(t.msgs.every((m) => !m.doc.includes('/')));
  assert.deepEqual(conversasDoHistorico(v), conversasDoHistorico(v));
});

test('histórico recusado pela barbearia volta vazio', () => {
  assert.deepEqual(conversasDoHistorico({ history: [{ errors: [{ code: 2593109 }] }] }), []);
});
