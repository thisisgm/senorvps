#!/bin/sh
# publish.sh <version>: make this release the newest one
set -eu
v=${1:?usage: publish.sh <version>}
case "$v" in
  ''|0*|*[!0-9]*)
    echo "invalid version: $v" >&2
    exit 1
    ;;
esac
STATE_DIR=${STATE_DIR:-$HOME/senorvps-vm}
cd "$STATE_DIR"
if [ ! -f "rel/$v.json" ] || [ ! -r "rel/$v.json" ]; then
  echo "release file missing or unreadable: rel/$v.json" >&2
  exit 1
fi
if [ ! -f "rel/$v.json.minisig" ] || [ ! -r "rel/$v.json.minisig" ]; then
  echo "release signature missing or unreadable: rel/$v.json.minisig" >&2
  exit 1
fi
mkdir -p pub/channel/releases
lockdir="pub/channel/.publish.lock"
mkdir "$lockdir" 2>/dev/null || {
  echo "another publish is running" >&2
  exit 1
}
cleanup() {
  rm -f -- \
    "pub/channel/releases/$v.json.tmp.$$" \
    "pub/channel/releases/$v.json.minisig.tmp.$$" \
    "pub/channel/latest.tmp.$$" \
    "pub/channel/release.json.tmp.$$" \
    "pub/channel/release.json.minisig.tmp.$$"
  rmdir "$lockdir" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
release_json="pub/channel/releases/$v.json"
release_sig="pub/channel/releases/$v.json.minisig"
if [ -e "$release_json" ] || [ -e "$release_sig" ]; then
  if [ -f "$release_json" ] && [ -f "$release_sig" ] &&
    cmp -s "rel/$v.json" "$release_json" &&
    cmp -s "rel/$v.json.minisig" "$release_sig"; then
    :
  else
    echo "refusing to overwrite published release: $v" >&2
    exit 1
  fi
else
  cp -- "rel/$v.json" "$release_json.tmp.$$"
  cp -- "rel/$v.json.minisig" "$release_sig.tmp.$$"
  mv -f -- "$release_json.tmp.$$" "$release_json"
  mv -f -- "$release_sig.tmp.$$" "$release_sig"
fi
printf '%s\n' "$v" > "pub/channel/latest.tmp.$$"
mv -f "pub/channel/latest.tmp.$$" pub/channel/latest
cp -- "rel/$v.json" "pub/channel/release.json.tmp.$$"
cp -- "rel/$v.json.minisig" "pub/channel/release.json.minisig.tmp.$$"
mv -f -- "pub/channel/release.json.tmp.$$" pub/channel/release.json
mv -f -- "pub/channel/release.json.minisig.tmp.$$" pub/channel/release.json.minisig
cat "pub/channel/releases/$v.json"
