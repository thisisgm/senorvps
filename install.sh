#!/bin/bash
# One-line installer for a fresh Debian or Ubuntu server: interactive wizard, NixOS trial boot, Tailscale.
set -euo pipefail
# Both installers are distributed as standalone scripts.
init_install_ui() {
  exec {install_stdout}>&1 {install_stderr}>&2
  install_start=$SECONDS
  install_step="Installer setup"
  install_error=
  install_log=
  restore_notice=
  log_pid=
  heartbeat_pid=
  progress_pct=0
  progress_label=
  progress_visible=0
  progress_enabled=1
  delegated=0
  verbose=0
}

redact_keys() {
  sed -uE -e 's#https?://[^[:space:]]+/(a|register)/[^[:space:]]+#[REDACTED_TAILSCALE_URL]#g' \
    -e 's/tskey-[A-Za-z0-9_-]+/[REDACTED]/g'
}

session_output() {
  if [ "$verbose" -eq 1 ]; then
    redact_keys | tee -a "$install_log" >&"$install_stderr"
  else
    redact_keys >> "$install_log"
  fi
}

start_install_log() {
  install_log=$(mktemp /tmp/senorvps-install-XXXXXX.log) || die "cannot create the install log"
  chmod 0600 "$install_log" || die "cannot set install log permissions"
  exec > >(session_output) 2>&1
  log_pid=$!
}

wait_for_processes() {
  local attempts=$1 pid
  local -a running
  shift
  while :; do
    running=()
    for pid; do
      if kill -0 "$pid" 2>/dev/null; then running+=("$pid"); fi
    done
    if [ "${#running[@]}" -eq 0 ]; then return 0; fi
    if [ "$attempts" -eq 0 ]; then return 1; fi
    set -- "${running[@]}"
    sleep 0.025
    attempts=$((attempts - 1))
  done
}

# Record descendants first while their parent links still exist.
collect_process_tree() {
  local pid=$1 child
  for child in $(pgrep -P "$pid" 2>/dev/null); do
    collect_process_tree "$child"
  done
  process_tree+=("$pid")
}

stop_process_tree() {
  local pid=$1
  local -a process_tree=()
  collect_process_tree "$pid"
  kill -TERM -- "${process_tree[@]}" 2>/dev/null || true
  if ! wait_for_processes 12 "${process_tree[@]}"; then
    kill -KILL -- "${process_tree[@]}" 2>/dev/null || true
    wait_for_processes 2 "${process_tree[@]}" || true
  fi
  if ! kill -0 "$pid" 2>/dev/null; then wait "$pid" 2>/dev/null || true; fi
}

wait_for_worker() {
  local pid=$1 attempts=${2:-200}
  local -a process_tree=()
  # Poll first because a worker may be wedged or untracked by Bash.
  if ! wait_for_processes "$attempts" "$pid"; then
    collect_process_tree "$pid"
    kill -KILL -- "${process_tree[@]}" 2>/dev/null || true
  fi
  if wait_for_processes 2 "$pid"; then wait "$pid" 2>/dev/null || true; fi
}

stop_install_log() {
  if [ -n "$log_pid" ]; then
    if [ -n "${restore_log_fd:-}" ]; then
      { exec {restore_log_fd}>&-; } 2>/dev/null || true
      restore_log_fd=
    fi
    exec 1>&"$install_stdout" 2>&"$install_stderr"
    wait_for_worker "$log_pid" "${1:-200}"
    log_pid=
  fi
}

die() { install_error=$*; exit 1; }

step() {
  install_step=$*
  printf '%s\n' "$install_step" >&2
}

draw_progress() {
  local elapsed=$((SECONDS - install_start)) filled=$((progress_pct * 24 / 100))
  local bar='########################------------------------'
  printf '%s[%s] %3d%%  %-26s  %dm %02ds%s' "$1" "${bar:24-filled:24}" "$progress_pct" \
    "$progress_label" "$((elapsed / 60))" "$((elapsed % 60))" "$2" >&"$install_stderr"
}

progress() {
  local previous_bucket=$((progress_pct / 10)) previous_label=$progress_label
  if [ "$1" -gt "$progress_pct" ]; then progress_pct=$1; fi
  if [ "$progress_pct" -gt 100 ]; then progress_pct=100; fi
  progress_label=$2
  if [ "$progress_enabled" -eq 0 ]; then return; fi
  if [ "$verbose" -eq 1 ]; then
    if [ "$previous_label" != "$progress_label" ]; then draw_progress "" $'\n'; fi
  elif [ -t "$install_stderr" ]; then
    draw_progress $'\r' $'\033[K'
    progress_visible=1
  elif [ "$previous_label" != "$progress_label" ] || [ "$previous_bucket" -ne "$((progress_pct / 10))" ]; then
    draw_progress "" $'\n'
  fi
}

clear_progress() {
  if [ "$progress_visible" -eq 1 ]; then
    printf '\r\033[K' >&"$install_stderr"
    progress_visible=0
  fi
}

start_heartbeat() {
  if [ "$progress_visible" -eq 1 ]; then
    (
      local previous_job=${!:-}
      # Reap the timer on cancellation so it cannot outlive the installer.
      trap 'if [ "${!:-}" != "$previous_job" ]; then
        kill "$!" 2>/dev/null || true
        wait "$!" 2>/dev/null || true
      fi; exit 0' TERM
      while :; do
        sleep 1 &
        wait "$!"
        draw_progress $'\r' $'\033[K'
      done
    ) >/dev/null 2>&1 &
    heartbeat_pid=$!
  fi
}

stop_heartbeat() {
  if [ -n "$heartbeat_pid" ]; then
    kill "$heartbeat_pid" 2>/dev/null || true
    wait_for_worker "$heartbeat_pid" 2
    heartbeat_pid=
  fi
}

finish_install() {
  local status=$1 os=unknown log_tailscale=${ts_pid:-}
  trap - EXIT
  set +e
  stop_heartbeat
  clear_progress
  cleanup
  if [ -n "$log_tailscale" ] && [ -n "$install_log" ] &&
    [ "$status" -ne 0 ] && [ "$status" -ne 130 ] && [ "$status" -ne 143 ]; then
    tail -n 40 /nixos/var/log/tailscale-join.log >&2
  fi
  case $status in
    130|143) stop_install_log 8 ;;
    *) stop_install_log ;;
  esac

  case $status in
    0|130|143) [ -z "$install_log" ] || rm -f -- "$install_log"; return ;;
  esac
  if [ "$delegated" -eq 1 ]; then
    if [ -s "$install_log" ]; then printf 'Launcher log saved to: %s\n' "$install_log" >&2; fi
    return
  fi

  printf 'install.sh: %s\n' "${install_error:-$install_step failed (exit $status)}" | redact_keys >&2
  if [ -n "$install_log" ]; then
    if [ -r /etc/os-release ]; then
      os=$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | head -n 1)
      os=${os#\"}; os=${os%\"}
    fi
    {
      printf '\nStep: %s\nArchitecture: %s\nKernel: %s\nOS: %s\n' \
        "$install_step" "$(uname -m)" "$(uname -r)" "${os:-unknown}"
      if [ "$verbose" -eq 0 ]; then
        printf '%s\n' '--- install log (last 100 lines) ---'
        tail -n 100 -- "$install_log"
        printf '%s\n' '--- end install log ---'
      fi
      printf 'Full log saved to: %s\n' "$install_log"
    } | redact_keys >&2
    printf '\n%s\n%s\n' 'Please copy and paste the output above into a GitHub issue so we can fix it:' \
      '  https://github.com/thisisgm/senorvps/issues/new' >&2
  fi
}

run_restore() {
  local password=${RESTIC_PASSWORD:-} line rc=0
  if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then password=$(cat -- "$RESTIC_PASSWORD_FILE") || return; fi
  # Own the restore's temporary files so cleanup can remove them after a forced stop.
  restore_dir=$(mktemp -d) || return
  # Use an interruptible wait without moving the SSH prompt off the foreground TTY.
  exec {restore_log_fd}>&1
  (
    trap 'exit 143' TERM
    TMPDIR=$restore_dir bash "$@" {restore_log_fd}>&- 2>&1 | while IFS= read -r line || [ -n "$line" ]; do
      if [ -n "$password" ]; then line=${line//"$password"/[REDACTED]}; fi
      printf '%s\n' "$line" >&"$restore_log_fd"
      case $line in
        "database dumps found"*|"  /home/agent/.local/state/restored-dumps/"*)
          printf '%s\n' "$line" ;;
      esac
    done
  ) > "$restore_dir/notice" &
  restore_pid=$!
  wait "$restore_pid" || rc=$?
  restore_pid=
  exec {restore_log_fd}>&-
  restore_log_fd=
  restore_notice=$(<"$restore_dir/notice")
  stop_restore
  return "$rc"
}

stop_restore() {
  if [ -n "$restore_pid" ]; then
    stop_process_tree "$restore_pid"
    restore_pid=
  fi
  if [ -n "$restore_dir" ]; then
    rm -rf -- "$restore_dir"
    restore_dir=
  fi
}

show_restore_notice() {
  if [ -n "$restore_notice" ]; then
    clear_progress
    printf '\n%s\n' "$restore_notice" >&"$install_stdout"
  fi
}

run_nix_build() {
  local end=$1 nix_bin=$2
  shift 2
  if [ "$verbose" -eq 1 ]; then
    "$nix_bin" --print-build-logs "$@"
    return
  fi
  python3 - "$install_stderr" "$((SECONDS - install_start))" "$progress_pct" "$end" \
    "$nix_bin" --log-format internal-json "$@" <<'PYTHON'
import json
import os
import re
import select
import subprocess
import sys
import time

terminal = os.fdopen(int(sys.argv[1]), "w", closefd=False)
elapsed, start, end = map(int, sys.argv[2:5])
tty = terminal.isatty()
started = time.monotonic()
percent = start
last_bucket = start // 10
last_frame = None
activities, progress, expected_builds = {}, {}, {}
eval_acts, active_builds = set(), set()
stage = 0
ansi = re.compile(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\))")

def log(message):
    print(ansi.sub("", message), file=sys.stderr, flush=True)

def event(line):
    if not line.startswith("@nix "):
        log(line)
        return
    try:
        record = json.loads(line[5:])
        action = record["action"]
        ident = record.get("id")
        kind = record.get("type")
        fields = record.get("fields", [])
        if action == "start":
            activities[ident] = kind
            description = record.get("text")
            if record.get("parent") in eval_acts or (
                isinstance(description, str) and description.startswith("evaluating ")
            ):
                eval_acts.add(ident)
            elif kind == 105 and not eval_acts:
                active_builds.add(ident)
        elif action == "stop":
            activity = activities.pop(ident, None)
            eval_acts.discard(ident)
            if activity == 101 and not eval_acts:
                progress.pop(ident, None)
        elif action == "result":
            if kind in (101, 107):
                log(str(fields[0]))
            elif eval_acts:
                return
            elif kind == 105 and activities.get(ident) in (101, 103, 104):
                done, total = fields[:2]
                failed = fields[3] if len(fields) > 3 else 0
                progress[ident] = (activities[ident], max(0, done), max(0, total), max(0, failed))
            elif kind == 106 and fields[0] == 105:
                # Copy-path expectations are NAR bytes. Use aggregate path counts instead.
                expected_builds[ident] = max(0, fields[1])
        elif action == "msg":
            log(str(record.get("msg", "")))
    except (ValueError, TypeError, KeyError, IndexError, AttributeError):
        log("Could not decode a Nix log event")

def counts(aggregate, expected_totals=()):
    entries = [(done, total, failed) for kind, done, total, failed in progress.values()
               if kind == aggregate]
    # Build activity stops can include failures. Count successes from progress events.
    done = max((entry[0] for entry in entries), default=0)
    failed = max((entry[2] for entry in entries), default=0)
    totals = [entry[1] for entry in entries]
    totals.extend(expected_totals)
    return done, max(totals) if totals else None, failed

