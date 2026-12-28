#!/bin/bash
# Data for bench.sh, made once: a real code repository and three generated files
D=${1:?}; cd "$D" || exit 1; [ -d repo ] || git clone -q --depth 1 https://github.com/pingdotgg/t3code repo
python3 - <<'P'
import json,random
random.seed(1)
json.dump([{"id":i,"name":"n%d"%random.randrange(10**6),"tags":["a","b"],"v":random.random()} for i in range(200000)],open("items.json","w"))
l=["%08x line %d"%(random.randrange(2**32),i) for i in range(1000000)]; open("lines.txt","w").write("\n".join(l)+"\n")
for i in range(0,1000000,50000): l[i]="changed"
open("lines2.txt","w").write("\n".join(l)+"\n")
open("a.c","w").write('#include <stdio.h>\nint main(){double s=0;for(int i=0;i<100;i++)s+=i*0.5;printf("%f\\n",s);}\n')
open("cpu.js","w").write("let s=0;for(let i=0;i<3e8;i++)s=(s*31+i)|0;console.log(s)\n")
open("cpu.py","w").write("s=0\nfor i in range(20000000): s=(s*31+i)&0xffffffff\nprint(s)\n")
P
mkdir -p pkg; echo '{"name":"p","version":"1.0.0","dependencies":{"react":"19.0.0","vite":"6.0.0","eslint":"9.17.0"}}' > pkg/package.json
chmod -R a+rwX .
