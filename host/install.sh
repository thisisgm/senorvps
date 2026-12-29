#!/bin/bash
# One-command installer for a fresh Debian or Ubuntu server: Nix system, trial boot, Tailscale and restore.
set -euo pipefail
# Starts only what is needed: /nix, /nixos, /persist link, one GRUB file, two grubenv keys.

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
Usage: install.sh [options] [seconds-to-confirm]

Options:
  --deadline <sec>                 seconds to confirm the first trial boot (default 900)
  --pub <url>                      download server address (default @PUB_URL@)
  --server-toml <path>             copy a local server.toml instead of downloading one
  --tailscale-authkey-file <path>  join Tailscale before restart with this auth key file
  --tailscale-login-server <url>   custom Tailscale control server for that join
  --hostname <name>                Tailscale hostname (default name from server.toml)
  --restore <repo>                 restore a backup into the new system before restart
  --allow-unjoined                 skip the pre-restart Tailscale join (labs with separate access)
  --reboot                         reboot at the end
  --no-reboot                      do not reboot at the end (default)
  -v, --verbose                    stream full installation output
  -h, --help                       show this help

Environment:
  SENORVPS_PUB_URL, SERVER_TOML_FILE, TS_AUTHKEY_FILE, TS_LOGIN_SERVER,
  RESTIC_PASSWORD_FILE or RESTIC_PASSWORD for --restore
EOF
}

cleanup(){
  stop_restore
  if [ -n "$download_pid" ]; then
    kill -TERM -- "-$download_pid" 2>/dev/null || true
    wait "$download_pid" 2>/dev/null || true
  fi
  if [ "$download_owned" -eq 1 ]; then rm -rf /senorvps.part; fi
  if [ -n "$restore_tmp" ]; then rm -f -- "$restore_tmp"; fi
  if [ -n "$restore_pw_file" ]; then rm -f -- "$restore_pw_file"; fi
  stop_tailscale
}

prompt_line() {
  local prompt=$1 default=$2
  clear_progress
  printf '%s' "$prompt" >&"$install_stderr"
  IFS= read -r reply <&"$input_fd" || die "terminal input closed"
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
        echo "Answer yes or no." >&"$install_stderr"
        ;;
    esac
  done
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

install_preflight() {
  [ "$(id -u)" -eq 0 ] || die "install.sh must run as root (use sudo)"
  if [ -e /persist ] && [ ! -L /persist ]; then die "/persist exists already: stop, nothing changed"; fi
  if [ -L /persist ] && [ "$(readlink -f /persist || true)" != /nixos ]; then die "/persist points somewhere else: stop, nothing changed"; fi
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

ensure_prereqs() {
  local pkgs=() c
  for c in "$@"; do
    if ! command -v "$c" >/dev/null 2>&1; then
      case $c in
        curl) pkgs+=(curl) ;;
        zstd) pkgs+=(zstd) ;;
        python3) pkgs+=(python3) ;;
        ssh-keygen) pkgs+=(openssh-client) ;;
        grub-editenv) pkgs+=(grub-common) ;;
        pgrep) pkgs+=(procps) ;;
        ip) pkgs+=(iproute2) ;;
      esac
    fi
  done
  if [ ! -e /etc/ssl/certs/ca-certificates.crt ]; then pkgs+=(ca-certificates); fi
  if [ "${#pkgs[@]}" -gt 0 ]; then install_host_packages "${pkgs[@]}"; fi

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

install_host_packages() {
  command -v apt-get >/dev/null 2>&1 || die "missing host tools ($*) and apt-get is not available"
  step "install host tools: $*"
  export DEBIAN_FRONTEND=noninteractive
  apt_update
  apt-get -o DPkg::Lock::Timeout=300 install -y "$@" || die "apt-get install failed"
}

