# Status, 2026-12-28

## What it must be
One command turns a rented Ubuntu or Debian server into a declared Nix system that runs T3 Code: secured, reachable over Tailscale, updated and
backed up every day, and able to go back by itself. An agent on it notices none of that. It sees an ordinary Linux machine where `apt`, `sudo`,
T3's own updater and every usual tool simply work.

## Proven on a rented server
Release 20: install, trial start, way back, updates with and without a restart, backup, restore into an empty folder, security 21 of 21,
97 agent tasks, containers 21 of 21, real T3 chats, T3's updater for five providers. See `server-test.md`, `comparison.md`, `tools.md`.

Releases 22 to 28 were then live-proven on the Hetzner CPX32 test server:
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

## Next, in this order
1. Automated daily publisher pipeline: `nix flake update`, 18 upstream tools, `nix flake check` gate, signed channel publish.
2. `senormcp` (MCP Skills extension and read-only server tools) and universal on-disk skills across all coding-agent harnesses.
3. One-command installer polish: confirm, join Tailscale, remove old system, open T3 on tailnet, warn before Tailscale key expiry, off-box backup key
   acknowledgement.
4. Full restore on a fresh server and ARM64 support.

## Not better than t3OS yet
Bash start (4.2 ms against 3 ms) and `npm ci` slightly. C compiling is faster on one small file but about 6 to 8% slower on the whole Lua
project (see `comparison.md`).
