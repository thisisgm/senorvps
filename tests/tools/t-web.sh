#!/bin/bash
cd /w/web && (python3 -m http.server 8088 --bind 127.0.0.1 >/dev/null 2>&1 &)
(/w/bin/blood-browser serve --cdp --port 9333 > /w/bb-serve.log 2>&1 &)
sleep 2
cp /w/web.mjs /w/node/web.mjs; cd /w/node || exit
timeout 50 node web.mjs chrome > /w/r-chrome.txt 2>&1 &
timeout 50 node web.mjs blood > /w/r-blood.txt 2>&1 &
wait %1 %2 2>/dev/null
echo "== chrome"; cat /w/r-chrome.txt; echo "== lines that differ in blood"; diff /w/r-chrome.txt /w/r-blood.txt && echo none
echo "== real pages: words in the text, chrome / blood"
cat > real.mjs <<'E'
import { chromium } from 'playwright-core';
const blood = process.argv[2] === 'blood';
const b = blood ? await chromium.connectOverCDP('http://127.0.0.1:9333') : await chromium.launch();
for (const u of ['https://news.ycombinator.com', 'https://nixos.org', 'https://github.com/pingdotgg/t3code', 'https://react.dev/learn', 'https://en.wikipedia.org/wiki/Nix_(package_manager)', 'https://www.npmjs.com/package/react', 'https://docs.python.org/3/library/json.html', 'https://vite.dev/guide/']) {
  const p = await (await b.newContext()).newPage(); const t = Date.now();
  try { await p.goto(u, { waitUntil: 'load', timeout: 20000 }); await p.waitForTimeout(500);
    const w = (await p.innerText('body', { timeout: 5000 })).split(/\s+/); console.log(u.slice(8, 40), 'words', w.length, 'title', JSON.stringify((await p.title()).slice(0, 40)), Date.now() - t - 500 + 'ms');
  } catch (e) { console.log(u.slice(8, 40), 'ERROR', String(e.message).split('\n')[0].slice(0, 90)); }
  await p.close().catch(() => {});
}
await b.close();
E
timeout 55 node real.mjs chrome > /w/p-chrome.txt 2>&1 &
timeout 55 node real.mjs blood > /w/p-blood.txt 2>&1 &
wait %3 %4 2>/dev/null
paste -d'\n' /w/p-chrome.txt /w/p-blood.txt
