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
  assertSucceeds(setDoc(doc(dono, 'compras/X2'), { uid: 'u_dono', barbeariaId: 'B1', token: 't', produto: 'barberbill_pro_mensal' })));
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
await caso('Barbeiro marca "em atendimento" no próprio agendamento', () =>
  assertSucceeds(updateDoc(doc(barb, 'barbearias/B1/agendamentos/A8'), { status: 'em_atendimento' })));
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

console.log(`\nRESULTADO: ${ok} aprovados, ${falhou} reprovados`);
await env.cleanup();
process.exit(falhou ? 1 : 0);
