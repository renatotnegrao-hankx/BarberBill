const test = require('node:test');
const assert = require('node:assert');
const { contaDoTelefone } = require('../whatsapp_conta');

test('acha a conta mesmo com o telefone escrito de outro jeito', () => {
  const u = [{ uid: 'a', telefone: '(11) 99611-9090' }, { uid: 'b', telefone: '' }];
  assert.strictEqual(contaDoTelefone(u, '5511996119090'), 'a');
  assert.strictEqual(contaDoTelefone(u, '551196119090'), 'a');
});
test('não liga quando não há conta ou há duas com o mesmo número', () => {
  assert.strictEqual(contaDoTelefone([], '5511996119090'), null);
  assert.strictEqual(contaDoTelefone([{ uid: 'a', telefone: '11996119090' }, { uid: 'b', telefone: '+55 11 99611-9090' }], '5511996119090'), null);
  assert.strictEqual(contaDoTelefone([{ uid: 'a', telefone: '' }], ''), null);
});
