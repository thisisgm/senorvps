#!/bin/bash
# One-line installer for a fresh Debian or Ubuntu server: interactive wizard, NixOS trial boot, Tailscale.
set -euo pipefail
t0=$(date +%s)
step() { echo "[$(( $(date +%s) - t0 ))s] $*"; }
die() { echo "install.sh: $*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Interactive by default. Generates server.toml, then installs and prepares a trial boot.

Configuration options:
  --name <name>                     server name (default: sanitized short hostname)
  --timezone <zone>                 time zone (default: detected or UTC)
  --ssh-key <key>                   admin SSH public key, repeatable
  --agent-root                      allow the agent user sudo as root
  --t3-first <version>              initial T3 Code version (default 0.1.17)
  --channel <url>                   update release channel URL (optional)
  --channel-key <key>               Nix cache public key for the channel
  --release-key <key>               minisign release public key (optional)
  --backup-to <repo>                restic repository URL or path (optional)
  --fleet-slot <0..6>               fleet stagger slot (default 0)
  --fleet-peers <csv>               comma-separated fleet peers (optional)

Installer options:
  --server-toml <path>              skip the wizard and use an existing server.toml
  --pub <url>                       delegate to a signed channel installer at <url>
  --flake <ref>                     flake ref for direct build mode
                                    (default github:thisisgm/senorvps/main)
  --tailscale-authkey-file <path>   join Tailscale before reboot with this auth key
  --tailscale-login-server <url>    custom Tailscale control server
  --allow-unjoined                  skip the pre-reboot Tailscale join
  --restore <repo>                  restore a restic backup before building
  --deadline <sec>                  seconds to confirm the first trial boot (default 900)
  --reboot                          reboot after installation
  --no-reboot                       do not reboot after installation (default)
  --dry-run <path>                  write and validate server.toml, then exit (no root)
  -y, --yes                         non-interactive mode using flags and defaults
  -h, --help                        show this help

Environment:
  VPS_NAME, VPS_TIMEZONE, VPS_SSH_KEYS_FILE, SENORVPS_PUB_URL,
  RESTIC_PASSWORD_FILE or RESTIC_PASSWORD for --restore
EOF
}

backup_password_re='.*://[^/@]*:[^/@]*@.*'
name_re='^[a-zA-Z0-9]([a-zA-Z0-9_-]{0,61}[a-zA-Z0-9])?$'
timezone_re='^[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$'
channel_re='^$|^(https?|file)://[^[:space:]'"'"'"]+$'
t3_re='^$|^[0-9]+\.[0-9]+\.[0-9]+([.-][a-zA-Z0-9]+)*$'
key_re='(^|[[:space:]])(ssh-(ed25519|rsa|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh[.]com)[[:space:]]+[A-Za-z0-9+/]+={0,3}([[:space:]].*)?$'

name=${VPS_NAME:-}
timezone=${VPS_TIMEZONE:-}
ssh_keys=()
ssh_keys_explicit=0
agent_root=0
t3_first=0.1.17
channel=
channel_key=
release_key=
backup_to=
fleet_slot=0
fleet_peers_csv=
peers=()
server_toml_file=
pub=${SENORVPS_PUB_URL:-}
flake_ref=github:thisisgm/senorvps/main
ts_authkey_file=${TS_AUTHKEY_FILE:-}
ts_login_server=${TS_LOGIN_SERVER:-}
restore_repo=
deadline=900
do_reboot=0
allow_unjoined=0
assume_yes=0
dry_run=
backup_configured=0
host_arch=
cfg_name=
input_fd=0
tty_src=
reply=
read_ok=1
reply_bool=false
NIX_BIN=
workdir=
toml_tmp=
toml_src=
restore_script=
restore_pw_file=
ts_pid=
ts_key=
ts_run=
script_tmp=
script_dir=
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)
fi

cleanup() {
  if [ -n "$toml_tmp" ]; then rm -f -- "$toml_tmp"; fi
  if [ -n "$restore_pw_file" ]; then rm -f -- "$restore_pw_file"; fi
  if [ -n "$ts_key" ]; then rm -f -- "$ts_key"; fi
  if [ -n "$ts_pid" ] && kill -0 "$ts_pid" 2>/dev/null; then
    kill "$ts_pid" 2>/dev/null || true
    wait "$ts_pid" 2>/dev/null || true
  fi
  if [ -n "$ts_run" ]; then rm -rf -- "$ts_run"; fi
  if [ -n "$script_tmp" ]; then rm -f -- "$script_tmp"; fi
  if [ -n "$workdir" ]; then rm -rf -- "$workdir"; fi
}
trap cleanup EXIT

setup_input() {
  if [ -t 0 ]; then
    input_fd=0
    tty_src=/dev/tty
  elif [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ] && { [ -p /dev/stdin ] || [ -f /dev/stdin ]; }; then
    input_fd=0
    tty_src=
  elif (exec 0</dev/tty) 2>/dev/null; then
    exec 3</dev/tty
    input_fd=3
    tty_src=/dev/tty
  else
    input_fd=0
    tty_src=
  fi
}

prompt_line() {
  local prompt=$1 default=$2
  printf '%s' "$prompt" >&2
  reply=$default
  read_ok=1
  if ! IFS= read -r reply <&"$input_fd"; then
    read_ok=0
    reply=$default
  fi
  if [ -z "$reply" ]; then reply=$default; fi
}

ask_bool() {
  local label=$1 default=$2 suffix answer
  if [ "$default" = true ]; then suffix='[Y/n]'; else suffix='[y/N]'; fi
  while :; do
    prompt_line "$label $suffix " ""
    answer=${reply:-$default}
    case $answer in
      y|Y|yes|YES|true|TRUE|1)
        reply_bool=true
        return 0
        ;;
      n|N|no|NO|false|FALSE|0)
        reply_bool=false
        return 0
        ;;
      *)
        if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid yes/no answer: $answer"; fi
        echo "Answer yes or no." >&2
        ;;
    esac
  done
}

