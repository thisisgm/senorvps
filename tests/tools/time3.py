import json, os, random, statistics as st, subprocess, time
random.seed(1)
os.makedirs('/tmp/d', exist_ok=True)
os.chdir('/tmp/d')
json.dump([{"id": i, "name": "item%d" % i, "tags": ["a", "b", str(i % 7)], "v": {"x": i * 1.5}} for i in range(200000)], open('b.json', 'w'))
json.dump({"a": [1, 2]}, open('s.json', 'w'))
with open('big.tsv', 'w') as f, open('big2.tsv', 'w') as g:
    for i in range(600000):
        l = "%d\tuser%d\t%.4f\t%s\n" % (i, random.randrange(90000), random.random() * 1000, "alpha" if i % 3 else "beta")
        f.write(l)
        if i % 997:
            g.write(l)
S = '/w/blood/src'
C = [('jq big', 'jq', 'bjq', ['-c', '.[].v.x', 'b.json']), ('jq small', 'jq', 'bjq', ['.a', 's.json']), ('sed', 'sed', 'bsed', ['s/user1/X/g', 'big.tsv']),
     ('sort', 'sort', 'bsort', ['big.tsv']), ('diff', 'diff', 'bdiff', ['-u', 'big.tsv', 'big2.tsv']), ('wc', 'wc', 'bwc', ['big.tsv']),
     ('rg common', 'rg', 'bgrep', ['-n', 'return', S]), ('rg rare', 'rg', 'bgrep', ['-n', 'page_wal_checkpoint', S]), ('rg regex', 'rg', 'bgrep', ['-n', r'fn\s+\w+_\w+\(', S]),
     ('rg nocase', 'rg', 'bgrep', ['-in', 'TODO', S]), ('rg one file', 'rg', 'bgrep', ['-c', 'user1', 'big.tsv']), ('rg files', 'rg', 'bgrep', ['--files', S]),
     ('fd tree', 'fd', 'bfd', ['-e', 'blood', '.', S]), ('count tokei', 'tokei', 'blood-loc', [S]), ('count scc', '/w/bin/scc', 'blood-loc', [S]), ('rg16 common', '/w/bin/rg16', 'bgrep', ['-n', 'return', S]), ('rg16 rare', '/w/bin/rg16', 'bgrep', ['-n', 'page_wal_checkpoint', S])]


def ms(x):
    t = time.perf_counter()
    subprocess.run(x, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return (time.perf_counter() - t) * 1000


for n, s, b, a in C:
    A, B = [], []
    for _ in range(11):
        A.append(ms([s] + a))
        B.append(ms(['/w/bin/' + b] + a))
    w = sum(y < x for x, y in zip(A, B))
    print(f'{n:12} usual {st.median(A):7.1f}  blood {st.median(B):7.1f} ms   blood faster in {w}/11', flush=True)
