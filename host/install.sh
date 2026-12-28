#!/bin/bash
# One-command installer for a fresh Debian or Ubuntu server: Nix system, trial boot, Tailscale and restore.
set -euo pipefail
# Starts only what is needed: /nix, /nixos, /persist link, one GRUB file, two grubenv keys.

usage() {
  cat <<'EOF'
Usage: install.sh [options] [seconds-to-confirm]

Options:
  --deadline <sec>                 seconds to confirm the first trial boot (default 900)
  --pub <url>                      download server address (default @PUB_URL@)
  --server-toml <path>             copy a local server.toml instead of downloading one
  --tailscale-authkey-file <path>  join Tailscale before restart with this auth key file
  --tailscale-login-server <url>   custom Tailscale control server for that join
  --hostname <name>                Tailscale hostname (default name from server.toml)
  --restore <repo>                 restore a backup into the new system before restart
  --allow-unjoined                 skip the pre-restart Tailscale join (console-only testing)
  --reboot                         reboot at the end
  --no-reboot                      do not reboot at the end (default)
  -h, --help                       show this help

Environment:
  SENORVPS_PUB_URL, SERVER_TOML_FILE, TS_AUTHKEY_FILE, TS_LOGIN_SERVER,
  RESTIC_PASSWORD_FILE or RESTIC_PASSWORD for --restore
EOF
}

join_required() {
  echo "Tailscale join is required so SSH is reachable after reboot; pass --tailscale-authkey-file <path> or run interactively, or pass --allow-unjoined for console-only testing" >&2
  exit 1
}

deadline=${DEADLINE:-900}
pub=${SENORVPS_PUB_URL:-@PUB_URL@}
server_toml_file=${SERVER_TOML_FILE:-}
ts_authkey_file=${TS_AUTHKEY_FILE:-}
ts_login_server=${TS_LOGIN_SERVER:-}
hostname_override=${VPS_HOSTNAME:-}
hostname_explicit=0
restore_repo=${VPS_RESTORE_REPO:-}
do_reboot=0
allow_unjoined=0
positional_deadline=0
restore_pw=

while [ $# -gt 0 ]; do
  case $1 in
    --help|-h) usage; exit 0 ;;
    --deadline)
      [ $# -ge 2 ] || { echo "--deadline needs a value: stop, nothing changed" >&2; exit 1; }
      deadline=$2; shift 2 ;;
    --deadline=*) deadline=${1#*=}; shift ;;
    --pub)
      [ $# -ge 2 ] || { echo "--pub needs a value: stop, nothing changed" >&2; exit 1; }
      pub=$2; shift 2 ;;
    --pub=*) pub=${1#*=}; shift ;;
    --server-toml)
      [ $# -ge 2 ] || { echo "--server-toml needs a value: stop, nothing changed" >&2; exit 1; }
      server_toml_file=$2; shift 2 ;;
    --server-toml=*) server_toml_file=${1#*=}; shift ;;
    --tailscale-authkey-file)
      [ $# -ge 2 ] || { echo "--tailscale-authkey-file needs a value: stop, nothing changed" >&2; exit 1; }
      ts_authkey_file=$2; shift 2 ;;
    --tailscale-authkey-file=*) ts_authkey_file=${1#*=}; shift ;;
    --tailscale-login-server)
      [ $# -ge 2 ] || { echo "--tailscale-login-server needs a value: stop, nothing changed" >&2; exit 1; }
      ts_login_server=$2; shift 2 ;;
    --tailscale-login-server=*) ts_login_server=${1#*=}; shift ;;
    --hostname)
      [ $# -ge 2 ] || { echo "--hostname needs a value: stop, nothing changed" >&2; exit 1; }
      hostname_override=$2; hostname_explicit=1; shift 2 ;;
    --hostname=*) hostname_override=${1#*=}; hostname_explicit=1; shift ;;
    --restore)
      [ $# -ge 2 ] || { echo "--restore needs a value: stop, nothing changed" >&2; exit 1; }
      restore_repo=$2; shift 2 ;;
    --restore=*) restore_repo=${1#*=}; shift ;;
    --allow-unjoined) allow_unjoined=1; shift ;;
    --reboot) do_reboot=1; shift ;;
    --no-reboot) do_reboot=0; shift ;;
    -*)
      echo "unknown option: $1: stop, nothing changed" >&2; usage >&2; exit 1 ;;
    *)
      if [ "$positional_deadline" -eq 0 ] && [[ $1 =~ ^[1-9][0-9]*$ ]]; then
        deadline=$1; positional_deadline=1; shift
      else
        echo "unexpected argument: $1: stop, nothing changed" >&2; usage >&2; exit 1
      fi
      ;;
  esac
