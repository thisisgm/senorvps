# Set up or manage SeñorVPS with a coding agent

The operator needs a Tailscale account (the free tier works) and the Tailscale client on their computer or phone. Use a fresh Ubuntu or Debian VPS with at least 10 GB free on a plain ext4 root disk. We recommend 2 GB RAM or more and tested on 8 GB.

Keep a provider console open to watch the first reboot. The console is view-only on the new system because password login is disabled. The [install guide](docs/install.md) covers the wizard, signed channel installs, recovery, and common checks.

## Check the host

- Use a fresh Ubuntu or Debian VPS. Confirm `uname -m` reports `x86_64` or `aarch64` (ARM64). ARM64 supports native packages and local `.deb` files. Automatic apt installs and Chromium provisioning require `x86_64`, and a fresh ARM64 boot still needs live testing.
- Run `findmnt -no SOURCE,FSTYPE /`, `lsblk -o NAME,TYPE,FSTYPE,MOUNTPOINTS`, `df -h /`, and `sudo grep -n 'custom\.cfg' /boot/grub/grub.cfg`. Confirm that `grub.cfg` sources `custom.cfg`, normally through `/etc/grub.d/41_custom`. Require an ext4 root, plain block devices for root and GRUB, and at least 10 GB free. LVM, RAID, and dm-crypt layouts are unsupported.
- Confirm a working SSH public key for the operator and tailnet access from their client. Use a readable, protected Tailscale auth key file on the target for unattended enrollment. In T3 Code, use masked `request_secret` with file delivery. Keep the auth key out of arguments, logs, and TOML.
- Have `python3` on the machine running the dry run so the installer can validate TOML there.

## Preview and install

The interactive wizard asks for a server name, admin SSH keys, a time zone, and confirmation. Fresh direct installs use the public channel at `https://releases.thisisgm.com` for fast binary installs, with signed updates checked daily. Opt out with `--channel ""` or enter `off` or `clear` at the update channel prompt in advanced options. On minimal Debian as `root` without `sudo` or `curl`, install `curl` and run the wizard directly:

```bash
apt-get update && apt-get install -y curl
curl -fsSL https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh | bash
```

Download the installer to the target. For reproducible installs, pin the download and the `--flake` ref to a trusted commit.

```bash
curl -fsSLo install.sh https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh
bash install.sh --yes --name "$SERVER_NAME" --timezone UTC \
  --ssh-key "$(cat "$SSH_PUBLIC_KEY_FILE")" \
  --dry-run ./server.toml.preview
```

Set `SERVER_NAME` to the chosen name and `SSH_PUBLIC_KEY_FILE` and `TAILSCALE_AUTHKEY_FILE` to their file paths first. Only the public SSH key is read into an argument. Repeat `--ssh-key` for additional public keys. If requested, add `--backup-to "$BACKUP_REPO"` with a credential-free restic location, and `--fleet-slot 1 --fleet-peers "$FLEET_PEERS"` for a fleet. Inspect the generated file and check every key before changing the system disk. The dry run writes only its output file and temporary files, and does not test the auth key, flake build, or disk layout.

Use the reviewed file for the actual install. Flags that generate TOML are bypassed when you supply `--server-toml`.

```bash
sudo bash install.sh --yes --server-toml ./server.toml.preview \
  --tailscale-authkey-file "$TAILSCALE_AUTHKEY_FILE" --no-reboot
```

For a custom update channel in direct mode, set its cache public key in TOML. Pass the matching URL with `--channel` and its Minisign public key with `--release-key` on the real run. The installer supplies the pinned Minisign key for the public channel. Keep `--no-reboot` until the setup succeeds and you can see the server in the tailnet. Then run `sudo reboot` to enter the trial. Use `--allow-unjoined` only in a lab with separately provisioned access. If the trial rolls back, check what failed and rerun the interactive installer on the old OS. Accept the retry prompt if it finds a staged install. Answer `n` to start over. To keep other settings, edit `/nixos/vps/server.toml` and rerun the installer.

## server.toml rules

Use only the settings below. Types and defaults come from [os/options.nix](os/options.nix). Installer validation covers the wizard's fields. Nix checks the full schema, including unknown keys, on build or update.

