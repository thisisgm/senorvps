#!/bin/bash
export HOME=/root; A=$(nix build --impure --no-link --print-out-paths -f /t/parts.nix agent-browser 2>/dev/null)/bin/agent-browser
C=$(nix build --inputs-from path:/t/os --no-link --print-out-paths nixpkgs#chromium 2>/dev/null | head -1)/bin/chromium
export A C AGENT_BROWSER_EXECUTABLE_PATH=$C AGENT_BROWSER_IDLE_TIMEOUT_MS=15000 AGENT_BROWSER_ARGS="--no-sandbox,--disable-dev-shm-usage"
cat > /tmp/go2.sh <<'X'
ls /t/w/web; (cd /t/w/web && exec python3 -m http.server 8088 --bind 127.0.0.1 >/dev/null 2>&1) & sleep 1
python3 -c "import urllib.request as u; print('server', u.urlopen('http://127.0.0.1:8088/form.html').status)"
one(){ export AGENT_BROWSER_SESSION=$1; $A open http://127.0.0.1:8088/form.html 2>&1 | head -3; $A fill '#v' "$2" >/dev/null; $A fill '#n' 12.99 >/dev/null; $A fill '#d' 2026-12-27 >/dev/null; $A click button >/dev/null; echo "$1 sees $($A get text '#o' 2>&1)"; }
time (one agent-1 Ana & one agent-2 Ben & wait)
AGENT_BROWSER_SESSION=agent-1 $A screenshot /tmp/a.png | tail -1; ls -la /tmp/a.png | cut -c1-60
n(){ ps ax -o stat=,args= | grep -v '^Z' | grep -c '[c]hromium.*--type=renderer'; }; echo "page processes now: $(n)"; sleep 20; echo "after idle limit: $(n)"
kill %1
X
nix shell --inputs-from path:/t/os nixpkgs#python3 nixpkgs#procps nixpkgs#gnused nixpkgs#gnugrep --command bash /tmp/go2.sh
