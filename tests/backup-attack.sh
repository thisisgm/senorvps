#!/bin/bash
# as root, after attack.sh: the real backup script with a repository on this machine
mkdir -p /persist/vps /var/cron; echo x > /persist/vps/server.toml; echo x > /persist/vps/release.pub; b=$(systemctl cat restic-backups-server | sed -n 's/^ExecStart=//p'); sed 's|RESTIC_REPOSITORY="[^"]*"|RESTIC_REPOSITORY=/persist/repo|' "$b" > /persist/b.sh
PATH=$(dirname "$b"):$PATH timeout 80 bash /persist/b.sh 2>&1 | tail -5 | cut -c1-200; echo "traces: $(for f in /run/*PWNED*; do [ -e "$f" ] && printf '%s\n' "${f##*/}"; done | tr '\n' ' ')"
export RESTIC_REPOSITORY=/persist/repo RESTIC_PASSWORD_FILE=/persist/vps/secrets/backup-key; restic ls latest | grep -c /home/agent/.local/state/vps/db-copy; ls -l /nix/var/nix/gcroots/agent-etc