| Field | Type and rule |
| --- | --- |
| `name` | Required string, 1 to 63 letters, digits, hyphens, or underscores. Starts and ends with a letter or digit. |
| `timezone` | Time zone name such as `UTC` or `Europe/Berlin`. Default `UTC` in the schema; the wizard tries the existing zone first. |
| `admin.ssh_keys` | Required nonempty array of single-line SSH public keys. The same keys can log in as `admin` and `agent`. |
| `agents.root` | Boolean, default `false`. Set `true` only when the operator wants agent-wide root access. |
| `agents.t3_first` | String. `""` (default) installs the latest T3 Code release. Use `MAJOR.MINOR.PATCH` with optional alphanumeric suffix segments separated by dots or hyphens to pin the first install. T3 Code updates itself after that. |
| `updates.window` | systemd calendar string, default `"04:00"`. |
| `updates.channel` | HTTPS or file URL, or `""` to leave the channel off. The schema defaults to `""`. Fresh direct installs default to `https://releases.thisisgm.com`. The installers allow plain HTTP only for local or private lab addresses. A channel needs public cache keys and a separate Minisign public key. |
| `updates.keys` | Array of nonempty Nix cache public keys without whitespace, default `[]`. At least one is required with a channel. |
| `updates.max_defer_days`, `updates.urgent_defer_hours`, `updates.tailscale_expiry_warn_days` | Positive integers. Defaults are `7`, `24`, and `14` respectively. |
| `backup.at` | systemd calendar string, default `"03:30"`. |
| `backup.to` | Single-line, credential-free restic repository URL or path. Default `""` leaves backups off. |
| `maintenance.t3_compact_at` | systemd calendar string, default `"Sun 04:30"`. |
| `maintenance.t3_retention_days`, `maintenance.provider_cache_max_gb` | Positive integers. Defaults are `30` days and `10` GB respectively. |
| `fleet.slot` | Integer `0..6`. Default `0` keeps the regular schedule; slots `1..6` offset default timers by `slot - 1` hours. |
| `fleet.peers` | Array of tailnet DNS names, IPv4 addresses, or bracketed IPv6 addresses, with optional `:port` from 1 to 65535. Default `[]`. |
| `fleet.health_port` | Integer `1024..65535`. Default `9108`. |
| `hosts` | Optional table of hostname-to-address strings, default empty. Quote names containing dots. |

Only **public** SSH and signing keys belong in config. Never put passwords, tokens, or private keys in `server.toml`, including in `backup.to` and URL query strings. Nix can copy the file into its readable store. Put backup credentials in `/persist/vps/secrets/backup.env` (root-owned, mode `0600`). The separate restic encryption password lives in `/persist/vps/secrets/backup-key`. See [secrets](docs/secrets.md#backup-credentials).

## After reboot

1. Connect with `ssh admin@<tailscale-ip>`. Run `sudo vps-confirm` before the first trial deadline. It also sets up HTTPS for T3 Code when Tailscale is already connected. Later update trials confirm themselves after a health check.
2. If prompted, enable MagicDNS and HTTPS on the tailnet, then run `sudo vps-join`. Run `sudo vps-status` to verify boot confirmation, health, and T3 Code readiness. Once ready, open the HTTPS URL from the tailnet and run `sudo -u agent -H /home/agent/.local/bin/t3 pair` to pair a browser or app.
3. Disable the server's Tailscale key expiry on the [Machines page](https://login.tailscale.com/admin/machines).
4. Reclaim the old OS with `sudo vps-finish` only when the operator authorizes deleting it. For an authorized unattended cleanup use `sudo vps-finish --yes`.
5. If backups are configured, run `sudo vps-backup` or wait for the first successful run. Store `backup-key` and any remote storage credentials securely off the host, then run `sudo vps-ack-backup-key`.

## Ongoing work

- Edit `/persist/vps/server.toml` with `sudoedit`, then run `sudo vps-update` and `sudo vps-status`. With no update channel, the updater rebuilds changed settings from the running release's local source.
- Run `sudo vps-drain` to retry a pending reboot or T3 restart. It can restart services or reboot when work is idle or the allowed delay expires. It does not start a manual drain.
- For a fleet, give each host a slot and add its siblings to `fleet.peers`. Call `senormcp`'s `fleet_status` before placing new work. See [fleet setup](docs/fleet.md).
- For project secrets, run `secretspec check --no-prompt --reason "Check required secrets"`. Use `--reason` or `SECRETSPEC_REASON` for audited access. Request missing values through T3 Code's masked `request_secret` and pass the returned file to the tool without printing it. See the [secrets guide](docs/secrets.md).
- For repository changes, run `nix flake check` and `nix fmt -- --ci`. See [Contributing](CONTRIBUTING.md#test) for the local Nix test settings. Live failure tests belong on disposable hosts.
