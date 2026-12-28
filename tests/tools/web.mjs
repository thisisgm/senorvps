// Same steps in Chrome and in Blood Browser, through playwright-core
import { chromium } from 'playwright-core';
const which = process.argv[2], base = 'http://127.0.0.1:8088';
const b = which === 'chrome' ? await chromium.launch() : await chromium.connectOverCDP('http://127.0.0.1:9333');
const step = async (n, f) => {
  try { console.log(n + ': ' + JSON.stringify(await f())); } catch (e) { console.log(n + ': ERROR ' + String(e.message).split('\n')[0]); }
};
const c = await b.newContext();
const p = await c.newPage();
p.setDefaultTimeout(8000);
await step('app open', async () => { await p.goto(base + '/app.html'); return 'ok'; });
await step('app title', () => p.title());
await step('app items', () => p.locator('.c').count());
await step('app last', () => p.locator('.c').last().innerText());
await p.goto(base + '/form.html');
await step('type number', async () => { await p.click('#n'); await p.keyboard.type('12.99'); return p.inputValue('#n'); });
await step('fill date', async () => { await p.fill('#d', '2026-12-27'); return p.inputValue('#d'); });
await step('maxlength', async () => { await p.click('#t'); await p.keyboard.insertText('abcdefgh'); return p.inputValue('#t'); });
await step('type append', async () => { await p.focus('#v'); await p.keyboard.press('End'); await p.keyboard.type('X'); return p.inputValue('#v'); });
await step('submit', async () => { await p.click('button'); return p.textContent('#o'); });
await p.goto(base + '/text.html');
await step('text', () => p.innerText('body'));
await step('two tabs', async () => {
  const q = await c.newPage();
  await q.goto(base + '/small.html');
  await p.goto(base + '/small.html');
  const w = k => new Promise(r => setTimeout(() => {
    for (let i = 0; i < 20; i++) localStorage.setItem(k + i, '1');
    document.cookie = k + '=1';
    r();
  }, 100));
  await Promise.all([p.evaluate(w, 'a'), q.evaluate(w, 'b')]);
  return p.evaluate(() => [localStorage.length, document.cookie.split('; ').sort().join()]);
});
await b.close();
