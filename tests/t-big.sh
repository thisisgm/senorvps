#!/bin/bash
# packages with circles or long lists: time, and one use
rm -rf -- "${HOME:?}/.local/state/apt/debs"
for p in gambas3-ide drawxtl glusterfs-server librust-rhai-dev libglib2.0-bin; do s=$SECONDS; o=$(timeout 100 apt-get install -y $p 2>&1); echo "$p rc=$? $((SECONDS-s))s: $(tail -n1 <<<"$o" | cut -c1-150)"; done
