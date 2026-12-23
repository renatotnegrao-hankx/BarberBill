// Testes das regras do Firestore no emulador (nada toca o banco real).
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, updateDoc, getDoc, deleteDoc, writeBatch, Timestamp, serverTimestamp } from 'firebase/firestore';
import fs from 'fs';

const env = await initializeTestEnvironment({
  projectId: 'barberbill-teste',
  firestore: { rules: fs.readFileSync('../../firestore.rules', 'utf8'), host: '127.0.0.1', port: 8080 },
});
let ok = 0, falhou = 0;
async function caso(nome, fn) {
  try { await fn(); ok++; console.log('APROVADO  ', nome); }
  catch (e) { falhou++; console.log('REPROVADO ', nome, '—', e.message); }
}
const H = 3600e3, D = 24 * H;
const agora = Date.now();
const ts = (ms) => Timestamp.fromMillis(ms);
const trava = (prof, ms) => `${prof}_${Math.floor(ms / 300000)}`;
const travas = (prof, a, b) => { const r = []; for (let i = Math.floor(a / 300000); i <= Math.floor((b - 1) / 300000); i++) r.push(`${prof}_${i}`); return r; };

// Base: barbearia ativa B1 (dono u_dono), barbearia vencida B2, profissional P1, barbeiro u_barb
await env.withSecurityRulesDisabled(async (c) => {
  const db = c.firestore();
  await setDoc(doc(db, 'barbearias/B1'), { donoUid: 'u_dono', nome: 'B1', trialAte: ts(agora + 10 * D), assinaturaAte: null, antecedenciaCancelHoras: 2 });
  await setDoc(doc(db, 'barbearias/B2'), { donoUid: 'u_dono2', nome: 'B2', trialAte: ts(agora - D), assinaturaAte: null });
  await setDoc(doc(db, 'barbearias/B1/profissionais/P1'), { nome: 'Rafael', email: 'barb@x.com' });
  await setDoc(doc(db, 'barbearias/B1/profissionais/P2'), { nome: 'Diego', email: 'outro@x.com' });
  await setDoc(doc(db, 'users/u_barb'), { role: 'barbeiro', barbeariaId: 'B1', profissionalId: 'P1' });
  await setDoc(doc(db, 'testes/u_dono'), { barbeariaId: 'B1' });
});
const dono = env.authenticatedContext('u_dono', { email: 'dono@x.com' }).firestore();
const dono2 = env.authenticatedContext('u_dono2', { email: 'dono2@x.com' }).firestore();
const cli1 = env.authenticatedContext('u_c1', { email: 'c1@x.com' }).firestore();
const cli2 = env.authenticatedContext('u_c2', { email: 'c2@x.com' }).firestore();
const barb = env.authenticatedContext('u_barb', { email: 'barb@x.com' }).firestore();
const novo = env.authenticatedContext('u_novo', { email: 'novo@x.com' }).firestore();
const anon = env.authenticatedContext('u_anon', { firebase: { sign_in_provider: 'anonymous' } }).firestore();

function agendar(db, uid, id, prof, ini, min) {
  const fim = ini + min * 60e3;
  const b = writeBatch(db);
  b.set(doc(db, `barbearias/B1/agendamentos/${id}`), { data: ts(ini), fim: ts(fim), tipo: 'atendimento', status: 'agendado', clienteUid: uid, profissionalId: prof, clienteNome: uid });
  b.set(doc(db, `barbearias/B1/ocupados/${id}`), { inicio: ts(ini), fim: ts(fim), profissionalId: prof, clienteUid: uid });
  for (const t of travas(prof, ini, fim)) b.set(doc(db, `barbearias/B1/travas/${t}`), { agendamentoId: id, profissionalId: prof, clienteUid: uid });
  return b.commit();
}
const amanha10 = Math.floor((agora + D) / 3600e3) * 3600e3;

// ---------- Cobrança ----------
await caso('Dono NÃO consegue se dar assinatura', () => assertFails(updateDoc(doc(dono, 'barbearias/B1'), { assinaturaAte: ts(agora + 365 * D) })));
await caso('Dono NÃO libera a IA do WhatsApp sozinho', () => assertFails(updateDoc(doc(dono, 'barbearias/B1'), { iaAdmin: 'liberada' })));
await caso('Dono NÃO zera o contador de respostas da IA', () => assertFails(updateDoc(doc(dono, 'barbearias/B1'), { iaUso: { mes: '2026-12', n: 0 } })));
await caso('Dono NÃO consegue estender o teste', () => assertFails(updateDoc(doc(dono, 'barbearias/B1'), { trialAte: ts(agora + 90 * D) })));
await caso('Dono altera o nome da barbearia', () => assertSucceeds(updateDoc(doc(dono, 'barbearias/B1'), { nome: 'Nova' })));
await caso('Conta que já usou o teste NÃO abre outro', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'testes/u_dono'), { barbeariaId: 'B9' });
  b.set(doc(dono, 'barbearias/B9'), { donoUid: 'u_dono', trialAte: ts(agora + 30 * D), assinaturaAte: null });
  await assertFails(b.commit());
});
await caso('Conta nova abre o teste de 30 dias', async () => {
  const b = writeBatch(novo);
  b.set(doc(novo, 'testes/u_novo'), { barbeariaId: 'B8' });
  b.set(doc(novo, 'barbearias/B8'), { donoUid: 'u_novo', trialAte: ts(agora + 30 * D), assinaturaAte: null });
  await assertSucceeds(b.commit());
});
await caso('Conta nova NÃO abre teste sem a marca de teste (sem "testes/uid")', () =>
  assertFails(setDoc(doc(cli1, 'barbearias/B7'), { donoUid: 'u_c1', trialAte: ts(agora + 30 * D), assinaturaAte: null })));
await caso('Teste maior que 31 dias é recusado', async () => {
  const b = writeBatch(cli2);
  b.set(doc(cli2, 'testes/u_c2'), { barbeariaId: 'B6' });
  b.set(doc(cli2, 'barbearias/B6'), { donoUid: 'u_c2', trialAte: ts(agora + 60 * D), assinaturaAte: null });
  await assertFails(b.commit());
});
await caso('Demonstração só com login anônimo e prazo curto', () =>
  assertSucceeds(setDoc(doc(anon, 'barbearias/DEMO'), { donoUid: 'u_anon', demo: true, trialAte: ts(agora + 2 * D), assinaturaAte: null })));
