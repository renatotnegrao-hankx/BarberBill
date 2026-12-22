// Testes de ponta a ponta do BarberBills: app web real (build/web) + banco e login de TESTE (emuladores do Firebase).
// Nada toca os dados reais. Perfis testados: barbearia, barbeiro (duas barbearias) e cliente.
import puppeteer from 'puppeteer';
import admin from 'firebase-admin';
import http from 'http';
import fs from 'fs';
import path from 'path';

const PASTA = path.resolve(process.argv[2] || 'build/web');
const OUT = path.resolve('tool/e2e/out');
fs.mkdirSync(OUT, { recursive: true });
const espera = (ms) => new Promise((r) => setTimeout(r, ms));
let ok = 0, falhou = 0;
const falhas = [];
function confere(nome, cond, extra = '') {
  if (cond) { ok++; console.log('APROVADO  ', nome); } else { falhou++; falhas.push(nome); console.log('REPROVADO ', nome, extra); }
}

// ---------- servidor do app ----------
const tipos = { '.html': 'text/html', '.js': 'application/javascript', '.json': 'application/json', '.png': 'image/png', '.wasm': 'application/wasm', '.otf': 'font/otf', '.ttf': 'font/ttf', '.css': 'text/css', '.jpg': 'image/jpeg', '.webp': 'image/webp' };
http.createServer((req, res) => {
  let f = path.join(PASTA, decodeURIComponent(req.url.split('?')[0]));
  if (!fs.existsSync(f) || fs.statSync(f).isDirectory()) f = path.join(PASTA, 'index.html');
  res.writeHead(200, { 'Content-Type': tipos[path.extname(f)] || 'application/octet-stream' });
  fs.createReadStream(f).pipe(res);
}).listen(5055);

// ---------- dados de teste ----------
admin.initializeApp({ projectId: 'barberbill-4c64d' });
const db = admin.firestore();
const T = (ms) => admin.firestore.Timestamp.fromMillis(ms);
const H = 3600e3, D = 24 * H, agora = Date.now();
const hoje0 = new Date(); hoje0.setHours(0, 0, 0, 0);
const dia = (n, h, m = 0) => { const d = new Date(hoje0); d.setDate(d.getDate() + n); d.setHours(h, m, 0, 0); return d.getTime(); };
async function usuario(email, nome) {
  const u = await admin.auth().createUser({ email, password: 'teste123', displayName: nome });
  return u.uid;
}
const uDono = await usuario('dono@teste.com', 'Carlos Dono');
const uDono2 = await usuario('dono2@teste.com', 'Ana Centro');
const uBarb = await usuario('multi@teste.com', 'Rafael Multi');
const uCli = await usuario('cliente@teste.com', 'João Cliente');
const B = db.collection('barbearias');
await db.doc(`users/${uDono}`).set({ role: 'dono', barbeariaId: 'BT', nome: 'Carlos Dono' });
await db.doc(`users/${uDono2}`).set({ role: 'dono', barbeariaId: 'BC', nome: 'Ana Centro' });
await db.doc(`users/${uBarb}`).set({ role: 'cliente', nome: 'Rafael Multi' });
await db.doc(`users/${uCli}`).set({ role: 'cliente', nome: 'João Cliente', barbeariaFavorita: 'BT', favoritas: ['BT'] });
const cfg = { abre: '08:00', fecha: '20:00', diasAbertos: [1, 2, 3, 4, 5, 6, 7], trialAte: T(agora + 20 * D), trialInicio: T(agora - 10 * D), assinaturaAte: null, antecedenciaCancelHoras: 2 };
await B.doc('BT').set({ ...cfg, agendaInicial: true, donoUid: uDono, nome: 'Barbearia Teste', endereco: 'Rua A, 10 - Centro', proximaComanda: 1002, chavePix: 'pix@barbeariateste.com', pixCidade: 'São Paulo' });
await B.doc('BC').set({ ...cfg, donoUid: uDono2, nome: 'Barbearia Centro', endereco: 'Av. B, 200' });
await db.doc(`testes/${uDono}`).set({ barbeariaId: 'BT' });
await B.doc('BT/profissionais/P1').set({ nome: 'Rafael', email: 'multi@teste.com', comissaoPct: 50, ativo: true });
await B.doc('BT/profissionais/P2').set({ nome: 'Diego', email: '', comissaoPct: 40, ativo: true });
await B.doc('BC/profissionais/Q1').set({ nome: 'Rafael', email: 'multi@teste.com', comissaoPct: 60, ativo: true });
await B.doc('BT/servicos/S1').set({ nome: 'Corte', preco: 50, duracaoMin: 30, ativo: true });
await B.doc('BT/servicos/S2').set({ nome: 'Sobrancelha', preco: 50, duracaoMin: 15, ativo: false });
await B.doc('BT/estoque_itens/E1').set({ nome: 'Pomada', quantidade: 5, minimo: 2, ideal: 10, unidade: 'un', precoVenda: 40, custoUnit: 20 });
await B.doc('BT/estoque_itens/E2').set({ nome: 'Gel', quantidade: 1, minimo: 3, unidade: 'un', precoVenda: 30, custoUnit: 12 });
function ag(bid, id, prof, profNome, ini, cli, cliUid = null, extra = {}) {
  return B.doc(`${bid}/agendamentos/${id}`).set({ data: T(ini), fim: T(ini + 30 * 60e3), tipo: 'atendimento', status: 'agendado', profissionalId: prof, profissionalNome: profNome, servicoNome: 'Corte', servicoId: 'S1', valor: 50, duracaoMin: 30, clienteNome: cli, clienteUid: cliUid, ...extra });
}
await ag('BT', 'A1', 'P1', 'Rafael', dia(0, 19), 'Maria Hoje');
await ag('BT', 'A2', 'P1', 'Rafael', dia(1, 10), 'João Cliente', uCli);
await ag('BT', 'A3', 'P2', 'Diego', dia(3, 11), 'Pedro Futuro');
await ag('BC', 'C1', 'Q1', 'Rafael', dia(1, 15), 'Lucas Centro');
await ag('BT', 'A4', 'P2', 'Diego', dia(1, 8), 'Carla Nova', uDono2);
await B.doc('BT/comandas/OS1').set({ numero: 1001, status: 'aberta', clienteNome: 'Bruno Balcão', profissionalId: 'P1', profissionalNome: 'Rafael', formaPagamento: 'Pix', criadaEm: T(agora - H),
  itens: [{ k: 1, tipo: 'servico', nome: 'Corte', valor: 50, qtd: 1, desconto: 0, servicoId: 'S1', profissionalId: 'P1', profissionalNome: 'Rafael' }] });
await db.doc('vinculos/multi@teste.com/barbearias/BT').set({ barbeariaId: 'BT', barbeariaNome: 'Barbearia Teste', endereco: 'Rua A, 10 - Centro', profissionalId: 'P1', nome: 'Rafael', ativo: true });
await db.doc('vinculos/multi@teste.com/barbearias/BC').set({ barbeariaId: 'BC', barbeariaNome: 'Barbearia Centro', endereco: 'Av. B, 200', profissionalId: 'Q1', nome: 'Rafael', ativo: true });
console.log('dados de teste prontos');

// ---------- navegador ----------
const nav = await puppeteer.launch({ args: ['--no-sandbox'] });
async function abrir(perfil, largura = 412, altura = 915) {
  const ctx = await nav.createBrowserContext();
  const p = await ctx.newPage();
  await p.setViewport({ width: largura, height: altura, deviceScaleFactor: 1.5 });
  p.on('pageerror', (e) => console.log('ERRO NA PÁGINA:', e.message));
  p.on('console', (m) => { if (/error|Erro|exception|PERFIL/i.test(m.text())) console.log('console:', m.text().slice(0, 300)); });
  await p.goto('http://127.0.0.1:5055/?emulador=1', { waitUntil: 'networkidle2', timeout: 120000 });
  await p.evaluate((pf) => { localStorage.setItem('flutter.perfil_escolhido', JSON.stringify(pf)); localStorage.setItem('flutter.tema_escuro_v2', 'false'); }, perfil);
  await p.reload({ waitUntil: 'networkidle2' });
  await escondeAviso(p);
  await espera(6000);
  return p;
}
// o aviso "Running in emulator mode" fica por cima da barra inferior: esconder para os toques funcionarem
async function escondeAviso(p) {
  await p.evaluate(() => {
    const st = document.createElement('style');
    st.textContent = '.firebase-emulator-warning{display:none!important}';
    document.head.appendChild(st);
  });
}
async function semantica(p) {
  await p.evaluate(() => { const e = document.querySelector('flt-semantics-placeholder'); if (e) e.click(); });
  await espera(500);
}
async function rotulos(p) {
  await semantica(p);
  return p.evaluate(() => [...document.querySelectorAll('flt-semantics, [aria-label]')].map((e) => (e.getAttribute('aria-label') || e.innerText || '').trim()).filter(Boolean));
}
async function tem(p, re, tentativas = 12) {
  for (let i = 0; i < tentativas; i++) {
    const l = await rotulos(p);
    if (l.some((x) => re.test(x))) return true;
    await espera(1500);
  }
  return false;
}
async function toque(p, texto, opc = {}) {
  let achou = false;
  for (let tentativa = 0; tentativa < 6 && !achou; tentativa++) {
    await semantica(p);
    achou = await p.evaluate((t, exato, ultimo) => {
      const els = [...document.querySelectorAll('flt-semantics, [role], input, textarea')];
      const H = window.innerHeight, W = window.innerWidth;
      const ok = els.filter((e) => {
        const l = (e.getAttribute('aria-label') || e.innerText || '').trim();
        const r = e.getBoundingClientRect();
        const visivel = r.width > 0 && r.height > 0 && r.top >= 0 && r.bottom <= H + 1 && r.left >= -1 && r.right <= W + 1;
        return visivel && (exato ? (l === t || l.split('\n')[0] === t) : l.startsWith(t) || l.includes(t));
      });
      if (!ok.length) return false;
      ok.sort((a, b) => {
        const ra = a.getBoundingClientRect(), rb = b.getBoundingClientRect();
        if (ultimo) return rb.top - ra.top;
        return ra.width * ra.height - rb.width * rb.height;
      });
      const r = ok[0].getBoundingClientRect();
      window.__alvo = [r.x + r.width / 2, r.y + r.height / 2];
      return true;
    }, texto, !!opc.exato, !!opc.ultimo);
    if (!achou) {
      if (opc.semRolar) break;
      await p.mouse.move(200, 400);
      await p.mouse.wheel({ deltaY: 450 });
      await espera(700);
    }
  }
  if (!achou) {
    const l = await p.evaluate(() => [...document.querySelectorAll('flt-semantics, [aria-label]')].map((e) => (e.getAttribute('aria-label') || e.innerText || '').trim()).filter(Boolean));
    console.log('   (não achei na tela:', texto, ') — na tela:', JSON.stringify([...new Set(l)].slice(-25)));
    await foto(p, 'nao-achei-' + texto.replace(/[^a-zA-Z0-9]/g, '').slice(0, 20));
    return false;
  }
  const [x, y] = await p.evaluate(() => window.__alvo);
  await p.mouse.click(x, y);
  await espera(opc.espera ?? 1800);
  return true;
}
// rola a tela até o fim e espera parar (para não tocar no item errado enquanto ainda rola)
async function rolarTopo(p) {
  for (let i = 0; i < 6; i++) { await p.mouse.move(200, 400); await p.mouse.wheel({ deltaY: -800 }); await espera(400); }
  await espera(1500);
}
async function rolarFim(p) {
  for (let i = 0; i < 6; i++) { await p.mouse.move(200, 400); await p.mouse.wheel({ deltaY: 800 }); await espera(400); }
  await espera(2500);
}
async function digitar(p, campo, texto) {
  if (!(await toque(p, campo, { espera: 500 }))) return false;
  await p.keyboard.type(texto, { delay: 20 });
  await espera(300);
  return true;
}
let nFoto = 0;
async function foto(p, nome) { nFoto++; await espera(1500); await p.screenshot({ path: `${OUT}/${String(nFoto).padStart(2, '0')}-${nome}.png` }); }
async function entrar(p, email) {
  await tem(p, /E-mail|Entrar|cadastro/i, 10);
  await digitar(p, 'E-mail', email);
  await digitar(p, 'Senha', 'teste123');
  await toque(p, 'Entrar', { exato: true, ultimo: true, espera: 6000 });
}

