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

```bash
curl -fsSL https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh | sudo bash
```

Turn a fresh Ubuntu or Debian VPS from any provider (`x86_64` or `arm64`) into a NixOS host for T3 Code. The script asks for your server name, SSH keys, and optional backup or fleet settings, closes public service ports after setup (SSH and HTTPS over Tailscale only), and takes care of memory, disk, and any updates and backups you enable.

- **One interactive command.** Works on fresh Ubuntu or Debian on Hetzner, DigitalOcean, Vultr, Linode, AWS, or bare metal, with a [supported disk layout](docs/install.md#before-you-start).
- **Tailscale-only access.** SSH and T3 Code HTTPS stay on the tailnet (`sudo vps-join`), and agents run without root by default.
- **Automatic memory and disk management.** `zswap`, a dynamic swapfile, `systemd-oomd` with `MemoryLow=512M` for T3 Code, Nix GC, T3 SQLite compaction, and cache and log cleanup.
- **Ordinary Linux for agents.** Isolated `/usr`, `/opt`, `/srv`, and `/var/www`, Ubuntu-table `apt`, rootless Podman, headless Chrome, Playwright, and virtual screens.
- **Faster CLI tools.** Blood `diff` (30.5x), `wc` (24.6x), `sort` (7.8x), `jq` (2.6x), and `fd` (2.5x) in tests, plus static `cc-front` and optional PGO GCC.
- **Fewer tokens and live crash alerts.** In tests, `senormcp` cut shell calls by 60% and estimated tokens by 46%, with 0 environment probes. It flags OOM kills, failed units, low disk, and rollbacks.
- **Secrets stay out of git and model context.** `secretspec 0.22.0` works with T3 Code's masked `request_secret` flow.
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

Give each host a slot from 1 to 6 to stagger maintenance, then use `fleet_status` to pick a host for new work. See the [fleet guide](docs/fleet.md).

```toml
[fleet]
slot = 1
peers = ["vps-2", "vps-3"]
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