await caso('Conta normal NÃO usa "demo" para pular a regra do teste', () =>
  assertFails(setDoc(doc(cli1, 'barbearias/DEMO2'), { donoUid: 'u_c1', demo: true, trialAte: ts(agora + 2 * D), assinaturaAte: null })));
await caso('Teste vencido: dono NÃO grava serviços (bloqueio no servidor)', () =>
  assertFails(setDoc(doc(dono2, 'barbearias/B2/servicos/S1'), { nome: 'Corte' })));
await caso('Teste vencido: dados continuam legíveis (nada é perdido)', () =>
  assertSucceeds(getDoc(doc(dono2, 'barbearias/B2'))));
await caso('Registro de compra só pelo dono da barbearia', () =>
  assertFails(setDoc(doc(cli1, 'compras/X1'), { uid: 'u_c1', barbeariaId: 'B1', token: 't' })));
await caso('Dono registra compra para validação no servidor', () =>
  assertSucceeds(setDoc(doc(dono, 'compras/X2'), { uid: 'u_dono', barbeariaId: 'B1', token: 't', produto: 'bb_standard_mensal' })));
await caso('Compra registrada não pode ser alterada pelo app', () =>
  assertFails(updateDoc(doc(dono, 'compras/X2'), { validacao: 'ok' })));

// ---------- Agenda e concorrência ----------
await caso('Cliente agenda com travas', () => assertSucceeds(agendar(cli1, 'u_c1', 'A1', 'P1', amanha10, 30)));
await caso('Outro cliente NÃO agenda no mesmo horário (conflito)', () => assertFails(agendar(cli2, 'u_c2', 'A2', 'P1', amanha10, 30)));
await caso('Outro cliente NÃO agenda sobrepondo parte do horário', () => assertFails(agendar(cli2, 'u_c2', 'A3', 'P1', amanha10 + 15 * 60e3, 30)));
await caso('Mesmo horário com OUTRO barbeiro é permitido', () => assertSucceeds(agendar(cli2, 'u_c2', 'A4', 'P2', amanha10, 30)));
await caso('Agendamento sem travas é recusado', () =>
  assertFails(setDoc(doc(cli2, 'barbearias/B1/agendamentos/A5'), { data: ts(amanha10 + 3 * H), fim: ts(amanha10 + 3.5 * H), tipo: 'atendimento', status: 'agendado', clienteUid: 'u_c2', profissionalId: 'P1' })));
await caso('Cliente NÃO agenda no passado', () => assertFails(agendar(cli2, 'u_c2', 'A6', 'P1', agora - 2 * H, 30)));
await caso('Cliente NÃO agenda em barbearia vencida', async () => {
  const b = writeBatch(cli1);
  b.set(doc(cli1, 'barbearias/B2/agendamentos/Z'), { data: ts(amanha10), fim: ts(amanha10 + 30 * 60e3), tipo: 'atendimento', status: 'agendado', clienteUid: 'u_c1', profissionalId: 'P1' });
  await assertFails(b.commit());
});
await caso('Cliente NÃO lê agendamento de outro cliente', () => assertFails(getDoc(doc(cli2, 'barbearias/B1/agendamentos/A1'))));
await caso('Cliente lê o próprio agendamento', () => assertSucceeds(getDoc(doc(cli1, 'barbearias/B1/agendamentos/A1'))));
await caso('Barbeiro lê agenda dele', () => assertSucceeds(getDoc(doc(barb, 'barbearias/B1/agendamentos/A1'))));
await caso('Barbeiro NÃO lê agenda de outro barbeiro', () => assertFails(getDoc(doc(barb, 'barbearias/B1/agendamentos/A4'))));
await caso('Dono de OUTRA barbearia NÃO lê os agendamentos', () => assertFails(getDoc(doc(dono2, 'barbearias/B1/agendamentos/A1'))));
// ---------- Bloqueio de agenda (folga, férias) ----------
function bloquear(db, id, prof, ini, horas) {
  const fim = ini + horas * H;
  const b = writeBatch(db);
  b.set(doc(db, `barbearias/B1/agendamentos/${id}`), { data: ts(ini), fim: ts(fim), tipo: 'bloqueio', status: 'agendado', clienteUid: null, profissionalId: prof, clienteNome: 'Agenda bloqueada' });
  b.set(doc(db, `barbearias/B1/ocupados/${id}`), { inicio: ts(ini), fim: ts(fim), profissionalId: prof, clienteUid: null });
  return b.commit();
}
const dia5 = Math.floor((agora + 5 * D) / D) * D;
await caso('Dono bloqueia um período da agenda do barbeiro', () => assertSucceeds(bloquear(dono, 'BL1', 'P1', dia5 + 12 * H, 2)));
await caso('Dono bloqueia o dia inteiro (sem travas)', () => assertSucceeds(bloquear(dono, 'BL2', 'P2', dia5 + D, 23 + 59 / 60)));
await caso('Barbeiro bloqueia a própria agenda', () => assertSucceeds(bloquear(barb, 'BL3', 'P1', dia5 + 2 * D, 23 + 59 / 60)));
await caso('Barbeiro NÃO bloqueia a agenda de outro barbeiro', () => assertFails(bloquear(barb, 'BL4', 'P2', dia5 + 3 * D, 2)));
await caso('Cliente NÃO cria bloqueio de agenda', () => assertFails(bloquear(cli1, 'BL5', 'P1', dia5 + 4 * D, 2)));
await caso('Bloqueio NÃO passa de 24 horas num documento só', () => assertFails(bloquear(dono, 'BL6', 'P1', dia5 + 6 * D, 30)));
await caso('Atendimento sem travas continua recusado', () => {
  const ini = dia5 + 8 * D + 10 * H, b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/agendamentos/SEMTRAVA'), { data: ts(ini), fim: ts(ini + 30 * 60e3), tipo: 'atendimento', status: 'agendado', clienteUid: 'u_c1', profissionalId: 'P1', clienteNome: 'x' });
  return assertFails(b.commit());
});
await caso('Cliente NÃO lê o financeiro', () => assertFails(getDoc(doc(cli1, 'barbearias/B1/lancamentos/L1'))));

