# Install SeñorVPS

## Before you start

You need a Tailscale account (the free tier works), the Tailscale client on your computer or phone, and a working SSH public key.

Use a fresh Ubuntu or Debian VPS on `x86_64` or ARM64 (`aarch64` in `uname -m`). ARM64 supports native packages and local `.deb` files. Automatic apt installs and Chromium provisioning require `x86_64`, and a fresh ARM64 boot still needs live testing.

We recommend 2 GB RAM or more and tested on 8 GB. The root filesystem must be ext4 with at least 10 GB free. The installer needs a readable, nonempty `/boot/grub/grub.cfg` that sources `custom.cfg`. If the hook is missing, enable `/etc/grub.d/41_custom` and run `sudo update-grub`. The root and GRUB filesystems need plain block devices. The installer rejects LVM, RAID, and dm-crypt. A packed channel install may require more free space.

Keep the provider console open to watch the reboot. The console is view-only on the new system because password login is disabled. Your existing SSH session will drop at reboot. The new system accepts SSH over Tailscale only. You can join Tailscale through interactive approval or a protected auth key file. If the old OS already runs Tailscale, plan access before stopping its daemon so the installer can enroll the new system separately.

To check the base system:

```bash
uname -m
findmnt -no SOURCE,FSTYPE /
findmnt -no SOURCE,FSTYPE --target /boot/grub
lsblk -o NAME,TYPE,FSTYPE,MOUNTPOINTS
df -h /
sudo grep -n 'custom\.cfg' /boot/grub/grub.cfg
```

## Run the wizard

On the VPS, in an SSH session with a terminal or in the provider console, run:

```bash
curl -fsSL https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh | sudo bash
```

On minimal Debian as `root` without `sudo` or `curl`, run:

```bash
apt-get update && apt-get install -y curl
curl -fsSL https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh | bash
```

The wizard has three main prompts for the server name, admin SSH public keys, and confirmation after it prints the config. Open the optional advanced settings to change the time zone, agent root access, the first T3 Code version, the update channel, backups, or fleet settings. Enter `clear` at the T3 Code version prompt to install the latest version.

Fresh direct installs use the public channel at `https://releases.thisisgm.com` for fast binary installs, with signed updates checked daily. Opt out with `--channel ""` or enter `off` or `clear` at the update channel prompt in advanced options. The installer builds the host-specific configuration from the project's flake, using the configured cache and the official NixOS cache for prebuilt packages. It uses the existing network configuration to prepare the trial boot.

At the advanced time zone prompt, press Enter to keep the detected zone, enter an IANA name such as `America/Santo_Domingo`, or search by city name such as `Santo Domingo`. Type `list` or `?` to browse by region. The `--timezone` flag takes the exact IANA name.

Direct and packed installs show an ASCII progress bar from 0% to 100% with elapsed time. Redirected output uses milestone lines. Use `-v` or `--verbose` to stream command output with a milestone line at each step. Once installation starts, a failure report includes the current step, host details, the private log path, and a link to open a GitHub issue. Quiet mode also prints up to 100 lines from the redacted log. Interactive Tailscale sign-in links appear on the terminal and are redacted in the saved log and failure report.

Cloud-init usually puts your key in an existing user's `~/.ssh/authorized_keys`. The installer looks at the invoking sudo user's file, then at `/home/*/.ssh/authorized_keys` and `/root/.ssh/authorized_keys` if no keys were supplied explicitly. Auto-detection imports bare SSH public-key lines, skips blank lines, comments, malformed entries, and entries with options such as `command=` or `from=`, and deduplicates by key type and key data. This avoids turning a restricted cloud-init key into an unrestricted key. Check that every proposed key belongs on the new host. Use an explicit key list to control which keys are installed.

The installer stops before rebooting by default. Check that Tailscale enrollment succeeded before running `sudo reboot` (or `reboot` as root). Enrollment happens on the old OS using the new system's Tailscale state. Use `--allow-unjoined` only in a lab with separately provisioned access.

## Preview or automate

Download the script for non-interactive use. Install `python3` ahead of time if you want the dry run to validate a supplied TOML file. If Python is absent, full installer TOML validation can be deferred to the actual install.

