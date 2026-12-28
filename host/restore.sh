#!/bin/bash
# restore.sh <repo>: on a freshly prepared (not yet restarted) old system, bring back a lost server's data.
# Needs only two things from the person: the backup address and the backup key.
set -euo pipefail
[ $# -eq 1 ] || { echo "usage: RESTIC_PASSWORD_FILE=<file> $0 <repo>" >&2; exit 1; }
repo=$1
pw=
if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
  pw=$(cat -- "$RESTIC_PASSWORD_FILE") || { echo "cannot read backup password file: stop" >&2; exit 1; }
elif [ -n "${RESTIC_PASSWORD:-}" ]; then
  pw=$RESTIC_PASSWORD
else
  IFS= read -r pw || true
fi
[ -n "$pw" ] || { echo "no backup password: stop" >&2; exit 1; }
pwf=$(umask 077; mktemp)
trap 'rm -f -- "$pwf"' EXIT
chmod 600 "$pwf"
printf '%s\n' "$pw" > "$pwf"
sys=$(cat /nix/first-system); export PATH="$sys/sw/bin:$PATH" RESTIC_REPOSITORY=$repo RESTIC_PASSWORD_FILE=$pwf
unset RESTIC_PASSWORD
t0=$(date +%s); mkdir -p /nixos/restore; touch /nixos/restore/.senorvps-restore; restic restore latest -q --target /nixos/restore
for d in home var/cron var/lib/vps; do [ -d /nixos/restore/$d ] && mkdir -p /nixos/$d && cp -alf -T /nixos/restore/$d /nixos/$d; done   # hard links: no second copy on the disk
cp /nixos/restore/persist/vps/server.toml /nixos/vps/server.toml
# Keep the release verification key that belongs to the restored server
src_key=/nixos/restore/persist/vps/release.pub
dest_key=/nixos/vps/release.pub
if [ -L "$src_key" ] || { [ -e "$src_key" ] && [ ! -f "$src_key" ]; }; then
  echo "unsafe release key in restore: stop" >&2; exit 1
fi
if [ -f "$src_key" ] && [ -s "$src_key" ]; then
  [ ! -L "$dest_key" ] || { echo "unsafe release key destination: stop" >&2; exit 1; }
  mkdir -p /nixos/vps
  tmp_key="$dest_key.restore.$$"
  if ! cp -f -- "$src_key" "$tmp_key" || ! chmod 644 "$tmp_key" || ! mv -fT -- "$tmp_key" "$dest_key"; then
    rm -f -- "$tmp_key"; echo "cannot restore release key: stop" >&2; exit 1
  fi
fi
# Databases: use the consistent copies, not the files caught in the middle of writing
db_failed=0
c=/nixos/home/agent/.local/state/vps/db-copy
[ -d "$c" ] || c=/nixos/home/agent/.local/state/db-copy
if [ -e "$c/index" ] || [ -L "$c/index" ]; then
  [ -f "$c/index" ] && [ ! -L "$c/index" ] || { echo "unsafe database copy index: stop" >&2; exit 1; }
  home_real=$(realpath -e /nixos/home/agent) || { echo "missing agent home: stop" >&2; exit 1; }
  [ "$home_real" = /nixos/home/agent ] || { echo "unsafe agent home: stop" >&2; exit 1; }
  c_real=$(realpath -e "$c") || { echo "unsafe database copy path: stop" >&2; exit 1; }
  case "$c_real/" in "$home_real"/*) ;; *) echo "unsafe database copy path: stop" >&2; exit 1 ;; esac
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
    tmp="$dest.restore.$$"
    if ! setpriv --reuid=1000 --regid=1000 --clear-groups -- install -T -m 600 -- "$c/$n" "$tmp" ||
       ! setpriv --reuid=1000 --regid=1000 --clear-groups -- mv -fT -- "$tmp" "$dest"; then
      setpriv --reuid=1000 --regid=1000 --clear-groups -- rm -f -- "$tmp" 2>/dev/null || true
      echo "warning: cannot restore database $dest" >&2
      db_failed=1
      continue
    fi
    if ! setpriv --reuid=1000 --regid=1000 --clear-groups -- rm -f -- "$dest-wal" "$dest-shm"; then
      echo "warning: cannot remove sidecars for $dest" >&2
      db_failed=1
    fi
  done < "$c/index"
fi
mkdir -p /nixos/vps/secrets && chmod 700 /nixos/vps/secrets; (umask 077; printf '%s\n' "$pw" > /nixos/vps/secrets/backup-key)
if [ -f /nixos/restore/.senorvps-restore ]; then rm -rf /nixos/restore; fi
mkdir -p /nixos/vps/update
echo restored > /nixos/vps/update/toml
echo "restored $(du -sh /nixos/home | cut -f1) in $(( $(date +%s) - t0 )) s"
dumps=/nixos/home/agent/.local/state/restored-dumps
dump_note=0
for name in postgres.sql mariadb.sql redis.rdb; do
  p="$c/$name"
  if [ -L "$p" ] || { [ -e "$p" ] && [ ! -f "$p" ]; }; then
    echo "unsafe database dump: stop" >&2; exit 1
  fi
  [ -f "$p" ] || continue
  home_real=$(realpath -e /nixos/home/agent) || { echo "missing agent home: stop" >&2; exit 1; }
  [ "$home_real" = /nixos/home/agent ] || { echo "unsafe agent home: stop" >&2; exit 1; }
  c_real=$(realpath -e "$c") || { echo "unsafe database copy path: stop" >&2; exit 1; }
  case "$c_real/" in "$home_real"/*) ;; *) echo "unsafe database copy path: stop" >&2; exit 1 ;; esac
  if [ -e "$dumps" ] || [ -L "$dumps" ]; then
    [ -d "$dumps" ] && [ ! -L "$dumps" ] || { echo "unsafe restored dump directory: stop" >&2; exit 1; }
  fi
  setpriv --reuid=1000 --regid=1000 --clear-groups -- install -d -m 700 -- "$dumps" || { echo "cannot create restored dump directory: stop" >&2; exit 1; }
  dumps_real=$(realpath -e "$dumps") || { echo "unsafe restored dump directory: stop" >&2; exit 1; }
  [ "$dumps_real" = "$dumps" ] || { echo "unsafe restored dump directory: stop" >&2; exit 1; }
  dest="$dumps/$name"
  if [ -L "$dest" ] || { [ -e "$dest" ] && [ ! -f "$dest" ]; }; then
    echo "unsafe restored dump destination: stop" >&2; exit 1
  fi
  setpriv --reuid=1000 --regid=1000 --clear-groups -- mv -fT -- "$p" "$dest" || { echo "cannot move database dump $name: stop" >&2; exit 1; }
  if [ "$dump_note" -eq 0 ]; then
    echo "database dumps found; after first boot import them into their services:"
    dump_note=1
  fi
  echo "  /home/agent/.local/state/restored-dumps/$name"
done
if [ "$db_failed" -ne 0 ]; then
  echo "restore incomplete: one or more databases failed" >&2
  exit 1
fi