// Reagendar (mesmo agendamento, horário novo)
await caso('Cliente reagenda para horário livre', async () => {
  const ini = amanha10 + 2 * H, fim = ini + 30 * 60e3;
  const b = writeBatch(cli1);
  b.update(doc(cli1, 'barbearias/B1/agendamentos/A1'), { data: ts(ini), fim: ts(fim), reagendadoEm: serverTimestamp(), confirmado: false });
  b.set(doc(cli1, 'barbearias/B1/ocupados/A1'), { inicio: ts(ini), fim: ts(fim), profissionalId: 'P1', clienteUid: 'u_c1' });
  for (const t of travas('P1', amanha10, amanha10 + 30 * 60e3)) b.delete(doc(cli1, `barbearias/B1/travas/${t}`));
  for (const t of travas('P1', ini, fim)) b.set(doc(cli1, `barbearias/B1/travas/${t}`), { agendamentoId: 'A1', profissionalId: 'P1', clienteUid: 'u_c1' });
  await assertSucceeds(b.commit());
});
await caso('Horário antigo foi liberado: outro cliente agenda nele', () => assertSucceeds(agendar(cli2, 'u_c2', 'A7', 'P1', amanha10, 30)));
await caso('Cliente NÃO reagenda para horário ocupado', async () => {
  const b = writeBatch(cli1);
  const ini = amanha10, fim = ini + 30 * 60e3;
  b.update(doc(cli1, 'barbearias/B1/agendamentos/A1'), { data: ts(ini), fim: ts(fim), reagendadoEm: serverTimestamp(), confirmado: false });
  for (const t of travas('P1', ini, fim)) b.set(doc(cli1, `barbearias/B1/travas/${t}`), { agendamentoId: 'A1', profissionalId: 'P1', clienteUid: 'u_c1' });
  await assertFails(b.commit());
});
await caso('Cliente NÃO muda a duração ao reagendar', () =>
  assertFails(updateDoc(doc(cli1, 'barbearias/B1/agendamentos/A1'), { data: ts(amanha10 + 4 * H), fim: ts(amanha10 + 6 * H), reagendadoEm: serverTimestamp() })));
await caso('Cliente NÃO apaga trava sem cancelar', () => assertFails(deleteDoc(doc(cli1, `barbearias/B1/travas/${trava('P1', amanha10 + 2 * H)}`))));

// Cancelar
await caso('Cliente cancela e libera o horário', async () => {
  const b = writeBatch(cli1);
  b.update(doc(cli1, 'barbearias/B1/agendamentos/A1'), { status: 'cancelado', canceladoEm: serverTimestamp(), canceladoPor: 'cliente' });
  b.delete(doc(cli1, 'barbearias/B1/ocupados/A1'));
  for (const t of travas('P1', amanha10 + 2 * H, amanha10 + 2.5 * H)) b.delete(doc(cli1, `barbearias/B1/travas/${t}`));
  await assertSucceeds(b.commit());
});
await caso('Horário cancelado volta a ficar disponível', () => assertSucceeds(agendar(cli2, 'u_c2', 'A8', 'P1', amanha10 + 2 * H, 30)));
await caso('Cliente NÃO cancela agendamento de outro', () =>
  assertFails(updateDoc(doc(cli1, 'barbearias/B1/agendamentos/A8'), { status: 'cancelado', canceladoEm: serverTimestamp() })));
await caso('Antecedência: cliente NÃO cancela a menos de 2h', async () => {
  const ini = Math.ceil((agora + 1 * H) / 300000) * 300000;
  await env.withSecurityRulesDisabled(async (c) => {
    await setDoc(doc(c.firestore(), 'barbearias/B1/agendamentos/PERTO'), { data: ts(ini), fim: ts(ini + 30 * 60e3), status: 'agendado', clienteUid: 'u_c1', profissionalId: 'P2' });
  });
  await assertFails(updateDoc(doc(cli1, 'barbearias/B1/agendamentos/PERTO'), { status: 'cancelado', canceladoEm: serverTimestamp(), canceladoPor: 'cliente' }));
});
await caso('Barbeiro NÃO muda o status do próprio atendimento (só consulta)', () =>
  assertFails(updateDoc(doc(barb, 'barbearias/B1/agendamentos/A8'), { status: 'em_atendimento' })));
await caso('Barbeiro NÃO altera agendamento de outro barbeiro', () =>
  assertFails(updateDoc(doc(barb, 'barbearias/B1/agendamentos/A4'), { status: 'faltou' })));
await caso('Dono marca "não compareceu"', () => assertSucceeds(updateDoc(doc(dono, 'barbearias/B1/agendamentos/A4'), { status: 'faltou' })));

// Concorrência real: dois clientes ao mesmo tempo no mesmo horário
await caso('Concorrência: de dois pedidos simultâneos, só um grava', async () => {
  const ini = amanha10 + 5 * H;
  const r = await Promise.allSettled([agendar(cli1, 'u_c1', 'C1', 'P2', ini, 45), agendar(cli2, 'u_c2', 'C2', 'P2', ini, 45)]);
  const ganhos = r.filter((x) => x.status === 'fulfilled').length;
  if (ganhos !== 1) throw new Error(`gravaram ${ganhos}`);
});

// ---------- Barbeiro em várias barbearias (vínculo por e-mail) ----------
await env.withSecurityRulesDisabled(async (c) => {
  const db = c.firestore();
  await setDoc(doc(db, 'barbearias/B3'), { donoUid: 'u_dono3', nome: 'B3', trialAte: ts(agora + 10 * D), assinaturaAte: null });
  await setDoc(doc(db, 'barbearias/B1/profissionais/P3'), { nome: 'Marcos', email: 'multi@x.com' });
  await setDoc(doc(db, 'barbearias/B3/profissionais/Q1'), { nome: 'Marcos', email: 'multi@x.com' });
  await setDoc(doc(db, 'barbearias/B1/agendamentos/M1'), { data: ts(amanha10 + 9 * H), fim: ts(amanha10 + 9.5 * H), status: 'agendado', profissionalId: 'P3', clienteUid: 'u_c1', tipo: 'atendimento' });
  await setDoc(doc(db, 'barbearias/B3/agendamentos/M2'), { data: ts(amanha10 + 9 * H), fim: ts(amanha10 + 9.5 * H), status: 'agendado', profissionalId: 'Q1', clienteUid: 'u_c2', tipo: 'atendimento' });
  await setDoc(doc(db, 'barbearias/B1/comissoes/K1'), { profissionalId: 'P3', valor: 20, valorBase: 40, pct: 50, fechamentoId: null });
});
const dono3 = env.authenticatedContext('u_dono3', { email: 'dono3@x.com' }).firestore();
const multi = env.authenticatedContext('u_multi', { email: 'multi@x.com' }).firestore();
await caso('Dono cria o vínculo do e-mail com a barbearia dele', () =>
  assertSucceeds(setDoc(doc(dono, 'vinculos/multi@x.com/barbearias/B1'), { barbeariaId: 'B1', profissionalId: 'P3', nome: 'Marcos', ativo: true })));