def update_progress(finished):
    global percent, stage
    copied, copy_total, _ = counts(103)
    built, build_total, failed = counts(104, expected_builds.values())
    active_builds.intersection_update(activities)
    if active_builds or built or failed:
        build_total = max(build_total or 0, built + failed + len(active_builds))
    download = 0
    if copy_total:
        transfer = max((min(1, done / total) for ident, (kind, done, total, _) in progress.items()
                        if kind == 101 and total and ident in activities), default=0)
        download = min(1, (copied + transfer) / copy_total)
    # A completed fetch can precede the real build plan. Reserve room until Nix exits.
    fraction = 0.4 * download
    if built or active_builds:
        fraction = max(fraction, 0.4 + 0.6 * built / build_total)
    if finished and not failed:
        percent = end
    else:
        percent = max(percent, min(end - 1, start + int((end - start) * fraction)))

    if built or active_builds or (build_total and (failed or (copy_total and copied >= copy_total))):
        stage = 2
    elif copy_total:
        stage = max(stage, 1)

def redraw(finished=False):
    global last_bucket, last_frame
    if not eval_acts:
        update_progress(finished)
    heading = ("Preparing NixOS", "Downloading packages", "Building NixOS")[stage]
    seconds = elapsed + int(time.monotonic() - started)
    frame = percent, heading, seconds
    if tty:
        if frame == last_frame:
            return
    elif percent // 10 == last_bucket:
        return
    last_frame = frame
    last_bucket = percent // 10
    filled = percent * 24 // 100
    bar = "#" * filled + "-" * (24 - filled)
    line = f"[{bar}] {percent:3d}%  {heading:26}  {seconds // 60}m {seconds % 60:02d}s"
    terminal.write(f"\r{line}\033[K" if tty else line + "\n")
    terminal.flush()

with subprocess.Popen(sys.argv[5:], stdin=subprocess.DEVNULL, stderr=subprocess.PIPE) as nix:
    fd = nix.stderr.fileno()
    pending = b""
    next_tick = started
    if tty:
        redraw()
    while True:
        ready, _, _ = select.select([fd], [], [], max(0, next_tick - time.monotonic()))
        if ready:
            chunk = os.read(fd, 65536)
            if not chunk:
                break
            *lines, pending = (pending + chunk).split(b"\n")
            for line in lines:
                event(line.decode("utf-8", errors="replace"))
        now = time.monotonic()
        if tty or now >= next_tick:
            redraw()
        if now >= next_tick:
            next_tick = started + int(now - started) + 1
    if pending:
        event(pending.decode("utf-8", errors="replace"))
    status = nix.wait()
    redraw(status == 0)
sys.exit(status if status >= 0 else 128 - status)
PYTHON
}

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Interactive by default. Generates server.toml, then installs and prepares a trial boot.

Configuration options:
  --name <name>                     server name (default: sanitized short hostname)
  --timezone <zone>                 time zone (default: detected or UTC)
  --ssh-key <key>                   admin SSH public key, repeatable
  --ssh-keys-file <path>            file containing bare admin SSH public keys
  --agent-root                      allow the agent user sudo as root
  --t3-first <version>              initial T3 Code version (default: latest)
  --channel <url>                   update channel (default https://releases.thisisgm.com, "" to opt out)
  --channel-key <key>               Nix cache public key for the channel
  --release-key <key>               minisign release public key for a direct install with an update channel
  --backup-to <repo>                restic repository URL or path (optional)
  --fleet-slot <0..6>               fleet stagger slot (default 0)
  --fleet-peers <csv>               comma-separated fleet peers (optional)
  --fleet-peer <peer>               append a fleet peer, repeatable

Installer options:
  --server-toml <path>              skip the wizard and use an existing server.toml
  --pub <url>                       delegate to a signed channel installer at <url>
  --pub-sha256 <64-hex>             trusted SHA-256 of the installer at <url>/install.sh (required with --pub)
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
  -v, --verbose                     stream full installation output
  -h, --help                        show this help

Environment:
  VPS_NAME, VPS_TIMEZONE, VPS_SSH_KEYS_FILE, SENORVPS_PUB_URL, SENORVPS_PUB_SHA256,
  RESTIC_PASSWORD_FILE or RESTIC_PASSWORD for --restore
EOF
}

backup_credentials_re='.*://[^/@]*:[^/@]*@|^sftp:[^/@]*:[^/@]*@|[?]'
name_re='^[a-zA-Z0-9]([a-zA-Z0-9_-]{0,61}[a-zA-Z0-9])?$'
timezone_re='^[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$'
channel_re='^$|^(https?|file)://[^[:space:]@?'"'"'"]+$'
default_channel='https://releases.thisisgm.com'
default_channel_key='senorvps-1:CsEUyKqcvyMugphCT1wvdimKbPkAhJmCioUbxFfckCo='
default_release_key='RWR1fkcjqqXrhyvJmek8XqPjdnDdVlIK287aSUy2Vqyf6WjdTY/C1MDF'
staged_channel_file=/nixos/vps/update/channel
nix_installer_url='https://releases.nixos.org/nix/nix-2.36.1/install'
nix_installer_sha256='70747cfedea7aa9306e0aed7344736d95602c7c85578a2d4b5f23e9a3f1bcd36'
t3_re='^$|^[0-9]+\.[0-9]+\.[0-9]+([.-][a-zA-Z0-9]+)*$'
key_re='(^|[[:space:]])(ssh-(ed25519|rsa|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh[.]com)[[:space:]]+[A-Za-z0-9+/]+={0,3}([[:space:]].*)?$'
clean_key_re='^(ssh-(ed25519|rsa|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh[.]com)[[:space:]]+[A-Za-z0-9+/]+={0,3}([[:space:]].*)?$'

cleanup() {
  stop_restore
  if [ -n "$toml_tmp" ]; then rm -f -- "$toml_tmp"; fi
  if [ -n "$restore_pw_file" ]; then rm -f -- "$restore_pw_file"; fi
  stop_tailscale
  if [ -n "$script_tmp" ]; then rm -f -- "$script_tmp"; fi
  if [ -n "$nix_tmp" ]; then rm -rf -- "$nix_tmp"; fi
  if [ -n "$workdir" ]; then rm -rf -- "$workdir"; fi
}

setup_input() {
  if [ -t 0 ]; then
    input_fd=0
    tty_src=/dev/fd/0
  elif { exec 3</dev/tty; } 2>/dev/null; then
    input_fd=3
    tty_src=/dev/fd/3
  elif [ "$assume_yes" -eq 0 ]; then
    die "interactive setup requires a TTY (use ssh -t or pass --yes)"
  fi
}

prompt_line() {
  local prompt=$1 default=$2
  clear_progress
  printf '%s' "$prompt" >&"$install_stderr"
  IFS= read -r reply <&"$input_fd" || die "terminal input closed"
  if [ -z "$reply" ]; then reply=$default; fi
}

ask_bool() {
  local label=$1 default=$2 suffix
  if [ "$default" = true ]; then
    suffix="[Y/n] (${3:-default: yes})"
  else
    suffix="[y/N] (${3:-default: no})"
  fi
  while :; do
    prompt_line "$label $suffix: " "$default"
    case $reply in
      y|Y|yes|YES|true|TRUE|1)
        reply_bool=true
        return 0
        ;;
      n|N|no|NO|false|FALSE|0)
        reply_bool=false
        return 0
        ;;
      *)
        echo "Answer yes or no." >&"$install_stderr"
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
  local zone=/usr/share/zoneinfo/$1
  [[ $1 =~ $timezone_re && $1 != *..* ]] || return 1
  [ ! -d /usr/share/zoneinfo ] ||
    { [ -f "$zone" ] && [ "$(head -c 4 -- "$zone")" = TZif ]; }
}