read_config() {
  python3 - "$@" <<'PYTHON'
import base64, ipaddress, os, re, shutil, struct, subprocess, sys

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
    with open(sys.argv[1], "rb") as config_file:
        config = tomllib.load(config_file) if tomllib else fallback_load(config_file.read().decode("utf-8"))
    name = config["name"]
    keys = config["admin"]["ssh_keys"]
    channel = config.get("updates", {}).get("channel", "")
    backup = config.get("backup", {}).get("to", "")
    if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9_-]{0,61}[A-Za-z0-9])?", name):
        raise ValueError("name is missing or invalid")
    if not valid_timezone(config.get("timezone", "UTC")):
        raise ValueError("timezone is invalid")
    if not isinstance(keys, list) or not keys or not all(valid_ssh_key(key) for key in keys):
        raise ValueError("admin.ssh_keys contains a missing or invalid SSH public key")
    validate_channel(channel)
    if not isinstance(backup, str) or "\n" in backup or "\r" in backup:
        raise ValueError("backup.to is invalid")
    if re.search(r".*://[^/@]*:[^/@]*@|^sftp:[^/@]*:[^/@]*@|[?]", backup):
        raise ValueError("backup.to must be free of passwords and query strings. Put credentials in /persist/vps/secrets/backup.env.")
except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
    sys.exit("server.toml: " + str(exc))

print(name)
print(int(bool(backup)))
PYTHON
}

# GRUB save_env fails on layered block devices, which can cause rollback boot loops.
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

download_system() {
if [ -e /nix/unpacked ]; then
  step "system already here"
else
  step "download system"
  if [ -e /senorvps.part ] || [ -L /senorvps.part ]; then
    die "system download path already exists: /senorvps.part"
  fi
  download_owned=1
  mkdir -m 0700 /senorvps.part || die "cannot create the system download directory"
  touch /senorvps.part/.senorvps-download
  mkfifo /senorvps.part/archive
  # Use one process group so cleanup can stop both branches of the download.
  set -m
  (
    set +m
    tar -C /senorvps.part --zstd -xf - < /senorvps.part/archive &
    tar_pid=$!
    trap 'wait "$tar_pid" 2>/dev/null || true; exit 143' TERM INT
    got=$(curl -fsS "$pub/system.tar.zst" | tee /senorvps.part/archive | sha256sum) || got=
    wait "$tar_pid" && [ -n "$got" ] && [ "${got%% *}" = "@SYSTEM_SHA256@" ]
  ) &
  download_pid=$!
  set +m
  if ! wait "$download_pid"; then
    download_pid=
    rm -rf /senorvps.part
    die "download is damaged or not ours: stop, nothing changed"
  fi
  download_pid=
  touch /senorvps.part/nix/unpacked; mv /senorvps.part/nix /nix; rm -rf /senorvps.part; fi
  download_owned=0
}

