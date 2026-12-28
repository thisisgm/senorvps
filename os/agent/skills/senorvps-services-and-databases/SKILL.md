---
name: senorvps-services-and-databases
description: Run user-scoped services and databases with systemctl --user, inspect logs, use automatic backup snapshots, and check memory and disk before builds.
---

# Services and databases

## User services and databases
- On x86_64, install these packages with `sudo apt-get install -y postgresql redis-server mariadb-server nginx`. On ARM64, use native tools or local ARM64 packages because automatic apt package tables are unavailable.
- The packaged user units `postgresql.service`, `redis-server.service`, `mariadb.service`, and `nginx.service` start when installed and restart with the server. Manage them with `systemctl --user`.
- Check status and logs with `systemctl --user status <unit>` and `journalctl --user -u <unit> -n 100 --no-pager`.
- Services run as your user. Keep databases and persistent data inside your home directory (`~`): `/persist` is root-owned, and `copy-databases` only scans `/home/agent`.

## Backup snapshots
- Nightly backups run only when `backup.to` is configured. Before relying on a backup, have the operator confirm it succeeded with `sudo journalctl -u restic-backups-server.service -n 30 --no-pager`. Check that log for database dumps skipped because of low disk space or missing client tools. Keep service data in your home directory.
- Do not run destructive restores or delete snapshot data without asking the user.

## Before heavy work
- Check memory, CPU count, and disk space first: `free -h`, `nproc`, `df -h`.
- Another agent may be building or serving from the same disks. Avoid filling `/` or `/persist`.
