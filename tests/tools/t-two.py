import json, os, subprocess, time
Q = dict(stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); os.makedirs('/tmp/xr', 0o700, exist_ok=True); P = {}; K = []
def go(x, d, **k): p = subprocess.Popen(x, env=dict(os.environ, DISPLAY=d, HOME='/root', XDG_RUNTIME_DIR='/tmp/xr', CUA_DRIVER_RS_TELEMETRY_ENABLED='0'), **(k or Q)); K.append(p); return p
for d in (':83', ':84'):
    go(['Xvnc', d, '-geometry', '900x600', '-SecurityTypes', 'None', '-localhost', '-rfbport', '59' + d[1:]], d); time.sleep(1); go(['openbox', '--sm-disable'], d); go(['zenity', '--info', '--title', 'agent-' + d[1:]], d); time.sleep(2)
    P[d] = go(['/w/bin/cua-driver', 'mcp'], d, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
def rpc(p, i, m, a):
    p.stdin.write(json.dumps({'jsonrpc': '2.0', 'id': i, 'method': m, 'params': a}) + '\n'); p.stdin.flush()
    while True:
        r = json.loads(p.stdout.readline())
        if r.get('id') == i: return r
for d, p in P.items(): rpc(p, 1, 'initialize', dict(protocolVersion='2025-06-18', capabilities={}, clientInfo=dict(name='t', version='1')))
print([t['name'] for t in rpc(P[':83'], 2, 'tools/list', {})['result']['tools']])
for i, d in enumerate((':83', ':84', ':83')): print('screen', d, [w['title'] for w in rpc(P[d], 3 + i, 'tools/call', dict(name='list_windows', arguments={}))['result'].get('structuredContent', {}).get('windows', [])])
for p in K: p.terminate()