validate_channel() {
  local host authority
  channel_error="updates.channel must be an HTTP, HTTPS, or file URL without user info or a query string"
  [[ $1 =~ $channel_re && $1 != *\\* ]] || return 1
  [[ $1 == http://* ]] || return 0

  channel_error="updates.channel must use https:// (plain http:// is allowed only for local or private lab addresses)"
  authority=${1#http://}
  authority=${authority%%/*}
  validate_peer "$authority" || return 1
  if [[ $authority == \[* ]]; then
    host=${authority#\[}
    host=${host%%\]*}
    [[ $host != *[^:]: ]] || return 1
    case ${host,,} in
      f[cd][0-9a-f][0-9a-f]:*|fe[89ab][0-9a-f]:*) return 0 ;;
    esac
    [[ $host =~ ^[0:]+1$ ]]
  else
    host=${authority%%:*}
    case ${host,,} in
      localhost|localhost.) return 0 ;;
    esac
    validate_ipv4 "$host" || return 1
    [[ $host =~ ^(127|10|172\.(1[6-9]|2[0-9]|3[01])|192\.168|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))\. ]]
  fi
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
  [[ ! $s =~ $backup_credentials_re ]]
}

validate_ssh_key() {
  local s=$1
  case $s in \#*) return 1 ;; esac
  [[ $s != *$'\n'* && $s != *$'\r'* ]] || return 1
  [[ $s =~ $clean_key_re ]] || return 1
  if command -v python3 >/dev/null 2>&1; then
    check_toml_file - key "$s"
  elif command -v ssh-keygen >/dev/null 2>&1; then
    printf '%s\n' "$s" | ssh-keygen -l -f - >/dev/null 2>&1
  else
    # The generated TOML is validated after prerequisites are installed.
    return 0
  fi
}

key_identity() {
  local s=$1 tok have_type=0
  for tok in $s; do
    if [ "$have_type" -eq 0 ]; then
      case $tok in
        ssh-ed25519|ssh-rsa|ssh-dss|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com)
          have_type=1
          printf '%s' "$tok"
          ;;
      esac
    else
      printf ' %s' "$tok"
      return 0
    fi
  done
  return 1
}

key_exists() {
  local candidate=$1 candidate_id existing existing_id
  candidate_id=$(key_identity "$candidate") || return 1
  for existing in "${ssh_keys[@]}"; do
    existing_id=$(key_identity "$existing") || continue
    if [ "$existing_id" = "$candidate_id" ]; then return 0; fi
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

load_detected_key_file() {
  local file=$1 line cleaned key_type comment _
  [ -r "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    cleaned=$(trim_space "$line")
    case $cleaned in ''|\#*) continue ;; esac
    if validate_ssh_key "$cleaned"; then
      if ! key_exists "$cleaned"; then
        append_key "$cleaned"
        read -r key_type _ comment <<< "$cleaned"
        detected_keys+=("$key_type ${comment:-(no comment)} ($file)")
      fi
    elif [[ ! $cleaned =~ $clean_key_re && $cleaned =~ $key_re ]]; then
      skipped_key_options=1
    fi
  done < "$file"
}

auto_detect_keys() {
  local file home
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    home=$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)
    if [ -n "$home" ]; then load_detected_key_file "$home/.ssh/authorized_keys"; fi
  fi
  for file in /home/*/.ssh/authorized_keys; do
    [ -r "$file" ] || continue
    load_detected_key_file "$file"
  done
  load_detected_key_file /root/.ssh/authorized_keys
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
  if [ "$tz" = Etc/UTC ] && [ -f /usr/share/zoneinfo/UTC ]; then tz=UTC; fi
  if [ -z "$tz" ]; then tz=UTC; fi
  printf '%s' "$tz"
}

timezone_names() {
  local zi=/usr/share/zoneinfo/tzdata.zi tab
  if [ -r "$zi" ]; then
    awk '
      $1 == "Z" || $1 == "Zone" { print $2, $2 }
      $1 == "L" || $1 == "Link" { print $3, $2 }
    ' "$zi"
  fi
  for tab in /usr/share/zoneinfo/zone.tab /usr/share/zoneinfo/zone1970.tab; do
    if [ -r "$tab" ]; then awk '!/^#/ && NF >= 3 { print $3, $3 }' "$tab"; fi
  done
  printf '%s\n' 'UTC UTC' 'Etc/UTC UTC'
}

normalize_timezone() {
  printf '%s' "$1" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g; s/[[:space:]]+/_/g'
}

pick_timezone() {
  local count=$# i=1 zone choice default=
  for zone in "$@"; do
    printf '%d) %s\n' "$i" "$zone" >&2
    i=$((i + 1))
  done
  if [ "$count" -eq 1 ]; then default=1; fi
  while :; do
    if [ "$count" -eq 1 ]; then
      prompt_line "Select timezone [1] (Enter to select, 0 to go back): " "$default"
    else
      prompt_line "Select timezone [1-$count] (or Enter to search again): " ""
    fi
    choice=$reply
    if [ -z "$choice" ] || [ "$choice" = 0 ]; then return 1; fi
    if [[ $choice =~ ^[1-9][0-9]{0,2}$ ]] && [ "$choice" -le "$count" ]; then
      timezone=${!choice}
      return 0
    fi
    printf 'Enter a number from 1 to %d.\n' "$count" >&2
  done
}

search_timezones() {
  local raw query entry target region='' count
  local fallback_re='^(Africa|America|Antarctica|Arctic|Asia|Atlantic|Australia|Etc|Europe|Indian|Pacific)/[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$'
  local -a regions=(UTC Africa America Asia Atlantic Australia Europe Indian Pacific)
  local -a zones matches
  local -A exact=()

  if [ ! -d /usr/share/zoneinfo ]; then
    while :; do
      prompt_line "Timezone [$timezone] (Enter to keep default, or enter Region/City or UTC): " ""
      entry=$(normalize_timezone "$reply")
      case $entry in
        '') return ;;
        UTC|Etc/UTC) timezone=UTC; return ;;
      esac
      if [[ $entry =~ $fallback_re && $entry != *..* ]]; then
        timezone=$entry
        return
      fi
      printf "Enter a full timezone name like 'Europe/Berlin' or 'UTC'.\n" >&2
    done
  fi

  while read -r entry target; do
    case $entry in posix/*|right/*|SystemV/*) continue ;; esac
    exact[${entry,,}]=$target
  done < <(timezone_names)
  mapfile -t zones < <(printf '%s\n' "${exact[@]}" | LC_ALL=C sort -u)

  while :; do
    if [ -z "$region" ]; then
      prompt_line "Timezone [$timezone] (Enter to keep default, type city/region to search, or 'list'): " ""
    else
      prompt_line "$region city (Enter to list, type 'all' to show every zone, or 'back'): " ""
    fi
    raw=$reply
    entry=$(normalize_timezone "$raw")
    query=${entry,,}
    case $region:$query in
      :) return ;;
      *:list|*:\?)
        region=
        printf '%s\n' '1) UTC' '2) Africa' '3) America' '4) Asia' '5) Atlantic' \
          '6) Australia' '7) Europe' '8) Indian' '9) Pacific' '0) Back' >&2
        prompt_line "Select region [0-9]: " "0"
        case $reply in
          0) ;;
          1) timezone=UTC; return ;;
          [2-9]) region=${regions[reply-1]} ;;
          *) echo "Enter a region number from 0 to 9." >&2 ;;
        esac
        continue
        ;;
      ?*:back|?*:0) region=; continue ;;
    esac

    target=
    if [ -n "$query" ]; then target=${exact[$query]:-}; fi
    if [ -n "$target" ] && validate_timezone "$target"; then
      timezone=$target
      return
    fi
    if [ -z "$region" ] && validate_timezone "$entry"; then
      case $entry in
        posix/*|right/*|SystemV/*) ;;
        *) timezone=$entry; return ;;
      esac
    fi

    matches=()
    for entry in "${zones[@]}"; do
      if [ -n "$region" ] && [[ $entry != "$region/"* ]]; then continue; fi
      if [[ ${entry,,} == *"$query"* ]] || { [ -n "$region" ] && [ "$query" = all ]; }; then
        matches+=("$entry")
      fi
    done
    count=${#matches[@]}
    if [ "$count" -eq 0 ]; then
      printf "No timezone matching '%s'. Try a city like 'Berlin', 'Santo Domingo', or type 'list'.\n" "$raw" >&2
    elif { [ -z "$region" ] && [ "$count" -gt 20 ]; } ||
      { [ -n "$region" ] && [ "$query" != all ] && [ "$count" -gt 30 ]; }; then
      printf 'Found %d timezones. First 15:\n' "$count" >&2
      printf '  %s\n' "${matches[@]:0:15}" >&2
      if [ -n "$region" ]; then
        echo "Enter a city name to narrow the list, or type 'all'." >&2
      else
        echo "Enter a more specific city or region to narrow the list." >&2
      fi
    elif pick_timezone "${matches[@]}"; then
      return
    fi
  done
}

validate_ipv4() {
  local addr=$1 octet
  local -a octets
  [[ $addr =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS='.' read -r -a octets <<< "$addr"
  for octet in "${octets[@]}"; do
    [[ $octet =~ ^(0|[1-9][0-9]{0,2})$ ]] || return 1
    [ "$octet" -le 255 ] || return 1
  done
}

validate_ipv6() {
  local addr=$1 part group total=0
  local -a groups=()
  [[ $addr == *:* && $addr =~ ^[0-9A-Fa-f:]+$ ]] || return 1
  [[ $addr != *:::* ]] || return 1
  case $addr in
    *::*::*) return 1 ;;
  esac
  if [[ $addr == *::* ]]; then
    local left=${addr%%::*} right=${addr#*::}
    for part in "$left" "$right"; do
      [ -n "$part" ] || continue
      IFS=':' read -r -a groups <<< "$part"
      for group in "${groups[@]}"; do
        [[ $group =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
      done
      total=$(( total + ${#groups[@]} ))
    done
    [ "$total" -le 7 ] || return 1
  else
    IFS=':' read -r -a groups <<< "$addr"
    [ "${#groups[@]}" -eq 8 ] || return 1
    for group in "${groups[@]}"; do
      [[ $group =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
    done
  fi
}

validate_hostname() {
  local host=$1 trimmed label
  local -a labels
  trimmed=$host
  if [[ $trimmed == *. ]]; then trimmed=${trimmed%.}; fi
  [ -n "$trimmed" ] && [ "${#trimmed}" -le 253 ] || return 1
  [[ $trimmed =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$ ]] || return 1
  IFS='.' read -r -a labels <<< "$trimmed"
  label=${labels[${#labels[@]}-1]}
  [[ ! $label =~ ^[0-9]+$ ]]
}

validate_peer() {
  local p=$1 port host
  port=
  [[ $p != *$'\n'* && $p != *$'\r'* && $p != *' '* && $p != *$'\t'* ]] || return 1
  if [[ $p == \[* ]]; then
    [[ $p =~ ^\[([0-9A-Fa-f:]+)\](:([1-9][0-9]{0,4}))?$ ]] || return 1
    host=${BASH_REMATCH[1]}
    port=${BASH_REMATCH[3]:-}
    validate_ipv6 "$host" || return 1
  else
    [[ $p =~ ^([^:]+)(:([1-9][0-9]{0,4}))?$ ]] || return 1
    host=${BASH_REMATCH[1]}
    port=${BASH_REMATCH[3]:-}
    if [[ $host =~ ^[0-9.]+$ ]]; then
      validate_ipv4 "$host" || return 1
    else
      validate_hostname "$host" || return 1
    fi
  fi
  [ -z "$port" ] || [ "$port" -le 65535 ]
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

check_toml_file() {
  python3 - "$@" <<'PY'
import base64, ipaddress, os, re, shutil, struct, subprocess, sys

def bad(message):
    print("server.toml: " + message, file=sys.stderr)
    sys.exit(1)

path, check, *args = sys.argv[1:]

def validate_channel(channel):
    if not isinstance(channel, str) or not re.fullmatch(r"|(https?|file)://[^\s@?'\"\\\x00]+", channel):
        raise ValueError("updates.channel must be an HTTP, HTTPS, or file URL without user info or a query string")
    if not channel.startswith("http://"):
        return
    authority = channel[len("http://"):].split("/", 1)[0]
    match = re.fullmatch(r"(\[[0-9A-Fa-f:]+\]|[A-Za-z0-9.-]+)(?::([1-9][0-9]{0,4}))?", authority)
    if match and (match[2] is None or int(match[2]) <= 65535):
        host = match[1].lower()
        if host in ("localhost", "localhost."):
            return
        try:
            address = ipaddress.IPv6Address(host[1:-1]) if host.startswith("[") else ipaddress.IPv4Address(host)
        except ValueError:
            pass
        else:
            # Use explicit ranges so Python versions agree on which addresses are local.
            networks = ("127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
                        "100.64.0.0/10", "::1/128", "fc00::/7", "fe80::/10")
            if (address.version == 6 or str(address) == host) and any(
                address in ipaddress.ip_network(network) for network in networks
            ):
                return
    raise ValueError("updates.channel must use https:// (plain http:// is allowed only for local or private lab addresses)")

def valid_ssh_key(line):
    if not isinstance(line, str) or any(c in line for c in "\r\n\0"):
        return False
    key_types = (
        "ssh-ed25519", "ssh-rsa", "ssh-dss",
        "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521",
        "sk-ssh-ed25519@openssh.com", "sk-ecdsa-sha2-nistp256@openssh.com",
    )
    parts = re.split(r"[ \t]+", line, maxsplit=2)
    if len(parts) < 2 or parts[0] not in key_types:
        return False
    kind = parts[0]
    try:
        blob = base64.b64decode(parts[1], validate=True)
        if base64.b64encode(blob).decode("ascii") != parts[1]:
            return False
        offset = 0

        def field():
            nonlocal offset
            size, = struct.unpack_from(">I", blob, offset)
            start = offset + 4
            offset = start + size
            if offset > len(blob):
                raise ValueError("truncated field")
            return blob[start:offset]

        if field() != kind.encode("ascii"):
            return False
        if "ed25519" in kind:
            if len(field()) != 32:
                return False
        elif "ecdsa" in kind:
            curve = kind.split("ecdsa-sha2-", 1)[1].split("@", 1)[0]
            if field() != curve.encode("ascii"):
                return False
            point = field()
            size = {"nistp256": 32, "nistp384": 48, "nistp521": 66}[curve]
            if (point[:1], len(point)) not in ((b"\x04", 2 * size + 1),
                                                (b"\x02", size + 1), (b"\x03", size + 1)):
                return False
        else:
            for _ in range(2 if kind == "ssh-rsa" else 4):
                if int.from_bytes(field(), "big", signed=True) <= 0:
                    return False
        if kind.startswith("sk-") and not field():
            return False
        if offset != len(blob):
            return False
    except (ValueError, struct.error):
        return False
    ssh_keygen = shutil.which("ssh-keygen")
    return not ssh_keygen or subprocess.run(
        [ssh_keygen, "-l", "-f", "-"], input=line + "\n", text=True,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0

def valid_timezone(tz):
    if (not isinstance(tz, str) or not re.fullmatch(r"[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*", tz)
            or ".." in tz):
        return False
    zoneinfo = "/usr/share/zoneinfo"
    if not os.path.isdir(zoneinfo):
        return True
    path = os.path.join(zoneinfo, tz)
    if not os.path.isfile(path):
        return False
    try:
        with open(path, "rb") as zone:
            return zone.read(4) == b"TZif"
    except OSError:
        return False

if check == "key":
    sys.exit(0 if valid_ssh_key(args[0]) else 1)

try:
    import tomllib
except ImportError:
    tomllib = None

def fallback_load(text):
    # The installer schema needs tables, scalars, and arrays of strings.
    text = text.replace("\r\n", "\n")
    basic = r'"(?:[^"\\\x00-\x08\x0a-\x1f\x7f]|\\(?:["\\btnfr]|u[0-9A-Fa-f]{4}|U[0-9A-Fa-f]{8}))*"'
    literal = r"'[^'\x00-\x08\x0a-\x1f\x7f]*'"
    string = rf"(?:{basic}|{literal})"
    key = rf"(?:[A-Za-z0-9_-]+|{string})"
    integer = r"(?:0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*|0o[0-7](?:_?[0-7])*|0b[01](?:_?[01])*|[+-]?(?:0|[1-9](?:_?[0-9])*))"
    comment = r"#[^\x00-\x08\x0a-\x1f\x7f]*"
    gap = rf"(?:[ \t\n]|{comment})*"
    pos = 0
    data = {}
    section = ()
    explicit_tables = set()
    dotted_tables = set()

    def take(pattern):
        nonlocal pos
        match = re.compile(pattern).match(text, pos)
        if match:
            pos = match.end()
            return match.group()

    def expect(pattern, message):
        token = take(pattern)
        if token is None:
            line = text.count("\n", 0, pos) + 1
            raise ValueError(f"line {line}: {message}")
        return token

    def decode(token):
        if token.startswith("'"):
            return token[1:-1]
        if not token.startswith('"'):
            return token

        def unescape(match):
            escape = match[1]
            if escape[0] in "uU":
                code = int(escape[1:], 16)
                if 0xD800 <= code <= 0xDFFF:
                    raise ValueError("invalid Unicode escape")
                return chr(code)
            return {'"': '"', "\\": "\\", "b": "\b", "t": "\t", "n": "\n", "f": "\f", "r": "\r"}[escape]

        return re.sub(r"\\(u.{4}|U.{8}|.)", unescape, token[1:-1])

    def key_path():
        parts = [decode(expect(key, "expected a key"))]
        while take(r"[ \t]*\.[ \t]*"):
            parts.append(decode(expect(key, "expected a key after '.'")))
        return tuple(parts)

    def table_at(parts):
        table = data
        for part in parts:
            table = table.setdefault(part, {})
            if not isinstance(table, dict):
                raise ValueError("table conflicts with an existing value")
        return table

    def value():
        if take(r"\["):
            values = []
            take(gap)
            while not take(r"\]"):
                values.append(decode(expect(string, "expected a quoted string in array")))
                take(gap)
                if not take(","):
                    expect(r"\]", "expected ',' or ']'")
                    break
                take(gap)
            return values
        token = take(string)
        if token is not None:
            return decode(token)
        token = take("true|false")
        if token:
            return token == "true"
        return int(expect(integer, "invalid value"), 0)

    while True:
        take(gap)
        if pos == len(text):
            return data
        if take(r"\[[ \t]*"):
            section = key_path()
            expect(r"[ \t]*\]", "invalid table header")
            if section in explicit_tables or section in dotted_tables:
                raise ValueError("duplicate table")
            explicit_tables.add(section)
            table_at(section)
        else:
            parts = section + key_path()
            expect(r"[ \t]*=[ \t]*", "expected '='")
            for depth in range(len(section) + 1, len(parts)):
                parent = parts[:depth]
                if parent in explicit_tables:
                    raise ValueError("dotted key conflicts with an existing table")
                dotted_tables.add(parent)
            table = table_at(parts[:-1])
            if parts[-1] in table:
                raise ValueError("duplicate key")
            table[parts[-1]] = value()
        expect(rf"[ \t]*(?:{comment})?(?:\n|$)", "unexpected text at end of line")

try:
    with open(path, "rb") as fh:
        data = tomllib.load(fh) if tomllib else fallback_load(fh.read().decode("utf-8"))
except (OSError, ValueError) as exc:
    bad("cannot parse TOML: " + str(exc))

def read_updates():
    updates = data.get("updates", {})
    if not isinstance(updates, dict):
        bad("updates must be a table")
    channel = updates.get("channel", "")
    try:
        validate_channel(channel)
    except ValueError as exc:
        bad(str(exc))
    keys = updates.get("keys", [])
    if not isinstance(keys, list) or any(
        not isinstance(key, str) or not re.fullmatch(r"""[^\s'"\x00]+""", key) for key in keys
    ):
        bad("updates.keys is invalid")
    return channel, keys

if check == "has-string":
    section, key = args
    table = data.get(section, {})
    value = table.get(key) if isinstance(table, dict) else None
    sys.exit(0 if isinstance(value, str) and value else 1)

if check == "name":
    print(data.get("name", ""))
    sys.exit(0)

if check == "cache":
    # The restore bootstrap uses a placeholder SSH key until the snapshot is restored.
    channel, ukeys = read_updates()
    if channel and ukeys:
        print(channel)
        print(" ".join(ukeys))
    sys.exit(0)

for table in ("admin", "agents", "backup", "fleet", "hosts"):
    if table in data and not isinstance(data[table], dict):
        bad(f"{table} must be a table")

name = data.get("name")
if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9]([A-Za-z0-9_-]{0,61}[A-Za-z0-9])?", name):
    bad("name is missing or invalid")
if not valid_timezone(data.get("timezone", "UTC")):
    bad("timezone is invalid")
admin = data.get("admin", {})
keys = admin.get("ssh_keys")
if not isinstance(keys, list) or not keys:
    bad("admin.ssh_keys needs at least one key")
for key in keys:
    if not valid_ssh_key(key):
        bad("admin.ssh_keys contains an invalid key")
agents = data.get("agents", {})
root = agents.get("root", False)
if not isinstance(root, bool):
    bad("agents.root must be true or false")
t3 = agents.get("t3_first", "")
if not isinstance(t3, str) or not re.fullmatch(r"|[0-9]+\.[0-9]+\.[0-9]+([.-][a-zA-Z0-9]+)*", t3):
    bad("agents.t3_first is invalid")
channel, ukeys = read_updates()
if channel and not ukeys:
    bad("updates.channel requires at least one public key in updates.keys")
backup = data.get("backup", {})
dest = backup.get("to", "")
if not isinstance(dest, str) or "\n" in dest or "\r" in dest:
    bad("backup.to is invalid")
if re.search(r".*://[^/@]*:[^/@]*@|^sftp:[^/@]*:[^/@]*@|[?]", dest):
    bad("backup.to must be free of passwords and query strings. Put credentials in /persist/vps/secrets/backup.env.")

def valid_peer(peer):
    match = re.fullmatch(r"(\[[0-9A-Fa-f:]+\]|[^:]+)(?::([1-9][0-9]{0,4}))?", peer)
    if not match:
        return False
    host, port = match.groups()
    if port and int(port) > 65535:
        return False
    try:
        if host.startswith("["):
            ipaddress.IPv6Address(host[1:-1])
            return True
        if re.fullmatch(r"[0-9.]+", host):
            return str(ipaddress.IPv4Address(host)) == host
    except ValueError:
        return False
    if host.endswith("."):
        host = host[:-1]
    label = r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
    return (len(host) <= 253 and re.fullmatch(rf"{label}(?:\.{label})*", host) is not None
            and not host.rsplit(".", 1)[-1].isdigit())

fleet = data.get("fleet", {})
slot = fleet.get("slot", 0)
if not isinstance(slot, int) or isinstance(slot, bool) or slot < 0 or slot > 6:
    bad("fleet.slot must be between 0 and 6")
fpeers = fleet.get("peers", [])
if not isinstance(fpeers, list) or any(not isinstance(p, str) for p in fpeers):
    bad("fleet.peers must be a list of strings")
for peer in fpeers:
    if not valid_peer(peer):
        bad(f"fleet.peers contains an invalid peer: {peer!r}")

print(channel)
PY
}

toml_has_string() {
  local file=$1 table=$2 key=$3
  if command -v python3 >/dev/null 2>&1; then
    check_toml_file "$file" has-string "$table" "$key"
    return
  fi
  # Recognize simple TOML strings during preflight. Validate fully after installing Python.
  awk -v table="$table" -v key="$key" -v sq="'" '
    BEGIN {
      table = "(" table "|\"" table "\"|" sq table sq ")"
      key = "(" key "|\"" key "\"|" sq key sq ")"
      header = "^\\[[[:space:]]*" table "[[:space:]]*\\][[:space:]]*(#.*)?$"
      entry = "^" key "[[:space:]]*=[[:space:]]*"
      dotted = "^" table "[[:space:]]*\\.[[:space:]]*"
      literal = "^" sq "[^" sq "]+" sq "[[:space:]]*(#.*)?$"
    }
    { sub(/^[[:space:]]*/, "") }
    /^#/ { next }
    /^\[/ { in_table = ($0 ~ header); seen_table = 1; next }
    in_table || (!seen_table && sub(dotted, "")) {
      if (sub(entry, "") && ($0 ~ /^"([^"\\]|\\.)+"[[:space:]]*(#.*)?$/ || $0 ~ literal)) {
        found = 1
        exit
      }
    }
    index($0, "\"\"\"") || index($0, sq sq sq) { exit }
    END { exit !found }
  ' < "$file"
}

