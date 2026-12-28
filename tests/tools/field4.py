# field4.py: newest JSON, YAML and linker rivals on the same work, median ms, and whether the answer equals the usual tool's. Runs as the agent.
import subprocess, time, statistics, hashlib, os, json, tempfile
D="/persist/bench/c/data"; C=os.path.expanduser("~/cand/bin"); R=json.load(open(os.path.expanduser("~/rivals.json"))); jq=R["jq"]+"/bin/jq"
def run(c):
    s=time.perf_counter(); p=subprocess.run(c,shell=True,capture_output=True,executable="/usr/bin/bash"); return (time.perf_counter()-s)*1000,hashlib.sha256(p.stdout).hexdigest()[:8],p.returncode,p.stderr.decode()[-80:].strip()
def field(name,rows,n=5):
    print("\n## "+name); T={k:[] for k,_ in rows}; H={}
    for i in range(n+1):
        for k,c in rows:
            t,h,rc,e=run(c); H[k]=(h,rc,e)
            if i: T[k].append(t)
    ref=H[rows[0][0]][0]
    for m,k in sorted((statistics.median(T[k]),k) for k in T): print("%-22s %8.1f  %s %s"%(k,m,"same" if H[k][0]==ref else "DIFFERENT",H[k][2] if H[k][1] else ""),flush=True)
for title,f in (("JSON count","[.[]|select(.id%7==0)|.name]|length"),("JSON group and sort","group_by(.id%10)|map({k:.[0].id,n:length})"),("JSON print all",".")):
    field(title,[("jq (usual)",f"{jq} -c '{f}' {D}/items.json"),("Blood jq (ours)",f"jq -c '{f}' {D}/items.json"),("qj 0.3.0",f"{C}/qj -c '{f}' {D}/items.json"),("succinctly 0.8.0",f"{C}/succinctly jq -c '{f}' {D}/items.json"),("jaq",f"{R['jaq']}/bin/jaq -c '{f}' {D}/items.json")],4)
field("JSON tiny file",[("jq (usual)",f"echo '{{\"a\":1}}' | {jq} .a"),("Blood jq (ours)","echo '{\"a\":1}' | jq .a"),("qj 0.3.0",f"echo '{{\"a\":1}}' | {C}/qj .a")],15)
Y=f"{D}/repo/pnpm-lock.yaml"
for title,f in (("YAML count",".packages | length"),("YAML one value",".lockfileVersion"),("YAML keys",".importers | keys | .[]")):
    field(title,[("yq (usual, ours)",f"yq '{f}' {Y}"),("succinctly 0.8.0",f"{C}/succinctly yq '{f}' {Y}"),("jaq",f"{R['jaq']}/bin/jaq -r --from yaml '{f}' {Y}")],3)
