#!/bin/sh
# publish.sh <version>: make this release the newest one
set -eu
v=${1:?usage: publish.sh <version>}
cd "$HOME/nixstead-vm"
if [ ! -f "rel/$v.json" ] || [ ! -r "rel/$v.json" ]; then
  echo "release file missing or unreadable: rel/$v.json" >&2
  exit 1
fi
if [ ! -f "rel/$v.json.minisig" ] || [ ! -r "rel/$v.json.minisig" ]; then
  echo "release signature missing or unreadable: rel/$v.json.minisig" >&2
  exit 1
fi
cp "rel/$v.json" pub/channel/release.json.tmp
cp "rel/$v.json.minisig" pub/channel/release.json.minisig.tmp
mv -f pub/channel/release.json.tmp pub/channel/release.json
mv -f pub/channel/release.json.minisig.tmp pub/channel/release.json.minisig
cat pub/channel/release.json
