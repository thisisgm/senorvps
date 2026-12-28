import os, statistics as st, subprocess, time, shutil
W = '/w/rs/wt/a'
def build(k, tgt, **e):
    env = dict(os.environ, HOME='/root', PATH='/root/.cargo/bin:' + os.environ['PATH'], KACHE_CACHE_DIR='/w/rs/kc4', CARGO_TARGET_DIR=tgt, RUSTC_WRAPPER='/w/bin/kache' if k == 'kache' else '', **e)
    t = time.perf_counter(); r = subprocess.run(['cargo', 'build', '-q'], cwd=W, env=env, stderr=subprocess.DEVNULL); assert r.returncode == 0
    return (time.perf_counter() - t) * 1000
def show(n, T):
    for k, v in T.items(): print(f'{n:22} {k:6} median {st.median(v):6.0f} ms ({min(v):.0f} to {max(v):.0f})', flush=True)
T = {'none': [], 'kache': []}
for k in T: print('first build', k, round(build(k, '/w/rs/e-' + k)), 'ms')
for f, n in (('crates/core/main.rs', 9), ('crates/ignore/src/lib.rs', 7)):
    T = {'none': [], 'kache': []}
    for i in range(n):
        for k in T:
            open(W + '/' + f, 'a').write(f'// {i} {k} {time.time()}\n'); T[k].append(build(k, '/w/rs/e-' + k))
    show('edit ' + f.split('/')[1], T)
T = {'none': [], 'kache': []}
for i in range(4):
    for k in T:
        d = '/w/rs/fresh-' + k; T[k].append(build(k, d)); assert d.startswith('/w/rs/fresh-'); shutil.rmtree(d)
show('fresh folder', T)
