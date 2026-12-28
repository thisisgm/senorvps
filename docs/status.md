# Status, 2026-12-28

## What SeñorVPS does

One command turns a supported Ubuntu or Debian VPS into a NixOS host for T3 Code. SSH and T3 Code's HTTPS service run over Tailscale. The host handles memory and disk maintenance, with signed updates and encrypted backups when configured. Agents use familiar Linux tools inside their own filesystem.

The public signed channel for x86_64 and ARM64 is live at `https://releases.thisisgm.com` and enabled by default for fresh direct installs through `install.sh`.

## Proven on a rented server

Release 20: install, trial start, way back, updates with and without a restart, backup, restore into an empty folder, security 21 of 21,
97 agent tasks, containers 21 of 21, real T3 chats, T3's updater for five tools. See the [server tests](server-test.md), [comparison](comparison.md), and [tool choices](tools.md).

Releases 22 to 36 were tested on the same Hetzner CPX32.

- Release 22: trial-booted and auto-confirmed in 26 s; boot menu generated from `boot.json`; tmpfiles directories created cleanly after a cold reboot;
  `direnv` and `nix-direnv` working; bad `server.toml` refused; backup failure report verified.
- Release 23: live-switched without restart; `vps-backup` succeeded with SQLite `db-copy` snapshots; sandbox restore verified (settings, server
  identity, T3 databases, package links); `nix-gc` and `nix-optimise` reclaimed about 8 GB cleanly.
- Release 24 (`break=ssh`): rolled back automatically (`version 24 failed (missing: ssh): went back to 23`) and recorded in `skipped`.
- Release 25 (`kernel=6_18`, `urgent=false`): deferred cleanly (`version 25 needs restart: waiting for weekly restart`).
- Release 26 (`tuned_gcc=true`): live-switched without restart with the `user@1000` T3 Code PID uninterrupted; wired `vps.release.tuned_gcc`,
  T3 `storageCleanup` and `deleteOldToolCalls` one-time defaults, weekly idle-gated `vps-t3-maintain`, 24/7 idle-gated updates with `vps-drain`
  retry and FD-locked reboot guard, disk-safe SQLite/PostgreSQL/MariaDB/Redis backups, and `agent-rust-update`.
- Release 27 (Wave 3 portable performance, disk retention, security): trial-booted and auto-confirmed in 27 s (0 failed units, 0 systemd ordering
  cycles). Verified live: native `boot.zswap` (`zstd`, `max_pool_percent=25`, `shrinker_enabled=Y`), dynamic 4 GiB `/persist/swapfile` via
  `vps-swap`, 64 KiB mTHP `[always]` with 2 MiB `madvise`, byte-capped dirty writeback (`64M`/`256M`), `vm.page-cluster=0`,
  `vm.vfs_cache_pressure=50`, `tcp_wmem` 16 MiB and Linux 7.4 `tcp_rmem` 32 MiB, `rp_filter=2` with kernel security sysctls, `fstrim` on
  `/persist`, `noatime` normalization in `vps-boot` and `install.sh`, hierarchical `MemoryLow=512M` with `systemd-oomd`,
  agent and T3 storage retention and disk watermark guard, `allow_login_shell=false` for the agent client, Git `checkout.workers=0`, Podman
  `metacopy=on`, compiled C `cc-front` and `exec-shim`, `glibc` `gconv-modules.cache` for agent `bash`/`sed`/`grep`/`awk`, and batched `.deb`
  extraction.
- Release 28: live-switched from Release 27 without restart, `user@1000` PID unchanged (`760 -> 760`), `vps-health` healthy, 0 failed units.
- Release 29 (Wave 4): automated daily publisher pipeline (`host/newest.sh`, unified `os/pkgs/newest.json` for 18 tools, shared POSIX-locked
  immutable `host/publish.sh` with atomic `latest` pointer, `host/daily-release.sh`, SHA-pinned `daily-update.yml` and `release.yml`) and
  `senormcp` (MCP `2026-07-28` `server/discover` plus `io.modelcontextprotocol/skills`, legacy `2025-11-25`, and read-only tools) wired across
  T3 Code, other supported clients, and on-disk skills. Live-switched 28 to 29 with `user@1000` uninterrupted. A second
  `daily-release.sh` run skipped idempotently.
- Release 30 (Wave 5): compact `senormcp` handshake `instructions` advertising preinstalled tools and MCP boundaries; one-command installer
  polish (`host/install.sh` plus `host/pack.sh` deriving `ARCH` from `$sys/system`, verified `restore.sh`, and single-user rebuild on custom or
  restored `server.toml`), in-system `vps-join` (`tailscale serve` HTTPS T3), `vps-finish`, `vps-ack-backup-key`, `vps-check-notices` plus
  admin-only login notices, and `vps-status`; full `aarch64-linux` (ARM64) flake, 17 binary tool pins plus Git source, ARM64 Node, and ARM64
  `apt.sh`, `first-use.sh`, `vps-update`, and `ttyAMA0` support. Live-switched 29 to 30 without restart; `host/pack.sh 30` verified.
- Release 31 (Wave 6): `[fleet]` declarative options (`slot` 0 to 6, validated `peers`, `health_port` 1024 to 65535), staggered default
  backup, update, compaction, GC, and optimise schedules, hardened tailnet-only read-only `vps-fleet-health` daemon (`senormcp --serve-health`,
  pre-parse loopback plus tailnet allowlist, concurrency cap, 2 s request deadline, bind-conflict retry), `senormcp` `fleet_status` tool
  (direct HTTP, no redirects or proxies, monotonic deadline, strict payload sanitization, live WAL `orchestration_v2_projection_runs` count,
  local interface, loopback, and `.ts.net` self-dedup), and builder parity (`cargo-nextest`, `sccache`, `btop`). Live-switched 30 to 31
  without restart.