done

[[ $deadline =~ ^[1-9][0-9]*$ ]] || { echo "deadline must be a positive integer: stop, nothing changed" >&2; exit 1; }
[ -n "$pub" ] || { echo "download address is empty: stop, nothing changed" >&2; exit 1; }
if [ -z "$ts_authkey_file" ] && [ "$allow_unjoined" != 1 ] && [ ! -f /nixos/vps/tailscale-joined ] && [ ! -t 0 ]; then
  join_required
fi
if [ "$hostname_explicit" = 1 ] && [ -z "$hostname_override" ]; then
  echo "hostname is empty: stop, nothing changed" >&2; exit 1
fi
if [ -n "$server_toml_file" ] && [ -n "$restore_repo" ]; then
  echo "--server-toml cannot be combined with --restore: stop, nothing changed" >&2; exit 1
fi
if [ -n "$server_toml_file" ] && [ ! -r "$server_toml_file" ]; then
  echo "server.toml file not readable: $server_toml_file: stop, nothing changed" >&2; exit 1
fi
if [ -n "$ts_authkey_file" ] && [ ! -r "$ts_authkey_file" ]; then
  echo "Tailscale auth key file not readable: $ts_authkey_file: stop, nothing changed" >&2; exit 1
fi
host_arch=$(uname -m)
[ "$host_arch" = "@ARCH@" ] || { echo "installer is for @ARCH@, this machine is $host_arch: stop, nothing changed" >&2; exit 1; }
cfg_name=server
if [ "$host_arch" = aarch64 ]; then cfg_name=server-aarch64; fi

t0=$(date +%s); step(){ echo "[$(( $(date +%s) - t0 ))s] $*"; }
ts_pid=
ts_key=
ts_run=
restore_pw_file=
restore_tmp=
cleanup(){
  if [ -n "$restore_tmp" ]; then rm -f -- "$restore_tmp"; fi
  if [ -n "$restore_pw_file" ]; then rm -f -- "$restore_pw_file"; fi
  if [ -n "$ts_key" ]; then rm -f -- "$ts_key"; fi
  if [ -n "$ts_pid" ] && kill -0 "$ts_pid" 2>/dev/null; then
    kill "$ts_pid" 2>/dev/null || true
    wait "$ts_pid" 2>/dev/null || true
  fi
  if [ -n "$ts_run" ]; then rm -rf -- "$ts_run"; fi
}
trap cleanup EXIT

if [ -n "$restore_repo" ]; then
  if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
    [ -r "$RESTIC_PASSWORD_FILE" ] && [ -s "$RESTIC_PASSWORD_FILE" ] || {
      echo "backup password file is not readable or empty: $RESTIC_PASSWORD_FILE: stop, nothing changed" >&2; exit 1
    }
  elif [ -n "${RESTIC_PASSWORD:-}" ]; then
    :
  elif [ -t 0 ]; then
    IFS= read -rs -p "Backup password: " restore_pw || restore_pw=
    printf '\n' >&2
    [ -n "$restore_pw" ] || { echo "backup password is empty: stop, nothing changed" >&2; exit 1; }
    restore_pw_file=$(umask 077; mktemp /tmp/senorvps-restic-key.XXXXXX)
    chmod 600 "$restore_pw_file"
    printf '%s\n' "$restore_pw" > "$restore_pw_file"
    restore_pw=
  else
    echo "--restore needs RESTIC_PASSWORD_FILE, RESTIC_PASSWORD, or an interactive terminal: stop, nothing changed" >&2; exit 1
  fi
