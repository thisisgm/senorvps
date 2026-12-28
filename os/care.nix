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
  sh =
    name: text:
    pkgs.writeShellApplication {
      inherit name text;
      runtimeInputs = path;
      bashOptions = [
        "errexit"
        "pipefail"
      ];
      excludeShellChecks = style;
    };
  say = ''say(){ echo "$*"; echo "$(date -Is) $*" >> /persist/vps/history; }'';

  # vps-boot <system> [current|trial]: write the boot menu. Disk ids were saved at install time.
  vpsBoot = sh "vps-boot" ''
    sys=$(readlink -f "$1"); slot=''${2:-current}; S=/persist/vps; . /persist/vps/disk.env   # UUID, GRUBDIR, PARAMS
    mkdir -p "$S/boot"; ln -sfn "$sys" "$S/boot/$slot"; ln -sfn "$sys" "/nix/var/nix/gcroots/vps-$slot"
    # Every system describes how it starts in boot.json (Nix's "bootspec")
    entry(){ p=$(readlink -f "$S/boot/$2") || return 0; [ -e "$p/init" ] || return 0
      b(){ jq -er ".\"org.nixos.bootspec.v1\" | $1" "$p/boot.json"; }
      kernel=$(b .kernel); init=$(b .init); args=$(b '.kernelParams | join(" ")'); initrd=$(b .initrd)   # one failure stops here: the old menu stays
      printf 'menuentry "%s" --id vps-%s {\n  linux ($vpsroot)%s init=%s %s %s %s\n  initrd ($vpsroot)%s\n}\n' "$1" "$2" "$kernel" "$init" "$PARAMS" "$args" "$3" "$initrd"; }
    { echo "search --no-floppy --fs-uuid --set=vpsroot $UUID"; echo 'load_env vps_try vps_default'
      entry "Server" current ""; entry "Server (trying new version)" trial "vps.trial=''${TRIAL:-update} vps.deadline=''${DEADLINE:-900}"; entry "Server (previous version)" previous ""
      printf 'if [ "$vps_try" = "1" ]; then\n  set vps_try=0\n  save_env vps_try\n  set default=vps-trial\n  set timeout=1\nelif [ "$vps_default" = "1" ]; then\n  set default=vps-current\n  set timeout=3\nfi\n'
    } > "$GRUBDIR/custom.cfg.new"; sync
    grub-script-check "$GRUBDIR/custom.cfg.new" || { echo "boot menu would be broken: not changed"; exit 1; }
    mv "$GRUBDIR/custom.cfg.new" "$GRUBDIR/custom.cfg"; sync'';

  health = sh "vps-health" ''
    # vps-health [seconds]: every part a person needs must answer. Prints what is missing.
    end=$(( $(date +%s) + ''${1:-1} ))
    while :; do bad=""
      [ -n "$(ss -Hltn 'sport = :22')" ] || bad="$bad ssh"
      if [ -e /persist/vps/tailscale-joined ]; then
        timeout 10 tailscale status --json 2>/dev/null | jq -e '.BackendState=="Running" and .Self.Online' >/dev/null || bad="$bad tailscale"; fi
      if [ -e /persist/vps/t3-ready ] || [ -e /home/agent/.config/systemd/user/t3code.service ]; then curl -fsS -m 5 http://127.0.0.1:3773/.well-known/t3/environment 2>/dev/null | jq -e .serverVersion >/dev/null 2>&1 || bad="$bad t3"; fi
      curl -fsS -m 8 -o /dev/null "${settings.updates.channel}/release.json" 2>/dev/null || curl -fsS -m 8 -o /dev/null https://cache.nixos.org/nix-cache-info 2>/dev/null || bad="$bad internet"
      # Parts that were already broken before an update do not count against it
      for x in $(cat /persist/vps/update/broken-before 2>/dev/null); do bad=$(printf '%s' "$bad" | sed "s/ $x\b//"); done
      [ -z "$bad" ] && { echo healthy; exit 0; }
      [ "$(date +%s)" -ge "$end" ] && { echo "missing:$bad"; exit 1; }; sleep 3
    done'';

  confirm = sh "vps-confirm" ''
    ${say}
    B=/persist/vps/boot; sys=$(readlink -f $B/trial)
    booted=$(readlink -f /run/booted-system)
    current=$(readlink -f /run/current-system)
    if [ "$booted" != "$sys" ] || [ "$current" != "$sys" ]; then echo "running system is not the trial system: stop" >&2; exit 1; fi
    old=$(readlink -f $B/current || true)
    if [ -e "$old/init" ] && [ "$old" != "$sys" ]; then ln -sfn "$old" $B/previous; ln -sfn "$old" /nix/var/nix/gcroots/vps-previous; fi
    nix-env -p /nix/var/nix/profiles/system --set "$sys"; vps-boot "$sys" current
    . /persist/vps/disk.env; grub-editenv "$GRUBDIR/grubenv" set vps_default=1; sync; touch /run/vps-confirmed
    say "version $(cat /etc/vps/release) confirmed"'';

  update = sh "vps-update" ''
    ${say}
    C=${settings.updates.channel}; W=/persist/vps/update; mkdir -p $W; cd $W; now=$(cat /etc/vps/release)
    exec 9> /run/vps-update.lock; flock -n 9 || { echo "another update is running"; exit 0; }
    if systemctl is-active -q vps-undo; then say "an earlier update was interrupted: waiting until it is taken back"; exit 0; fi
    curl -fsS -m 20 -o new.json "$C/release.json"; curl -fsS -m 20 -o new.json.minisig "$C/release.json.minisig"
    minisign -Vqm new.json -P "$(cat /persist/vps/release.pub)" || { say "update refused: release file is not signed by us"; exit 1; }
    v=$(jq -r .version new.json); flake=$(jq -r .source new.json); urgent=$(jq -r '.urgent // false' new.json)
    if [ "$v" -lt "$now" ]; then say "update refused: version $v is older than $now"; exit 1; fi
    toml=$(sha256sum /persist/vps/server.toml | cut -c1-16)
    [ "$v" = "$now" ] && [ "$toml" = "$(cat toml 2>/dev/null)" ] && { echo "nothing new"; exit 0; }
    grep -qxF "$v" skipped 2>/dev/null && { echo "version $v failed before, waiting for next"; exit 0; }
    free=$(df --output=avail -BM /nix | tail -1 | tr -dc 0-9); [ "$free" -ge 1500 ] || { say "update postponed: only $free MB free"; exit 1; }
    nix copy --from "$C" "$flake" || { say "update refused: contents of version $v are not signed or not complete"; exit 1; }
    new=$(nix build --no-link --print-out-paths --no-write-lock-file "path:$flake#nixosConfigurations.server.config.system.build.toplevel" --override-input settings path:/persist/vps/server.toml) || { say "version $v: could not be prepared"; exit 1; }
    echo -n > broken-before; b=$(vps-health 20) || echo "''${b#missing:}" > broken-before
    [ -s broken-before ] && say "before update to $v already broken:$(cat broken-before)"
    old=$(readlink -f /run/current-system); booted=$(readlink -f /run/booted-system)
    # Restart for another kernel, and for parts that Nix itself refuses to replace while running ("switch inhibitors")
    same=1; for f in kernel initrd kernel-params; do cmp -s "$new/$f" "$booted/$f" || same=0; done
    [ "$(readlink -f "$new/kernel-modules")" = "$(readlink -f "$booted/kernel-modules")" ] || same=0
    "$new/bin/switch-to-configuration" check || same=0
    if [ $same = 0 ]; then
      last=$(stat -c %Y last-reboot 2>/dev/null || echo 0)
      if [ "$urgent" != true ] && [ $(( $(date +%s) - last )) -lt 604800 ]; then say "version $v needs restart: waiting for weekly restart"; exit 0; fi
      TRIAL=update vps-boot "$new" trial; . /persist/vps/disk.env; grub-editenv "$GRUBDIR/grubenv" set vps_try=1; echo "$v" > trying; echo "$toml" > toml.new; touch last-reboot
      say "version $v: restarting to try it"; sync; systemctl reboot; exit 0
    fi
    # No restart needed: switch while running. A separate timer goes back even if this program dies.
    L=''${VPS_LIMIT:-300}; echo waiting > /run/vps-switch
    systemd-run -q --collect --unit=vps-undo "$old/sw/bin/bash" -c "$old/sw/bin/sleep $((L+60)); [ \"\$($old/sw/bin/cat /run/vps-switch)\" = keep ] || $old/bin/switch-to-configuration test"
    ok=1; "$new/bin/switch-to-configuration" test || ok=0
    if [ $ok = 1 ] && why=$(vps-health "$L"); then
      echo keep > /run/vps-switch; systemctl stop vps-undo || true
      ln -sfn "$old" /persist/vps/boot/previous; ln -sfn "$old" /nix/var/nix/gcroots/vps-previous; nix-env -p /nix/var/nix/profiles/system --set "$new"; vps-boot "$new" current; echo "$toml" > toml
      echo -n > broken-before; say "updated $now to $v without restart"
    else
      systemctl stop vps-undo || true; "$old/bin/switch-to-configuration" test || true; echo -n > broken-before; echo "$v" >> skipped; say "version $v failed (''${why:-switch reported an error}): went back to $now"; exit 1
    fi'';

  t3update = sh "vps-t3-update" ''
    ${say}
    as(){ runuser -u agent -- env -i HOME=/home/agent USER=agent XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/bash -lc "$1"; }
    v(){ curl -fsS -m 5 http://127.0.0.1:3773/.well-known/t3/environment | jq -r .serverVersion; }
    a=$(v); as "t3 update ''${1:-} --yes" || true; b=""; for _ in $(seq 60); do b=$(v 2>/dev/null) && [ -n "$b" ] && break; sleep 3; done
    if [ "$a" = "$b" ]; then echo "T3 already newest: $a"; else say "T3 $a to $b"; fi'';

  backup = sh "vps-backup" "systemctl start restic-backups-server; tail -n 1 /persist/vps/history";

  copyDatabases = sh "copy-databases" ''
    umask 077; cd; c=/home/agent/.local/state/db-copy; rm -rf /home/agent/.local/state/db-copy; mkdir -p "$c"; n=0
    while IFS= read -r -d "" f; do
      case $f in *$'\n'*) continue ;; esac
      n=$((n+1)); if sqlite3 -readonly "$f" ".timeout 20000" ".backup $c/$n" 2>/dev/null; then echo "$n $f" >> "$c/index"; fi; done < <(find /home/agent -xdev \( -name node_modules -o -name .cache -o -name db-copy -o -path '/home/agent/.local/share/containers/storage/overlay*' \) -prune -o \( -name "*.sqlite" -o -name "*.db" -o -name "*.sqlite3" \) -type f -size +0 -print0 || true)'';

  nightly = sh "vps-nightly" ''
    vps-t3-update || true; ok=0; vps-update || ok=$?
    # Packages that the agent installed follow the release too
    runuser -u agent -- env -i HOME=/home/agent XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/systemd-run --user --wait --quiet /run/current-system/agent/bin/apt upgrade -y || true
    runuser -u agent -- env -i XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus /run/current-system/sw/bin/systemctl --user start agent-node-update || true
    exit $ok'';
  tools = [
    vpsBoot
    health
    confirm
    update
    t3update
    backup
    nightly
  ];