- Release 32 (`9ddbdeb9`): trimmed the `agent-browser` handshake prompt from `skills get core` to a compact 1-line CLI summary, saving 3,100
  to 5,000 tokens per browser session; live-switched 31 to 32 without restart.
- Releases 33 and 34: deliberate chaos rollback tests, `break=ssh` live rollback and `break=boot` real GRUB rollback, both auto-recovered
  and recorded in `skipped`.
- Release 35: `vps-*` self-contained empty-`PATH` wrappers, `.bun/install/cache` restic exclude, atomic `/persist/vps/incidents.jsonl` ring
  buffer, and live kernel cgroup v2 `oom_kill`, failed user unit, and low-disk incident notifications over both legacy `2025-11-25` push and
  handshake-less `2026-07-28` per-request `logLevel`; live-switched 32 -> 35 without restart and proven end-to-end with real kernel OOM and
  failed-unit notifications.
- Release 36: an [interactive one-line installer](install.md), optional update channel and backup configuration on day one, [secretspec 0.22.0](secrets.md), and static musl builds of `cc-front` and `exec-shim`. The live 35 to 36 switch preserved the T3 user service PID and finished healthy with zero failed units. The live checks verified the static binaries and ran the secrets workflow end to end.

## Performance and test results

Release 36 vs t3OS 0.0.8, median milliseconds over three interleaved rounds:

- Text and file tools were faster: `diff` 15.4 vs 470.2 (30.5x), `wc` 7.9 vs 194.1 (24.6x), `sort` 45.2 vs 351.0 (7.8x), `jq` 324.6 vs 832.1 (2.6x), and `fd` 13.0 vs 33.1 (2.5x).
- `git status` took 94.2 vs 223.3 ms, a 160-command shell script took 329.6 vs 678.2 ms, and Node startup took 44.8 vs 62.1 ms.
- Static shims brought `gcc --version` down from 3.7 to 2.9 ms (t3OS 2.7) and Python startup from 38.9 to 26.0 ms (t3OS 25.9). See the [full Release 36 table](comparison.md#release-36-vs-t3os-008-3-round-interleaved-medians).

Release 27 live benchmarks on the Hetzner CPX32 test server:
- One small C file: 67 ms median, min 57 ms (30-run mean 66.7 ms, min 53.9 ms), faster than t3OS (71 to 73 ms).
- Whole C project (Lua, 35 files): 3343 ms median, min 3122 ms, down 17% from usual Nix 4041 ms, about 6 to 8% slower than t3OS (3106 to 3167 ms), with fastest runs at 3122 ms.
- Agent shell and text tools: `bash` 4.2 ms mean, `sed` 2.5 ms, `grep` 2.9 ms, `awk` 2.7 ms, Python 23.4 ms (matching t3OS 24 ms), Node 43.0 ms
  (faster than t3OS 54 ms). `strace` confirmed `gconv-modules.cache` with 0 opens of `gconv-modules-extra.conf`.
- Full server battery: security 21 of 21 (16 blocked, 5 works); containers 21 of 21 (20 start plus restart/session persistence check); agent tasks
  `k-a` to `k-d` 72 of 72 (0 failures); APT `t-a`, `t-c`, `t-d` 15 of 15, `t-b` 2 of 4 only from a leftover test table/database in a prior run;
  chosen fast tools 16 of 16 (Blood `jq`/`sort`/`wc`/`diff`/`fd`, `sd`, `ast-grep`, `delta`, `just`, `tokei`, `pigz`, `vips`, `kache`, `mold`,
  `lazygit`, `docker-compose`, `agent-browser`); `vps-t3-maintain` and `vps-backup` passed cleanly.
- Public GitHub Actions CI (`shellcheck`, `nix fmt -- --ci`, `nix flake check`) passing on `main`.

Release 31 and Release 32 full battery proof on the Hetzner CPX32 test server:
- Security 21 of 21, containers 23 of 23, agent tasks `k-a` to `k-d` 78 of 78 (0 failures), and 43 of 43 preinstalled tools including
  `cargo-nextest 0.9.151`, `sccache 0.19.0`, `btop 1.4.8`, and Blood `bjq 0.1.2`.
- 4-layer browser proof: `agent-browser`, headless Chrome, Playwright, and `agent-screen-mcp`; 0 MCP tool overlaps across `senormcp`,
  `desktop`, and `t3-code`.
- `vps-t3-maintain`, `restic-backups-server`, `vps-fleet-health`, and `tests/host/download.sh` 5 of 5 passed cleanly.
- 3-agent head-to-head of SeñorVPS Release 32 against t3OS 0.0.8: -60% shell calls, -46% estimated tokens, and 0 against 10 exploratory env
  probes. See the [agent benchmark](comparison.md#agent-token-and-tool-call-efficiency-release-32-2026-12-28).
- Release 35 chaos battery: 10 of 10 failure modes recovered as expected, including live `break=ssh` rollback, real `break=boot` GRUB fallback,
  and kernel cgroup v2 OOM and failed-unit alerts to active `senormcp` sessions. See the [chaos tests](chaos.md).

## Still to do

- Run a fresh install and boot on live ARM64 hardware. The flake and installer support ARM64.

## Not better than t3OS yet

In Release 36, Bash startup took 4.3 vs 3.4 ms, warm `npm ci` took 1609 vs 1451 ms, and Node CPU work took 3039 vs 2668 ms (Node 24 vs 26). In the earlier tuned GCC test, the whole Lua C project took 3343 ms against 3106 to 3167 ms on t3OS, about 6 to 8% slower. See the [comparison](comparison.md).
