# Test on a rented server, 2026-12-27

Hetzner CPX32 (4 CPUs, 8 GB, 160 GB, UEFI), Ubuntu 26.04 at the start. Scripts: `tests/server/`, results: `tests/results/server/`.
The releases were served from the server's own disk, and `bench.nix` left SSH open to the internet (keys only) instead of Tailscale.

| Part | Result |
|---|---|
| Build of the whole system | 8 minutes, 4.9 GB, download 1.5 GB |
| Install | 34 s, then up in 11 s |
| Nobody confirms | back on Ubuntu by itself after the 3 minutes that were set |
| Confirm, remove Ubuntu | works |
| Update without restart | 18 s, the agent's session stays |
| Update that breaks SSH | taken back by itself |
| Update with a new kernel | restarts, checks itself, stays |
| Update that cannot start | previous version is back after 47 s |
| Agent tasks | 77 of 77 (cron needed a longer wait in the test) |
| apt | 19 of 19, and 25 of 25 random packages |
| Security | 21 of 21, and no trap of the agent ran as root |
| Two agents at once | own screens, own browsers, right input |
| Nightly job | T3 0.1.17 to 0.1.18, backup, clean-up |
| Backup | first 76 s, second under 1 MB |
| Restore into an empty folder | 7.6 GB in 42 s, databases whole |

## Found here and fixed
- Screens never started: Nix's Xvnc stops at the `-rendernode` option that t3OS adds when it sees a graphics card. Containers have none.
- Restore stopped halfway at a database whose folder backups skip.
- Restore left a second copy of all data on the disk.
- After a restore, the agent's programs came back but their services did not start.
- `nginx` had no welcome page on port 80.
- The packing script needed `sed`, and did not stop when a value was missing.

## Known
- Changes to the agent's own services arrive at the next restart, because an update never restarts a running agent.
- cron starts a new job up to a minute later than on Ubuntu.

## Second round, releases 10 to 14
| Part | Result |
|---|---|
| Real T3 chat, OpenCode with a free model | works |
| Update in the middle of a command of that chat | command finishes, and the agent sees the new release at once |
| Same chat after a restart of T3, the nightly job and a restart of the server | still knows the word from the first message |
| Server restart | back after 28 s |
| Update without restart | 11 s |
| Security on release 12 | 21 of 21, and no planted mount helper ran as root |
| Tools found from bash, sh, zsh, Python, Node and a service | the same everywhere |
| Real agent, six jobs without hints | 6 of 6, 9 to 14 s each |
| Real Claude and Codex accounts, four jobs each through T3 | all 8 done, files checked. Claude made no failed call. Codex used T3's own browser |
| Update to release 14 in the middle of a command in both chats, then a restart of T3 | both finished, both still know the first message, their web servers stayed up |

Tasks and apt were repeated in the used home folder. Everything that failed there had met leftovers of the first run
(existing folders and databases, nginx on port 80, a global Python 3.13 from mise). The tasks passed in clean folders. The two database
tests were not repeated clean.

Found and fixed:
- After an update without restart, agents kept the old `/etc` until the next restart: settings, notes for agents, certificates.
- Programs from bun, go, pnpm, cargo and OpenCode's installer were installed but not found. In zsh, five more were missing.
- Every start of Bash ran `id`, and every small command loaded OpenSSL.
- First use of Rust failed when another agent was installing it, and printed 60 lines.

## Tailscale, releases 14 and 15
| Part | Result |
|---|---|
| SSH as admin and as agent over Tailscale | works |
| Closing public SSH with a live update | closed at once, checked with new connections |
| Server restart with public SSH closed | Tailscale, T3 and both chats come back |
| T3 over Tailscale, after `t3 up --lan` as the agent | page loads, its data needs a pairing code |
| Agent screens over Tailscale | reachable, password needed |
| T3, screens and agents' web servers on the public address | no answer |

## Release 16: providers updated by T3 itself
T3's own automatic updater, not a command typed by hand. T3 waits one day after each release; the test moved that day forward.

| Provider | Old | After T3's update | Runs afterwards |
|---|---|---|---|
| Claude | 2.1.350 | 2.1.352 | real T3 chat goes on, remembers its word |
| Codex | 0.179.0 | 0.180.0 | real T3 chat goes on |
| OpenCode | 2.6.5 | 2.6.7 | real T3 chat goes on |
| Pi | 1.11.0 | 1.12.0 | starts, asks for sign-in |
| Copilot | 1.0.127 | 1.0.129 | starts, asks for sign-in |
| fx 0.0.21, Muse 1.5.5, Antigravity 1.6.4 | newest | no older version to be had, so T3's update of them is not proven | start, ask for sign-in |
| Kiro 3.14.0 | newest | T3 has no update for it, it updates itself | starts, asks for sign-in |

Pi and Copilot installed below a mise Node: T3 offers no update there. In the default place it does.
The automatic updater is on from release 16. A person who switches it off keeps it off.

- Ubuntu's kernel files in `/boot` (55 MB) are removed by `finish.sh`; only the GRUB boot loader Ubuntu installed stays. Restart without them: healthy.
- `finish.sh` refused to run after a restart, because its proof of the confirmation lived in memory. Fixed.
- `muse` and `pi` without the agents installed fetched Ubuntu packages of the same name. Fixed.
- Security 21 of 21. Tasks: 88 passed at once, 9 failed only in folders and databases left by earlier runs or on port 80 held by our nginx test;
  all 9 pass when clean.
- `secure.sh` as root really restarts the server (one of its checks tries to). It now refuses to run as root.

## For whoever sets up a server
- An approval link of Tailscale dies when the join step or the server restarts. Then a new link is needed.
- A normal Tailscale key ends after 180 days. With public SSH closed, that locks the owner out. Switch key expiry off for the server
  in Tailscale's admin page, or join with a tag. The installer should say so, and `vps-health` should warn in time.

## Not tested
Pairing a real device with T3 over Tailscale, a restore on a fresh server from start to end, ARM.
Confirming and removing the old system are still separate manual steps.

## Releases 17 to 19

- **Bug found and fixed:** a container lost its network, and one with an open port stopped, when the chat or command that started it ended.
  Podman without root starts its network helper inside the caller. Now `podman` and `docker` hand their work to Podman's own service.
  21 of 21 checks in `tests/containers.sh` pass: start in one session, check from another. A container started by a real chat kept its
  network and port after the chat's turn and after a restart of T3.
- Two wrong tries on the way. As a variable for everything (17), it also reached Podman's service, which stopped working after the live update.
  With an exception for that service (18), health checks of containers still failed. In the commands themselves (19), both work.
- The Podman socket was enabled through a link to one fixed Podman version. It is now declared, so it survives a Podman update and cleanup.
- All three updates went in without a restart.

