<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/hero-light.svg">
    <img src="docs/images/hero-light.svg" width="354" height="52" alt="S3ÑORVPS">
  </picture>
</p>
<p align="center"><strong>Infrastructure that is not senior, but speaks Spanish. Built on NixOS.</strong></p>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/stack-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/stack-light.svg">
    <img src="docs/images/stack-light.svg" width="195" height="24" alt="Built on NixOS for T3 Code">
  </picture>
</p>
<p align="center"><a href="#install">Install</a> | <a href="#architecture">Architecture</a> | <a href="#benchmarks">Benchmarks</a> | <a href="#multi-server-fleet">Fleet</a> | <a href="#more">Docs</a> | <a href="AGENTS.md">AGENTS.md</a></p>

SeñorVPS turns a fresh Ubuntu or Debian VPS from any provider with a supported disk layout into a private NixOS server for T3 Code. SSH and T3 Code HTTPS run over Tailscale only, with zero public TCP ports.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/overview-light.svg">
  <img src="docs/images/overview-light.svg" alt="SeñorVPS overview: private Tailscale access, lower agent overhead, faster CLI tools, signed updates and rollback, recovery alerts, and secrets and fleet management">
</picture>

## Install

You need a Tailscale account (the free tier works) and the Tailscale client on your computer or phone. Use a fresh Ubuntu or Debian VPS (`x86_64` or ARM64) with at least 10 GB free on a plain ext4 root disk and a [supported GRUB layout](docs/install.md#before-you-start). ARM64 uses native packages and local `.deb` files. Automatic apt installs and Chromium provisioning require `x86_64`, and a fresh ARM64 boot still needs live testing. We recommend 2 GB RAM or more and tested on 8 GB.

```bash
curl -fsSL https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh | sudo bash
```

On minimal Debian as `root`, run `apt-get update && apt-get install -y curl`, then use `| bash` in the command above.

The wizard asks for a server name, admin SSH keys, time zone, and confirmation. Fresh direct installs use the public channel at `https://releases.thisisgm.com` for fast binary installs, with signed updates checked daily. Opt out with `--channel ""` or enter `off` or `clear` at the update channel prompt in advanced options.

1. Check that the server has joined your tailnet, reboot, and connect with `ssh admin@<tailscale-ip>`.
2. Run `sudo vps-confirm` before the trial expires. It also sets up HTTPS for T3 Code when Tailscale is already connected. If the trial rolls back, rerun the installer on the old OS and accept the retry prompt if it finds a staged install. Answer `n` to start over. To keep other settings, edit `/nixos/vps/server.toml` and rerun the installer.
3. If prompted, enable HTTPS and MagicDNS, then run `sudo vps-join`. Check `sudo vps-status` and, once T3 Code is ready, run `sudo -u agent -H /home/agent/.local/bin/t3 pair` to pair a browser or app.
4. Disable the server's Tailscale key expiry on the [Machines page](https://login.tailscale.com/admin/machines).

## What you get

- **No public TCP ports.** SSH and T3 Code HTTPS work only over Tailscale. Outbound connections, including T3 Connect, stay open. Agents run without root by default.
- **Automatic memory and disk management.** `zswap`, a dynamic swapfile, `systemd-oomd` with `MemoryLow=512M` for T3 Code, Nix GC, T3 SQLite compaction, and cache and log cleanup.
- **Ordinary Linux for agents.** Isolated `/usr`, `/opt`, `/srv`, and `/var/www`, Ubuntu-table `apt`, rootless Podman, headless Chrome, Playwright, and virtual screens.
- **Faster CLI tools.** Blood `diff` (30.5x), `wc` (24.6x), `sort` (7.8x), `jq` (2.6x), and `fd` (2.5x) ran faster than t3OS 0.0.8 in tests. The system also includes static `cc-front` and optional PGO GCC.
- **Fewer shell calls and live crash alerts.** In a Release 32 test against t3OS 0.0.8, three agents used 60% fewer shell calls and about 46% fewer estimated tokens (about 40% net including MCP setup). `senormcp` flags OOM kills, failed units, low disk, and rollbacks.
- **Secrets stay out of Git.** `secretspec 0.22.0` works with T3 Code's masked `request_secret` flow.
- **Automatic recovery.** Updates defer disruptive restarts until active T3 runs finish or the deadline expires (7 days normal, 24 hours urgent). Bad SSH switches and failed boots roll back automatically. Restic backups run nightly when configured.

## Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/architecture-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/architecture-light.svg">
  <img src="docs/images/architecture-light.svg" alt="SeñorVPS architecture: Tailscale HTTPS and SSH, T3 Code and senormcp inside the agent mount namespace, and the declared NixOS host below">
</picture>

See the [install guide](docs/install.md) and [NixOS design notes](docs/nix-way.md).

## Benchmarks

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/benchmarks-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/benchmarks-light.svg">
  <img src="docs/images/benchmarks-light.svg" alt="SeñorVPS versus t3OS 0.0.8: first-try tasks in Releases 31 and 32, Release 32 agent efficiency, and Release 36 command speedups, ties, and losses">
</picture>

Release 36 leads in text tools, Git, and Node startup, ties in Python startup, GCC, and `rg`, and trails t3OS in Bash startup, warm `npm ci`, and Node CPU work. See the [comparison](docs/comparison.md#release-36-vs-t3os-008-3-round-interleaved-medians) and [tool choices](docs/tools.md).

## Tested failure modes

All 10 failure tests recovered as expected, including corrupt signatures, bad `server.toml`, a broken SSH update, and a broken initrd that fell back through GRUB in about 60 seconds. The [chaos tests](docs/chaos.md) also covered a `:9108` port conflict, encrypted backup and restore, and a job killed for running out of memory in 90 ms, with live MCP alerts.

## Multi-server fleet

Give each server a slot from 1 to 6 to stagger maintenance and list its peers in `fleet.peers`. Use `fleet_status` to pick a server for new work. See the [fleet guide](docs/fleet.md).

```toml
[fleet]
slot = 1
peers = ["vps-2", "vps-3"]
# Use slots 2 and 3 on the peers, up to slot 6.
```

## Setting up with an agent

Want your own coding agent to set up or manage SeñorVPS for you? Point it at [AGENTS.md](AGENTS.md).

## More

[Install](docs/install.md) | [Benchmarks](docs/comparison.md) | [Chaos tests](docs/chaos.md) | [Fleet](docs/fleet.md) | [Secrets](docs/secrets.md) | [Security](SECURITY.md) | [Status](docs/status.md) | [Contributing](CONTRIBUTING.md)

## Support

If this saved you an afternoon, you can
[sponsor me on GitHub](https://github.com/sponsors/thisisgm) or
[buy me a coffee](https://buymeacoffee.com/thisisgm).

[![GitHub Sponsors](https://img.shields.io/badge/GitHub%20Sponsors-thisisgm-ea4aaa?style=flat-square&logo=githubsponsors&logoColor=white)](https://github.com/sponsors/thisisgm)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-thisisgm-ffdd00?style=flat-square&logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/thisisgm)

## Licence

MIT, see [LICENSE](LICENSE).

- The [screen module](os/screens.nix) adapts per-session browser screens from t3OS (MIT).
- The NixOS snowflake comes from [NixOS artwork](https://github.com/NixOS/nixos-artwork).
- SeñorVPS is an independent project for T3 Code. T3 Tools, Inc. has no affiliation with it.
