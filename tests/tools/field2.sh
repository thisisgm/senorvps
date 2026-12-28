#!/bin/bash
# field2.sh <rivals.json>: linkers, compile caches and backup programs on the same work. Runs as the agent. Everything stays in a new folder.
R=$1; p(){ jq -r --arg n "$1" '.[$n]' "$R"; }; W=$(mktemp -d); cd "$W" || exit 1
ms(){ local s; s=$(date +%s%N); "$@" >"$W/out" 2>&1; local r=$?; echo "$(( ($(date +%s%N)-s)/1000000 )) ms$([ $r = 0 ] || echo " rc=$r $(tail -n1 "$W/out" | cut -c1-120)")"; }
echo "## link 400 C++ files"; mkdir l; for i in $(seq 400); do printf '#include <string>\n#include <vector>\n#include <map>\nstd::map<std::string,std::vector<std::string>> m%s; int f%s(int x){ m%s[std::to_string(x)].push_back("a"); return m%s.size(); }\n' $i $i $i $i > l/$i.cc; done
{ for i in $(seq 400); do echo "int f$i(int);"; done; echo 'int main(){int s=0;'; for i in $(seq 400); do echo "s+=f$i(1);"; done; echo 'return s==400?0:1;}'; } > l/main.cc
( cd l || exit; printf '%s\0' *.cc | xargs -0 -P4 -n8 g++ -g -O0 -c )
for l in bfd gold lld mold wild; do case $l in lld|mold|wild) x="$(p $l)/bin";; *) x=;; esac; mkdir -p b-$l; case $l in wild) ln -sf $x/wild b-$l/ld;; lld) ln -sf $x/ld.lld b-$l/ld.lld;; mold) ln -sf $x/mold b-$l/ld.mold;; esac
 f="-fuse-ld=$l"; [ $l = wild ] && f="-B$W/b-$l"; export PATH="$W/b-$l:$PATH"; for _ in 1 2 3; do r=$(ms g++ $f -B$W/b-$l l/*.o -o prog-$l); done; ./prog-$l 2>/dev/null && ok="program right" || ok="NO PROGRAM"; echo "$l: $r, $ok"; done
echo "## compile the 400 files again with a cache"; for c in ccache sccache; do export CCACHE_DIR=$W/cc SCCACHE_DIR=$W/scc SCCACHE_SERVER_PORT=4399; b=$(p $c)/bin/$c; run(){ (cd l || exit; printf '%s\0' [0-9]*.cc | xargs -0 -P4 -n1 sh -c "$b g++ -g -O0 -c \$0 -o \$0.$c.o"); }; echo "$c: first $(ms run), again $(ms run)"; done; "$(p sccache)/bin/sccache" --stop-server >/dev/null 2>&1
