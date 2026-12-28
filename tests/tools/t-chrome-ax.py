import json, os, subprocess, time, glob, re
E = dict(os.environ, DISPLAY=':78', HOME='/root', XDG_RUNTIME_DIR='/tmp/xr', CUA_DRIVER_RS_TELEMETRY_ENABLED='0')
os.makedirs('/tmp/xr', 0o700, exist_ok=True)
Q = dict(env=E, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
web = subprocess.Popen(['python3', '-m', 'http.server', '8088', '--bind', '127.0.0.1'], cwd='/w/web', **Q)
x = subprocess.Popen(['Xvnc', ':78', '-geometry', '1440x900', '-SecurityTypes', 'None', '-localhost', '-rfbport', '5978'], **Q); time.sleep(1)
subprocess.Popen(['openbox', '--sm-disable'], **Q); subprocess.Popen(['/usr/libexec/at-spi-bus-launcher', '--launch-immediately'], **Q); time.sleep(1)
p = subprocess.Popen(['/w/bin/cua-driver', 'mcp'], env=E, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
n = 0
def rpc(m, **a):
    global n; n += 1
    p.stdin.write(json.dumps({'jsonrpc': '2.0', 'id': n, 'method': m, 'params': a}) + '\n'); p.stdin.flush()
    while True:
        r = json.loads(p.stdout.readline())
        if r.get('id') == n: return r.get('result', r)
def call(t, **a):
    r = rpc('tools/call', name=t, arguments=a); return r.get('structuredContent') or r, r
rpc('initialize', protocolVersion='2025-06-18', capabilities={}, clientInfo={'name': 't', 'version': '1'})
tools = rpc('tools/list')['tools']; print('cua tool list:', len(tools), 'tools,', len(json.dumps(tools)), 'characters')
B = sorted(glob.glob('/root/.cache/ms-playwright/chromium-*/chrome-linux*/chrome'))[-1]
for flag in ([], ['--force-renderer-accessibility']):
    c = subprocess.Popen([B, '--no-sandbox', '--no-first-run', '--user-data-dir=/tmp/cx%d' % time.time(), *flag, 'http://127.0.0.1:8088/form.html'], **Q); time.sleep(5)
    s, _ = call('list_windows'); w = [i for i in s.get('windows', []) if 'Form' in i['title']]
    print(flag, [i['title'] for i in s.get('windows', [])])
    if w:
        t = time.perf_counter(); s, r = call('get_window_state', pid=w[0]['pid'], window_id=w[0]['window_id'], include_screenshot=False)
        txt = s.get('tree_markdown') or json.dumps(r); print(round((time.perf_counter() - t) * 1000), 'ms', len(txt), 'characters'); print('\n'.join(l for l in txt.splitlines() if re.search('Amount|Short|Name|"Go"|refus', l))[:500])
        for lab, val in (('Amount', '12.99'), ('Short', 'abcde')):
            m = re.search(r'\[(\d+)\] (?:spin button|entry|text box|edit)[^\n]*' + lab, txt)
            if m: s2, r2 = call('type_text', pid=w[0]['pid'], window_id=w[0]['window_id'], element_token=f"{s['snapshot_id']}:{m.group(1)}", text=val); print(lab, json.dumps(s2)[:230])
        s, r = call('get_window_state', pid=w[0]['pid'], window_id=w[0]['window_id'], include_screenshot=False); print('\n'.join(l for l in (s.get('tree_markdown') or '').splitlines() if re.search('Amount|Short', l))[:400])
    c.terminate(); time.sleep(1)
for i in (p, x, web): i.terminate()
