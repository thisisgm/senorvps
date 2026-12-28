# Status, 2026-12-28

## What it must be
One command turns a rented Ubuntu or Debian server into a declared Nix system that runs T3 Code: secured, reachable over Tailscale, updated and
backed up every day, and able to go back by itself. An agent on it notices none of that. It sees an ordinary Linux machine where `apt`, `sudo`,
T3's own updater and every usual tool simply work.

## Proven on a rented server
Release 20: install, trial start, way back, updates with and without a restart, backup, restore into an empty folder, security 21 of 21,
97 agent tasks, containers 21 of 21, real T3 chats, T3's updater for five providers. See `server-test.md`, `comparison.md`, `tools.md`.

Releases 22 to 35 were then live-proven on the Hetzner CPX32 test server:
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
  Antigravity/Codex/Claude/T3 storage retention and disk watermark guard, Codex `allow_login_shell=false`, Git `checkout.workers=0`, Podman
  `metacopy=on`, compiled C `cc-front` and `exec-shim`, `glibc` `gconv-modules.cache` for agent `bash`/`sed`/`grep`/`awk`, and batched `.deb`
  extraction.
- Release 28: live-switched from Release 27 without restart, `user@1000` PID unchanged (`760 -> 760`), `vps-health` healthy, 0 failed units.
- Release 29 (Wave 4): automated daily publisher pipeline (`host/newest.sh`, unified `os/pkgs/newest.json` for 18 tools, shared POSIX-locked
  immutable `host/publish.sh` with atomic `latest` pointer, `host/daily-release.sh`, SHA-pinned `daily-update.yml` and `release.yml`) and
  `senormcp` (MCP `2026-07-28` `server/discover` plus `io.modelcontextprotocol/skills`, legacy `2025-11-25`, and read-only tools) wired across
  T3 Code, Claude, Codex, OpenCode, and universal on-disk skills. Live-switched 28 to 29 with `user@1000` uninterrupted; a second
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

## Performance and batteries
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
- 3-agent head-to-head of SenorVPS Release 32 against t3OS 0.0.8: -60% shell calls, -46% estimated tokens, and 0 against 10 exploratory env
  probes (full table in `comparison.md`).
- Release 35 chaos battery: 10 of 10 failure modes recovered as expected, including live `break=ssh` rollback, real `break=boot` GRUB fallback,
  and kernel cgroup v2 OOM and failed-unit alerts to active `senormcp` sessions (table in `README.md`).

## Next, in this order
Done: automated daily publisher pipeline, `senormcp` and universal on-disk skills across coding-agent harnesses, one-command installer polish,
and the full-restore path plus ARM64 support (Releases 29 to 32, see `server-test.md` and `comparison.md`).
Remaining optional items:
1. Live fresh-hardware ARM64 boot and install test when an ARM64 test box is provisioned.
2. Optional public release tag and channel publication on GM's word.

## Not better than t3OS yet
Bash start (3.8 ms against 3.1 ms), `gcc --version` (3.7 ms against 2.9 ms), `python start` (38.9 ms against 25.2 ms, venv wrapper), and
`node, CPU work` (3044.1 ms against 2749.5 ms, 1.1x slower). C compiling is faster on one small isolated file (67 ms against 71-73 ms) but
about 6 to 8% slower on the whole Lua project (3343 ms against 3106-3167 ms). See `comparison.md`.
