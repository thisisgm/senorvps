# Status, 2026-12-28

## What it must be
One command turns a rented Ubuntu or Debian server into a declared Nix system that runs T3 Code: secured, reachable over Tailscale, updated and
backed up every day, and able to go back by itself. An agent on it notices none of that. It sees an ordinary Linux machine where `apt`, `sudo`,
T3's own updater and every usual tool simply work.

## Proven on a rented server
Release 20: install, trial start, way back, updates with and without a restart, backup, restore into an empty folder, security 21 of 21,
97 agent tasks, containers 21 of 21, real T3 chats, T3's updater for five providers. See `server-test.md`, `comparison.md`, `tools.md`.

## Written, builds and passes `nix flake check`, not yet installed on a server
The move to Nix's own ways in `nix-way.md`. `release.sh` with the checks as a gate has not run yet. `apt-tables/*.sh` were rewritten and not run.

## Next, in this order
1. Release 21 with the new structure. The updater inside release 20 cannot build it, because it calls a function of the flake that is gone:
   build the new system and use its own `vps-update`. It needs a restart.
2. On that release: boot menu made from `boot.json`, folders from tmpfiles after a restart, a refused live switch waits for a restart, a broken
   release goes back, backup with its report and its failure report, restore, clean-up and deduplication, nix-direnv, a wrong `server.toml` is refused.
3. The tuned C compiler (`pkgs.vps.gcc`) is built and measured, but not yet wired into `os/agents.nix`, and measuring it again with
   release 21 remains to be done. The shipped GCC is about 29% slower than t3OS on Lua (4041 ms vs 3137 ms). The tuned GCC recovers
   about 10 to 20% on Lua, narrowing the gap to about 7 to 12%, and about 5% on one small file, where t3OS stays about 25 ms faster
   per call.
4. Repeat security, tasks, chats, containers and the comparison with t3OS, this time with the same Node version on both sides.
5. The installer as one command: confirm, join Tailscale, remove the old system, open T3 on the private network, warn before a Tailscale key ends.
6. Full restore on a fresh server. ARM.

## Not better than t3OS yet
C compiling with the shipped GCC (about 29% slower on Lua, see 3; the tuned GCC narrows the gap to about 7 to 12% but is not
wired in yet), start of Bash and `gcc --version` by a few milliseconds, `npm ci` slightly.
