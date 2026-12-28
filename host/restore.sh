#!/bin/bash
# restore.sh: on a freshly prepared (not yet restarted) old system, bring back a lost server's data.
# Needs only two things from the person: the backup address and the backup key.
set -euo pipefail
sys=$(cat /nix/first-system); export PATH="$sys/sw/bin:$PATH" RESTIC_REPOSITORY=$1 RESTIC_PASSWORD=$2
t0=$(date +%s); mkdir -p /nixos/restore; touch /nixos/restore/.nixstead-restore; restic restore latest -q --target /nixos/restore
for d in home var/cron var/lib/vps; do [ -d /nixos/restore/$d ] && mkdir -p /nixos/$d && cp -alf -T /nixos/restore/$d /nixos/$d; done   # hard links: no second copy on the disk
cp /nixos/restore/persist/vps/server.toml /nixos/vps/server.toml
# Databases: use the consistent copies, not the files caught in the middle of writing
c=/nixos/home/agent/.local/state/db-copy
while read -r n f; do [ -d "$(dirname "/nixos$f")" ] || continue   # its folder is one that backups skip
  rm -f "/nixos$f-wal" "/nixos$f-shm"; install -o 1000 -g 1000 -m 600 "$c/$n" "/nixos$f"; done < "$c/index"
mkdir -p /nixos/vps/secrets && chmod 700 /nixos/vps/secrets; (umask 077; printf '%s\n' "$2" > /nixos/vps/secrets/backup-key)
if [ -f /nixos/restore/.nixstead-restore ]; then rm -rf /nixos/restore; fi
echo restored > /nixos/vps/update/toml
echo "restored $(du -sh /nixos/home | cut -f1) in $(( $(date +%s) - t0 )) s"
