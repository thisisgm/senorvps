#!/bin/bash
# Test the packed installer's download function against a test pack.
set -euo pipefail

pack=$(realpath "${1:?usage: download.sh <folder containing pub/system.tar.zst>}")
archive=$pack/pub/system.tar.zst
hash=$(sha256sum "$archive" | cut -d' ' -f1)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/cut"
head -c 60 "$archive" > "$scratch/cut/system.tar.zst"

{
  printf '%s\n' 'set -euo pipefail' 'step() { echo "$*"; }' 'die() { echo "$*" >&2; exit 1; }'
  sed -n '/^download_system() {$/,/^}$/p' host/install.sh
  printf '%s\n' 'pub=$1' 'download_system'
} > "$scratch/download.tpl"

check() {
  local expected=$1 sum=$2 source=$3 label=$4 status=0
  rm -rf -- "$scratch/nix"
  sed -e "s|/senorvps.part|$scratch/part|g" \
    -e "s|-e /nix/unpacked|-e $scratch/nix/unpacked|" \
    -e "s|/part/nix /nix;|/part/nix $scratch/nix;|" \
    -e "s|@SYSTEM_SHA256@|$sum|" "$scratch/download.tpl" > "$scratch/download.sh"
  bash "$scratch/download.sh" "file://$source" > "$scratch/out" 2>&1 || status=$?
  if [ "$status" -ne "$expected" ] || [ -e "$scratch/part" ] ||
    { [ "$expected" -eq 0 ] && [ ! -f "$scratch/nix/unpacked" ]; } ||
    { [ "$expected" -ne 0 ] && [ -e "$scratch/nix" ]; }; then
    echo "FAIL: $label (exit $status, expected $expected)" >&2
    cat "$scratch/out" >&2
    exit 1
  fi
  echo "PASS: $label"
}

check 0 "$hash" "$pack/pub" 'valid archive'
check 1 0000 "$pack/pub" 'wrong checksum'
check 1 '' "$pack/pub" 'empty checksum'
check 1 "$(sha256sum "$scratch/cut/system.tar.zst" | cut -d' ' -f1)" "$scratch/cut" 'truncated archive'
check 1 "$hash" "$scratch/missing" 'missing archive'
