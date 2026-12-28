#!/bin/bash
export LC_ALL=C.UTF-8; L=/w/bin; cd /w/src || exit
h(){ local n=$1; shift; hyperfine -N -i -w 2 -m 8 -M 25 --export-json /w/h.json "$@" >/dev/null 2>&1; python3 - "$n" <<'P'
import json,sys
r=[sum(m["time_wall_clock"]["value"] for m in x["measurements"])/len(x["measurements"])*1000 for x in json.load(open("/w/h.json"))["results"]]
print(f"{sys.argv[1]:<16}{r[0]:>9.1f} ms {r[1]:>9.1f} ms  {r[0]/r[1]:.1f}x")
P
}
h "rg literal" "rg -n useState /w/src" "$L/bgrep -n useState /w/src"
h "rg common" "rg -n return /w/src" "$L/bgrep -n return /w/src"
h "rg regex" "rg -n 'fn\s+\w+_\w+\(' /w/src" "$L/bgrep -n 'fn\s+\w+_\w+\(' /w/src"
h "fd" "fd -e blood . /w/src" "$L/bfd -e blood . /w/src"
h "jq" "jq -c .[].v.x /w/data/b.json" "$L/bjq -c .[].v.x /w/data/b.json"
h "jq group" "jq -c 'group_by(.tags[2])|map(length)' /w/data/b.json" "$L/bjq -c 'group_by(.tags[2])|map(length)' /w/data/b.json"
h "awk sum" "gawk '{s+=\$3}END{print s}' /w/data/big.tsv" "$L/bawk2 '{s+=\$3}END{print s}' /w/data/big.tsv"
h "awk count" "gawk '{n[\$2]++}END{for(k in n)c++;print c}' /w/data/big.tsv" "$L/bawk2 '{n[\$2]++}END{for(k in n)c++;print c}' /w/data/big.tsv"
h "sort" "sort /w/data/big.tsv" "$L/bsort /w/data/big.tsv"
h "sort num" "sort -k3,3n /w/data/big.tsv" "$L/bsort -k3,3n /w/data/big.tsv"
h "diff" "diff -u /w/data/big.tsv /w/data/big2.tsv" "$L/bdiff -u /w/data/big.tsv /w/data/big2.tsv"
h "du" "du -s /nix/store" "$L/bdu -s /nix/store"
h "sed" "sed 's/user1/X/g' /w/data/big.tsv" "$L/bsed 's/user1/X/g' /w/data/big.tsv"
h "sed regex" "sed -E 's/user([0-9]+)/u\1/' /w/data/big.tsv" "$L/bsed -E 's/user([0-9]+)/u\1/' /w/data/big.tsv"
h "sd" "sd -p 'user(\d+)' 'u\$1' /w/data/big.tsv" "$L/blood-sd -p 'user(\d+)' 'u\$1' /w/data/big.tsv"
h "wc" "wc /w/data/big.tsv" "$L/bwc /w/data/big.tsv"
h "sha256" "sha256sum /w/data/b.json" "$L/bhash --sha256 /w/data/b.json"
h "tokei" "tokei /w/src" "$L/blood-loc /w/src"