await caso('Outra barbearia também vincula o mesmo e-mail', () =>
  assertSucceeds(setDoc(doc(dono3, 'vinculos/multi@x.com/barbearias/B3'), { barbeariaId: 'B3', profissionalId: 'Q1', nome: 'Marcos', ativo: true })));
await caso('Dono NÃO cria vínculo em barbearia que não é dele', () =>
  assertFails(setDoc(doc(dono2, 'vinculos/multi@x.com/barbearias/B1'), { barbeariaId: 'B1', profissionalId: 'P3' })));
await caso('Barbeiro lê os próprios vínculos', () => assertSucceeds(getDoc(doc(multi, 'vinculos/multi@x.com/barbearias/B3'))));
await caso('Ninguém lê os vínculos de outro e-mail', () => assertFails(getDoc(doc(cli1, 'vinculos/multi@x.com/barbearias/B1'))));
await caso('Barbeiro vê o atendimento dele na barbearia 1', () => assertSucceeds(getDoc(doc(multi, 'barbearias/B1/agendamentos/M1'))));
await caso('Barbeiro vê o atendimento dele na barbearia 3', () => assertSucceeds(getDoc(doc(multi, 'barbearias/B3/agendamentos/M2'))));
await caso('Barbeiro NÃO vê atendimento de outro barbeiro', () => assertFails(getDoc(doc(multi, 'barbearias/B1/agendamentos/A4'))));
await caso('Barbeiro NÃO aceita atendimento (quem responde é o dono)', () =>
  assertFails(updateDoc(doc(multi, 'barbearias/B3/agendamentos/M2'), { confirmado: true })));
await caso('Barbeiro NÃO passa o atendimento para outro barbeiro', () =>
  assertFails(updateDoc(doc(multi, 'barbearias/B1/agendamentos/M1'), { profissionalId: 'P1' })));
await caso('Barbeiro lê as próprias comissões', () => assertSucceeds(getDoc(doc(multi, 'barbearias/B1/comissoes/K1'))));
await caso('Barbeiro NÃO lê o financeiro da barbearia', () => assertFails(getDoc(doc(multi, 'barbearias/B1/lancamentos/L1'))));
await caso('E-mail removido do profissional: acesso acaba na hora', async () => {
  await env.withSecurityRulesDisabled(async (c) => updateDoc(doc(c.firestore(), 'barbearias/B3/profissionais/Q1'), { email: '' }));
  await assertFails(getDoc(doc(multi, 'barbearias/B3/agendamentos/M2')));
});
await caso('Valor da comissão NÃO pode ser alterado', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/comissoes/K1'), { valor: 999 })));
await caso('Comissão NÃO pode ser marcada paga antes de entrar num fechamento', () =>
  assertFails(updateDoc(doc(dono, 'barbearias/B1/comissoes/K1'), { pagaEm: serverTimestamp() })));
await caso('Fechamento consolidado: fechamento + comissão na mesma gravação', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/fechamentos/F1'), { profissionalId: 'P3', profissionalNome: 'Marcos', valorComissao: 20, comissaoIds: ['K1'], pagoEm: null });
  b.set(doc(dono, 'barbearias/B1/lancamentos/fech_F1'), { tipo: 'pagar', valor: 20, status: 'aberto', origem: 'fechamento', refId: 'F1' });
  b.update(doc(dono, 'barbearias/B1/comissoes/K1'), { fechamentoId: 'F1' });
  await assertSucceeds(b.commit());
});
await caso('Mesma comissão NÃO entra em um segundo fechamento', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/fechamentos/F2'), { profissionalId: 'P3', profissionalNome: 'Marcos', valorComissao: 20, comissaoIds: ['K1'], pagoEm: null });
  b.update(doc(dono, 'barbearias/B1/comissoes/K1'), { fechamentoId: 'F2' });
  await assertFails(b.commit());
});
await caso('Comissão NÃO entra em fechamento de outro barbeiro', async () => {
  await env.withSecurityRulesDisabled(async (c) =>
    setDoc(doc(c.firestore(), 'barbearias/B1/comissoes/K2'), { profissionalId: 'P3', valor: 10, valorBase: 20, pct: 50, fechamentoId: null }));
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/fechamentos/F3'), { profissionalId: 'P1', profissionalNome: 'Outro', valorComissao: 10, pagoEm: null });
  b.update(doc(dono, 'barbearias/B1/comissoes/K2'), { fechamentoId: 'F3' });
  await assertFails(b.commit());
});
await caso('Comissão NÃO entra em fechamento que não existe', () =>
  assertFails(updateDoc(doc(dono, 'barbearias/B1/comissoes/K2'), { fechamentoId: 'NAOEXISTE' })));
await caso('Dono marca a comissão fechada como paga', () => assertSucceeds(updateDoc(doc(dono, 'barbearias/B1/comissoes/K1'), { pagaEm: serverTimestamp() })));
await caso('Pagamento NÃO é registrado duas vezes', () =>
  assertFails(updateDoc(doc(dono, 'barbearias/B1/comissoes/K1'), { pagaEm: Timestamp.fromMillis(Date.now() - 1000) })));