in
{
  system.build.vpsBoot = vpsBoot;
  environment.systemPackages = tools ++ [
    pkgs.restic
    pkgs.grub2
  ];
  systemd.timers.vps-nightly = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = settings.updates.window;
      Persistent = false;
    };
  };
  services.restic.backups.server = {
    repository = settings.backup.to;
    initialize = true;
    timerConfig = {
      OnCalendar = settings.backup.at;
      Persistent = true;
    };
    passwordFile = "/persist/vps/secrets/backup-key";
    environmentFile = "/persist/vps/secrets/backup.env";
    paths = [
      "/home"
      "/persist/vps/server.toml"
      "/persist/vps/release.pub"
      "/var/cron"
      "/var/lib/vps"
    ];
    # Skip only what can be downloaded again without anybody noticing. Programs the agent installed are kept. Not --exclude-caches: uv marks every Python environment as a cache.
    exclude = [
      "node_modules"
      "!/home/*/.*/**/node_modules"
      "!/home/*/.*/**/node_modules/**"
      "/home/*/.t3/worktrees/**/node_modules"
      "/home/*/.cache"
      "/home/*/.npm"
      "/home/*/.local/share/pnpm/store"
      "/home/*/.local/share/containers/storage/overlay*"
    ];
    extraBackupArgs = [ "--exclude-if-present .rustc_info.json" ];
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 6"
    ];
    backupPrepareCommand = lib.getExe (
      sh "vps-backup-prepare" ''
        [ -s /persist/vps/secrets/backup-key ] || (umask 077; head -c 32 /dev/urandom | base64 > /persist/vps/secrets/backup-key)
        # A database copied while in use can be broken: take a consistent copy first
        # Runs as the agent: these files belong to the agent and must never be opened with root power
        runuser -u agent -- env -i HOME=/home/agent ${lib.getExe copyDatabases}''
    );
    backupCleanupCommand = lib.getExe (
      sh "vps-backup-report" ''
        ${say}
        if [ "$SERVICE_RESULT" = success ]; then say "backup done"; else say "backup FAILED: see journalctl -u restic-backups-server"; fi''
    );
  };
  systemd.services.restic-backups-server.serviceConfig = {
    Nice = 10;
    IOSchedulingClass = "idle";
  };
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
    };
  };
  # T3 answered once: from now on it is part of the health check
  systemd.services.vps-t3-ready = {
    wantedBy = [ "multi-user.target" ];
    inherit path;
    serviceConfig.Type = "exec";
    unitConfig.ConditionPathExists = "!/persist/vps/t3-ready";
    script = "until curl -fsS -m 5 -o /dev/null http://127.0.0.1:3773/.well-known/t3/environment; do sleep 5; done; touch /persist/vps/t3-ready";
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
    serviceConfig.Type = "exec";
    script = ''
      ${say}
      kind=$(sed -n 's/.*vps.trial=\([a-z]*\).*/\1/p' /proc/cmdline); limit=$(sed -n 's/.*vps.deadline=\([0-9]*\).*/\1/p' /proc/cmdline); cd /persist/vps
      if [ "$kind" = update ]; then
        if why=$(vps-health "$limit"); then vps-confirm; echo -n > update/broken-before; [ -e update/toml.new ] && mv update/toml.new update/toml; rm -f /persist/vps/update/trying; exit 0; fi
        say "new version is not healthy ($why): going back"; echo "VPS-GUARD: going back" > /dev/console
      else
        for _ in $(seq "$limit"); do [ -e /run/vps-confirmed ] && exit 0; sleep 1; done
        echo "VPS-GUARD: nobody confirmed access, going back to the old system" > /dev/console
      fi
      systemctl reboot'';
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
    unitConfig = {
      ConditionKernelCommandLine = "!vps.trial";
      ConditionPathExists = "/persist/vps/update/trying";
    };
    serviceConfig.Type = "oneshot";
    inherit path;
    script = ''
      ${say}
      cd /persist/vps/update; v=$(cat trying); echo "$v" >> skipped; rm -f /persist/vps/update/trying; say "version $v did not start properly: back on $(cat /etc/vps/release)"'';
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
