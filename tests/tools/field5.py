# field5.py <new system path>: newest versions of our tools against the versions before and the newest rivals. Median ms, answers compared. Runs as the agent.
import subprocess, time, statistics, hashlib, os, sys, json, tempfile
D="/persist/bench/c/data"; N=sys.argv[1]+"/sw/bin/"; O="/run/current-system/sw/bin/"; C=os.path.expanduser("~/cand/bin/"); R=json.load(open(os.path.expanduser("~/rivals.json"))); W=tempfile.mkdtemp(); os.chdir(W)
def run(c):
    s=time.perf_counter(); p=subprocess.run(c,shell=True,capture_output=True,executable="/usr/bin/bash"); return (time.perf_counter()-s)*1000,hashlib.sha256(b"\n".join(sorted(p.stdout.split(b"\n")))).hexdigest()[:8],p.returncode,p.stderr.decode()[-110:].strip().replace("\n"," ")
ONLY=sys.argv[2] if len(sys.argv)>2 else ""
def field(name,rows,n=5,same=True,before=None):
    if ONLY and not any(w in name for w in ONLY.split(",")): return
    print("\n## "+name); T={k:[] for k,_ in rows}; H={}
    for i in range(n+1):
        for k,c in rows:
            if before: subprocess.run(before,shell=True)
            t,h,rc,e=run(c); H[k]=(h,rc,e)
            if i: T[k].append(t)
    ref=H[rows[0][0]][0]
    for m,k in sorted((statistics.median(T[k]),k) for k in T): print("%-26s %8.1f  %s %s"%(k,m,("same" if H[k][0]==ref else "DIFFERENT") if same else "",H[k][2] if H[k][1] else ""),flush=True)
r=f"{D}/repo"; g="-c safe.directory='*'"
subprocess.run(f"cp -r {r} repo; chmod -R u+w repo; cd repo; [ -d .git ] || (git init -q; git add -A; git -c user.name=a -c user.email=a@a commit -qm a); git status >/dev/null",shell=True,capture_output=True)
gix=R["gitoxide"]+"/bin/gix"
field("git status, T3's code",[("git 2.56.1 (before)",f"{O}git -C repo status --short"),("git 2.98.0 (new)",f"{N}git -C repo status --short"),("gitoxide 0.62",f"{gix} -r repo status")],9)
field("git status with settings",[("git 2.98.0",f"{N}git -C repo status --short"),("untracked cache",f"{N}git -C repo -c core.untrackedCache=true status --short"),("cache and watcher",f"cp -rn repo repo2 2>/dev/null; {N}git -C repo2 -c core.untrackedCache=true -c core.fsmonitor=true status --short"),("not optional writes",f"{N}git --no-optional-locks -C repo status --short")],9)
field("git log with stats",[("git 2.56.1 (before)",f"{O}git -C repo log --stat --oneline -n 50"),("git 2.98.0 (new)",f"{N}git -C repo log --stat --oneline -n 50")],5)
field("search code",[("ripgrep 15.2 (before)",f"{O}rg -l --hidden --no-ignore -g '!.git' useState repo"),("ripgrep 16 (new)",f"{N}rg -l --hidden --no-ignore -g '!.git' useState repo"),("ugrep 7.8.5",f"{R['ugrep']}/bin/ugrep -rIl --hidden --exclude-dir=.git useState repo")],9)
field("search one big file",[("ripgrep 15.2 (before)",f"{O}rg -c 'line 9+1' {D}/lines.txt"),("ripgrep 16 (new)",f"{N}rg -c 'line 9+1' {D}/lines.txt"),("ugrep 7.8.5",f"{R['ugrep']}/bin/ugrep -c 'line 9+1' {D}/lines.txt")],9)
field("YAML lock file",[("yq 4.54.1 (before)",f"{O}yq '.packages|length' {r}/pnpm-lock.yaml"),("yq 4.55.1 (new)",f"{N}yq '.packages|length' {r}/pnpm-lock.yaml"),("succinctly 0.8.0",f"{C}succinctly yq '.packages|length' {r}/pnpm-lock.yaml")],3)
field("count code lines",[("tokei 15 (ours)",f"{N}tokei repo"),("scc 4.1",f"{R['scc']}/bin/scc repo")],7,False)
req="django fastapi pandas requests pytest sqlalchemy"
field("Python packages, stored",[("uv 0.13.10 (before)",f"rm -rf v; {O}uv venv -q v && VIRTUAL_ENV=v {O}uv pip install -q {req}"),("uv 0.14.0 (new)",f"rm -rf v; {N}uv venv -q v && VIRTUAL_ENV=v {N}uv pip install -q {req}")],5)
os.makedirs("p"); open("p/package.json","w").write(json.dumps({"name":"t","version":"1.0.0","dependencies":{"react":"19","next":"15","typescript":"5","eslint":"9","vite":"6"}}))
rm="rm -rf p/node_modules"
field("JavaScript packages, stored",[("bun 1.4.5 (before)",f"cd p; {O}bun install"),("bun 1.5.0 (new)",f"cd p; {N}bun install"),("pnpm 12.9 (before)",f"cd p; {O}pnpm install"),("pnpm 12.31 (new)",f"cd p; {N}pnpm install")],5,False,rm)
field("JavaScript start",[("bun 1.4.5 (before)",O+"bun -e 0"),("bun 1.5.0 (new)",N+"bun -e 0"),("node 26",R["nodejs_26"]+"/bin/node -e 0"),("deno 2.9.8",R["deno"]+"/bin/deno eval 0")],9)
v="/nix/store/0p0lz9v8bm91nhc02hpss0x6l9g0aa5z-vips-8.18.7-bin/bin/vips"; gm="/nix/store/rn1nj5kzzpgy7iyw6dx50kv1bifdgdry-graphicsmagick-1.3.49/bin/gm"; z="/nix/store/vgr78zih2wyxq8gxhpv3hxbhbb0zmasz-zellij-0.46.0/bin/zellij"
subprocess.run(f"{O}magick -size 6000x4000 plasma:red-blue -quality 90 big.jpg",shell=True)
field("shrink a 24 megapixel photo",[("ImageMagick (usual, ours)",f"{O}magick big.jpg -resize 1200x a.jpg"),("GraphicsMagick",f"{gm} convert big.jpg -resize 1200x b.jpg"),("libvips",f"{v} thumbnail big.jpg c.jpg 1200")],3,False)
field("terminal sessions, start",[("tmux (usual, ours)","tmux -L f new -d 'sleep 1'; tmux -L f kill-server"),("zellij",f"{z} --version")],5,False)
