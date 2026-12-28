# Boot entries, trial and health checks, daily update, backup.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  settings = config.vps;
  inherit (config.vps) release;
  slotOffset = if settings.fleet.slot > 1 then settings.fleet.slot - 1 else 0;
  pad2 = n: if n < 10 then "0${toString n}" else toString n;
  backupAt =
    if slotOffset > 0 && settings.backup.at == "03:30" then
      "${pad2 (3 + slotOffset)}:30"
    else
      settings.backup.at;
  updateAt =
    if slotOffset > 0 && settings.updates.window == "04:00" then
      "${pad2 (4 + slotOffset)}:00"
    else
      settings.updates.window;
  compactAt =
    if slotOffset > 0 && settings.maintenance.t3_compact_at == "Sun 04:30" then
      "Sun ${pad2 (4 + slotOffset)}:30"
    else
      settings.maintenance.t3_compact_at;
  path = with pkgs; [
    coreutils
    gnugrep
    gnused
    gawk
    jq
    curl
    grub2
    systemd
    util-linux
    iproute2
    openssh
    minisign
    config.nix.package
    restic
    sqlite
    findutils
    diffutils
    tailscale
  ];
  # ShellCheck reads every script at build time. Left out: hints about style, and files that exist only on the server
  style = [
    "SC1091"
    "SC2154"
    "SC2016"
    "SC2013"
  ];
  shWith =
    name: extraInputs: text:
    pkgs.writeShellApplication {
      inherit name text;
      runtimeInputs = path ++ extraInputs;
      bashOptions = [
        "errexit"
        "pipefail"
      ];
      excludeShellChecks = style;
    };
  sh = name: shWith name [ ];
  say = ''say(){ echo "$*"; echo "$(date -Is) $*" >> /persist/vps/history; }'';
  installTrial = "grep -qE '(^| )vps\\.trial=install( |$)' /proc/cmdline";
  waitForTrial = ''
    if grep -qE '(^| )vps\.trial=' /proc/cmdline && [ ! -e /run/vps-confirmed ]; then
      echo "trial boot is not confirmed yet: waiting"
      exit 0
    fi
  '';
  trialNotice = sh "vps-trial-notice" ''
    if ${installTrial} && [ ! -e /run/vps-confirmed ]; then
      deadline=$(sed -nE 's/(^|.* )vps\.deadline=([0-9]+)( .*|$)/\2/p' /proc/cmdline)
      read -r uptime _ < /proc/uptime
      remaining=$(( 10#''${deadline:-900} - ''${uptime%%.*} ))
      [ "$remaining" -ge 0 ] || remaining=0
      printf 'ACTION: Unconfirmed trial boot (~%dm %ds left). Run: sudo vps-confirm (otherwise this server returns to the old OS).\n' \
        "$(( remaining / 60 ))" "$(( remaining % 60 ))"
    fi
  '';
  t3Proxy = "http://127.0.0.1:3773";
  t3ServeCheck = ''
    t3_is_served() {
      [ -n "$1" ] || return 1
      timeout 10 tailscale serve status --json 2>/dev/null |
        jq -e --arg endpoint "$1:443" --arg proxy ${lib.escapeShellArg t3Proxy} '
          .TCP["443"].HTTPS == true and
          ((.Web[$endpoint].Handlers["/"].Proxy // "") | rtrimstr("/") == $proxy)
        ' >/dev/null 2>&1
    }
  '';
  t3ReadyCheck = ''
    t3_is_ready() {
      curl -fsS -m 2 -o /dev/null ${t3Proxy}/.well-known/t3/environment 2>/dev/null
    }
  '';
  t3VersionCheck = ''
    t3_version() {
      curl -fsS -m 5 ${t3Proxy}/.well-known/t3/environment |
        jq -er '.serverVersion | strings | select(test("\\A[^[:space:][:cntrl:]]+\\z"))'
    }
  '';
  recordIncident = ''
    record_incident() {
      (
        local file=/persist/vps/incidents.jsonl tmp ts entry
        (umask 022; mkdir -p /persist/vps) || exit 1
        umask 077
        # The trial rollback service can only write under /persist/vps.
        exec 6>> /persist/vps/.incidents.lock || exit 1
        flock -w 2 6 || exit 1
        ts=$(date -u +%FT%TZ) || exit 1
        entry=$(jq -nc --arg ts "$ts" --arg kind "$1" --arg summary "$2" --arg hint "$3" '{ts:$ts,kind:$kind,summary:$summary,hint:$hint}') || exit 1
        tmp=$(mktemp "$file.$$.XXXXXX") || exit 1
        trap 'rm -f -- "$tmp"' EXIT
        {
          if [ -e "$file" ]; then cat -- "$file" || exit 1; fi
          printf '%s\n' "$entry"
        } | tail -n 20 > "$tmp" || exit 1
        chmod 0644 "$tmp" && mv -fT -- "$tmp" "$file"
      ) 2>/dev/null || true
    }
  '';

  # vps-boot <system> [current|trial]: write the boot menu. Disk ids were saved at install time.
  vpsBoot = sh "vps-boot" ''
    # A rollback activation calls the boot hook through switch-to-configuration.
    [ "''${VPS_KEEP_BOOT:-0}" != 1 ] || exit 0
    sys=$(readlink -f "$1"); slot=''${2:-current}; S=/persist/vps; . /persist/vps/disk.env   # UUID, GRUBDIR, PARAMS
    [ -e "$sys/init" ] || { echo "missing system init: stop" >&2; exit 1; }
    normalize_params() {
      local token rest what where fstype opts out=""
      for token in $PARAMS; do
        case $token in
          rd.systemd.mount-extra=*|systemd.mount-extra=*)
            rest=''${token#*=}
            IFS=: read -r what where fstype opts <<< "$rest"
            case $where in
              /sysroot/nix|/sysroot/persist|/run/vps/disk)
                case ",$opts," in
                  *,noatime,*) ;;
                  *,*) opts="''${opts:+$opts,}noatime" ;;
                esac
                token="''${token%%=*}=$what:$where:$fstype''${opts:+:$opts}"
                ;;
            esac
            ;;
        esac
        out="''${out:+$out }$token"
      done
      PARAMS=$out
    }
    normalize_params
    # Every system describes how it starts in boot.json (Nix's "bootspec")
    entry(){
      if [ "$2" = "$slot" ]; then p=$sys; else p=$(readlink -f "$S/boot/$2") || return 0; fi
      [ -e "$p/init" ] || return 0
      b(){ jq -er ".\"org.nixos.bootspec.v1\" | $1" "$p/boot.json"; }
      kernel=$(b .kernel); init=$(b .init); args=$(b '.kernelParams | join(" ")'); initrd=$(b .initrd)   # one failure stops here: the old menu stays
      printf 'menuentry "%s" --id vps-%s {\n  linux ($vpsroot)%s init=%s %s %s %s\n  initrd ($vpsroot)%s\n}\n' "$1" "$2" "$kernel" "$init" "$PARAMS" "$args" "$3" "$initrd"; }
    { echo "search --no-floppy --fs-uuid --set=vpsroot $UUID"; echo 'load_env vps_try vps_default'
      entry "Server" current ""; entry "Server (trying new version)" trial "vps.trial=''${TRIAL:-update} vps.deadline=''${DEADLINE:-900}"; entry "Server (previous version)" previous ""
      printf 'if [ "$vps_try" = "1" ]; then\n  set vps_try=0\n  save_env vps_try\n  set default=vps-trial\n  set timeout=1\nelif [ "$vps_default" = "1" ]; then\n  set default=vps-current\n  set timeout=3\nfi\n'
    } > "$GRUBDIR/custom.cfg.new"; sync
    grub-script-check "$GRUBDIR/custom.cfg.new" || { echo "boot menu would be broken: not changed"; exit 1; }
    mkdir -p "$S/boot"; ln -sfn "$sys" "$S/boot/$slot"; ln -sfn "$sys" "/nix/var/nix/gcroots/vps-$slot"
    mv "$GRUBDIR/custom.cfg.new" "$GRUBDIR/custom.cfg"; sync'';

  health = sh "vps-health" ''
    # vps-health [seconds]: every part a person needs must answer. Prints what is missing.
    ${t3VersionCheck}
    C=${lib.escapeShellArg settings.updates.channel}
    end=$(( $(date +%s) + ''${1:-1} ))
    while :; do bad=""
      [ -n "$(ss -Hltn 'sport = :22')" ] || bad="$bad ssh"
      if [ -e /persist/vps/tailscale-joined ]; then
        timeout 10 tailscale status --json 2>/dev/null | jq -e '.BackendState=="Running" and .Self.Online' >/dev/null || bad="$bad tailscale"; fi
      if [ -e /persist/vps/t3-ready ] || [ -e /home/agent/.config/systemd/user/t3code.service ]; then
        t3_version >/dev/null 2>&1 || bad="$bad t3"
      fi
      if [ -n "$C" ]; then
        curl -fsS -m 8 -o /dev/null "$C/release.json" 2>/dev/null || curl -fsS -m 8 -o /dev/null https://cache.nixos.org/nix-cache-info 2>/dev/null || bad="$bad internet"
      else
        curl -fsS -m 8 -o /dev/null https://cache.nixos.org/nix-cache-info 2>/dev/null || bad="$bad internet"
      fi
      # Parts that were already broken before an update do not count against it
      for x in $(cat /persist/vps/update/broken-before 2>/dev/null); do bad=$(printf '%s' "$bad" | sed "s/ $x\b//"); done
      [ -z "$bad" ] && { echo healthy; exit 0; }
      [ "$(date +%s)" -ge "$end" ] && { echo "missing:$bad"; exit 1; }; sleep 3
    done'';

  checkNotices = sh "vps-check-notices" ''
    ${say}
    backup_to=${lib.escapeShellArg settings.backup.to}
    out=/run/vps-notices
    tmp=/run/vps-notices.new.$$
    trap 'rm -f -- "$tmp"' EXIT
    mkdir -p /run /persist/vps
    add() {
      if [ -s "$tmp" ]; then printf '\n' >> "$tmp"; fi
      printf '%s\n' "$1" >> "$tmp"
    }
    log_expiry_once() {
      local msg=$1 today
      today=$(date -u +%F)
      if [ "$(cat /run/vps-expiry-logged 2>/dev/null || true)" != "$today" ]; then
        printf '%s\n' "$today" > /run/vps-expiry-logged
        say "$msg"
      fi
    }
    if [ -e /persist/vps/tailscale-joined ]; then
      status=$(timeout 10 tailscale status --json 2>/dev/null || true)
      if [ -n "$status" ]; then
        exp=$(printf '%s\n' "$status" | jq -r '.Self.KeyExpiry // empty' 2>/dev/null || true)
        case $exp in
          ""|null|0001-01-01*) ;;
          *)
            now=$(date -u +%s)
            exp_epoch=$(date -u -d "$exp" +%s 2>/dev/null || true)
            if [[ $exp_epoch =~ ^[0-9]+$ ]]; then
              if [ "$exp_epoch" -le "$now" ]; then
                add "WARNING: Tailscale node key expired on $exp. Run: sudo tailscale up"
                log_expiry_once "Tailscale node key expired on $exp"
              else
                days_left=$(( (exp_epoch - now + 86399) / 86400 ))
                if [ "$days_left" -le "${toString settings.updates.tailscale_expiry_warn_days}" ]; then
                  add "WARNING: Tailscale node key expires in $days_left day(s) ($exp). Disable key expiry in Tailscale admin or run: sudo tailscale up"
                  log_expiry_once "Tailscale node key expires in $days_left day(s) ($exp)"
                fi
              fi
            fi
            ;;
        esac
      fi
    fi
    if [ -n "$backup_to" ] && [ -s /persist/vps/secrets/backup-key ] && [ ! -e /persist/vps/secrets/backup-key-acked ]; then
      add "ACTION: Save /persist/vps/secrets/backup-key off this server, then run: sudo vps-ack-backup-key"
    fi
    if [ -n "$backup_to" ] && [ -s /run/vps-backup-degraded.notice ]; then
      add "$(cat /run/vps-backup-degraded.notice)"
    fi
    if [ -s "$tmp" ]; then
      chmod 0644 "$tmp"
      mv -f -- "$tmp" "$out"
    else
      rm -f -- "$out" "$tmp"
    fi
    trap - EXIT'';

  join = shWith "vps-join" [ checkNotices ] ''
    ${say}
    ${t3ServeCheck}
    ${t3ReadyCheck}
    usage() {
      echo "Usage: sudo vps-join [--auth-key-file <path>] [--login-server <url>] [--hostname <name>] [--no-serve]"
    }
    [ "$(id -u)" -eq 0 ] || { echo "vps-join must run as root (use sudo vps-join)" >&2; exit 1; }
    auth_key=
    login_server=
    hostname_name=${lib.escapeShellArg settings.name}
    hostname_explicit=0
    up_explicit=0
    hostname_file=/persist/vps/tailscale-hostname
    serve=1
    while [ $# -gt 0 ]; do
      case $1 in
        --auth-key-file)
          [ $# -ge 2 ] || { echo "--auth-key-file needs a value" >&2; exit 1; }
          auth_key=$2; up_explicit=1; shift 2 ;;
        --auth-key-file=*) auth_key=''${1#*=}; up_explicit=1; shift ;;
        --login-server)
          [ $# -ge 2 ] || { echo "--login-server needs a value" >&2; exit 1; }
          login_server=$2; up_explicit=1; shift 2 ;;
        --login-server=*) login_server=''${1#*=}; up_explicit=1; shift ;;
        --hostname)
          [ $# -ge 2 ] || { echo "--hostname needs a value" >&2; exit 1; }
          hostname_name=$2; hostname_explicit=1; shift 2 ;;
        --hostname=*) hostname_name=''${1#*=}; hostname_explicit=1; shift ;;
        --no-serve) serve=0; shift ;;
        --help|-h) usage; exit 0 ;;
        *) echo "unknown argument: $1" >&2; usage >&2; exit 1 ;;
      esac
    done
    if [ "$hostname_explicit" = 0 ] && [ -r "$hostname_file" ] && [ -s "$hostname_file" ]; then
      saved_hostname=$(cat "$hostname_file")
      hostname_name=''${saved_hostname:-$hostname_name}
    fi
    [ -n "$hostname_name" ] || { echo "hostname is empty: stop" >&2; exit 1; }
    if [ -n "$auth_key" ]; then
      [ -r "$auth_key" ] || { echo "auth key file not readable: $auth_key" >&2; exit 1; }
      [ -s "$auth_key" ] || { echo "auth key file is empty: $auth_key" >&2; exit 1; }
    fi
    if [ -n "$login_server" ]; then
      mkdir -p /persist/vps
      printf '%s\n' "$login_server" > /persist/vps/tailscale-login-server
      chmod 0644 /persist/vps/tailscale-login-server
    elif [ -r /persist/vps/tailscale-login-server ] && [ -s /persist/vps/tailscale-login-server ]; then
      login_server=$(cat /persist/vps/tailscale-login-server)
    fi
    systemctl start tailscaled.service
    systemctl is-active -q tailscaled.service || { echo "tailscaled.service is not active: stop" >&2; exit 1; }
    if [ "$up_explicit" = 1 ] || [ "$hostname_explicit" = 1 ] ||
      ! timeout 10 tailscale status --json 2>/dev/null | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
      up_args=(up --hostname="$hostname_name")
      if [ -n "$auth_key" ]; then up_args+=(--auth-key="file:$auth_key"); fi
      if [ -n "$login_server" ]; then up_args+=(--login-server="$login_server"); fi
      up_status=0
      timeout --foreground 300 tailscale "''${up_args[@]}" || up_status=$?
      case $up_status in
        0) ;;
        124)
          echo "Tailscale sign-in timed out. Complete sign-in, then retry: sudo vps-join" >&2
          exit 1
          ;;
        *) exit "$up_status" ;;
      esac
    fi
    mkdir -p /persist/vps
    if [ "$hostname_explicit" = 1 ]; then
      printf '%s\n' "$hostname_name" > "$hostname_file"
      chmod 0644 "$hostname_file"
    fi
    touch /persist/vps/tailscale-joined
    say "joined Tailscale"
    vps-check-notices || true
    if [ "$serve" = 1 ]; then
      serve_timeout=(30)
      if [ -t 0 ]; then serve_timeout=(--foreground 300); fi
      if ! timeout "''${serve_timeout[@]}" tailscale serve --bg ${t3Proxy}; then
        echo "Enable HTTPS and MagicDNS in Tailscale admin, then re-run: sudo vps-join" >&2
        exit 1
      fi
      dns=$(timeout 10 tailscale status --json 2>/dev/null | jq -r '.Self.DNSName // empty' | sed 's/\.$//' || true)
      if ! t3_is_served "$dns"; then
        echo "Tailscale Serve did not configure the T3 Code HTTPS proxy." >&2
        echo "Enable HTTPS and MagicDNS in Tailscale admin, then re-run: sudo vps-join" >&2
        exit 1
      fi
      if t3_is_ready; then
        echo "T3 Code: ready at https://$dns"
        echo "Pair a browser or app: sudo -u agent -H /home/agent/.local/bin/t3 pair"
      else
        echo "T3 Code: starting on first boot (HTTPS proxy is ready at https://$dns; check sudo vps-status in a minute, then run: sudo -u agent -H /home/agent/.local/bin/t3 pair)"
      fi
    fi'';

  confirm =
    shWith "vps-confirm"
      [
        vpsBoot
        checkNotices
        join
      ]
      ''
        ${say}
        ${t3ServeCheck}
        [ "$(id -u)" -eq 0 ] || { echo "run as root (sudo vps-confirm)" >&2; exit 1; }
        exec 9>/run/vps-update.lock; flock 9
        W=/persist/vps/update; mkdir -p "$W"
        backup_to=${lib.escapeShellArg settings.backup.to}
        B=/persist/vps/boot; sys=$(readlink -f $B/trial)
        booted=$(readlink -f /run/booted-system)
        current=$(readlink -f /run/current-system)
        if [ "$booted" != "$sys" ] || [ "$current" != "$sys" ]; then echo "running system is not the trial system: stop" >&2; exit 1; fi
        old=$(readlink -f $B/current || true)
        if [ -e "$old/init" ] && [ "$old" != "$sys" ]; then ln -sfn "$old" $B/previous; ln -sfn "$old" /nix/var/nix/gcroots/vps-previous; fi
        nix-env -p /nix/var/nix/profiles/system --set "$sys"; vps-boot "$sys" current
        . /persist/vps/disk.env; grub-editenv "$GRUBDIR/grubenv" set vps_default=1 vps_try=0
        if [ -e "$W/toml.new" ]; then mv "$W/toml.new" "$W/toml"; fi
        if [ -e "$W/toml" ]; then cp "$W/toml" "$W/toml-confirmed"; else rm -f "$W/toml-confirmed"; fi
        rm -f "$W/trying" "$W/broken-before"
        sync; touch /run/vps-confirmed
        flock -u 9
        say "version $(cat /etc/vps/release) confirmed"
        vps-check-notices || true
        if ${installTrial}; then
          echo "Disable Tailscale key expiry so you are not locked out after 180 days: https://login.tailscale.com/admin/machines"
          ts_json=$(timeout 10 tailscale status --json 2>/dev/null || true)
          if printf '%s\n' "$ts_json" | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
            dns=$(printf '%s\n' "$ts_json" | jq -r '.Self.DNSName // empty' | sed 's/\.$//')
            if ! t3_is_served "$dns"; then
              vps-join || echo "Trial is confirmed. Enable HTTPS on your tailnet, then run: sudo vps-join"
            fi
          else
            echo "Join Tailscale and open T3 Code over HTTPS on the tailnet: sudo vps-join"
          fi
          echo "Next steps:"
          echo "  - Remove the old OS disk contents once confirmed: sudo vps-finish"
          if [ -n "$backup_to" ]; then
            echo "  - After the first backup, save /persist/vps/secrets/backup-key off this server, then run: sudo vps-ack-backup-key"
          fi
          echo "  - Check status and notices: sudo vps-status"
        fi
      '';

  finish = sh "vps-finish" ''
    ${say}
    yes=0
    while [ $# -gt 0 ]; do
      case $1 in
        --yes|-y) yes=1; shift ;;
        --help|-h) echo "Usage: sudo vps-finish [--yes]"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
      esac
    done
    [ "$(id -u)" -eq 0 ] || { echo "vps-finish must run as root (use sudo vps-finish)" >&2; exit 1; }
    if [ ! -e /etc/NIXOS ] || ! mountpoint -q /run/vps/disk; then echo "not the new system: stop" >&2; exit 1; fi
    if [ ! -e /run/vps-confirmed ]; then
      if ! grub-editenv /run/vps/disk/boot/grub/grubenv list 2>/dev/null | grep -qx vps_default=1; then echo "not confirmed: stop" >&2; exit 1; fi
      if grep -q vps.trial /proc/cmdline; then echo "not confirmed: stop" >&2; exit 1; fi
    fi
    if [ ! -d /run/vps/disk/nixos/vps ] || [ ! -d /run/vps/disk/nix/store ]; then echo "unexpected disk layout: stop" >&2; exit 1; fi
    if [ "$yes" -ne 1 ]; then
      if [ -t 0 ]; then
        printf "Type 'yes' to remove the old OS: "
        IFS= read -r answer || answer=
        [ "$answer" = yes ] || { echo "not removed: stop" >&2; exit 1; }
      else
        echo "vps-finish needs --yes when not interactive: stop" >&2; exit 1
      fi
    fi
    before=$(df --output=used -BM /run/vps/disk | tail -n 1)
    for d in /run/vps/disk/* /run/vps/disk/.[!.]*; do
      case ''${d#/run/vps/disk/} in
        nix|nixos|boot|lost+found) ;;
        *) if [ -e "$d" ] || [ -L "$d" ]; then rm -rf --one-file-system "$d"; fi ;;
      esac
    done
    grub_dir=/run/vps/disk/boot/grub
    new_cfg=$grub_dir/grub.cfg.new
    printf 'set timeout=3\nif [ -f ($root)/boot/grub/custom.cfg ]; then source ($root)/boot/grub/custom.cfg; elif [ -f ($root)/grub/custom.cfg ]; then source ($root)/grub/custom.cfg; else source $prefix/custom.cfg; fi\n' > "$new_cfg"
    sed -i '1i if [ -s $prefix/grubenv ]; then load_env; fi\ninsmod part_gpt\ninsmod ext2' "$new_cfg"
    mv -f -- "$new_cfg" "$grub_dir/grub.cfg"
    sync
    boot=/run/vps/disk/boot
    if [ -d /run/vps/disk/nixos/vps ] && [ -s "$boot/grub/custom.cfg" ]; then
      for f in "$boot"/vmlinuz* "$boot"/initrd.img* "$boot"/System.map-* "$boot"/config-* "$boot"/grub/grub.cfg.old; do
        [ -e "$f" ] || [ -L "$f" ] || continue
        rm -f -- "$f"
      done
      sync
    fi
    after=$(df --output=used -BM /run/vps/disk | tail -n 1)
    ls /run/vps/disk
    say "old system removed: used $before before, $after now"'';

  ackBackupKey = shWith "vps-ack-backup-key" [ checkNotices ] ''
    ${say}
    [ "$(id -u)" -eq 0 ] || { echo "run as root (sudo vps-ack-backup-key)" >&2; exit 1; }
    key=/persist/vps/secrets/backup-key
    acked=/persist/vps/secrets/backup-key-acked
    [ -s "$key" ] || { echo "$key is missing or empty: stop" >&2; exit 1; }
    mkdir -p /persist/vps/secrets
    tmp=$acked.new.$$
    trap 'rm -f -- "$tmp"' EXIT
    (umask 077; printf 'acknowledged %s\n' "$(date -Is)" > "$tmp")
    chmod 600 "$tmp"
    mv -f -- "$tmp" "$acked"
    trap - EXIT
    say "backup key acknowledged off-box"
    vps-check-notices
    echo "backup key acknowledged; pending notice cleared."'';

  status = shWith "vps-status" [ checkNotices health ] ''
    ${t3ServeCheck}
    ${t3ReadyCheck}
    backup_to=${lib.escapeShellArg settings.backup.to}
    if [ "$(id -u)" -eq 0 ]; then vps-check-notices || true; fi
    echo "SenorVPS status"
    echo "release: $(cat /etc/vps/release 2>/dev/null || echo unknown)"
    echo "kernel: $(uname -r)"
    up_s=$(cut -d' ' -f1 /proc/uptime 2>/dev/null | cut -d. -f1 || true)
    case $up_s in ""|*[!0-9]*) up_s=0 ;; esac
    printf 'uptime: %dd %02dh %02dm %02ds\n' $(( up_s / 86400 )) $(( (up_s % 86400) / 3600 )) $(( (up_s % 3600) / 60 )) $(( up_s % 60 ))
    trial=$(sed -n 's/.*vps.trial=\([a-z]*\).*/\1/p' /proc/cmdline || true)
    confirmed=no
    if [ -e /run/vps-confirmed ]; then
      confirmed=yes
    elif [ -r /persist/vps/disk.env ]; then
      GRUBDIR=/run/vps/disk/boot/grub
      . /persist/vps/disk.env
      if grub-editenv "$GRUBDIR/grubenv" list 2>/dev/null | grep -qx vps_default=1 && ! grep -q vps.trial /proc/cmdline; then confirmed=yes; fi
    fi
    echo "boot: confirmed=$confirmed trial=''${trial:-none}"
    /etc/vps/trial-notice
    echo "health: $(vps-health 5 2>&1 || true)"
    if [ -r /etc/vps/fleet.json ]; then
      fleet_name=$(jq -r '.name // empty' /etc/vps/fleet.json 2>/dev/null || true)
      fleet_slot=$(jq -r '.slot // 0' /etc/vps/fleet.json 2>/dev/null || true)
      fleet_port=$(jq -r '.health_port // 9108' /etc/vps/fleet.json 2>/dev/null || true)
      fleet_peers=$(jq -r '(.peers // []) | length' /etc/vps/fleet.json 2>/dev/null || true)
      case $fleet_port in ""|*[!0-9]*) fleet_port=9108 ;; esac
      fleet_peers=''${fleet_peers:-0}
      fleet_summary="name=''${fleet_name:-unknown}"
      case $fleet_slot in
        ""|0|*[!0-9]*) ;;
        *) fleet_summary="$fleet_summary slot=$fleet_slot" ;;
      esac
      fleet_summary="$fleet_summary peers=$fleet_peers"
      fleet_health=$(curl -fsS -m 1 "http://127.0.0.1:$fleet_port/health" 2>/dev/null || true)
      if [ -n "$fleet_health" ]; then
        fleet_score=$(printf '%s\n' "$fleet_health" | jq -r '.score // empty' 2>/dev/null || true)
        fleet_draining=$(printf '%s\n' "$fleet_health" | jq -r '.draining // false' 2>/dev/null || true)
        if [ -n "$fleet_score" ]; then fleet_summary="$fleet_summary score=$fleet_score draining=$fleet_draining"; fi
      fi
      echo "fleet: $fleet_summary"
    fi
    ts_dns=
    if [ -e /persist/vps/tailscale-joined ]; then
      ts_json=$(timeout 10 tailscale status --json 2>/dev/null || true)
      if [ -n "$ts_json" ]; then
        ts_state=$(printf '%s\n' "$ts_json" | jq -r '.BackendState // "unknown"' || echo unknown)
        ts_ip=$(printf '%s\n' "$ts_json" | jq -r '.Self.TailscaleIPs[0] // empty' || true)
        ts_dns=$(printf '%s\n' "$ts_json" | jq -r '.Self.DNSName // empty' | sed 's/\.$//' || true)
        ts_exp=$(printf '%s\n' "$ts_json" | jq -r '.Self.KeyExpiry // empty' || echo unknown)
        case $ts_exp in ""|null|0001-01-01*) ts_exp=disabled ;; esac
        echo "tailscale: $ts_state''${ts_ip:+ ($ts_ip)}"
        echo "tailscale key expiry: $ts_exp"
      else
        echo "tailscale: status unavailable"
      fi
    else
      echo "tailscale: not joined (run: sudo vps-join)"
    fi
    if t3_is_served "$ts_dns"; then
      if t3_is_ready; then
        echo "T3 Code: https://$ts_dns (ready)"
      else
        echo "T3 Code: https://$ts_dns (starting)"
      fi
    else
      echo "T3 Code: not served (run: sudo vps-join)"
    fi
    if [ -n "$backup_to" ]; then
      if [ -s /persist/vps/secrets/backup-key ]; then
        if [ -e /persist/vps/secrets/backup-key-acked ]; then
          echo "backup key: acknowledged off-box"
        else
          echo "backup key: NOT acknowledged; save /persist/vps/secrets/backup-key off this server, then run: sudo vps-ack-backup-key"
        fi
      else
        echo "backup key: not created yet (first backup creates it)"
      fi
    else
      echo "backup: not configured"
    fi
    if [ -e /persist/vps/update/reboot-pending ]; then
      echo "pending reboot: $(cat /persist/vps/update/reboot-pending 2>/dev/null || true)"
    fi
    if [ -e /persist/vps/update/t3-pending ]; then
      echo "pending T3 update: deferred since $(cat /persist/vps/update/t3-pending 2>/dev/null || true)"
    fi
    if [ ! -e /persist/vps/update/reboot-pending ] && [ ! -e /persist/vps/update/t3-pending ]; then
      echo "pending updates: none"
    fi
    if [ -d /persist ]; then
      echo "persist disk free: $(df -h --output=avail /persist 2>/dev/null | tail -n 1 | tr -d ' ' || echo unknown)"
    fi
    swap_out=$(swapon --show 2>/dev/null || true)
    if [ -n "$swap_out" ]; then
      echo "swap:"
      printf '%s\n' "$swap_out" | sed 's/^/  /'
    else
      echo "swap: none"
    fi
    zswap_enabled=$(cat /sys/module/zswap/parameters/enabled 2>/dev/null || echo unknown)
    zswap_max=$(cat /sys/module/zswap/parameters/max_pool_percent 2>/dev/null || echo unknown)
    echo "zswap: enabled=$zswap_enabled max_pool_percent=$zswap_max"
    if [ -s /run/vps-notices ]; then
      echo "notices:"
      sed 's/^/  /' /run/vps-notices
    else
      echo "notices: none"
    fi
    echo "recent history:"
    if [ -f /persist/vps/history ]; then
      tail -n 5 /persist/vps/history | sed 's/^/  /'
    else
      echo "  none"
    fi'';

  t3Idle = sh "vps-t3-idle" ''
    db=/home/agent/.t3/userdata/statev2.sqlite
    [ -f "$db" ] || exit 0
    if ! has=$(runuser -u agent -- sqlite3 -init /dev/null -readonly "$db" "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='orchestration_v2_projection_runs';" 2>/dev/null); then
      exit 1
    fi
    [ "$has" = 1 ] || exit 1
    if ! active=$(runuser -u agent -- sqlite3 -init /dev/null -readonly "$db" "SELECT COUNT(*) FROM orchestration_v2_projection_runs WHERE status IN ('preparing','starting','running','waiting');" 2>/dev/null); then
      exit 1
    fi
    case $active in
      ""|*[!0-9]*) exit 1 ;;
      0) exit 0 ;;
      *) exit 1 ;;
    esac'';

  rebootControl = ''
    reboot_flag_owned=0
    clear_reboot_flag() {
      if [ "$reboot_flag_owned" = 1 ]; then rm -f /run/vps-rebooting; fi
    }
    reboot_ready() {
      local backup_state
      touch /run/vps-rebooting || return 1
      reboot_flag_owned=1
      if backup_state=$(systemctl show -p LoadState -p ActiveState restic-backups-server.service) &&
        grep -qxE 'LoadState=not-found|ActiveState=(inactive|failed)' <<< "$backup_state"; then
        return 0
      fi
      say "$1: waiting for backup to be idle"
      return 1
    }
    request_reboot() {
      local rc
      sync || return 1
      # Keep the pending request and previous timestamp until reboot has been queued.
      if systemctl reboot; then
        reboot_flag_owned=0
        if ! touch last-reboot || ! rm -f reboot-pending; then
          say "$1: could not update reboot bookkeeping"
        fi
        return 0
      else
        rc=$?
        record_incident update_reboot_failed "$1: reboot request failed (exit $rc)" "Inspect the system journal, then retry with sudo vps-drain."
        say "$1: reboot request failed (exit $rc)"
        return "$rc"
      fi
    }
    recovery_reboot() {
      . /persist/vps/disk.env
      grub-editenv "$GRUBDIR/grubenv" set vps_default=1 vps_try=0
      reboot_ready "rollback recovery" || return 0
      say "rollback recovery: restarting into the confirmed system"
      request_reboot "rollback recovery"
    }
  '';

  trialState = ''
    live_trial_snapshot=/run/vps-trial-snapshot
    trial_files=(/persist/vps/boot/trial /nix/var/nix/gcroots/vps-trial trying toml toml.new toml-confirmed broken-before /run/vps-live-trial reboot-pending)
    restore_trial() {
      local file saved prior_try
      prior_try=$(cat "$trial_snapshot/vps_try")
      # Disarm the failed trial before restoring the previous boot entry.
      grub-editenv "$GRUBDIR/grubenv" set vps_try=0
      for file in "''${trial_files[@]}"; do
        saved="$trial_snapshot/''${file##*/}"
        rm -f -- "$file"
        if [ -e "$saved" ] || [ -L "$saved" ]; then cp -aT -- "$saved" "$file"; fi
      done
      if [ -e "$trial_snapshot/custom.cfg" ] || [ -L "$trial_snapshot/custom.cfg" ]; then
        cp -aT -- "$trial_snapshot/custom.cfg" "$GRUBDIR/custom.cfg.new"
        mv -f -- "$GRUBDIR/custom.cfg.new" "$GRUBDIR/custom.cfg"
      else
        rm -f -- "$GRUBDIR/custom.cfg"
      fi
      grub-editenv "$GRUBDIR/grubenv" set "vps_try=$prior_try"
      sync
    }
  '';

  rollback = sh "vps-rollback" ''
    ${say}
    ${recordIncident}
    ${rebootControl}
    ${trialState}
    trap clear_reboot_flag EXIT
    old=$1; now=$2; v=$3; key=$4; why=$5; delay=''${6:-}
    cd /persist/vps/update || exit 1
    if [ -n "$delay" ]; then
      sleep "$delay"
      exec 8>/run/vps-switch.lock; flock 8
      if [ "$(cat /run/vps-switch)" = keep ]; then exit 0; fi
      why="undo timer fired before confirmation"
    fi

    reverted=0
    if VPS_KEEP_BOOT=1 "$old/bin/switch-to-configuration" switch && [ "$(readlink -f /run/current-system)" = "$old" ]; then
      reverted=1
      if [ -d "$live_trial_snapshot" ]; then
        . /persist/vps/disk.env
        trial_snapshot=$live_trial_snapshot
        restore_trial
        rm -rf -- "$live_trial_snapshot"
      fi
    fi
    echo keep > /run/vps-switch
    # The watchdog exits on its own. The foreground disarms it before unlocking.
    if [ -z "$delay" ]; then systemctl stop vps-undo || true; fi
    if [ "$reverted" = 1 ]; then
      echo "$key" >> skipped
      record_incident update_rollback "version $v failed ($why); reverted to $now" "Bad release was skipped automatically; no action needed."
      say "version $v failed ($why): went back to $now"
    else
      record_incident update_rollback_failed "version $v failed ($why); activation of version $now could not be verified" "The confirmed system will be selected on reboot. Inspect the system journal."
      echo "$key" > trying
      echo "$(date +%s) true" > reboot-pending
      touch /run/vps-rollback-recovery
      flock -u 8
      recovery_reboot
    fi
  '';

  update = shWith "vps-update" [ vpsBoot health t3Idle rollback ] ''
    ${say}
    ${recordIncident}
    ${rebootControl}
    ${trialState}
    C=${lib.escapeShellArg settings.updates.channel}
    exec 9> /run/vps-update.lock; flock -n 9 || { echo "another update is running"; exit 0; }
    ${waitForTrial}
    [ ! -e /run/vps-rebooting ] || exit 0
    W=/persist/vps/update; mkdir -p "$W"; cd "$W" || exit 1
    trial_snapshot=""
    cleanup() {
      rm -f "$W/next"
      if [ -n "$trial_snapshot" ]; then rm -rf -- "$trial_snapshot"; fi
      clear_reboot_flag
    }
    trap cleanup EXIT
    if systemctl is-active -q vps-undo; then say "an earlier update was interrupted: waiting until it is taken back"; exit 0; fi
    if [ -e /run/vps-rollback-recovery ]; then recovery_reboot; exit $?; fi
    now=$(cat /etc/vps/release)
    old=$(readlink -f /run/current-system); booted=$(readlink -f /run/booted-system)
    confirmed=$(readlink -f /persist/vps/boot/current || true)
    # Seed the digest for installations that predate it, while their confirmed system is running.
    if [ "$old" = "$confirmed" ] && [ "$booted" = "$confirmed" ] && [ ! -e trying ] && [ -f toml ] && [ ! -e toml-confirmed ]; then
      cp toml toml-confirmed
    fi
    toml=$(sha256sum /persist/vps/server.toml | cut -c1-16)
    if [ -z "$C" ]; then
      if [ "$toml" = "$(cat toml 2>/dev/null)" ]; then
        rm -f reboot-pending
        echo "no update channel configured; server.toml unchanged"
        exit 0
      fi
      s=/etc/vps/source; v=$now; urgent=false
    else
      lv=""
      if lv=$(curl -fsS -m 20 "$C/latest" 2>/dev/null | tr -d '[:space:]') && [[ "$lv" =~ ^[1-9][0-9]*$ ]]; then
        curl -fsS -m 20 -o new.json "$C/releases/$lv.json"
        curl -fsS -m 20 -o new.json.minisig "$C/releases/$lv.json.minisig"
      else
        lv=""
        curl -fsS -m 20 -o new.json "$C/release.json"
        curl -fsS -m 20 -o new.json.minisig "$C/release.json.minisig"
      fi
      minisign -Vqm new.json -P "$(cat /persist/vps/release.pub)" || { say "update refused: release file is not signed by us"; exit 1; }
      v=$(jq -r .version new.json); flake=$(jq -r .source new.json); urgent=$(jq -r '.urgent // false' new.json)
      if [ -n "$lv" ] && [ "$v" != "$lv" ]; then say "update refused: manifest version $v does not match latest $lv"; exit 1; fi
      if ! [[ "$v" =~ ^[1-9][0-9]*$ ]] || ! [ "$v" -gt 0 ] 2>/dev/null; then
        say "update refused: invalid manifest version $v"
        exit 1
      fi
      if [ "$v" -lt "$now" ]; then say "update refused: version $v is older than $now"; exit 1; fi
      [ "$v" = "$now" ] && [ "$toml" = "$(cat toml 2>/dev/null)" ] && { rm -f reboot-pending; echo "nothing new"; exit 0; }
    fi
    key="$v:$toml"
    grep -qxF "$key" skipped 2>/dev/null && { rm -f reboot-pending; echo "version $v failed before, waiting for next"; exit 0; }
    free=$(df --output=avail -BM /nix | tail -1 | tr -dc 0-9); [ "$free" -ge 1500 ] || { say "update postponed: only $free MB free"; exit 1; }
    if [ -n "$C" ]; then
      nix copy --option narinfo-cache-negative-ttl 0 --from "$C" "$flake" || { say "update refused: contents of version $v are not signed or not complete"; exit 1; }
      src=$flake
    else
      src=$(readlink -f "$s")
    fi
    new=$(nix build --option narinfo-cache-negative-ttl 0 --out-link "$W/next" --print-out-paths --no-write-lock-file "path:$src#nixosConfigurations.${
      if pkgs.stdenv.hostPlatform.isAarch64 then "server-aarch64" else "server"
    }.config.system.build.toplevel" --override-input settings path:/persist/vps/server.toml) || { say "version $v: could not be prepared"; exit 1; }
    if [ "$toml" != "$(sha256sum /persist/vps/server.toml | cut -c1-16)" ]; then
      say "version $v: server.toml changed during the build; retry the update"
      exit 1
    fi
    baseline_health() {
      local b
      : > broken-before
      b=$(vps-health 20) || echo "''${b#missing:}" > broken-before
      if [ -s broken-before ]; then say "before update to $v already broken:$(cat broken-before)"; fi
    }
    snapshot_trial() {
      local env file
      env=$(grub-editenv "$GRUBDIR/grubenv" list)
      trial_snapshot=$(mktemp -d /run/vps-trial.XXXXXX)
      if grep -qx vps_try=1 <<< "$env"; then
        echo 1 > "$trial_snapshot/vps_try"
      else
        echo 0 > "$trial_snapshot/vps_try"
      fi
      for file in "''${trial_files[@]}" "$GRUBDIR/custom.cfg"; do
        if [ -e "$file" ] || [ -L "$file" ]; then cp -a -- "$file" "$trial_snapshot/"; fi
      done
    }
    stage_trial() {
      TRIAL=update vps-boot "$new" trial || return 1
      echo "$key" > trying || return 1
      echo "$toml" > toml.new || return 1
      grub-editenv "$GRUBDIR/grubenv" set vps_try=1
    }
    . /persist/vps/disk.env
    exec 7>/run/vps-t3-update.lock
    # Restart for another kernel, and for parts that Nix itself refuses to replace while running ("switch inhibitors")
    same=1; for f in kernel initrd kernel-params; do cmp -s "$new/$f" "$booted/$f" || same=0; done
    [ "$(readlink -f "$new/kernel-modules")" = "$(readlink -f "$booted/kernel-modules")" ] || same=0
    "$new/bin/switch-to-configuration" check || same=0
    if [ $same = 0 ]; then
      pending=""; pending_urgent=$urgent
      if [ -e reboot-pending ]; then
        pending_urgent_old=false
        read -r pending pending_urgent_old < reboot-pending || true
        case $pending_urgent_old in true) pending_urgent=true ;; *) pending_urgent=false ;; esac
        if [ "$urgent" = true ]; then pending_urgent=true; fi
        case $pending in ""|*[!0-9]*) pending="" ;; esac
      fi
      [ -n "$pending" ] || pending=$(date +%s)
      last=$(stat -c %Y last-reboot 2>/dev/null || echo 0)
      if [ "$pending_urgent" != true ] && [ $(( $(date +%s) - last )) -lt 604800 ]; then say "version $v needs restart: waiting for weekly restart"; exit 0; fi
      echo "$pending $pending_urgent" > reboot-pending
      if ! vps-t3-idle; then
        elapsed=$(( $(date +%s) - pending ))
        if [ "$pending_urgent" = true ]; then limit=$(( ${toString settings.updates.urgent_defer_hours} * 3600 )); else limit=$(( ${toString settings.updates.max_defer_days} * 86400 )); fi
        if [ "$elapsed" -lt "$limit" ]; then say "version $v needs restart: deferred while T3 is active"; exit 0; fi
        say "version $v needs restart: defer limit reached with T3 active"
      fi
      if ! flock -n 7; then
        say "version $v needs restart: waiting for T3 maintenance to finish"
        exit 0
      fi
      reboot_ready "version $v needs restart" || exit 0
      snapshot_trial
      baseline_health
      if ! stage_trial; then restore_trial; exit 1; fi
      say "version $v: restarting to try it"
      if request_reboot "version $v"; then exit 0; else rc=$?; fi
      restore_trial
      exit "$rc"
    fi
    flock -n 7 || { say "version $v: waiting for T3 maintenance to finish"; exit 0; }
    snapshot_trial
    rm -rf -- "$live_trial_snapshot"
    mv -T -- "$trial_snapshot" "$live_trial_snapshot"
    trial_snapshot=""
    # No restart needed: switch while running. A separate timer goes back even if this program dies.
    L=''${VPS_LIMIT:-300}; echo waiting > /run/vps-switch
    systemd-run -q --collect --unit=vps-undo ${lib.getExe rollback} "$old" "$now" "$v" "$key" "" "$((L+180))"
    baseline_health
    why="switch reported an error"
    ok=0
    if "$new/bin/switch-to-configuration" test && [ "$(readlink -f /run/current-system)" = "$new" ]; then
      if why=$(vps-health "$L"); then ok=1; fi
    fi
    exec 8>/run/vps-switch.lock; flock 8
    if [ "$(cat /run/vps-switch)" = keep ]; then exit 1; fi
    if [ "$ok" = 1 ] && ! systemctl is-active -q vps-undo; then
      ok=0; why="undo timer fired before confirmation"
    fi
    if [ "$ok" = 1 ]; then
      if [ "$new" = "$confirmed" ]; then
        grub-editenv "$GRUBDIR/grubenv" set vps_try=0
        echo "$toml" > toml-confirmed
        rm -f trying toml.new broken-before /run/vps-live-trial
      else
        stage_trial
        touch /run/vps-live-trial
      fi
      echo "$toml" > toml; rm -f reboot-pending
      echo keep > /run/vps-switch
      systemctl stop vps-undo || true
      rm -rf -- "$live_trial_snapshot"
      say "updated $now to $v without restart"
    else
      vps-rollback "$old" "$now" "$v" "$key" "''${why:-switch reported an error}"
      exit 1
    fi'';

  t3update = shWith "vps-t3-update" [ t3Idle ] ''
    ${say}
    ${recordIncident}
    ${t3VersionCheck}
    as(){ runuser -u agent -- env -i HOME=/home/agent USER=agent XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/bash -lc "$1"; }
    W=/persist/vps/update; mkdir -p "$W"; exec 9> /run/vps-t3-update.lock; flock -n 9 || exit 0; defer=$(( ${toString settings.updates.max_defer_days} * 86400 ))
    [ -e "$W/t3-pending" ] || date +%s > "$W/t3-pending"
    if ! vps-t3-idle; then
      pending=$(cat "$W/t3-pending" 2>/dev/null || date +%s)
      case $pending in ""|*[!0-9]*) pending=$(date +%s); echo "$pending" > "$W/t3-pending" ;; esac
      if [ $(( $(date +%s) - pending )) -lt "$defer" ]; then say "T3 update deferred: T3 active"; exit 0; fi
      say "T3 update proceeding after defer limit with T3 active"
    fi
    a=$(t3_version 2>/dev/null) || a=""
    rc=0; as "timeout 300 t3 update ''${1:-} --yes" || rc=$?
    why=""
    if [ "$rc" -ne 0 ]; then
      why="update command exited with status $rc"
    else
      b=""
      for _ in $(seq 60); do
        if b=$(t3_version 2>/dev/null); then break; else b=""; fi
        sleep 3
      done
      if [ -z "$b" ]; then why="health endpoint did not return a version"; fi
    fi
    if [ -n "$why" ]; then
      record_incident t3_update_failed "T3 update failed: $why" "Inspect the T3 service journal, then retry with sudo vps-drain."
      say "T3 update failed: $why"
      exit 1
    fi
    rm -f "$W/t3-pending"
    if [ "$a" = "$b" ]; then echo "T3 already newest: $a"; else say "T3 updated to $b"; fi'';

  t3Maintain = shWith "vps-t3-maintain" [ t3Idle ] ''
    ${say}
    ${recordIncident}
    ${t3VersionCheck}
    exec 9> /run/vps-t3-update.lock; flock -n 9 || { echo "T3 update or maintenance already running"; exit 0; }
    ${waitForTrial}
    if ! vps-t3-idle; then say "maintenance deferred: T3 active"; exit 0; fi
    days=${toString settings.maintenance.t3_retention_days}
    cap_bytes=$(( ${toString settings.maintenance.provider_cache_max_gb} * 1024 * 1024 * 1024 ))
    as(){ runuser -u agent -- env -i HOME=/home/agent USER=agent XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/bash -lc "$1"; }

    has_recent_entry() {
      local item=$1 days=''${2:-1}
      [ -n "$(runuser -u agent -- find "$item" -mtime -"$days" -print -quit 2>/dev/null || true)" ]
    }

    prune_entries() {
      local dir=$1 limit=$2 entry
      [ -d "$dir" ] || return 0
      while IFS= read -r -d "" entry; do
        if [ -d "$entry" ] && has_recent_entry "$entry" "$limit"; then
          runuser -u agent -- find "$entry" -mindepth 1 -type f -mtime +"$limit" -exec rm -f -- {} + 2>/dev/null || true
          continue
        fi
        runuser -u agent -- rm -rf -- "$entry" 2>/dev/null || true
      done < <(runuser -u agent -- find "$dir" -mindepth 1 -maxdepth 1 -mtime +"$limit" -print0 2>/dev/null || true)
      runuser -u agent -- find "$dir" -mindepth 2 -type f -mtime +"$limit" -exec rm -f -- {} + 2>/dev/null || true
    }

    prune_tree_files() {
      local dir=$1 limit=$2
      [ -d "$dir" ] || return 0
      runuser -u agent -- find "$dir" -mindepth 1 -type f -mtime +"$limit" -exec rm -f -- {} + 2>/dev/null || true
    }

    cache_bytes() {
      local total=0 p size
      for p in \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/{brain,conversations,log,cache,crashes} \
        /home/agent/.codex/{sessions,archived_sessions,log,tmp,shell_snapshots} \
        /home/agent/.claude/{debug,file-history,shell-snapshots,todos} \
        /home/agent/.t3/userdata/{logs,attachments}; do
        [ -d "$p" ] || continue
        size=$(runuser -u agent -- du -sb -- "$p" 2>/dev/null | awk '{print $1}') || true
        case $size in ""|*[!0-9]*) size=0 ;; esac
        total=$(( total + size ))
      done
      printf '%s\n' "$total"
    }

    disk_free_pct() {
      local used
      used=$(df --output=pcent /home/agent 2>/dev/null | tail -1 | tr -dc '0-9') || true
      case $used in ""|*[!0-9]*) used=100 ;; esac
      printf '%s\n' "$(( 100 - used ))"
    }

    tree_bytes() {
      local total
      total=$(runuser -u agent -- find "$1" -type f -printf '%s\n' 2>/dev/null | awk '{ total += $1 } END { printf "%d\n", total }') || true
      case $total in ""|*[!0-9]*) total=0 ;; esac
      printf '%s\n' "$total"
    }

    reclaim() {
      local item=$1
      [ -e "$item" ] || [ -L "$item" ] || return 1
      runuser -u agent -- rm -rf -- "$item" 2>/dev/null
    }

    collect_old_entries() {
      local d entry rest mtime size p
      for d in "$@"; do
        [ -d "$d" ] || continue
        while IFS= read -r -d "" entry; do
          mtime=''${entry%% *}
          rest=''${entry#* }
          size=''${rest%% *}
          p=''${rest#* }
          if [ -d "$p" ] && [ ! -L "$p" ]; then size=$(tree_bytes "$p"); fi
          printf '%s %s %s\0' "$mtime" "$size" "$p"
        done < <(runuser -u agent -- find "$d" -mindepth 1 -maxdepth 1 -mtime +0 -printf '%T@ %s %p\0' 2>/dev/null || true)
      done
    }

    collect_old_tree() {
      local d
      for d in "$@"; do
        [ -d "$d" ] || continue
        runuser -u agent -- find "$d" -mindepth 1 -type f -mtime +0 -printf '%T@ %s %p\0' 2>/dev/null || true
      done
    }

    phase1_paths() {
      collect_old_tree \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/log \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/cache \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/crashes \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/brain/*/.system_generated/steps \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/brain/*/.system_generated/tasks \
        /home/agent/.codex/log \
        /home/agent/.codex/tmp \
        /home/agent/.codex/shell_snapshots \
        /home/agent/.claude/debug \
        /home/agent/.claude/shell-snapshots \
        /home/agent/.claude/todos \
        /home/agent/.t3/userdata/logs
    }

    phase2_paths() {
      local d
      collect_old_entries \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/conversations \
        /home/agent/.t3/userdata/providers/*/*/antigravity-acp/brain
      for d in \
        /home/agent/.codex/sessions \
        /home/agent/.codex/archived_sessions \
        /home/agent/.claude/file-history \
        /home/agent/.t3/userdata/attachments; do
        [ -d "$d" ] || continue
        runuser -u agent -- find "$d" -mindepth 1 -type f -mtime +0 -printf '%T@ %s %p\0' 2>/dev/null || true
      done
    }

    # Age-based retention: disposable logs and caches after 7 days, inactive sessions after days
    for acp in /home/agent/.t3/userdata/providers/*/*/antigravity-acp; do
      [ -d "$acp" ] || continue
      for d in log crashes cache; do prune_entries "$acp/$d" 7; done
      for d in "$acp"/brain/*/.system_generated/steps "$acp"/brain/*/.system_generated/tasks; do
        prune_entries "$d" 7
      done
      if [ -d "$acp/conversations" ]; then
        while IFS= read -r -d "" f; do
          id=''${f##*/}
          id=''${id%.pb}
          runuser -u agent -- rm -f -- "$f" 2>/dev/null || true
          [ -n "$id" ] || continue
          ann="$acp/annotations/$id"
          if [ -e "$ann" ] && ! has_recent_entry "$ann"; then
            runuser -u agent -- rm -rf -- "$ann" 2>/dev/null || true
          fi
        done < <(runuser -u agent -- find "$acp/conversations" -mindepth 1 -maxdepth 1 -type f -name '*.pb' -mtime +"$days" -print0 2>/dev/null || true)
      fi
      if [ -d "$acp/brain" ]; then
        while IFS= read -r -d "" d; do
          recent=$(runuser -u agent -- find "$d" -type f -mtime -"$days" -print -quit 2>/dev/null || true)
          if [ -z "$recent" ]; then runuser -u agent -- rm -rf -- "$d" 2>/dev/null || true; fi
        done < <(runuser -u agent -- find "$acp/brain" -mindepth 1 -maxdepth 1 -type d -mtime +"$days" -print0 2>/dev/null || true)
      fi
    done

    for d in log tmp shell_snapshots; do prune_entries "/home/agent/.codex/$d" 7; done
    for d in sessions archived_sessions; do prune_tree_files "/home/agent/.codex/$d" "$days"; done
    if [ -d /home/agent/.codex/sessions ]; then
      runuser -u agent -- find /home/agent/.codex/sessions -mindepth 1 -type d -empty -delete 2>/dev/null || true
    fi

    for d in debug shell-snapshots todos; do prune_entries "/home/agent/.claude/$d" 7; done
    prune_tree_files /home/agent/.claude/file-history "$days"
    if [ -d /home/agent/.claude/projects ]; then
      runuser -u agent -- find /home/agent/.claude/projects -mindepth 2 -maxdepth 2 -type f -name '*.jsonl' -mtime +"$days" -exec rm -f -- {} + 2>/dev/null || true
    fi

    log_days=14
    if [ "$days" -lt "$log_days" ]; then log_days=$days; fi
    prune_entries /home/agent/.t3/userdata/logs "$log_days"
    prune_entries /home/agent/.t3/userdata/attachments "$days"

    # Hard disk-pressure watermark: trim oldest disposable items, never anything changed in 24 hours
    start_free=$(disk_free_pct)
    provider_bytes=$(cache_bytes)
    if [ "$start_free" -lt 15 ] || [ "$provider_bytes" -gt "$cap_bytes" ]; then
      start_provider=$provider_bytes
      reclaimed=0
      while IFS= read -r -d "" entry; do
        if [ "$(disk_free_pct)" -ge 15 ] && [ "$provider_bytes" -le "$cap_bytes" ]; then break; fi
        rest=''${entry#* }
        size=''${rest%% *}
        item=''${rest#* }
        case $size in ""|*[!0-9]*) size=0 ;; esac
        if [ -d "$item" ] && has_recent_entry "$item" 1; then continue; fi
        if reclaim "$item"; then
          reclaimed=$(( reclaimed + size ))
          provider_bytes=$(( provider_bytes - size ))
          if [ "$provider_bytes" -lt 0 ]; then provider_bytes=0; fi
        fi
      done < <(phase1_paths | sort -z -n)
      while IFS= read -r -d "" entry; do
        if [ "$(disk_free_pct)" -ge 15 ] && [ "$provider_bytes" -le "$cap_bytes" ]; then break; fi
        rest=''${entry#* }
        size=''${rest%% *}
        item=''${rest#* }
        case $size in ""|*[!0-9]*) size=0 ;; esac
        if [ -d "$item" ] && has_recent_entry "$item" 1; then continue; fi
        if reclaim "$item"; then
          reclaimed=$(( reclaimed + size ))
          provider_bytes=$(( provider_bytes - size ))
          if [ "$provider_bytes" -lt 0 ]; then provider_bytes=0; fi
        fi
      done < <(phase2_paths | sort -z -n)
      free_after=$(disk_free_pct)
      record_incident disk_guard "reclaimed $reclaimed bytes from provider caches (free $start_free% to $free_after%)" "If disk pressure continues, clean large build outputs or temporary files."
      say "provider disk guard triggered: reclaimed $reclaimed bytes (free $start_free% to $free_after%, provider cache $start_provider to $provider_bytes bytes)"
    fi

    db=/home/agent/.t3/userdata/statev2.sqlite
    size=$(stat -c %s "$db" 2>/dev/null || echo 0); need=$(( size * 2 + 2147483648 ))
    avail=$(df --output=avail -B1 /home/agent 2>/dev/null | tail -1 | tr -dc '0-9')
    if [ -z "$avail" ] || [ "$avail" -lt "$need" ]; then say "T3 maintenance skipped: compaction needs $need bytes free, only ''${avail:-0} available"; exit 0; fi
    if [ ! -x /home/agent/.local/bin/t3 ]; then say "T3 maintenance skipped: t3 is not installed"; exit 0; fi
    before=$(stat -c %s "$db" 2>/dev/null || echo 0)
    repaired=1; as "timeout 14400 t3 doctor --fix" || repaired=0
    ready=0
    if as "systemctl --user start t3code.service"; then
      for _ in $(seq 20); do
        if t3_version >/dev/null 2>&1; then ready=1; break; fi
        sleep 3
      done
    fi
    if [ "$ready" != 1 ]; then
      record_incident t3_maintenance_failed "T3 did not restart after maintenance" "Inspect the T3 service journal and restart t3code.service."
      say "T3 did not come back after maintenance"
      exit 1
    fi
    if [ "$repaired" != 1 ]; then
      record_incident t3_maintenance_failed "t3 doctor --fix did not complete" "Inspect the maintenance journal before retrying."
      say "T3 maintenance failed: t3 doctor --fix did not complete"
      exit 1
    fi
    after=$(stat -c %s "$db" 2>/dev/null || echo 0)
    say "T3 maintenance done: reclaimed $(( before - after )) bytes from statev2.sqlite"'';

  backup =
    if settings.backup.to == "" then
      sh "vps-backup" ''echo "backup: not configured"''
    else
      sh "vps-backup" "systemctl start restic-backups-server; tail -n 1 /persist/vps/history";

  copyDatabases = sh "copy-databases" ''
    [ ! -e /run/vps-rebooting ] || { echo "backup deferred: reboot in progress" >&2; exit 1; }
    umask 077; cd || exit; c=/home/agent/.local/state/vps/db-copy; rm -rf -- "$c" 3>&-; mkdir -p "$c" 3>&-; n=0
    export PATH="$HOME/.local/state/root/usr/bin:$PATH"
    degraded() {
      printf '%s\n' "$1" >&3
      printf 'copy-databases: %s\n' "$1" >&2
    }
    user_service_active() {
      XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus systemctl --user is-active -q "$1" 3>&-
    }
    data_need(){
      local dir=$1 size=0 need
      if [ -d "$dir" ]; then size=$(du -sb "$dir" 2>/dev/null | awk '{print $1}' || true); fi
      case $size in ""|*[!0-9]*) size=0 ;; esac
      need=$(( 2 * size + 1073741824 ))
      if [ "$need" -lt 2147483648 ]; then need=2147483648; fi
      printf '%s\n' "$need"
    }
    avail(){ df --output=avail -B1 /home/agent 2>/dev/null | tail -1 | tr -dc '0-9'; }
    have_space(){ local a; a=$(avail); [ -n "$a" ] && [ "$a" -ge "$1" ]; }
    while IFS= read -r -d "" f; do
      label=$(printf '%q' "$f")
      case $f in *$'\n'*) degraded "$label: newline in filename"; continue ;; esac
      n=$((n+1)); size=$(stat -c %s "$f" 2>/dev/null 3>&- || echo 0); need=$(( 2 * size + 1073741824 )); free=$(avail 3>&-)
      if [ -z "$free" ] || [ "$free" -lt "$need" ]; then degraded "$label: low disk space (need $need bytes, ''${free:-0} free)"; continue; fi
      if ! command -v sqlite3 >/dev/null 2>&1; then degraded "$label: sqlite3 is missing"
      elif ! sqlite3 -init /dev/null -readonly "$f" ".timeout 20000" ".backup $c/$n" 3>&- ||
        ! printf '%s %s\n' "$n" "$f" >> "$c/index"; then
        rm -f "$c/$n" 3>&-; degraded "$label: SQLite copy failed"
      fi
    done < <(
      rc=0
      LC_ALL=C find /home/agent -xdev \( -name node_modules -o -name .cache -o -name db-copy -o -path '/home/agent/.local/share/containers/storage/overlay*' \) -prune -o \( -name "*.sqlite" -o -name "*.db" -o -name "*.sqlite3" \) -type f -size +0 -print0 2> "$c/scan.err" 3>&- || rc=$?
      grep_rc=0
      if [ "$rc" -eq 1 ] && [ -s "$c/scan.err" ]; then
        LC_ALL=C grep -qvE ': (Permission denied|No such file or directory)$' "$c/scan.err" 3>&- || grep_rc=$?
      fi
      if [ "$rc" -ne 0 ] && [ "$grep_rc" -ne 1 ]; then
        degraded "SQLite: database scan did not finish"
      fi
    )
    rm -f "$c/scan.err" 3>&-
    # Consistent dumps of local databases when their clients are installed
    pg_up=0
    if command -v pg_isready >/dev/null 2>&1 && pg_isready -q 2>/dev/null 3>&-; then pg_up=1
    elif user_service_active postgresql.service; then pg_up=1
    elif [ -d /run/postgresql ]; then for s in /run/postgresql/.s.PGSQL.*; do if [ -S "$s" ]; then pg_up=1; fi; done; fi
    if [ "$pg_up" = 1 ]; then
      if ! command -v pg_dumpall >/dev/null 2>&1; then degraded "PostgreSQL: pg_dumpall is missing"
      elif ! have_space "$(data_need /home/agent/.local/state/postgresql 3>&-)" 3>&-; then degraded "PostgreSQL: low disk space"
      elif ! pg_dumpall > "$c/postgres.sql.tmp" 3>&- || ! mv "$c/postgres.sql.tmp" "$c/postgres.sql" 3>&-; then
        rm -f "$c/postgres.sql.tmp" 3>&-; degraded "PostgreSQL: dump failed"
      fi
    fi
    mariadb_up=0
    if mariadb-admin ping >/dev/null 2>&1 3>&- || mysqladmin ping >/dev/null 2>&1 3>&- || user_service_active mariadb.service; then mariadb_up=1; fi
    if [ "$mariadb_up" = 1 ]; then
      dump=""
      if command -v mariadb-dump >/dev/null 2>&1; then dump=mariadb-dump
      elif command -v mysqldump >/dev/null 2>&1; then dump=mysqldump; fi
      if [ -z "$dump" ]; then degraded "MariaDB: mariadb-dump is missing"
      elif ! have_space "$(data_need /home/agent/.local/state/mariadb 3>&-)" 3>&-; then degraded "MariaDB: low disk space"
      elif ! "$dump" -u root --all-databases --single-transaction > "$c/mariadb.sql.tmp" 2>/dev/null 3>&- && ! "$dump" --all-databases --single-transaction > "$c/mariadb.sql.tmp" 2>/dev/null 3>&-; then
        rm -f "$c/mariadb.sql.tmp" 3>&-; degraded "MariaDB: dump failed"
      elif ! mv "$c/mariadb.sql.tmp" "$c/mariadb.sql" 3>&-; then
        rm -f "$c/mariadb.sql.tmp" 3>&-; degraded "MariaDB: could not save dump"
      fi
    fi
    if [ "$(redis-cli ping 2>/dev/null 3>&- || true)" = PONG ]; then
      redis_dir=/home/agent/.local/state/redis; rdb=0
      if [ -d "$redis_dir" ]; then
        rdb=$(du -sb "$redis_dir" 2>/dev/null 3>&- | awk '{print $1}' 3>&- || true)
        case $rdb in ""|*[!0-9]*) rdb=0 ;; esac
      fi
      redis_need=$(( 2 * rdb + 1073741824 )); redis_free=$(avail 3>&-)
      if [ -z "$redis_free" ] || [ "$redis_free" -lt "$redis_need" ]; then
        degraded "Redis: low disk space (need $redis_need bytes, ''${redis_free:-0} free)"
      else
        last=$(redis-cli LASTSAVE 2>/dev/null 3>&- || true)
        case $last in ""|*[!0-9]*) last=0 ;; esac
        if ! redis-cli -e bgsave >/dev/null 2>&1 3>&-; then degraded "Redis: BGSAVE failed"
        else
          saved=0
          for _ in $(seq 30 3>&-); do
            now=$(redis-cli LASTSAVE 2>/dev/null 3>&- || true)
            case $now in ""|*[!0-9]*) now=$last ;; esac
            if [ "$now" -gt "$last" ]; then saved=1; break; fi
            sleep 1 3>&-
          done
          if [ "$saved" != 1 ]; then degraded "Redis: BGSAVE did not finish within 30s"; fi
        fi
      fi
    elif user_service_active redis-server.service; then
      degraded "Redis: redis-cli is missing or cannot connect"
    fi'';

  nightly = shWith "vps-nightly" [ checkNotices update t3update ] ''
    exec 9>/run/vps-update.lock; flock -n 9 || exit 0
    ${waitForTrial}
    exec 9>&-
    ok=0; vps-check-notices || true; vps-update || ok=$?
    if [ -e /run/vps-rebooting ] || [ -e /run/vps-rollback-recovery ]; then exit "$ok"; fi
    timeout 600 vps-t3-update || ok=$?
    # Packages that the agent installed follow the release too
    timeout 600 runuser -u agent -- env -i HOME=/home/agent XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/systemd-run --user --wait --quiet /run/current-system/agent/bin/apt upgrade -y || true
    timeout 300 runuser -u agent -- env -i XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/systemctl --user start agent-node-update || true
    timeout 300 runuser -u agent -- env -i XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/systemctl --user start agent-rust-update || true
    exit $ok'';

  drain = shWith "vps-drain" [ t3Idle update t3update ] ''
    exec 9>/run/vps-update.lock; flock -n 9 || exit 0
    ${waitForTrial}
    exec 9>&-
    [ ! -e /run/vps-rebooting ] || exit 0
    if [ -e /run/vps-rollback-recovery ]; then vps-update; exit $?; fi
    W=/persist/vps/update
    [ -e "$W/t3-pending" ] || [ -e "$W/reboot-pending" ] || exit 0
    now=$(date +%s); idle=0
    if vps-t3-idle; then idle=1; fi
    if [ "$idle" = 0 ]; then
      expired=0; limit=$(( ${toString settings.updates.max_defer_days} * 86400 ))
      if [ -e "$W/t3-pending" ]; then
        t=$(cat "$W/t3-pending" 2>/dev/null || echo "$now")
        case $t in ""|*[!0-9]*) t=$now ;; esac
        if [ $(( now - t )) -ge "$limit" ]; then expired=1; fi
      fi
      if [ -e "$W/reboot-pending" ]; then
        t=$now; u=false
        read -r t u < "$W/reboot-pending" || true
        case $t in ""|*[!0-9]*) t=$now ;; esac
        if [ "$u" = true ]; then rlimit=$(( ${toString settings.updates.urgent_defer_hours} * 3600 )); else rlimit=$limit; fi
        if [ $(( now - t )) -ge "$rlimit" ]; then expired=1; fi
      fi
      if [ "$expired" = 0 ]; then exit 0; fi
    fi
    ok=0
    if [ -e "$W/t3-pending" ]; then vps-t3-update || ok=$?; fi
    if [ -e "$W/reboot-pending" ]; then vps-update || ok=$?; fi
    exit "$ok"'';

  t3ready = sh "vps-t3-ready" ''
    until curl -fsS -m 5 -o /dev/null http://127.0.0.1:3773/.well-known/t3/environment; do sleep 5; done
    touch /persist/vps/t3-ready'';

  trial = shWith "vps-trial" [ health confirm ] ''
    ${say}
    kind=$(sed -n 's/.*vps.trial=\([a-z]*\).*/\1/p' /proc/cmdline); limit=$(sed -n 's/.*vps.deadline=\([0-9]*\).*/\1/p' /proc/cmdline); cd /persist/vps || exit
    if [ "$kind" = update ]; then
      if why=$(vps-health "$limit"); then vps-confirm; exit 0; fi
      say "new version is not healthy ($why): going back"; echo "VPS-GUARD: going back" > /dev/console
    else
      for _ in $(seq "$limit"); do [ -e /run/vps-confirmed ] && exit 0; sleep 1; done
      echo "VPS-GUARD: nobody confirmed access, going back to the old system" > /dev/console
    fi
    systemctl reboot'';

  trialFailed = sh "vps-trial-failed" ''
    ${say}
    ${recordIncident}
    cd /persist/vps/update || exit; key=$(cat trying); v=''${key%%:*}
    record_incident boot_rollback "version $v failed to boot; reverted to previous system" "Bad release was skipped automatically; verify services and disk if unexpected."
    if [ -e toml-confirmed ]; then cp toml-confirmed toml; else rm -f toml; fi
    if ! grep -qxF "$key" skipped 2>/dev/null; then echo "$key" >> skipped; fi
    rm -f toml.new broken-before trying
    say "version $v did not start properly: back on $(cat /etc/vps/release)"'';

  tools = [
    vpsBoot
    health
    confirm
    update
    t3Idle
    t3update
    t3Maintain
    backup
    nightly
    drain
    checkNotices
    join
    finish
    ackBackupKey
    status
  ];
