// flows.mjs: one agent job in each browser setup, fresh browser each time: open an app, read 2,000 items, fill and send a form, screenshot.
// Prints median time, peak memory (PSS of the browser and everything it started) and what the form really sent.
import { chromium as pw } from 'playwright-core';
import { chromium as bw } from 'bloodwright-core';
import { spawn, execSync } from 'child_process';
import { readFileSync, readdirSync } from 'fs';
const base = 'http://127.0.0.1:8088', wait = ms => new Promise(r => setTimeout(r, ms)), blood = '/w/bin/blood-browser';
const attach = (cmd, args, port) => async () => {
  const s = spawn(cmd, args, { stdio: 'ignore' });
  for (let i = 0; i < 200; i++) { try { const b = await pw.connectOverCDP('http://127.0.0.1:' + port); return [b, () => s.kill('SIGKILL')]; } catch { await wait(10); } }
  s.kill('SIGKILL'); throw Error('no start');
};
const S = {
  'Playwright + Chrome': async () => [await pw.launch(), () => {}],
  'Bloodwright + Chrome': async () => [await bw.launch({ engine: 'chromium', executablePath: execSync('ls /root/.cache/ms-playwright/chromium_headless_shell-*/*/chrome-headless-shell').toString().trim(), chromiumSandbox: false }), () => {}],
  'Bloodwright + Blood Browser': async () => [await bw.launch({ engine: 'blood', executablePath: blood }), () => {}],
  'Playwright + Blood Browser': attach(blood, ['serve', '--cdp', '--port', '9433'], 9433),
  'Playwright + Obscura': attach('/w/bin/obscura', ['serve', '--port', '9434', '--allow-private-network'], 9434),
};
const pss = () => { // everything below this process, without the process itself
  const kids = {}, sum = p => (kids[p] || []).reduce((a, c) => { let k = 0; try { k = +readFileSync(`/proc/${c}/smaps_rollup`, 'utf8').match(/^Pss:\s+(\d+)/m)[1]; } catch {} return a + k + sum(c); }, 0);
  for (const p of readdirSync('/proc').filter(x => /^\d+$/.test(x))) try { const pp = readFileSync(`/proc/${p}/stat`, 'utf8').split(') ')[1].split(' ')[1]; (kids[pp] ??= []).push(p); } catch {}
  return sum(process.pid) / 1024;
};
const runs = +process.argv[2] || 7, T = {}, M = {}, A = {};
for (let i = 0; i < runs; i++) for (const [n, start] of Object.entries(S)) {
  let peak = 0, stop = () => {}, b; const poll = i % 2 ? setInterval(() => { peak = Math.max(peak, pss()); }, 60) : 0, t = performance.now();
  try {
    [b, stop] = await start(); const p = await (await b.newContext()).newPage(); p.setDefaultTimeout(6000);
    await p.goto(base + '/app.html'); const items = await p.locator('.c').count();
    await p.goto(base + '/form.html'); await p.click('#n'); await p.keyboard.type('12.99'); await p.fill('#d', '2026-12-27'); await p.click('button');
    const sent = await p.textContent('#o'); const shot = await p.screenshot();
    (A[n] ??= new Set()).add(`${items} items, sent "${sent}", screenshot ${shot.length >> 10} KB`);
  } catch (e) { (A[n] ??= new Set()).add('ERROR ' + String(e.message).split('\n')[0].slice(0, 100)); }
  if (!poll) (T[n] ??= []).push(performance.now() - t); else { peak = Math.max(peak, pss()); (M[n] ??= []).push(peak); clearInterval(poll); }
  await Promise.race([b?.close().catch(() => {}), wait(1500)]); stop(); await wait(60);
}
const med = a => a?.sort((x, y) => x - y)[a.length >> 1]?.toFixed(0);
for (const n in S) console.log(n.padEnd(28), `${med(T[n])} ms, ${med(M[n])} MB |`, [...A[n]].join(' / '));
process.exit(0);