fi

parse_server_name() {
  [ -r "$1" ] || return 0
  awk -F= '
    /^[[:space:]]*\[/ { exit }
    /^[[:space:]]*name[[:space:]]*=/ {
      v=$2
      sub(/^[[:space:]]*"/, "", v)
      sub(/".*$/, "", v)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
      print v
      exit
    }' "$1" 2>/dev/null || true
}

join_host_tailscale() {
  local mode=$1 ts_host keyfile ts_sock
  ts_host=$hostname_override
  if [ -z "$ts_host" ]; then
    ts_host=$(parse_server_name /nixos/vps/server.toml)
    [ -n "$ts_host" ] || ts_host=$(hostname -s)
  fi
  if pgrep -x tailscaled >/dev/null 2>&1 || [ -S /run/tailscale/tailscaled.sock ]; then
    echo "host tailscaled is active: stop it before joining for the new system so state is isolated" >&2
    exit 1
  fi
  if [ "$mode" = key ]; then
    keyfile=$(umask 077; mktemp /tmp/senorvps-ts-key.XXXXXX)
    ts_key=$keyfile
    chmod 600 "$keyfile"
    cat -- "$ts_authkey_file" > "$keyfile"
    [ -s "$keyfile" ] || { echo "Tailscale auth key file is empty: stop" >&2; exit 1; }
  fi
  mkdir -p /nixos/var/lib/tailscale /nixos/vps /nixos/var/log
  ts_run=$(mktemp -d)
  ts_sock=$ts_run/tailscaled.sock
  "$sys/sw/bin/tailscaled" --statedir=/nixos/var/lib/tailscale --state=/nixos/var/lib/tailscale/tailscaled.state --socket="$ts_sock" > /nixos/var/log/tailscale-join.log 2>&1 < /dev/null &
  ts_pid=$!
  for _ in $(seq 30); do
    kill -0 "$ts_pid" 2>/dev/null || { echo "temporary tailscaled exited before its socket was ready: see /nixos/var/log/tailscale-join.log: stop" >&2; exit 1; }
    [ -S "$ts_sock" ] && break
    sleep 1
  done
  if ! kill -0 "$ts_pid" 2>/dev/null || [ ! -S "$ts_sock" ]; then
    echo "temporary tailscaled did not become ready: see /nixos/var/log/tailscale-join.log: stop" >&2
    exit 1
  fi
  local ts_args=(--socket="$ts_sock" up --hostname="$ts_host")
  if [ "$mode" = key ]; then ts_args+=(--auth-key="file:$keyfile"); fi
  if [ -n "$ts_login_server" ]; then ts_args+=(--login-server="$ts_login_server"); fi
  if [ "$mode" = key ]; then
    timeout 120 "$sys/sw/bin/tailscale" "${ts_args[@]}"
  else
    timeout 600 "$sys/sw/bin/tailscale" "${ts_args[@]}"
  fi
  if [ -n "$ts_login_server" ]; then
    printf '%s\n' "$ts_login_server" > /nixos/vps/tailscale-login-server
    chmod 0644 /nixos/vps/tailscale-login-server
  fi
  touch /nixos/vps/tailscale-joined
  kill "$ts_pid" 2>/dev/null || true
  wait "$ts_pid" 2>/dev/null || true
  ts_pid=
}

[ "$(findmnt -no FSTYPE /)" = ext4 ] || { echo "disk is not ext4: stop, nothing changed"; exit 1; }
# GRUB save_env fails on layered block devices, which can cause rollback boot loops.
disk_ok(){
  local path=$1 src types t
  if [ "$path" = / ]; then src=$(findmnt -no SOURCE /); else src=$(findmnt -no SOURCE --target "$path"); fi
  [ -n "$src" ] || { echo "cannot find disk for $path: stop, nothing changed"; exit 1; }
  types=$(lsblk -no TYPE -s "$src") || { echo "cannot inspect disk for $path: stop, nothing changed"; exit 1; }
  [ -n "$types" ] || { echo "cannot inspect disk for $path: stop, nothing changed"; exit 1; }
  while read -r t; do
    [ -n "$t" ] || continue
    case $t in part|disk) ;; *) echo "$path is on $t ($src): GRUB needs plain partitions, not LVM, RAID or dm-crypt: stop, nothing changed"; exit 1 ;; esac
  done <<< "$types"
}
disk_ok /; disk_ok /boot/grub
need=@NEED_GB@   # pack.sh fills in the seven @...@ values
[ "$(df --output=avail -BG / | tail -1 | tr -dc 0-9)" -ge $need ] || { echo "needs $need GB free: stop, nothing changed"; exit 1; }
[ ! -e /nix ] || [ -e /nix/unpacked ] || { echo "/nix exists already: stop, nothing changed"; exit 1; }
if [ -n "$restore_repo" ]; then
  restore_script=$(dirname "$0")/restore.sh
  if [ ! -f "$restore_script" ] || [ ! -r "$restore_script" ]; then
    restore_tmp=$(mktemp)
    chmod 0700 "$restore_tmp"
    curl -fsS "$pub/restore.sh" -o "$restore_tmp" || { echo "download of restore.sh failed: stop, nothing changed" >&2; exit 1; }
    restore_script=$restore_tmp
  fi
  if [ "$(sha256sum "$restore_script" | cut -d' ' -f1)" != "@RESTORE_SHA256@" ]; then
    echo "restore.sh checksum mismatch: stop, nothing changed" >&2; exit 1
  fi
fi
command -v zstd >/dev/null || { apt-get update -qq; apt-get install -y -qq zstd >/dev/null; }
if [ -e /nix/unpacked ]; then step "system already here"; else step "download system"
  # Unpack beside its final place while the checksum is made. Nothing from it runs before the checksum is right.
  rm -rf /senorvps.part; mkdir /senorvps.part
  got=$(curl -fsS $pub/system.tar.zst | tee >(tar -C /senorvps.part --zstd -xf - >&2 && echo 0 > /senorvps.part/tar-result || echo 1 > /senorvps.part/tar-result) | sha256sum | cut -d' ' -f1) || true   # a failed download fails the check below
  for _ in $(seq 600); do [ -s /senorvps.part/tar-result ] && break; sleep 1; done
  if [ "$got" != "@SYSTEM_SHA256@" ] || [ "$(cat /senorvps.part/tar-result)" != 0 ]; then rm -rf /senorvps.part; echo "download is damaged or not ours: stop, nothing changed"; exit 1; fi
  touch /senorvps.part/nix/unpacked; mv /senorvps.part/nix /nix; rm -rf /senorvps.part; fi
sys=$(cat /nix/first-system); step "unpacked $(basename "$sys")"
"$sys/sw/bin/nix-store" --load-db < /nix/registration
mkdir -p /nix/var/nix/profiles /nix/var/nix/gcroots; ln -sfn "$sys" /nix/var/nix/profiles/system-1-link; ln -sfn system-1-link /nix/var/nix/profiles/system
ln -sfn /nix/var/nix/profiles /nix/var/nix/gcroots/profiles
mkdir -p /nixos/vps/{network,update} /nixos/var/lib/vps/ssh /nixos/etc; ln -sfn /nixos /persist
toml=/nixos/vps/server.toml.new
if [ -n "$server_toml_file" ]; then
  cp -- "$server_toml_file" "$toml" || { rm -f -- "$toml"; echo "copy of server.toml failed: stop" >&2; exit 1; }
else
  curl -fsS "$pub/server.toml" -o "$toml" || { rm -f -- "$toml"; echo "download of server.toml failed: stop"; exit 1; }
  if [ "$(sha256sum "$toml" | cut -d' ' -f1)" != "@TOML_SHA256@" ]; then
    rm -f -- "$toml"; echo "server.toml checksum mismatch: stop" >&2; exit 1
  fi
fi
mv -f -- "$toml" /nixos/vps/server.toml
echo '@RELEASE_KEY@' > /nixos/vps/release.pub
tr -d '\n' < /etc/machine-id > /nixos/etc/machine-id; echo >> /nixos/etc/machine-id
install -m 600 /etc/ssh/ssh_host_ed25519_key /nixos/var/lib/vps/ssh/host_ed25519; install -m 644 /etc/ssh/ssh_host_ed25519_key.pub /nixos/var/lib/vps/ssh/host_ed25519.pub
step "copy network settings"
python3 - > /nixos/vps/network/10-uplink.network <<'P'
import json, os, subprocess as s, sys
ip=lambda *a: json.loads(s.check_output(["ip","-j",*a]))
def route_hop(r, want_dev=None, need_gw=True):
    if not r:
        return None, None
    hops = r.get("nexthops") or [r]
    for h in hops:
        d = h.get("dev") or r.get("dev")
        g = h.get("gateway") or (r.get("gateway") if h is r else None)
        if not d or (want_dev and d != want_dev):
            continue
        if need_gw and not g:
            continue
        return d, g
    return None, None
rs4=ip("-4","route","show","default"); rs6=ip("-6","route","show","default")
r4=rs4[0] if rs4 else None
dev=g4=g6=None; ra=False
if r4:
    dev,g4=route_hop(r4, need_gw=True)
    if not dev:
        print("no usable IPv4 default route gateway: stop", file=sys.stderr)
        sys.exit(1)
    for r in rs6:
        if not route_hop(r, want_dev=dev, need_gw=False)[0]:
            continue
        if r.get("protocol")=="ra":
            ra=True
        else:
            _,g6=route_hop(r, want_dev=dev, need_gw=True)
            if not g6:
                print("IPv6 default route has no gateway: stop", file=sys.stderr)
                sys.exit(1)
        break
else:
    for r in rs6:
        dra=r.get("protocol")=="ra"
        d,g=route_hop(r, need_gw=not dra)
        if d:
            dev,g6,ra=d,(None if dra else g),dra
            break
    if rs6 and not dev:
        print("no usable IPv6 default route gateway: stop", file=sys.stderr)
        sys.exit(1)
if not dev:
    print("no default route found: stop", file=sys.stderr)
    sys.exit(1)
l=ip("addr","show","dev",dev)[0]
print(f"[Match]\nPermanentMACAddress={l['address']}\n\n[Network]\nDHCP=no\nIPv6AcceptRA={'yes' if ra else 'no'}")
for a in l["addr_info"]:
    if a["scope"]=="global": print(f"Address={a['local']}/{a['prefixlen']}")
f="/run/systemd/resolve/resolv.conf"; f=f if os.path.exists(f) else "/etc/resolv.conf"
for d in open(f):
    if d.startswith("nameserver"): print("DNS="+d.split()[1])
if g6: print(f"\n[Route]\nGateway={g6}\nGatewayOnLink=yes")
if g4: print(f"\n[Route]\nGateway={g4}\nGatewayOnLink=yes")
P
if [ -n "$restore_repo" ]; then
  step "restore data"
  if [ -n "$restore_pw_file" ]; then export RESTIC_PASSWORD_FILE=$restore_pw_file; fi
  bash "$restore_script" "$restore_repo"
fi
toml_sha=$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)
if [ "$toml_sha" != "@TOML_SHA256@" ]; then
  step "build system with custom or restored server.toml"
  if ! src_dir=$(readlink -f "$sys/etc/vps/source") || [ ! -d "$src_dir" ]; then
    echo "packed system source is missing: stop" >&2; exit 1
  fi
  rebuilt=$(
    NIX_REMOTE=local \
    NIX_SSL_CERT_FILE="$sys/etc/ssl/certs/ca-certificates.crt" \
    "$sys/sw/bin/nix" --extra-experimental-features "nix-command flakes" build \
      --no-link --print-out-paths --no-write-lock-file \
      --option sandbox false \
      --option build-users-group "" \
      --option substituters "https://cache.nixos.org $pub/channel" \
      "path:$src_dir#nixosConfigurations.${cfg_name}.config.system.build.toplevel" \
      --override-input settings path:/nixos/vps/server.toml
  ) || { echo "rebuild with custom or restored server.toml failed: stop" >&2; exit 1; }
  [ -n "$rebuilt" ] && [ -x "$rebuilt/init" ] || { echo "rebuild with custom or restored server.toml produced no system: stop" >&2; exit 1; }
  sys=$rebuilt
  ln -sfn "$sys" /nix/var/nix/profiles/system-1-link
