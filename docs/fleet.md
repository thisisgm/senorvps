# Run a multi-server fleet

A single SeñorVPS can run on its own. With two or more, each host can report how much work it can take and whether it is about to restart. T3 Code can then route new work to an environment you choose with that information.

## Configure each host

1. Install SeñorVPS on each VPS and join each host to the same tailnet. Verify each host's DNS name resolves from its peers and that tailnet policy permits TCP access on the health port.
2. Give the hosts distinct slots from 1 to 6, and list each host's siblings in its own `fleet.peers`. Use tailnet DNS names. A peer can also be a tailnet IPv4 address or bracketed IPv6 address. Add `:port` after a peer if it uses a different health port.
3. During installation, use `--fleet-slot` and `--fleet-peers`. On an existing host, edit `/persist/vps/server.toml` using `sudoedit`, then run `sudo vps-update` and `sudo vps-status`. Update one host at a time and verify it before continuing.

For a three-host fleet, use the following on the first host:

```toml
[fleet]
slot = 1
peers = ["vps-2", "vps-3"]
health_port = 9108
```

On the second host set `slot = 2` and list `["vps-1", "vps-3"]`. On the third use `slot = 3` and list `["vps-1", "vps-2"]`. Fleet slots control timers. Hosts can share a slot, so a fleet can grow past six. For finer staggering, spread the explicit backup, update, and compaction times across hosts that share a slot.

## Maintenance times

Slots 1 through 6 add `(slot - 1)` hours to each default schedule in that host's time zone. Slot 0 keeps the defaults, as does slot 1. Explicit non-default calendar values for backup, update, or compaction take precedence over slot staggering.

| Job | Slot 1 | Slot 2 | Slot 3 | Slot 4 | Slot 5 | Slot 6 |
| --- | --- | --- | --- | --- | --- | --- |
| Backup (daily, if configured) | 03:30 | 04:30 | 05:30 | 06:30 | 07:30 | 08:30 |
| Update check (daily) | 04:00 | 05:00 | 06:00 | 07:00 | 08:00 | 09:00 |
| T3 compaction (Sunday) | 04:30 | 05:30 | 06:30 | 07:30 | 08:30 | 09:30 |
| Nix garbage collection (daily) | 05:15 | 06:15 | 07:15 | 08:15 | 09:15 | 10:15 |
| Nix store optimisation (daily) | 05:45 | 06:45 | 07:45 | 08:45 | 09:45 | 10:45 |

The update time is when the nightly job runs. A reboot or T3 restart can wait for idle work and the applicable delay. Run `systemctl list-timers` to see each host's actual schedule.

## Check the health endpoint

`vps-fleet-health.service` serves read-only JSON at `/health` over HTTP on port `9108` by default. Access is limited to loopback and the tailnet. Keep the port off the public interface and restrict access in tailnet policy to the clients that need it. The JSON includes the host's name, release, CPU, memory, disk, active run count when available, drain state, and score.

```bash
systemctl status vps-fleet-health.service
curl -fsS --max-time 2 http://127.0.0.1:9108/health
curl -fsS --max-time 2 http://vps-2:9108/health
```

Replace `vps-2` with a peer's tailnet DNS name. If it is unreachable, check name resolution, the peer's port and tailnet access rules, and the service journal on that host. A port conflict is retried while the daemon stays active. See the [failure tests](chaos.md#the-10-tests).

## Pick an environment for new work

Call `senormcp`'s read-only `fleet_status` with `{}`. It checks the local host and peers in parallel. The default timeout is 1,500 ms, with an optional `timeout_ms` from 200 to 5,000. The result includes `nodes`, `unreachable`, and `recommended`. A draining or unreachable host is ineligible for the recommendation. If no host qualifies, `recommended` is `null`.

The score ranges from 0 to 100. It weights CPU headroom at 40 points using the one-minute load divided by CPU count, available RAM at 35 points, free `/persist` space at 15 points (full credit at 20 GB), and free `/tmp` space at 10 points (full credit at 2 GB). Each active T3 run subtracts five points, capped at six runs. An unavailable run count contributes no penalty. A host with `reboot-pending`, `t3-pending`, or a reboot in progress reports `draining: true` and `score: 0.0`. The periodic drain job, or `sudo vps-drain`, retries the pending operation when work is idle or the defer limit is reached.

Register each host as an environment in T3 Code. Match `recommended` to the corresponding T3 environment before delegating new work and confirm the project is there. T3 Code handles the routing, sessions, and project access. `fleet_status` measures host readiness. Existing work stays in its assigned environment.
