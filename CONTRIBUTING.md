# Contributing

## Layout

- `flake.nix`, `flake.lock`: flake inputs, packages, checks, systems and the formatter, at the repository root.
- `install.sh` runs the setup wizard and handles direct or packed installs.
- `server.toml`: the few choices a person makes for one server. It is an input of the flake.
- `os/`: NixOS modules, packages, agent scripts, package tables and the container test.
- `host/`: installer, release, pack, publish and restore scripts.
- `apt-tables/`: scripts that build the Ubuntu package tables in `os/tables/`.
- `tests/`: longer tests that run against a real throwaway server.
- `docs/`: design notes, tool choices, status, comparison and server test results.

## Build

Build the server system:

```sh
nix build .#nixosConfigurations.server.config.system.build.toplevel
```

Build one package:

```sh
nix build .#kache
```

## Format

Format the whole repository:

```sh
nix fmt
```

Check formatting without changing files:

```sh
nix fmt -- --ci
```

## Test

Run the flake checks:

```sh
nix flake check
```

The `behaviour` check starts the system in a container. That needs the Nix features `auto-allocate-uids`, `cgroups` and `uid-range`. Put these lines in `nix.conf` or in `NIX_CONFIG`, as `host/release.sh` does:

```
experimental-features = nix-command flakes auto-allocate-uids cgroups
auto-allocate-uids = true
use-cgroups = true
system-features = nixos-test uid-range benchmark big-parallel
```

Run ShellCheck at warning level over the shell scripts:

```sh
shellcheck -s bash -S warning install.sh
find host tests apt-tables -name '*.sh' -exec shellcheck -S warning {} +
shellcheck -s bash -S warning os/agent/*.sh
```

**Warning:** do not run scripts in `host/` or `tests/` on a normal machine. Many of them are destructive and are meant for a throwaway test server. They write to system paths such as `/persist`, `/nixos` and `/s`, and some reboot the machine. Inspect them and use only the static checks locally.

## Release

Run these commands on the build or test server.

Export `STATE_DIR` explicitly and use the same value for `host/release.sh` and `host/publish.sh`. Export `SRC_DIR` if the source checkout lives outside the default `$STATE_DIR/src`. The build needs the private Nix cache signing key at `$STATE_DIR/run/cache.sec`.

- `bash host/newest.sh --write os/pkgs/newest.json` writes `os/pkgs/newest.json`, pinning the newest official programs and their checksums.
- `host/release.sh <version> <break> <urgent> [kernel] [tuned_gcc]` copies `flake.nix`, `flake.lock`, `server.toml`, `os/`, and `host/restore.sh` from `SRC_DIR`. It sets `os/release.nix`, builds the system, runs the release checks, copies the signed cache to `$STATE_DIR/pub/channel`, and stages the signed manifest under `$STATE_DIR/rel`. Pass `""` for `<break>` on a normal release; `ssh` and `boot` build deliberately broken test releases. The optional fifth argument `tuned_gcc` is `true` or `false` (default `false`).
- `host/publish.sh <version>` reads the staged manifest and signature from the same `STATE_DIR`, publishes the versioned pair, advances `pub/channel/latest`, and updates the legacy manifest and signature.
- `host/daily-release.sh` runs the next numbered release from `STATE_DIR` and `SRC_DIR`, skips unchanged sources, publishes immutable `pub/channel/releases/<v>.json{,.minisig}` through `host/publish.sh`, advances `pub/channel/latest`, updates legacy `pub/channel/release.json{,.minisig}`, then runs `PUBLISH_CMD` if set.
- `.github/workflows/daily-update.yml` updates flake inputs and pinned tools at 06:00 UTC. It checks both architectures and pushes the tested update to `main` when possible. Enable GitHub Actions to create pull requests for the fallback when `main` advances or rejects the push.
- [The release workflow](.github/workflows/release.yml) runs at 07:00 UTC and skips scheduled builds when release sources match the latest release tag. You can also dispatch it manually. It builds signed delta caches for x86_64 and ARM64 and publishes them to Cloudflare R2. Set `CHANNEL_URL` to `https://releases.thisisgm.com` and configure `R2_BUCKET` and `R2_ENDPOINT`. Keep `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `RELEASE_MINISIGN_KEY`, and `CACHE_SECRET_KEY` as secrets in the protected `release` environment. The signing keys must match the committed [Minisign public key](keys/release.pub) and [Nix cache public key](keys/cache.pub).
- Scheduled releases default to the `latest` kernel with tuned GCC disabled. Set the optional repository variable `RELEASE_KERNEL` to `6_18` to select that kernel, or `RELEASE_TUNED_GCC` to `true` to enable tuned GCC.
- Use the workflow's `dry_run` input to build and sign without publishing. Enable `bootstrap_channel` only for the first publish. The workflow uploads cache objects for both architectures before advancing the signed release pointers. The direct R2 upload replaces `CHANNEL_SYNC_CMD`.
- Each R2 publish creates GitHub Release `r<N>` with the signed manifest. `host/prune-r2.sh` prunes cache objects older than 24 hours when none of the last seven releases reference them. Pruning skips when a cache key manifest is missing from the retention window.
- `host/pack.sh` builds the first-install archive and the installer with its checksum, key and disk space requirement filled in.
- `apt-tables/tables.sh <folder>` regenerates `os/tables/` from Ubuntu's `Contents-amd64` and `Packages` lists.

## Commits

Use conventional commit subjects of at most 60 characters. Put the reason for the change in the body when it is not obvious from the subject.