await caso('Comissão fechada NÃO sai do fechamento', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/comissoes/K1'), { fechamentoId: null })));
await caso('Fechamento: só a data de pagamento muda', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/fechamentos/F1'), { valorComissao: 1 })));
await caso('Fechamento NÃO pode ser apagado', () => assertFails(deleteDoc(doc(dono, 'barbearias/B1/fechamentos/F1'))));
await caso('Dono marca o fechamento como pago', () => assertSucceeds(updateDoc(doc(dono, 'barbearias/B1/fechamentos/F1'), { pagoEm: serverTimestamp() })));
await caso('Barbeiro vê o próprio fechamento', () => assertSucceeds(getDoc(doc(multi, 'barbearias/B1/fechamentos/F1'))));
await caso('Barbeiro NÃO vê fechamento de outro barbeiro', async () => {
  await env.withSecurityRulesDisabled(async (c) => setDoc(doc(c.firestore(), 'barbearias/B1/fechamentos/F9'), { profissionalId: 'P1', valorComissao: 5 }));
  await assertFails(getDoc(doc(multi, 'barbearias/B1/fechamentos/F9')));
});

// ---------- O.S., caixa e estoque ----------
await env.withSecurityRulesDisabled(async (c) => {
  const db = c.firestore();
  await setDoc(doc(db, 'barbearias/B1/comandas/OS1'), { numero: 1001, status: 'aberta', itens: [] });
  await setDoc(doc(db, 'barbearias/B1/estoque_itens/E1'), { nome: 'Pomada', quantidade: 10, minimo: 2 });
});
await caso('Fechar O.S. SEM lançar no caixa é recusado', () =>
  assertFails(updateDoc(doc(dono, 'barbearias/B1/comandas/OS1'), { status: 'fechada', total: 50 })));
await caso('Fechar O.S. apontando para lançamento que já existia é recusado', async () => {
  await env.withSecurityRulesDisabled(async (c) => setDoc(doc(c.firestore(), 'barbearias/B1/lancamentos/VELHO'), { tipo: 'receber', valor: 1, origem: 'manual' }));
  await assertFails(updateDoc(doc(dono, 'barbearias/B1/comandas/OS1'), { status: 'fechada', total: 50, lancamentoId: 'VELHO' }));
});
await caso('Fechar O.S. com caixa, estoque e comissão na mesma gravação', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/lancamentos/os_OS1'), { tipo: 'receber', valor: 50, status: 'pago', origem: 'comanda', comandaId: 'OS1' });
  b.set(doc(dono, 'barbearias/B1/estoque_movs/os_OS1_E1'), { itemId: 'E1', tipo: 'saida', qtd: 1, comandaId: 'OS1' });
  b.set(doc(dono, 'barbearias/B1/comissoes/os_OS1_1'), { profissionalId: 'P1', valor: 25, valorBase: 50, pct: 50, comandaId: 'OS1' });
  b.update(doc(dono, 'barbearias/B1/comandas/OS1'), { status: 'fechada', total: 50, lancamentoId: 'os_OS1' });
  await assertSucceeds(b.commit());
});
await caso('O.S. fechada NÃO pode ser alterada', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/comandas/OS1'), { total: 10 })));
await caso('O.S. fechada NÃO pode ser reaberta', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/comandas/OS1'), { status: 'aberta' })));
await caso('O.S. fechada NÃO pode ser apagada', () => assertFails(deleteDoc(doc(dono, 'barbearias/B1/comandas/OS1'))));
await caso('Lançamento da O.S. NÃO pode ser apagado', () => assertFails(deleteDoc(doc(dono, 'barbearias/B1/lancamentos/os_OS1'))));
await caso('Lançamento da O.S. NÃO pode ter o valor alterado', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/lancamentos/os_OS1'), { valor: 1 })));
await caso('Movimento de estoque NÃO pode ser apagado', () => assertFails(deleteDoc(doc(dono, 'barbearias/B1/estoque_movs/os_OS1_E1'))));
await caso('Estorno sem lançamento de ajuste é recusado', () =>
  assertFails(updateDoc(doc(dono, 'barbearias/B1/comandas/OS1'), { status: 'estornada', estornadaEm: serverTimestamp() })));
await caso('Estorno com lançamento de ajuste preserva o original', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/lancamentos/estorno_os_OS1'), { tipo: 'pagar', valor: 50, status: 'pago', origem: 'estorno', comandaId: 'OS1' });
  b.update(doc(dono, 'barbearias/B1/lancamentos/os_OS1'), { estornado: true, estornoId: 'estorno_os_OS1' });
  b.update(doc(dono, 'barbearias/B1/comandas/OS1'), { status: 'estornada', estornadaEm: serverTimestamp(), estornadaPor: 'dono', motivoEstorno: 'teste' });
  await assertSucceeds(b.commit());
});
await caso('Lançamento manual pode ser excluído', async () => {
  await env.withSecurityRulesDisabled(async (c) => setDoc(doc(c.firestore(), 'barbearias/B1/lancamentos/MAN1'), { tipo: 'pagar', valor: 5, origem: 'manual' }));
  await assertSucceeds(deleteDoc(doc(dono, 'barbearias/B1/lancamentos/MAN1')));
});
await caso('Barbearia vencida NÃO fecha O.S.', async () => {
  await env.withSecurityRulesDisabled(async (c) => setDoc(doc(c.firestore(), 'barbearias/B2/comandas/X'), { status: 'aberta' }));
  const b = writeBatch(dono2);
  b.set(doc(dono2, 'barbearias/B2/lancamentos/os_X'), { tipo: 'receber', valor: 1, origem: 'comanda' });
  b.update(doc(dono2, 'barbearias/B2/comandas/X'), { status: 'fechada', lancamentoId: 'os_X' });
  await assertFails(b.commit());
});

// ---------- Plano do barbeiro e financeiro individual ----------
await caso('Barbeiro abre a conta com 30 dias de teste', () =>
  assertSucceeds(setDoc(doc(multi, 'barbeiros/u_multi'), { email: 'multi@x.com', trialAte: ts(agora + 30 * D) })));
await caso('Barbeiro NÃO estende o próprio teste', () => assertFails(updateDoc(doc(multi, 'barbeiros/u_multi'), { trialAte: ts(agora + 300 * D) })));
await caso('Barbeiro NÃO se dá assinatura', () => assertFails(updateDoc(doc(multi, 'barbeiros/u_multi'), { assinaturaAte: ts(agora + 300 * D) })));
await caso('Barbeiro lança no financeiro individual (plano ativo)', () =>
  assertSucceeds(setDoc(doc(multi, 'barbeiros/u_multi/lancamentos/F1'), { tipo: 'pagar', valor: 300, descricao: 'Aluguel' })));
await caso('Outra pessoa NÃO lê o financeiro do barbeiro', () => assertFails(getDoc(doc(cli1, 'barbeiros/u_multi/lancamentos/F1'))));
await caso('Barbearia NÃO lê o financeiro do barbeiro', () => assertFails(getDoc(doc(dono, 'barbeiros/u_multi/lancamentos/F1'))));
await caso('Sem plano (área do barbeiro grátis): continua lançando no financeiro', async () => {
  await env.withSecurityRulesDisabled(async (c) => updateDoc(doc(c.firestore(), 'barbeiros/u_multi'), { trialAte: ts(agora - D) }));
  await assertSucceeds(setDoc(doc(multi, 'barbeiros/u_multi/lancamentos/F2'), { tipo: 'pagar', valor: 1 }));
  await assertSucceeds(getDoc(doc(multi, 'barbeiros/u_multi/lancamentos/F1')));
});
await caso('Compra do plano do barbeiro é registrada para o servidor conferir', () =>
  assertSucceeds(setDoc(doc(multi, 'compras/GPA.1'), { tipo: 'barbeiro', uid: 'u_multi', produto: 'bb_barbeiro_mensal', token: 't' })));
await caso('Ninguém registra compra em nome de outra conta', () =>
  assertFails(setDoc(doc(cli1, 'compras/GPA.2'), { tipo: 'barbeiro', uid: 'u_multi', produto: 'bb_barbeiro_mensal', token: 't' })));

// ---------- Aceite / recusa do barbeiro e aviso ao cliente ----------
await env.withSecurityRulesDisabled(async (c) => {
  const db = c.firestore();
  await setDoc(doc(db, 'barbearias/B1/agendamentos/R1'), { data: ts(amanha10 + 11 * H), fim: ts(amanha10 + 11.5 * H), status: 'agendado', profissionalId: 'P1', clienteUid: 'u_c1', tipo: 'atendimento' });
  await setDoc(doc(db, 'barbearias/B1/ocupados/R1'), { profissionalId: 'P1', clienteUid: 'u_c1' });
});
await caso('Barbeiro NÃO recusa nem cancela atendimento', async () => {
  await assertFails(updateDoc(doc(barb, 'barbearias/B1/agendamentos/R1'), { status: 'recusado', resposta: 'recusado', motivoRecusa: 'Imprevisto', avisoCliente: true, respondidoEm: serverTimestamp() }));
  await assertFails(updateDoc(doc(barb, 'barbearias/B1/agendamentos/R1'), { status: 'cancelado', canceladoPor: 'barbeiro', canceladoEm: serverTimestamp() }));
});
await caso('Barbeiro NÃO libera o horário de um atendimento', () => assertFails(deleteDoc(doc(barb, 'barbearias/B1/ocupados/R1'))));
await caso('Barbeiro NÃO cria agendamento', () => assertFails(agendar(barb, null, 'NB1', 'P1', dia5 + 20 * D + 10 * H, 30)));
await caso('Barbeiro NÃO transforma atendimento em bloqueio', () => assertFails(updateDoc(doc(barb, 'barbearias/B1/agendamentos/R1'), { tipo: 'bloqueio', status: 'cancelado' })));
await caso('Barbeiro desbloqueia o próprio bloqueio', async () => {
  const b = writeBatch(barb);
  b.update(doc(barb, 'barbearias/B1/agendamentos/BL3'), { status: 'cancelado' });
  b.delete(doc(barb, 'barbearias/B1/ocupados/BL3'));
  await assertSucceeds(b.commit());
});
await caso('Barbeiro bloqueia e desbloqueia 30 dias de férias de uma vez', async () => {
  const cria = writeBatch(barb), tira = writeBatch(barb);
  for (let k = 0; k < 30; k++) {
    const ini = dia5 + (30 + k) * D, fim = ini + 24 * H - 60e3, ag = doc(barb, `barbearias/B1/agendamentos/FER${k}`), oc = doc(barb, `barbearias/B1/ocupados/FER${k}`);
    cria.set(ag, { data: ts(ini), fim: ts(fim), tipo: 'bloqueio', status: 'agendado', clienteUid: null, profissionalId: 'P1', clienteNome: 'Agenda bloqueada' });
    cria.set(oc, { inicio: ts(ini), fim: ts(fim), profissionalId: 'P1', clienteUid: null, tipo: 'bloqueio' });
    tira.update(ag, { status: 'cancelado' });
    tira.delete(oc);
  }
  await assertSucceeds(cria.commit());
  await assertSucceeds(tira.commit());
});
await caso('Dono recusa o agendamento e libera o horário', async () => {
  const b = writeBatch(dono);
  b.update(doc(dono, 'barbearias/B1/agendamentos/R1'), { status: 'recusado', resposta: 'recusado', motivoRecusa: 'Imprevisto', avisoCliente: true, respondidoEm: serverTimestamp() });
  b.delete(doc(dono, 'barbearias/B1/ocupados/R1'));
  await assertSucceeds(b.commit());
});
await caso('Cliente marca o aviso como lido', () => assertSucceeds(updateDoc(doc(cli1, 'barbearias/B1/agendamentos/R1'), { avisoCliente: false })));
await caso('Cliente NÃO se dá o aceite sozinho', () => assertFails(updateDoc(doc(cli1, 'barbearias/B1/agendamentos/R1'), { avisoCliente: false, confirmado: true })));
await caso('Outro cliente NÃO mexe no aviso', () => assertFails(updateDoc(doc(cli2, 'barbearias/B1/agendamentos/R1'), { avisoCliente: false })));
await caso('Cliente guarda o token de notificação na própria conta', async () => {
  await env.withSecurityRulesDisabled(async (c) => setDoc(doc(c.firestore(), 'users/u_c1'), { role: 'cliente', nome: 'C1' }));
  await assertSucceeds(updateDoc(doc(cli1, 'users/u_c1'), { fcmTokens: ['tok123'] }));
});

// ---- Pagamento antecipado (Mercado Pago) ----
function agendarCom(db, uid, id, prof, ini, extra) {
  const fim = ini + 30 * 60e3;
  const b = writeBatch(db);
  b.set(doc(db, `barbearias/B1/agendamentos/${id}`), { data: ts(ini), fim: ts(fim), tipo: 'atendimento', status: 'agendado', clienteUid: uid, profissionalId: prof, clienteNome: uid, ...extra });
  b.set(doc(db, `barbearias/B1/ocupados/${id}`), { inicio: ts(ini), fim: ts(fim), profissionalId: prof, clienteUid: uid });
  for (const t of travas(prof, ini, fim)) b.set(doc(db, `barbearias/B1/travas/${t}`), { agendamentoId: id, profissionalId: prof, clienteUid: uid });
  return b.commit();
}
await caso('Dono NÃO marca a conta Mercado Pago como conectada', () => assertFails(updateDoc(doc(dono, 'barbearias/B1'), { mpConectado: true })));
await caso('Dono NÃO liga pagamento pelo app sem conectar o Mercado Pago', () => assertFails(updateDoc(doc(dono, 'barbearias/B1'), { pagamentoApp: 'opcional' })));
await caso('Ninguém lê os tokens do Mercado Pago pelo app', () => assertFails(getDoc(doc(dono, 'barbearias/B1/privado/mercadopago'))));
await caso('Cliente NÃO cria agendamento já "pago"', () =>
  assertFails(agendarCom(cli1, 'u_c1', 'PG1', 'P1', amanha10 + 20 * H, { pagamento: { status: 'aprovado', valor: 1 } })));
await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), 'barbearias/B1'), { mpConectado: true }));
await caso('Dono liga pagamento obrigatório com a conta conectada', () => assertSucceeds(updateDoc(doc(dono, 'barbearias/B1'), { pagamentoApp: 'obrigatorio' })));
await caso('Dono NÃO usa modo de pagamento inválido', () => assertFails(updateDoc(doc(dono, 'barbearias/B1'), { pagamentoApp: 'qualquer' })));
await caso('Pagamento obrigatório: cliente NÃO agenda sem ficar "aguardando pagamento"', () =>
  assertFails(agendarCom(cli1, 'u_c1', 'PG2', 'P1', amanha10 + 21 * H, {})));
