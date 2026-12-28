#!/bin/bash
# As root on the test server: restores the newest backup into a new empty folder that is shown as /nixos to this script only.
set -euo pipefail
T=$(mktemp -d /persist/bench/restore.XXXXXX); chmod 755 "$T"; touch "${T:?}/.sandbox"; mkdir -p "${T:?}/vps/update" "${T:?}/var/lib/vps/ssh" /nixos
echo "key made by the fresh install" > "${T:?}/var/lib/vps/ssh/host_ed25519"; export T
# The script writes and deletes only below /nixos, and /nixos is the sandbox here
unshare -m bash -euc 'mount --bind "${T:?}" /nixos; [ -f /nixos/.sandbox ] || exit 1; RESTIC_PASSWORD_FILE=/persist/vps/secrets/backup-key bash /s/src/host/restore.sh /persist/bench/backup'
cd "${T:?}"; ls -A; du -sh .; note=$(cat home/agent/projects/keep/note); echo "note: $note"; db_count=$(sqlite3 -readonly home/agent/projects/keep/x.db 'select count(*) from t'); echo "db: $db_count"; stat -c '%U:%G %a' home/agent home/agent/projects/keep/x.db
cmp var/lib/vps/ssh/host_ed25519 /var/lib/vps/ssh/host_ed25519; echo "server identity restored"; cmp vps/server.toml /persist/vps/server.toml; echo "settings restored"
find home/agent/.t3 -name '*.sqlite' -print0 | while IFS= read -r -d '' f; do res=$(sqlite3 -readonly "$f" 'pragma integrity_check' | head -1); echo "T3 database: $res"; [ "$res" = ok ]; done
echo "package links: $(find home/agent/.local/state/apt/roots -type l | wc -l)"; echo "$T"
