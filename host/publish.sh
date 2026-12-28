#!/bin/sh
# publish.sh <version>: make this release the newest one
cd ~/nixstead-vm || exit; cp rel/$1.json pub/channel/release.json; cp rel/$1.json.minisig pub/channel/release.json.minisig; cat pub/channel/release.json
