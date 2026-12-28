<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/logo-light.png">
    <img src="docs/images/logo-light.png" width="96" height="96" alt="SeñorVPS">
  </picture>
</p>

<h1 align="center">SeñorVPS</h1>

<p align="center"><strong>Infrastructure that is not senior, but speaks Spanish. Built on NixOS.</strong></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/stack-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/stack-light.svg">
    <img src="docs/images/stack-light.svg" height="32" alt="Built on NixOS for T3 Code">
  </picture>
</p>

<p align="center">
  <a href="#quick-start">Quick Start</a> |
  <a href="#benchmarks">Benchmarks</a> |
  <a href="#chaos-tested">Chaos Tested</a> |
  <a href="#fleet">Fleet</a> |
  <a href="#architecture">Architecture</a> |
  <a href="#more">Docs</a>
</p>

One declared NixOS flake turns any rented Ubuntu or Debian VPS, on `x86_64` or `arm64`, into a hardened, self-healing T3 Code host. Coding agents see an ordinary Linux machine, waste zero tokens probing the environment, and survive bad updates, bad boots, and OOM spikes without human babysitting.

- **Declared in one file.** `flake.nix`, `flake.lock`, and `server.toml` pin the whole host and its typed choices.
- **Ordinary Linux for agents.** Isolated `/usr`, `/opt`, `/srv`, `/var/www`, verified Ubuntu-table `apt`, rootless Podman, headless Chrome, Playwright, and per-session virtual screens.
- **Faster core tools where benchmarks prove it.** `diff` 33.2x, `wc` 24.5x, `sort` 7.7x, `fd` 2.7x, `jq` 2.6x, compiled C wrappers, `gconv-modules.cache`, `zswap`, and optional PGO/LTO GCC.
- **Fewer tokens, zero guessing.** `senormcp` speaks MCP `2026-07-28` and `2025-11-25`, serves on-disk Skills, cuts shell calls by 60%, cuts estimated tokens by 46%, and drops environment probes to 0 from 10.
- **Live crash and OOM awareness.** Real-time kernel `oom_kill`, failed user unit, low-disk, rollback, and backup warnings are pushed to active sessions, and reconnecting sessions get `RECENT INCIDENTS`.
- **Self-healing updates and rollbacks.** Signed daily releases switch live without interrupting running T3 Code sessions, automatic SSH-health rollback restores a bad switch, and GRUB falls back from a broken boot.
- **Hardened and backed up.** Tailscale-only access, HTTPS T3 via `vps-join`, non-root agents by default, `MemoryLow=512M` with `systemd-oomd`, and encrypted nightly restic backups.
- **Multi-server fleet ready.** `[fleet]` slot staggering `0..6`, a tailnet-only `:9108` health daemon, and `fleet_status` load-balancing recommendations.
- **Dual architecture.** Full `x86_64-linux` and `aarch64-linux` (ARM64) flake.

## Quick start

1. Edit `server.toml` with the server name, timezone, admin SSH keys, T3 first version, update channel, and backup target.
2. On a fresh Debian or Ubuntu server, run the installer. It prepares the NixOS system, trial-boots it, and can join Tailscale before the reboot:

```sh
sudo bash install.sh --server-toml server.toml
```

3. After the first boot, expose HTTPS T3 on the tailnet and check the host:

```sh
sudo vps-join
sudo vps-status
```

<details>
<summary>Build and test locally</summary>

Run the container checks and formatting check:

```sh
nix flake check
nix fmt -- --ci
```

`nix flake check` starts the system in a container and tests settings, permissions, tools, backup, and restore. Longer live-server tests live in `tests/`.

Rebuild the `apt` tables from Ubuntu 26.04's `Contents-amd64` and `Packages` lists:

```sh
apt-tables/tables.sh <folder>
```

Restore a lost server from an encrypted restic backup by passing `--restore <repo>` to the installer with `RESTIC_PASSWORD` or `RESTIC_PASSWORD_FILE` set. See `host/restore.sh` and [CONTRIBUTING.md](CONTRIBUTING.md).

</details>

## Benchmarks

Same rented server for every row: Hetzner CPX32, 4 shared vCPUs, 8 GB RAM. t3OS 0.0.8 ran in an Ubuntu 26.04 container.

### First-try agent tasks

| System | Tasks passed | Failures |
| --- | ---: | ---: |
| SeñorVPS | **78 of 78** | **0** |
| t3OS 0.0.8 | 56 of 78 | 22 |

*Each task is an ordinary command an agent would type, tried once without repair. First-try tasks cover the same suite in `tests/compare/`.*

### Agent token and tool-call efficiency

| Harness | Shell calls | Env probes | Est. tokens | Wall time |
| --- | ---: | ---: | ---: | ---: |
| Agent 1 | **2** vs 3 (-33%) | **0** vs 3 | **3,144** vs 4,331 (-27%) | **41.4 s** vs 43.0 s |
| Agent 2 | **2** vs 10 (-80%) | **0** vs 4 | **2,248** vs 6,419 (-65%) | **114.1 s** vs 136.1 s |
| Agent 3 | **4** vs 7 (-43%) | **0** vs 3 | **3,966** vs 6,442 (-38%) | **56.4 s** vs 107.0 s |
| Total | **8** vs 20 (-60%) | **0** vs 10 | **9,358** vs 17,192 (-46%) | **211.9 s** vs 286.1 s (-26%) |

