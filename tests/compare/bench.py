# Same work on both systems: median time in ms. Runs as the agent. Data in /c/data comes from data.sh.
import os, shutil, statistics, subprocess, tempfile, time
D = "/c/data"; os.chdir(tempfile.mkdtemp()); shutil.copytree(f"{D}/pkg", "p"); quiet = dict(stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
subprocess.run("npm install --silent --no-audit --no-fund", shell=True, cwd="p", **quiet)
jobs = [
  ("jq, 200,000 items", 7, ["jq", "-c", "[.[]|select(.id%7==0)|.name]|length", f"{D}/items.json"]), ("sort, 1m lines", 7, ["sort", f"{D}/lines.txt", "-o", "out.txt"]),
  ("diff, 1m lines", 7, ["diff", f"{D}/lines.txt", f"{D}/lines2.txt"]), ("wc, 1m lines", 7, ["wc", f"{D}/lines.txt"]),
  ("fd, find files", 9, ["fd", "-e", "ts", ".", f"{D}/repo"]), ("rg, search code", 9, ["rg", "-c", "useState", f"{D}/repo"]),
  ("git status", 9, ["git", "-c", "safe.directory=*", "-C", f"{D}/repo", "status", "--short"]), ("node start", 9, ["node", "-e", "0"]), ("python start", 9, ["python3", "-c", "0"]),
  ("bash start", 15, ["bash", "-c", "true"]), ("shell script, 160 commands", 5, ["bash", "-c", "for i in {1..20}; do ls / >l; cat l | grep -c u >/dev/null; sed s/a/b/ l | head -n 3 | sort >/dev/null; mkdir -p d; cp l d/l; done"]),
  ("gcc --version", 9, ["gcc", "--version"]), ("gcc, one file", 7, ["gcc", "-O2", "-o", "a.out", f"{D}/a.c"]),
  ("node, CPU work", 3, ["node", f"{D}/cpu.js"]), ("python, CPU work", 3, ["python3", f"{D}/cpu.py"]),
  ("ffmpeg, 5 s video", 3, "ffmpeg -loglevel error -y -f lavfi -i testsrc2=s=1280x720:d=5 -c:v libx264 -preset veryfast o.mp4".split()), ("npm ci, warm cache", 3, ["sh", "-c", "cd p; npm ci --silent --no-audit --no-fund"]),
]
for name, n, cmd in jobs:
    t = []
    for i in range(n + 1):
        s = time.perf_counter(); r = subprocess.run(cmd, **quiet); t.append((time.perf_counter() - s) * 1000)
    bad = "" if r.returncode in (0, 1 if cmd[0] == "diff" else 0) else "  FAILED " + r.stderr.decode()[-100:]
    print(f"{name}\t{statistics.median(t[1:]):.1f}{bad}", flush=True)