trim_space() {
  local s=$1
  s=${s#"${s%%[![:space:]]*}"}
  s=${s%"${s##*[![:space:]]}"}
  printf '%s' "$s"
}

validate_name() {
  [[ $1 =~ $name_re ]]
}

validate_timezone() {
  [[ $1 =~ $timezone_re ]] && [[ $1 != *..* ]]
}

validate_channel() {
  [[ $1 =~ $channel_re ]]
}

valid_token() {
  local s=$1
  [ -n "$s" ] || return 1
  [[ $s != *$'\n'* && $s != *$'\r'* && $s != *' '* && $s != *$'\t'* && $s != *'"'* && $s != *"'"* ]]
}

validate_backup_to() {
  local s=$1
  [ -z "$s" ] && return 0
  [[ $s != *$'\n'* && $s != *$'\r'* && $s != *' '* && $s != *$'\t'* ]] || return 1
  [[ ! $s =~ $backup_password_re ]]
}

validate_ssh_key() {
  local s=$1
  case $s in \#*) return 1 ;; esac
  [[ $s != *$'\n'* && $s != *$'\r'* ]] || return 1
  [[ $s =~ $key_re ]]
}

key_exists() {
  local candidate=$1 existing
  for existing in "${ssh_keys[@]}"; do
    if [ "$existing" = "$candidate" ]; then return 0; fi
  done
  return 1
}

append_key() {
  local line=$1
  if ! key_exists "$line"; then ssh_keys+=("$line"); fi
}

load_key_file() {
  local file=$1 strict=$2 line cleaned
  [ -r "$file" ] || die "SSH key file is not readable: $file"
  while IFS= read -r line || [ -n "$line" ]; do
    cleaned=$(trim_space "$line")
    case $cleaned in ''|\#*) continue ;; esac
    if validate_ssh_key "$cleaned"; then
      append_key "$cleaned"
    elif [ "$strict" -eq 1 ]; then
      die "invalid SSH public key in $file: $cleaned"
    fi
  done < "$file"
}

auto_detect_keys() {
  local file home
  file=/root/.ssh/authorized_keys
  if [ -r "$file" ]; then load_key_file "$file" 0; fi
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    home=$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)
    if [ -n "$home" ] && [ -r "$home/.ssh/authorized_keys" ]; then
      load_key_file "$home/.ssh/authorized_keys" 0
    fi
  fi
}

sanitize_name() {
  local raw=$1 s
  s=$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g; s/^-\+//; s/-\+$//' || true)
  s=${s:0:63}
  s=${s%-}
  if validate_name "$s"; then printf '%s' "$s"; else printf 'server'; fi
}

detect_timezone() {
  local tz=
  if command -v timedatectl >/dev/null 2>&1; then
    tz=$(timedatectl show -p Timezone --value 2>/dev/null || true)
  fi
  if [ -z "$tz" ] && [ -r /etc/timezone ]; then
    tz=$(head -n 1 /etc/timezone 2>/dev/null || true)
    tz=$(trim_space "$tz")
  fi
  if [ -z "$tz" ]; then tz=UTC; fi
  printf '%s' "$tz"
}

