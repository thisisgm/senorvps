# Is it built the Nix way?

Checked on 2026-12-28 against the Nixmap lessons (configuring, packaging, flakes, updates, storage), nix.dev's best practices,
the chapters of the system manual about updates, switching, start-up, users, clean-up and storage, and the source of the official modules in our version.

## Changed

| Before | Now | What a user gains |
| --- | --- | --- |
| The updater compared kernel files only | It also asks the system's own pre-switch check | **Bug.** Some parts may not be replaced while running. Such an update would have failed, been taken back and skipped. Now it waits for a restart |
| `server.toml` was read outside the flake, only names of sections were checked | It is an input of the flake, and every setting has a type (`options.nix`) | A wrong name or value stops with a clear message, before anything is built. Pinned inputs make system builds repeatable |
| Own backup script and timer | The official restic module | Cloud keys and passwords go in a private file. Before, a password in the address could be read by agents. A failed backup is written to the history |
| Own clean-up command | Official clean-up and deduplication timers | Less of our own code |
| Own start-up scripts made the folders | Declared with systemd's tmpfiles | One list, applied at each start and update |
| `sh` was dash for the whole server | Bash for the server, dash only for agents | Parts of Nix expect Bash behind `/bin/sh`. The new test found it |
| ShellCheck switched off in our scripts | ShellCheck rejects detected warnings | |
| Newer programs defined inside a module | An overlay, `pkgs.vps`, one file per package, official version check | They can be built and tested one by one: `nix build .#kache` |
| Boot entries read the system's files directly | They read `boot.json`, Nix's description for boot programs | Follows Nix when files move. If one value is missing, the old menu stays |
| Two names for one address in `[hosts]`: one got lost | Both work | Bug |
| Plain direnv | direnv with nix-direnv | A project's Nix shell is ready at once, and clean-up keeps it |
| No automatic test | `nix flake check` starts the system and tests settings, rights, tools, backup and restore in 16 s | `release.sh` stages a release only after the checks pass |
| | `fsync-store-paths` | Installed programs survive a sudden power loss. Costs 1 to 2.5 s per 14,000 files |
| Own list of drivers | The official profile for virtual machines | |
| Own format | `nix fmt`, the official one | |

## Left as it is, and why

- **Own updater instead of `system.autoUpgrade`.** The official one has no signed release file, no trial start and no way back by itself.
- **Own boot entries.** They sit beside the old system's boot program, so a failed first start goes back to Ubuntu or Debian. The official ones replace it.
- **One start-up script stays:** it shows running agents the new `/etc`. It must run before their services reload, and nothing declared runs at that moment.
- **One small activation line creates `/usr/bin`:** systemd 262 refuses to start if `/usr` is empty on a fresh `tmpfs` `/`, before `systemd-tmpfiles-setup.service` runs. It points `/usr/bin` at the current system, and tmpfiles owns the rest.
- **Newest programs are the makers' own files,** not built from source. Pinned by checksum and tested, days to weeks earlier.
- **An agent's own world is not declared:** npm, uv, apt and T3's updater write to its home as on any Linux. That is the goal, and backup covers it.
