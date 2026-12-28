#!/bin/bash
# join.sh <hostname>: on the old system, join the private network with the new system's own program and keep that identity
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: TS_AUTHKEY_FILE=<file> $0 <hostname>" >&2; exit 1; }
T=$(cat /nix/first-system)/sw/bin; mkdir -p /nixos/var/lib/tailscale /run/tailscale
keyfile=$(mktemp)
p=
cleanup(){
  rm -f -- "$keyfile"
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
    kill "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  fi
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
"$T/tailscaled" --statedir=/nixos/var/lib/tailscale --state=/nixos/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock > /var/log/ts-spike.log 2>&1 < /dev/null &
p=$!; sleep 4
up_args=(up --auth-key="file:$keyfile" --hostname="$1")
if [ -n "${TS_LOGIN_SERVER:-}" ]; then
  up_args+=(--login-server="$TS_LOGIN_SERVER")
fi
timeout 60 "$T/tailscale" --socket=/run/tailscale/tailscaled.sock "${up_args[@]}"
"$T/tailscale" --socket=/run/tailscale/tailscaled.sock ip -4
touch /nixos/vps/tailscale-joined; kill "$p" 2>/dev/null || true; wait "$p" || true; sync
