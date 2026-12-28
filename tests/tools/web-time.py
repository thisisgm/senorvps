import glob, os, statistics as st, subprocess, time
base = 'http://127.0.0.1:8088'
ch = sorted(glob.glob('/root/.cache/ms-playwright/chromium_headless_shell-*/*/chrome-headless-shell'))[-1]


def run(x):
    t = time.perf_counter()
    p = subprocess.Popen(x, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    _, s, r = os.wait4(p.pid, 0)
    return (time.perf_counter() - t) * 1000, r.ru_maxrss / 1024, s


for page in ('small', 'app'):
    T = {'chrome': [], 'blood': []}
    for _ in range(9):
        T['chrome'].append(run([ch, '--no-sandbox', '--screenshot=/tmp/c-%s.png' % page, '--window-size=1280,800', f'{base}/{page}.html']))
        T['blood'].append(run(['/w/bin/blood-browser', 'screenshot', f'{base}/{page}.html', '-o', '/tmp/b-%s.png' % page]))
    for k, v in T.items():
        m = [x[0] for x in v]
        print(page, k, f'median {st.median(m):.0f} ms ({min(m):.0f} to {max(m):.0f}), biggest process {max(x[1] for x in v):.0f} MB, exit {set(x[2] for x in v)}')