validate_peer() {
  local p=$1 port host octet
  [[ $p != *$'\n'* && $p != *$'\r'* && $p != *' '* && $p != *$'\t'* ]] || return 1
  if [[ $p == \[* ]]; then
    [[ $p =~ ^\[[0-9A-Fa-f:]+\](:[0-9]{1,5})?$ ]] || return 1
  else
    [[ $p =~ ^([A-Za-z0-9][A-Za-z0-9.-]*|[0-9]{1,3}(\.[0-9]{1,3}){3})(:[0-9]{1,5})?$ ]] || return 1
    host=${p%%:*}
    if [[ $host =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      local IFS=.
      for octet in $host; do
        if [ "$((10#$octet))" -gt 255 ]; then return 1; fi
      done
    fi
  fi
  if [[ $p =~ :([0-9]{1,5})$ ]]; then
    port=${BASH_REMATCH[1]}
    port=$((10#$port))
    if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then return 1; fi
  fi
}

parse_peers() {
  local csv=$1 item
  local -a raw_peers=()
  local -a parsed=()
  [ -n "$csv" ] || { peers=(); return 0; }
  case $csv in
    *,|,*|*,,*)
      echo "empty entry in fleet peers: $csv" >&2
      return 1
      ;;
  esac
  IFS=',' read -r -a raw_peers <<< "$csv"
  for item in "${raw_peers[@]}"; do
    item=$(trim_space "$item")
    if [ -z "$item" ]; then
      echo "empty entry in fleet peers: $csv" >&2
      return 1
    fi
    if ! validate_peer "$item"; then
      echo "invalid fleet peer: $item" >&2
      return 1
    fi
    parsed+=("$item")
  done
  peers=("${parsed[@]}")
}

toml_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  s=${s//$'\r'/\\r}
  s=${s//$'\n'/\\n}
  printf '%s' "$s"
}

validate_toml_file() {
  local file=$1
  [ -r "$file" ] || die "server.toml is not readable: $file"
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import tomllib' >/dev/null 2>&1; then
    python3 - "$file" <<'PY' || die "server.toml validation failed: $file"
import re, sys, tomllib

def bad(message):
    print("server.toml: " + message, file=sys.stderr)
    sys.exit(1)

try:
    with open(sys.argv[1], "rb") as fh:
        data = tomllib.load(fh)
except Exception as exc:
    bad("cannot parse TOML: " + str(exc))

name = data.get("name")
if not isinstance(name, str) or not re.match(r"^[A-Za-z0-9]([A-Za-z0-9_-]{0,61}[A-Za-z0-9])?$", name):
    bad("name is missing or invalid")
tz = data.get("timezone", "UTC")
if not isinstance(tz, str) or not re.match(r"^[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$", tz) or ".." in tz:
    bad("timezone is invalid")
admin = data.get("admin", {})
keys = admin.get("ssh_keys") if isinstance(admin, dict) else None
if not isinstance(keys, list) or not keys:
    bad("admin.ssh_keys needs at least one key")
key_re = re.compile(r"(^|[ \t])(ssh-(ed25519|rsa|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh[.]com)[ \t]+[A-Za-z0-9+/]+={0,3}([ \t].*)?$")
for key in keys:
    if not isinstance(key, str) or "\n" in key or "\r" in key or not key_re.search(key):
        bad("admin.ssh_keys contains an invalid key")
agents = data.get("agents", {})
if isinstance(agents, dict):
    root = agents.get("root", False)
    if not isinstance(root, bool):
        bad("agents.root must be true or false")
    t3 = agents.get("t3_first", "")
    if not isinstance(t3, str) or not re.match(r"^$|^[0-9]+\.[0-9]+\.[0-9]+([.-][a-zA-Z0-9]+)*$", t3):
        bad("agents.t3_first is invalid")
updates = data.get("updates", {})
if isinstance(updates, dict):
    channel = updates.get("channel", "")
    ukeys = updates.get("keys", [])
    if not isinstance(channel, str) or not re.match(r"^$|^(https?|file)://[^\s'\"]+$", channel):
        bad("updates.channel is invalid")
    if not isinstance(ukeys, list) or any((not isinstance(k, str)) or "\n" in k or "\r" in k for k in ukeys):
        bad("updates.keys is invalid")
    if channel and not ukeys:
        bad("updates.channel requires at least one public key in updates.keys")
backup = data.get("backup", {})
if isinstance(backup, dict):
    dest = backup.get("to", "")
    if not isinstance(dest, str) or "\n" in dest or "\r" in dest:
        bad("backup.to is invalid")
    if re.match(r".*://[^/@]*:[^/@]*@.*", dest):
        bad("backup.to holds a password that agents could read. Put it in /persist/vps/secrets/backup.env, for example RESTIC_REST_PASSWORD=...")
fleet = data.get("fleet", {})
if isinstance(fleet, dict):
    slot = fleet.get("slot", 0)
    if not isinstance(slot, int) or isinstance(slot, bool) or slot < 0 or slot > 6:
        bad("fleet.slot must be between 0 and 6")
    fpeers = fleet.get("peers", [])
    if not isinstance(fpeers, list) or any(not isinstance(p, str) for p in fpeers):
        bad("fleet.peers must be a list of strings")
PY
  fi
}

write_toml() {
  local out=$1 value
  {
    printf 'name = "%s"\n' "$(toml_escape "$name")"
    printf 'timezone = "%s"\n' "$(toml_escape "$timezone")"
    printf '\n[admin]\nssh_keys = [\n'
    for value in "${ssh_keys[@]}"; do
      printf '  "%s",\n' "$(toml_escape "$value")"
    done
    printf ']\n'
    printf '\n[agents]\n'
    if [ "$agent_root" -eq 1 ]; then
      printf 'root = true\n'
    else
      printf 'root = false\n'
    fi
    printf 't3_first = "%s"\n' "$(toml_escape "$t3_first")"
    printf '\n[updates]\nwindow = "04:00"\n'
    printf 'channel = "%s"\n' "$(toml_escape "$channel")"
    printf 'keys = [\n'
    if [ -n "$channel_key" ]; then
      printf '  "%s",\n' "$(toml_escape "$channel_key")"
    fi
    printf ']\n'
    printf '\n[backup]\nat = "03:30"\n'
    printf 'to = "%s"\n' "$(toml_escape "$backup_to")"
    printf '\n[fleet]\nslot = %s\npeers = [\n' "$fleet_slot"
    for value in "${peers[@]}"; do
      printf '  "%s",\n' "$(toml_escape "$value")"
    done
    printf ']\n'
  } > "$out"
}

copy_atomic() {
  local src=$1 out=$2 dir tmp
  dir=$(dirname "$out")
  [ -d "$dir" ] || die "output directory does not exist: $dir"
  tmp=$(umask 077; mktemp "$dir/.server.toml.XXXXXX") || die "cannot create temporary file in $dir"
  toml_tmp=$tmp
  cp -- "$src" "$tmp" || die "cannot copy server.toml to $out"
  chmod 0600 "$tmp"
  mv -f -- "$tmp" "$out" || die "cannot write $out"
  toml_tmp=
}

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

disk_ok() {
  local path=$1 src types t
  if [ "$path" = / ]; then src=$(findmnt -no SOURCE /); else src=$(findmnt -no SOURCE --target "$path"); fi
  [ -n "$src" ] || die "cannot find disk for $path: stop, nothing changed"
  types=$(lsblk -no TYPE -s "$src") || die "cannot inspect disk for $path: stop, nothing changed"
  [ -n "$types" ] || die "cannot inspect disk for $path: stop, nothing changed"
  while read -r t; do
    [ -n "$t" ] || continue
    case $t in
      part|disk) ;;
      *) die "$path is on $t ($src): GRUB needs plain partitions, not LVM, RAID or dm-crypt: stop, nothing changed" ;;
    esac
  done <<< "$types"
}

direct_preflight() {
  [ "$(id -u)" -eq 0 ] || die "install.sh must run as root (use sudo)"
  [ "$(uname -s)" = Linux ] || die "install.sh must run on Linux"
  host_arch=$(uname -m)
  case $host_arch in
    x86_64) cfg_name=server ;;
    aarch64) cfg_name=server-aarch64 ;;
    *) die "unsupported architecture: $host_arch (need x86_64 or aarch64)" ;;
  esac
  command -v findmnt >/dev/null 2>&1 || die "findmnt is required"
  command -v lsblk >/dev/null 2>&1 || die "lsblk is required"
  [ "$(findmnt -no FSTYPE /)" = ext4 ] || die "disk is not ext4: stop, nothing changed"
  [ -d /boot/grub ] || die "/boot/grub not found: stop, nothing changed"
  disk_ok /
  disk_ok /boot/grub
  local free
  free=$(df --output=avail -BG / | tail -n 1 | tr -dc 0-9)
  [ -n "$free" ] && [ "$free" -ge 10 ] || die "needs 10 GB free: stop, nothing changed"
  if [ -e /nix ] && [ ! -e /nix/unpacked ] && [ ! -e /nix/.senorvps-bootstrap ]; then
    die "/nix exists already: stop, nothing changed"
  fi
}

ensure_prereqs() {
  local pkgs=() c
  for c in curl xz python3 ssh-keygen grub-editenv tar pgrep ip; do
    if ! command -v "$c" >/dev/null 2>&1; then
      case $c in
        curl) pkgs+=(curl) ;;
        xz) pkgs+=(xz-utils) ;;
        python3) pkgs+=(python3) ;;
        ssh-keygen) pkgs+=(openssh-client) ;;
        grub-editenv) pkgs+=(grub-common) ;;
        tar) pkgs+=(tar) ;;
        pgrep) pkgs+=(procps) ;;
        ip) pkgs+=(iproute2) ;;
      esac
    fi
  done
  if [ ! -e /etc/ssl/certs/ca-certificates.crt ]; then pkgs+=(ca-certificates); fi
  if [ "${#pkgs[@]}" -gt 0 ]; then
    command -v apt-get >/dev/null 2>&1 || die "missing host tools (${pkgs[*]}) and apt-get is not available"
    step "install host tools: ${pkgs[*]}"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq || die "apt-get update failed"
    apt-get install -y -qq "${pkgs[@]}" >/dev/null || die "apt-get install failed"
  fi
}

