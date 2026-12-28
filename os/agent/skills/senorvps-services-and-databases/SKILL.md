---
name: senorvps-services-and-databases
description: Run user-scoped services and databases with systemctl --user, inspect logs, use automatic backup snapshots, and check memory and disk before builds.
---

# Services and databases

## User services and databases
- Install packages normally, for example `sudo apt-get install -y postgresql redis-server mariadb-server nginx`.
- User-scoped units for `postgresql`, `redis-server`, `mariadb-server`, and `nginx` start when installed and restart with the server. Manage them with `systemctl --user`.
- Check status and logs with `systemctl --user status <unit>` and `journalctl --user -u <unit> -n 100 --no-pager`.
- Services run as your user. Keep databases and persistent data inside your home directory (`~`): `/persist` is root-owned, and `copy-databases` only scans `/home/agent`.

## Backup snapshots
- Database backups are taken automatically as snapshots. Keep service data inside your home directory (`~`) so snapshots include it.
- Do not run destructive restores or delete snapshot data without asking the user.

## Before heavy work
- Check memory, CPU count, and disk space first: `free -h`, `nproc`, `df -h`.
- Another agent may be building or serving from the same disks. Avoid filling `/` or `/persist`.
