# SeñorVPS vs t3OS

Both ran on the same rented Hetzner CPX32 with 4 shared vCPUs and 8 GB RAM. Release 36 ran on the host. t3OS 0.0.8 used its own setup inside an Ubuntu 26.04 container, so the comparison covers command-line workloads. The first-try tasks, agent efficiency, and whole-project build below are separate tests from earlier releases. See the [benchmark scripts](../tests/compare) and [earlier result files](../tests/results/compare).

## Release 36 vs t3OS 0.0.8 (3-round interleaved medians)

The table shows the median in milliseconds from three interleaved rounds on the same server. Lower is better.

| Work | SeñorVPS R36 (ms) | t3OS 0.0.8 (ms) | Result |
| --- | ---: | ---: | --- |
| `diff`, 1m lines | 15.4 | 470.2 | 30.5x faster |
| `wc`, 1m lines | 7.9 | 194.1 | 24.6x faster |
| `sort`, 1m lines | 45.2 | 351.0 | 7.8x faster |
| `jq`, 200,000 items | 324.6 | 832.1 | 2.6x faster |
| `fd`, find files | 13.0 | 33.1 | 2.5x faster |
| `git status` | 94.2 | 223.3 | 2.4x faster |
| Shell script, 160 commands | 329.6 | 678.2 | 2.1x faster |
| Node startup | 44.8 | 62.1 | 1.39x faster |
| Python startup | 26.0 | 25.9 | Same |
| `gcc --version` | 2.9 | 2.7 | Same |
| GCC, one C file | 84.6 | 83.7 | Same |
| `rg`, search code | 85.2 | 85.0 | Same |
| Python CPU work | 4503.0 | 4392.1 | Same |
| `ffmpeg`, 5 s video | 871.5 | 834.3 | Same |
| `npm ci`, warm cache | 1608.6 | 1450.8 | 1.11x slower |
| Node CPU work | 3038.6 | 2667.9 | 1.14x slower (Node 24 vs 26) |
| Bash startup | 4.3 | 3.4 | 1.26x slower, down from 10 ms |

Release 36 builds `cc-front` and `exec-shim` as static musl binaries. Compared with Release 32, `gcc --version` dropped from 3.7 to 2.9 ms and Python startup from 38.9 to 26.0 ms, effectively closing both gaps. Node startup improved to 44.8 ms. The upgraded test server kept Node 24 from an earlier install. Fresh servers install Node 26 by default, so the CPU result applies to the upgraded setup. The whole Lua build below is from the earlier tuned GCC test.

## Tasks
Ordinary commands, each tried once as an agent would type it, without repairing anything.

| | This system | t3OS |
|---|---|---|
| Worked at once | 78 of 78 (Release 31 and 32 reruns; 77 of 78 first run) | 56 of 78 |
| Real agent, 6 jobs, no hints | 6 of 6 | 6 of 6 |

- Release 31 and Release 32 reruns scored 78 of 78 (0 failures).
- The first run scored 77 of 78: first use of `cargo` while another task was halfway through installing Rust the official way. Ubuntu has the same gap.
- One agent job failed on the first run because its client failed to start when six launched together. It passed on retry and in a later run of all six.
- On t3OS most failures are programs that are not installed yet, or `apt` without `sudo`. An agent there can fix those itself, which costs extra steps.

## Earlier speed baseline

Median of three rounds in milliseconds, lower is better. Both environments ran in containers for this baseline.

| Work | This system | t3OS | |
|---|---|---|---|
| jq, 200,000 items | 292 | 932 | 3.2 times faster |
| sort, 1m lines | 65 | 390 | 6.0 times faster |
| diff, 1m lines | 30 | 775 | 26.2 times faster |
| wc, 1m lines | 8 | 165 | 20.4 times faster |
| fd, find files | 13 | 33 | 2.6 times faster |
| rg, search code | 78 | 82 | same |
| git status | 208 | 216 | same |
| node start | 47 | 54 | 1.2 times faster |
| python start | 29 | 24 | 1.2 times slower |
| bash start | 6 | 3 | 2.0 times slower |
| shell script, 160 commands | 359 | 564 | 1.6 times faster |
| gcc --version | 11 | 2 | 4.3 times slower |
| gcc, one file | 118 | 78 | 1.5 times slower |
| node, CPU work | 2355 | 2074 | 1.1 times slower |
| python, CPU work | 3675 | 3730 | same |
| ffmpeg, 5 s video | 763 | 823 | same |
| npm ci, warm cache | 1410 | 1435 | same |