toml_has_backup() { toml_has_string "$1" backup to; }

validate_toml_file() {
  local file=$1 require_release_key=${2:-0} staged_rebuild=${3:-0} saved_channel
  [ -r "$file" ] || die "server.toml is not readable: $file"
  if ! command -v python3 >/dev/null 2>&1; then
    toml_validation_deferred=1
    return 0
  fi
  config_channel=$(check_toml_file "$file" validate) || die "server.toml validation failed: $file"
  if [ "$release_key_explicit" -eq 1 ] && [ -n "$server_toml_file" ] && [ "$channel" != "$config_channel" ]; then
    die "--release-key channel must match updates.channel in server.toml"
  fi
  if [ "$require_release_key" -eq 1 ] && [ -n "$config_channel" ]; then
    if [ "$config_channel" = "$default_channel" ] && [ "$release_key_explicit" -eq 0 ]; then
      release_key=$default_release_key
    elif [ "$staged_rebuild" -eq 1 ] && [ -r "$staged_channel_file" ] && [ -r /nixos/vps/release.pub ]; then
      saved_channel=$(cat "$staged_channel_file") || die "cannot read the saved update channel"
      if [ "$config_channel" = "$saved_channel" ]; then
        release_key=$(cat /nixos/vps/release.pub) || die "cannot read the saved release public key"
      fi
    fi
    [ -n "$release_key" ] || die "updates.channel requires --release-key <minisign-pubkey> so vps-update can verify releases"
    valid_token "$release_key" || die "invalid release public key"
  fi
}

