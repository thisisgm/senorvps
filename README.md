# SeñorVPS

One declared Nix system for a rented server that runs T3 Code. The agents on it see an ordinary Linux machine.

- `flake.nix` and `flake.lock` are at the root and pin every version. `server.toml` sits beside them and holds the few choices that a person makes. `os/` is the system.
- `os/agent-root.nix` gives the agent its own `/usr`, `/opt`, `/srv`, `/var/www` and service folder. The rest of the server never reads them.
- `os/agent/apt.sh` is `apt`. It looks names up in a table made from Ubuntu's own file lists (`apt-tables/gen-apt.py`), never by guessing, and checks each install.
- `os/options.nix` lists every setting with its type. `os/pkgs/` holds the programs that are newer or faster than Nix's own.
- `os/pkgs/blood.nix` puts faster versions of jq, fd, sort, diff and wc in agent shells only. awk, sed and rg stay the usual ones. Every tool choice and its test is in `docs/tools.md`.
- `os/screens.nix` gives each agent session its own screen with a browser. The code is t3OS's, MIT licence, pinned and patched by `os/pkgs/screens-patch.py`.
- `os/care.nix` does updates, trial boots, going back, and backups.
- `senormcp` speaks MCP `2026-07-28` and legacy `2025-11-25`, serves on-disk Skills and fleet status, and pushes live crash/OOM incident alerts to active sessions.
- `[fleet]` in `server.toml` sets multi-server staggered schedules and a health daemon.
- The flake targets `x86_64-linux` and `aarch64-linux` (ARM64).
- `host/` holds the installer, release and restore scripts. `docs/server-test.md` has the test on a real rented server, `docs/comparison.md` the tasks and speed next to t3OS.
- `os/test.nix` starts the system in a container and tests it: `nix flake check`. `tests/` has the longer tests for a real server.
- `docs/nix-way.md` says where this follows Nix's own ways, and where it does not and why.
- [CONTRIBUTING.md](CONTRIBUTING.md) describes building, formatting, testing and releasing.

## Benchmarks vs t3OS 0.0.8

Same rented server (Hetzner CPX32, 4 shared vCPUs, 8 GB RAM). t3OS 0.0.8 ran in an Ubuntu 26.04 container.

### First-try agent tasks

`78 of 78` (0 failures) on this system against `56 of 78` on t3OS.

### Agent token and tool-call efficiency

3 independent coding-agent harnesses on an identical 5-task VPS suite: a 20-file refactor, an 80 px image thumbnail plus YAML-to-JSON, a local headless browser title plus screenshot, a `systemd-run --user` background job lifecycle, and a live host CPU/RAM/disk/drain check. All passed 5/5.

| Harness | Shell calls (SenorVPS vs t3OS) | Env probes | Est. tokens | Wall time |
|---|---|---|---|---|
| Agent 1 | 2 vs 3 (-33%) | 0 vs 3 | 3,144 vs 4,331 (-27%) | 41.4 s vs 43.0 s |
| Agent 2 | 2 vs 10 (-80%) | 0 vs 4 | 2,248 vs 6,419 (-65%) | 114.1 s vs 136.1 s |
| Agent 3 | 4 vs 7 (-43%) | 0 vs 3 | 3,966 vs 6,442 (-38%) | 56.4 s vs 107.0 s |
| Total | 8 vs 20 (-60%) | 0 vs 10 | 9,358 vs 17,192 (-46%) | 211.9 s vs 286.1 s (-26%) |

Even counting the roughly 300-token one-time `senormcp` handshake, net token savings are about 40% across all 3 harnesses, with 0 exploratory probes against 10 on t3OS.

### CLI and build speed

Release 32 against t3OS 0.0.8, 3-round interleaved medians in ms, lower is better.

