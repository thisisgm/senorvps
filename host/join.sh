#!/bin/bash
# join.sh <hostname> <key>: on the old system, join the private network with the new system's own program and keep that identity
set -eu; T=$(cat /nix/first-system)/sw/bin; mkdir -p /nixos/var/lib/tailscale /run/tailscale
$T/tailscaled --statedir=/nixos/var/lib/tailscale --state=/nixos/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock > /var/log/ts-spike.log 2>&1 < /dev/null &
p=$!; sleep 4; timeout 60 $T/tailscale up --login-server=http://10.0.2.2:8085 --auth-key="$2" --hostname="$1"; $T/tailscale ip -4
touch /nixos/vps/tailscale-joined; kill $p; wait $p || true; sync