// ================= BARBEARIA =================
try {
  const p = await abrir('barbearia');
  await entrar(p, 'dono@teste.com');
  confere('Barbearia: abre na aba Início', await tem(p, /Movimento de hoje|Agenda de /, 10));
  await foto(p, 'barbearia-agenda-inicial');
  const l = await rotulos(p);
  confere('Agenda: pedidos de clientes aguardando resposta em destaque (2)', await tem(p, /2 agendamentos aguardando sua resposta/));
  await toque(p, 'Aceitar', { exato: true, espera: 3500 });
  const a4 = await db.doc('barbearias/BT/agendamentos/A4').get();
  confere('Agenda: Aceitar direto no cartão (Carla Nova aceita, cliente avisado)', a4.data().confirmado === true && a4.data().resposta === 'aceito' && a4.data().avisoCliente === true, JSON.stringify(a4.data().resposta));
  confere('Agenda: cartão atualiza para 1 pendente', await tem(p, /1 agendamento aguardando sua resposta/));
  confere('Agenda: alerta de estoque crítico (Gel)', l.some((x) => /para repor/.test(x)));
  confere('Menu de baixo: Agenda, O.S., Caixa e Menu', ['Agenda', 'Comandas', 'Caixa', 'Menu'].every((t) => l.some((x) => x === t)), JSON.stringify(l.slice(-8)));
  await p.mouse.wheel({ deltaY: 500 }); await foto(p, 'barbearia-inicio-agenda');
  // O.S.: lançar consumo e fechar
  await p.mouse.wheel({ deltaY: -3000 }); await espera(800);
  await toque(p, 'Comandas', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await foto(p, 'os-lista');
  confere('O.S.: lista mostra a O.S. aberta', await tem(p, /Comanda nº 1001/));
  await toque(p, 'Comanda nº 1001', { espera: 2500 });
  confere('O.S.: tela com Lançar consumo e Fechar O.S.', await tem(p, /Lançar consumo/) && await tem(p, /Fechar comanda/));
  await foto(p, 'os-aberta');
  confere('Menu de baixo continua visível dentro da O.S. aberta', (await rotulos(p)).some((x) => /^Caixa$/.test(x)) && (await rotulos(p)).some((x) => /^Agenda$/.test(x)));
  await toque(p, 'Lançar consumo', { espera: 1500 });
  await toque(p, 'Produto do estoque', { espera: 2500 });
  await toque(p, 'Pomada', { espera: 2000 });
  await foto(p, 'os-lancar-produto');
  await toque(p, 'Lançar', { exato: true, espera: 2500 });
  confere('O.S.: produto lançado e total atualizado (R$ 90,00)', await tem(p, /90,00/));
  await foto(p, 'os-com-produto');
  await toque(p, 'Fechar comanda', { exato: true, espera: 1500 });
  await foto(p, 'os-fechar-dialogo');
  confere('Fechar O.S. com Pix: mostra QR code com o valor (Pix de R$ 90,00) e copiar código', await tem(p, /Pix de R\$\s?90,00/) && await tem(p, /Copiar código/));
  const botoes = (await rotulos(p)).filter((x) => x === 'Fechar comanda');
  if (botoes.length) {
    // o botão do diálogo é o último desenhado
    await p.evaluate(() => {
      const els = [...document.querySelectorAll('flt-semantics')].filter((e) => (e.getAttribute('aria-label') || e.innerText || '').trim() === 'Fechar comanda');
      const r = els[els.length - 1].getBoundingClientRect(); window.__alvo = [r.x + r.width / 2, r.y + r.height / 2];
    });
    const [x, y] = await p.evaluate(() => window.__alvo); await p.mouse.click(x, y); await espera(5000);
  }
  await foto(p, 'os-fechada');
  const lanc = await db.doc('barbearias/BT/lancamentos/os_OS1').get();
  confere('Fechar O.S.: movimentação no caixa ligada à O.S.', lanc.exists && lanc.data().valor === 90 && lanc.data().osNumero === 1001, JSON.stringify(lanc.data() || {}));
  confere('Fechar O.S.: lançamento traz itens, barbeiro e cliente', lanc.exists && (lanc.data().itens || []).length === 2 && lanc.data().cliente === 'Bruno Balcão' && lanc.data().profissionalNome === 'Rafael');
  const pomada = await db.doc('barbearias/BT/estoque_itens/E1').get();
  confere('Fechar O.S.: baixa no estoque (Pomada 5 → 4)', pomada.data().quantidade === 4, String(pomada.data().quantidade));
  const movs = await db.collection('barbearias/BT/estoque_movs').where('comandaId', '==', 'OS1').get();
  confere('Fechar O.S.: movimento de estoque com O.S. e usuário', movs.size === 1 && movs.docs[0].data().usuario === 'dono@teste.com');
  const coms = await db.collection('barbearias/BT/comissoes').where('comandaId', '==', 'OS1').get();
  confere('Fechar O.S.: comissão do barbeiro (50% de R$ 50 = R$ 25)', coms.size === 1 && coms.docs[0].data().valor === 25, JSON.stringify(coms.docs.map((d) => d.data())));
  const os = await db.doc('barbearias/BT/comandas/OS1').get();
  confere('Fechar O.S.: status concluída/fechada', os.data().status === 'fechada');
  confere('O.S. fechada: botão de fechar some (sem lançar de novo)', !(await rotulos(p)).includes('Fechar comanda'));
  // tentativa de fechar de novo pelo serviço é barrada pelas regras/transação
  // Caixa
  await toque(p, 'Voltar', { exato: true, semRolar: true, espera: 2000 });
  await toque(p, 'Caixa', { exato: true, ultimo: true, semRolar: true, espera: 3000 });
  confere('Caixa: venda detalhada com O.S., barbeiro e produtos', await tem(p, /Comanda nº 1001/) && await tem(p, /Produtos: 1× Pomada|Pomada/));
  await foto(p, 'caixa');
  await toque(p, 'Comanda nº 1001', { espera: 2000 });
  confere('Caixa: abre os detalhes da venda (itens, forma, situação)', await tem(p, /Recebido/) && await tem(p, /Valor total/));
  await foto(p, 'caixa-detalhe');
  await p.mouse.click(200, 40); await espera(1200);
  // Encerrar e reabrir o caixa do dia
  if (await toque(p, 'Encerrar', { exato: true, semRolar: true, espera: 1500 })) {
    await toque(p, 'Encerrar', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
    const cx1 = (await db.collection('barbearias/BT/caixas').get()).docs.map((d) => d.data());
    confere('Caixa: encerra o caixa do dia', cx1.some((c) => c.status === 'fechado'), JSON.stringify(cx1.map((c) => c.status)));
    confere('Caixa: encerrado mostra "Reabrir caixa"', await tem(p, /Reabrir caixa/, 6));
    await foto(p, 'caixa-encerrado');
    await toque(p, 'Reabrir caixa', { exato: true, semRolar: true, espera: 1500 });
    await toque(p, 'Reabrir caixa', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
    const cx2 = (await db.collection('barbearias/BT/caixas').get()).docs.map((d) => d.data());
    confere('Caixa: reabre o caixa encerrado (fica registrado quem reabriu)', cx2.some((c) => c.status === 'aberto' && (c.reaberturas || []).length === 1), JSON.stringify(cx2.map((c) => c.status)));
    confere('Caixa: reaberto volta a permitir lançar (Encerrar de novo)', await tem(p, /^Encerrar$/, 6));
  } else confere('Caixa: botão Encerrar', false);
  // Venda de produtos/consumíveis: fica dentro do Caixa (celular)
  if (await toque(p, 'Vender produto', { espera: 3000 })) {
    await toque(p, 'Mais 1 Gel', { exato: true, espera: 800 });
    await foto(p, 'venda-consumiveis');
    await toque(p, 'Registrar venda no caixa', { espera: 3500 });
    const vendas = await db.collection('barbearias/BT/lancamentos').where('origem', '==', 'venda').get();
    const gel = await db.doc('barbearias/BT/estoque_itens/E2').get();
    confere('Venda de consumíveis: registra no caixa e baixa o estoque (Gel 1 → 0)', vendas.size === 1 && vendas.docs[0].data().valor === 30 && gel.data().quantidade === 0,
      JSON.stringify({ vendas: vendas.size, gel: gel.data().quantidade }));
    confere('Venda de consumíveis: volta ao caixa com a venda', await tem(p, /Venda: 1x Gel/));
  } else confere('Venda de consumíveis: botão no caixa', false);
  // Estoque e financeiro no computador
  await p.setViewport({ width: 1440, height: 900, deviceScaleFactor: 1 });
  await espera(5000);
  await foto(p, 'desktop-inicio');
  confere('Computador: abre no Início, com Agendas no menu ao lado', await tem(p, /Movimento de hoje/, 8) && await tem(p, /Agendas/));
  await toque(p, 'Agendas', { exato: true, espera: 3000 });
  if (await toque(p, 'Financeiro', { exato: true, espera: 5000 })) {
    confere('Financeiro: visão geral (saldo atual, contas a receber e a pagar, gráfico)', await tem(p, /Saldo atual/) && await tem(p, /Contas a receber/) && await tem(p, /Fluxo dos últimos 6 meses/));
    confere('Financeiro: saldo = O.S. R$ 90 + venda R$ 30 = R$ 120,00', await tem(p, /R\$\s?120,00/));
    await foto(p, 'desktop-financeiro-inicio');
    await toque(p, 'Calendário', { exato: true, espera: 2500 });
    confere('Financeiro: calendário com saldo', await tem(p, /Saldo acumulado positivo|Saldo final/));
    confere('Financeiro: calendário com valores em duas casas decimais', await tem(p, /\d,\d\d/));
    await foto(p, 'desktop-financeiro-calendario');
    await toque(p, 'Gráficos', { exato: true, espera: 2500 }); await foto(p, 'desktop-financeiro-graficos');
    await toque(p, 'Relatórios', { exato: true, espera: 2500 }); await foto(p, 'desktop-financeiro-relatorios');
  } else confere('Financeiro: menu encontrado', false);
  // Pagamento antecipado pelo app está desligado por enquanto (pagamentoAppAtivo = false)
  if (await toque(p, 'Estoque', { exato: true, espera: 4000 })) {
    confere('Estoque: indicadores (crítico) e sugestão de compra', await tem(p, /Crítico/) && await tem(p, /Comprar:/));
    await foto(p, 'desktop-estoque');
  }
  confere('Computador: "Venda de consumíveis" saiu do menu lateral (fica no Caixa)', !(await rotulos(p)).some((x) => /^Venda de consumíveis$/.test(x)));
  {
    const r = await rotulos(p);
    confere('Menu lateral: sem Atendimento, Lembretes, Aluguel e itens duplicados do financeiro',
      !r.some((x) => /^(Atendimento|Chat|Lembretes|Aluguel de espaço|Aluguel|Cores do app|Recorrência de clientes)$/.test(x)), JSON.stringify(r.slice(0, 40)));
    confere('Menu lateral: Financeiro, Contas a pagar, Contas a receber, Fechamento de comissões e Relatório do contador',
      ['Financeiro', 'Contas a pagar', 'Contas a receber', 'Fechamento de comissões', 'Relatório do contador', 'Empresa'].every((t) => r.includes(t)), JSON.stringify(r.slice(0, 40)));
  }
  if (await toque(p, 'Contas a pagar', { exato: true, espera: 5000 })) {
    confere('Contas a pagar: tela própria com vencidas, próximos 7 dias e comissões (serviços x pacotes)',
      await tem(p, /Vencidas/) && await tem(p, /Próximos 7 dias/) && await tem(p, /Comissões do mês/) && await tem(p, /Serviços avulsos/));
    await foto(p, 'desktop-contas-pagar');
  } else confere('Contas a pagar: menu encontrado', false);
  if (await toque(p, 'Contas a receber', { exato: true, espera: 5000 })) {
    confere('Contas a receber: tela própria com recebidas no mês', await tem(p, /Recebidas no mês/) && await tem(p, /Nova conta a receber/));
    await foto(p, 'desktop-contas-receber');
  } else confere('Contas a receber: menu encontrado', false);
  await toque(p, 'Caixa', { exato: true, espera: 3500 });
  if (await toque(p, 'Vender produto', { exato: true, espera: 3000 })) {
    await toque(p, 'Mais 1 Pomada', { exato: true, espera: 800 });
    await toque(p, 'Registrar venda no caixa', { espera: 3500 });
    const vendas2 = await db.collection('barbearias/BT/lancamentos').where('origem', '==', 'venda').get();
    confere('Computador: Caixa › Vender produto registra a venda e volta ao caixa', vendas2.size === 2 && await tem(p, /Venda: 1x Pomada/), String(vendas2.size));
    await foto(p, 'desktop-venda-consumiveis');
  } else confere('Computador: botão "Vender produto" no Caixa', false);
  // Painel de recorrência de clientes (Menu › Gestão)
  {
    const cli = (i) => ({ clienteNome: `Fiel ${i}`, clienteTelefone: `1199999000${i}`, status: 'concluido', valor: 50 });
    await ag('BT', 'REC1', 'P1', 'Rafael', dia(-70, 10), 'Fiel 1', null, cli(1));
    await ag('BT', 'REC2', 'P1', 'Rafael', dia(-40, 10), 'Fiel 1', null, cli(1));
    await ag('BT', 'REC3', 'P1', 'Rafael', dia(-90, 10), 'Sumido 2', null, { ...cli(2), clienteNome: 'Sumido 2' });
    await ag('BT', 'REC4', 'P1', 'Rafael', dia(-70, 10), 'Sumido 2', null, { ...cli(2), clienteNome: 'Sumido 2' });
  }
  await toque(p, 'Empresa', { exato: true, espera: 3500 });
  confere('Empresa: reúne Cores do app, Horário de trabalho, Bloqueio de agenda e Recorrência',
    await tem(p, /Cores do app/, 6) && await tem(p, /Horário de trabalho/, 2) && await tem(p, /Bloqueio de agenda/, 2) && await tem(p, /Recorrência de clientes/, 2));
  if (await toque(p, 'Recorrência de clientes', { espera: 4000 })) {
    confere('Recorrência: painel mostra taxa de retorno e quem chamar de volta', await tem(p, /Taxa de retorno/, 8) && await tem(p, /Chamar de volta/, 4));
    confere('Recorrência: cliente sumido aparece para chamar no WhatsApp', await tem(p, /Sumido 2/, 6));
    await foto(p, 'desktop-recorrencia');
    await p.keyboard.press('Escape'); await espera(800);
    await toque(p, 'Voltar', { exato: true, ultimo: true, semRolar: true, espera: 1500 });
    await toque(p, 'Estoque', { exato: true, espera: 2500 }); // sai da tela (ela também tem uma coluna "Clientes")
  } else confere('Recorrência: item em Empresa', false);
  // Empresa: opção de aceitar agendamentos automaticamente (o servidor confirma e avisa o cliente)
  if (await toque(p, 'Empresa', { exato: true, espera: 3500 })) {
    await toque(p, 'Aceitar agendamentos automaticamente', { espera: 2500 });
    const liga = (await B.doc('BT').get()).data().aceiteAutomatico;
    confere('Empresa: liga "Aceitar agendamentos automaticamente"', liga === true, String(liga));
    await foto(p, 'desktop-empresa-aceite-automatico');
    await toque(p, 'Aceitar agendamentos automaticamente', { espera: 2500 });
    confere('Empresa: desliga o aceite automático', (await B.doc('BT').get()).data().aceiteAutomatico === false);
  } else confere('Empresa: item no menu lateral', false);
  await p.mouse.move(150, 300); await p.mouse.wheel({ deltaY: -4000 }); await espera(1200); // volta o menu lateral para o topo
  // Cadastros: cadastrar, editar e excluir
  if (await toque(p, 'Clientes', { exato: true, espera: 3000 })) {
    await toque(p, 'Novo cliente', { exato: true, espera: 1500 });
    await digitar(p, 'Nome', 'Ana Manual');
    await digitar(p, 'Telefone / WhatsApp', '11999990000');
    await toque(p, 'Salvar', { exato: true, ultimo: true, espera: 2500 });
    let ana = await db.collection('barbearias/BT/clientes').where('nome', '==', 'Ana Manual').get();
    confere('Clientes: cadastrar cliente à mão', ana.size === 1 && ana.docs[0].data().manual === true, String(ana.size));
    await foto(p, 'clientes-lista');
    await toque(p, 'Opções de Ana Manual', { exato: true, espera: 1200 });
    await toque(p, 'Editar', { exato: true, espera: 1500 });
    await digitar(p, 'Observações (opcional)', 'Prefere máquina 2');
    await toque(p, 'Salvar', { exato: true, ultimo: true, espera: 2500 });
    ana = await db.collection('barbearias/BT/clientes').where('nome', '==', 'Ana Manual').get();
    confere('Clientes: editar cliente', ana.size === 1 && ana.docs[0].data().obs === 'Prefere máquina 2', JSON.stringify(ana.docs[0]?.data().obs));
    await toque(p, 'Opções de Ana Manual', { exato: true, espera: 1200 });
    await toque(p, 'Excluir', { exato: true, espera: 1500 });
    await toque(p, 'Excluir', { exato: true, ultimo: true, espera: 2500 });
    ana = await db.collection('barbearias/BT/clientes').where('nome', '==', 'Ana Manual').get();
    confere('Clientes: excluir cliente (com confirmação)', ana.size === 0, String(ana.size));
  } else confere('Clientes: tela de clientes', false);
  if (await toque(p, 'Barbeiros', { exato: true, espera: 3000 })) {
    await toque(p, 'Opções de Diego', { exato: true, espera: 1200 });
    await toque(p, 'Excluir', { exato: true, espera: 3000 });
    confere('Barbeiros: não exclui quem tem atendimentos marcados (avisa para remarcar)', await tem(p, /Não dá para excluir Diego/));
    await foto(p, 'barbeiro-excluir-bloqueado');
    await toque(p, 'Entendi', { exato: true, espera: 1000 });
    const diego = await db.doc('barbearias/BT/profissionais/P2').get();
    confere('Barbeiros: Diego continua cadastrado', diego.exists);
    // Cadastrar barbeiro novo com e-mail de acesso ao app
    await toque(p, 'Profissional', { exato: true, ultimo: true, espera: 1500 });
    await digitar(p, 'Nome', 'Bruno Novo');
    await digitar(p, 'E-mail de acesso ao app (opcional)', 'bruno.novo@teste.com');
    await toque(p, 'Salvar', { exato: true, ultimo: true, espera: 4000 });
    const bruno = await db.collection('barbearias/BT/profissionais').where('nome', '==', 'Bruno Novo').get();
    const vinc = await db.doc('vinculos/bruno.novo@teste.com/barbearias/BT').get();
    confere('Barbeiros: cadastrar barbeiro novo com e-mail (salva e libera o acesso ao app)', bruno.size === 1 && vinc.exists && vinc.data().profissionalId === bruno.docs[0]?.id,
      JSON.stringify({ prof: bruno.size, vinculo: vinc.exists }));
    await foto(p, 'barbeiro-cadastrado');
    // Editar e excluir o barbeiro novo (sem atendimentos)
    await toque(p, 'Opções de Bruno Novo', { exato: true, espera: 1200 });
    await toque(p, 'Excluir', { exato: true, espera: 2500 });
    await toque(p, 'Excluir', { exato: true, ultimo: true, espera: 3500 });
    const bruno2 = await db.collection('barbearias/BT/profissionais').where('nome', '==', 'Bruno Novo').get();
    const vinc2 = await db.doc('vinculos/bruno.novo@teste.com/barbearias/BT').get();
    confere('Barbeiros: excluir barbeiro sem atendimentos (e tira o acesso ao app)', bruno2.size === 0 && !vinc2.exists, JSON.stringify({ prof: bruno2.size, vinculo: vinc2.exists }));
  } else confere('Barbeiros: tela de barbeiros', false);
  // Tablet: menu lateral compacto
  await p.setViewport({ width: 1180, height: 820, deviceScaleFactor: 1 });
  await espera(3000);
  await toque(p, 'Agendas', { exato: true, espera: 3000 });
  confere('Tablet deitado: menu lateral compacto e Agenda', await tem(p, /^Caixa$/) && await tem(p, /Semana|Mês|Toque em um dia/));
  await foto(p, 'tablet-deitado-inicio');
  await p.setViewport({ width: 820, height: 1180, deviceScaleFactor: 1 });
  await espera(3000);
  confere('Tablet em pé: menu lateral compacto', await tem(p, /^Estoque$/) && await tem(p, /Semana|Mês|Toque em um dia/));
  await foto(p, 'tablet-empe-inicio');
  if (await toque(p, 'Comandas', { exato: true, espera: 3000 })) {
    await foto(p, 'tablet-empe-os');
    await toque(p, 'Comanda nº 1001', { espera: 2500 });
    const caixa = await p.evaluate(() => {
      const r = [...document.querySelectorAll('flt-semantics')].filter((e) => /Estornar comanda|Fechar comanda/.test(e.textContent || e.getAttribute('aria-label') || '')).map((e) => e.getBoundingClientRect());
      return r.length ? { topo: r[0].top, base: r[0].bottom, alt: innerHeight } : null;
    });
    confere('Tablet: botão da O.S. inteiro dentro da tela', !!caixa && caixa.base <= caixa.alt && caixa.topo >= 0, JSON.stringify(caixa));
    await foto(p, 'tablet-empe-os-aberta');
  }
  await p.setViewport({ width: 412, height: 915, deviceScaleFactor: 1.5 });
  await espera(3000);
  if (await toque(p, 'Menu', { exato: true, ultimo: true, semRolar: true, espera: 2500 })) {
    if (await toque(p, 'Teste grátis:', { espera: 3000 })) {
      confere('Assinatura: planos Basic, Standard e Premium', await tem(p, /Basic/) && await tem(p, /Standard/) && await tem(p, /Premium/));
      await foto(p, 'assinatura-planos');
    }
  }
  await p.close();
} catch (e) { confere('Fluxo da barbearia sem erros', false, e.stack); }

// ================= PACOTES: venda, créditos e comissões =================
// Pacote de 10 cortes por R$ 500 → cada crédito vale R$ 50. Rafael: 50% no avulso e 40% em serviço de pacote.
async function fecharOsUI(p, numero, depois = 5000) {
  await toque(p, 'Comandas', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await toque(p, `Comanda nº ${numero}`, { espera: 2500 });
  await toque(p, 'Fechar comanda', { exato: true, espera: 1500 });
  await p.evaluate(() => {
    const els = [...document.querySelectorAll('flt-semantics')].filter((e) => (e.getAttribute('aria-label') || e.innerText || '').trim() === 'Fechar comanda');
    const r = els[els.length - 1].getBoundingClientRect(); window.__alvo = [r.x + r.width / 2, r.y + r.height / 2];
  });
  const [x, y] = await p.evaluate(() => window.__alvo); await p.mouse.click(x, y); await espera(depois);
}
try {
  await B.doc('BT/pacotes/PK1').set({ nome: '10 cortes', preco: 500, validadeDias: 90, ativo: true, itens: [{ servicoId: 'S1', nome: 'Corte', qtd: 10 }] });
  await B.doc('BT/profissionais/P1').update({ comissaoPacotePct: 40 });
  await B.doc('BT/clientes/KP').set({ nome: 'Paulo Pacote', telefone: '11988887777' });
  const base = { status: 'aberta', profissionalId: 'P1', profissionalNome: 'Rafael', formaPagamento: 'Dinheiro', criadaEm: T(agora - H), clienteNome: 'Paulo Pacote' };
  await B.doc('BT/comandas/OSP1').set({ ...base, numero: 3001, itens: [{ k: 1, tipo: 'pacote', nome: 'Pacote 10 cortes', pacoteId: 'PK1', pacoteNome: '10 cortes', validadeDias: 90,
    pacoteItens: [{ servicoId: 'S1', nome: 'Corte', qtd: 10, usados: 0, valorCredito: 50 }], clienteVendaId: 'KP', clienteVendaNome: 'Paulo Pacote', clienteVendaTelefone: '11988887777', valor: 500, qtd: 1, desconto: 0 }] });
  const p = await abrir('barbearia');
  await entrar(p, 'dono@teste.com');
  await espera(3000);
  // 1) venda do pacote
  await fecharOsUI(p, 3001);
  const venda = await db.doc('barbearias/BT/pacotes_vendidos/os_OSP1_1').get();
  confere('Pacote: venda registra o valor total e os créditos do cliente', venda.exists && venda.data().valorVenda === 500 && venda.data().creditosTotal === 10 && venda.data().status === 'ativo' && venda.data().clienteId === 'KP', JSON.stringify(venda.data() || {}));
  const lv = await db.doc('barbearias/BT/lancamentos/os_OSP1').get();
  confere('Pacote: receita da venda entra no caixa da barbearia (R$ 500)', lv.exists && lv.data().valor === 500 && lv.data().categoria === 'Venda de pacotes', JSON.stringify(lv.data() || {}));
  const cv = await db.collection('barbearias/BT/comissoes').where('comandaId', '==', 'OSP1').get();
  confere('Pacote: venda não gera comissão (só o uso)', cv.size === 0);
  // 2) uso de 1 crédito (consumo parcial) + 1 serviço avulso que NÃO está no pacote (esse é cobrado)
  const cred = { tipo: 'servico', nome: 'Corte', servicoId: 'S1', servicoNome: 'Corte', qtd: 1, desconto: 0, valor: 0, valorCredito: 50, pacoteVendaId: 'os_OSP1_1', pacoteNome: '10 cortes', profissionalId: 'P1', profissionalNome: 'Rafael' };
  await B.doc('BT/comandas/OSP2').set({ ...base, numero: 3002, itens: [{ k: 1, ...cred }, { k: 2, tipo: 'servico', nome: 'Sobrancelha', servicoId: 'S2', qtd: 1, desconto: 0, valor: 50, profissionalId: 'P1', profissionalNome: 'Rafael' }] });
  await espera(1500);
  await fecharOsUI(p, 3002);
  const v2 = (await db.doc('barbearias/BT/pacotes_vendidos/os_OSP1_1').get()).data();
  confere('Pacote: uso parcial baixa 1 crédito (restam 9)', v2.itens[0].usados === 1 && v2.creditosUsados === 1 && v2.status === 'ativo', JSON.stringify(v2.itens));
  const mc = (await db.doc('barbearias/BT/pacote_movs/os_OSP2_1').get()).data() || {};
  confere('Pacote: uso ligado a cliente, pacote, serviço, barbeiro e O.S.', mc.vendaId === 'os_OSP1_1' && mc.clienteNome === 'Paulo Pacote' && mc.servicoId === 'S1' && mc.profissionalId === 'P1' && mc.osNumero === 3002, JSON.stringify(mc));
  confere('Pacote: crédito vale R$ 50, comissão de pacote 40% = R$ 20, barbearia fica com R$ 30', mc.valorConsumido === 50 && mc.pctComissao === 40 && mc.comissao === 20 && mc.valorBarbearia === 30, JSON.stringify(mc));
  const c2 = (await db.collection('barbearias/BT/comissoes').where('comandaId', '==', 'OSP2').get()).docs.map((d) => d.data());
  confere('Comissão: serviço do pacote usa o % de pacote (40% → R$ 20)', c2.some((c) => c.origem === 'pacote' && c.pct === 40 && c.valor === 20), JSON.stringify(c2));
  confere('Comissão: serviço avulso usa o % normal (50% → R$ 25)', c2.some((c) => c.origem === 'servico' && c.pct === 50 && c.valor === 25), JSON.stringify(c2));
  confere('Financeiro: comissão do pacote NÃO vira conta a pagar individual (vai para o fechamento consolidado)',
    !(await db.doc('barbearias/BT/lancamentos/compac_os_OSP2_1').get()).exists && c2.some((c) => c.origem === 'pacote' && c.fechamentoId === null), JSON.stringify(c2));
  confere('Financeiro: serviço avulso não gera conta a pagar individual (vai para o fechamento)', !(await db.doc('barbearias/BT/lancamentos/compac_os_OSP2_2').get()).exists);
  confere('Financeiro: venda do pacote não gerou conta a pagar de comissão', (await db.collection('barbearias/BT/lancamentos').where('comandaId', '==', 'OSP1').where('origem', '==', 'comissao_pacote').get()).size === 0);
  const l2 = (await db.doc('barbearias/BT/lancamentos/os_OSP2').get()).data();
  confere('Pacote: crédito não cobra de novo no caixa (só o avulso, R$ 50)', l2.valor === 50, String(l2.valor));
  // 3) sem duplicidade: a O.S. fechada não lança de novo
  confere('Pacote: O.S. fechada não mostra "Fechar O.S." (sem uso duplicado)', !(await rotulos(p)).includes('Fechar comanda'));
  // 4) saldo insuficiente: tenta usar 10 créditos quando restam 9 → 9 com crédito e 1 passa a ser cobrado
  await B.doc('BT/comandas/OSP3').set({ ...base, numero: 3003, itens: [{ k: 1, ...cred, qtd: 10 }] });
  await espera(1500);
  await toque(p, 'Comandas', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await toque(p, 'Comanda nº 3003', { espera: 2500 });
  await toque(p, 'Fechar comanda', { exato: true, espera: 3500 });
  confere('Pacote: sem crédito suficiente avisa e passa a cobrar o que faltou', await tem(p, /passou a ser cobrado/, 4));
  await foto(p, 'pacote-credito-acabou-cobra');
  const it3 = (await db.doc('barbearias/BT/comandas/OSP3').get()).data().itens;
  confere('Pacote: comanda fica com 9 no crédito e 1 cobrado pelo preço normal', it3.length === 2 && it3.some((i) => i.pacoteVendaId && i.qtd === 9) && it3.some((i) => !i.pacoteVendaId && i.qtd === 1 && i.valor > 0), JSON.stringify(it3));
  confere('Pacote: saldo nunca fica negativo (nada consumido antes de fechar)', (await db.doc('barbearias/BT/comandas/OSP3').get()).data().status === 'aberta' && (await db.doc('barbearias/BT/pacotes_vendidos/os_OSP1_1').get()).data().itens[0].usados === 1);
  await toque(p, 'Voltar', { exato: true, ultimo: true, espera: 1200 });
  await B.doc('BT/comandas/OSP3').update({ status: 'cancelada' });
  // 5) consumo total: usa os 9 restantes → esgota
  await B.doc('BT/comandas/OSP4').set({ ...base, numero: 3004, itens: [{ k: 1, ...cred, qtd: 9 }] });
  await espera(1500);
  await espera(3000);
  await fecharOsUI(p, 3004);
  const v4 = (await db.doc('barbearias/BT/pacotes_vendidos/os_OSP1_1').get()).data();
  confere('Pacote: consumo total esgota o pacote (10 de 10)', v4.itens[0].usados === 10 && v4.status === 'esgotado', JSON.stringify(v4.itens) + v4.status);
  const m4 = (await db.doc('barbearias/BT/pacote_movs/os_OSP4_1').get()).data() || {};
  confere('Pacote: 9 créditos = R$ 450, comissão R$ 180', m4.creditos === 9 && m4.valorConsumido === 450 && m4.comissao === 180, JSON.stringify(m4));
  // 6) estorno de um uso concluído: devolve o crédito, comissão negativa e histórico preservado
  await toque(p, 'Estornar comanda', { exato: true, espera: 1500 });
  await digitar(p, 'Motivo do estorno', 'Teste de estorno');
  await toque(p, 'Estornar', { exato: true, ultimo: true, semRolar: true, espera: 5000 });
  const v5 = (await db.doc('barbearias/BT/pacotes_vendidos/os_OSP1_1').get()).data();
  confere('Estorno: devolve os créditos e o pacote volta a ficar ativo (restam 9)', v5.itens[0].usados === 1 && v5.status === 'ativo', JSON.stringify(v5.itens) + v5.status);
  const orig = await db.doc('barbearias/BT/pacote_movs/os_OSP4_1').get();
  const est = (await db.doc('barbearias/BT/pacote_movs/estorno_os_OSP4_1').get()).data() || {};
  confere('Estorno: histórico original mantido e lançamento de estorno negativo', orig.exists && est.creditos === -9 && est.comissao === -180, JSON.stringify(est));
  const c4 = (await db.collection('barbearias/BT/comissoes').where('comandaId', '==', 'OSP4').get()).docs.map((d) => d.data().valor);
  confere('Estorno: comissão do barbeiro é estornada (soma zero)', c4.length >= 2 && c4.reduce((a, b) => a + b, 0) === 0, JSON.stringify(c4));
  // 7) venda com créditos já usados não pode ser estornada
  await toque(p, 'Comandas', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await toque(p, 'Comanda nº 3001', { espera: 2500 });
  await toque(p, 'Estornar comanda', { exato: true, espera: 1500 });
  await digitar(p, 'Motivo do estorno', 'Teste');
  await toque(p, 'Estornar', { exato: true, ultimo: true, semRolar: true, espera: 4000 });
  confere('Estorno: venda de pacote com créditos já usados fica bloqueada', (await db.doc('barbearias/BT/pacotes_vendidos/os_OSP1_1').get()).data().status === 'ativo' && (await db.doc('barbearias/BT/comandas/OSP1').get()).data().status === 'fechada');
  // 8) opções novas no Lançar consumo
  await B.doc('BT/comandas/OSP5').set({ ...base, numero: 3005, itens: [] });
  await espera(1500);
  await toque(p, 'Comandas', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await toque(p, 'Comanda nº 3005', { espera: 2500 });
  await toque(p, 'Lançar consumo', { espera: 1500 });
  confere('O.S.: Lançar consumo tem "Vender pacote" e "Serviço com crédito de pacote"', await tem(p, /Vender pacote/, 4) && await tem(p, /crédito de pacote/, 2));
  await foto(p, 'os-opcoes-pacote');
  await p.keyboard.press('Escape'); await espera(1000);
  // 8b) crédito ligado ao E-MAIL do cadastro: pacote vendido no balcão (sem login do app) e serviço com outro nome
  //     ("Barba" x "Barba (pacote)") — ao fechar a comanda usa o crédito e não cobra
  await B.doc('BT/clientes/CADP').set({ nome: 'Pedro Email', email: 'pedro@teste.com', telefone: '' });
  await B.doc('BT/pacotes_vendidos/VEMAIL').set({ status: 'ativo', pacoteId: 'PK1', pacoteNome: '2 barbas', clienteId: 'CADP', clienteNome: 'Pedro E.', clienteEmail: 'pedro@teste.com',
    itens: [{ servicoId: 'SXB', nome: 'Barba (pacote)', qtd: 2, usados: 0, valorCredito: 30 }], creditosTotal: 2, creditosUsados: 0, valorVenda: 60, vendidoEm: T(agora - D) });
  await B.doc('BT/comandas/OSEM').set({ ...base, numero: 3010, clienteNome: 'Pedro', clienteEmail: 'pedro@teste.com',
    itens: [{ k: 1, tipo: 'servico', nome: 'Barba', servicoId: 'SBARBA', qtd: 1, desconto: 0, valor: 40, profissionalId: 'P1', profissionalNome: 'Rafael' }] });
  await espera(1500);
  await fecharOsUI(p, 3010);
  const vem = (await B.doc('BT/pacotes_vendidos/VEMAIL').get()).data();
  const lem = (await B.doc('BT/lancamentos/os_OSEM').get()).data() || {};
  confere('Pacote: crédito achado pelo e-mail do cadastro é usado ao fechar (não cobra)', vem.itens[0].usados === 1 && lem.valor === 0, JSON.stringify({ usados: vem.itens[0].usados, valor: lem.valor }));
  confere('Pacote: uso pelo e-mail fica no histórico do pacote', (await B.doc('BT/pacote_movs/os_OSEM_1').get()).exists);
  // 9) relatório da barbearia
  await toque(p, 'Menu', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  if (await toque(p, 'Gestão de pacotes', { espera: 4000 })) {
    confere('Gestão de pacotes: lista o pacote ativo com o cliente e os créditos', await tem(p, /Paulo Pacote/, 6) && await tem(p, /disponíveis/, 2));
    await foto(p, 'gestao-pacotes');
    await toque(p, 'Encerrados / expirados', { espera: 1500 });
    await toque(p, 'Ativos', { exato: true, espera: 1500 });
    await toque(p, 'Relatório', { exato: true, espera: 2500 });
    confere('Relatório: total vendido, créditos disponíveis e resultado', await tem(p, /Vendido em pacotes/, 6) && await tem(p, /Créditos disponíveis/, 2) && await tem(p, /Resultado da barbearia/, 2));
    await foto(p, 'relatorio-pacotes');
  } else confere('Gestão de pacotes: item no menu', false);
  await p.close();
} catch (e) { confere('Fluxo de pacotes sem erros', false, e.stack); }

// ================= PACOTE COMPRADO PELO CLIENTE NO APP (paga na barbearia) =================
try {
  // cliente pede o pacote pelo app
  const pc = await abrir('cliente');
  await entrar(pc, 'cliente@teste.com');
  await toque(pc, 'Barbearia Teste', { espera: 4000 });
  if (await toque(pc, 'Comprar (pagar na barbearia)', { espera: 2000 })) {
    await toque(pc, 'Comprar', { exato: true, ultimo: true, espera: 3000 });
  }
  const peds = (await db.collection('barbearias/BT/pacotes_vendidos').where('clienteUid', '==', uCli).get()).docs.filter((d) => d.data().status === 'pendente');
  confere('Pacote pelo app: cliente compra e o pedido fica "aguardando pagamento"', peds.length === 1 && peds[0].data().origem === 'app', String(peds.length));
  confere('Pacote pelo app: cliente vê "aguardando pagamento"', await tem(pc, /aguardando pagamento/i, 4));
  await foto(pc, 'cliente-pacote-pendente');
  await pc.close();
  const pedId = peds[0]?.id || 'nenhum';
  // barbearia recebe e marca como pago
  const p = await abrir('barbearia');
  await entrar(p, 'dono@teste.com');
  await toque(p, 'Menu', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await toque(p, 'Gestão de pacotes', { espera: 4000 });
  await toque(p, 'Aguardando pagamento', { espera: 2000 });
  confere('Gestão de pacotes: pedido do app aparece em "Aguardando pagamento"', await tem(p, /João Cliente/, 4));
  await toque(p, 'Marcar como pago', { espera: 1500 });
  await toque(p, 'Pix', { exato: true, ultimo: true, espera: 4000 });
  const vp = (await db.doc(`barbearias/BT/pacotes_vendidos/${pedId}`).get()).data() || {};
  confere('Pacote pelo app: marcado como pago libera os créditos (ativo, 10 créditos, validade)', vp.status === 'ativo' && vp.creditosTotal === 10 && !!vp.validadeAte, JSON.stringify({ s: vp.status, c: vp.creditosTotal }));
  const lp = (await db.doc(`barbearias/BT/lancamentos/pac_${pedId}`).get()).data() || {};
  confere('Pacote pelo app: pagamento entra no financeiro (Venda de pacotes, R$ 500, pago)', lp.valor === 500 && lp.categoria === 'Venda de pacotes' && lp.status === 'pago', JSON.stringify(lp));
  // comanda ligada só pelo e-mail (nome diferente do da venda): o crédito entra sozinho ao abrir a comanda
  await B.doc('BT/comandas/OSP7').set({ status: 'aberta', numero: 3007, profissionalId: 'P1', profissionalNome: 'Rafael', formaPagamento: 'Pix', criadaEm: T(agora - H),
    clienteNome: 'Joãozinho', clienteEmail: 'cliente@teste.com', itens: [{ k: 1, tipo: 'servico', nome: 'Corte', servicoId: 'S1', valor: 40, qtd: 1, desconto: 0, profissionalId: 'P1', profissionalNome: 'Rafael' }] });
  await espera(1500);
  await toque(p, 'Comandas', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await toque(p, 'Comanda nº 3007', { espera: 3500 });
  await espera(4000);
  const it7 = ((await db.doc('barbearias/BT/comandas/OSP7').get()).data().itens || [])[0] || {};
  confere('Comanda: ao abrir, serviço vira "Crédito de pacote — Corte" (R$ 0) pelo e-mail do cliente', it7.nome === 'Crédito de pacote — Corte' && it7.pacoteVendaId === pedId && it7.valor === 0, JSON.stringify(it7));
  await foto(p, 'comanda-credito-pacote');
  // fechar a comanda: consome o crédito e gera a comissão do barbeiro + conta a pagar
  await toque(p, 'Fechar comanda', { exato: true, espera: 1500 });
  await p.evaluate(() => {
    const els = [...document.querySelectorAll('flt-semantics')].filter((e) => (e.getAttribute('aria-label') || e.innerText || '').trim() === 'Fechar comanda');
    const r = els[els.length - 1].getBoundingClientRect(); window.__alvo = [r.x + r.width / 2, r.y + r.height / 2];
  });
  { const [x, y] = await p.evaluate(() => window.__alvo); await p.mouse.click(x, y); await espera(5000); }
  const com7 = await db.collection('barbearias/BT/comissoes').where('comandaId', '==', 'OSP7').get();
  confere('Pacote pelo app: ao fechar, gera a comissão do barbeiro sobre o valor do crédito', com7.size === 1 && com7.docs[0].data().valor > 0 && com7.docs[0].data().origem === 'pacote',
    JSON.stringify(com7.docs.map((d) => d.data())));
  confere('Pacote pelo app: comissão fica em aberto para o fechamento do barbeiro', com7.docs[0]?.data().fechamentoId === null,
    JSON.stringify(com7.docs.map((d) => d.data())));
  const vp2 = (await db.doc(`barbearias/BT/pacotes_vendidos/${pedId}`).get()).data() || {};
  confere('Pacote pelo app: crédito consumido baixa o saldo', (vp2.itens || []).some((i) => i.usados === 1), JSON.stringify(vp2.itens));
  await p.close();
  // cliente vê "Meus pacotes" no Perfil
  const pc2 = await abrir('cliente');
  await entrar(pc2, 'cliente@teste.com');
  await espera(3000);
  await toque(pc2, 'Ok', { exato: true, espera: 1500 });
  await toque(pc2, 'Pacotes', { exato: true, ultimo: true, semRolar: true, espera: 4000 });
  await foto(pc2, 'cliente-meus-pacotes');
  confere('Cliente: aba "Pacotes" mostra os pacotes com créditos comprados, usados e disponíveis', await tem(pc2, /Meus pacotes/i, 6) && await tem(pc2, /Disponíveis/, 3) && await tem(pc2, /Usados/, 2));
  await pc2.close();
  let pz;
  // Fechamento consolidado: todas as comissões abertas do Rafael (avulsas + pacote) viram UMA conta a pagar
  pz = await abrir('barbearia', 1400, 900); // computador: item direto no menu lateral
  await entrar(pz, 'dono@teste.com');
  await espera(3000);
  if (await toque(pz, 'Fechamento de comissões', { exato: true, espera: 4000 })) {
    // período amplo para pegar tudo do teste
    const abertasAntes = (await db.collection('barbearias/BT/comissoes').where('profissionalId', '==', 'P1').get()).docs.filter((d) => d.data().fechamentoId == null);
    if (await tem(pz, /em aberto de antes/, 2)) await toque(pz, 'Toque para incluir no período.', { espera: 2000 });
    confere('Fechamento: mostra o Rafael com o total consolidado', await tem(pz, /Rafael/, 6));
    await foto(pz, 'fechamento-comissoes');
    await toque(pz, 'Fechar e lançar', { exato: true, espera: 1500 });
    await toque(pz, 'Fechar e lançar', { exato: true, ultimo: true, semRolar: true, espera: 6000 });
    const fechs = (await db.collection('barbearias/BT/fechamentos').where('profissionalId', '==', 'P1').get()).docs;
    const f = fechs[0]?.data() || {};
    const lf = (await db.doc(`barbearias/BT/lancamentos/fech_${fechs[0]?.id}`).get()).data() || {};
    const fechadas = (await db.collection('barbearias/BT/comissoes').where('fechamentoId', '==', fechs[0]?.id || 'x').get()).size;
    confere('Fechamento: um fechamento com o detalhe (comissões avulsas e de pacote) e UMA conta a pagar',
      fechs.length === 1 && (f.comissaoIds || []).length === abertasAntes.length && fechadas === abertasAntes.length && f.valorPacote > 0
        && lf.tipo === 'pagar' && lf.origem === 'fechamento' && Math.abs(lf.valor - f.valorComissao) < 0.01,
      JSON.stringify({ n: fechs.length, ids: (f.comissaoIds || []).length, abertas: abertasAntes.length, fechadas, f, lf }));
    confere('Fechamento: comissões do Rafael saem da lista "A fechar" (não fecham duas vezes)', !(await tem(pz, /^Rafael$/, 2)));
    await toque(pz, 'Fechamentos e pagamentos', { exato: true, espera: 2500 });
    confere('Fechamento: histórico mostra o fechamento a pagar', await tem(pz, /A pagar/, 4));
    await foto(pz, 'fechamento-historico');
  } else confere('Fechamento de comissões: item no menu', false);
  await pz.close();
} catch (e) { confere('Pacote pelo app sem erros', false, e.stack); }

// ================= BARBEIRO (duas barbearias) =================
try {
  const p = await abrir('barbeiro');
  await entrar(p, 'multi@teste.com');
  confere('Barbeiro: abre no Início com resumo e atalhos (sem aluguel de cadeira)', await tem(p, /Ver agenda/) && await tem(p, /Novo agendamento/) && !(await tem(p, /Alugar cadeira/, 1)));
  confere('Barbeiro: início mostra as barbearias vinculadas e atalhos', await tem(p, /Minhas barbearias/) && await tem(p, /Abrir agenda/) && await tem(p, /Bloquear/));
  await foto(p, 'barbeiro-inicio');
  const conta = await db.doc(`barbeiros/${uBarb}`).get();
  confere('Barbeiro: conta própria criada com 15 dias de teste', conta.exists && conta.data().trialAte.toMillis() > agora + 14 * D && conta.data().trialAte.toMillis() < agora + 16 * D);
  confere('Barbeiro: pedido do cliente em destaque', await tem(p, /1 agendamento aguardando sua resposta/));
  await foto(p, 'barbeiro-pendentes');
  if (await toque(p, 'Aceitar', { exato: true, espera: 3500 })) {
    const a2 = await db.doc('barbearias/BT/agendamentos/A2').get();
    confere('Barbeiro: aceita direto no cartão (agenda da barbearia atualizada e aviso ao cliente)', a2.data().confirmado === true && a2.data().avisoCliente === true);
  } else confere('Barbeiro: botão Aceitar no cartão de pendentes', false);
  await toque(p, 'Agenda', { exato: true, ultimo: true, semRolar: true, espera: 3000 });
  confere('Barbeiro: agenda em calendário (Dia, Semana, Mês)', await tem(p, /Minha agenda/) && await tem(p, /Semana/) && await tem(p, /Mês/));
  confere('Barbeiro: filtro mostra a Barbearia Teste e a Barbearia Centro', await tem(p, /Barbearia Teste/) && await tem(p, /Barbearia Centro/));
  confere('Barbeiro: agenda abre no dia de hoje', await tem(p, /hoje/i));
  confere('Barbeiro: agenda do dia mostra as horas livres mesmo sem atendimento', await tem(p, /Livre — toque para agendar|Sem atendimento/));
  await foto(p, 'barbeiro-agenda-dia');
  await toque(p, 'Seguinte', { exato: true, semRolar: true, espera: 3000 }); // os atendimentos de teste ficam amanhã
  {
    let ok = await tem(p, /Lucas Centro/, 2) && await tem(p, /João Cliente/, 1);
    for (let k = 0; k < 6 && !ok; k++) { await p.mouse.move(200, 600); await p.mouse.wheel({ deltaY: 400 }); await espera(700); ok = await tem(p, /Lucas Centro/, 1) && await tem(p, /João Cliente/, 1); }
    confere('Barbeiro: atendimentos das duas barbearias no dia', ok);
  }
  await foto(p, 'barbeiro-agenda-amanha');
  if (await toque(p, 'Lucas Centro', { espera: 2500 }) && await toque(p, 'Recusar atendimento', { espera: 2000 })) {
    await toque(p, 'Imprevisto pessoal', { espera: 800 });
    await foto(p, 'barbeiro-recusar');
    await toque(p, 'Recusar', { exato: true, espera: 3000 });
    const c1 = await db.doc('barbearias/BC/agendamentos/C1').get();
    confere('Barbeiro: recusa com motivo (horário liberado)', c1.data().status === 'recusado' && c1.data().motivoRecusa === 'Imprevisto pessoal');
  } else confere('Barbeiro: opção Recusar atendimento', false);
  await p.mouse.move(200, 600); await p.mouse.wheel({ deltaY: -5000 }); await espera(800);
  await toque(p, 'Semana', { exato: true, semRolar: true, espera: 2500 });
  confere('Barbeiro: visão da semana (7 dias com a contagem)', await tem(p, /\d\d\/\d\d a \d\d\/\d\d/) && await tem(p, /Abrir dia/));
  await foto(p, 'barbeiro-agenda-semana');
  await toque(p, 'Mês', { exato: true, semRolar: true, espera: 2500 });
  confere('Barbeiro: visão do mês (grade do calendário)', await tem(p, /(Janeiro|Fevereiro|Março|Abril|Maio|Junho|Julho|Agosto|Setembro|Outubro|Novembro|Dezembro) \d{4}/) && await tem(p, /Sáb/));
  await foto(p, 'barbeiro-agenda-mes');
  await toque(p, 'Dia', { exato: true, semRolar: true, espera: 1500 });
  await toque(p, 'Financeiro', { exato: true, ultimo: true, semRolar: true, espera: 4000 });
  {
    const saldo = await tem(p, /Saldo do mês/);
    let viu25 = await tem(p, /25,00/, 2);
    for (let i = 0; i < 5 && !viu25; i++) { await p.mouse.move(200, 500); await p.mouse.wheel({ deltaY: 500 }); await espera(700); viu25 = await tem(p, /25,00/, 1); }
    confere('Barbeiro: financeiro simples com saldo e a comissão da O.S. (R$ 25,00)', saldo && viu25 && await tem(p, /Recebido/, 1) && await tem(p, /A receber/, 1));
    await foto(p, 'barbeiro-financeiro');
    await p.mouse.move(200, 500); await p.mouse.wheel({ deltaY: -5000 }); await espera(800);
  }
  await toque(p, 'Comissões', { semRolar: true, espera: 3000 });
  let viuBruno = await tem(p, /Corte — Bruno Balcão/, 2);
  for (let i = 0; i < 8 && !viuBruno; i++) { if (await tem(p, /^Ver todos \(/, 1)) await toque(p, 'Ver todos (', { espera: 1500 }); await p.mouse.move(200, 500); await p.mouse.wheel({ deltaY: 600 }); await espera(700); viuBruno = await tem(p, /Corte — Bruno Balcão/, 1); }
  confere('Barbeiro: comissões consolidadas por barbearia', viuBruno && await tem(p, /Barbearia Teste/, 2));
  await p.mouse.move(200, 500); await p.mouse.wheel({ deltaY: -6000 }); await espera(800);
  confere('Barbeiro: comissões separadas em serviços avulsos e de pacote', await tem(p, /Serviços avulsos/, 4) && await tem(p, /Serviços de pacote/, 2));
  await foto(p, 'barbeiro-comissoes');
  await toque(p, 'Fechamentos e pagamentos', { exato: true, semRolar: true, espera: 2500 });
  confere('Barbeiro: vê os fechamentos e pagamentos dele', await tem(p, /Fechado, a receber/, 4) && await tem(p, /Barbearia Teste/, 3));
  await foto(p, 'barbeiro-fechamentos');
  await toque(p, 'Voltar', { exato: true, semRolar: true, espera: 1500 });
  await toque(p, 'Perfil', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  confere('Barbeiro: perfil mostra o teste grátis e os planos (R$ 9,90/mês e R$ 89,90/ano)', await tem(p, /Teste grátis: faltam/) && await tem(p, /9,90/, 2) && await tem(p, /89,90/, 2));
  await foto(p, 'barbeiro-perfil-plano');
  // Abrir a agenda de uma barbearia a partir do Perfil (não pode ficar em "Carregando a barbearia")
  await toque(p, 'Abrir agenda', { espera: 8000 });
  await foto(p, 'barbeiro-abre-agenda-barbearia');
  confere('Barbeiro: "Abrir agenda" entra na agenda da barbearia (sem ficar carregando)', !(await tem(p, /Carregando a barbearia/, 1)) && await tem(p, /Semana|Mês|Dia|Agenda/, 6));
  await toque(p, 'Voltar', { exato: true, semRolar: true, espera: 2000 });
  await toque(p, 'Início', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await toque(p, 'Agenda da barbearia', { espera: 3000 });
  if (await tem(p, /Abrir a agenda de qual barbearia/, 2)) await toque(p, 'Barbearia Centro', { ultimo: true, espera: 8000 });
  await foto(p, 'barbeiro-abre-agenda-barbearia-2');
  confere('Barbeiro: ícone "Agenda da barbearia" abre a agenda (sem ficar carregando)', !(await tem(p, /Carregando a barbearia/, 1)) && await tem(p, /Semana|Mês|Dia|Agenda/, 6));
  await p.close();
} catch (e) { confere('Fluxo do barbeiro sem erros', false, e.stack); }

// ================= BARBEIRO: teste grátis acabou = só a tela de assinar =================
try {
  const ref = db.doc(`barbeiros/${uBarb}`);
  const antes = (await ref.get()).data();
  await ref.update({ trialInicio: new Date(agora - 3600e3), trialAte: new Date(agora - 60e3) });
  const p = await abrir('barbeiro');
  await entrar(p, 'multi@teste.com');
  confere('Barbeiro: sem assinatura depois do teste, vê só a tela de assinar', await tem(p, /Seu teste grátis terminou/, 10) && await tem(p, /89,90/) && await tem(p, /9,90/) && !(await tem(p, /Novo agendamento/, 1)));
  await foto(p, 'barbeiro-assinar');
  await ref.update({ assinaturaAte: new Date(agora + 30 * D) });
  confere('Barbeiro: com assinatura ativa, a área volta a abrir sozinha', await tem(p, /Ver agenda|Novo agendamento/, 10));
  await p.close();
  await ref.set(antes);
} catch (e) { confere('Barbeiro: tela de assinar sem erros', false, e.stack); }

// ================= MESMO E-MAIL, PERFIS DIFERENTES =================
try {
  const p = await abrir('cliente');
  await entrar(p, 'dono@teste.com');
  await espera(3000);
  const l = await rotulos(p);
  confere('Perfis: e-mail do dono entrando como Cliente vê só a área do cliente', !l.some((x) => /^Caixa$|Próximo cliente|Nova comanda/.test(x)) && l.some((x) => /barbearia/i.test(x)), JSON.stringify(l.slice(0, 12)));
  await foto(p, 'perfil-dono-como-cliente');
  await p.close();
} catch (e) { confere('Perfis: dono como cliente sem erros', false, e.stack); }
try {
  const p = await abrir('barbearia');
  await entrar(p, 'multi@teste.com');
  confere('Perfis: e-mail do barbeiro entrando como Barbearia abre a área do barbeiro (não o cadastro de barbearia)', await tem(p, /Ver agenda|Novo agendamento/, 10) && !(await tem(p, /Cadastre sua barbearia/, 1)));
  await foto(p, 'perfil-barbeiro-como-barbearia');
  await p.close();
} catch (e) { confere('Perfis: barbeiro como barbearia sem erros', false, e.stack); }
try {
  const p = await abrir('barbearia');
  await tem(p, /E-mail|Entrar|cadastro/i, 10);
  await toque(p, 'Criar conta', { exato: true, espera: 1500 });
  await digitar(p, 'Seu nome', 'João Cliente');
  await digitar(p, 'Nome da barbearia', 'Barbearia do João');
  await digitar(p, 'E-mail', 'cliente@teste.com');
  await digitar(p, 'Senha', 'teste123');
  await toque(p, 'Começar teste grátis', { exato: true, espera: 7000 });
  const dele = await db.collection('barbearias').where('donoUid', '==', uCli).get();
  confere('Perfis: cliente cria barbearia com o mesmo e-mail e senha (sem "e-mail já cadastrado")', dele.size === 1 && dele.docs[0].data().nome === 'Barbearia do João', String(dele.size));
  if (await tem(p, /Carregando a barbearia/, 1)) { await espera(8000); }
  confere('Perfis: entra direto na barbearia nova (Início com os ícones)', await tem(p, /Hoje na barbearia|Mais atalhos|Relatório do contador|Semana|Mês|Barbearia do João/, 15));
  await foto(p, 'perfil-cliente-cria-barbearia');
  // Trocar senha (vale para todos os perfis)
  await toque(p, 'Menu', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await rolarFim(p);
  if (await toque(p, 'Trocar senha', { exato: true, espera: 1500 })) {
    await digitar(p, 'Senha atual', 'teste123');
    await digitar(p, 'Nova senha', 'nova4567');
    await digitar(p, 'Repita a nova senha', 'nova4567');
    await foto(p, 'trocar-senha');
    await toque(p, 'Salvar nova senha', { exato: true, espera: 4000 });
    const r = await fetch(`http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'cliente@teste.com', password: 'nova4567', returnSecureToken: true }) });
    confere('Trocar senha: a nova senha passa a valer', r.ok, String(r.status));
    await admin.auth().updateUser(uCli, { password: 'teste123' }); // volta para o fluxo do cliente
  } else confere('Trocar senha: opção no menu da barbearia', false);
  await p.close();
} catch (e) { confere('Perfis: cliente cria barbearia sem erros', false, e.stack); }

// ================= CLIENTE =================
try {
  const p = await abrir('cliente');
  await entrar(p, 'cliente@teste.com');
  confere('Cliente: entra e vê a barbearia', await tem(p, /Barbearia Teste/, 15));
  confere('Cliente: vê o próprio horário agendado', await tem(p, /Corte|Rafael/));
  confere('Cliente: recebe o aviso de que o barbeiro aceitou', await tem(p, /aceitou seu horário/));
  await foto(p, 'cliente-aviso-aceite');
  await toque(p, 'Ok', { exato: true, espera: 2500 });
  const a2v = await db.doc('barbearias/BT/agendamentos/A2').get();
  confere('Cliente: marca o aviso como lido', a2v.data().avisoCliente === false);
  await foto(p, 'cliente-inicio');
  confere('Cliente: início mostra os preços dos serviços para agendar', await tem(p, /R\$\s?\d/));
  confere('Cliente: barra de menus visível já na lista de barbearias, sem a aba Atendimento', await tem(p, /^Agendamentos$/) && await tem(p, /^Agendar$/) && await tem(p, /Pacotes/) && !(await tem(p, /^Atendimento$/, 1)));
  confere('Cliente: Início no estilo BarberBills (saudação, destaque e atalhos)', await tem(p, /O que você deseja agendar hoje/, 4) && await tem(p, /Corte, Barba/, 3) && await tem(p, /^Acabamento$/, 3));
  confere('Cliente: menu tem "Pacotes" (pacotes ativos e créditos)', await tem(p, /^Pacotes$/, 3));
  confere('Cliente: mostra se a barbearia está "Aberto agora" ou "Fechado agora"', await tem(p, /Aberto agora|Fechado agora/, 4));
  if (await toque(p, 'Destaque Barbearia Teste', { exato: true, espera: 4000 })) {
    confere('Barbearia: abas Serviços, Profissionais e Sobre e botão "Agendar serviço"', await tem(p, /^Serviços$/, 6) && await tem(p, /^Profissionais$/, 2) && await tem(p, /^Sobre$/, 2) && await tem(p, /Agendar serviço/, 2));
    confere('Cliente: pacotes à venda em destaque com "Comprar (pagar na barbearia)"', await tem(p, /pacotes à venda/i, 6) && await tem(p, /Comprar \(pagar na barbearia\)/, 2) && await tem(p, /10 cortes/, 2));
    await foto(p, 'cliente-vitrine-pacotes');
  } else confere('Cliente: abre a barbearia pelos destaques', false);
  if (await toque(p, 'Agendar', { exato: true, ultimo: true, semRolar: true, espera: 4000 })) {
    confere('Cliente: agendar com barbeiros em cartões e calendário do mês inteiro',
      await tem(p, /2\. Barbeiro/, 6) && await tem(p, /3\. Dia/) && await tem(p, /(Janeiro|Fevereiro|Março|Abril|Maio|Junho|Julho|Agosto|Setembro|Outubro|Novembro|Dezembro) de \d{4}/));
    await foto(p, 'cliente-agendar');
  } else confere('Cliente: aba Agendar', false);
  // Lembretes do agendamento: até 3 avisos com antecedência, por celular e/ou e-mail, e e-mail de confirmação
  await toque(p, 'Perfil', { exato: true, espera: 2000 });
  if (await toque(p, 'Lembretes e e-mails do agendamento', { espera: 1500 })) {
    await toque(p, '1 dia antes', { exato: true, espera: 600 });
    await toque(p, '15 minutos antes', { exato: true, espera: 600 });
    await toque(p, '2 horas antes', { exato: true, espera: 600 }); // já tem 3: não deixa marcar o 4º
    await toque(p, 'Notificação no celular', { exato: true, espera: 600 }); // só por e-mail
    await foto(p, 'cliente-lembretes');
    await toque(p, 'Salvar', { exato: true, espera: 2000 });
    const uDoc = (await db.doc(`users/${uCli}`).get()).data();
    const lem = uDoc.lembretes || [];
    confere('Cliente: escolhe até 3 lembretes do agendamento', lem.length === 3 && [1440, 60, 15].every((m) => lem.includes(m)), JSON.stringify(lem));
    confere('Cliente: escolhe receber os lembretes só por e-mail', uDoc.lembretesPush === false && uDoc.lembretesEmail === true, JSON.stringify(uDoc));
    // Cores do app: combinação pronta, salva no aparelho, e volta ao padrão
    if (await toque(p, 'Cores do app', { espera: 2000 })) {
      confere('Cores: tela de personalização abre', await tem(p, /Combinações prontas/, 6) && await tem(p, /Monte a sua/, 3));
      await toque(p, 'Azul e grafite', { espera: 1500 });
      const salvo = await p.evaluate(() => localStorage.getItem('flutter.cor_destaque'));
      confere('Cores: combinação escolhida fica salva no aparelho', salvo === String(0xFF2F80ED), String(salvo));
      await foto(p, 'cliente-cores');
      // volta ao padrão para não mudar o resto dos testes
      await p.evaluate(() => ['flutter.cor_destaque', 'flutter.cor_secundaria', 'flutter.cor_mescla'].forEach((k) => localStorage.removeItem(k)));
      await toque(p, 'Voltar', { exato: true, semRolar: true, espera: 2500 });
    } else confere('Cores: item "Cores do app" no Perfil', false);
  } else confere('Cliente: opção de lembretes no perfil', false);
  await toque(p, 'Perfil', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await rolarFim(p);
  confere('Cliente: perfil tem "Sair da conta" e "Excluir minha conta"', await tem(p, /Sair da conta/) && await tem(p, /Excluir minha conta/));
  await foto(p, 'cliente-perfil');
  await p.close();
} catch (e) { confere('Fluxo do cliente sem erros', false, e.stack); }

// ================= INÍCIO NO TABLET (duas colunas), com atendimentos hoje em vários status =================
try {
  for (const [id, prof, nome, h, extra] of [['T1', 'P2', 'Diego', 8, { status: 'concluido' }], ['T2', 'P2', 'Diego', 9, { confirmado: true, resposta: 'aceito' }], ['T3', 'P2', 'Diego', 23, {}]]) {
    await ag('BT', id, prof, nome, dia(0, h), 'Cliente Tablet ' + id, null, extra);
  }
  const p = await abrir('barbearia', 800, 1280);
  await entrar(p, 'dono@teste.com');
  confere('Início no tablet: agenda do barbeiro aparece (sem bloco cinza)', await tem(p, /Agenda de /, 10));
  confere('Início no tablet: cartões de caixa e contas', await tem(p, /Caixa de hoje/, 6) && await tem(p, /a pagar/, 3));
  await foto(p, 'tablet-inicio-cards');
  await p.mouse.wheel({ deltaY: 700 }); await foto(p, 'tablet-inicio-cards-baixo');
  await p.close();
} catch (e) { confere('Início no tablet sem erros', false, e.stack); }

// ================= INÍCIO COM ÍCONES (padrão) x AGENDA PRIMEIRO (opção da empresa) =================
try {
  const p = await abrir('barbearia');
  await entrar(p, 'dono@teste.com');
  confere('Barbearia (celular): Início igual ao computador — agenda do barbeiro e movimento de hoje', await tem(p, /Agenda de /, 10) && await tem(p, /Movimento de hoje/, 6));
  await foto(p, 'barbearia-inicio-icones');
  await rolarFim(p);
  confere('Barbearia (celular): atalhos sem Contas a receber/pagar e Lembretes', await tem(p, /Acesso rápido/, 6) && !(await tem(p, /^Lembretes$/, 1)));
  await foto(p, 'barbearia-inicio-fim');
  await toque(p, 'Mais atalhos', { semRolar: true, espera: 1500 });
  await rolarFim(p);
  confere('Barbearia: "Mais atalhos" mostra o Relatório do contador e o Fechamento de comissões', await tem(p, /Relatório do contador/, 6) && await tem(p, /Fechamento de comissões/, 3),
    JSON.stringify((await rotulos(p)).slice(-25)));
  await toque(p, 'Agenda', { exato: true, ultimo: true, semRolar: true, espera: 3000 });
  confere('Barbearia: a Agenda fica no botão ao lado do Início', await tem(p, /Semana|Mês|Dia/, 8));
  await p.close();
} catch (e) { confere('Início com ícones sem erros', false, e.stack); }

// ================= TROCAR DE PERFIL (sem sair e saindo) =================
try {
  const p = await abrir('barbearia');
  await entrar(p, 'dono@teste.com');
  await tem(p, /Toque em um dia|Semana|Mês|Dia/, 10);
  await toque(p, 'Menu', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await rolarFim(p);
  await toque(p, 'Trocar perfil', { semRolar: true, espera: 3000 });
  confere('Troca de perfil: abre a escolha "Escolha o seu perfil para acessar?"', await tem(p, /Escolha o seu perfil para acessar/, 8));
  confere('Escolha de perfil: "Cliente", "Barbearia" e "Profissional"', await tem(p, /^Cliente/, 2) && await tem(p, /^Barbearia/, 2) && await tem(p, /^Profissional/, 2));
  await foto(p, 'troca-escolha');
  await toque(p, 'Cliente Quero', { espera: 6000 }); // sem pergunta de confirmação
  confere('Troca de perfil: barbearia → cliente entra na área do cliente', await tem(p, /Toque no preço|Olá/, 10) && !(await tem(p, /Escolha o seu perfil para acessar/, 1)) && !(await tem(p, /^Caixa$/, 1)));
  await foto(p, 'troca-virou-cliente');
  confere('Troca de perfil: sem o botão "Trocar perfil" no topo (fica só no menu)', !(await tem(p, /^Trocar perfil/, 2)));
  confere('Troca de perfil: a escolha fica gravada na conta', (await db.doc(`users/${uDono}`).get()).data()?.perfil === 'cliente');
  await toque(p, 'Perfil', { exato: true, ultimo: true, semRolar: true, espera: 2000 });
  await rolarFim(p);
  await toque(p, 'Trocar perfil', { semRolar: true, espera: 3000 });
  confere('Troca de perfil: do cliente abre a escolha de novo', await tem(p, /Escolha o seu perfil para acessar/, 8));
  await toque(p, 'Barbearia Dono', { espera: 7000 });
  confere('Troca de perfil: cliente → barbearia volta para o Início', await tem(p, /Movimento de hoje|Agenda de /, 10) && !(await tem(p, /Escolha o seu perfil para acessar|Toque no preço/, 1)));
  await foto(p, 'troca-virou-barbearia');
  await toque(p, 'Menu', { exato: true, ultimo: true, semRolar: true, espera: 2500 });
  await rolarFim(p);
  await toque(p, 'Sair', { exato: true, semRolar: true, espera: 2000 });
  await toque(p, 'Sair', { exato: true, ultimo: true, semRolar: true, espera: 4000 });
  await escondeAviso(p); await espera(4000);
  confere('Sair: no site leva à página pública (troca a página, sem voltar para a área logada)', /saiu=1/.test(p.url()), p.url());
  confere('Sair: sessão encerrada — volta direto para a tela de entrar (sem escolha de perfil)', await tem(p, /Criar conta/, 8) && !(await tem(p, /Escolha o seu perfil para acessar/, 1)));
  await foto(p, 'troca-sair-cliente-login');
  await p.close();
} catch (e) { confere('Troca de perfil sem erros', false, e.stack); }

// ================= CADASTRO COM PERFIL (Cliente ou Profissional & Salão) =================
try {
  let p = await abrir(null);
  confere('Entrada: abre direto na tela de entrar, sem escolha de perfil', await tem(p, /Criar conta/, 10) && !(await tem(p, /Escolha o seu perfil para acessar/, 1)));
  confere('Entrada: "Ver demonstração" discreto na tela de entrar', await tem(p, /Ver demonstração/, 3));
  await toque(p, 'Criar conta', { exato: true, espera: 1500 });
  confere('Cadastro: escolha "Cliente", "Barbearia" e "Profissional"', await tem(p, /^Cliente$/, 3) && await tem(p, /^Barbearia$/, 3) && await tem(p, /^Profissional$/, 3));
  await toque(p, 'Barbearia', { exato: true, espera: 1200 });
  await digitar(p, 'Seu nome', 'Paula Salão');
  await digitar(p, 'Nome do salão ou barbearia', 'Salão da Paula');
  await digitar(p, 'E-mail', 'paula.pro@teste.com');
  await digitar(p, 'Senha', 'teste123');
  await foto(p, 'cadastro-profissional');
  await toque(p, 'Começar teste grátis', { exato: true, espera: 9000 });
  const up = (await admin.auth().getUserByEmail('paula.pro@teste.com').catch(() => null));
  const dp = up ? (await db.doc(`users/${up.uid}`).get()).data() || {} : {};
  const bp = up ? await db.collection('barbearias').where('donoUid', '==', up.uid).get() : { size: 0 };
  confere('Cadastro Barbearia: grava o perfil "barbearia" e cria o salão', dp.perfil === 'barbearia' && bp.size === 1, JSON.stringify(dp));
  confere('Cadastro Barbearia: entra direto no salão', await tem(p, /Movimento de hoje|Agenda de |Salão da Paula|Semana|Mês/, 15));
  await p.close();
  // novo aparelho: entra e vai sozinho para o perfil escolhido no cadastro
  p = await abrir(null);
  await entrar(p, 'paula.pro@teste.com');
  confere('Login: profissional entra direto no salão (perfil gravado na conta)', await tem(p, /Movimento de hoje|Agenda de |Salão da Paula|Semana|Mês/, 15) && !(await tem(p, /Escolha o seu perfil|Toque no preço/, 1)));
  await p.close();
  // na aba Entrar dá para escolher outro perfil nos cartões
  p = await abrir(null);
  await tem(p, /Criar conta/, 10);
  confere('Entrar: mostra os cartões Cliente, Barbearia e Profissional', await tem(p, /^Cliente$/, 3) && await tem(p, /^Barbearia$/, 3) && await tem(p, /^Profissional$/, 3));
  await toque(p, 'Cliente', { exato: true, espera: 1000 });
  await digitar(p, 'E-mail', 'paula.pro@teste.com');
  await digitar(p, 'Senha', 'teste123');
  await toque(p, 'Entrar', { exato: true, ultimo: true, espera: 8000 });
  confere('Entrar escolhendo Cliente: abre a área do cliente e grava na conta', await tem(p, /Toque no preço|Olá|barbearia/i, 12) && !(await tem(p, /Movimento de hoje/, 1))
    && (await db.doc(`users/${up.uid}`).get()).data()?.perfil === 'cliente');
  await p.close();
  // profissional (barbeiro)
  p = await abrir(null);
  await toque(p, 'Criar conta', { exato: true, espera: 1500 });
  await toque(p, 'Profissional', { exato: true, espera: 1200 });
  await digitar(p, 'Seu nome', 'Pedro Profissional');
  await digitar(p, 'E-mail', 'pedro.prof@teste.com');
  await digitar(p, 'Senha', 'teste123');
  await toque(p, 'Criar conta', { exato: true, ultimo: true, espera: 9000 });
  const ur = (await admin.auth().getUserByEmail('pedro.prof@teste.com').catch(() => null));
  const dr = ur ? (await db.doc(`users/${ur.uid}`).get()).data() || {} : {};
  const br = ur ? await db.collection('barbearias').where('donoUid', '==', ur.uid).get() : { size: 1 };
  confere('Cadastro Profissional: grava o perfil "profissional", não cria salão e abre a área do profissional', dr.perfil === 'profissional' && br.size === 0 && !(await tem(p, /Cadastre sua barbearia|Toque no preço/, 2)), JSON.stringify(dr));
  await foto(p, 'cadastro-profissional-barbeiro');
  await p.close();
  // cliente
  p = await abrir(null);
  await toque(p, 'Criar conta', { exato: true, espera: 1500 });
  await toque(p, 'Cliente', { exato: true, espera: 1200 });
  await digitar(p, 'Seu nome', 'Caio Cliente');
  await digitar(p, 'E-mail', 'caio.cli@teste.com');
  await digitar(p, 'Senha', 'teste123');
  await toque(p, 'Criar conta', { exato: true, ultimo: true, espera: 8000 });
  const uc = (await admin.auth().getUserByEmail('caio.cli@teste.com').catch(() => null));
  const dc = uc ? (await db.doc(`users/${uc.uid}`).get()).data() || {} : {};
  confere('Cadastro Cliente: grava o perfil "cliente" e abre a área do cliente', dc.perfil === 'cliente' && await tem(p, /Toque no preço|Olá|barbearia/i, 12), JSON.stringify(dc));
  await p.close();
  p = await abrir(null);
  await entrar(p, 'caio.cli@teste.com');
  confere('Login: cliente entra direto na área do cliente', await tem(p, /Toque no preço|Olá|barbearia/i, 12) && !(await tem(p, /Escolha o seu perfil|Movimento de hoje/, 1)));
  await p.close();
} catch (e) { confere('Cadastro com perfil sem erros', false, e.stack); }

// ================= PAGAMENTO PELO APP (cliente) =================
try {
  await db.doc('barbearias/BT').update({ mpConectado: true, mpConta: 'barbearia@teste.com', pagamentoApp: 'opcional' });
  const p = await abrir('cliente');
  await entrar(p, 'cliente@teste.com');
  await espera(4000);
  await toque(p, 'Ok', { exato: true, espera: 1500 });
  await toque(p, 'Barbearia Teste', { espera: 4000 });
  await toque(p, 'Ok', { exato: true, espera: 1500 });
  await toque(p, 'Agendamentos', { exato: true, ultimo: true, espera: 3000 });
  await espera(4000);
  confere('Pagamento desligado: cliente NÃO vê "Pagar agora"', !(await tem(p, /Pagar agora/, 3)));
  await foto(p, 'cliente-sem-pagar-agora');
  // Cancelado pelo próprio cliente some das telas dele; cancelado pela barbearia continua no histórico
  await ag('BT', 'CXC', 'P1', 'Rafael', dia(2, 9), 'João Cliente', uCli, { servicoNome: 'Sobrancelha Cancelada', status: 'cancelado', canceladoPor: 'cliente', canceladoEm: T(agora) });
  await ag('BT', 'CXB', 'P1', 'Rafael', dia(2, 11), 'João Cliente', uCli, { servicoNome: 'Pigmentação Cancelada', status: 'cancelado', canceladoPor: 'barbearia', canceladoEm: T(agora) });
  await espera(3000);
  confere('Cliente: horário que ele mesmo cancelou não aparece (nem no histórico)', !(await tem(p, /Sobrancelha Cancelada/, 3)));
  confere('Cliente: horário cancelado pela barbearia continua no histórico', await tem(p, /Pigmentação Cancelada/, 6));
  await foto(p, 'cliente-cancelado-some');
  await db.doc('barbearias/BT/agendamentos/A2').update({ pagamento: { status: 'aprovado', valor: 50, mpPaymentId: '123', metodo: 'bank_transfer' } });
  confere('Pagamento: horário aparece como pago pelo app', await tem(p, /Pago pelo app/, 10));
  await foto(p, 'cliente-pago');
  await p.close();
  await db.doc('barbearias/BT').update({ mpConectado: false, pagamentoApp: 'desligado' });
} catch (e) { confere('Fluxo de pagamento sem erros', false, e.stack); }

// ================= INÍCIO DO CLIENTE: "Meus agendamentos" com a situação real =================
try {
  await ag('BT', 'CONC', 'P2', 'Diego', dia(2, 14), 'João Cliente', uCli, { servicoNome: 'Hidratação Concluída', status: 'concluido' });
  await ag('BT', 'VIVO', 'P2', 'Diego', dia(3, 16), 'João Cliente', uCli, { servicoNome: 'Platinado Marcado' });
  await ag('BT', 'ACEITO', 'P2', 'Diego', dia(3, 18), 'João Cliente', uCli, { servicoNome: 'Luzes Aceitas', confirmado: true, resposta: 'aceito' });
  await ag('BT', 'CONC2', 'P2', 'Diego', dia(-1, 10), 'João Cliente', uCli, { servicoNome: 'Corte Recente', status: 'concluido' });
  await ag('BT', 'CONC3', 'P2', 'Diego', dia(-10, 10), 'João Cliente', uCli, { servicoNome: 'Barba Antiga', status: 'concluido' });
  const it = (id, h, d, serv) => ({ id, bid: 'BT', barbeariaNome: 'Barbearia Teste', servicoNome: serv, profissionalNome: 'Rafael', data: T(dia(d, h)) });
  await db.doc(`users/${uCli}`).update({ ultimos: [it('CXC', 9, 2, 'Sobrancelha Cancelada'), it('CONC', 14, 2, 'Hidratação Concluída'), it('VIVO', 16, 3, 'Platinado Marcado'), it('ACEITO', 18, 3, 'Luzes Aceitas')] });
  const p = await abrir('cliente');
  await entrar(p, 'cliente@teste.com');
  await espera(5000);
  await toque(p, 'Ok', { exato: true, semRolar: true, espera: 1500 });
  await toque(p, 'Agendar', { exato: true, ultimo: true, semRolar: true, espera: 3000 });
  await rolarTopo(p);
  confere('Cliente (Agendar): "Meus agendamentos" fica na aba Agendar, não no Início', await tem(p, /Meus agendamentos/i, 6));
  confere('Cliente (Agendar): horário esperando o barbeiro aparece como "aguardando confirmação"', await tem(p, /Platinado Marcado[\s\S]*Status: aguardando confirmação/, 10));
  confere('Cliente (Agendar): horário aceito aparece como "confirmado"', await tem(p, /Luzes Aceitas[\s\S]*Status: confirmado/, 4));
  confere('Cliente (Agendar): horário concluído sai de Próximos', !(await tem(p, /Hidratação Concluída[\s\S]*Status: (aguardando|confirmado)/, 2)));
  confere('Cliente (Agendar): horário que ele cancelou some', !(await tem(p, /Sobrancelha Cancelada/, 2)));
  confere('Cliente (Agendar): Anteriores mostra só os 2 últimos concluídos', await tem(p, /Corte Recente/, 4) && !(await tem(p, /Barba Antiga/, 2)));
  await toque(p, 'Agendamentos', { exato: true, ultimo: true, semRolar: true, espera: 4000 });
  confere('Cliente (Agendamentos): mostra só os 5 últimos agendamentos', await tem(p, /Últimos 5 agendamentos/i, 8));
  await foto(p, 'cliente-ultimos-5');
  if (await toque(p, 'Avaliar atendimento', { espera: 2000 })) {
    await toque(p, '5 estrelas', { exato: true, semRolar: true, espera: 800 });
    await toque(p, 'Enviar avaliação', { exato: true, semRolar: true, espera: 4000 });
    confere('Cliente: avalia o atendimento concluído com estrelas', await tem(p, /Sua avaliação/, 8));
  } else confere('Cliente: botão "Avaliar atendimento" nos concluídos', false);
  await foto(p, 'cliente-inicio-meus-agendamentos');
  await p.close();
} catch (e) { confere('Início do cliente sem erros', false, e.stack); }

// ================= PAINEL DO ADMINISTRADOR (área restrita, computador) =================
try {
  const ua = await admin.auth().createUser({ email: 'admin@barberbills.com.br', password: 'teste123', displayName: 'Admin' });
  await db.doc('admins/admin@barberbills.com.br').set({ ativo: true });
  await db.doc('alugueis/ALADM').set({ barbeariaId: 'BT', barbeariaNome: 'Barbearia Teste', status: 'confirmado', valor: 500, taxaPct: 2, confirmadoEm: T(Date.now()), inicio: T(Date.now()), tipo: 'mes', locatarioNome: 'Barbeiro Locatário', cadeiraNome: 'Cadeira 1' });
  const ctx = await nav.createBrowserContext();
  const p = await ctx.newPage();
  await p.setViewport({ width: 1440, height: 900, deviceScaleFactor: 1 });
  p.on('pageerror', (e) => console.log('ERRO NA PÁGINA:', e.message));
  await p.goto('http://127.0.0.1:5055/?emulador=1&admin=1', { waitUntil: 'networkidle2', timeout: 120000 });
  await escondeAviso(p);
  await espera(6000);
  confere('Admin: área restrita pede login', await tem(p, /Área restrita/, 10));
  await digitar(p, 'E-mail', 'admin@barberbills.com.br');
  await digitar(p, 'Senha', 'teste123');
  await toque(p, 'Entrar', { exato: true, espera: 7000 });
  confere('Admin: entra no painel (visão geral)', await tem(p, /Barbearias cadastradas/, 12) && await tem(p, /Receita recorrente mensal/, 3));
  await foto(p, 'admin-visao-geral');
  await p.mouse.click(120, 272); await espera(3500); // menu lateral: Aluguel de cadeiras
  confere('Admin: comissão de aluguel por barbearia (2% de R$ 500 = R$ 10)', await tem(p, /Barbearia Teste — comissão R\$\s?10,00/, 8));
  await foto(p, 'admin-alugueis');
  confere('Admin: lista todas as barbearias (também as sem aluguel)', await tem(p, /Sem aluguel/, 4));
  await toque(p, 'Gerar contas a receber', { semRolar: true, espera: 1500 });
  await toque(p, 'Lançar', { exato: true, ultimo: true, semRolar: true, espera: 3000 });
  const fin0 = (await db.collection('admin_financeiro').get()).docs.map((d) => d.data());
  confere('Admin: gera a comissão como conta a receber', fin0.some((f) => f.categoria === 'Comissão aluguel de cadeira' && f.status === 'aberto' && f.valor === 10), JSON.stringify(fin0));
  await toque(p, 'Barbearia Teste — comissão', { semRolar: true, espera: 1500 }); // abre o detalhe
  confere('Admin: detalhe mostra cada aluguel da barbearia', await tem(p, /Mensal/, 4));
  await foto(p, 'admin-alugueis-detalhe');
  await toque(p, 'Marcar recebida', { exato: true, semRolar: true, espera: 1500 });
  await toque(p, 'Recebida', { exato: true, ultimo: true, semRolar: true, espera: 3000 });
  const fin = (await db.collection('admin_financeiro').get()).docs.map((d) => d.data());
  confere('Admin: comissão recebida entra no financeiro', fin.length === 1 && fin.some((f) => f.categoria === 'Comissão aluguel de cadeira' && f.status === 'pago' && f.valor === 10), JSON.stringify(fin));
  await p.keyboard.press('Escape'); await espera(800);
  await p.keyboard.press('Escape'); await espera(800);
  if (!(await toque(p, 'Guia 5 de 5', { semRolar: true, espera: 3500 }))) await toque(p, 'Financeiro', { semRolar: true, espera: 3500 }); // menu lateral: Financeiro
  await foto(p, 'admin-financeiro');
  confere('Admin: financeiro mostra o recebido', await tem(p, /Recebido no mês/, 6) && await tem(p, /Comissão aluguel de cadeiras/, 4));
  await foto(p, 'admin-financeiro');
  await p.close();
  await admin.auth().deleteUser(ua.uid);
} catch (e) { confere('Painel do administrador sem erros', false, e.stack); }

console.log(`\nRESULTADO E2E: ${ok} aprovados, ${falhou} reprovados${falhas.length ? '\n - ' + falhas.join('\n - ') : ''}`);
fs.writeFileSync(`${OUT}/resultado.txt`, `${ok} aprovados, ${falhou} reprovados\n${falhas.join('\n')}\n`);
await nav.close();
process.exit(falhou ? 1 : 0);
