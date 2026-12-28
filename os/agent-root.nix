# The agent's own /usr, /opt, /srv, /var/www and a few folders of /etc, and an apt that installs into them.
# Only processes below user@1000 (T3 Code, agents, their services) see these folders. Root's services keep the real ones,
# so nothing that an agent puts there can run as root. Never add /etc itself, or files that setuid programs trust.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  multiarch = if pkgs.stdenv.hostPlatform.isAarch64 then "aarch64-linux-gnu" else "x86_64-linux-gnu";
  root = "/home/agent/.local/state/root";
  own = [
    "/usr"
    "/opt"
    "/srv"
    "/var/www"
    "/etc/apt"
    "/etc/nginx"
    "/var/log/nginx"
  ];
  tools = with pkgs; [
    coreutils
    gnugrep
    gnused
    gawk
    findutils
    util-linux
    curl
    dpkg
    gnutar
    systemd
    config.nix.package
  ];
  script =
    name: file: vars:
    pkgs.writeShellScriptBin name ''
      ${lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") vars)}
      PATH=${lib.makeBinPath tools}:$PATH
      ${builtins.readFile file}'';
  apt = script "apt" ./agent/apt.sh {
    TABLE = ./tables/apt.tsv;
    PATHS = ./tables/attrs.tsv;
  };
  plain = name: pkgs.writeShellScriptBin name (builtins.readFile ./agent/${name}.sh);
  firstUse = pkgs.writeShellScriptBin "vps-first-use" "COMMANDS=${./tables/commands.tsv}\n${builtins.readFile ./agent/first-use.sh}";
  activeGcc = if config.vps.release.tuned_gcc then pkgs.vps.gcc else pkgs.gcc;
  agentTools = pkgs.buildEnv {
    name = "agent-tools";
    paths = [
      apt
      firstUse
      (plain "sudo")
      (plain "systemctl")
      (plain "service")
      (plain "journalctl")
      (plain "ldd")
      pkgs.vps.blood
      pkgs.vps.screens
      pkgs.vps.senormcp
      pkgs.vps.sh
      (pkgs.vps.ccFront activeGcc)
      (pkgs.runCommand "apt-names" { }
        "mkdir -p $out/bin; for n in apt-get apt-cache dpkg dpkg-query add-apt-repository apt-key apt-mark update-alternatives dpkg-reconfigure; do ln -s ${apt}/bin/apt $out/bin/$n; done"
      )
    ]
    ++ pkgs.vps.fastAgentCore;
    postBuild = ''
      test -s ${pkgs.vps.glibcWithGconvCache}/lib/gconv/gconv-modules.cache
      "$out/bin/bash" -c true
      "$out/bin/sed" --version >/dev/null
      "$out/bin/grep" --version >/dev/null
      "$out/bin/awk" --version >/dev/null
    '';
  };
  nginxConf = pkgs.writeText "nginx.conf" ''
    daemon off; error_log stderr; pid /run/nginx/nginx.pid;
    events { worker_connections 1024; }
    http {
      include ${pkgs.mailcap}/etc/nginx/mime.types; default_type application/octet-stream; sendfile on;
      access_log /var/log/nginx/access.log; client_body_temp_path /run/nginx/body; proxy_temp_path /run/nginx/proxy; fastcgi_temp_path /run/nginx/fastcgi; uwsgi_temp_path /run/nginx/uwsgi; scgi_temp_path /run/nginx/scgi;
      include /etc/nginx/conf.d/*.conf; include /etc/nginx/sites-enabled/*;
    }
  '';
  nginxSite = pkgs.writeText "nginx-default-site" ''
    server {
      listen 80 default_server; root /var/www/html; index index.html index.htm index.nginx-debian.html; server_name _;
      location / { try_files $uri $uri/ =404; }
    }
  '';
  # Fills the agent's folders with links to the system's tools. Links follow each update; files of the agent stay.
  fill = pkgs.writeShellApplication {
    name = "agent-root";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gawk
      pkgs.gnugrep
    ];
    text = ''
      r=${root}
      mkdir -p "$r/usr"/{bin,lib,include,share/keyrings,local/lib,local/share} \
        "$r"/{opt,srv} "$r/var/www/html" "$r/var/log/nginx" \
        "$r/etc/apt"/{sources.list.d,keyrings,trusted.gpg.d,apt.conf.d} \
        "$r/etc/nginx"/{conf.d,sites-available,sites-enabled} \
        "$HOME/.config/systemd/user" "$HOME/.local/bin"
      cd "$r/usr" || exit
      ln -sfn bin sbin
      ln -sfn . lib/${multiarch}
      ln -sfn /home/agent/.local/bin local/bin
      if [ -d share/zoneinfo ] && [ ! -L share/zoneinfo ]; then
        find share/zoneinfo -type l -lname '/nix/store/*-tzdata-*' -delete
        cp -rs --no-preserve=mode --update=none ${pkgs.tzdata}/share/zoneinfo/. share/zoneinfo/
      else
        ln -sfn ${pkgs.tzdata}/share/zoneinfo share/zoneinfo
      fi
      # Keep the system's entries in a managed block first; lines the agent added outside it survive every update.
      # Writing in place keeps the inode that running user@1000 sessions have mapped.
      hosts=$r/etc/hosts
      tmp=$hosts.new
      tailf=$hosts.tail
      if [ -e "$hosts" ]; then
        if grep -q '^# BEGIN SENORVPS HOSTS$' "$hosts"; then
          awk '
            $0 == "# BEGIN SENORVPS HOSTS" { skip = 1; next }
            $0 == "# END SENORVPS HOSTS" { skip = 0; next }
            !skip { print }
          ' "$hosts" > "$tailf"
        else
          # First migration: drop lines already in /etc/hosts and standard loopback duplicates.
          awk '
            function loopback() {
              if ($1 != "127.0.0.1" && $1 != "::1") return 0
              for (i = 2; i <= NF; i++) if ($i !~ /^(localhost|ip4-|ip6-)/) return 0
              return 1
            }
            NR == FNR {
              if ($0 !~ /^[[:space:]]*$/) seen[$0] = 1
              next
            }
            $0 in seen { next }
            loopback() { next }
            { print }
          ' /etc/hosts "$hosts" > "$tailf"
        fi
      else
        : > "$tailf"
      fi
      {
        echo "# BEGIN SENORVPS HOSTS"
        cat /etc/hosts
        echo "# END SENORVPS HOSTS"
        cat "$tailf"
      } > "$tmp"
      cat "$tmp" > "$hosts"
      rm -f -- "$tmp" "$tailf"
      # The default site as on Ubuntu, once: a person who removes it does not get it back
      if [ ! -e "$r/etc/nginx/nginx.conf" ]; then
        cat ${nginxConf} > "$r/etc/nginx/nginx.conf"
        cat ${nginxSite} > "$r/etc/nginx/sites-available/default"
        ln -sfn /etc/nginx/sites-available/default "$r/etc/nginx/sites-enabled/default"
        [ -e "$r/var/www/html/index.nginx-debian.html" ] || echo '<!DOCTYPE html><title>Welcome to nginx!</title><h1>Welcome to nginx!</h1>' > "$r/var/www/html/index.nginx-debian.html"
      fi
      for f in /run/current-system/agent/bin/*; do
        n=''${f##*/}
        if [ ! -e "bin/$n" ] || [ -L "bin/$n" ]; then ln -sfn "/run/current-system/agent/bin/$n" "bin/$n"; fi
      done
      cp -rs --no-preserve=mode --update=none /run/current-system/sw/bin/. bin/
      cp -rs --no-preserve=mode --update=none /run/current-system/sw/share/nix-ld/lib/. lib/
      find bin lib -maxdepth 1 -xtype l -lname '/run/current-system/*' -delete
      mkdir -p "$r/opt/google/chrome"
      ln -sfn /usr/bin/google-chrome "$r/opt/google/chrome/chrome"
    '';
  };
  # Refuses bind sources that the agent could turn into a symlink into a root-only folder
  verify = pkgs.writeShellApplication {
    name = "agent-root-verify";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      check() {
        local from=$1 real
        case "$from" in
          /home/agent/.config/systemd/user)
            if [ -L "$from" ] || [ -L /home/agent/.config ] || [ -L /home/agent/.config/systemd ]; then
              real=$(realpath -e "$from") || { echo "agent-root: refusing unreadable bind source $from" >&2; exit 1; }
              [ -d "$real" ] || { echo "agent-root: refusing bind source $from: $real is not a directory" >&2; exit 1; }
              case "$real" in
                /home/agent/*) ;;
                *) echo "agent-root: refusing bind source $from -> $real outside /home/agent" >&2; exit 1 ;;
              esac
              [ "$(stat -c %u "$real")" = 1000 ] || { echo "agent-root: refusing bind source $from -> $real: not owned by the agent" >&2; exit 1; }
              echo "agent-root-check: warning: bind source $from goes through a symlink to $real; allowing" >&2
              return 0
            fi ;;
        esac
        [ ! -L "$from" ] || { echo "agent-root: refusing symlink bind source $from" >&2; exit 1; }
        real=$(realpath -e "$from") || { echo "agent-root: bind source $from is missing" >&2; exit 1; }
        [ "$real" = "$from" ] || { echo "agent-root: refusing redirected bind source $from -> $real" >&2; exit 1; }
        case "$from" in
          ${root}/* | /home/agent/.config/systemd/user) ;;
          *) echo "agent-root: refusing bind source outside the agent root: $from" >&2; exit 1 ;;
        esac
      }
      ${lib.concatMapStrings (b: "check ${lib.escapeShellArg b.from}\n") binds}
    '';
  };
  # Services of `apt install`, run by the agent. Unit files written for an ordinary server work too: `User=` is dropped.
  units =
    pkgs.runCommand "agent-units" { }
      "mkdir -p $out/lib/systemd/user; cp -r ${./agent/units}/. $out/lib/systemd/user/";
  binds =
    map (p: {
      from = "${root}${p}";
      to = p;
    }) (own ++ [ "/etc/hosts" ])
    ++ [
      {
        from = "/home/agent/.config/systemd/user";
        to = "/etc/systemd/system";
      }
    ];
  etcBinds = lib.filter (b: lib.hasPrefix "/etc/" b.to) binds;
  # A live update puts the new /etc below the old one in the agent's view. This takes the old one off, so running agents see the new one.
  # -i: never call helper programs, since this runs as root where the agent has folders of its own.
  # $1 is the device number of the new /etc. Without that mount in the view, nothing is touched.
  newEtc = pkgs.writeShellApplication {
    name = "agent-new-etc";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux
      pkgs.gnugrep
      pkgs.python3
    ];
    text = ''
      grep -q " $1 / /etc " /proc/self/mountinfo || { echo "agent: new /etc is not in its view, so it arrives at the next restart"; exit 0; }
      for _ in 1 2 3 4 5; do
        [ "$(mountpoint -d /etc)" = "$1" ] && break
        umount -i -l -R /etc || true
      done
      # Open each bind source one component at a time with O_PATH|O_NOFOLLOW, then bind /proc/self/fd/<fd>.
      # This leaves no window for a symlink swap between the check and the mount.
      python3 - <<'PY'
      import os
      import stat
      import subprocess

      root = ${builtins.toJSON root}
      dotfiles = "/home/agent/.config/systemd/user"
      allowed = (root, dotfiles)
      binds = ${builtins.toJSON (map (b: { inherit (b) from to; }) etcBinds)}


      def open_canonical(path):
          if not path.startswith("/") or any(part in (".", "..") for part in path.split("/")):
              raise SystemExit(f"agent: refusing bind source {path}")
          parts = [part for part in path.split("/") if part]
          fd = os.open("/", os.O_PATH | os.O_DIRECTORY)
          try:
              for index, part in enumerate(parts):
                  flags = os.O_PATH | os.O_NOFOLLOW
                  if index < len(parts) - 1:
                      flags |= os.O_DIRECTORY
                  nfd = os.open(part, flags, dir_fd=fd)
                  try:
                      if stat.S_ISLNK(os.fstat(nfd).st_mode):
                          raise SystemExit(f"agent: refusing symlink bind source {path}")
                  except BaseException:
                      os.close(nfd)
                      raise
                  os.close(fd)
                  fd = nfd
              return fd
          except OSError as error:
              os.close(fd)
              raise SystemExit(f"agent: bind source {path} is missing or unsafe: {error}")


      def mounted(path):
          with open("/proc/self/mountinfo", encoding="utf-8") as info:
              for line in info:
                  fields = line.split()
                  if len(fields) > 4 and fields[4] == path:
                      return True
          return False


      def open_nofollow(path):
          if not path.startswith("/") or any(part in (".", "..") for part in path.split("/")):
              raise SystemExit(f"agent: refusing bind source {path}")
          if path == dotfiles:
              resolved = os.path.realpath(path)
              if not resolved.startswith("/home/agent/"):
                  raise SystemExit(f"agent: refusing bind source {path}: {resolved} is outside /home/agent")
              try:
                  info = os.stat(resolved)
              except OSError as error:
                  raise SystemExit(f"agent: bind source {path} is missing or unsafe: {error}")
              if not stat.S_ISDIR(info.st_mode):
                  raise SystemExit(f"agent: refusing bind source {path}: {resolved} is not a directory")
              if info.st_uid != 1000:
                  raise SystemExit(f"agent: refusing bind source {path}: {resolved} is not owned by the agent")
              descriptor = open_canonical(resolved)
              info = os.fstat(descriptor)
              if not stat.S_ISDIR(info.st_mode) or info.st_uid != 1000:
                  os.close(descriptor)
                  raise SystemExit(f"agent: refusing bind source {path}: {resolved} is not a directory owned by the agent")
              return descriptor
          if not any(path == base or path.startswith(base + "/") for base in allowed):
              raise SystemExit(f"agent: refusing bind source outside the agent root: {path}")
          return open_canonical(path)


      for bind in binds:
          source = bind["from"]
          target = bind["to"]
          mount_target = os.path.realpath(target)
          descriptor = open_nofollow(source)
          try:
              if mounted(mount_target):
                  continue
              result = subprocess.run(
                  ["mount", "-c", "-i", "--bind", f"/proc/self/fd/{descriptor}", mount_target],
                  pass_fds=(descriptor,),
              )
              if result.returncode != 0:
                  raise SystemExit(f"agent: could not bind {source} to {mount_target}")
          finally:
              os.close(descriptor)
      PY
    '';
  };
in
{
  system.activationScripts.agentEtc = {
    deps = [ "etc" ];
    text = ''
      p=$(${pkgs.systemd}/bin/systemctl show user@1000 -p MainPID --value 2>/dev/null || true)
      if [ "''${p:-0}" != 0 ]; then ${pkgs.util-linux}/bin/nsenter -t "$p" -m ${lib.getExe newEtc} "$(${pkgs.util-linux}/bin/mountpoint -d /etc)" || true; fi
    '';
  };
  # Not below /etc: programs that run during an update keep this path
  system.systemBuilderCommands = "ln -s ${agentTools} $out/agent";
  environment.etc."apt/README".text = "The agent's own copy of this folder is shown to T3 Code.\n";
  environment.etc."nginx/README".text = "The agent's own copy of this folder is shown to T3 Code.\n";
  systemd.services.agent-root = {
    description = "Folders that the agent sees as /usr, /opt and /srv";
    # wantedBy, not requiredBy: a restart after an update must not take the agent's session with it
    before = [ "user@1000.service" ];
    wantedBy = [
      "user@1000.service"
      "multi-user.target"
    ];
    restartTriggers = [
      agentTools
      config.system.path
      config.environment.etc.hosts.source
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "agent";
      ExecStart = lib.getExe fill;
    };
  };
  systemd.services.agent-root-check = {
    description = "Check that the agent's bind sources are not symlinks";
    after = [ "agent-root.service" ];
    before = [ "user@1000.service" ];
    requiredBy = [ "user@1000.service" ];
    wantedBy = [ "multi-user.target" ];
    restartIfChanged = false;
    stopIfChanged = false;
    unitConfig.X-StopOnRemoval = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = lib.getExe verify;
    };
  };
  systemd.services."user@1000" = {
    overrideStrategy = "asDropin";
    restartIfChanged = false;
    stopIfChanged = false;
    # The name cache is a service of root and answers from root's /etc/hosts. Without it, programs read the agent's.
    # Running agents can still use files of the release they started with, so those must survive the nightly clean-up
    serviceConfig.ExecStartPre = [
      "+${pkgs.bash}/bin/sh -c '${pkgs.coreutils}/bin/ln -sfn $$(${pkgs.coreutils}/bin/readlink -f /run/current-system) /nix/var/nix/gcroots/agent-etc'"
    ];
    after = [ "nscd.service" ];
    serviceConfig.TemporaryFileSystem = [ "/run/nscd:ro" ];
    serviceConfig.BindPaths = map (b: "${b.from}:${b.to}") binds;
  };
  systemd.packages = [ units ];
  # Services that an agent enabled start with its session, so also after a restart of the server
  systemd.user.targets.multi-user = {
    description = "Services that an agent enabled";
    wantedBy = [ "default.target" ];
  };
  systemd.tmpfiles.settings.agent-root =
    lib.genAttrs [ "/opt" "/srv" "/var/www" ] (_: {
      d.mode = "0755";
    })
    // lib.genAttrs [ "/run/postgresql" "/run/mysqld" "/run/nginx" ] (_: {
      d = {
        mode = "0755";
        user = "agent";
        group = "agent";
      };
    });
}