fi
sha256sum /nixos/vps/server.toml | cut -c1-16 > /nixos/vps/update/toml
if [ "$hostname_explicit" = 1 ]; then
  printf '%s\n' "$hostname_override" > /nixos/vps/tailscale-hostname
  chmod 0644 /nixos/vps/tailscale-hostname
fi
if [ ! -e /nixos/vps/tailscale-joined ]; then
  if [ -n "$ts_authkey_file" ]; then
    step "join Tailscale"
    join_host_tailscale key
  elif [ "$allow_unjoined" -eq 1 ]; then
    step "skip Tailscale join (--allow-unjoined)"
  elif [ -t 0 ]; then
    step "join Tailscale"
    join_host_tailscale interactive
  fi
fi
if [ ! -e /nixos/vps/tailscale-joined ] && [ "$allow_unjoined" -ne 1 ]; then
  join_required
fi
uuid=$(findmnt -no UUID /); bootuuid=$(findmnt -no UUID --target /boot/grub | head -1); bootfs=$(findmnt -no FSTYPE --target /boot/grub | head -1); mkdir -p /run/vps/disk; mountpoint -q /run/vps/disk || mount --bind / /run/vps/disk
sub(){ echo "UUID=$uuid:$1:ext4:X-mount.subdir=$2,noatime"; }
params="rd.systemd.mount-extra=$(sub /sysroot/nix nix) rd.systemd.mount-extra=$(sub /sysroot/persist nixos) systemd.mount-extra=UUID=$uuid:/run/vps/disk:ext4:noatime"
if [ "$(findmnt -no TARGET --target /boot/grub | head -1)" != / ]; then
  mountpoint -q /run/vps/disk/boot || mount --bind /boot /run/vps/disk/boot
  params="$params systemd.mount-extra=UUID=$bootuuid:/run/vps/disk/boot:$bootfs"
