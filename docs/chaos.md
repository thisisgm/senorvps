# Tested failure modes

Ten failure cases recovered as expected on a rented Hetzner CPX32. Releases 33 and 34 deliberately broke SSH and boot, respectively. Release 35 carried the fixes found in testing and added live incident reporting. The live switch from 32 to 35 kept the T3 Code user service running and left zero failed system units.

Run the injections only on a disposable test host and a disposable release channel. Keep the provider console available for both the SSH and boot tests. The [longer server test record](server-test.md) covers earlier releases.

## The 10 tests

In the table, `$manifest` and `$signature` are copies of a matching `release.json` and `release.json.minisig`. If the test channel uses a `latest` pointer, serve the modified pair as `releases/<version>.json{,.minisig}` for the selected version. Restore the original pair between tests. Use the [release scripts](../CONTRIBUTING.md#release) to build and publish the deliberately broken test releases.

| # | Failure and injection | Observed result |
| ---: | --- | --- |
| 1 | Corrupt a copied signature with `printf '%s\n' invalid > "$signature"`, then run `sudo vps-update` against that pair. | Refused with `release file is not signed by us`. The running release stayed put before any Nix download or switch. |
| 2 | Keep the matching original signature, append a newline to the copied manifest with `printf '\n' >> "$manifest"`, and run `sudo vps-update`. | The edited manifest was rejected even though the signature file was intact. The running release stayed put. |
| 3 | Evaluate four copies of `server.toml`, one each with `backup.to = "rest:https://user:example@example.com/repo"`, a peer entry with a URL, a peer port above 65535, or `fleet.health_port = 80`. Use the Nix evaluation command below. | All four were rejected before build or activation. |
| 4 | Build Release 33 with `bash host/release.sh 33 ssh false`, publish it to the test channel, then run `sudo vps-update`. The release disables `sshd`. | A new SSH connection got `Connection refused`. After the 300 s health window, the updater reported `missing: ssh`, returned to Release 32, restored SSH, and recorded 33 as skipped for that config. The `user@1000` PID stayed the same. A retry skipped the bad release. |
| 5 | Build Release 34 with `bash host/release.sh 34 boot true`, publish it, and apply it with `sudo vps-update`. If it stages a pending restart, let the drain job run on the idle test host. The release fails in the initrd before the root filesystem starts. | The initrd failure caused a reboot via `systemd.crash_action=reboot`. GRUB selected Release 32. The host was back in about 60 s with zero failed units. `vps-trial-failed.service` recorded 34 in `skipped`. |
| 6 | Hold TCP `:9108` with another listener, start the health daemon, and perform a live switch. Release the port and poll `/health`. See the commands below. | The daemon stayed active with zero restarts, the switch exited 0, and the health endpoint returned 5 s after the port was released. |
| 7 | Run `sudo vps-backup`, then restore the latest encrypted snapshot in a private mount namespace with [tests/server/restore-sandbox.sh](../tests/server/restore-sandbox.sh). | The fresh-folder restore preserved `server.toml`, `release.pub`, and T3's `settings.json`. |
| 8 | Alter a copy of the packed channel's `restore.sh` and run the packed installer with `--restore`. Separately serve a truncated `system.tar.zst` using the commands below or run [tests/host/download.sh](../tests/host/download.sh) against a test pack. | The helper failed its checksum and never ran. The corrupt archive was refused before it could become the active store. The download check passed 5 of 5 cases. |
| 9 | On an idle test host with the drain timer stopped and no real pending reboot, add a temporary `/persist/vps/update/reboot-pending` marker. Query `/health`, then remove the marker and query again. | The first response immediately reported `draining: true` and `score: 0.0`. Clearing the marker restored the normal score. |
| 10 | In the agent's user session, run a bounded allocation in a unit with `MemoryMax=64M` and `MemorySwapMax=0`. Observe the kernel OOM and MCP notifications. | The job was killed in 90 ms. SSH, Tailscale, and fleet health stayed up. Active MCP sessions reported the OOM, and a separate failed unit test proved unit warnings and reconnect summaries. |

### Validate bad settings without switching

Make one change at a time in a scratch copy of a working config. For the peer cases use `peers = ["https://example.com"]` and `peers = ["vps-2:65536"]` under `[fleet]`. For the privileged port case use `health_port = 80` under that table. On an x86_64 test checkout, run this for each invalid file and expect a nonzero exit:

```bash
nix eval --raw --no-write-lock-file \
  .#nixosConfigurations.server.config.system.build.toplevel.drvPath \
  --override-input settings "path:$BAD_TOML"
```

Set `BAD_TOML` to the scratch file's absolute path. Use `nixosConfigurations.server-aarch64` on ARM64. To inspect a rollback on the test host, read `/persist/vps/history` and `/persist/vps/update/skipped` and run `sudo vps-status`. The boot failure is also visible in `journalctl -u vps-trial-failed`.

### Check the installer downloads

Use a scratch copy of a working packed channel on a fresh disposable install host. Keep its generated installer and embedded expected hashes as they are. Set `PACK_COPY` to the absolute path of the copy, `BACKUP_REPO` to a scratch restic repository, and `RESTIC_PASSWORD_FILE` to its password file.

```bash
cp -- "$PACK_COPY/restore.sh" "$PACK_COPY/restore.sh.orig"
printf '\n# Test fixture\n' >> "$PACK_COPY/restore.sh"
sudo RESTIC_PASSWORD_FILE="$RESTIC_PASSWORD_FILE" bash "$PACK_COPY/install.sh" \
  --pub "file://$PACK_COPY" --restore "$BACKUP_REPO" --allow-unjoined
mv -- "$PACK_COPY/restore.sh.orig" "$PACK_COPY/restore.sh"

mv -- "$PACK_COPY/system.tar.zst" "$PACK_COPY/system.tar.zst.orig"
head -c 60 "$PACK_COPY/system.tar.zst.orig" > "$PACK_COPY/system.tar.zst"
sudo bash "$PACK_COPY/install.sh" --pub "file://$PACK_COPY" --allow-unjoined
mv -- "$PACK_COPY/system.tar.zst.orig" "$PACK_COPY/system.tar.zst"
```

Both installer invocations should exit nonzero. Run the archive case on a fresh host without an unpacked `/nix` so it fetches the archive. The script can unpack into a scratch directory while calculating the hash. A failed check discards that scratch copy.

### Hold the health port

On a disposable test host with the default port, stop the health daemon so a local listener can claim the port. Publish a no-restart test release first.

```bash
sudo systemctl stop vps-fleet-health.service
sudo systemd-run --unit=health-port-test --uid=agent \
  --property=RuntimeMaxSec=10min \
  python3 -c 'import socket,time; s=socket.create_server(("127.0.0.1",9108)); time.sleep(590)'
```

Wait for `ss -ltn 'sport = :9108'` to show the loopback listener, then start the health daemon and apply the test release.

```bash
sudo systemctl start vps-fleet-health.service
sudo vps-update
sudo systemctl stop health-port-test.service
systemctl show vps-fleet-health.service -p ActiveState -p NRestarts
curl -fsS --max-time 2 --retry 12 --retry-delay 1 --retry-connrefused \
  http://127.0.0.1:9108/health
```

For the drain test, verify the marker is absent before the test, stop `vps-drain.timer`, and verify `vps-drain.service` is inactive and no update is running. Use these commands on the disposable host, then restart the timer:

```bash
sudo touch /persist/vps/update/reboot-pending
curl -fsS http://127.0.0.1:9108/health | jq '{draining, score}'
sudo rm /persist/vps/update/reboot-pending
curl -fsS http://127.0.0.1:9108/health | jq '{draining, score}'
sudo systemctl start vps-drain.timer
```

## Live MCP incident proof

Start the MCP test session before triggering the failure so the server can tell that the event happened during the session. The tests used a real cgroup v2 OOM and a real failed systemd user unit. These commands reproduce both conditions from an `agent` login on a test host:

```bash
systemd-run --user --wait --unit=live-oom-proof \
  -p MemoryMax=64M -p MemorySwapMax=0 -- \
  python3 -c 'data = bytearray(128 * 1024 * 1024)'
systemd-run --user --wait --unit=live-fail-proof -- /usr/bin/false
systemctl --user status live-oom-proof.service live-fail-proof.service
```

The test units are expected to fail. Clean their failed state after checking notifications with `systemctl --user reset-failed live-oom-proof.service live-fail-proof.service`.

- **MCP `2025-11-25`.** Initialize a legacy stdio session and leave it open. The watcher pushes a warning as a `notifications/message` event without waiting for a request. The live OOM event showed `delta: 1` and `observed_during_session: true`, with a suggestion to lower build or test concurrency. The failed unit generated a separate `unit_failed` warning.
- **Handshake-less MCP `2026-07-28`.** Send this request as one line to a fresh `senormcp` stdio session to establish the baseline. Leave the session open.

  ```json
  {"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}
  ```

  After the OOM, send a new request in the same session with warning logging enabled. The warning arrives before the JSON-RPC response. An idle session receives no pushes.

  ```json
  {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/logLevel":"warning"}}}
  ```

- **Reconnect.** A fresh session's handshake instructions contained `RECENT INCIDENTS:` with the recent failed unit. The notice cleared after the failed state was reset. `server_info` exposes structured incidents for inspection. The cumulative OOM count alone does not create a new live warning when a client reconnects.

The full protocol checks live in [os/pkgs/senormcp.nix](../os/pkgs/senormcp.nix).

## Two bugs fixed in Release 35

1. Calling a `vps-*` program by absolute path from `systemd-run` or `env -i` could fail to find sibling helpers such as `vps-health` and `vps-t3-idle`. The wrappers now include their dependencies. Both `env -i /run/current-system/sw/bin/vps-status` and `env -i /run/current-system/sw/bin/vps-update` passed on the live host.
2. Restic included disposable Bun downloads under `/home/*/.bun/install/cache`. The restore test exposed the extra data. Release 35 added the cache to the backup exclusions.