ensure_nix() {
  local nix_bin p tmp
  nix_bin=
  tmp=
  if command -v nix >/dev/null 2>&1; then
    nix_bin=$(command -v nix)
  elif [ -x /root/.nix-profile/bin/nix ]; then
    nix_bin=/root/.nix-profile/bin/nix
  elif [ -e /nix/unpacked ] && [ -s /nix/first-system ]; then
    local packed=
    packed=$(cat /nix/first-system)
    if [ -x "$packed/sw/bin/nix" ]; then nix_bin="$packed/sw/bin/nix"; fi
  fi
  if [ -z "$nix_bin" ]; then
    step "install Nix (single-user)"
    tmp=$(mktemp -d) || die "cannot create temporary directory"
    if ! curl -fsSL https://nixos.org/nix/install -o "$tmp/install-nix.sh"; then
      rm -rf -- "$tmp"
      die "download of the Nix installer failed"
    fi
    if ! HOME=/root USER=root sh "$tmp/install-nix.sh" --no-daemon --yes --no-channel-add --no-modify-profile < /dev/null; then
      rm -rf -- "$tmp"
      die "Nix installation failed"
    fi
    rm -rf -- "$tmp"
    for p in /root/.nix-profile/bin/nix /root/.local/state/nix/profile/bin/nix /nix/var/nix/profiles/default/bin/nix /nix/var/nix/profiles/per-user/root/profile/bin/nix; do
      if [ -x "$p" ]; then
        nix_bin=$p
        break
      fi
    done
    if [ -z "$nix_bin" ]; then
      nix_bin=$(find /nix/store -maxdepth 3 -path '*-nix-*/bin/nix' -type f 2>/dev/null | head -n 1 || true)
    fi
    [ -n "$nix_bin" ] || die "Nix installation finished but the nix binary was not found"
    touch /nix/.senorvps-bootstrap
  fi
  NIX_BIN=$nix_bin
  PATH="$(dirname "$NIX_BIN"):$PATH"
  export PATH
}

build_system() {
  local cfg=$1 out=
  if ! out=$(
    NIX_REMOTE=local \
    NIX_SSL_CERT_FILE="${NIX_SSL_CERT_FILE:-/etc/ssl/certs/ca-certificates.crt}" \
    "$NIX_BIN" --extra-experimental-features "nix-command flakes" build \
      --no-link --print-out-paths --no-write-lock-file \
      --option sandbox false \
      --option build-users-group "" \
      --option substituters "https://cache.nixos.org" \
      --option trusted-public-keys "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=" \
      "${flake_ref}#nixosConfigurations.${cfg}.config.system.build.toplevel" \
      --override-input settings "path:/nixos/vps/server.toml"
  ); then
    die "system build failed: stop"
  fi
  out=$(printf '%s\n' "$out" | tail -n 1)
  [ -n "$out" ] && [ -x "$out/init" ] || die "system build produced no usable system"
  printf '%s' "$out"
}

copy_network_config() {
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
  chmod 0644 /nixos/vps/network/10-uplink.network
}

join_required() {
  die "Tailscale join is required so SSH is reachable after reboot; pass --tailscale-authkey-file <path> or run interactively, or pass --allow-unjoined for console-only testing"
}

join_host_tailscale() {
  local mode=$1 sys=$2 ts_host keyfile ts_sock
  ts_host=$(parse_server_name /nixos/vps/server.toml)
  [ -n "$ts_host" ] || ts_host=$(hostname -s)
  if pgrep -x tailscaled >/dev/null 2>&1 || [ -S /run/tailscale/tailscaled.sock ]; then
    die "host tailscaled is active: stop it before joining for the new system so state is isolated"
  fi
  if [ "$mode" = key ]; then
    [ -r "$ts_authkey_file" ] || die "Tailscale auth key file not readable: $ts_authkey_file"
    keyfile=$(umask 077; mktemp /tmp/senorvps-ts-key.XXXXXX) || die "cannot create temporary key file"
    ts_key=$keyfile
    chmod 600 "$keyfile"
    cat -- "$ts_authkey_file" > "$keyfile"
    [ -s "$keyfile" ] || die "Tailscale auth key file is empty: stop"
  fi
  mkdir -p /nixos/var/lib/tailscale /nixos/vps /nixos/var/log
  ts_run=$(mktemp -d) || die "cannot create temporary directory"
  ts_sock=$ts_run/tailscaled.sock
  "$sys/sw/bin/tailscaled" --statedir=/nixos/var/lib/tailscale --state=/nixos/var/lib/tailscale/tailscaled.state --socket="$ts_sock" > /nixos/var/log/tailscale-join.log 2>&1 < /dev/null &
  ts_pid=$!
  local ready=0
  for _ in $(seq 30); do
    if ! kill -0 "$ts_pid" 2>/dev/null; then
      die "temporary tailscaled exited before its socket was ready: see /nixos/var/log/tailscale-join.log: stop"
    fi
    if [ -S "$ts_sock" ]; then
      ready=1
      break
    fi
    sleep 1
  done
  if [ "$ready" -ne 1 ] || [ ! -S "$ts_sock" ]; then
    die "temporary tailscaled did not become ready: see /nixos/var/log/tailscale-join.log: stop"
  fi
  local ts_args=(--socket="$ts_sock" up --hostname="$ts_host")
  if [ "$mode" = key ]; then ts_args+=(--auth-key="file:$keyfile"); fi
  if [ -n "$ts_login_server" ]; then ts_args+=(--login-server="$ts_login_server"); fi
  if [ "$mode" = key ]; then
    if ! timeout 120 "$sys/sw/bin/tailscale" "${ts_args[@]}" < /dev/null; then
      die "Tailscale join failed: stop"
    fi
  else
    if [ -z "$tty_src" ]; then join_required; fi
    if ! timeout 600 "$sys/sw/bin/tailscale" "${ts_args[@]}" < "$tty_src"; then
      die "Tailscale join failed: stop"
    fi
  fi
  if [ -n "$ts_login_server" ]; then
    printf '%s\n' "$ts_login_server" > /nixos/vps/tailscale-login-server
    chmod 0644 /nixos/vps/tailscale-login-server
  fi
  touch /nixos/vps/tailscale-joined
  kill "$ts_pid" 2>/dev/null || true
  wait "$ts_pid" 2>/dev/null || true
  ts_pid=
  rm -rf -- "$ts_run"
  ts_run=
}

