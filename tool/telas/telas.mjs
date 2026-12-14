// Tira screenshots reais do app web (barberbills.com.br/app) no modo demonstração.
import puppeteer from 'puppeteer';
const URL = 'https://barberbills.com.br/app/';
const espera = ms => new Promise(r => setTimeout(r, ms));
const b = await puppeteer.launch({ args: ['--no-sandbox'] });
const p = await b.newPage();
await p.setViewport({ width: 412, height: 915, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
p.on('console', m => console.log('console:', m.text()));
let n = 0;
async function foto(nome) { n++; await espera(2500); await p.screenshot({ path: `out/${String(n).padStart(2,'0')}-${nome}.png` }); console.log('foto', nome); }
async function semantica() {
  await p.evaluate(() => { const e = document.querySelector('flt-semantics-placeholder'); if (e) e.click(); });
  await espera(800);
}
async function toque(texto, opc = {}) {
  await semantica();
  const ok = await p.evaluate((t, exato) => {
    const els = [...document.querySelectorAll('flt-semantics, [role], flt-semantics-container *')];
    const ok = els.filter(e => { const l = (e.getAttribute('aria-label') || e.innerText || '').trim(); const r = e.getBoundingClientRect(); return r.width > 0 && (exato ? (l === t || l.split('\n')[0] === t) : l.startsWith(t)); });
    ok.sort((a, b) => { const ra = a.getBoundingClientRect(), rb = b.getBoundingClientRect(); return ra.width * ra.height - rb.width * rb.height; });
    const alvo = ok[0];
    if (!alvo) return false;
    alvo.scrollIntoView({ block: 'center' });
    window.__el = alvo;
    return true;
  }, texto, !!opc.exato);
  if (!ok) { console.log('NAO ACHEI', texto); return false; }
  await espera(700);
  const [x, y] = await p.evaluate(() => { const r = window.__el.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; });
  await p.mouse.click(x, y);
  await espera(opc.espera ?? 2500);
  return true;
}
async function rotulos() {
  await semantica();
  const l = await p.evaluate(() => [...document.querySelectorAll('flt-semantics')].map(e => (e.getAttribute('aria-label') || e.innerText || '').trim()).filter(Boolean).filter(x => x.length < 60).slice(0, 80));
  console.log('ROTULOS', JSON.stringify(l));
}
import fs from 'fs'; fs.mkdirSync('out', { recursive: true });
const tema = process.env.TEMA || 'claro';

/// Abre o app limpo, escolhe Barbearia e entra na demonstração.
async function entrarDemo() {
  await p.goto(URL, { waitUntil: 'networkidle2', timeout: 120000 });
  await p.evaluate(t => { localStorage.clear(); localStorage.setItem('flutter.tema_escuro', t === 'escuro' ? 'true' : 'false'); }, tema);
  await p.reload({ waitUntil: 'networkidle2' });
  await espera(7000);
}
async function abrirDemo() {
  await toque('Barbearia');
  await toque('Ver demonstração', { espera: 9000 });
  for (let i = 0; i < 20; i++) {
    await semantica();
    const pronto = await p.evaluate(() => [...document.querySelectorAll('flt-semantics')].some(e => /Movimento de hoje|Abrir agenda|Agendas/.test(e.getAttribute('aria-label') || e.innerText || '')));
    if (pronto) break; await espera(2000);
  }
  await espera(3000);
}

// ---------------- celular
await entrarDemo();
await rotulos();
await foto('perfis');
await abrirDemo();
await rotulos();
await foto('inicio');
await toque('Agenda', { exato: true }); await foto('agenda-dia');
await toque('Semana', { exato: true }); await foto('agenda-semana');
await toque('Mês', { exato: true }); await foto('agenda-mes');
await toque('Comandas', { exato: true }); await foto('os');
await toque('Caixa', { exato: true }); await foto('caixa');
await toque('Menu', { exato: true }); await foto('menu');
await rotulos();
for (const [item, nome] of [['Clientes', 'clientes'], ['Serviços', 'servicos'], ['Produtos', 'produtos'], ['Financeiro', 'financeiro'], ['Contas a pagar', 'contas-pagar'], ['Contas a receber', 'contas-receber']]) {
  if (await toque(item)) {
    await foto(nome);
    if (item === 'Financeiro' && await toque('Calendário', { exato: true, espera: 4000 })) await foto('fluxo-calendario');
    if (item === 'Financeiro' && await toque('Gráficos', { exato: true, espera: 4000 })) await foto('graficos');
    await toque('Voltar', { exato: true, espera: 2500 });
    await semantica();
    if (!(await p.evaluate(() => [...document.querySelectorAll('flt-semantics')].some(e => /Clientes da barbearia/.test(e.getAttribute('aria-label') || e.innerText || ''))))) await toque('Menu', { exato: true });
  }
}

// ---------------- computador (sessão nova, já na tela grande)
await p.setViewport({ width: 1440, height: 900, deviceScaleFactor: 1.5 });
await entrarDemo();
await abrirDemo();
await rotulos();
await foto('desktop-inicio');
await toque('Agendas', { exato: true, espera: 6000 }); await toque('Dia', { exato: true, espera: 4000 }); await foto('desktop-agenda');
await toque('Financeiro', { exato: true, espera: 6000 }); await foto('desktop-financeiro');
await toque('Calendário', { exato: true, espera: 5000 }); await foto('desktop-calendario');
await toque('Gráficos', { exato: true, espera: 5000 }); await foto('desktop-graficos');
await toque('Contas a pagar', { exato: true, espera: 6000 }); await foto('desktop-contas-pagar');
await toque('Contas a receber', { exato: true, espera: 6000 }); await foto('desktop-contas-receber');
await b.close();