```bash
curl -fsSLo install.sh https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh
bash install.sh --yes --name "$SERVER_NAME" --timezone UTC \
  --ssh-key "$(cat "$SSH_PUBLIC_KEY_FILE")" --dry-run ./server.toml.preview
sudo bash install.sh --yes --server-toml ./server.toml.preview \
  --tailscale-authkey-file "$TAILSCALE_AUTHKEY_FILE" --no-reboot
```

Set `SERVER_NAME` and the two file variables first and inspect the preview before running the last command. `--dry-run` writes the TOML preview without requiring root, provisioning the system, or joining Tailscale. It checks installer fields. The build checks the full [server.toml schema](../AGENTS.md#servertoml-rules). The installer uses the pinned Minisign key for the public channel in a supplied TOML file. For a custom channel, pass the matching URL with `--channel` and its Minisign public key with `--release-key` on the actual direct install. Restore generates its own temporary bootstrap configuration and uses the snapshot's `server.toml`. Do not combine `--restore` with `--server-toml`.

## Flags

These are the options for the top-level [install.sh](../install.sh). Value-taking flags also accept `--flag=value`.

| Flag | What it does |
| --- | --- |
| `--name <name>` | Sets the server name. Defaults to a sanitized short hostname. |
| `--timezone <zone>` | Sets the time zone, detected from the host if possible. Falls back to `UTC`. |
| `--ssh-key <key>` | Adds a public key. Repeat for each key. An explicit list disables autodetection. |
| `--ssh-keys-file <path>` | Reads bare public keys, one per line. Can be combined with `--ssh-key`. An explicit list disables autodetection. |
| `--agent-root` | Lets agents use `sudo` as root. Default is off. |
| `--t3-first <version>`, `--t3-version <version>` | Sets `agents.t3_first`. A version pins the first install. An empty value (`""`) installs the latest T3 Code release. T3 Code updates itself after that. |
| `--channel <url>` | Sets the release channel URL. Defaults to `https://releases.thisisgm.com` for fresh direct installs. Use `""` to opt out. Use HTTPS for public channels. Plain HTTP is allowed only for local or private lab addresses. File URLs are also supported. |
| `--channel-key <key>` | Sets the channel's public Nix cache key in generated TOML. Requires a nonempty `--channel` or the channel inferred from `--pub`. If repeated, only the last value is kept. |
| `--release-key <key>` | Saves the public Minisign verification key for direct installs. Requires a nonempty `--channel` matching any supplied TOML. |
| `--backup-to <repo>` | Sets an optional restic repository URL or path. Use a location without spaces or credentials. |
| `--fleet-slot <0..6>` | Sets the fleet's maintenance slot. Default `0`. |
| `--fleet-peers <csv>` | Sets the comma-separated peer list. See [fleet setup](fleet.md#configure-each-host). |
| `--fleet-peer <peer>` | Appends one peer to the list. Repeat to add more peers. |
| `--server-toml <path>` | Uses an existing config and skips the wizard. You can still use `--dry-run` to validate a copy. |
| `--pub <url>` | Uses the packed installer at `<url>/install.sh`. Requires a trusted SHA-256 on real installs. |
| `--pub-sha256 <64-hex>` | Checks the downloaded packed installer against this trusted digest before running it. |
| `--flake <ref>` | Selects the source for direct builds. Default `github:thisisgm/senorvps/main`. |
| `--tailscale-authkey-file <path>` | Reads an auth key from a file for unattended pre-reboot enrollment. |
| `--tailscale-login-server <url>` | Uses a custom Tailscale control server for the join. |
| `--allow-unjoined` | Skips Tailscale enrollment. For labs with separately provisioned access only. |
| `--restore <repo>` | Restores the latest encrypted restic snapshot before booting. Cannot be combined with `--server-toml`. |
| `--deadline <seconds>` | Sets the first trial's confirmation deadline. Default `900`. |
| `--reboot` | Reboots after a successful install. |
| `--no-reboot` | Leaves the machine on the old OS after staging the first boot. This is the default. |
| `--dry-run <path>` | Writes a TOML preview and exits before provisioning. |
| `-y`, `--yes` | Skips the wizard and install confirmation. A protected auth key file is the unattended join path. |
| `-v`, `--verbose` | Streams command output and progress milestones in direct and packed installs. |
| `-h`, `--help` | Prints the installer help. |

## Environment variables

Command-line flags override `VPS_NAME` and `VPS_TIMEZONE`. Keys from `VPS_SSH_KEYS_FILE` accumulate with command-line keys. `sudo` can strip environment variables, so pass flags for ordinary settings. For restore, explicitly pass the password **file path** and the storage credentials required by your backend through the root process.

| Variable | Use |
| --- | --- |
| `VPS_NAME`, `VPS_TIMEZONE` | Defaults for `--name` and `--timezone`. |
| `VPS_SSH_KEYS_FILE` | Explicit public-key file, one key per line. Invalid entries fail the run. Keys accumulate with `--ssh-key` and `--ssh-keys-file`. Unset `VPS_SSH_KEYS_FILE` to use only command-line keys. |
| `SENORVPS_PUB_URL`, `SENORVPS_PUB_SHA256` | Defaults for `--pub` and `--pub-sha256`. |
| `TS_AUTHKEY_FILE`, `TS_LOGIN_SERVER` | Defaults for `--tailscale-authkey-file` and `--tailscale-login-server`. |
| `RESTIC_PASSWORD_FILE`, `RESTIC_PASSWORD` | Restic encryption password for `--restore`. The file takes precedence. Without either, use the masked terminal prompt. |
| `NIX_SSL_CERT_FILE` | CA bundle for direct Nix builds. Defaults to `/etc/ssl/certs/ca-certificates.crt`. |
| `SUDO_USER` | Set by sudo and used to find the invoking user's SSH keys during autodetection. |

For a packed installer run directly, see [host/install.sh](../host/install.sh). It also accepts `--hostname`, an optional positional deadline, and the environment defaults `VPS_HOSTNAME`, `DEADLINE`, `SERVER_TOML_FILE`, and `VPS_RESTORE_REPO`.

## Install from a packed channel

Use a trusted publisher's URL and obtain the installer digest through a trusted source. It must be the digest of the publisher's `install.sh` for your architecture.

```bash
sudo bash install.sh --pub "$PUB_URL" --pub-sha256 "$PUB_INSTALLER_SHA256" \
  --channel-key "$NIX_CACHE_PUBLIC_KEY" --tailscale-authkey-file "$TAILSCALE_AUTHKEY_FILE"
```

The wrapper checks the digest before executing the packed script. That script carries the expected hashes for the system archive and restore helper, plus the Minisign release public key. When generating TOML, the wrapper defaults the channel to `<pub>/channel`. If you pass an existing TOML file, set its channel and cache keys directly.

## Confirm the trial and open T3 Code

1. After the first reboot, connect with `ssh admin@<tailscale-ip>`. Use the server's Tailscale IP from the [Machines page](https://login.tailscale.com/admin/machines). Run `sudo vps-confirm` before the trial deadline shown at login. It also sets up HTTPS for T3 Code when Tailscale is already connected.
2. If prompted, enable [MagicDNS and HTTPS in Tailscale admin](https://login.tailscale.com/admin/dns), then run `sudo vps-join`. For a lab install with separate access, `sudo vps-join` also supports interactive approval or `--auth-key-file "$TAILSCALE_AUTHKEY_FILE"`, plus optional `--login-server`, `--hostname`, and `--no-serve`.
3. Run `sudo vps-status` to check boot confirmation, health, and T3 Code readiness. The HTTPS proxy points to T3 Code on local port `3773`. Once ready, open the printed HTTPS URL from a tailnet client and run `sudo -u agent -H /home/agent/.local/bin/t3 pair` to pair a browser or app.
4. Disable the server's Tailscale key expiry on the [Machines page](https://login.tailscale.com/admin/machines) to keep access beyond its expiry date.
5. After confirming the new system and backing up anything you need from the old one, run `sudo vps-finish` to reclaim disk space. It deletes the old OS files. It prompts before cleanup, and requires `--yes` without a terminal.

GRUB stages the first NixOS boot as a one-time trial. If it fails or goes unconfirmed and reboots, GRUB returns to the old OS. Sign in to the old OS, check what failed, and rerun the interactive installer. If it finds a staged install, accept the retry prompt to arm another trial using that system. Answer `n` to start over. To keep other settings, edit `/nixos/vps/server.toml` and rerun the installer. Later release trials fall back to the last confirmed NixOS system. Live switches also check host health and undo a switch when it breaks required services. See the [recovery tests](chaos.md).

When switching a staged install to a different custom channel, pass the edited file with `--server-toml`, the matching URL with `--channel`, and the new channel's Minisign public key with `--release-key`.

## Add updates or backups later

Run `sudoedit /persist/vps/server.toml` and then `sudo vps-update`. An install with no channel rebuilds edited settings from the current release's local source. An unchanged file is a no-op. To add signed updates, set `updates.channel` and `updates.keys`, and install the trusted public Minisign key separately at `/persist/vps/release.pub` before applying the change. Once the channel is active, leave it reachable during subsequent config edits. Check `sudo vps-status` after each change.

Normal update reboots run at least 7 days apart. Urgent updates can reboot sooner. Once a restart is due, active T3 runs defer it until they finish or the deadline expires. The default defer limit is 7 days for a normal update reboot or T3 Code restart (`updates.max_defer_days`) and 24 hours for an urgent update reboot (`updates.urgent_defer_hours`).

For backups, set `backup.to` to a restic location and add any backend credentials as described in the [secrets guide](secrets.md#backup-credentials). Backups run nightly by default. Use `sudo vps-backup` to start one now. Save the encryption key and any remote storage credentials off the host after the first successful backup, then run `sudo vps-ack-backup-key`.

## Restore a lost server

Use a fresh supported VPS with enough space for the system and restored data. Set `RESTIC_PASSWORD_FILE` to a protected copy of the saved restic key, and make separate backend credentials available to the root process if required. Enroll the replacement in Tailscale with a new auth key.

```bash
sudo RESTIC_PASSWORD_FILE="$RESTIC_PASSWORD_FILE" bash install.sh --yes \
  --restore "$BACKUP_REPO" --tailscale-authkey-file "$TAILSCALE_AUTHKEY_FILE"
```

The installer restores the latest snapshot before reboot and rebuilds with the restored `server.toml`. It restores agent state, SSH host identity, and the saved release verification key when present. The restored public SSH key list controls sign-in. Restore backend credentials separately to `/persist/vps/secrets/backup.env` for future backups. Follow any restore notices for importing database dumps, then confirm the trial, open T3 Code, and check the restored settings and projects.

## Rebuild the apt tables

The agent's `apt` uses pre-generated mappings under [os/tables](../os/tables). A matching Nix package supplies the files when available. The fallback verifies and extracts Ubuntu packages without running their maintainer scripts.

Prepare a scratch folder with these inputs for [apt-tables/tables.sh](../apt-tables/tables.sh):

- `ubu.gz`, Ubuntu 26.04's amd64 Contents data in gzip format.
- `pk-main` and `pk-universe`, the uncompressed amd64 Packages indexes for the same archive.
- `nix.txt`, the Nix package file listing for the pinned nixpkgs, and `attrs.tsv`, its attribute-to-output mapping.
- `np`, a Nix expression pointing at that pinned nixpkgs tree. To build the attribute mapping from lists of names in `part/n??`, run [apt-tables/attrs.sh](../apt-tables/attrs.sh) on the folder and combine its `part/n??.out` files into `attrs.tsv`.

Use a fresh scratch folder when changing Contents data so the generator reads the new archive. Then run:

```bash
bash apt-tables/tables.sh "$TABLE_INPUT_DIR"
nix flake check
```

The script writes `apt.tsv`, `attrs.tsv`, and `commands.tsv` back to the repository. The checked-in tables cover amd64. On ARM64 use the native Nix or language package manager, or install a local ARM64 `.deb`.
