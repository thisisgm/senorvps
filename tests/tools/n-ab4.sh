#!/bin/bash
export HOME=/root FONTCONFIG_FILE=/nix/store/6j576dicn1c6h72lapf947b10p494f6c-fonts.conf AGENT_BROWSER_ARGS=--no-sandbox,--disable-dev-shm-usage AGENT_BROWSER_IDLE_TIMEOUT_MS=8000
AGENT_BROWSER_EXECUTABLE_PATH=$(nix build --inputs-from path:/t/os --no-link --print-out-paths nixpkgs#chromium 2>/dev/null | head -1)/bin/chromium
export AGENT_BROWSER_EXECUTABLE_PATH
O=$(nix build --impure --no-link --print-out-paths -f /t/parts.nix agent-browser 2>/dev/null)/bin/agent-browser
N=/t/ab45; [ -x $N ] || { curl -fsSL -o $N https://github.com/vercel-labs/agent-browser/releases/download/v0.45.1/agent-browser-linux-musl-x64 || curl -fsSL -o $N https://github.com/vercel-labs/agent-browser/releases/download/v0.45.1/agent-browser-linux-x64; chmod +x $N; }
export O N; cat > /tmp/go4.sh <<'X'
(cd /t/w/web && exec python3 -m http.server 8088 --bind 127.0.0.1 >/dev/null 2>&1) & sleep 1
for A in $O $N; do export AGENT_BROWSER_SESSION=s$RANDOM; $A --version
for i in 1 2 3; do $A open http://127.0.0.1:8088/form.html >/dev/null 2>&1; echo "fill date: $($A fill '#d' 2026-12-27 2>&1 | tail -1) -> '$($A get value '#d')'"; done
$A type '#d' 12272026 2>&1 | tail -1; echo "typed date '$($A get value '#d')'"; $A fill '#t' abcdefgh | tail -1; echo "too long '$($A get value '#t')'"; done
kill %1
X
nix shell --inputs-from path:/t/os nixpkgs#python3 --command bash /tmp/go4.sh