prepare_restore_password() {
  local pw=
  if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
    [ -r "$RESTIC_PASSWORD_FILE" ] && [ -s "$RESTIC_PASSWORD_FILE" ] || die "backup password file is not readable or empty: $RESTIC_PASSWORD_FILE"
  elif [ -n "${RESTIC_PASSWORD:-}" ]; then
    :
  else
    printf 'Backup password: ' >&2
    if ! IFS= read -rs pw <&"$input_fd" && [ -z "$pw" ]; then
      die "--restore needs RESTIC_PASSWORD_FILE, RESTIC_PASSWORD, or an interactive terminal"
    fi
    printf '\n' >&2
    [ -n "$pw" ] || die "backup password is empty: stop, nothing changed"
    restore_pw_file=$(umask 077; mktemp /tmp/senorvps-restic-key.XXXXXX) || die "cannot create temporary password file"
    chmod 600 "$restore_pw_file"
    printf '%s\n' "$pw" > "$restore_pw_file"
    pw=
    export RESTIC_PASSWORD_FILE="$restore_pw_file"
  fi
}

fetch_restore_script() {
  restore_script=$workdir/restore.sh
  if [ -n "$script_dir" ] && [ -r "$script_dir/host/restore.sh" ]; then
    cp -- "$script_dir/host/restore.sh" "$restore_script"
  else
    curl -fsSL https://raw.githubusercontent.com/thisisgm/senorvps/main/host/restore.sh -o "$restore_script" || die "download of restore.sh failed: stop"
  fi
  chmod 0700 "$restore_script"
}

direct_install() {
  local sys toml_before toml_after mid keydir uuid bootuuid bootfs params sub_nix sub_persist
  if [ -z "$host_arch" ]; then
    host_arch=$(uname -m)
    case $host_arch in
      x86_64) cfg_name=server ;;
      aarch64) cfg_name=server-aarch64 ;;
      *) die "unsupported architecture: $host_arch" ;;
    esac
  fi
  ensure_prereqs
  ensure_nix
  if [ -e /persist ] && [ ! -L /persist ]; then die "/persist exists already: stop, nothing changed"; fi
  if [ -L /persist ] && [ "$(readlink -f /persist || true)" != /nixos ]; then die "/persist points somewhere else: stop, nothing changed"; fi
  mkdir -p /nixos/vps/network /nixos/vps/update /nixos/var/lib/vps/ssh /nixos/var/lib/tailscale /nixos/var/log /nixos/etc
  if [ ! -e /persist ]; then ln -sfn /nixos /persist; fi
  cp -- "$toml_src" /nixos/vps/server.toml || die "cannot copy server.toml: stop"
  if [ -n "$release_key" ]; then
    printf '%s\n' "$release_key" > /nixos/vps/release.pub
  elif [ ! -e /nixos/vps/release.pub ]; then
    : > /nixos/vps/release.pub
  fi
  chmod 0644 /nixos/vps/release.pub
  mid=
  if [ -r /etc/machine-id ]; then mid=$(tr -d '\n' < /etc/machine-id); fi
  if [ -z "$mid" ]; then mid=$(tr -d '-' < /proc/sys/kernel/random/uuid); fi
  printf '%s\n' "$mid" > /nixos/etc/machine-id
  keydir=/nixos/var/lib/vps/ssh
  if [ -s /etc/ssh/ssh_host_ed25519_key ] && [ -r /etc/ssh/ssh_host_ed25519_key.pub ]; then
    install -m 600 /etc/ssh/ssh_host_ed25519_key "$keydir/host_ed25519"
    install -m 644 /etc/ssh/ssh_host_ed25519_key.pub "$keydir/host_ed25519.pub"
  else
    rm -f -- "$keydir/host_ed25519" "$keydir/host_ed25519.pub"
    ssh-keygen -q -t ed25519 -N "" -C senorvps -f "$keydir/host_ed25519" || die "cannot generate SSH host key: stop"
    chmod 600 "$keydir/host_ed25519"
    chmod 644 "$keydir/host_ed25519.pub"
  fi
  copy_network_config
  toml_before=$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)
  step "build system"
  sys=$(build_system "$cfg_name") || die "system build failed: stop"
  printf '%s\n' "$sys" > /nix/first-system
  mkdir -p /nix/var/nix/profiles /nix/var/nix/gcroots
  ln -sfn "$sys" /nix/var/nix/profiles/system-1-link
  ln -sfn system-1-link /nix/var/nix/profiles/system
  ln -sfn /nix/var/nix/profiles /nix/var/nix/gcroots/profiles
  if [ -n "$restore_repo" ]; then
    step "restore data"
    prepare_restore_password
    fetch_restore_script
    bash "$restore_script" "$restore_repo" || die "restore failed: stop"
    toml_after=$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)
    if [ "$toml_after" != "$toml_before" ]; then
      validate_toml_file /nixos/vps/server.toml
      step "rebuild system with restored server.toml"
      sys=$(build_system "$cfg_name") || die "rebuild with restored server.toml failed: stop"
      printf '%s\n' "$sys" > /nix/first-system
      ln -sfn "$sys" /nix/var/nix/profiles/system-1-link
      ln -sfn system-1-link /nix/var/nix/profiles/system
    fi
  fi
  sha256sum /nixos/vps/server.toml | cut -c1-16 > /nixos/vps/update/toml
  if [ ! -e /nixos/vps/tailscale-joined ]; then
    if [ -n "$ts_authkey_file" ]; then
      step "join Tailscale"
      join_host_tailscale key "$sys"
    elif [ "$allow_unjoined" -eq 1 ]; then
      step "skip Tailscale join (--allow-unjoined)"
    else
      step "join Tailscale"
      join_host_tailscale interactive "$sys"
    fi
  fi
  if [ ! -e /nixos/vps/tailscale-joined ] && [ "$allow_unjoined" -ne 1 ]; then
    join_required
  fi
  uuid=$(findmnt -no UUID /)
  bootuuid=$(findmnt -no UUID --target /boot/grub | head -1)
  bootfs=$(findmnt -no FSTYPE --target /boot/grub | head -1)
  mkdir -p /run/vps/disk
  mountpoint -q /run/vps/disk || mount --bind / /run/vps/disk
  sub_nix="UUID=$uuid:/sysroot/nix:ext4:X-mount.subdir=nix,noatime"
  sub_persist="UUID=$uuid:/sysroot/persist:ext4:X-mount.subdir=nixos,noatime"
  params="rd.systemd.mount-extra=$sub_nix rd.systemd.mount-extra=$sub_persist systemd.mount-extra=UUID=$uuid:/run/vps/disk:ext4:noatime"
  if [ "$(findmnt -no TARGET --target /boot/grub | head -1)" != / ]; then
    mountpoint -q /run/vps/disk/boot || mount --bind /boot /run/vps/disk/boot
    params="$params systemd.mount-extra=UUID=$bootuuid:/run/vps/disk/boot:$bootfs"
  fi
  printf 'UUID=%s\nGRUBDIR=/run/vps/disk/boot/grub\nPARAMS="%s"\n' "$uuid" "$params" > /nixos/vps/disk.env
  step "boot entry"
  TRIAL=install DEADLINE="$deadline" "$sys/sw/bin/vps-boot" "$sys" trial
  grub-editenv /boot/grub/grubenv set vps_try=1
  sync
  step "ready to restart"
  df -h / | tail -1
  echo
  echo "SenorVPS install finished and ready for its first trial boot."
  echo
  echo "Trial deadline: ${deadline} s. After reboot, SSH in and run: sudo vps-confirm"
  if [ ! -e /nixos/vps/tailscale-joined ]; then echo "Tailscale is not joined yet."; fi
  echo "After first boot, run these steps:"
  echo "  sudo vps-confirm"
  echo "  sudo vps-join"
  echo "  sudo vps-status"
  echo "Reclaim old OS disk space once confirmed: sudo vps-finish"
  if [ "$backup_configured" -eq 1 ]; then
    echo "After the first backup, save /persist/vps/secrets/backup-key off this server, then run: sudo vps-ack-backup-key"
  fi
  echo
  if [ "$do_reboot" -eq 1 ]; then
    step "rebooting"
    sync
    reboot
  else
    echo "Reboot to start the trial system:"
    echo "  sudo reboot"
  fi
}

