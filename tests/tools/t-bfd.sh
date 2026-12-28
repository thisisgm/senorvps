#!/bin/bash
# A C++ program with 300 files full of templates and debug info, linked with GNU ld (gcc's default) and mold
mkdir -p /w/cc && cd /w/cc || exit
for i in $(seq 300); do echo "#include <map>
#include <string>
#include <vector>
#include <iostream>
int f$i(int x){std::map<std::string,std::vector<int>> m; m[std::to_string(x)].push_back(x+$i); for(auto&k:m) std::cerr<<k.first; return m.size();}" > f$i.cc; done
(for i in $(seq 300); do echo "int f$i(int);"; done; echo "int main(){int s=0;"; for i in $(seq 300); do echo "s+=f$i(s);"; done; echo "return s!=300;}") > main.cc
t=$(date +%s); printf '%s\0' *.cc | xargs -0 -P 6 -n 10 g++ -g -c 2>&1 | head -3; echo "compile $(( $(date +%s) - t ))s"
for _ in 1 2 3 4 5 6 7; do for l in bfd mold; do t=$(date +%s%N); g++ -fuse-ld=$l *.o -o app-$l; echo "$l $(( ($(date +%s%N) - t) / 1000000 )) ms"; done; done | sort | awk '{a[$1]=a[$1]" "$2} END{for(k in a) print "link", k, a[k], "ms"}'
for l in bfd mold; do ./app-$l 2>/dev/null; echo "app-$l exit $?"; done; du -h app-bfd app-mold