- Node differs: 24 here, 26 on t3OS. That may explain the CPU line.
- A whole C project (Lua, `make -j4`) and one small file, two rounds on the same test server in milliseconds:
  - Whole C project: usual Nix gcc 4223 and 3859 (median 4041), tuned Nix gcc (`pkgs.vps.gcc`) 3379 and 3472 (median 3426),
    t3OS 3167 and 3106 (median 3137).
  - One small file: usual 102 and 102 (median 102), tuned 97 and 96 (median 97), t3OS 73 and 71 (median 72).
  - Tuning recovers about 10 to 20%, narrowing the gap. t3OS stays about 7 to 12% faster on the whole project and about 25 ms faster
    per call on a small file. Those rounds were before Release 26 wired `vps.release.tuned_gcc`; the Release 27 rerun is below.
- The compiler itself is slower, not only its start: Ubuntu builds GCC with profile data, nixpkgs does not.
- Before Release 27, `gcc` started through a script of Nix, about 8 ms per call, and Bash loaded its language tables, about 3 ms.
- Before this test, a start of Bash took 10 ms here. Two causes were removed: a call of `id` in our Bash file, and OpenSSL in every small command.

## Release 27 (Wave 3), 2026-12-28

Measured on the same Hetzner CPX32 test server in the agent mount namespace, with Releases 22 to 28 live-proven.

### C work

| Work | This system | t3OS | |
|---|---|---|---|
| One small C file, `gcc -O2 a.c -o a` | 67 ms median, min 57 ms | 71 to 73 ms | faster |
| Whole C project (Lua, 35 files) | 3343 ms median, min 3122 ms | 3106 to 3167 ms | about 6 to 8% slower |

- One small file: 5-run median 67 ms, min 57 ms; 30-run hyperfine mean 66.7 ms, min 53.9 ms. Down from usual Nix 102 ms and
  Release 26 97 ms.
- Whole C project (`make -j4 a MYCFLAGS=-DLUA_USE_POSIX`): 5 runs 3189, 3122, 3590, 3345, 3343 ms, median 3343 ms, min 3122 ms.
  Down 17% from usual Nix 4041 ms, about 6 to 8% slower than t3OS (3106 to 3167 ms), with fastest runs at 3122 ms.

### Agent shell and text tools

30-run hyperfine `-N`, in milliseconds, lower is better.

| Command | Mean | Min | Note |
|---|---|---|---|
| `bash -c true` | 4.2 | 3.0 | down from 6 ms, originally 10 ms |
| `sed -n p /dev/null` | 2.5 | 1.8 | |
| `grep -q x /dev/null` | 2.9 | 2.4 | |
| `awk 'BEGIN{}' /dev/null` | 2.7 | 2.2 | |
| `/usr/bin/python3 -c 0` | 23.4 | 18.0 | matching t3OS at 24 ms |
| `/usr/bin/node -e 0` | 43.0 | 34.0 | faster than t3OS at 54 ms |

- `strace` confirmed `gconv-modules.cache` is used with 0 opens of `gconv-modules-extra.conf`.
- Python and Node run through the compiled `exec-shim`; Python's `sys.prefix` is `/home/agent/.local/share/python`.
- Release 27 adds the compiled C `cc-front` and `exec-shim`, the `glibc` `gconv-modules.cache`, and batched `.deb` extraction.

## Speed (Release 32 vs t3OS 0.0.8, 3-round interleaved)

Same Hetzner CPX32 test server, 3-round interleaved medians in milliseconds, lower is better.