main() {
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
  ts_pid=
  ts_log_pid=
  ts_key=
  ts_run=
  ts_ip=
  ts_dns=
  assume_yes=0
  input_fd=0
  tty_src=
  if [ -t 0 ]; then tty_src=/dev/fd/0; fi
  restore_pw_file=
  restore_tmp=
  restore_log_fd=
  restore_pid=
  restore_dir=
  download_owned=0
  download_pid=
  init_install_ui
  trap 'finish_install "$?"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  while [ $# -gt 0 ]; do
    case $1 in
      --help|-h) usage; exit 0 ;;
      -v|--verbose) verbose=1; shift ;;
      --deadline)
        [ $# -ge 2 ] || die "--deadline needs a value: stop, nothing changed"
        deadline=$2; shift 2 ;;
      --deadline=*) deadline=${1#*=}; shift ;;
      --pub)
        [ $# -ge 2 ] || die "--pub needs a value: stop, nothing changed"
        pub=$2; shift 2 ;;
      --pub=*) pub=${1#*=}; shift ;;
      --server-toml)
        [ $# -ge 2 ] || die "--server-toml needs a value: stop, nothing changed"
        server_toml_file=$2; shift 2 ;;
      --server-toml=*) server_toml_file=${1#*=}; shift ;;
      --tailscale-authkey-file)
        [ $# -ge 2 ] || die "--tailscale-authkey-file needs a value: stop, nothing changed"
        ts_authkey_file=$2; shift 2 ;;
      --tailscale-authkey-file=*) ts_authkey_file=${1#*=}; shift ;;
      --tailscale-login-server)
        [ $# -ge 2 ] || die "--tailscale-login-server needs a value: stop, nothing changed"
        ts_login_server=$2; shift 2 ;;
      --tailscale-login-server=*) ts_login_server=${1#*=}; shift ;;
      --hostname)
        [ $# -ge 2 ] || die "--hostname needs a value: stop, nothing changed"
        hostname_override=$2; hostname_explicit=1; shift 2 ;;
      --hostname=*) hostname_override=${1#*=}; hostname_explicit=1; shift ;;
      --restore)
        [ $# -ge 2 ] || die "--restore needs a value: stop, nothing changed"
        restore_repo=$2; shift 2 ;;
      --restore=*) restore_repo=${1#*=}; shift ;;
      --allow-unjoined) allow_unjoined=1; shift ;;
      --reboot) do_reboot=1; shift ;;
      --no-reboot) do_reboot=0; shift ;;
      -*)
        usage >&2; die "unknown option: $1: stop, nothing changed" ;;
      *)
        if [ "$positional_deadline" -eq 0 ] && [[ $1 =~ ^[1-9][0-9]*$ ]]; then
          deadline=$1; positional_deadline=1; shift
        else
          usage >&2; die "unexpected argument: $1: stop, nothing changed"
        fi
        ;;
    esac
  done

  [[ $deadline =~ ^[1-9][0-9]*$ ]] || die "deadline must be a positive integer: stop, nothing changed"
  [ -n "$pub" ] || die "download address is empty: stop, nothing changed"
  if [ "$hostname_explicit" = 1 ] && [ -z "$hostname_override" ]; then
    die "hostname is empty: stop, nothing changed"
  fi
  if [ -n "$server_toml_file" ] && [ -n "$restore_repo" ]; then
    die "--server-toml cannot be combined with --restore: stop, nothing changed"
  fi
  if [ -n "$server_toml_file" ] && [ ! -r "$server_toml_file" ]; then
    die "server.toml file not readable: $server_toml_file: stop, nothing changed"
  fi
  host_arch=$(uname -m)
  [ "$host_arch" = "@ARCH@" ] || die "installer is for @ARCH@, this machine is $host_arch: stop, nothing changed"
  cfg_name=server
  if [ "$host_arch" = aarch64 ]; then cfg_name=server-aarch64; fi

  if [ -n "$restore_repo" ]; then
    if [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
      [ -r "$RESTIC_PASSWORD_FILE" ] && [ -s "$RESTIC_PASSWORD_FILE" ] || {
        die "backup password file is not readable or empty: $RESTIC_PASSWORD_FILE: stop, nothing changed"
      }
    elif [ -n "${RESTIC_PASSWORD:-}" ]; then
      :
    elif [ -t 0 ]; then
      clear_progress
      printf 'Backup password: ' >&"$install_stderr"
      IFS= read -rs restore_pw || restore_pw=
      printf '\n' >&"$install_stderr"
      [ -n "$restore_pw" ] || die "backup password is empty: stop, nothing changed"
      restore_pw_file=$(umask 077; mktemp /tmp/senorvps-restic-key.XXXXXX)
      chmod 600 "$restore_pw_file"
      printf '%s\n' "$restore_pw" > "$restore_pw_file"
      restore_pw=
    else
      die "--restore needs RESTIC_PASSWORD_FILE, RESTIC_PASSWORD, or an interactive terminal: stop, nothing changed"
    fi
  fi

  install_preflight
  check_host_tailscaled
  check_tailscale_ready
  [ "$(findmnt -no FSTYPE /)" = ext4 ] || die "disk is not ext4: stop, nothing changed"
  check_grub_hook
  disk_ok /; disk_ok /boot/grub
  need=@NEED_GB@   # pack.sh fills in the seven @...@ values
  local install_lock src_dir
  exec {install_lock}>/run/lock/senorvps-install || die "cannot open packed install lock"
  flock -n "$install_lock" || die "another packed install is running"
  if [ ! -L /senorvps.part ] && [ -f /senorvps.part/.senorvps-download ]; then
    rm -rf /senorvps.part || die "cannot remove interrupted system download"
  fi
  check_disk_space "$need"
  [ ! -e /nix ] || [ -e /nix/unpacked ] || die "/nix exists already: stop, nothing changed"
  start_install_log
  step "install prerequisites"
  progress 0 "Install prerequisites"
  start_heartbeat
  ensure_prereqs curl python3 zstd ssh-keygen grub-editenv pgrep ip
  stop_heartbeat
  if [ -n "$server_toml_file" ]; then read_config "$server_toml_file" >/dev/null; fi

  if [ -n "$restore_repo" ]; then
    restore_script=$(dirname "$0")/restore.sh
    if [ ! -f "$restore_script" ] || [ ! -r "$restore_script" ]; then
      restore_tmp=$(mktemp)
      chmod 0700 "$restore_tmp"
      curl -fsS "$pub/restore.sh" -o "$restore_tmp" || die "download of restore.sh failed: stop, nothing changed"
      restore_script=$restore_tmp
    fi
    if [ "$(sha256sum "$restore_script" | cut -d' ' -f1)" != "@RESTORE_SHA256@" ]; then
      die "restore.sh checksum mismatch: stop, nothing changed"
    fi
  fi
  progress 5 "Download and unpack system"
  start_heartbeat
  download_system
  stop_heartbeat
  progress 55 "Prepare host configuration"
  sys=$(cat /nix/first-system); step "unpacked $(basename "$sys")"
  if ! src_dir=$(readlink -f "$sys/etc/vps/source") || [ ! -d "$src_dir" ] || [ ! -f "$src_dir/flake.nix" ]; then
    die "packed system source is missing: stop"
  fi
  "$sys/sw/bin/nix-store" --load-db < /nix/registration
  mkdir -p /nixos/vps/{network,update} /nixos/var/lib/vps/ssh /nixos/etc; ln -sfn /nixos /persist
  toml=/nixos/vps/server.toml.new
  if [ -n "$server_toml_file" ]; then
    cp -- "$server_toml_file" "$toml" || { rm -f -- "$toml"; die "copy of server.toml failed: stop"; }
  else
    curl -fsS "$pub/server.toml" -o "$toml" || { rm -f -- "$toml"; die "download of server.toml failed: stop"; }
    if [ "$(sha256sum "$toml" | cut -d' ' -f1)" != "@TOML_SHA256@" ]; then
      rm -f -- "$toml"; die "server.toml checksum mismatch: stop"
    fi
  fi
  if [ -z "$restore_repo" ] && ! read_config "$toml" >/dev/null; then
    rm -f -- "$toml"
    die "server.toml validation failed: stop"
  fi
  rm -f /nixos/vps/disk.env
  mv -f -- "$toml" /nixos/vps/server.toml
  install -m 0600 /dev/stdin /nixos/vps/flake-ref <<< "path:$src_dir" || die "cannot save the flake reference"
  echo '@RELEASE_KEY@' > /nixos/vps/release.pub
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
  step "copy network settings"
  progress 60 "Copy network settings"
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
  if [ -n "$restore_repo" ]; then
    step "restore data"
    if [ -n "$restore_pw_file" ]; then export RESTIC_PASSWORD_FILE=$restore_pw_file; fi
    progress 65 "Restore data"
    clear_progress
    run_restore "$restore_script" "$restore_repo" || die "restore failed: stop"
    show_restore_notice
  fi
  config=$(read_config /nixos/vps/server.toml)
  ts_host=${hostname_override:-${config%%$'\n'*}}
  backup_configured=${config##*$'\n'}
  toml_sha=$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)
  if [ "$toml_sha" != "@TOML_SHA256@" ]; then
    local build_label="Preparing NixOS" rebuilt rc=0
    step "build system with custom or restored server.toml"
    if [ "$verbose" -eq 1 ]; then build_label="Building NixOS"; fi
    progress 65 "$build_label"
    ensure_nix_build_users
    rebuilt=$(
      NIX_CONFIG="" \
      NIX_REMOTE=local \
      NIX_SSL_CERT_FILE="$sys/etc/ssl/certs/ca-certificates.crt" \
      run_nix_build 90 "$sys/sw/bin/nix" --extra-experimental-features "nix-command flakes" build \
        --no-link --print-out-paths --no-write-lock-file \
        --option sandbox true \
        --option sandbox-fallback true \
        --option build-users-group nixbld \
        --option max-jobs 2 \
        --option cores 0 \
        --option max-substitution-jobs 32 \
        --option http-connections 50 \
        --option substituters "https://cache.nixos.org $pub/channel" \
        "path:$src_dir#nixosConfigurations.${cfg_name}.config.system.build.toplevel" \
        --override-input settings path:/nixos/vps/server.toml
    ) || rc=$?
    case $rc in
      0) ;;
      130|143) exit "$rc" ;;
      *) die "rebuild with custom or restored server.toml failed: stop" ;;
    esac
    rebuilt=$(printf '%s\n' "$rebuilt" | tail -n 1)
    [ -n "$rebuilt" ] && [ -x "$rebuilt/init" ] || die "rebuild with custom or restored server.toml produced no system: stop"
    sys=$rebuilt
  fi
  progress 90 "Stage trial system"
  [ "$(sha256sum /nixos/vps/server.toml | cut -d' ' -f1)" = "$toml_sha" ] ||
    die "server.toml changed during the build. Retry with the final settings."
  mkdir -p /nix/var/nix/profiles /nix/var/nix/gcroots
  ln -sfn "$sys" /nix/var/nix/profiles/system-1-link
  ln -sfn system-1-link /nix/var/nix/profiles/system
  ln -sfn /nix/var/nix/profiles /nix/var/nix/gcroots/profiles
  printf '%s\n' "${toml_sha:0:16}" > /nixos/vps/update/toml
  if [ "$hostname_explicit" = 1 ]; then
    printf '%s\n' "$hostname_override" > /nixos/vps/tailscale-hostname
    chmod 0644 /nixos/vps/tailscale-hostname
  fi
  uuid=$(findmnt -no UUID /); bootuuid=$(findmnt -no UUID --target /boot/grub | head -1); bootfs=$(findmnt -no FSTYPE --target /boot/grub | head -1); mkdir -p /run/vps/disk; mountpoint -q /run/vps/disk || mount --bind / /run/vps/disk
  sub(){ echo "UUID=$uuid:$1:ext4:X-mount.subdir=$2,noatime"; }
  params="rd.systemd.mount-extra=$(sub /sysroot/nix nix) rd.systemd.mount-extra=$(sub /sysroot/persist nixos) systemd.mount-extra=UUID=$uuid:/run/vps/disk:ext4:noatime"
  if [ "$(findmnt -no TARGET --target /boot/grub | head -1)" != / ]; then
    mountpoint -q /run/vps/disk/boot || mount --bind /boot /run/vps/disk/boot
    params="$params systemd.mount-extra=UUID=$bootuuid:/run/vps/disk/boot:$bootfs"
  fi
  printf 'UUID=%s\nGRUBDIR=/run/vps/disk/boot/grub\nPARAMS="%s"\n' "$uuid" "$params" > /nixos/vps/disk.env
  join_host_tailscale "$sys" "$ts_host"
  step "boot entry"
  progress 96 "Arm trial boot"
  TRIAL=install DEADLINE=$deadline "$sys/sw/bin/vps-boot" "$sys" trial
  grub-editenv /boot/grub/grubenv set vps_try=1; sync
  post_install_summary "$backup_configured"
}

main "$@"
