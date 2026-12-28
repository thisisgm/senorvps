#!/bin/bash
# The Nix kache (2.3.0) with the settings of the system: right results, and speed in a new folder
export HOME=/root KACHE_AUTO_CLEAN_ORPHANED_TARGETS=false KACHE_AUTO_CLEAN_UNUSED_UNITS_DAYS=0
K=$(nix build --impure --no-link --print-out-paths -f /t/parts.nix kache)/bin/kache
mkdir -p /b && cd /b || exit; [ -d rg ] || git clone -q --depth 1 -b 15.1.0 https://github.com/BurntSushi/ripgrep rg 2>/dev/null
cat > t.py <<'P'
import os, shutil, statistics as st, subprocess, sys, time
K = sys.argv[1]
def b(d, k, t):
    e = dict(os.environ, CARGO_TARGET_DIR=t, RUSTC_WRAPPER=K if k else ''); s = time.perf_counter()
    r = subprocess.run(['cargo', 'build', '-q'], cwd=d, env=e, stderr=subprocess.PIPE, text=True); assert r.returncode == 0, r.stderr[-400:]
    return (time.perf_counter() - s) * 1000
v = lambda t: subprocess.run([t + '/debug/rg', '--version'], capture_output=True, text=True, env=dict(os.environ, KTEST='1')).stdout.split('\n')[0]
if not os.path.exists('/b/w2'): shutil.copytree('/b/rg', '/b/w2')
print('first build with kache', round(b('/b/rg', 1, '/b/t1')), 'ms')
N, Y = [], []
for i in range(4):
    N.append(b('/b/w2', 0, '/b/tn')); shutil.rmtree('/b/tn'); Y.append(b('/b/w2', 1, '/b/ty')); 
    if i < 3: shutil.rmtree('/b/ty')
print('new folder without', [round(x) for x in N], 'with', [round(x) for x in Y])
m = '/b/w2/crates/core/main.rs'; s = open(m).read(); a = 'fn main() -> ExitCode {'; assert s.count(a) == 1
open(m, 'w').write(s.replace(a, a + '\n    if std::env::var("KTEST").is_ok() { println!("changed"); }')); b('/b/w2', 1, '/b/ty')
print('changed copy says:', v('/b/ty'), '| first copy says:', v('/b/t1'))
open(m, 'w').write(s); b('/b/w2', 1, '/b/ty'); print('changed back says:', v('/b/ty'))
P
nix shell --inputs-from path:/t/os nixpkgs#cargo nixpkgs#rustc nixpkgs#gcc nixpkgs#python3 --command python3 t.py $K
