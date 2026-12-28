#!/bin/bash
nix store gc >/dev/null 2>&1
O=$(nix build --impure --no-link --print-out-paths -f /t/parts.nix blood); S=$(nix eval --impure --raw --expr '(import /t/parts.nix).blood.src')
nix-store -r $S >/dev/null 2>&1; mkdir -p /w/bin /w/data /tmp/s; ln -sfn $S /w/src; ls $O/bin | tr '\n' ' '; echo
for p in jq:bjq fd:bfd sort:bsort diff:bdiff wc:bwc; do ln -sfn $O/bin/${p%%:*} /w/bin/${p#*:}; done
cp /t/w/compare.sh /t/w/gen.py /t/w/setup.sh /t/w/t-silent.sh /w/
cat > /w/t.py <<'P'
import subprocess, time, statistics as st, json
json.dump([{"id": i, "v": {"x": i * 1.5}, "n": "item%d" % i} for i in range(200000)], open('/tmp/b.json', 'w')); open('/tmp/s.json', 'w').write('{"a":1}')
import shutil
def ms(x):
    t = time.perf_counter(); subprocess.run(x, stdout=subprocess.DEVNULL); return (time.perf_counter() - t) * 1000
u = shutil.which('jq')
for n, a in (('small', ['.a', '/tmp/s.json']), ('big', ['-c', '.[].v.x', '/tmp/b.json']), ('dates', ['-n', '0|strftime("%Y")'])):
    A, B = [], []
    for _ in range(15): A.append(ms([u] + a)); B.append(ms(['/w/bin/bjq'] + a))
    print('jq', n, 'usual %.1f ms, ours %.1f ms' % (st.median(A), st.median(B)))
P
nix shell --inputs-from path:/t/os nixpkgs#jq nixpkgs#fd nixpkgs#coreutils nixpkgs#diffutils nixpkgs#python3 nixpkgs#gawk nixpkgs#gnused nixpkgs#findutils --command bash -c '
export LOCALE_ARCHIVE= ; sort --version | head -1; python3 /w/gen.py 2>/dev/null; cd /w/src
timeout 60 bash /w/compare.sh > /w/same.txt 2>&1; grep -E "^(DIFFERENT|fallback) (jq|fd|sort|diff|wc) " /w/same.txt | cut -c1-140 | head -30; tail -14 /w/same.txt | grep -E "^(jq|fd|sort|diff|wc) "
echo "== silent"; bash /w/t-silent.sh 2>&1 | grep -v "null byte"; python3 /w/t.py
echo "from a file:"; printf "strflocaltime(\"%%z\")" > /tmp/p.jq; echo 0 > /tmp/z; for j in jq /w/bin/bjq; do TZ=Asia/Tokyo $j -rf /tmp/p.jq /tmp/z; TZ=Asia/Tokyo $j --from-file /tmp/p.jq /tmp/z; done'
