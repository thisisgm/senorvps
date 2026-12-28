#!/bin/bash
mkdir -p /tmp/m && cd /tmp/m || exit
printf '#include <stdio.h>\nint v=3;int main(){printf("%%d\\n",v);return 0;}\n' > a.c; printf 'int f(){return 1;}\nint g(){return 2;}\n' > l.c; printf 'V1{global:f;local:*;};' > v.map
printf 'SECTIONS{ . = 0x10000; .text : { *(.text*) } .data : { *(.data*) } .bss : { *(.bss*) } }' > t.ld; printf 'void _start(void){for(;;);}\n' > k.c
gcc -c l.c -o l.o
t(){ for l in bfd mold; do if gcc -fuse-ld=$l "${@:2}" -o o-$l >e-$l 2>&1; then r=ok; else r="FAIL $(head -c 110 e-$l | tr '\n' ' ')"; fi; echo "$1 $l: $r"; done; }
t plain a.c; t static a.c -static; t map a.c -Wl,-Map=x.map; t version-script l.c -shared -fPIC -Wl,--version-script=v.map; t lto a.c -flto; t script k.c -nostdlib -static -Wl,-T,t.ld; t relocatable l.o -r -nostdlib; t gc a.c -ffunction-sections -Wl,--gc-sections,--print-gc-sections; t wrap a.c -Wl,--wrap=malloc; t defsym a.c -Wl,--defsym=zz=0x10; t binary-blob -r -nostdlib -Wl,-b,binary a.c
/w/bin/kache config list 2>&1 | head; /w/bin/kache stats --full 2>&1 | head -30; grep -aoE 'KACHE_[A-Z_]{3,40}' /w/bin/kache-engine | sort -u | tr '\n' ' '
grep -aoE 'https?://[a-z0-9.-]+' /w/bin/kache-engine | sort | uniq -c | sort -rn | head -12
