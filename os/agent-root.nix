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
      pkgs.vps.sh
      (pkgs.runCommand "apt-names" { }
        "mkdir -p $out/bin; for n in apt-get apt-cache dpkg dpkg-query add-apt-repository apt-key apt-mark update-alternatives dpkg-reconfigure; do ln -s ${apt}/bin/apt $out/bin/$n; done"
      )
    ];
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
    ];
    text = ''
      r=${root}
      mkdir -p "$r/usr"/{bin,lib,include,share/keyrings,local/lib,local/share} \
        "$r"/{opt,srv} "$r/var/www/html" "$r/var/log/nginx" \
        "$r/etc/apt"/{sources.list.d,keyrings,trusted.gpg.d,apt.conf.d} \
        "$r/etc/nginx"/{conf.d,sites-available,sites-enabled} \
        "$HOME/.config/systemd/user" "$HOME/.local/bin"
      cd "$r/usr"
      ln -sfn bin sbin
      ln -sfn . lib/x86_64-linux-gnu
      ln -sfn /home/agent/.local/bin local/bin
      ln -sfn ${pkgs.tzdata}/share/zoneinfo share/zoneinfo
      # Keep the system's entries in a managed block; lines the agent added outside it survive every update
      hosts=$r/etc/hosts
      tmp=$hosts.new
      if [ -e "$hosts" ]; then
        awk '
          $0 == "# BEGIN SENORVPS HOSTS" { skip = 1; next }
          $0 == "# END SENORVPS HOSTS" { skip = 0; next }
          !skip { print }
        ' "$hosts" > "$tmp"
      else
        : > "$tmp"
      fi
      {
        echo "# BEGIN SENORVPS HOSTS"
        cat /etc/hosts
        echo "# END SENORVPS HOSTS"
      } >> "$tmp"
      mv "$tmp" "$hosts"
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
  # A live update puts the new /etc below the old one in the agent's view. This takes the old one off, so running agents see the new one.
  # -i: never call helper programs, since this runs as root where the agent has folders of its own.
  # $1 is the device number of the new /etc. Without that mount in the view, nothing is touched.
  newEtc = pkgs.writeShellApplication {
    name = "agent-new-etc";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux
      pkgs.gnugrep
    ];
    text = ''
      grep -q " $1 / /etc " /proc/self/mountinfo || { echo "agent: new /etc is not in its view, so it arrives at the next restart"; exit 0; }
      for _ in 1 2 3 4 5; do
        [ "$(mountpoint -d /etc)" = "$1" ] && break
        umount -i -l -R /etc || true
      done
      ${lib.concatMapStrings (b: ''
        from=${lib.escapeShellArg b.from}
        [ ! -L "$from" ] || { echo "agent: refusing symlink bind source $from" >&2; exit 1; }
        real=$(realpath -e "$from") || { echo "agent: bind source $from is missing" >&2; exit 1; }
        [ "$real" = "$from" ] || { echo "agent: refusing redirected bind source $from -> $real" >&2; exit 1; }
        case "$from" in
          ${root}/* | /home/agent/.config/systemd/user) ;;
          *) echo "agent: refusing bind source outside the agent root: $from" >&2; exit 1 ;;
        esac
        mountpoint -q ${lib.escapeShellArg b.to} || mount -i --bind "$from" ${lib.escapeShellArg b.to}
      '') (lib.filter (b: lib.hasPrefix "/etc/" b.to) binds)}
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
