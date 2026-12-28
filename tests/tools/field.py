# field.py: each kind of tool against its rivals, same work, median ms, and whether the answer equals the usual tool's. Runs as the agent.
import subprocess, time, statistics, hashlib, os, sys, tempfile, json
D="/persist/bench/c/data"; W=tempfile.mkdtemp(); os.chdir(W)
P=json.load(open(sys.argv[1])) if len(sys.argv)>1 else {}
def b(p): return P.get(p,"")+"/bin/" if p in P else ""
def field(name, n, rows, order=False):
    print(f"\n## {name}"); ref=None; res=[]
    for label,cmd in rows:
        t=[]; out=b""; rc=0
        for i in range(n+1):
            s=time.perf_counter(); r=subprocess.run(cmd,shell=True,capture_output=True,executable="/usr/bin/bash"); t.append((time.perf_counter()-s)*1000); out=r.stdout; rc=r.returncode
        if order: out=b"\n".join(sorted(out.split(b"\n")))
        h=hashlib.sha256(out).hexdigest()[:8]; ref=ref or h
        res.append((statistics.median(t[1:]),label,"same" if h==ref else "DIFFERENT",rc,r.stderr.decode()[-90:].strip() if rc>1 else ""))
    for m,l,s,rc,e in sorted(res): print(f"{l:28} {m:9.1f}  {s} {'rc=%d %s'%(rc,e) if rc>1 else ''}",flush=True)
