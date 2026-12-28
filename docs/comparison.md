# Side by side with t3OS, 2026-12-28

Same rented server (Hetzner CPX32, 4 shared CPUs, 8 GB), two containers. t3OS 0.0.8's own setup ran in an Ubuntu 26.04 container,
because t3OS itself installs only on a PC. Its desktop, its updates and its boot were therefore not compared.
Scripts: `tests/compare/`, results: `tests/results/compare/`.

## Tasks
Ordinary commands, each tried once as an agent would type it, without repairing anything.

| | This system | t3OS |
|---|---|---|
| Worked at once | 77 of 78 | 56 of 78 |
| Real agent, 6 jobs, no hints | 6 of 6 | 6 of 6 |

- Our one failure: first use of `cargo` while another task was halfway through installing Rust the official way. Ubuntu has the same gap.
- One job of the real agent failed at first here, because OpenCode itself did not start when six started at once. It passed when repeated and in a later run of all six.
- On t3OS most failures are programs that are not installed yet, or `apt` without `sudo`. An agent there can fix those itself, which costs extra steps.

## Speed
Median of three rounds in milliseconds, lower is better.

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
