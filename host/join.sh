#!/bin/bash
# join.sh <hostname>: on the old system, join the private network with the new system's own program and keep that identity
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: TS_AUTHKEY_FILE=<file> $0 <hostname>" >&2; exit 1; }
T=$(cat /nix/first-system)/sw/bin; mkdir -p /nixos/var/lib/tailscale /nixos/vps
keyfile=$(mktemp)
ts_run=
p=
cleanup(){
  rm -f -- "$keyfile"
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
    kill "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  fi
  if [ -n "$ts_run" ]; then rm -rf -- "$ts_run"; fi
}
trap cleanup EXIT
chmod 600 "$keyfile"
if [ -n "${TS_AUTHKEY_FILE:-}" ]; then
  [ -r "$TS_AUTHKEY_FILE" ] || { echo "auth key file not readable: stop" >&2; exit 1; }
  cat -- "$TS_AUTHKEY_FILE" > "$keyfile"
else
  cat > "$keyfile"
fi
[ -s "$keyfile" ] || { echo "auth key is empty: stop" >&2; exit 1; }
if pgrep -x tailscaled >/dev/null 2>&1 || [ -S /run/tailscale/tailscaled.sock ]; then
  echo "host tailscaled is active: stop it before joining for the new system so state is isolated" >&2
  exit 1
fi
ts_run=$(mktemp -d)
ts_sock=$ts_run/tailscaled.sock
"$T/tailscaled" --statedir=/nixos/var/lib/tailscale --state=/nixos/var/lib/tailscale/tailscaled.state --socket="$ts_sock" > /var/log/ts-spike.log 2>&1 < /dev/null &
p=$!
for _ in $(seq 30); do
  kill -0 "$p" 2>/dev/null || { echo "temporary tailscaled exited before its socket was ready: see /var/log/ts-spike.log: stop" >&2; exit 1; }
  [ -S "$ts_sock" ] && break
  sleep 1
done
if ! kill -0 "$p" 2>/dev/null || [ ! -S "$ts_sock" ]; then
  echo "temporary tailscaled did not become ready: see /var/log/ts-spike.log: stop" >&2
  exit 1
fi
up_args=(up --auth-key="file:$keyfile" --hostname="$1")
login_server=${TS_LOGIN_SERVER:-}
if [ -n "$login_server" ]; then
  up_args+=(--login-server="$login_server")
fi
timeout 60 "$T/tailscale" --socket="$ts_sock" "${up_args[@]}"
"$T/tailscale" --socket="$ts_sock" ip -4
if [ -n "$login_server" ]; then
  printf '%s\n' "$login_server" > /nixos/vps/tailscale-login-server
  chmod 0644 /nixos/vps/tailscale-login-server
fi
touch /nixos/vps/tailscale-joined; kill "$p" 2>/dev/null || true; wait "$p" || true; sync