J="[.[]|select(.id%7==0)|.name]|length"
G=dict(
json=lambda: field("JSON, 200,000 items",5,[("jq (usual)",f"{b('jq')}jq -c '{J}' {D}/items.json"),("Blood jq (ours)",f"jq -c '{J}' {D}/items.json"),("jaq",f"{b('jaq')}jaq -c '{J}' {D}/items.json"),("gojq",f"{b('gojq')}gojq -c '{J}' {D}/items.json")]),
sort=lambda: field("sort, 1m lines",5,[("coreutils (usual)",f"{b('coreutils')}sort {D}/lines.txt"),("Blood sort (ours)",f"sort {D}/lines.txt"),("uutils",f"{b('uutils-coreutils-noprefix')}sort {D}/lines.txt")]),
wc=lambda: field("wc, 1m lines",7,[("coreutils (usual)",f"{b('coreutils')}wc < {D}/lines.txt"),("Blood wc (ours)",f"wc < {D}/lines.txt"),("uutils",f"{b('uutils-coreutils-noprefix')}wc < {D}/lines.txt")]),
diff=lambda: field("diff, 1m lines",5,[("diffutils (usual)",f"{b('diffutils')}diff {D}/lines.txt {D}/lines2.txt"),("Blood diff (ours)",f"diff {D}/lines.txt {D}/lines2.txt"),("git diff",f"git diff --no-index --stat {D}/lines.txt {D}/lines2.txt")]),
find=lambda: field("find files by ending",9,[("find (usual)",f"{b('findutils')}find {D}/repo -name '*.ts' -not -path '*/.*'"),("Blood fd (ours)",f"fd -I -e ts . {D}/repo"),("fd",f"{b('fd')}fd -I -e ts . {D}/repo"),("bfs",f"{b('bfs')}bfs {D}/repo -name '*.ts' -not -path '*/.*'")],True),
grep=lambda: field("search text in code",9,[("grep -r (usual)",f"{b('gnugrep')}grep -rIl useState {D}/repo --exclude-dir=.git"),("ripgrep (ours)",f"rg -l --hidden --no-ignore -g '!.git' useState {D}/repo"),("ugrep",f"{b('ugrep')}ugrep -rIl --hidden --exclude-dir=.git useState {D}/repo"),("git grep",f"cd {D}/repo; git -c safe.directory='*' grep -l useState | sed 's|^|{D}/repo/|'")],True),
replace=lambda: field("replace text, 1m lines",5,[("sed (usual, ours)",f"sed 's/line/LINE/g' {D}/lines.txt"),("sd (ours too)",f"sd line LINE < {D}/lines.txt"),("perl",f"perl -pe 's/line/LINE/g' {D}/lines.txt")]),
yaml=lambda: field("YAML, lock file of T3",3,[("yq-go (ours)",f"yq '.packages | length' {D}/repo/pnpm-lock.yaml"),("jaq",f"{b('jaq')}jaq --from yaml '.packages | length' {D}/repo/pnpm-lock.yaml"),("dasel",f"{b('dasel')}dasel -i yaml 'len(packages)' < {D}/repo/pnpm-lock.yaml")]),
gzip=lambda: field("gzip, make and unpack",3,[("gzip (usual, ours)",f"gzip -c {D}/lines.txt | gzip -dc"),("pigz",f"{b('pigz')}pigz -c {D}/lines.txt | {b('pigz')}pigz -dc"),("zstd (ours, .zst)",f"zstd -qc {D}/lines.txt | zstd -qdc"),("zstd -T0",f"zstd -T0 -qc {D}/lines.txt | zstd -qdc")]),
count=lambda: field("count code lines",5,[("cloc (usual)",f"cloc --quiet {D}/repo/packages >/dev/null"),("tokei (ours)",f"tokei {D}/repo/packages >/dev/null"),("scc",f"{b('scc')}scc {D}/repo/packages >/dev/null")]),
git=lambda: field("git status",7,[("git (usual, ours)",f"git -c safe.directory='*' -C {D}/repo status --short"),("gitoxide",f"{b('gitoxide')}gix -c safe.directory='*' -r {D}/repo status")]),
js=lambda: field("JavaScript CPU work",3,[("node 24 (ours)",f"node {D}/cpu.js"),("node 26",f"{b('nodejs_26')}node {D}/cpu.js"),("bun (ours too)",f"bun {D}/cpu.js"),("deno",f"{b('deno')}deno run {D}/cpu.js")]),
jsstart=lambda: field("JavaScript start",9,[("node 24 (ours)","node -e 0"),("node 26",f"{b('nodejs_26')}node -e 0"),("bun (ours too)","bun -e 0"),("deno",f"{b('deno')}deno eval 0")]),
npm=lambda: field("install packages, warm",3,[(l,f"rm -rf {W:s}/i-{k} && mkdir {W:s}/i-{k} && cp {D}/pkg/package.json {W:s}/i-{k}/ && cd {W:s}/i-{k} && {c} >/dev/null 2>&1") for l,k,c in [("npm (usual)","n","npm install --no-audit --no-fund"),("pnpm (ours)","p","pnpm install"),("bun (ours)","b","bun install"),("yarn","y",f"{b('yarn-berry')}yarn install")]]),
pip=lambda: field("Python packages, warm",3,[(l,f"python3 -c 'import tempfile;print(tempfile.mkdtemp())' > {W}/d; cd $(cat {W}/d); {c} >/dev/null 2>&1") for l,c in [("pip (usual)","python3 -m venv v && v/bin/pip install -q numpy requests flask"),("uv (ours)","uv venv -q v && uv pip install -q -p v numpy requests flask"),("poetry-less pip cache","python3 -m venv v && v/bin/pip install -q --no-compile numpy requests flask")]]),
box=lambda: field("start a container",5,[("Podman, crun (ours)","podman run --rm docker.io/library/alpine:3.21 echo x"),("Podman, runc",f"podman --runtime {b('runc')}runc run --rm docker.io/library/alpine:3.21 echo x"),("Podman, youki",f"podman --runtime {b('youki')}youki run --rm docker.io/library/alpine:3.21 echo x")]),
)
for k in (os.environ.get("ONLY") or " ".join(G)).split():
    try: G[k]()
    except Exception as e: print(k,"ERROR",e)
