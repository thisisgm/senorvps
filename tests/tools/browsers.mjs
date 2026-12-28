// browsers.mjs <name> <cdp url or -> <real|speed>: the same work in each browser. real: words and title of live pages. speed: median ms of three jobs.
import { chromium } from 'playwright-core';
const [name, url, what] = process.argv.slice(2);
const t0 = Date.now(), b = url === '-' ? await chromium.launch() : await chromium.connectOverCDP(url);
const med = a => a.sort((x, y) => x - y)[a.length >> 1];
if (what === 'real') {
  const pages = ['https://news.ycombinator.com', 'https://nixos.org', 'https://github.com/pingdotgg/t3code', 'https://react.dev/learn', 'https://en.wikipedia.org/wiki/Nix_(package_manager)', 'https://vite.dev/guide/', 'https://tailwindcss.com/docs/installation', 'https://ui.shadcn.com/docs/components/button', 'https://nextjs.org/docs', 'https://excalidraw.com', 'https://todomvc.com/examples/react/dist/'];
  await Promise.all(pages.map(async u => {
    let r; const p = await (await b.newContext()).newPage(), t = Date.now();
    try { await p.goto(u, { waitUntil: 'load', timeout: 25000 }); const ms = Date.now() - t; await p.waitForTimeout(1500);
      const w = (await p.innerText('body', { timeout: 6000 })).split(/\s+/).length, k = await p.locator('a,button,input').count();
      r = `${w} words, ${k} controls, ${ms} ms, shot ${(await p.screenshot({ timeout: 9000 }).catch(() => ({ length: 0 }))).length >> 10} KB`;
    } catch (e) { r = 'ERROR ' + String(e.message).split('\n')[0].slice(0, 90); }
    console.log(u.slice(8, 48).padEnd(41), name.padEnd(9), r); await p.close().catch(() => {});
  }));
} else {
  const base = 'http://127.0.0.1:8088', T = {};
  const c = await b.newContext();
  for (let i = 0; i < 12; i++) {
    const go = async (k, f) => { const s = performance.now(); await f(); (T[k] ??= []).push(performance.now() - s); };
    const p = await c.newPage();
    await go('open+read 2000 items', async () => { await p.goto(base + '/app.html'); if (await p.locator('.c').count() !== 2000) throw 'items'; });
    await go('fill form+submit', async () => { await p.goto(base + '/form.html'); await p.fill('#n', '5'); await p.fill('#d', '2026-12-27'); await p.click('button'); if (!(await p.textContent('#o')).startsWith('5|2026')) throw 'form'; });
    await go('screenshot', () => p.screenshot()); await p.close();
  }
  console.log(name.padEnd(9), Object.entries(T).map(([k, v]) => `${k} ${med(v).toFixed(0)} ms`).join(', '));
}
await b.close();