fi
printf 'UUID=%s\nGRUBDIR=/run/vps/disk/boot/grub\nPARAMS="%s"\n' "$uuid" "$params" > /nixos/vps/disk.env
step "boot entry"
TRIAL=install DEADLINE=$deadline "$sys/sw/bin/vps-boot" "$sys" trial
grub-editenv /boot/grub/grubenv set vps_try=1; sync
step "ready to restart"; df -h / | tail -1
echo
echo "SenorVPS install finished and ready for its first trial boot."
echo
echo "Trial deadline: ${deadline} s. After reboot, SSH in and run: sudo vps-confirm"
if [ ! -e /nixos/vps/tailscale-joined ]; then
  echo "Tailscale is not joined yet."
fi
echo "After first boot, run: sudo vps-join"
echo "It joins Tailscale if needed and opens T3 Code over HTTPS on the tailnet."
echo "Reclaim old OS disk space once confirmed: sudo vps-finish"
echo "After the first backup, copy /persist/vps/secrets/backup-key off this server, then run: sudo vps-ack-backup-key"
echo "Check status and notices: sudo vps-status"
echo
if [ "$do_reboot" -eq 1 ]; then
  step "rebooting"
  sync
  reboot
else
  echo "Reboot to start the trial system:"
  echo "  reboot"
fi
