#!/bin/bash
# runs in senorvps-nix: first-install download made from release 1
set -euo pipefail
export NIX_CONFIG="experimental-features = nix-command flakes"
sys=$(readlink -f "/nix/var/nix/gcroots/rel${1:-1}")
src=$(readlink -f "/nix/var/nix/gcroots/src${1:-1}")
closure=$(nix-store -qR "$sys" "$src")
mapfile -t P <<< "$closure"
if [ "${#P[@]}" -eq 0 ] || [ -z "${P[0]}" ]; then echo "no store paths found: stop" >&2; exit 1; fi
nix-store --dump-db "${P[@]}" > /nix/registration
echo "$sys" > /nix/first-system
{ for p in "${P[@]}"; do echo "${p#/}"; done; echo nix/registration; echo nix/first-system; } > /tmp/list
nix shell nixpkgs#gnutar nixpkgs#zstd -c bash -euo pipefail -c 'tar -C / --owner=0 --group=0 -cf - -T /tmp/list | zstd -T8 -6 -q -f -o /s/pub/system.tar.zst'
cp "$src/server.toml" /s/pub/server.toml
# The installer carries the checksums, key and space it needs, so only the installer itself has to be trusted
sys_sha=$(sha256sum /s/pub/system.tar.zst | cut -d' ' -f1)
toml_sha=$(sha256sum /s/pub/server.toml | cut -d' ' -f1)
[[ "$sys_sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid system checksum: stop" >&2; exit 1; }
[[ "$toml_sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid server.toml checksum: stop" >&2; exit 1; }
rel_key=$(cat /s/pub/release.pub)
[ -n "$rel_key" ] || { echo "missing release key: stop" >&2; exit 1; }
gb=$(( $(du -scB1M "${P[@]}" | tail -1 | cut -f1) / 1024 + 5 ))
nix shell nixpkgs#gnused -c sed \
  -e "s|@SYSTEM_SHA256@|$sys_sha|" \
  -e "s|@TOML_SHA256@|$toml_sha|" \
  -e "s|@RELEASE_KEY@|$rel_key|" \
  -e "s|@NEED_GB@|$gb|" \
  /s/src/host/install.sh > /s/pub/install.sh
if grep -n '@[A-Z0-9_]*@' /s/pub/install.sh; then echo 'a value is missing in install.sh: stop'; exit 1; fi
ls -l /s/pub
