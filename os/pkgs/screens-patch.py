"""Adapts t3OS's screen code (MIT) to this system. Each change must match exactly once, so an update of t3OS cannot slip by."""
import re, sys
src, out, libcrypto, libx11 = sys.argv[1:]
FILES = {
    'bin/t3os-space': ('space.py', [
        ('"libcrypto.so.3"', f'"{libcrypto}"'),
        ('"24", "-localhost",', '"24",'),
        # Rented servers show a graphics card that cannot draw, and Nix's Xvnc stops at this option
        ('        gpu = sorted(glob.glob("/dev/dri/renderD*"))[:1]\n', ''),
        ('space {n}",\n                 *(["-rendernode", gpu[0]] if gpu else []))', 'space {n}")'),
        ('"openbox", "--config-file", "/etc/xdg/t3os/openbox-rc.xml")', '"openbox", "--sm-disable")'),
        ('        in_space(n, "/usr/local/lib/t3os/panel", "agent")\n', ''),
        # The firewall lets only the tailnet reach a screen, and a screen asks for its password.
        ('    with contextlib.suppress(FileNotFoundError, subprocess.TimeoutExpired):\n        return subprocess.run(["tailscale", "serve", *args], capture_output=True, text=True, timeout=5).stdout\n', ''),
        ('    # The screen still works over SSH if Tailscale is missing or does not answer.\n', '')]),
    'lib/t3os/desktop_mcp.py': ('desktop_mcp.py', [
        (' The bar at the bottom names the open\n    windows. The one with a pink line gets the keys that you type.', ''),
        (', or t3os on the "\n                f"main screen. The screen', '. The VNC password is in "\n                f"~/.config/agent/vnc-password. The screen'),
        ('status = subprocess.check_output(["tailscale", "serve", "status", "--json"],\n                                         stderr=subprocess.DEVNULL, timeout=2)\n        return json.loads(status)["TCP"][str(port)]["TCPForward"] == f"localhost:{port}"',
         'return subprocess.run(["tailscale", "ip"], capture_output=True, timeout=2).returncode == 0')]),
    'lib/t3os/wait_button.py': ('wait_button.py', [('"libX11.so.6"', f'"{libx11}"')]),
    'lib/t3os/agent-shell.sh': ('agent-shell.sh', [
        # agents would otherwise share one agent-browser window
        ('unset _t3os_key _t3os_display',
         '_t3os_key=${_t3os_key:-${OPENCODE_SESSION_ID:-${T3_THREAD_ID:-${PI_SESSION_ID:-}}}}\n'
         'if [[ -n $_t3os_key && ! $_t3os_key =~ ^[a-zA-Z0-9_-]{1,64}$ ]]; then\n'
         '  _t3os_key=$(printf "%s" "$_t3os_key" | sha256sum)\n'
         '  _t3os_key=key-${_t3os_key:0:32}\n'
         'fi\n'
         '[[ -z $_t3os_key ]] || export AGENT_BROWSER_SESSION="$_t3os_key"\n'
         'unset _t3os_key _t3os_display')]),
    'bin/google-chrome': ('google-chrome', [
        ('exec /usr/bin/google-chrome-stable "$@"', 'command -v chromium >/dev/null || exec vps-first-use chromium "$@"\nexec chromium "$@"')]),
}
for path, (name, changes) in FILES.items():
    s = open(f'{src}/stick/root/usr/local/{path}').read()
    for old, new in changes:
        assert s.count(old) == 1, f'{path}: {s.count(old)} matches for {old!r}'
        s = s.replace(old, new)
    for old, new in (('/usr/local/bin/t3os-space', 'agent-screen'), ('/usr/local/lib/t3os/agent-shell.sh', '/etc/agent-shell.sh'), ('t3os-space', 'agent-screen'), ('T3OS_', 'AGENT_'), ('t3os', 'agent')):
        s = s.replace(old, new)
    assert '/usr/local' not in s, path
    open(f'{out}/{name}', 'w').write(s)
