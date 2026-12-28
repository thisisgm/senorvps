#!/bin/bash
# cand-setup.sh: puts the newest rival tools in a container named cand. Runs as the agent. Nothing of theirs touches the agent's own home.
set -u; podman rm -f -t 1 cand >/dev/null 2>&1; mkdir -p ~/cand
podman run -d --name cand --shm-size 1g -v /persist/bench/c/data:/data:ro -v ~/cand:/w docker.io/library/node:26-trixie sleep infinity >/dev/null
podman exec cand bash -c '
cd /w; mkdir -p bin node
get(){ curl -fsSL "https://github.com/$1/releases/download/$2" -o /tmp/x.tgz && mkdir -p /tmp/$3 && tar -xzf /tmp/x.tgz -C /tmp/$3 && find /tmp/$3 -type f -name "$3" -perm -u+x | head -1 | xargs -I{} cp {} /w/bin/$3; }
( get rui314/mold v3.1.0/mold-3.1.0-x86_64-linux.tar.gz mold ) & wait
( get h4ckf0r0day/obscura v0.3.0/obscura-x86_64-linux.tar.gz obscura; ls /tmp/obscura | head )
get 6/qj v0.3.0/qj-x86_64-unknown-linux-gnu.tar.gz qj; get rust-works/succinctly v0.8.0/succinctly-linux-x64.tar.gz succinctly
curl -fsSL https://github.com/lightpanda-io/browser/releases/download/1.0.11/lightpanda-x86_64-linux -o bin/lightpanda && chmod +x bin/lightpanda
cd node; npm init -y >/dev/null; npm i --no-audit --no-fund playwright-core playwright @context-dot-dev/blood-browser@0.1.10 2>&1 | tail -1; npx playwright install --with-deps chromium-headless-shell 2>&1 | tail -1 | cut -c1-120
cp node_modules/@context-dot-dev/blood-browser-linux-x64/bin/blood-browser /w/bin/; ls -la /w/bin; for b in mold qj succinctly obscura lightpanda blood-browser; do echo "$b: $(/w/bin/$b --version 2>&1 | head -1)"; done'