while [ $# -gt 0 ]; do
  case $1 in
    -h|--help)
      usage
      exit 0
      ;;
    --name)
      [ $# -ge 2 ] || die "--name needs a value"
      name=$2
      shift 2
      ;;
    --name=*) name=${1#*=}; shift ;;
    --timezone)
      [ $# -ge 2 ] || die "--timezone needs a value"
      timezone=$2
      shift 2
      ;;
    --timezone=*) timezone=${1#*=}; shift ;;
    --ssh-key)
      [ $# -ge 2 ] || die "--ssh-key needs a value"
      key_val=$2
      validate_ssh_key "$key_val" || die "invalid SSH public key: $key_val"
      append_key "$key_val"
      ssh_keys_explicit=1
      shift 2
      ;;
    --ssh-key=*)
      key_val=${1#*=}
      validate_ssh_key "$key_val" || die "invalid SSH public key: $key_val"
      append_key "$key_val"
      ssh_keys_explicit=1
      shift
      ;;
    --agent-root) agent_root=1; shift ;;
    --t3-first)
      [ $# -ge 2 ] || die "--t3-first needs a value"
      t3_first=$2
      shift 2
      ;;
    --t3-first=*) t3_first=${1#*=}; shift ;;
    --channel)
      [ $# -ge 2 ] || die "--channel needs a value"
      channel=$2
      shift 2
      ;;
    --channel=*) channel=${1#*=}; shift ;;
    --channel-key)
      [ $# -ge 2 ] || die "--channel-key needs a value"
      channel_key=$2
      shift 2
      ;;
    --channel-key=*) channel_key=${1#*=}; shift ;;
    --release-key)
      [ $# -ge 2 ] || die "--release-key needs a value"
      release_key=$2
      shift 2
      ;;
    --release-key=*) release_key=${1#*=}; shift ;;
    --backup-to)
      [ $# -ge 2 ] || die "--backup-to needs a value"
      backup_to=$2
      shift 2
      ;;
    --backup-to=*) backup_to=${1#*=}; shift ;;
    --fleet-slot)
      [ $# -ge 2 ] || die "--fleet-slot needs a value"
      fleet_slot=$2
      shift 2
      ;;
    --fleet-slot=*) fleet_slot=${1#*=}; shift ;;
    --fleet-peers)
      [ $# -ge 2 ] || die "--fleet-peers needs a value"
      fleet_peers_csv=$2
      shift 2
      ;;
    --fleet-peers=*) fleet_peers_csv=${1#*=}; shift ;;
    --server-toml)
      [ $# -ge 2 ] || die "--server-toml needs a value"
      server_toml_file=$2
      shift 2
      ;;
    --server-toml=*) server_toml_file=${1#*=}; shift ;;
    --pub)
      [ $# -ge 2 ] || die "--pub needs a value"
      pub=$2
      shift 2
      ;;
    --pub=*) pub=${1#*=}; shift ;;
    --flake)
      [ $# -ge 2 ] || die "--flake needs a value"
      flake_ref=$2
      shift 2
      ;;
    --flake=*) flake_ref=${1#*=}; shift ;;
    --tailscale-authkey-file)
      [ $# -ge 2 ] || die "--tailscale-authkey-file needs a value"
      ts_authkey_file=$2
      shift 2
      ;;
    --tailscale-authkey-file=*) ts_authkey_file=${1#*=}; shift ;;
    --tailscale-login-server)
      [ $# -ge 2 ] || die "--tailscale-login-server needs a value"
      ts_login_server=$2
      shift 2
      ;;
    --tailscale-login-server=*) ts_login_server=${1#*=}; shift ;;
    --allow-unjoined) allow_unjoined=1; shift ;;
    --restore)
      [ $# -ge 2 ] || die "--restore needs a value"
      restore_repo=$2
      shift 2
      ;;
    --restore=*) restore_repo=${1#*=}; shift ;;
    --deadline)
      [ $# -ge 2 ] || die "--deadline needs a value"
      deadline=$2
      shift 2
      ;;
    --deadline=*) deadline=${1#*=}; shift ;;
    --reboot) do_reboot=1; shift ;;
    --no-reboot) do_reboot=0; shift ;;
    --dry-run)
      [ $# -ge 2 ] || die "--dry-run needs a value"
      dry_run=$2
      shift 2
      ;;
    --dry-run=*) dry_run=${1#*=}; shift ;;
    -y|--yes) assume_yes=1; shift ;;
    *) die "unknown option: $1 (use --help)" ;;
  esac
