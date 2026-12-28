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
    <img src="docs/images/stack-light.svg" width="193" height="24" alt="Built on NixOS for T3 Code">
  </picture>
</p>
<p align="center"><a href="#install">Install</a> | <a href="#architecture">Architecture</a> | <a href="#benchmarks">Benchmarks</a> | <a href="#multi-server-fleet">Fleet</a> | <a href="#more">Docs</a> | <a href="AGENTS.md">AGENTS.md</a></p>

## Install

You need a Tailscale account (the free tier works) and the Tailscale client on your computer or phone. Use a fresh Ubuntu or Debian VPS (`x86_64` or ARM64) with at least 10 GB free on a plain ext4 root disk and a [supported GRUB layout](docs/install.md#before-you-start). We recommend 2 GB RAM or more and tested on 8 GB.

```bash
curl -fsSL https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh | sudo bash
```

On minimal Debian as `root`, run `apt-get update && apt-get install -y curl`, then use `| bash` in the command above.

The wizard asks for a server name, admin SSH keys, and confirmation. Advanced settings such as the time zone are optional. For `agents.t3_first`, `""` installs the latest T3 Code release and a version pins the first install.

1. Check that the server has joined your tailnet, reboot, and connect with `ssh admin@<tailscale-ip>`.
2. Run `sudo vps-confirm` before the trial expires. It also sets up HTTPS for T3 Code when Tailscale is already connected. If the trial rolls back, rerun the installer on the old OS and accept the retry prompt if it finds a staged install. Answer `n` to start over. To keep other settings, edit `/nixos/vps/server.toml` and rerun the installer.
3. If prompted, enable HTTPS and MagicDNS, then run `sudo vps-join`. Check `sudo vps-status` and, once T3 Code is ready, run `sudo -u agent -H /home/agent/.local/bin/t3 pair` to pair a browser or app.
4. Disable the server's Tailscale key expiry on the [Machines page](https://login.tailscale.com/admin/machines).

- **Tailscale-only access.** SSH and T3 Code HTTPS stay on the tailnet, and agents run without root by default.
- **Automatic memory and disk management.** `zswap`, a dynamic swapfile, `systemd-oomd` with `MemoryLow=512M` for T3 Code, Nix GC, T3 SQLite compaction, and cache and log cleanup.
- **Ordinary Linux for agents.** Isolated `/usr`, `/opt`, `/srv`, and `/var/www`, Ubuntu-table `apt`, rootless Podman, headless Chrome, Playwright, and virtual screens.
- **Faster CLI tools.** Blood `diff` (30.5x), `wc` (24.6x), `sort` (7.8x), `jq` (2.6x), and `fd` (2.5x) in tests, plus static `cc-front` and optional PGO GCC.
- **Fewer tokens and live crash alerts.** In tests, `senormcp` cut shell calls by 60% and estimated tokens by 46%, with 0 environment probes. It flags OOM kills, failed units, low disk, and rollbacks.
- **Secrets stay out of Git.** `secretspec 0.22.0` works with T3 Code's masked `request_secret` flow.
- **Automatic recovery.** Signed daily live updates preserve active T3 runs, bad SSH switches and boots roll back, restic backups run nightly when configured, and fleet health helps place new work.

## Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/architecture-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/architecture-light.svg">
  <img src="docs/images/architecture-light.svg" alt="SeñorVPS architecture from install and boot to the agent environment and host maintenance">
</picture>

See the [install guide](docs/install.md) and [NixOS design notes](docs/nix-way.md).

## Benchmarks

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/benchmarks-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/benchmarks-light.svg">
  <img src="docs/images/benchmarks-light.svg" alt="Release 36 benchmark results against t3OS 0.0.8">
</picture>

Release 36 leads in text tools, Git, and Node startup, ties in Python startup, GCC, and `rg`, and trails t3OS in Bash startup, warm `npm ci`, and Node CPU work. See the [comparison](docs/comparison.md#release-36-vs-t3os-008-3-round-interleaved-medians) and [tool choices](docs/tools.md).

## Tested failure modes

All 10 live tests recovered as expected, including corrupt signatures, bad `server.toml`, a broken SSH update, and a broken initrd that fell back through GRUB in about 60 seconds. The [chaos tests](docs/chaos.md) also covered a `:9108` port conflict, encrypted backup and restore, and a job killed for running out of memory in 90 ms, with live MCP alerts.

## Multi-server fleet

Give each server a slot from 1 to 6 to stagger maintenance and list its peers in `fleet.peers`. Use `fleet_status` to pick a server for new work. See the [fleet guide](docs/fleet.md).

```toml
[fleet]
slot = 1
health_port = 9108
# Use slots 2 and 3 on the peers, up to slot 6.
```

## Setting up with an agent

Want your own coding agent to set up or manage SeñorVPS for you? Point it at [AGENTS.md](AGENTS.md).

## More

[Install](docs/install.md) | [Benchmarks](docs/comparison.md) | [Chaos tests](docs/chaos.md) | [Fleet](docs/fleet.md) | [Secrets](docs/secrets.md) | [Status](docs/status.md) | [Contributing](CONTRIBUTING.md)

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