*3 independent coding-agent harnesses on an identical 5-task VPS suite: a 20-file refactor, an 80 px image thumbnail plus YAML-to-JSON, a local headless browser title plus screenshot, a `systemd-run --user` background job lifecycle, and a live host CPU/RAM/disk/drain check. All passed 5/5. Counting the roughly 300-token one-time `senormcp` handshake, net token savings are about 40%.*

### CLI and build speed

Release 32 against t3OS 0.0.8, 3-round interleaved medians in ms, lower is better. Full methodology is in [docs/comparison.md](docs/comparison.md) and every tool choice is in [docs/tools.md](docs/tools.md).

| Work | SeñorVPS | t3OS 0.0.8 | Result |
| --- | ---: | ---: | ---: |
| `diff`, 1m lines | **14.6** | 484.1 | **33.2x faster** |
| `wc`, 1m lines | **7.9** | 193.7 | **24.5x faster** |
| `sort`, 1m lines | **47.4** | 367.0 | **7.7x faster** |
| `fd`, find files | **12.1** | 32.4 | **2.7x faster** |
| `jq`, 200,000 items | **333.4** | 860.3 | **2.6x faster** |
| `git status` | **100.4** | 219.4 | **2.2x faster** |
| shell script, 160 commands | **316.7** | 647.9 | **2.0x faster** |
| python, CPU work | **4130.1** | 4466.3 | **1.08x faster** |
| `gcc -O2`, one C file (isolated) | **67** | 71-73 | **faster** (81.2 vs 79.2 in harness) |
| `rg`, search code | 88.4 | 88.3 | same |
| `node` start | 58.2 | 55.8 | same |
| `ffmpeg`, 5 s video | 826.9 | 810.3 | same |
| `npm ci`, warm cache | 1518.2 | 1543.6 | same |
| `bash` start | 3.8 | **3.1** | 1.2x slower, down from 10 ms |
| `gcc --version` | 3.7 | **2.9** | 1.3x slower, down from 11 ms |
| `python` start | 38.9 | **25.2** | 1.5x slower, venv wrapper |
| Whole C project (Lua, 35 files, `make -j4`) | 3343 | **3106 to 3167** | about 6 to 8% slower |

## Chaos tested

| Failure injected | Expected | Observed on live CPX32 |
| --- | --- | --- |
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

Chaos testing also caught and fixed two real bugs live on Release 35: empty-`PATH` `vps-*` sibling lookups under `systemd-run`/`env -i`, and `.bun/install/cache` backup exclusion.

## Fleet

Every server keeps its own schedule. Give each server a distinct `slot` from 1 to 6 to offset backup, update, compaction, Nix GC, and optimisation by `(slot - 1)` hours, list its siblings in `peers`, and keep the read-only health daemon on tailnet-only `:9108`. `senormcp` `fleet_status` queries peers directly and returns load-balancing recommendations and drain state.

```toml
[fleet]
slot = 1                 # vps-2: 2, vps-3: 3
peers = ["vps-2", "vps-3"]
health_port = 9108
# 0 keeps default schedules; slot 1-6 offsets by (slot - 1) hours
```

## Architecture

| File | Role |
| --- | --- |
| `flake.nix`, `server.toml` | Pins every input and declares typed per-server choices. |
| `os/agent-root.nix` | Isolated agent root with `/usr`, `/opt`, `/srv`, `/var/www`, and service files. |
| `os/agent/apt.sh` | Verified `apt` backed by Ubuntu package tables. |
| `os/pkgs/` | Newer or faster pinned tools, wrappers, and patches. |
| `os/screens.nix` | Per-session virtual screens and browser. |
| `os/care.nix` | Signed updates, trial boots, rollback, backup, and health. |
| `host/` | Installer, release, pack, publish, join, and restore scripts. |
| `os/test.nix` and `tests/` | Container checks via `nix flake check` and longer live-server tests. |

## Known limits

- An agent that runs through a live update keeps the `/etc` it started with until its session restarts. The clean-up keeps those files.
- `apt` never compiles. If Nix has no ready copy, it takes Ubuntu's file, checks its hash and unpacks it for the agent. Install scripts inside a `.deb` do not run.
- Kernel modules and drivers cannot be installed by an agent.

## More

[Comparison](docs/comparison.md) | [Server test](docs/server-test.md) | [Tool choices](docs/tools.md) | [Nix way](docs/nix-way.md) | [Status](docs/status.md) | [Contributing](CONTRIBUTING.md)

## Support

If this saved you an afternoon, you can
[sponsor me on GitHub](https://github.com/sponsors/thisisgm) or
[buy me a coffee](https://buymeacoffee.com/thisisgm).

## Licence

MIT, see [LICENSE](LICENSE).

- `os/screens.nix` adapts per-session browser screens from t3OS (MIT), pinned and patched by `os/pkgs/screens-patch.py`.
- NixOS snowflake mark from `NixOS/nixos-artwork`.
- SeñorVPS is an independent open-source project built to run official T3 Code and is not affiliated with, endorsed by, or maintained by T3 Tools, Inc.