await caso('Pagamento obrigatório: cliente agenda aguardando pagamento', () =>
  assertSucceeds(agendarCom(cli1, 'u_c1', 'PG3', 'P1', amanha10 + 22 * H, { pagamentoExigido: true })));
await caso('Cliente NÃO marca o próprio horário como pago', () =>
  assertFails(updateDoc(doc(cli1, 'barbearias/B1/agendamentos/PG3'), { pagamento: { status: 'aprovado' } })));
await caso('Dono continua salvando a Empresa com pagamento ligado', () => assertSucceeds(updateDoc(doc(dono, 'barbearias/B1'), { nome: 'B1 Barbearia' })));
await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), 'barbearias/B1'), { pagamentoApp: 'desligado' }));

await caso('Cliente escolhe até 3 lembretes do agendamento', () => assertSucceeds(updateDoc(doc(cli1, 'users/u_c1'), { lembretes: [1440, 120, 30] })));
await caso('Cliente NÃO grava mais de 3 lembretes', () => assertFails(updateDoc(doc(cli1, 'users/u_c1'), { lembretes: [2880, 1440, 120, 30] })));
await caso('Cliente escolhe receber lembretes por e-mail e a confirmação', () => assertSucceeds(updateDoc(doc(cli1, 'users/u_c1'), { lembretesPush: false, lembretesEmail: true, emailConfirmacao: true })));
await caso('Cliente NÃO grava preferência de e-mail inválida', () => assertFails(updateDoc(doc(cli1, 'users/u_c1'), { emailConfirmacao: 'sim' })));
await caso('Conta grava o perfil escolhido (barbearia ou profissional)', () => assertSucceeds(updateDoc(doc(cli1, 'users/u_c1'), { perfil: 'profissional' })));
await caso('Conta NÃO grava perfil inválido', () => assertFails(updateDoc(doc(cli1, 'users/u_c1'), { perfil: 'admin' })));
await caso('Conta volta para o perfil cliente', () => assertSucceeds(updateDoc(doc(cli1, 'users/u_c1'), { perfil: 'cliente' })));