write_restore_bootstrap_toml() {
  local out=$1 bname btz
  bname=$(sanitize_name "$(hostname -s 2>/dev/null || echo server)")
  btz=$(detect_timezone)
  validate_timezone "$btz" || btz=UTC
  # This config builds the restore tools. Only the restored config can arm a trial.
  {
    printf 'name = "%s"\n' "$(toml_escape "$bname")"
    printf 'timezone = "%s"\n' "$(toml_escape "$btz")"
    printf '\n[admin]\nssh_keys = [\n  "ssh-ed25519 AAAA restore-bootstrap",\n]\n'
    printf '\n[agents]\nroot = false\nt3_first = ""\n'
    printf '\n[updates]\nwindow = "04:00"\nchannel = ""\nkeys = []\n'
    printf '\n[backup]\nat = "03:30"\nto = ""\n'
    printf '\n[fleet]\nslot = 0\npeers = []\n'
  } > "$out"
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
    if [ -n "$channel_key" ]; then
      printf 'keys = ["%s"]\n' "$(toml_escape "$channel_key")"
    else
      printf 'keys = []\n'
    fi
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

install_preflight() {
  [ "$(id -u)" -eq 0 ] || die "install.sh must run as root (use sudo)"
  if [ -e /persist ] && [ ! -L /persist ]; then die "/persist exists already: stop, nothing changed"; fi
  if [ -L /persist ] && [ "$(readlink -f /persist || true)" != /nixos ]; then die "/persist points somewhere else: stop, nothing changed"; fi
}

check_grub_hook() {
  local cfg=/boot/grub/grub.cfg
  [ -r "$cfg" ] && [ -s "$cfg" ] ||
    die "$cfg is missing, empty, or unreadable. Run sudo update-grub on the old OS, then retry."
  awk -v custom_cfg="${cfg%/*}/custom.cfg" '
    { sub(/(^|[;[:space:]])#.*/, "") }
    sub(/^[[:space:]]*((if|elif)[[:space:]][^;]*;[[:space:]]*)?((then|else)[[:space:]]+)?source[[:space:]]+/, "") {
      sub(/[;[:space:]].*$/, "")
      if ($0 ~ /^("[^"]*"|\047[^\047]*\047)$/) $0 = substr($0, 2, length($0) - 2)
      if ($0 == "${config_directory}/custom.cfg" || $0 == "$prefix/custom.cfg" ||
          $0 == "${prefix}/custom.cfg" || $0 == custom_cfg || $0 == "/grub/custom.cfg") found = 1
    }
    END { exit !found }
  ' "$cfg" || die "$cfg does not load custom.cfg. Enable /etc/grub.d/41_custom and run sudo update-grub, then retry."
}

direct_preflight() {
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
  check_grub_hook
  disk_ok /
  disk_ok /boot/grub
  check_disk_space 10
  if [ -e /nix ] && [ ! -e /nix/unpacked ] && [ ! -e /nix/.senorvps-managed ]; then
    die "/nix exists already: stop, nothing changed"
  fi
}

check_disk_space() {
  local need=$1 free required
  if [ -e /nix/.senorvps-managed ] || [ -e /nix/unpacked ]; then need=2; fi
  required=$((need * 1024 * 1024 * 1024))
  free=$(df -B1 --output=avail / | awk 'NR == 2 { print $1 }')
  [[ $free =~ ^[0-9]+$ ]] || die "cannot determine free space on /"
  [ "$free" -ge "$required" ] ||
    die "disk space on /: $free bytes free, $required bytes required. Free space on / or expand the root disk, then retry."
}

apt_update() {
  local attempt output status
  for ((attempt = 1; attempt <= 30; attempt++)); do
    status=0
    output=$(LC_ALL=C apt-get update 2>&1 | tee /dev/stderr) || status=$?
    if [ "$status" -eq 0 ]; then return 0; fi
    [[ $output == *"Could not get lock"* ]] || die "apt-get update failed"
    if [ "$attempt" -lt 30 ]; then sleep 10; fi
  done
  die "apt-get update failed after 30 attempts. Check the apt output, then retry."
}

ensure_prereqs() {
  local pkgs=() c
  for c in "$@"; do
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
    apt_update
    apt-get -o DPkg::Lock::Timeout=300 install -y "${pkgs[@]}" || die "apt-get install failed"
  fi
}

find_nix_bin() {
  local candidate packed
  if command -v nix; then return; fi
  for candidate in /root/.nix-profile/bin/nix /root/.local/state/nix/profile/bin/nix \
    /nix/var/nix/profiles/per-user/root/profile/bin/nix /nix/var/nix/profiles/default/bin/nix; do
    if [ -x "$candidate" ]; then printf '%s\n' "$candidate"; return; fi
  done
  if [ -e /nix/unpacked ] && [ -s /nix/first-system ]; then
    packed=$(cat /nix/first-system)
    if [ -x "$packed/sw/bin/nix" ]; then printf '%s\n' "$packed/sw/bin/nix"; return; fi
  fi
  if [ -e /nix/.senorvps-managed ]; then
    for candidate in /nix/store/*-nix-*/bin/nix; do
      if [ -x "$candidate" ]; then printf '%s\n' "$candidate"; return; fi
    done
  fi
  return 1
}

ensure_nix() {
  local installer_digest
  if [ ! -d /nix ]; then
    # shellcheck disable=SC2174
    mkdir -m 0755 -p /nix || die "cannot create /nix: stop"
    : > /nix/.senorvps-managed || die "cannot write /nix/.senorvps-managed: stop"
  fi
  if ! NIX_BIN=$(find_nix_bin); then
    step "install Nix (single-user)"
    nix_tmp=$(mktemp -d) || die "cannot create temporary directory"
    curl -fL --proto '=https' --proto-redir '=https' "$nix_installer_url" -o "$nix_tmp/install-nix.sh" ||
      die "download of the Nix installer failed"
    installer_digest=$(sha256sum < "$nix_tmp/install-nix.sh") || die "cannot hash the Nix installer"
    [ "${installer_digest%% *}" = "$nix_installer_sha256" ] || die "Nix installer checksum mismatch"
    HOME=/root USER=root NIX_BECOME=true NIX_CONFIG="build-users-group =" \
      sh "$nix_tmp/install-nix.sh" --no-daemon --yes --no-channel-add --no-modify-profile < /dev/null ||
      die "Nix installation failed"
    rm -rf -- "$nix_tmp"
    nix_tmp=
    NIX_BIN=$(find_nix_bin) || die "Nix installation finished but the nix binary was not found"
  fi
  PATH="$(dirname "$NIX_BIN"):$PATH"
  export PATH
}

ensure_nix_build_users() {
  local i u group users
  users=$(getconf _NPROCESSORS_ONLN) || die "cannot count CPUs for Nix build users"
  [[ $users =~ ^[1-9][0-9]*$ ]] || die "invalid CPU count for Nix build users: $users"
  if [ "$users" -lt 8 ]; then users=8; fi
  getent group nixbld >/dev/null 2>&1 || groupadd -r nixbld || die "cannot create the nixbld group"
  for ((i = 1; i <= users; i++)); do
    u=nixbld$i
    if getent passwd "$u" >/dev/null 2>&1; then
      usermod -aG nixbld "$u" || die "cannot add $u to the nixbld group"
    else
      useradd -r -M -g nixbld -G nixbld -d /var/empty -s /usr/sbin/nologin -c "Nix build user $i" "$u" ||
        die "cannot create $u"
    fi
  done
  # Nix uses the explicit group member list, even for users with nixbld as their primary group.
  group=$(getent group nixbld) || die "cannot read the nixbld group"
  [ -n "${group##*:}" ] || die "the nixbld group has no members"
  if [ -d /nix/store ]; then
    chown root:nixbld /nix/store && chmod 1775 /nix/store || die "cannot set Nix store permissions"
  fi
}

build_system() {
  local cfg=$1 end_pct=$2 out rc=0 cache
  local build_label="Preparing NixOS"
  local substituters=https://cache.nixos.org
  local trusted_keys='cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY='
  local cache_opts=()
  cache=$(check_toml_file /nixos/vps/server.toml cache) || die "cannot read build cache settings from server.toml"
  if [ -n "$cache" ]; then
    substituters="${cache%%$'\n'*} $substituters"
    trusted_keys="${cache#*$'\n'} $trusted_keys"
    cache_opts+=(--option fallback true)
  fi
  if [ "$verbose" -eq 1 ]; then build_label="Building NixOS"; fi
  progress 18 "$build_label"
  ensure_nix_build_users
  out=$(
    NIX_CONFIG="" \
    NIX_REMOTE=local \
    NIX_SSL_CERT_FILE="${NIX_SSL_CERT_FILE:-/etc/ssl/certs/ca-certificates.crt}" \
    run_nix_build "$end_pct" "$NIX_BIN" --extra-experimental-features "nix-command flakes" build \
      --no-link --print-out-paths --no-write-lock-file \
      --option sandbox true \
      --option sandbox-fallback true \
      --option build-users-group nixbld \
      --option max-jobs 2 \
      --option cores 0 \
      --option max-substitution-jobs 32 \
      --option http-connections 50 \
      --option substituters "$substituters" \
      --option trusted-public-keys "$trusted_keys" \
      "${cache_opts[@]}" \
      "${flake_ref}#nixosConfigurations.${cfg}.config.system.build.toplevel" \
      --override-input settings "path:/nixos/vps/server.toml"
  ) || rc=$?
  case $rc in
    0) ;;
    130|143) exit "$rc" ;;
    *) die "${3:-system build failed: stop}" ;;
  esac
  built_sys=$(printf '%s\n' "$out" | tail -n 1)
  [ -n "$built_sys" ] && [ -x "$built_sys/init" ] || die "system build produced no usable system"
  progress "$end_pct" "Stage trial system"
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
  die "Tailscale join is required so SSH is reachable after reboot; pass --tailscale-authkey-file <path> or run interactively, or pass --allow-unjoined for labs with separately provisioned access"
}

tailscale_login_server_changed() {
  local saved_server=
  [ -n "$ts_login_server" ] || return 1
  if [ -f /nixos/vps/tailscale-login-server ]; then
    saved_server=$(cat /nixos/vps/tailscale-login-server) || die "cannot read the saved Tailscale login server"
  fi
  [ "$ts_login_server" != "$saved_server" ]
}

check_tailscale_ready() {
  if [ -n "$ts_authkey_file" ]; then
    [ -r "$ts_authkey_file" ] && [ -s "$ts_authkey_file" ] ||
      die "Tailscale auth key file is unreadable or empty: $ts_authkey_file"
  elif [ "$allow_unjoined" -eq 0 ] &&
    { [ ! -s /nixos/var/lib/tailscale/tailscaled.state ] || tailscale_login_server_changed; }; then
    if [ "$assume_yes" -eq 1 ] || [ -z "$tty_src" ]; then join_required; fi
  fi
}

check_host_tailscaled() {
  if [ -S /run/tailscale/tailscaled.sock ] || pgrep -x tailscaled >/dev/null 2>&1 ||
    systemctl is-active --quiet tailscaled 2>/dev/null; then
    die "host tailscaled is active. If connected over Tailscale, switch to public SSH or the provider console before running sudo systemctl stop tailscaled, then retry."
  fi
}

stop_tailscale() {
  if [ -n "$ts_pid" ]; then
    kill "$ts_pid" 2>/dev/null || true
    wait "$ts_pid" 2>/dev/null || true
    ts_pid=
  fi
  if [ -n "$ts_log_pid" ]; then
    wait_for_worker "$ts_log_pid"
    ts_log_pid=
  fi
  if [ -n "$ts_key" ]; then rm -f -- "$ts_key"; ts_key=; fi
  if [ -n "$ts_run" ]; then rm -rf -- "$ts_run"; ts_run=; fi
}

tailscale_status() {
  { timeout --signal=KILL "${3:-2}" "$1" --socket="$2" status --json 2>/dev/null || true; } |
    python3 -c '
import ipaddress, json, re, sys

status = json.load(sys.stdin)
node = status.get("Self") or {}
state = status.get("BackendState") or ""
if not re.fullmatch(r"[A-Za-z]*", state):
    state = ""
ip = ""
for address in node.get("TailscaleIPs") or status.get("TailscaleIPs") or []:
    try:
        candidate = ipaddress.IPv4Address(address)
    except ValueError:
        continue
    if not candidate.is_unspecified:
        ip = str(candidate)
        break
dns = (node.get("DNSName") or "").rstrip(".")
label = r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
if len(dns) > 253 or not re.fullmatch(rf"{label}(?:\.{label})*", dns):
    dns = ""
print(state, "true" if node.get("Online") is True else "false", ip, dns, sep="\n")
' 2>/dev/null
}

wait_for_tailscale() {
  local cli=$1 sock=$2 mode=$3 remaining
  local until=$((SECONDS + 15))
  local -a status
  while [ "$SECONDS" -lt "$until" ]; do
    remaining=$((until - SECONDS))
    if [ "$remaining" -gt 2 ]; then remaining=2; fi
    mapfile -t status < <(tailscale_status "$cli" "$sock" "$remaining")
    if [ "${status[0]:-}" = Running ] && [ "${status[1]:-}" = true ] &&
      { [ -n "${status[2]:-}" ] || [ -n "${status[3]:-}" ]; }; then
      ts_ip=${status[2]:-}
      ts_dns=${status[3]:-}
      return 0
    fi
    if [ "$mode" = reuse ] && [ "${status[1]:-}" = true ]; then
      case ${status[0]:-} in NoState|Starting|Running|'') ;; *) return 1 ;; esac
    fi
    if [ "$SECONDS" -lt "$until" ]; then sleep 1; fi
  done
  return 1
}