done

setup_input

if [ -n "${VPS_SSH_KEYS_FILE:-}" ]; then
  load_key_file "$VPS_SSH_KEYS_FILE" 1
  ssh_keys_explicit=1
fi

if [ -n "$server_toml_file" ] && [ -n "$restore_repo" ]; then
  die "--server-toml cannot be combined with --restore"
fi
if [ -n "$server_toml_file" ] && [ ! -r "$server_toml_file" ]; then
  die "server.toml file not readable: $server_toml_file"
fi
if [ -n "$server_toml_file" ] && [ "$assume_yes" -eq 0 ]; then
  : # existing server.toml skips the wizard
fi
if [ -n "$pub" ] && ! validate_channel "$pub"; then
  die "--pub must be an http, https, or file URL: $pub"
fi
if [ -z "$flake_ref" ] || [[ $flake_ref == *[[:space:]]* ]]; then
  die "--flake must be a non-empty flake reference"
fi
if ! [[ $deadline =~ ^[1-9][0-9]*$ ]]; then
  die "deadline must be a positive integer: $deadline"
fi
if [ -n "$ts_authkey_file" ] && [ ! -r "$ts_authkey_file" ]; then
  die "Tailscale auth key file not readable: $ts_authkey_file"
fi
if [ -n "$ts_login_server" ] && ! valid_token "$ts_login_server"; then
  die "--tailscale-login-server must be a single token or URL"
fi
if [ -n "$restore_repo" ] && ! valid_token "$restore_repo"; then
  die "--restore must be a single repository URL or path"
fi
if [ -n "$dry_run" ]; then
  [ -n "$dry_run" ] || die "--dry-run needs an output path"
  if [ -d "$dry_run" ]; then die "--dry-run path is a directory: $dry_run"; fi
fi

if [ -z "$dry_run" ]; then
  if [ -n "$pub" ]; then
    [ "$(id -u)" -eq 0 ] || die "install.sh must run as root (use sudo)"
  else
    direct_preflight
  fi
fi

workdir=$(mktemp -d) || die "cannot create temporary directory"

if [ -n "$server_toml_file" ]; then
  validate_toml_file "$server_toml_file"
  toml_src=$server_toml_file