await caso('Barbeiro NÃO apaga a própria conta pelo app', () => assertFails(deleteDoc(doc(barb, 'users/u_barb'))));
await caso('Cliente NÃO apaga a conta de outro', () => assertFails(deleteDoc(doc(cli2, 'users/u_c1'))));
await caso('Cliente exclui a própria conta', () => assertSucceeds(deleteDoc(doc(cli1, 'users/u_c1'))));
await caso('Apagar trava que não existe não dá erro', () => assertSucceeds(deleteDoc(doc(barb, 'barbearias/B1/travas/P1_1'))));
// ---------- Pacotes: créditos e histórico ----------
await caso('Venda de pacote só nasce junto com o lançamento da O.S. no caixa', () => assertFails(setDoc(doc(dono, 'barbearias/B1/pacotes_vendidos/os_OSX_1'), { comandaId: 'OSX', status: 'ativo', itens: [] })));
await caso('Dono registra venda de pacote ao fechar a O.S.', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/lancamentos/os_OSP'), { tipo: 'receber', valor: 500, comandaId: 'OSP' });
  b.set(doc(dono, 'barbearias/B1/pacotes_vendidos/os_OSP_1'), { comandaId: 'OSP', status: 'ativo', clienteUid: 'u_c2', itens: [{ servicoId: 'S1', qtd: 10, usados: 0, valorCredito: 50 }], creditosUsados: 0, valorVenda: 500 });
  b.set(doc(dono, 'barbearias/B1/pacote_movs/venda_os_OSP_1'), { tipo: 'venda', comandaId: 'OSP', valorVenda: 500 });
  await assertSucceeds(b.commit());
});
await caso('Valor de venda do pacote NÃO pode ser alterado', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/pacotes_vendidos/os_OSP_1'), { valorVenda: 1 })));
await caso('Consumo de crédito atualiza o saldo', () => assertSucceeds(updateDoc(doc(dono, 'barbearias/B1/pacotes_vendidos/os_OSP_1'), { itens: [{ servicoId: 'S1', qtd: 10, usados: 1, valorCredito: 50 }], creditosUsados: 1 })));
await caso('Venda de pacote NÃO pode ser apagada', () => assertFails(deleteDoc(doc(dono, 'barbearias/B1/pacotes_vendidos/os_OSP_1'))));
await caso('Histórico de pacote NÃO pode ser alterado', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/pacote_movs/venda_os_OSP_1'), { valorVenda: 1 })));
await caso('Histórico de pacote NÃO pode ser apagado', () => assertFails(deleteDoc(doc(dono, 'barbearias/B1/pacote_movs/venda_os_OSP_1'))));
await caso('Cliente vê o próprio pacote', () => assertSucceeds(getDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/os_OSP_1'))));
await caso('Outro cliente NÃO vê o pacote', () => assertFails(getDoc(doc(cli1, 'barbearias/B1/pacotes_vendidos/os_OSP_1'))));
await caso('Cliente vê pacote ligado ao e-mail do cadastro (vendido no balcão)', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/lancamentos/os_OSE'), { tipo: 'receber', valor: 100, comandaId: 'OSE' });
  b.set(doc(dono, 'barbearias/B1/pacotes_vendidos/os_OSE_1'), { comandaId: 'OSE', status: 'ativo', clienteId: 'CAD9', clienteEmail: 'c1@x.com', itens: [], creditosUsados: 0, valorVenda: 100 });
  await b.commit();
  await assertSucceeds(getDoc(doc(cli1, 'barbearias/B1/pacotes_vendidos/os_OSE_1')));
});
await caso('Outro cliente NÃO vê pacote de outro e-mail', () => assertFails(getDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/os_OSE_1'))));
// Pedido de pacote pelo app (pendente → pago na barbearia)
const pedido = { status: 'pendente', origem: 'app', pacoteId: 'PK1', pacoteNome: 'Pacote 4 cortes', valorVenda: 120, itens: [{ servicoId: 'S1', nome: 'Corte', qtd: 4, usados: 0, valorCredito: 30 }], creditosTotal: 4, validadeDias: 60, clienteUid: 'u_c2', clienteId: 'u_c2', clienteNome: 'Cliente 2', clienteTelefone: '', agendamentoId: null, pedidoEm: new Date() };
await caso('Cliente pede pacote pelo app (pendente)', () => assertSucceeds(setDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED1'), pedido)));
await caso('Cliente NÃO cria pacote já ativo', () => assertFails(setDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED2'), { ...pedido, status: 'ativo' })));
await caso('Cliente NÃO pede pacote em nome de outro', () => assertFails(setDoc(doc(cli1, 'barbearias/B1/pacotes_vendidos/PED3'), pedido)));
await caso('Cliente NÃO liga o pedido ao e-mail de outra pessoa', () => assertFails(setDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED4'), { ...pedido, clienteEmail: 'c1@x.com' })));
await caso('Cliente liga o pedido ao próprio e-mail', () => assertSucceeds(setDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED5'), { ...pedido, clienteEmail: 'c2@x.com' })));
await caso('Barbearia NÃO ativa o pedido sem lançar o pagamento', () => assertFails(updateDoc(doc(dono, 'barbearias/B1/pacotes_vendidos/PED1'), { status: 'ativo', lancamentoId: 'pac_PED1' })));
await caso('Cliente NÃO ativa o próprio pedido', () => assertFails(updateDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED1'), { status: 'ativo' })));
await caso('Barbearia marca o pedido como pago (receita + créditos)', async () => {
  const b = writeBatch(dono);
  b.set(doc(dono, 'barbearias/B1/lancamentos/pac_PED1'), { tipo: 'receber', valor: 120, status: 'pago', origem: 'venda_pacote', refId: 'PED1' });
  b.update(doc(dono, 'barbearias/B1/pacotes_vendidos/PED1'), { status: 'ativo', lancamentoId: 'pac_PED1', creditosUsados: 0, vendidoEm: new Date() });
  await assertSucceeds(b.commit());
});
await caso('Receita da venda de pacote NÃO pode ser apagada', () => assertFails(deleteDoc(doc(dono, 'barbearias/B1/lancamentos/pac_PED1'))));
await caso('Pedido pago NÃO pode ser cancelado', () => assertFails(updateDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED1'), { status: 'cancelado' })));
await caso('Cliente cancela o próprio pedido ainda não pago', async () => {
  await assertSucceeds(setDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED4'), pedido));
  await assertSucceeds(updateDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/PED4'), { status: 'cancelado', canceladoEm: new Date() }));
});
await caso('Cliente NÃO mexe no saldo do pacote', () => assertFails(updateDoc(doc(cli2, 'barbearias/B1/pacotes_vendidos/os_OSP_1'), { creditosUsados: 0 })));

// ---------- avaliações ----------
await env.withSecurityRulesDisabled(async (c) => {
  const f = c.firestore();
  await setDoc(doc(f, 'barbearias/B1/agendamentos/AV1'), { data: ts(agora - D), fim: ts(agora - D + 30 * 60e3), tipo: 'atendimento', status: 'concluido', clienteUid: 'u_c1', profissionalId: 'P1' });
  await setDoc(doc(f, 'barbearias/B1/agendamentos/AV2'), { data: ts(agora + D), fim: ts(agora + D + 30 * 60e3), tipo: 'atendimento', status: 'agendado', clienteUid: 'u_c1', profissionalId: 'P1' });
});
const nota = (n, extra = {}) => ({ clienteUid: 'u_c1', clienteNome: 'Cli', profissionalId: 'P1', nota: n, criadoEm: serverTimestamp(), ...extra });
await caso('Cliente avalia atendimento concluído (5 estrelas)', () => assertSucceeds(setDoc(doc(cli1, 'barbearias/B1/avaliacoes/AV1'), nota(5, { comentario: 'Ótimo' }))));
await caso('Cliente NÃO muda a avaliação depois', () => assertFails(setDoc(doc(cli1, 'barbearias/B1/avaliacoes/AV1'), nota(1))));
await caso('Cliente NÃO avalia atendimento que ainda não aconteceu', () => assertFails(setDoc(doc(cli1, 'barbearias/B1/avaliacoes/AV2'), nota(5))));
await caso('Outro cliente NÃO avalia atendimento que não é dele', () => assertFails(setDoc(doc(cli2, 'barbearias/B1/avaliacoes/AV2'), { ...nota(5), clienteUid: 'u_c2' })));
await caso('Nota fora de 1 a 5 é recusada', () => assertFails(setDoc(doc(cli1, 'barbearias/B1/avaliacoes/A1'), nota(6))));
await caso('Qualquer cliente logado lê as avaliações', () => assertSucceeds(getDoc(doc(cli2, 'barbearias/B1/avaliacoes/AV1'))));
await caso('Dono apaga avaliação abusiva', () => assertSucceeds(deleteDoc(doc(dono, 'barbearias/B1/avaliacoes/AV1'))));

console.log(`\nRESULTADO: ${ok} aprovados, ${falhou} reprovados`);
await env.cleanup();
process.exit(falhou ? 1 : 0);