join_host_tailscale() {
  local sys=$1 ts_host=$2 ts_sock ts_cli rc ts_log_fd line up_input=/dev/null reuse_state=0 force_reauth=0
  rm -f /nixos/vps/tailscale-joined /nixos/vps/tailscale-addr
  if [ "$allow_unjoined" -eq 1 ] && [ -z "$ts_authkey_file" ]; then
    step "skip Tailscale join (--allow-unjoined)"
    return
  fi
  check_host_tailscaled
  step "join Tailscale"
  progress 92 "Join Tailscale"
  [ -n "$ts_host" ] || ts_host=$(hostname -s)
  if [ -n "$ts_authkey_file" ]; then
    ts_key=$(umask 077; mktemp /tmp/senorvps-ts-key.XXXXXX)
    cat -- "$ts_authkey_file" > "$ts_key"
    [ -s "$ts_key" ] || die "Tailscale auth key file is empty"
  fi
  if [ -s /nixos/var/lib/tailscale/tailscaled.state ]; then
    if tailscale_login_server_changed; then force_reauth=1; else reuse_state=1; fi
  fi
  mkdir -p /nixos/var/lib/tailscale /nixos/vps /nixos/var/log
  ts_run=$(mktemp -d)
  ts_sock=$ts_run/tailscaled.sock
  ts_cli=$sys/sw/bin/tailscale
  exec {ts_log_fd}> >(redact_keys > /nixos/var/log/tailscale-join.log)
  ts_log_pid=$!
  "$sys/sw/bin/tailscaled" --statedir=/nixos/var/lib/tailscale --state=/nixos/var/lib/tailscale/tailscaled.state \
    --socket="$ts_sock" >&"$ts_log_fd" 2>&1 < /dev/null &
  ts_pid=$!
  exec {ts_log_fd}>&-
  for _ in $(seq 30); do
    kill -0 "$ts_pid" 2>/dev/null || break
    [ -S "$ts_sock" ] && break
    sleep 1
  done
  if ! kill -0 "$ts_pid" 2>/dev/null || [ ! -S "$ts_sock" ]; then
    die "temporary tailscaled did not become ready. See /nixos/var/log/tailscale-join.log"
  fi

  if [ -n "$ts_key" ] || [ "$reuse_state" -eq 0 ] ||
    ! wait_for_tailscale "$ts_cli" "$ts_sock" reuse; then
    local ts_args=(--socket="$ts_sock" up --hostname="$ts_host")
    if [ -n "$ts_key" ]; then
      ts_args+=(--auth-key="file:$ts_key")
    elif [ "$assume_yes" -eq 0 ] && [ -n "$tty_src" ]; then
      up_input=$tty_src
    else
      join_required
    fi
    if [ -n "$ts_login_server" ]; then ts_args+=(--login-server="$ts_login_server"); fi
    if [ "$force_reauth" -eq 1 ]; then ts_args+=(--force-reauth); fi
    while :; do
      rc=0
      clear_progress
      # Keep the sign-in link usable on the terminal and redact the saved copy.
      timeout --foreground 600 "$ts_cli" "${ts_args[@]}" < "$up_input" 2>&1 |
        while IFS= read -r line || [ -n "$line" ]; do
          printf '%s\n' "$line" >&"$install_stderr"
          printf '%s\n' "$line"
        done | redact_keys >> "$install_log" || rc=$?
      case $rc in
        0)
          if wait_for_tailscale "$ts_cli" "$ts_sock" joined; then break; fi
          if [ "$up_input" != /dev/null ]; then
            ask_bool "Tailscale did not come online with an SSH address. Retry sign-in?" true
            if [ "$reply_bool" = true ]; then continue; fi
          fi
          die "Tailscale did not come online with an SSH address. Check tailnet approval and /nixos/var/log/tailscale-join.log, then retry."
          ;;
        130|143) exit "$rc" ;;
        124)
          [ "$up_input" != /dev/null ] || die "Tailscale sign-in timed out"
          ask_bool "Tailscale sign-in timed out. Retry?" true
          [ "$reply_bool" = true ] || die "Tailscale sign-in timed out. The staged install is available to retry."
          ;;
        *) die "Tailscale join failed. See /nixos/var/log/tailscale-join.log" ;;
      esac
    done
    if [ -n "$ts_login_server" ]; then
      printf '%s\n' "$ts_login_server" > /nixos/vps/tailscale-login-server
      chmod 0644 /nixos/vps/tailscale-login-server
    fi
  fi
  printf '%s\n' "$ts_ip" "$ts_dns" > /nixos/vps/tailscale-addr
  touch /nixos/vps/tailscale-joined
  stop_tailscale
}

post_install_summary() {
  local backup_configured=$1 reboot_cmd=reboot
  if [ -n "${SUDO_USER:-}" ]; then reboot_cmd="sudo reboot"; fi
  step "ready to restart"
  progress 100 "Ready to reboot"
  if [ "$progress_visible" -eq 1 ]; then
    printf '\n' >&"$install_stderr"
    progress_visible=0
  fi
  {
    df -h / | tail -n 1
    printf '\n%s\n\n' "SenorVPS is ready for its first trial boot."
    echo "1. Start the trial boot:"
    printf '   %s\n' "$reboot_cmd"
    echo "   Public SSH closes on reboot. Root SSH login is disabled. Sign in as admin."
    echo "2. Connect from a device on your tailnet:"
    if [ -n "$ts_ip" ]; then printf '   ssh admin@%s\n' "$ts_ip"; fi
    if [ -n "$ts_dns" ]; then printf '   ssh admin@%s\n' "$ts_dns"; fi
    if [ -z "$ts_ip" ] && [ -z "$ts_dns" ]; then
      echo "   Using your separately provisioned lab access, run sudo vps-join, then connect over Tailscale SSH (standard provider consoles cannot log in)."
    fi
    printf '3. Confirm within %s seconds of boot or the server automatically rolls back to the old OS:\n' "$deadline"
    echo "   sudo vps-confirm"
    echo "4. Open T3 Code on your tailnet if confirm did not already do so:"
    echo "   sudo vps-join"
    echo "5. Check status and notices:"
    echo "   sudo vps-status"
    echo "6. Optional: reclaim old OS disk space after confirming:"
    echo "   sudo vps-finish"
    if [ "$backup_configured" -eq 1 ]; then
      echo "After the first backup, save /persist/vps/secrets/backup-key off this server, then run sudo vps-ack-backup-key."
    fi
    echo "Check Tailscale key expiry at https://login.tailscale.com/admin/machines"
    show_restore_notice
  } >&"$install_stdout"
  if [ "$do_reboot" -eq 1 ]; then
    step "rebooting"
    sync
    reboot
  fi
}

prepare_restore_password() {
  local pw=
  if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
    [ -r "$RESTIC_PASSWORD_FILE" ] && [ -s "$RESTIC_PASSWORD_FILE" ] || die "backup password file is not readable or empty: $RESTIC_PASSWORD_FILE"
  elif [ -n "${RESTIC_PASSWORD:-}" ]; then
    :
  else
    [ -n "$tty_src" ] || die "--restore needs RESTIC_PASSWORD_FILE, RESTIC_PASSWORD, or an interactive terminal"
    printf 'Backup password: ' >&"$install_stderr"
    IFS= read -rs pw <&"$input_fd" || pw=
    printf '\n' >&"$install_stderr"
    [ -n "$pw" ] || die "backup password is empty: stop, nothing changed"
    restore_pw_file=$(umask 077; mktemp /tmp/senorvps-restic-key.XXXXXX) || die "cannot create temporary password file"
    chmod 600 "$restore_pw_file"
    printf '%s\n' "$pw" > "$restore_pw_file"
    pw=
    export RESTIC_PASSWORD_FILE="$restore_pw_file"
  fi
}

fetch_restore_script() {
  local sys=$1
  restore_script=$sys/etc/vps/source/host/restore.sh
  [ -r "$restore_script" ] || die "restore.sh is missing from the built system: stop"
}

arm_trial() {
  local sys=$1 uuid bootuuid bootfs params sub_nix sub_persist ts_host backup_configured=0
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
  ts_host=$(check_toml_file /nixos/vps/server.toml name)
  if toml_has_backup /nixos/vps/server.toml; then backup_configured=1; fi
  join_host_tailscale "$sys" "$ts_host"
  step "boot entry"
  progress 96 "Arm trial boot"
  TRIAL=install DEADLINE="$deadline" "$sys/sw/bin/vps-boot" "$sys" trial
  grub-editenv /boot/grub/grubenv set vps_try=1
  sync
  post_install_summary "$backup_configured"
}

stage_channel() {
  # Invalidate the saved association before changing the key.
  rm -f -- "$staged_channel_file" || die "cannot clear the saved update channel"
  if [ -z "$config_channel" ]; then
    rm -f /nixos/vps/release.pub || die "cannot clear the saved release public key"
  elif [ -n "$release_key" ]; then
    install -m 0644 /dev/stdin /nixos/vps/release.pub <<< "$release_key" || die "cannot save the release public key"
  fi
  install -m 0600 /dev/stdin "$staged_channel_file" <<< "$config_channel" || die "cannot save the update channel"
}

