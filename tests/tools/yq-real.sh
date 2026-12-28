#!/bin/bash
# yq-real.sh <rival> <folder>...: every top value of every real YAML file, read by both. Prints what differs.
B=$1; shift; n=0; d=0; f=0
while read -r y; do f=$((f+1)); while read -r k; do [[ $k =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue; n=$((n+1)); a=$(timeout 5 yq ".$k" "$y" 2>/dev/null; echo $?); b=$(timeout 5 $B ".$k" "$y" 2>/dev/null; echo $?); [ "$a" = "$b" ] || { d=$((d+1)); [ $d -gt 6 ] || echo "differs: .$k $y"; }; done < <(yq 'keys | .[]' "$y" 2>/dev/null | sort -u); done < <(find "$@" -type f \( -name '*.yml' -o -name '*.yaml' \) -size -200k | head -260)
echo "$f files, $n values, $d differ"
