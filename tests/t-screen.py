"""Drives the screen server as Claude does: MCP over stdin and stdout."""
import base64, json, os, subprocess, sys, time
key = sys.argv[1]
p = subprocess.Popen(['agent-screen-mcp'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env={**os.environ, 'CLAUDE_CODE_SESSION_ID': key})
n = 0
def ask(m, **a):
    global n; n += 1
    p.stdin.write(json.dumps(dict(jsonrpc='2.0', id=n, method=m, params=a)) + '\n'); p.stdin.flush()
    while True:
        r = json.loads(p.stdout.readline())
        if r.get('id') == n: return r.get('result') or r
def tool(name, **a): return ask('tools/call', name=name, arguments=a)
ask('initialize', protocolVersion='2025-06-18', capabilities={}, clientInfo=dict(name='t', version='1'))
print('tools', [t['name'] for t in ask('tools/list')['tools']])
print(tool('screen_info')['content'][0]['text'])
sh = subprocess.run(['bash', '-c', 'echo "$DISPLAY"'], env={**os.environ, 'CLAUDE_CODE_SESSION_ID': key, 'BASH_ENV': '/etc/agent-shell.sh'}, capture_output=True, text=True).stdout.strip()
print('shell of the session has DISPLAY', sh)
open('/tmp/page.html', 'w').write('<title>Hello page</title><body style="background:#264;color:#fff;font:40px sans-serif">Agent screen works<input autofocus id=i>')
print(tool('open_url', url='file:///tmp/page.html')['content'][0]['text'])
for i in range(40):
    time.sleep(1); w = tool('windows')['content'][0]['text']
    if 'Hello page' in w: break
print('window after', i + 1, 's:', w); time.sleep(1); tool('type_text' if len(sys.argv) < 3 else sys.argv[2], text='typed by agent')
time.sleep(1); c = tool('screenshot')['content']
open(f'/tmp/shot-{key}.png', 'wb').write(base64.b64decode(c[0]['data'])); print('screenshot', len(c[0]['data']))