direct_install() {
  local sys built_sys toml_before toml_after mid keydir
  step "prepare Nix"
  progress 5 "Prepare Nix"
  start_heartbeat
  ensure_nix
  stop_heartbeat
  step "prepare host configuration"
  progress 15 "Prepare host configuration"
  mkdir -p /nixos/vps/network /nixos/vps/update /nixos/var/lib/vps/ssh /nixos/var/lib/tailscale /nixos/var/log /nixos/etc
  if [ ! -e /persist ]; then ln -sfn /nixos /persist; fi
  rm -f /nixos/vps/disk.env
  cp -- "$toml_src" /nixos/vps/server.toml || die "cannot copy server.toml: stop"
  (umask 077; printf '%s\n' "$flake_ref" > /nixos/vps/flake-ref) || die "cannot save the flake reference"
  stage_channel
  mid=
  if [ -r /etc/machine-id ]; then mid=$(tr -d '\n' < /etc/machine-id); fi
  if [ -z "$mid" ] && [ -r /nixos/etc/machine-id ]; then mid=$(tr -d '\n' < /nixos/etc/machine-id); fi
  if [ -z "$mid" ]; then mid=$(tr -d '-' < /proc/sys/kernel/random/uuid); fi
  printf '%s\n' "$mid" > /nixos/etc/machine-id
  keydir=/nixos/var/lib/vps/ssh
  if [ -s /etc/ssh/ssh_host_ed25519_key ] && [ -r /etc/ssh/ssh_host_ed25519_key.pub ]; then
    install -m 600 /etc/ssh/ssh_host_ed25519_key "$keydir/host_ed25519"
    install -m 644 /etc/ssh/ssh_host_ed25519_key.pub "$keydir/host_ed25519.pub"
  elif [ ! -s "$keydir/host_ed25519" ] || [ ! -s "$keydir/host_ed25519.pub" ]; then
    rm -f -- "$keydir/host_ed25519" "$keydir/host_ed25519.pub"
    ssh-keygen -q -t ed25519 -N "" -C senorvps -f "$keydir/host_ed25519" || die "cannot generate SSH host key: stop"
    chmod 600 "$keydir/host_ed25519"
    chmod 644 "$keydir/host_ed25519.pub"
  fi
  copy_network_config
  toml_before=$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)
  step "build system"
  build_system "$cfg_name" 88
  sys=$built_sys
  [ "$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)" = "$toml_before" ] ||
    die "server.toml changed during the build. Retry with the final settings."
  printf '%s\n' "$sys" > /nix/first-system
  mkdir -p /nix/var/nix/profiles /nix/var/nix/gcroots
  ln -sfn "$sys" /nix/var/nix/profiles/system-1-link
  ln -sfn system-1-link /nix/var/nix/profiles/system
  ln -sfn /nix/var/nix/profiles /nix/var/nix/gcroots/profiles
  if [ -n "$restore_repo" ]; then
    step "restore data"
    fetch_restore_script "$sys"
    progress 88 "Restore data"
    clear_progress
    run_restore "$restore_script" "$restore_repo" || die "restore failed: stop"
    show_restore_notice
    toml_after=$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)
    validate_toml_file /nixos/vps/server.toml
    if [ "$toml_after" != "$toml_before" ]; then
      step "rebuild system with restored server.toml"
      build_system "$cfg_name" 91 "rebuild with restored server.toml failed: stop"
      sys=$built_sys
      [ "$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)" = "$toml_after" ] ||
        die "server.toml changed during the build. Retry with the final settings."
      printf '%s\n' "$sys" > /nix/first-system
      ln -sfn "$sys" /nix/var/nix/profiles/system-1-link
      ln -sfn system-1-link /nix/var/nix/profiles/system
    fi
    # Prefer the snapshot's key. An explicit fallback must match the restored channel.
    if [ "$config_channel" != "$channel" ] || [ -s /nixos/vps/release.pub ]; then release_key=; fi
    stage_channel
    toml_before=$toml_after
  fi
  printf '%s\n' "${toml_before:0:16}" > /nixos/vps/update/toml
  arm_trial "$sys"
}

prompt_channel_keys() {
  local advanced=$1 preview
  [ -n "$channel" ] || return 0
  if [ "$channel" = "$default_channel" ]; then
    channel_key=${channel_key:-$default_channel_key}
    release_key=${release_key:-$default_release_key}
    return 0
  fi
  if [ "$advanced" = true ] || [ -z "$channel_key" ]; then
    while :; do
      if [ -n "$channel_key" ]; then
        preview=${channel_key:0:24}
        if [ "${#channel_key}" -gt 24 ]; then preview+=...; fi
        prompt_line "Cache public key [$preview] (Enter to keep): " "$channel_key"
      else
        prompt_line "Cache public key: " ""
      fi
      if valid_token "$reply"; then
        channel_key=$reply
        break
      fi
      echo "A cache public key is required when a channel is set." >&2
    done
  fi
  if [ -z "$pub" ] &&
    { [ "$advanced" = true ] || { [ -z "$dry_run" ] && [ -z "$release_key" ]; }; }; then
    while :; do
      if [ -n "$release_key" ]; then
        preview=${release_key:0:24}
        if [ "${#release_key}" -gt 24 ]; then preview+=...; fi
        prompt_line "Minisign release public key [$preview] (Enter to keep): " "$release_key"
      elif [ -n "$dry_run" ]; then
        prompt_line "Minisign release public key [none] (optional for dry run): " ""
      else
        prompt_line "Minisign release public key (required): " ""
      fi
      if { [ -n "$dry_run" ] && [ -z "$reply" ]; } || valid_token "$reply"; then
        release_key=$reply
        break
      fi
      echo "A minisign release public key is required when a channel is set." >&2
    done
  fi
}

setup_wizard() {
  local key_line listed add_more agent_default advanced_hint="Enter for recommended defaults"
  echo "Prerequisite: you will need a Tailscale account (free tier works) to connect after reboot." >&2
  while :; do
    prompt_line "Server name [$name]: " "$name"
    if validate_name "$reply"; then
      name=$reply
      break
    fi
    echo "Invalid server name. Use letters, digits, hyphens, or underscores." >&2
  done
  for listed in "${detected_keys[@]}"; do printf '  %s\n' "$listed" >&2; done
  if [ "$skipped_key_options" -eq 1 ]; then
    echo "Skipped option-prefixed keys in authorized_keys, such as cloud-init restricted keys." >&2
  fi
  while :; do
    if [ "${#ssh_keys[@]}" -eq 0 ]; then
      echo "On your computer run: cat ~/.ssh/id_ed25519.pub (no file? run: ssh-keygen -t ed25519)" >&2
      prompt_line "Admin SSH keys (paste a public key, or prefix it with 'add ' to enter more): " ""
    else
      prompt_line "Admin SSH keys (${#ssh_keys[@]} ready, Enter to keep, paste to add, 'add ' to enter more, or type clear): " ""
    fi
    key_line=$(trim_space "$reply")
    case $key_line in
      "")
        if [ "${#ssh_keys[@]}" -gt 0 ]; then break; fi
        echo "At least one admin SSH public key is required." >&2
        continue
        ;;
      clear) ssh_keys=(); continue ;;
    esac
    add_more=0
    if [[ $key_line == "add "* ]]; then
      key_line=$(trim_space "${key_line#add }")
      add_more=1
    fi
    if ! validate_ssh_key "$key_line"; then
      echo "Invalid SSH public key. Paste the full line from your .pub file." >&2
      continue
    fi
    append_key "$key_line"
    if [ "$add_more" -eq 0 ]; then break; fi
  done
  search_timezones
  if [ "$advanced_explicit" -eq 1 ]; then advanced_hint="Enter to keep current settings"; fi
  ask_bool "Configure advanced options (agent root, T3 version, updates, backups, fleet)?" false "$advanced_hint"
  if [ "$reply_bool" = false ]; then
    prompt_channel_keys false
    return
  fi
  echo "Advanced options:" >&2
  agent_default=false
  if [ "$agent_root" -eq 1 ]; then agent_default=true; fi
  ask_bool "Allow the agent user sudo as root?" "$agent_default" "Enter to keep"
  if [ "$reply_bool" = true ]; then agent_root=1; else agent_root=0; fi
  while :; do
    prompt_line "Initial T3 Code version [${t3_first:-latest}] (Enter to keep, or pin e.g. 0.1.17; 'clear' for latest): " "$t3_first"
    if [ "$reply" = clear ]; then reply=; fi
    if [[ $reply =~ $t3_re ]]; then
      t3_first=$reply
      break
    fi
    echo "Invalid version. Use a version like 0.1.17 or enter clear for latest." >&2
  done
  while :; do
    prompt_line "Update channel URL [${channel:-off}] (Enter to keep, 'off' or 'clear' to disable): " "$channel"
    case $reply in off|clear) reply= ;; esac
    if validate_channel "$reply"; then
      if [ -z "$reply" ] || [ "$reply" != "$channel" ]; then
        channel_key=
        release_key=
      fi
      channel=$reply
      break
    fi
    echo "$channel_error" >&2
  done
  prompt_channel_keys true
  while :; do
    prompt_line "Backup target [${backup_to:-off}] (Enter to keep, 'off' or 'clear' to disable): " "$backup_to"
    case $reply in off|clear) reply= ;; esac
    if [[ $reply =~ $backup_credentials_re ]]; then
      echo "Enter the repository without a password or query string. Put credentials in /persist/vps/secrets/backup.env." >&2
      continue
    fi
    if validate_backup_to "$reply"; then
      backup_to=$reply
      break
    fi
    echo "Invalid backup target. Use a single repository URL or path without spaces." >&2
  done
  while :; do
    prompt_line "Fleet slot 0..6 [$fleet_slot] (0 = standalone default, Enter to keep): " "$fleet_slot"
    if [[ $reply =~ ^[0-6]$ ]]; then
      fleet_slot=$reply
      break
    fi
    echo "Fleet slot must be an integer from 0 to 6." >&2
  done
  reply_bool=false
  if [ "$fleet_slot" -eq 0 ] && [ -z "$fleet_peers_csv" ]; then
    ask_bool "Configure fleet peers?" false
  fi
  if [ "$fleet_slot" -gt 0 ] || [ -n "$fleet_peers_csv" ] || [ "$reply_bool" = true ]; then
    while :; do
      prompt_line "Fleet peers [${fleet_peers_csv:-none}] (comma-separated, Enter to keep, 'off' or 'clear' to remove all): " "$fleet_peers_csv"
      case $reply in off|clear) reply= ;; esac
      fleet_peers_csv=$reply
      if parse_peers "$fleet_peers_csv" 2>/dev/null; then
        break
      fi
      echo "Invalid fleet peers. Use comma-separated hostnames, IPs, or bracket IPv6 with optional ports." >&2
    done
  fi
}

