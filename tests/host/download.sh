#!/bin/bash
T=$1; good=$(shasum -a 256 $T/pub/system.tar.zst | cut -d' ' -f1)   # $1: test folder with .marker, pub/system.tar.zst and cut/
{ echo 'set -euo pipefail; step(){ echo "$*"; }; sha256sum(){ shasum -a 256; }'; sed -n '/^if \[ -e \/nix\/unpacked/,/rm -rf \/nixstead.part; fi$/p' host/install.sh; } > $T/block.tpl
head -c 60 $T/pub/system.tar.zst > $T/cut/system.tar.zst
t(){ [ -f $T/.marker ] && rm -rf "$T/r"; mkdir $T/r
 sed -e "s#mv /nixstead.part/nix /nix;#mv $T/r/part/nix $T/r/nix;#" -e "s#/nixstead.part#$T/r/part#g" -e "s#-e /nix/unpacked#-e $T/r/nix/unpacked#" -e "s#@SYSTEM_SHA256@#$1#" -e "s#\$pub#file://$T/$2#" -e 's/seq 600/seq 5/' $T/block.tpl > $T/b.sh
 bash $T/b.sh > $T/out 2>&1; r=$?; echo "$3: exit $r | $(tail -1 $T/out | cut -c1-80) | left: $(ls $T/r | tr '\n' ' ')"; }
head -3 host/install.sh | grep -n 'set -'
t $good pub good; t 0000 pub wrong-sum; t "" pub empty-sum; t "$(shasum -a 256 $T/cut/system.tar.zst | cut -d' ' -f1)" cut cut-off; t $good none missing