| Work | Release 32 | t3OS 0.0.8 | |
|---|---|---|---|
| jq, 200,000 items | 333.4 | 860.3 | 2.6 times faster |
| sort, 1m lines | 47.4 | 367.0 | 7.7 times faster |
| diff, 1m lines | 14.6 | 484.1 | 33.2 times faster |
| wc, 1m lines | 7.9 | 193.7 | 24.5 times faster |
| fd, find files | 12.1 | 32.4 | 2.7 times faster |
| rg, search code | 88.4 | 88.3 | same |
| git status | 100.4 | 219.4 | 2.2 times faster |
| node start | 58.2 | 55.8 | same |
| python start | 38.9 | 25.2 | 1.5 times slower (venv wrapper) |
| bash start | 3.8 | 3.1 | 1.2 times slower |
| shell script, 160 commands | 316.7 | 647.9 | 2.0 times faster |
| gcc --version | 3.7 | 2.9 | 1.3 times slower |
| gcc, one file | 81.2 | 79.2 | same |
| node, CPU work | 3044.1 | 2749.5 | 1.1 times slower |
| python, CPU work | 4130.1 | 4466.3 | 1.08 times faster |
| ffmpeg, 5 s video | 826.9 | 810.3 | same |
| npm ci, warm cache | 1518.2 | 1543.6 | same |

- Progress from the earlier pre-Wave-3 run: `bash` start 6 -> 3.8 ms, `gcc --version` 11 -> 3.7 ms, `gcc` one file 118 -> 81.2 ms, `diff` 30 -> 14.6 ms, `git status` 208 -> 100.4 ms, and `shell script` 359 -> 316.7 ms.
- Isolated 5-run `gcc -O2` median for one small C file was 67 ms against 71 to 73 ms on t3OS.

## Agent token and tool-call efficiency (Release 32), 2026-12-28

Three independent coding-agent harnesses ran the same 5-task VPS suite against live SeñorVPS Release 32 versus the t3OS 0.0.8 container on the
same Hetzner CPX32 test server. SeñorVPS received the `senormcp` handshake `instructions` and `/usr/bin/senormcp`. The suite covered a 20-file
code replacement, an 80 px image thumbnail with YAML-to-JSON extraction, a local HTTP headless browser title and PNG screenshot, a persistent
`systemd-run --user` background job lifecycle, and a live CPU, RAM, disk and drain readiness check.

| Harness | Shell calls (SeñorVPS vs t3OS) | Env probes | Est. tokens (I/O + reasoning + reply) | Wall time |
|---|---|---|---|---|
| Agent 1 | 2 vs 3 (-33%) | 0 vs 3 | 3,144 vs 4,331 (-27%) | 41.4 s vs 43.0 s |
| Agent 2 | 2 vs 10 (-80%) | 0 vs 4 | 2,248 vs 6,419 (-65%) | 114.1 s vs 136.1 s |
| Agent 3 | 4 vs 7 (-43%) | 0 vs 3 | 3,966 vs 6,442 (-38%) | 56.4 s vs 107.0 s |
| Total | 8 vs 20 (-60%) | 0 vs 10 | 9,358 vs 17,192 (-46%) | 211.9 s vs 286.1 s |

- All 3 agents passed 5 of 5 tasks on both systems. On SeñorVPS every agent used 0 exploratory probes (`which`, `command -v`, `compgen`, reading
  `/etc/t3os/AGENTS.md`) against 10 probes on t3OS, and read live drain and readiness state cleanly from `senormcp`. `t3os doctor` crashed with
  `FileNotFoundError` inside the t3OS container.
- Even including the roughly 300-token one-time `senormcp` handshake string, net token reduction is about 40% across all 3 agents.
- Benchmarking on Release 31 caught that mentioning `agent-browser skills get core` in the handshake caused agents to dump 12.5 to 19.8 KB
  (about 3,100 to 5,000 tokens) into context. Replacing it with a compact 1-line CLI summary in Release 32 (`9ddbdeb9`) cut Agent 1 tokens by 42%
  (5,431 to 3,144) and Agent 2 tokens by 71% (7,756 to 2,248).
- Verified live 0 tool-name overlap across `senormcp` (`server_info`, `fleet_status`, `skill_list`, `skill_read`), `desktop` (`agent-screen-mcp`,
  12 tools), and `t3-code` MCP tools, with explicit non-overlapping boundaries in `senormcp` instructions and skills.
