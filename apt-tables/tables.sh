#!/bin/bash
# tables.sh <folder>: makes the package tables. The folder holds Ubuntu's lists, attrs.tsv, and `np` with the path of the pinned nixpkgs.
# Names in apt-fix.tsv that attrs.tsv lacks are looked up in the pinned release first.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "$1"; cp "$here/apt-fix.tsv" .
cut -f1 attrs.tsv | sort -u > have
grep -v '^#' apt-fix.tsv | awk -F'\t' '$2=="nix"{print $3}' | tr ' ' '\n' | sort -u | comm -23 - have > fixnames
[ ! -s fixnames ] || nix eval --impure --raw --expr "import $here/attrs.nix { nixpkgs = $(cat np); names = $PWD/fixnames; }" >> attrs.tsv
python3 -I "$here/gen-apt.py" . | tail -1
cp apt.tsv attrs.tsv commands.tsv "$here/../os/tables/"
