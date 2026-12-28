#!/bin/bash
# attrs.sh <folder>: store paths of all names, looked up in parts at the same time. The folder holds part/n?? (lists of names) and `np`.
here=$(cd "$(dirname "$0")" && pwd); cd "$1" || exit 1; NP=$(cat np)
for f in part/n??; do nix eval --impure --raw --expr "import $here/attrs.nix { nixpkgs = $NP; names = $PWD/$f; }" > "$f.out" 2> "$f.err" & done; wait