| Work | Release 32 | t3OS 0.0.8 | |
|---|---|---|---|
| diff, 1m lines | 14.6 | 484.1 | 33.2x faster |
| wc, 1m lines | 7.9 | 193.7 | 24.5x faster |
| sort, 1m lines | 47.4 | 367.0 | 7.7x faster |
| fd, find files | 12.1 | 32.4 | 2.7x faster |
| jq, 200,000 items | 333.4 | 860.3 | 2.6x faster |
| git status | 100.4 | 219.4 | 2.2x faster |
| shell script, 160 commands | 316.7 | 647.9 | 2.0x faster |
| python, CPU work | 4130.1 | 4466.3 | 1.08x faster |
| gcc -O2, one C file (isolated) | 67 | 71-73 | faster (81.2 vs 79.2 in harness) |
| rg, search code | 88.4 | 88.3 | same |
| node start | 58.2 | 55.8 | same |
| ffmpeg, 5 s video | 826.9 | 810.3 | same |
| npm ci, warm cache | 1518.2 | 1543.6 | same |
| bash start | 3.8 | 3.1 | 1.2x slower, down from 10 ms |
| gcc --version | 3.7 | 2.9 | 1.3x slower, down from 11 ms |
| python start | 38.9 | 25.2 | 1.5x slower, venv wrapper |
| Whole C project (Lua, 35 files, make -j4) | 3343 | 3106-3167 | about 6 to 8% slower |

Full methodology and history are in `docs/comparison.md`.

## Failure modes tested (chaos battery)

| Failure injected | Expected | Observed on live CPX32 |
|---|---|---|
| Corrupt release signature | `vps-update` refuses before download/switch | Refused (`release file is not signed by us`), stayed on current release |
| Tampered manifest with valid old signature | `vps-update` refuses | Refused, nothing changed |
| Bad `server.toml` (secret in `backup.to`, invalid `fleet.peers`, privileged `health_port = 80`) | Rejected at Nix eval before build/activation | All 4 rejected cleanly at eval time |
| Bad live update (`break=ssh`, stops `sshd`) | `vps-health` detects `missing: ssh`, auto-reverts, skips bad version | Auto-reverted to previous release, `sshd` restored, bad version recorded in `skipped`, `user@1000` PID uninterrupted |
| Bad boot / broken initrd (`break=boot`, `urgent=true`) | Real reboot fails initrd, `systemd.crash_action=reboot`, GRUB auto-falls back | Auto-fell back to known-good release in ~60 s, `vps-trial-failed.service` recorded bad version in `skipped`, 0 failed units |
| Health port conflict (`:9108` held during live switch) | Update succeeds, daemon retries without crash-looping | `vps-fleet-health` stayed active (0 restarts), update exited 0, daemon auto-reclaimed `:9108` 5 s after release |
| Backup + restore verification | Encrypted restic snapshot restores config and state | Live snapshot + sandbox restore verified `server.toml`, `release.pub`, and T3 `settings.json` intact |
| Tampered `restore.sh` and corrupt `system.tar.zst` | Installer rejects checksum mismatch before touching disk | Rejected (`checksum mismatch: stop, nothing changed`); download check 5/5 passed |
| Fleet drain flip (`reboot-pending`) | Health endpoint flips `draining: true`, `score: 0.0` immediately | Verified immediate flip to `draining: true, score: 0.0` and clean recovery on clear |
| Runaway agent memory bomb + live MCP crash alerts | Cgroup OOM kills job fast while system services stay untouched, and `senormcp` alerts active sessions | Killed in 90 ms (`sshd`, `tailscaled`, `vps-fleet-health` untouched); active `senormcp` sessions (both legacy `2025-11-25` live push and handshake-less `2026-07-28` per-request `logLevel`) received kernel `oom_kill` and `unit_failed` warnings with `observed_during_session: true` and remediation hints; reconnecting sessions received `RECENT INCIDENTS` in handshake instructions |

Chaos testing also caught and fixed two real bugs: empty-`PATH` `vps-*` sibling lookups under `systemd-run`/`env -i`, and `.bun/install/cache` backup exclusion. Both were verified live on Release 35.

## Make the tables again

`apt-tables/` needs Ubuntu 26.04's `Contents-amd64` and `Packages` lists. `tables.sh <folder>` then writes the tables in `os/tables/`.

## Known limits

- An agent that runs through a live update keeps the `/etc` it started with until its session restarts. The clean-up keeps those files.
- `apt` never compiles. If Nix has no ready copy, it takes Ubuntu's file, checks its hash and unpacks it for the agent. Install scripts inside a `.deb` do not run.
- Kernel modules and drivers cannot be installed by an agent.

## Support

If this saved you an afternoon, you can
[sponsor me on GitHub](https://github.com/sponsors/thisisgm) or
[buy me a coffee](https://buymeacoffee.com/thisisgm).

## Licence

MIT, see [LICENSE](LICENSE).
