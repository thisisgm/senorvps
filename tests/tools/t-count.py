import json, statistics as st, subprocess, time
S = '/w/blood/src'
P = [('scc', ['/w/bin/scc', S]), ('tokei', ['tokei', S]), ('blood-loc', ['/w/bin/blood-loc', S]), ('rg15 common', ['rg', '-n', 'return', S]), ('rg16 common', ['/w/bin/rg16', '-n', 'return', S]), ('bgrep common', ['/w/bin/bgrep', '-n', 'return', S]),
     ('rg16 rare', ['/w/bin/rg16', '-n', 'page_wal_checkpoint', S]), ('bgrep rare', ['/w/bin/bgrep', '-n', 'page_wal_checkpoint', S])]
T = {n: [] for n, _ in P}
for _ in range(11):
    for n, x in P:
        t = time.perf_counter()
        subprocess.run(x, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        T[n].append((time.perf_counter() - t) * 1000)
for n in T:
    print(f'{n:13} {st.median(T[n]):7.1f} ms ({min(T[n]):.1f} to {max(T[n]):.1f})')
t = time.perf_counter()
subprocess.run(['cloc', '--quiet', S], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print(f'cloc once {time.perf_counter() - t:.1f} s')
