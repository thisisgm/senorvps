# Set up or manage SeñorVPS with a coding agent

Use this playbook on the VPS the operator chose. Keep a provider console open through the first reboot. The [install guide](docs/install.md) covers the wizard, signed channel installs, recovery, and common checks.

## Check the host

- Use a fresh Ubuntu or Debian VPS. Confirm `uname -m` reports `x86_64` or `aarch64` (ARM64).
- Run `findmnt -no SOURCE,FSTYPE /`, `lsblk -o NAME,TYPE,FSTYPE,MOUNTPOINTS`, `df -h /`, and `test -d /boot/grub`. Require an ext4 root, plain block devices for root and GRUB, and at least 10 GB free. LVM, RAID, and dm-crypt layouts are unsupported.
- Confirm a working SSH public key for the operator and tailnet access from their client. Use a readable, protected Tailscale auth key file on the target for unattended enrollment. In T3 Code, use masked `request_secret` with file delivery. Keep the auth key out of arguments, logs, and TOML.
- Have `python3` on the machine running the dry run so the installer can validate TOML there.

## Preview and install

Download the installer to the target. For reproducible installs, pin the download and the `--flake` ref to a trusted commit.

```bash
curl -fsSLo install.sh https://raw.githubusercontent.com/thisisgm/senorvps/main/install.sh
bash install.sh --yes --name vps-1 --timezone UTC \
  --ssh-key "$(cat "$SSH_PUBLIC_KEY_FILE")" \
  --tailscale-authkey-file "$TAILSCALE_AUTHKEY_FILE" \
  --dry-run ./server.toml.preview
```

Set `SSH_PUBLIC_KEY_FILE` and `TAILSCALE_AUTHKEY_FILE` to actual file paths first. Only the public SSH key is read into an argument. Repeat `--ssh-key` for additional public keys. If requested, add `--backup-to "$BACKUP_REPO"` with a credential-free restic location, and `--fleet-slot 1 --fleet-peers vps-2,vps-3` for a fleet. Inspect the generated file and check every key before changing the system disk. The dry run writes only its output file and temporary files, and does not test the auth key, flake build, or disk layout.

Use the reviewed file for the actual install. Flags that generate TOML are bypassed when you supply `--server-toml`.

```bash
sudo bash install.sh --yes --server-toml ./server.toml.preview \
  --tailscale-authkey-file "$TAILSCALE_AUTHKEY_FILE" --no-reboot
```

If using an update channel in direct mode, set its cache public key in TOML and pass the Minisign public key with `--release-key` on the real run. Keep `--no-reboot` until the setup succeeds and you can see the host in the tailnet. Then run `sudo reboot` to enter the trial. Use `--allow-unjoined` only when the provider console is your way back in.

## server.toml rules

Use only the settings below. Types and defaults come from [os/options.nix](os/options.nix). Installer validation covers the wizard's fields. Nix checks the full schema, including unknown keys, on build or update.

| Field | Type and rule |
| --- | --- |
| `name` | Required string, 1 to 63 letters, digits, hyphens, or underscores. Starts and ends with a letter or digit. |
| `timezone` | Time zone name such as `UTC` or `Europe/Berlin`. Default `UTC` in the schema; the wizard tries the existing zone first. |
| `admin.ssh_keys` | Required nonempty array of single-line SSH public keys. The same keys can log in as `admin` and `agent`. |
| `agents.root` | Boolean, default `false`. Set `true` only when the operator wants agent-wide root access. |
| `agents.t3_first` | String. Use a version such as `0.1.17` (wizard default) or `""` (schema default) to skip the initial T3 install. |
| `updates.window` | systemd calendar string, default `"04:00"`. |
| `updates.channel` | HTTP, HTTPS, or file URL, or `""` (default) to leave the channel off. A channel needs public cache keys and a separate Minisign public key. |
| `updates.keys` | Array of single-line Nix cache public keys, default `[]`. At least one is required with a channel. |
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

1. Open a new `admin` SSH session over Tailscale. Run `sudo vps-confirm` before the first trial deadline. Later update trials confirm themselves after a health check.
2. Run `sudo vps-join` and open the HTTPS URL it prints from the tailnet. Enable MagicDNS and HTTPS on the tailnet if needed.
3. Run `sudo vps-status` and verify the release, boot state, health, Tailscale, and any action notices. Verify T3 Code from the operator's client.
4. Reclaim the old OS with `sudo vps-finish` only when the operator authorizes deleting it. For an authorized unattended cleanup use `sudo vps-finish --yes`.
5. If backups are configured, run `sudo vps-backup` or wait for the first successful run. Store `backup-key` and any remote storage credentials securely off the host, then run `sudo vps-ack-backup-key`.

## Ongoing work

- Edit `/persist/vps/server.toml` with `sudoedit`, then run `sudo vps-update` and `sudo vps-status`. With no update channel, the updater rebuilds changed settings from the running release's local source.
- Run `sudo vps-drain` to retry a pending reboot or T3 restart. It can restart services or reboot when work is idle or the allowed delay expires. It does not start a manual drain.
- For a fleet, give each host a slot and add its siblings to `fleet.peers`. Call `senormcp`'s `fleet_status` before placing new work. See [fleet setup](docs/fleet.md).
- For project secrets, run `secretspec check --no-prompt --reason "Check required secrets"`. Use `--reason` or `SECRETSPEC_REASON` for audited access. Request missing values through T3 Code's masked `request_secret` and pass the returned file to the tool without printing it. See the [secrets guide](docs/secrets.md).
- For repository changes, run `nix flake check` and `nix fmt -- --ci`. See [Contributing](CONTRIBUTING.md#test) for the local Nix test settings. Live failure tests belong on disposable hosts.