else
  if [ -n "$name" ]; then
    validate_name "$name" || die "invalid server name: $name"
  else
    name=$(sanitize_name "$(hostname -s 2>/dev/null || echo server)")
  fi
  if [ -n "$timezone" ]; then
    validate_timezone "$timezone" || die "invalid timezone: $timezone"
  else
    timezone=$(detect_timezone)
    validate_timezone "$timezone" || timezone=UTC
  fi
  if [ "$ssh_keys_explicit" -eq 0 ]; then auto_detect_keys; fi
  if [ "$assume_yes" -eq 0 ]; then
    echo "SenorVPS setup" >&2
    while :; do
      prompt_line "Server name [$name]: " "$name"
      if validate_name "$reply"; then
        name=$reply
        break
      fi
      if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid server name: $reply"; fi
      echo "Invalid server name. Use letters, digits, hyphens, or underscores." >&2
    done
    while :; do
      prompt_line "Timezone [$timezone]: " "$timezone"
      if validate_timezone "$reply"; then
        timezone=$reply
        break
      fi
      if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid timezone: $reply"; fi
      echo "Invalid timezone. Use a name like Europe/Berlin or UTC." >&2
    done
    if [ "${#ssh_keys[@]}" -eq 0 ]; then
      echo "Admin SSH keys: none found." >&2
    else
      echo "Admin SSH keys: found ${#ssh_keys[@]} key(s)." >&2
    fi
    while :; do
      if [ "${#ssh_keys[@]}" -eq 0 ]; then
        printf 'Paste an admin SSH public key: ' >&2
      else
        printf 'Press Enter to keep %d admin SSH key(s), or paste another: ' "${#ssh_keys[@]}" >&2
      fi
      if ! IFS= read -r key_line <&"$input_fd"; then
        if [ "${#ssh_keys[@]}" -eq 0 ]; then die "at least one admin SSH public key is required"; fi
        break
      fi
      key_line=$(trim_space "$key_line")
      if [ -z "$key_line" ]; then
        if [ "${#ssh_keys[@]}" -eq 0 ]; then die "at least one admin SSH public key is required"; fi
        break
      fi
      validate_ssh_key "$key_line" || die "invalid SSH public key: $key_line"
      append_key "$key_line"
      echo "Added admin SSH key (${#ssh_keys[@]} total)." >&2
    done
    agent_default=false
    if [ "$agent_root" -eq 1 ]; then agent_default=true; fi
    ask_bool "Allow the agent user sudo as root?" "$agent_default"
    if [ "$reply_bool" = true ]; then agent_root=1; else agent_root=0; fi
    while :; do
      prompt_line "Initial T3 Code version [$t3_first]: " "$t3_first"
      if [[ $reply =~ $t3_re ]]; then
        t3_first=$reply
        break
      fi
      if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid T3 Code version: $reply"; fi
      echo "Invalid version. Use a version like 0.1.17 or leave empty." >&2
    done
    while :; do
      prompt_line "Update channel URL (optional, Enter to skip) [${channel:-}]: " "$channel"
      if validate_channel "$reply"; then
        channel=$reply
        break
      fi
      if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid update channel URL: $reply"; fi
      echo "Invalid URL. Use http://, https://, or file://." >&2
    done
    if [ -n "$channel" ]; then
      while :; do
        if [ -n "$channel_key" ]; then
          prompt_line "Cache public key (Enter to keep current): " "$channel_key"
        else
          prompt_line "Cache public key: " ""
        fi
        if valid_token "$reply"; then
          channel_key=$reply
          break
        fi
        if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then
          die "updates.channel requires at least one public key in updates.keys"
        fi
        echo "A cache public key is required when a channel is set." >&2
      done
      prompt_line "Minisign release public key (optional, Enter to skip): " "$release_key"
      if [ -n "$reply" ] && ! valid_token "$reply"; then die "invalid release public key: $reply"; fi
      release_key=$reply
    fi
    while :; do
      prompt_line "Backup target (optional restic repo, Enter to skip): " "$backup_to"
      if [[ $reply =~ $backup_password_re ]]; then
        die "backup.to holds a password that agents could read. Put it in /persist/vps/secrets/backup.env, for example RESTIC_REST_PASSWORD=..."
      fi
      if validate_backup_to "$reply"; then
        backup_to=$reply
        break
      fi
      if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid backup target: $reply"; fi
      echo "Invalid backup target. Use a single repository URL or path without spaces." >&2
    done
    while :; do
      prompt_line "Fleet slot (0..6) [$fleet_slot]: " "$fleet_slot"
      if [[ $reply =~ ^[0-6]$ ]]; then
        fleet_slot=$reply
        break
      fi
      if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid fleet slot: $reply"; fi
      echo "Fleet slot must be an integer from 0 to 6." >&2
    done
    while :; do
      prompt_line "Fleet peers (comma-separated, optional) [${fleet_peers_csv:-}]: " "$fleet_peers_csv"
      fleet_peers_csv=$reply
      if parse_peers "$fleet_peers_csv" 2>/dev/null; then
        break
      fi
      if [ "$read_ok" -eq 0 ] || [ -z "$tty_src" ]; then die "invalid fleet peers: $fleet_peers_csv"; fi
      echo "Invalid fleet peers. Use comma-separated hostnames, IPs, or bracket IPv6 with optional ports." >&2
    done
  else
    validate_timezone "$timezone" || die "invalid timezone: $timezone"
    if [ -n "$channel" ]; then
      validate_channel "$channel" || die "invalid update channel URL: $channel"
      valid_token "$channel_key" || die "updates.channel requires a cache public key via --channel-key"
      if [ -n "$release_key" ] && ! valid_token "$release_key"; then die "invalid release public key"; fi
    else
      if [ -n "$channel_key" ] || [ -n "$release_key" ]; then die "--channel-key and --release-key require --channel"; fi
    fi
    if [[ $backup_to =~ $backup_password_re ]]; then
      die "backup.to holds a password that agents could read. Put it in /persist/vps/secrets/backup.env, for example RESTIC_REST_PASSWORD=..."
    fi
    validate_backup_to "$backup_to" || die "invalid backup target: $backup_to"
    [[ $t3_first =~ $t3_re ]] || die "invalid T3 Code version: $t3_first"
    [[ $fleet_slot =~ ^[0-6]$ ]] || die "fleet slot must be 0..6: $fleet_slot"
    parse_peers "$fleet_peers_csv" || die "invalid fleet peers: $fleet_peers_csv"
  fi
  if [ "${#ssh_keys[@]}" -eq 0 ]; then die "at least one admin SSH public key is required"; fi
  if [ -n "$channel" ]; then
    validate_channel "$channel" || die "invalid update channel URL: $channel"
    [ -n "$channel_key" ] || die "updates.channel requires at least one public key in updates.keys"
    valid_token "$channel_key" || die "invalid channel public key"
    if [ -n "$release_key" ] && ! valid_token "$release_key"; then die "invalid release public key: $release_key"; fi
  else
    if [ -n "$channel_key" ] || [ -n "$release_key" ]; then die "--channel-key and --release-key require --channel"; fi
  fi
  if [[ $backup_to =~ $backup_password_re ]]; then
    die "backup.to holds a password that agents could read. Put it in /persist/vps/secrets/backup.env, for example RESTIC_REST_PASSWORD=..."
  fi
  validate_backup_to "$backup_to" || die "invalid backup target: $backup_to"
  if [ -n "$backup_to" ]; then backup_configured=1; fi
  toml_src=$workdir/server.toml
  write_toml "$toml_src"
  validate_toml_file "$toml_src"
fi

if [ -n "$dry_run" ]; then
  validate_toml_file "$toml_src"
  copy_atomic "$toml_src" "$dry_run"
  echo "Wrote $dry_run"
  exit 0
fi

echo
echo "Configuration:"
sed 's/^/  /' "$toml_src"
echo
if [ "$assume_yes" -eq 0 ]; then
  prompt_line "Proceed with installation? [Y/n] " "y"
  if [ "$read_ok" -eq 0 ]; then die "confirmation required: pass --yes when not interactive"; fi
  case $reply in
    y|Y|yes|YES) ;;
    *) die "cancelled" ;;
  esac
fi

if [ -n "$pub" ]; then
  script_tmp=$(mktemp) || die "cannot create temporary file"
  chmod 0700 "$script_tmp"
  curl -fsSL "$pub/install.sh" -o "$script_tmp" || die "download of $pub/install.sh failed: stop"
  delegate_args=(--pub "$pub" --deadline "$deadline")
  if [ -z "$restore_repo" ]; then
    delegate_args+=(--server-toml "$toml_src")
  fi
  if [ -n "$restore_repo" ]; then delegate_args+=(--restore "$restore_repo"); fi
  if [ -n "$ts_authkey_file" ]; then delegate_args+=(--tailscale-authkey-file "$ts_authkey_file"); fi
  if [ -n "$ts_login_server" ]; then delegate_args+=(--tailscale-login-server "$ts_login_server"); fi
  if [ "$allow_unjoined" -eq 1 ]; then delegate_args+=(--allow-unjoined); fi
  if [ "$do_reboot" -eq 1 ]; then delegate_args+=(--reboot); else delegate_args+=(--no-reboot); fi
  if [ -n "$tty_src" ]; then
    bash "$script_tmp" "${delegate_args[@]}" < "$tty_src"
  else
    bash "$script_tmp" "${delegate_args[@]}"
  fi
  exit 0
fi

direct_install