in
{
  system.build.vpsBoot = vpsBoot;
  environment.systemPackages = tools ++ [
    pkgs.restic
    pkgs.grub2
  ];
  environment.etc."vps/trial-notice".source = lib.getExe trialNotice;
  environment.etc."vps/fleet.json".text = builtins.toJSON {
    name = settings.name;
    slot = settings.fleet.slot;
    health_port = settings.fleet.health_port;
    peers = settings.fleet.peers;
  };
  systemd.services.vps-fleet-health = {
    description = "Tailnet-only read-only fleet health endpoint";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = {
      Type = "simple";
      User = "agent";
      Group = "agent";
      ExecStart = "${lib.getExe pkgs.vps.senormcp} --serve-health --port ${toString settings.fleet.health_port}";
      Restart = "on-failure";
      RestartSec = "5s";
      TasksMax = 32;
      MemoryMax = "64M";
      NoNewPrivileges = true;
      PrivateDevices = true;
      RestrictNamespaces = true;
      LockPersonality = true;
      SystemCallFilter = "@system-service";
      ProtectSystem = "strict";
      ProtectHome = "read-only";
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
      PrivateTmp = false;
    };
  };
  systemd.timers.vps-nightly = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = updateAt;
      Persistent = false;
    };
  };
  systemd.timers.vps-t3-maintain = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = compactAt;
      Persistent = false;
    };
  };
  systemd.timers.vps-drain = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "10min";
      OnUnitInactiveSec = "10min";
    };
  };
  services.restic.backups.server = lib.mkIf (settings.backup.to != "") {
    repository = settings.backup.to;
    initialize = true;
    checkOpts = [ "--read-data-subset=3.5%" ];
    timerConfig = {
      OnCalendar = backupAt;
      Persistent = true;
    };
    passwordFile = "/persist/vps/secrets/backup-key";
    environmentFile = "/persist/vps/secrets/backup.env";
    paths = [
      "/home"
      "/persist/vps/server.toml"
      "/var/cron"
      "/var/lib/vps"
    ];
    dynamicFilesFrom = ''
      if [ -s /persist/vps/release.pub ]; then
        printf '%s\n' /persist/vps/release.pub
      fi
    '';
    # Skip only what can be downloaded again without anybody noticing. Programs the agent installed are kept. Not --exclude-caches: uv marks every Python environment as a cache. Named container volumes are backed up; writable overlay* layers are excluded.
    exclude = [
      "node_modules"
      "!/home/*/.*/**/node_modules"
      "!/home/*/.*/**/node_modules/**"
      "/home/*/.t3/worktrees/**/node_modules"
      "/home/*/.cache"
      "/home/*/.npm"
      "/home/*/.bun/install/cache"
      "/home/*/.local/share/pnpm/store"
      "/home/*/.local/share/containers/storage/overlay*"
      "/home/*/.t3/userdata/logs"
      "/home/*/.t3/userdata/server-browser"
      "/home/*/.t3/userdata/providers/*/*/antigravity-acp/log"
      "/home/*/.t3/userdata/providers/*/*/antigravity-acp/cache"
      "/home/*/.t3/userdata/providers/*/*/antigravity-acp/crashes"
      "/home/*/.t3/userdata/providers/*/*/antigravity-acp/brain/*/.system_generated/steps"
      "/home/*/.t3/userdata/providers/*/*/antigravity-acp/brain/*/.system_generated/tasks"
      "/home/*/.codex/log"
      "/home/*/.codex/tmp"
      "/home/*/.claude/debug"
    ];
    extraBackupArgs = [ "--exclude-if-present .rustc_info.json" ];
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 6"
    ];
    backupPrepareCommand = lib.getExe (
      sh "vps-backup-prepare" ''
        ${say}
        [ ! -e /run/vps-rebooting ] || { echo "backup deferred: reboot in progress"; exit 1; }
        if [ ! -s /persist/vps/secrets/backup-key ]; then
          (umask 077; head -c 32 /dev/urandom | base64 > /persist/vps/secrets/backup-key)
          say "backup key created: save /persist/vps/secrets/backup-key (and backup.env if using remote storage) somewhere off this server"
        fi
        ${lib.getExe checkNotices} || true
        # A database copied while in use can be broken: take a consistent copy first
        # Runs as the agent: these files belong to the agent and must never be opened with root power
        umask 077
        if ! runuser -u agent -- env -i HOME=/home/agent "${lib.getExe copyDatabases}" 3> /run/vps-backup-degraded; then
          if [ -e /run/vps-rebooting ]; then
            rm -f /run/vps-backup-degraded
            exit 1
          fi
          echo "Database copy preparation did not finish" >> /run/vps-backup-degraded
        fi''
    );
    backupCleanupCommand = lib.getExe (
      shWith "vps-backup-report" [ checkNotices ] ''
        ${say}
        ${recordIncident}
        if [ -e /run/vps-rebooting ] && [ ! -e /run/vps-backup-degraded ]; then exit 0; fi
        if ! runuser -u agent -- rm -rf -- /home/agent/.local/state/vps/db-copy; then
          echo "Database copy cleanup failed" >> /run/vps-backup-degraded
        fi
        if [ "$SERVICE_RESULT" = success ]; then
          if [ -s /run/vps-backup-degraded ]; then
            # Keep newlines as entry delimiters while stripping other ASCII control bytes.
            details=$(LC_ALL=C tr -d '\000-\011\013-\037\177' < /run/vps-backup-degraded | LC_ALL=C awk '
              {
                print "Database backup: " $0 > "/dev/stderr"
                gsub(/[^ -~]/, "?")
                gsub(/^ +| +$/, "")
                if (length($0) > 60) $0 = substr($0, 1, 57) "..."
                if (NR <= 5) printf "%s%s", (NR > 1 ? "; " : ""), $0
              }
              END { if (NR > 5) printf " (+%d more)", NR - 5 }
            ')
            hint="Check disk space and database clients, then rerun sudo vps-backup. See journalctl -u restic-backups-server."
            record_incident backup_degraded "database backup degraded: $details" "$hint"
            printf 'ACTION: Database backup degraded (%s). %s' "$details" "$hint" > /run/vps-backup-degraded.notice
            say "backup degraded: $details"
          else
            rm -f /run/vps-backup-degraded.notice
            say "backup done"
          fi
          vps-check-notices || true
        else
          record_incident backup_failed "nightly restic backup failed" "Check backup disk space or remote credentials; inspect journalctl -u restic-backups-server."
          say "backup FAILED: see journalctl -u restic-backups-server"
        fi
        rm -f /run/vps-backup-degraded''
    );
  };
  systemd.services.restic-backups-server = lib.mkIf (settings.backup.to != "") {
    unitConfig.ConditionPathExists = "!/run/vps-rebooting";
    serviceConfig = {
      Nice = 10;
      IOSchedulingClass = "idle";
      TimeoutStartSec = "6h";
    };
  };
  systemd.tmpfiles.rules = [ "z /persist/vps/secrets/backup-key 0600 root root -" ];
  systemd.tmpfiles.settings.vps-secrets = {
    "/persist/vps/secrets".d.mode = "0700";
    "/persist/vps/secrets/backup.env".f.mode = "0600";
  };
  systemd.services.vps-nightly = {
    path = tools;
    restartIfChanged = false;
    stopIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${nightly}/bin/vps-nightly";
      TimeoutStartSec = "4h";
    };
  };
  systemd.services.vps-t3-maintain = {
    path = tools;
    restartIfChanged = false;
    stopIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe t3Maintain;
    };
  };
  systemd.services.vps-drain = {
    path = tools;
    restartIfChanged = false;
    stopIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe drain;
    };
  };
  # T3 answered once: from now on it is part of the health check
  systemd.services.vps-notices = {
    description = "Write pending operator notices for login screens";
    wantedBy = [ "multi-user.target" ];
    after = [
      "multi-user.target"
      "tailscaled.service"
    ];
    path = tools ++ path;
    restartIfChanged = false;
    stopIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe checkNotices;
    };
  };
  systemd.services.vps-t3-ready = {
    wantedBy = [ "multi-user.target" ];
    inherit path;
    unitConfig.ConditionPathExists = "!/persist/vps/t3-ready";
    serviceConfig = {
      Type = "exec";
      ExecStart = lib.getExe t3ready;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ "/persist/vps" ];
      CapabilityBoundingSet = "";
    };
  };
  # A trial boot goes back by itself: people confirm the first install, the health check confirms updates
  systemd.services.vps-trial = {
    wantedBy = [ "multi-user.target" ];
    path = tools ++ path;
    unitConfig = {
      ConditionKernelCommandLine = "vps.trial";
      ConditionPathExists = "!/run/vps-confirmed";
    };
    restartIfChanged = false;
    serviceConfig = {
      Type = "exec";
      ExecStart = lib.getExe trial;
    };
  };
  # Stage-2 fallback if a trial boot stalls before multi-user.target
  systemd.services.vps-trial-deadline = {
    wantedBy = [ "sysinit.target" ];
    path = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.systemd
    ];
    conflicts = [ "shutdown.target" ];
    before = [ "shutdown.target" ];
    unitConfig = {
      DefaultDependencies = false;
      ConditionKernelCommandLine = "vps.trial";
      ConditionPathExists = "!/run/vps-confirmed";
    };
    restartIfChanged = false;
    serviceConfig.Type = "simple";
    script = ''
      limit=$(sed -n 's/.*vps.deadline=\([0-9]*\).*/\1/p' /proc/cmdline)
      sleep "$(( 10#''${limit:-900} + 120 ))"
      [ -e /run/vps-confirmed ] || systemctl reboot --force
    '';
  };
  # Started the known-good version while a trial was open: that trial failed. Skip it.
  systemd.services.vps-trial-failed = {
    wantedBy = [ "multi-user.target" ];
    before = [
      "vps-nightly.service"
      "vps-drain.service"
    ];
    unitConfig = {
      ConditionKernelCommandLine = "!vps.trial";
      ConditionPathExists = [
        "/persist/vps/update/trying"
        "!/run/vps-live-trial"
      ];
    };
    inherit path;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe trialFailed;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ "/persist/vps" ];
      CapabilityBoundingSet = "";
    };
  };
  # Test releases that are broken on purpose
  systemd.services.sshd.enable = lib.mkIf (release.break == "ssh") (lib.mkForce false);
  boot.initrd.systemd.services.simulated-failure = lib.mkIf (release.break == "boot") {
    requiredBy = [ "initrd-root-fs.target" ];
    before = [ "initrd-root-fs.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig.Type = "oneshot";
    script = "exit 1";
  };
}
