#!/bin/bash
# restore.sh <repo> [password]: on a freshly prepared (not yet restarted) old system, bring back a lost server's data.
# Needs only two things from the person: the backup address and the backup key.
set -euo pipefail
repo=$1
pw=
if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
  pw=$(cat -- "$RESTIC_PASSWORD_FILE") || { echo "cannot read backup password file: stop" >&2; exit 1; }
elif [ -n "${RESTIC_PASSWORD:-}" ]; then
  pw=$RESTIC_PASSWORD
elif [ $# -ge 2 ]; then
  pw=$2
else
  IFS= read -r pw || true
fi
[ -n "$pw" ] || { echo "no backup password: stop" >&2; exit 1; }
umask 077
pwf=$(mktemp)
trap 'rm -f -- "$pwf"' EXIT
chmod 600 "$pwf"
printf '%s\n' "$pw" > "$pwf"
sys=$(cat /nix/first-system); export PATH="$sys/sw/bin:$PATH" RESTIC_REPOSITORY=$repo RESTIC_PASSWORD_FILE=$pwf
unset RESTIC_PASSWORD
t0=$(date +%s); mkdir -p /nixos/restore; touch /nixos/restore/.nixstead-restore; restic restore latest -q --target /nixos/restore
for d in home var/cron var/lib/vps; do [ -d /nixos/restore/$d ] && mkdir -p /nixos/$d && cp -alf -T /nixos/restore/$d /nixos/$d; done   # hard links: no second copy on the disk
cp /nixos/restore/persist/vps/server.toml /nixos/vps/server.toml
# Databases: use the consistent copies, not the files caught in the middle of writing
c=/nixos/home/agent/.local/state/db-copy
if [ -e "$c/index" ] || [ -L "$c/index" ]; then
  [ -f "$c/index" ] && [ ! -L "$c/index" ] || { echo "unsafe database copy index: stop" >&2; exit 1; }
  home_real=$(realpath -e /nixos/home/agent) || { echo "missing agent home: stop" >&2; exit 1; }
  [ "$home_real" = /nixos/home/agent ] || { echo "unsafe agent home: stop" >&2; exit 1; }
  while read -r n f; do
    [[ $n =~ ^[0-9]+$ ]] || { echo "unsafe database copy name: stop" >&2; exit 1; }
    [ -f "$c/$n" ] && [ ! -L "$c/$n" ] || { echo "unsafe database copy file: stop" >&2; exit 1; }
    [[ $f == /home/agent/* ]] || { echo "unsafe database path: stop" >&2; exit 1; }
    case "/$f/" in */../*) echo "unsafe database path: stop" >&2; exit 1 ;; esac
    dest="/nixos$f"
    parent=$(dirname "$dest")
    [ -d "$parent" ] || continue   # its folder is one that backups skip
    parent_real=$(realpath -e "$parent") || { echo "unsafe database parent: stop" >&2; exit 1; }
    case "$parent_real/" in "$home_real"/*) ;; *) echo "unsafe database parent: stop" >&2; exit 1 ;; esac
    [ ! -L "$dest" ] || { echo "unsafe database destination: stop" >&2; exit 1; }
    setpriv --reuid=1000 --regid=1000 --clear-groups -- rm -f -- "$dest-wal" "$dest-shm"
    setpriv --reuid=1000 --regid=1000 --clear-groups -- install -m 600 -- "$c/$n" "$dest"
  done < "$c/index"
fi
mkdir -p /nixos/vps/secrets && chmod 700 /nixos/vps/secrets; (umask 077; printf '%s\n' "$pw" > /nixos/vps/secrets/backup-key)
if [ -f /nixos/restore/.nixstead-restore ]; then rm -rf /nixos/restore; fi
echo restored > /nixos/vps/update/toml
echo "restored $(du -sh /nixos/home | cut -f1) in $(( $(date +%s) - t0 )) s"
