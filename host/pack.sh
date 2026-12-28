#!/bin/bash
# runs in senorvps-nix: first-install download made from release 1
set -euo pipefail
export NIX_CONFIG="experimental-features = nix-command flakes"
STATE_DIR=${STATE_DIR:-/s}
SRC_DIR=${SRC_DIR:-$STATE_DIR/src}
PUB_DIR=$STATE_DIR/pub
PUB_URL=${PUB_URL:-http://10.0.2.2:8099}
v=${1:-1}
if [ "$(id -u)" -eq 0 ]; then
  root_dir=/nix/var/nix/gcroots
else
  root_dir=$STATE_DIR/run/gcroots
fi
gcroot() {
  local path=$root_dir/$1
  [ -e "$path" ] || { echo "missing gcroot $path: stop" >&2; exit 1; }
  readlink -f "$path"
}
sys=$(gcroot "rel$v")
[ -r "$sys/system" ] || { echo "missing system architecture file: $sys/system: stop" >&2; exit 1; }
sys_system=$(tr -d '[:space:]' < "$sys/system")
case $sys_system in
  x86_64-linux) sys_arch=x86_64 ;;
  aarch64-linux) sys_arch=aarch64 ;;
  *) echo "unsupported system architecture: $sys_system: stop" >&2; exit 1 ;;
esac
if [ -n "${ARCH:-}" ]; then
  case $ARCH in
    x86_64|amd64) ARCH=x86_64 ;;
    aarch64|arm64) ARCH=aarch64 ;;
    *) echo "unsupported architecture: $ARCH: stop" >&2; exit 1 ;;
  esac
  [ "$ARCH" = "$sys_arch" ] || { echo "ARCH ($ARCH) does not match system ($sys_arch): stop" >&2; exit 1; }
else
  ARCH=$sys_arch
fi
src=$(gcroot "src$v")
rev=$(nix eval --raw --impure --expr "(builtins.fromJSON (builtins.readFile \"$SRC_DIR/flake.lock\")).nodes.nixpkgs.locked.rev")
[ -n "$rev" ] && [ "$rev" != null ] || { echo "no nixpkgs rev in $SRC_DIR/flake.lock" >&2; exit 1; }
closure=$(nix-store -qR "$sys" "$src")
mapfile -t P <<< "$closure"
if [ "${#P[@]}" -eq 0 ] || [ -z "${P[0]}" ]; then echo "no store paths found: stop" >&2; exit 1; fi
mkdir -p "$PUB_DIR"
nix-store --dump-db "${P[@]}" > /nix/registration
echo "$sys" > /nix/first-system
list=$(mktemp)
trap 'rm -f -- "$list"' EXIT
{ for p in "${P[@]}"; do echo "${p#/}"; done; echo nix/registration; echo nix/first-system; } > "$list"
nix shell "github:NixOS/nixpkgs/${rev}#gnutar" "github:NixOS/nixpkgs/${rev}#zstd" \
  -c bash -euo pipefail -c 'tar -C / --owner=0 --group=0 -cf - -T "$1" | zstd -T8 -6 -q -f -o "$2"' _ "$list" "$PUB_DIR/system.tar.zst"
cp "$src/server.toml" "$PUB_DIR/server.toml"
install -m 755 "$SRC_DIR/host/restore.sh" "$PUB_DIR/restore.sh"
# The installer carries the checksums, key, public address, architecture and space it needs, so only the installer itself has to be trusted
sys_sha=$(sha256sum "$PUB_DIR/system.tar.zst" | cut -d' ' -f1)
toml_sha=$(sha256sum "$PUB_DIR/server.toml" | cut -d' ' -f1)
restore_sha=$(sha256sum "$PUB_DIR/restore.sh" | cut -d' ' -f1)
[[ "$sys_sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid system checksum: stop" >&2; exit 1; }
[[ "$toml_sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid server.toml checksum: stop" >&2; exit 1; }
[[ "$restore_sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid restore.sh checksum: stop" >&2; exit 1; }
rel_key=$(cat "$PUB_DIR/release.pub")
[ -n "$rel_key" ] || { echo "missing release key: stop" >&2; exit 1; }
gb=$(( $(du -scB1M "${P[@]}" | tail -1 | cut -f1) / 1024 + 5 ))
nix shell "github:NixOS/nixpkgs/${rev}#gnused" -c sed \
  -e "s|@SYSTEM_SHA256@|$sys_sha|g" \
  -e "s|@TOML_SHA256@|$toml_sha|g" \
  -e "s|@RESTORE_SHA256@|$restore_sha|g" \
  -e "s|@RELEASE_KEY@|$rel_key|g" \
  -e "s|@NEED_GB@|$gb|g" \
  -e "s|@PUB_URL@|$PUB_URL|g" \
  -e "s|@ARCH@|$ARCH|g" \
  "$SRC_DIR/host/install.sh" > "$PUB_DIR/install.sh"
if grep -n '@[A-Z0-9_]*@' "$PUB_DIR/install.sh"; then echo 'a value is missing in install.sh: stop'; exit 1; fi
ls -l "$PUB_DIR"
