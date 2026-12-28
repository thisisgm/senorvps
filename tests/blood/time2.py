import json, random, statistics as st, subprocess, sys, time, os
random.seed(1); os.makedirs('/tmp/d', exist_ok=True); os.chdir('/tmp/d')
json.dump([{"id": i, "name": "item%d" % i, "tags": ["a", "b", str(i % 7)], "v": {"x": i * 1.5}} for i in range(200000)], open('b.json', 'w')); json.dump({"a": [1, 2]}, open('s.json', 'w'))
with open('big.tsv', 'w') as f, open('big2.tsv', 'w') as g:
    for i in range(600000):
        l = "%d\tuser%d\t%.4f\t%s\n" % (i, random.randrange(90000), random.random() * 1000, "alpha" if i % 3 else "beta"); f.write(l)
        if i % 997: g.write(l)
C = [('jq big', 'jq bjq', ['-c', '.[].v.x', 'b.json']), ('jq small', 'jq bjq', ['.a', 's.json']), ('sed', 'sed bsed', ['s/user1/X/g', 'big.tsv']), ('sort', 'sort bsort', ['big.tsv']),
     ('diff', 'diff bdiff', ['-u', 'big.tsv', 'big2.tsv']), ('wc', 'wc bwc', ['big.tsv']), ('rg tree', 'rg bgrep', ['-n', 'return', '/w/src']), ('fd tree', 'fd bfd', ['-e', 'blood', '.', '/w/src'])]
def ms(x): t = time.perf_counter(); subprocess.run(x, stdout=subprocess.DEVNULL); return (time.perf_counter() - t) * 1000
for n, pair, a in C:
    s, b = pair.split(); T = {s: [], 'generic': [], 'avx2': []}
    for _ in range(11):
        T[s].append(ms([s] + a)); T['generic'].append(ms([f'/s/bb/generic/{b}'] + a)); T['avx2'].append(ms([f'/s/bb/x86-64-v3/{b}'] + a)) if os.path.exists(f'/s/bb/x86-64-v3/{b}') else 0
    print(f'{n:9}', '  '.join(f'{k} {st.median(v):7.1f} ms ({min(v):.1f} to {max(v):.1f})' for k, v in T.items() if v))
