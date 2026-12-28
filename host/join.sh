#!/bin/bash
# join.sh <hostname> [key]: on the old system, join the private network with the new system's own program and keep that identity
set -euo pipefail
T=$(cat /nix/first-system)/sw/bin; mkdir -p /nixos/var/lib/tailscale /run/tailscale
keyfile=$(mktemp)
trap 'rm -f -- "$keyfile"' EXIT
chmod 600 "$keyfile"
if [ -n "${TS_AUTHKEY_FILE:-}" ]; then
  [ -r "$TS_AUTHKEY_FILE" ] || { echo "auth key file not readable: stop" >&2; exit 1; }
  cat -- "$TS_AUTHKEY_FILE" > "$keyfile"
elif [ "${2:-}" = "-" ] || [ $# -lt 2 ]; then
  cat > "$keyfile"
else
  printf '%s' "$2" > "$keyfile"
fi
[ -s "$keyfile" ] || { echo "auth key is empty: stop" >&2; exit 1; }
$T/tailscaled --statedir=/nixos/var/lib/tailscale --state=/nixos/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock > /var/log/ts-spike.log 2>&1 < /dev/null &
p=$!; sleep 4; timeout 60 $T/tailscale up --login-server=http://10.0.2.2:8085 --auth-key="file:$keyfile" --hostname="$1"; $T/tailscale ip -4
touch /nixos/vps/tailscale-joined; kill $p; wait $p || true; sync
