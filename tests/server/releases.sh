#!/bin/bash
# version, fault, urgent, kernel. Each is what a server would meet in its life.
r(){ echo "$(date +%T) start $1"; podman exec nixstead-nix bash /s/src/host/release.sh "$@" || { echo "FAILED $1"; exit 1; }; }
r 1 "" false && r 2 "" false && r 3 ssh false && r 4 "" true latest && r 5 boot true latest && r 6 "" false latest && echo "$(date +%T) ALL BUILT"