main() {
  name=${VPS_NAME:-}
  timezone=${VPS_TIMEZONE:-}
  ssh_keys=()
  ssh_keys_explicit=0
  config_explicit=0
  local advanced_explicit=0
  agent_root=0
  t3_first=
  channel=
  channel_explicit=0
  channel_key=
  channel_key_explicit=0
  release_key=
  release_key_explicit=0
  backup_to=
  fleet_slot=0
  fleet_peers_csv=
  peers=()
  server_toml_file=
  pub=${SENORVPS_PUB_URL:-}
  pub_sha256=${SENORVPS_PUB_SHA256:-}
  flake_ref=github:thisisgm/senorvps/main
  ts_authkey_file=${TS_AUTHKEY_FILE:-}
  ts_login_server=${TS_LOGIN_SERVER:-}
  restore_repo=
  deadline=900
  do_reboot=0
  allow_unjoined=0
  assume_yes=0
  dry_run=
  host_arch=
  cfg_name=
  input_fd=0
  tty_src=
  reply=
  reply_bool=false
  NIX_BIN=
  workdir=
  toml_tmp=
  toml_src=
  toml_validation_deferred=0
  restore_script=
  restore_pw_file=
  restore_log_fd=
  restore_pid=
  restore_dir=
  ts_pid=
  ts_log_pid=
  ts_key=
  ts_run=
  script_tmp=
  nix_tmp=
  detected_keys=()
  skipped_key_options=0
  ts_ip=
  ts_dns=
  init_install_ui
  trap 'finish_install "$?"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  local actual_sha256 key_val pub_installer require_release_key staged_profile recorded_sha
  local staged_toml=/nixos/vps/server.toml staged_digest=/nixos/vps/update/toml
  local staged_rebuild=0 config_channel=
  local delegate_args=()

  if [[ -v VPS_NAME || -v VPS_TIMEZONE || -v VPS_SSH_KEYS_FILE || -n "$pub" ]]; then
    config_explicit=1
  fi
  while [ $# -gt 0 ]; do
    case ${1%%=*} in
      --agent-root|--t3-first|--t3-version|--channel|--channel-key|--release-key|\
      --backup-to|--fleet-slot|--fleet-peer|--fleet-peers)
        advanced_explicit=1
        config_explicit=1 ;;
      --name|--timezone|--ssh-key|--ssh-keys-file|--server-toml|--restore|--flake|--pub)
        config_explicit=1 ;;
    esac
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
        validate_ssh_key "$key_val" || die "invalid SSH public key (use the full line from your .pub file)"
        append_key "$key_val"
        ssh_keys_explicit=1
        shift 2
        ;;
      --ssh-key=*)
        key_val=${1#*=}
        validate_ssh_key "$key_val" || die "invalid SSH public key (use the full line from your .pub file)"
        append_key "$key_val"
        ssh_keys_explicit=1
        shift
        ;;
      --ssh-keys-file)
        [ $# -ge 2 ] || die "--ssh-keys-file needs a path"
        load_key_file "$2" 1
        ssh_keys_explicit=1
        shift 2
        ;;
      --ssh-keys-file=*)
        load_key_file "${1#*=}" 1
        ssh_keys_explicit=1
        shift
        ;;
      --agent-root) agent_root=1; shift ;;
      --t3-first|--t3-version)
        [ $# -ge 2 ] || die "$1 needs a value"
        t3_first=$2
        shift 2
        ;;
      --t3-first=*|--t3-version=*) t3_first=${1#*=}; shift ;;
      --channel)
        [ $# -ge 2 ] || die "--channel needs a value"
        channel=$2; channel_explicit=1
        shift 2
        ;;
      --channel=*) channel=${1#*=}; channel_explicit=1; shift ;;
      --channel-key)
        [ $# -ge 2 ] || die "--channel-key needs a value"
        channel_key=$2; channel_key_explicit=1
        shift 2
        ;;
      --channel-key=*) channel_key=${1#*=}; channel_key_explicit=1; shift ;;
      --release-key)
        [ $# -ge 2 ] || die "--release-key needs a value"
        release_key=$2; release_key_explicit=1
        shift 2
        ;;
      --release-key=*) release_key=${1#*=}; release_key_explicit=1; shift ;;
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
      --fleet-peer)
        [ $# -ge 2 ] && validate_peer "$2" || die "--fleet-peer needs a valid peer"
        fleet_peers_csv=${fleet_peers_csv:+$fleet_peers_csv,}$2
        shift 2
        ;;
      --fleet-peer=*)
        validate_peer "${1#*=}" || die "--fleet-peer needs a valid peer"
        fleet_peers_csv=${fleet_peers_csv:+$fleet_peers_csv,}${1#*=}
        shift
        ;;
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
      --pub-sha256)
        [ $# -ge 2 ] || die "--pub-sha256 needs a value"
        pub_sha256=$2
        shift 2
        ;;
      --pub-sha256=*) pub_sha256=${1#*=}; shift ;;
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
        if [ $# -lt 2 ] || [ -z "$2" ] || [[ $2 == -* ]]; then
          die "--dry-run needs a value: stop, nothing changed"
        fi
        dry_run=$2
        shift 2
        ;;
      --dry-run=*)
        dry_run=${1#*=}
        [ -n "$dry_run" ] || die "--dry-run needs a value: stop, nothing changed"
        shift
        ;;
      -v|--verbose) verbose=1; shift ;;
      -y|--yes) assume_yes=1; shift ;;
      *) die "unknown option: $1 (use --help)" ;;
    esac
  done

  if [ -z "$channel" ] && {
    [ "$release_key_explicit" -eq 1 ] ||
      { [ "$channel_key_explicit" -eq 1 ] && { [ -z "$pub" ] || [ "$channel_explicit" -eq 1 ]; }; }
  }; then
    die "--channel-key and --release-key require --channel"
  fi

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
  if [ -n "$pub" ] && ! validate_channel "$pub"; then
    die "invalid --pub URL: $channel_error"
  fi
  if [ -z "$flake_ref" ] || [[ $flake_ref == *[[:space:]]* ]]; then
    die "--flake must be a non-empty flake reference"
  fi
  if ! [[ $deadline =~ ^[1-9][0-9]*$ ]]; then
    die "deadline must be a positive integer: $deadline"
  fi
  if [ -n "$ts_login_server" ] && ! valid_token "$ts_login_server"; then
    die "--tailscale-login-server must be a single token or URL"
  fi
  if [ -n "$restore_repo" ] && ! valid_token "$restore_repo"; then
    die "--restore must be a single repository URL or path"
  fi
  if [ -n "$dry_run" ]; then
    if [ -d "$dry_run" ]; then die "--dry-run path is a directory: $dry_run"; fi
  else
    if [ -n "$pub" ] && ! [[ $pub_sha256 =~ ^[0-9A-Fa-f]{64}$ ]]; then
      die "--pub requires --pub-sha256 <64-hex> or SENORVPS_PUB_SHA256: stop, nothing changed"
    fi
    if [ -n "$pub" ]; then progress_enabled=0; fi
    install_preflight
    if [ -z "$pub" ]; then direct_preflight; fi
    check_host_tailscaled
    check_tailscale_ready
    staged_profile=/nix/var/nix/profiles/system-1-link
    if [ "$config_explicit" -eq 0 ] && [ -x "$staged_profile/init" ] &&
      [ -r "$staged_toml" ] && [ -f "$staged_digest" ]; then
      actual_sha256=$(sha256sum < "$staged_toml") || die "cannot hash staged server.toml"
      recorded_sha=$(cat "$staged_digest") || die "cannot read the staged build digest"
      if [ "${actual_sha256:0:16}" != "$recorded_sha" ]; then
        step "server.toml changed since the staged build. Rebuilding with the updated settings."
        server_toml_file=$staged_toml
        staged_rebuild=1
        if [ -f /nixos/vps/flake-ref ]; then
          flake_ref=$(cat /nixos/vps/flake-ref) || die "cannot read the saved flake reference"
          [[ -n $flake_ref && $flake_ref != *[[:space:]]* ]] || die "invalid saved flake reference"
        fi
      elif [ -s /nixos/vps/disk.env ] && [ "$assume_yes" -eq 0 ]; then
        ask_bool "Existing staged SeñorVPS install found. Retry with its saved settings? (n to start over; to keep other settings, edit /nixos/vps/server.toml and rerun)" true
        if [ "$reply_bool" = true ]; then
          start_install_log
          step "install prerequisites"
          progress 0 "Install prerequisites"
          start_heartbeat
          ensure_prereqs python3 ssh-keygen grub-editenv pgrep
          stop_heartbeat
          progress 5 "Check staged settings"
          validate_toml_file "$staged_toml"
          arm_trial "$(readlink -f "$staged_profile")"
          return
        fi
      fi
    fi
  fi

  workdir=$(mktemp -d) || die "cannot create temporary directory"
  toml_src=$workdir/server.toml

  if [ -n "$server_toml_file" ]; then
    cp -- "$server_toml_file" "$toml_src" || die "cannot read server.toml: $server_toml_file"
  elif [ -n "$restore_repo" ]; then
    write_restore_bootstrap_toml "$toml_src"
  else
    if [ "$channel_explicit" -eq 0 ]; then
      if [ -n "$pub" ]; then channel="${pub%/}/channel"; else channel=$default_channel; fi
    fi
    if [ -z "$pub" ] && [ "$channel" = "$default_channel" ]; then
      channel_key=${channel_key:-$default_channel_key}
      if [ "$release_key_explicit" -eq 0 ]; then release_key=$default_release_key; fi
    fi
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
      setup_wizard
    fi
    if [ "${#ssh_keys[@]}" -eq 0 ]; then
      echo "On your computer run: cat ~/.ssh/id_ed25519.pub (no file? run: ssh-keygen -t ed25519)" >&2
      die "at least one admin SSH public key is required"
    fi
    validate_name "$name" || die "invalid server name: $name"
    validate_timezone "$timezone" || die "invalid timezone: $timezone"
    if [ -n "$channel" ]; then
      validate_channel "$channel" || die "$channel_error"
      [ -n "$channel_key" ] || die "updates.channel requires at least one public key in updates.keys"
      valid_token "$channel_key" || die "invalid channel public key"
    fi
    if [[ $backup_to =~ $backup_credentials_re ]]; then
      die "backup.to must be free of passwords and query strings. Put credentials in /persist/vps/secrets/backup.env."
    fi
    validate_backup_to "$backup_to" || die "invalid backup target: $backup_to"
    [[ $t3_first =~ $t3_re ]] || die "invalid T3 Code version: $t3_first"
    [[ $fleet_slot =~ ^[0-6]$ ]] || die "fleet slot must be 0..6: $fleet_slot"
    parse_peers "$fleet_peers_csv" || die "invalid fleet peers: $fleet_peers_csv"
    write_toml "$toml_src"
  fi

  if [ -n "$release_key" ]; then
    valid_token "$release_key" || die "invalid release public key: $release_key"
  fi
  require_release_key=0
  if [ -z "$pub" ] && [ -z "$dry_run" ] && [ -z "$release_key" ]; then require_release_key=1; fi
  if [ -z "$restore_repo" ]; then validate_toml_file "$toml_src" "$require_release_key" "$staged_rebuild"; fi

  if [ -n "$dry_run" ]; then
    if ! command -v python3 >/dev/null 2>&1; then
      echo "Warning: python3 is unavailable. Full server.toml and SSH key validation will run before installation." >&2
    fi
    copy_atomic "$toml_src" "$dry_run"
    echo "Wrote $dry_run"
    return
  fi

  echo
  if [ -n "$restore_repo" ]; then
    echo "The restored server.toml will replace the temporary bootstrap configuration."
  else
    echo "Configuration:"
    sed 's/^/  /' "$toml_src"
  fi
  echo
  if [ "$assume_yes" -eq 0 ]; then
    ask_bool "Proceed with installation?" true
    [ "$reply_bool" = true ] || die "cancelled"
  fi
  if [ -n "$restore_repo" ]; then prepare_restore_password; fi
  start_install_log

  step "install prerequisites"
  progress 0 "Install prerequisites"
  start_heartbeat
  if [ -n "$pub" ]; then
    ensure_prereqs curl python3
  else
    ensure_prereqs curl xz python3 ssh-keygen grub-editenv tar pgrep ip
  fi
  stop_heartbeat
  if [ "$toml_validation_deferred" -eq 1 ]; then
    command -v python3 >/dev/null 2>&1 || die "python3 is required to validate server.toml"
    validate_toml_file "$toml_src" "$require_release_key" "$staged_rebuild"
  fi

  if [ -n "$pub" ]; then
    step "download packed installer"
    script_tmp=$(mktemp) || die "cannot create temporary file"
    chmod 0700 "$script_tmp"
    pub_installer="${pub%/}/install.sh"
    curl -fsSL -o "$script_tmp" -- "$pub_installer" || die "download of $pub_installer failed: stop"
    actual_sha256=$(sha256sum < "$script_tmp") || die "cannot hash the downloaded installer: stop, nothing changed"
    [ "${actual_sha256%% *}" = "${pub_sha256,,}" ] || die "downloaded installer SHA-256 mismatch: stop, nothing changed"
    delegate_args=(--pub "$pub" --deadline "$deadline")
    if [ -z "$restore_repo" ]; then
      delegate_args+=(--server-toml "$toml_src")
    fi
    if [ -n "$restore_repo" ]; then delegate_args+=(--restore "$restore_repo"); fi
    if [ -n "$ts_authkey_file" ]; then delegate_args+=(--tailscale-authkey-file "$ts_authkey_file"); fi
    if [ -n "$ts_login_server" ]; then delegate_args+=(--tailscale-login-server "$ts_login_server"); fi
    if [ "$allow_unjoined" -eq 1 ]; then delegate_args+=(--allow-unjoined); fi
    if [ "$verbose" -eq 1 ]; then delegate_args+=(--verbose); fi
    if [ "$do_reboot" -eq 1 ]; then delegate_args+=(--reboot); else delegate_args+=(--no-reboot); fi
    stop_install_log
    delegated=1
    if [ "$assume_yes" -eq 0 ]; then
      bash "$script_tmp" "${delegate_args[@]}" <&"$input_fd"
    else
      bash "$script_tmp" "${delegate_args[@]}" < /dev/null
    fi
    return
  fi

  direct_install
}

main "$@"
