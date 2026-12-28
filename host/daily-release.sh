#!/bin/bash
# daily-release.sh: publish the next numbered release from the configured release host or container.
set -euo pipefail

STATE_DIR=${STATE_DIR:-/s}
SRC_DIR=${SRC_DIR:-$STATE_DIR/src}
SCRIPT_DIR=$(dirname -- "$0")
SCRIPT_DIR=$(cd -- "$SCRIPT_DIR" && pwd)
URGENT=${URGENT:-false}
KERNEL=${KERNEL:-latest}
# Cached builders set TUNED_GCC=true to build with pkgs.vps.gcc.
TUNED_GCC=${TUNED_GCC:-false}
FORCE=${FORCE:-false}
PUBLISH_CMD=${PUBLISH_CMD:-}

export SRC_DIR STATE_DIR URGENT KERNEL TUNED_GCC

for tool in flock jq nix; do
  command -v "$tool" >/dev/null 2>&1 || { echo "missing required tool: $tool" >&2; exit 1; }
done

case "$URGENT" in
  true|false) ;;
  *) echo "invalid URGENT: $URGENT" >&2; exit 1 ;;
esac
[[ "$KERNEL" == latest || "$KERNEL" =~ ^[0-9]+_[0-9]+$ ]] || {
  echo "invalid KERNEL: $KERNEL" >&2
  exit 1
}
case "$TUNED_GCC" in
  true|false) ;;
  *) echo "invalid TUNED_GCC: $TUNED_GCC" >&2; exit 1 ;;
esac
case "$FORCE" in
  true|false) ;;
  *) echo "invalid FORCE: $FORCE" >&2; exit 1 ;;
esac

channel_dir="$STATE_DIR/pub/channel"
mkdir -p "$STATE_DIR/run" "$channel_dir"

exec 9>"$STATE_DIR/run/daily-release.lock"
flock -n 9 || { echo "daily release already running" >&2; exit 1; }

latest_file="$channel_dir/latest"
release_json="$channel_dir/release.json"
releases_dir="$channel_dir/releases"
cur=0
if [ -r "$latest_file" ]; then
  latest_ver=$(tr -d '[:space:]' < "$latest_file")
  if [[ "$latest_ver" =~ ^[1-9][0-9]*$ ]] && [ "$latest_ver" -gt "$cur" ]; then
    cur=$latest_ver
  fi
fi
if [ -f "$release_json" ]; then
  rel_ver=$(jq -r '.version // empty' "$release_json") || { echo "cannot read $release_json" >&2; exit 1; }
  if [[ ! "$rel_ver" =~ ^[0-9]+$ ]]; then
    echo "invalid current version in $release_json: $rel_ver" >&2
    exit 1
  fi
  if [ "$rel_ver" -gt "$cur" ]; then
    cur=$rel_ver
  fi
fi
for path in "$releases_dir"/*.json; do
  [ -f "$path" ] || continue
  base=${path##*/}
  name=${base%.json}
  if [[ "$name" =~ ^[1-9][0-9]*$ ]] && [ "$name" -gt "$cur" ]; then
    cur=$name
  fi
done

source_hash() {
  {
    tar -C "$SRC_DIR" --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner \
      -cf - flake.nix flake.lock server.toml os host/restore.sh | sha256sum | cut -d' ' -f1
    printf '%s\n' "$KERNEL" "$TUNED_GCC"
  } | sha256sum | cut -d' ' -f1
}

hash_file="$STATE_DIR/run/last-released.sha256"
src_hash=$(source_hash)
if [ "$FORCE" != true ] && [ -f "$hash_file" ] && [ "$(cat "$hash_file")" = "$src_hash" ]; then
  echo "no changes since release $cur"
  exit 0
fi

next=$((cur + 1))

env STATE_DIR="$STATE_DIR" SRC_DIR="$SRC_DIR" bash "$SRC_DIR/host/release.sh" "$next" "" "$URGENT" "$KERNEL" "$TUNED_GCC"

rel_json="$STATE_DIR/rel/$next.json"
rel_sig="$STATE_DIR/rel/$next.json.minisig"
pub_key="$STATE_DIR/pub/release.pub"
[ -f "$rel_json" ] || { echo "release file missing: $rel_json" >&2; exit 1; }
[ -f "$rel_sig" ] || { echo "release signature missing: $rel_sig" >&2; exit 1; }
[ -f "$pub_key" ] || { echo "release public key missing: $pub_key" >&2; exit 1; }
if command -v minisign >/dev/null 2>&1; then
  M=$(command -v minisign)
else
  rev=$(nix eval --raw --impure --expr "(builtins.fromJSON (builtins.readFile \"$SRC_DIR/flake.lock\")).nodes.nixpkgs.locked.rev")
  [ -n "$rev" ] && [ "$rev" != null ] || { echo "no nixpkgs rev in $SRC_DIR/flake.lock" >&2; exit 1; }
  M=$(nix build --no-link --print-out-paths "github:NixOS/nixpkgs/${rev}#minisign^out" | head -1)/bin/minisign
fi
[ -x "$M" ] || { echo "minisign not found" >&2; exit 1; }
"$M" -Vqm "$rel_json" -P "$(cat "$pub_key")" -x "$rel_sig" || {
  echo "release signature verification failed for version $next" >&2
  exit 1
}

STATE_DIR="$STATE_DIR" sh "$SCRIPT_DIR/publish.sh" "$next"

if [ -n "$PUBLISH_CMD" ]; then
  bash -eu -o pipefail -c "$PUBLISH_CMD"
fi

printf '%s\n' "$src_hash" > "$hash_file.tmp"
mv -f -- "$hash_file.tmp" "$hash_file"
