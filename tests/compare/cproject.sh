#!/bin/bash
# cproject.sh: builds a whole small C project (Lua, 35 files) from nothing, five times. Median ms.
W=$(mktemp -d); tar -xzf /c/data/lua.tgz -C "$W"; cd "$W"/lua-*/src || exit 1
for _ in 1 2 3 4 5; do rm -f -- ./*.o; s=$(date +%s%N); make -j4 a MYCFLAGS=-DLUA_USE_POSIX >/dev/null 2>"$W/e" || tail -2 "$W/e"; echo $(( ($(date +%s%N)-s)/1000000 )); done | sort -n | sed -n 3p
