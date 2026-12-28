#!/bin/bash
# daily-release.sh: publish the next numbered release from the configured release host or container.
set -euo pipefail

SRC_DIR=${SRC_DIR:-/s/src}
STATE_DIR=${STATE_DIR:-/s}
URGENT=${URGENT:-false}
KERNEL=${KERNEL:-latest}
TUNED_GCC=${TUNED_GCC:-true}
PUBLISH_CMD=${PUBLISH_CMD:-}

export SRC_DIR STATE_DIR URGENT KERNEL TUNED_GCC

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

channel_dir="$STATE_DIR/pub/channel"
mkdir -p "$STATE_DIR/run" "$channel_dir"

exec 9>"$STATE_DIR/run/daily-release.lock"
flock -n 9 || { echo "daily release already running" >&2; exit 1; }

release_json="$channel_dir/release.json"
cur=0
if [ -f "$release_json" ]; then
  cur=$(jq -r '.version // empty' "$release_json") || { echo "cannot read $release_json" >&2; exit 1; }
  [[ "$cur" =~ ^[0-9]+$ ]] || { echo "invalid current version in $release_json: $cur" >&2; exit 1; }
fi
next=$((cur + 1))

bash "$SRC_DIR/host/release.sh" "$next" "" "$URGENT" "$KERNEL" "$TUNED_GCC"

rel_json="$STATE_DIR/rel/$next.json"
rel_sig="$STATE_DIR/rel/$next.json.minisig"
pub_key="$STATE_DIR/pub/release.pub"
[ -f "$rel_json" ] || { echo "release file missing: $rel_json" >&2; exit 1; }
[ -f "$rel_sig" ] || { echo "release signature missing: $rel_sig" >&2; exit 1; }
[ -f "$pub_key" ] || { echo "release public key missing: $pub_key" >&2; exit 1; }
command -v minisign >/dev/null 2>&1 || { echo "minisign not found" >&2; exit 1; }
minisign -Vqm "$rel_json" -P "$(cat "$pub_key")" -x "$rel_sig" || {
  echo "release signature verification failed for version $next" >&2
  exit 1
}

tmp_json="$channel_dir/release.json.tmp"
tmp_sig="$channel_dir/release.json.minisig.tmp"
trap 'rm -f -- "$tmp_json" "$tmp_sig"' EXIT
cp -- "$rel_json" "$tmp_json"
cp -- "$rel_sig" "$tmp_sig"
mv -f -- "$tmp_json" "$channel_dir/release.json"
mv -f -- "$tmp_sig" "$channel_dir/release.json.minisig"
trap - EXIT

if [ -n "$PUBLISH_CMD" ]; then
  bash -eu -o pipefail -c "$PUBLISH_CMD"
fi
