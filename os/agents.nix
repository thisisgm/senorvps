# Everything that makes the server feel like ordinary Linux to an agent without root.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  libs = with pkgs; [
    stdenv.cc.cc
    zlib
    zstd
    bzip2
    xz
    openssl
    curl
    icu
    libxml2
    libxslt
    libffi
    expat
    sqlite
    ncurses
    readline
    util-linux
    libuuid
    glib
    nss
    nspr
    dbus
    atk
    at-spi2-atk
    at-spi2-core
    cups
    libdrm
    libgbm
    mesa
    libglvnd
    pango
    cairo
    gdk-pixbuf
    gtk3
    harfbuzz
    fontconfig
    freetype
    alsa-lib
    libxkbcommon
    systemd
    vulkan-loader
    wayland
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxcb
    libxrender
    libxi
    libxcursor
    libxtst
    libxscrnsaver
    libsm
    libice
    libjpeg
    libpng
    libwebp
    giflib
    libsecret
    krb5
    libpq
  ];
  devs = with pkgs; [
    openssl
    zlib
    libffi
    sqlite
    curl
    libpq
    bzip2
    xz
    readline
    ncurses
    libxml2
    libxslt
    glib
    cairo
    pango
    libjpeg
    libpng
    libsecret
  ];
  # /usr/bin/python3 and /usr/bin/node must exist for scripts that name them; they lead to the agent's own copy
  homeShim =
    name: fallback:
    pkgs.writeShellScriptBin name ''[ -x "$HOME/.local/bin/${name}" ] && exec "$HOME/.local/bin/${name}" "$@"; exec ${fallback} "$@"'';
  # `podman` and `docker` hand their work to Podman's own service. Otherwise a container loses its network when the chat or
  # command that started it ends. Not a variable for everything: Podman's service and health checks must not see it.
  podmanFront = lib.hiPrio (
    pkgs.runCommand "podman-front" {
      front = pkgs.writeScript "podman" ''
        #!${pkgs.dash}/bin/dash
        s=''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock
        case "$1 $2" in
          -*|unshare*|mount*|unmount*|umount*|auto-update*|"system service"|"system migrate"|"system reset"|"system renumber") ;;   # work only without it
          *) [ -n "$CONTAINER_HOST" ] || [ ! -S "$s" ] || export CONTAINER_HOST="unix://$s" ;;
        esac
        exec ${config.virtualisation.podman.package}/bin/podman "$@"'';
    } "mkdir -p $out/bin; cp $front $out/bin/podman; ln -s podman $out/bin/docker"
  );
  # Where the installers of these tools put commands. An installer adds its folder to .bashrc, which agents' shells never read.
  installed = "$HOME/.cargo/bin:$HOME/.bun/bin:$HOME/go/bin:$HOME/.local/share/pnpm/bin:$HOME/.deno/bin:$HOME/.opencode/bin";
  agentPath = "$HOME/.local/share/mise/shims:$HOME/.local/bin:${installed}:/run/wrappers/bin:/usr/local/bin:/usr/bin:/bin:/usr/games";
  # The official Rust, which follows a project's rust-toolchain.toml. It is large, so it comes when a command first needs it.
  rustShim =
    name:
    pkgs.writeShellScriptBin name ''
      x=''${CARGO_HOME:-$HOME/.cargo}/bin/${name}
      if [ ! -x "$x" ]; then
        [ -z "''${RUST_SETUP:-}" ] || exit 127
        mkdir -p "$HOME/.local/state"; exec 9>"$HOME/.local/state/rust.lock"; flock 9
        if [ ! -x "$x" ]; then
          # The commands appear last, when the compiler behind them is ready: another agent may be waiting for them
          echo "Setting up Rust, once ..." >&2; t=$(mktemp -d); mkdir -p "$HOME/.cargo"
          curl -fsSL https://sh.rustup.rs | RUST_SETUP=1 CARGO_HOME=$t sh -s -- -y -q --no-modify-path >"$t/log" 2>&1 || { tail -n 20 "$t/log" >&2; exit 1; }
          sed -i "s|$t|\$HOME/.cargo|g" "$t"/env*; mv "$t/log" "$HOME/.local/state/rust-setup.log"; cp -a --update=none "$t/." "$HOME/.cargo/"; rm -rf -- "''${t:?}"
        fi
        exec 9>&-
      fi
      exec "$x" "$@"'';
  homeSetup = pkgs.writeShellScript "agent-home" ''
    set -eu; umask 022
    mkdir -p ~/.local/{bin,share,lib,state} ~/projects
    # Official Node at a fixed path, so scripts and services that save the path keep working. A new server gets the newest long-term
    # version. Later the nightly job brings fixes of the same major version only, because programs are compiled for one.
    n=$HOME/.local/share/node; have=$($n/bin/node --version 2>/dev/null || true); major=''${have%%.*}; major=''${major#v}; major=''${major:-26}
    if [ -z "$have" ] || [ "''${1:-}" = update ]; then
      t=$(mktemp -d -p ~/.local/share); b=https://nodejs.org/dist/latest-v$major.x
      curl -fsSL $b/SHASUMS256.txt -o $t/sums; f=$(awk '/linux-x64.tar.xz$/{print $2}' $t/sums)
      if [ "$f" != "node-$have-linux-x64.tar.xz" ]; then
        curl -fsSL -o $t/$f $b/$f; (cd $t; grep " $f\$" sums | sha256sum -c --quiet -); mkdir -p $t/new; tar -xJf $t/$f -C $t/new --strip-components=1
        [ ! -e $n ] || mv -T $n $t/old; mv -T $t/new $n
      fi
      rm -rf -- "''${t:?}"
    fi
    w(){ printf '#!/bin/sh\n%s\n' "$2" > ~/.local/bin/$1.tmp; chmod 755 ~/.local/bin/$1.tmp; mv ~/.local/bin/$1.tmp ~/.local/bin/$1; }
    ln -sfn $n/bin/node ~/.local/bin/node; ln -sfn $n/bin/npx ~/.local/bin/npx
    w npm "export npm_config_prefix=\"\''${npm_config_prefix:-\$HOME/.local}\"; exec $n/bin/npm \"\$@\""
    w corepack "if [ \"\$1\" = enable ]; then shift; exec $n/bin/corepack enable --install-directory \"\$HOME/.local/bin\" \"\$@\"; fi; exec $n/bin/corepack \"\$@\""
    py=$HOME/.local/share/python
    [ -x $py/bin/python3 ] || uv venv --quiet --seed -p 3.13 $py
    # Python packages of apt that are not on PyPI
    for d in $py/lib/python3.*/site-packages; do echo ~/.local/state/root/usr/lib/python3/dist-packages > $d/apt.pth; done
    for x in python python3; do w $x "exec $py/bin/$x \"\$@\""; done; for x in pip pip3; do ln -sfn $py/bin/$x ~/.local/bin/$x; done
    # Older versions enabled the socket through a link to one fixed Podman version
    l=~/.config/systemd/user; for f in "$l/podman.socket" "$l/sockets.target.wants/podman.socket"; do [ ! -L "$f" ] || rm -f -- "$f"; done
    systemctl --user daemon-reload; systemctl --user reset-failed podman.socket podman.service 2>/dev/null || true; systemctl --user start podman.socket || true
  '';
  appSetup = pkgs.writeShellScript "agent-apps" ''
    set -eu
    [ -x ~/.local/bin/claude ] || curl -fsSL https://downloads.claude.ai/claude-code-releases/bootstrap.sh | bash -s stable
    [ -e ~/.local/bin/codex ] || curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh
    jq -e '.mcpServers.desktop' ~/.claude.json >/dev/null 2>&1 || ~/.local/bin/claude mcp add --scope user desktop -- /usr/bin/agent-screen-mcp
  '';
  # After a restore the packages that the agent installed are only names: fetch them, then start their services
  aptSetup = pkgs.writeShellScript "agent-apt" ''
    set -eu
    for l in ~/.local/state/apt/roots/*; do
      [ ! -L "$l" ] || [ -e "$l" ] || { missing=1; break; }
    done
    [ "''${missing:-0}" = 1 ] || exit 0
    /run/current-system/agent/bin/apt senorvps-refresh; systemctl --user reset-failed
    # Services that the agent enabled failed at the start of the session, when their programs were not here yet
    for u in ~/.config/systemd/user/{default,multi-user}.target.wants/*; do [ ! -L "$u" ] || systemctl --user --no-block start "''${u##*/}" || true; done'';
  t3Setup = pkgs.writeShellScript "agent-t3" ''
    set -eu
    # After a restore: the version that wrote the data, never an older one
    had=$(jq -r '.activeVersion // empty' ~/.t3/runtime/service-state.json 2>/dev/null || true)
    if [ ! -x ~/.local/bin/t3 ] || { [ -n "$had" ] && [ ! -x ~/.t3/runtime/versions/$had/t3 ]; }; then curl -fsSL https://t3.codes/install.sh | T3CODE_VERSION=''${had:-${config.vps.agents.t3_first}} sh; fi
    [ -e ~/.config/systemd/user/t3code.service ] || t3 service install
    # T3 updates Claude, Codex and the other providers itself, when no chat is running and a release is a day old. A person's own choice stays.
    f=~/.t3/userdata/settings.json; mkdir -p ~/.t3/userdata; [ -s $f ] || echo '{}' > $f
    if ! jq -e 'has("autoUpdateProviders")' $f >/dev/null; then jq '.autoUpdateProviders = true' $f > $f.new && mv $f.new $f; fi
    systemctl --user start t3code.service
  '';
  oneshot = script: {
    wantedBy = [ "default.target" ];
    path = [
      "/home/agent/.local"
      "/run/current-system/sw"
    ];
    unitConfig = {
      ConditionUser = "agent";
      StartLimitIntervalSec = 0;
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = script;
      Restart = "on-failure";
      RestartSec = 15;
      TimeoutStartSec = 1200;
    };
  };
in
{
  imports = [
    ./agent-root.nix
    ./screens.nix
  ];
  config = {
    vps.agent.path = agentPath;
    programs.nix-ld = {
      enable = true;
      libraries = libs;
    };
    programs.command-not-found.enable = false;
    # Ordinary Linux paths. Links go to the *current* system, so they follow every update.
    environment.usrbinenv = null;
    system.activationScripts = {
      binsh = lib.mkForce "";
      # systemd refuses to boot after switch-root if /usr is empty on tmpfs; tmpfiles manages the rest in stage 2
      usrbin = "mkdir -p /usr; ln -sfn /run/current-system/sw/bin /usr/bin";
      usrbinenv = lib.mkForce "";
    };
    systemd.tmpfiles.settings.agent-paths = lib.mapAttrs (_: to: { "L+".argument = to; }) {
      "/bin" = "usr/bin";
      "/usr/bin" = "/run/current-system/sw/bin";
      "/lib/x86_64-linux-gnu" = "/run/current-system/sw/share/nix-ld/lib";
      "/usr/lib/x86_64-linux-gnu" = "/run/current-system/sw/share/nix-ld/lib";
      "/usr/share/zoneinfo" = "${pkgs.tzdata}/share/zoneinfo";
      # Only the bin folder leads to the agent. Root's own services read /usr/local/lib, so that must never be the agent's.
      "/usr/local/bin" = "/home/agent/.local/bin";
    };
    systemd.user.settings.Manager.DefaultLimitNOFILE = "65536:524288";
    environment.etc."environment.d/99-agent.conf".text = ''
      PATH=${agentPath}:$HOME/.local/state/root/usr/bin
      BASH_ENV=/etc/agent-shell.sh
      __NIXOS_SET_ENVIRONMENT_DONE=1
      DOCKER_HOST=unix://$XDG_RUNTIME_DIR/podman/podman.sock
    ''
    + lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") config.vps.agent.env);
    vps.agent.shell = ''
      case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH";; esac
      if [ "$UID" = 1000 ]; then
        # Over SSH the agent sees the server's /usr, so its own folder is named here
        [ -w /usr/bin ] || case ":$PATH:" in *":$HOME/.local/state/root/usr/bin:"*) ;; *) export PATH="$HOME/.local/bin:/run/wrappers/bin:$HOME/.local/state/root/usr/bin:$PATH";; esac
        # Cron, and programs that start a shell with an empty environment
        case ":$PATH:" in *":$HOME/.cargo/bin:"*) ;; *) export PATH="${agentPath}:$PATH";; esac
        command_not_found_handle() { vps-first-use "$@"; }
      fi'';
    environment.variables = lib.mapAttrs (_: lib.mkForce) config.vps.agent.env // {
      BASH_ENV = "/etc/agent-shell.sh";
    };
    environment.interactiveShellInit = ". /etc/agent-shell.sh";
    environment.loginShellInit = ''
      # A login shell, which Codex uses for every command, starts with the server's PATH. The agent's own folders come first.
      if [ "$UID" = 1000 ] && [ -w /usr/bin ]; then PATH="${agentPath}:$PATH"; fi
      . /etc/agent-shell.sh; 
      export DOCKER_HOST="unix://$XDG_RUNTIME_DIR/podman/podman.sock"'';
    vps.agent.env = {
      UV_PYTHON_PREFERENCE = "only-managed";
      MISE_ALL_COMPILE = "0";
      MISE_NODE_COMPILE = "0";
      PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS = "1";
      RUSTUP_INIT_SKIP_PATH_CHECK = "yes";
      # Rust: each thread's worktree reuses what another one already compiled
      RUSTC_WRAPPER = "${pkgs.vps.kache}/bin/kache";
      # kache may trim its own cache, never an agent's build folder: a service may still run a program from there
      KACHE_AUTO_CLEAN_ORPHANED_TARGETS = "false";
      KACHE_AUTO_CLEAN_UNUSED_UNITS_DAYS = "0";
      AGENT_BROWSER_EXECUTABLE_PATH = "/usr/bin/google-chrome";
      AGENT_BROWSER_IDLE_TIMEOUT_MS = "600000";
      PKG_CONFIG_PATH =
        "$HOME/.local/state/root/usr/lib/pkgconfig:$HOME/.local/state/root/usr/share/pkgconfig:"
        + lib.makeSearchPathOutput "dev" "lib/pkgconfig" devs;
      FONTCONFIG_FILE = "/etc/fonts/fonts.conf";
      # $HOME, never /home/agent: root's shells read these too, and must not load files of the agent
      C_INCLUDE_PATH = "$HOME/.local/state/root/usr/include";
      CPLUS_INCLUDE_PATH = "$HOME/.local/state/root/usr/include";
      LIBRARY_PATH = "$HOME/.local/state/root/usr/lib";
      NIX_LD_LIBRARY_PATH = lib.mkForce "$HOME/.local/state/root/usr/lib:/run/current-system/sw/share/nix-ld/lib";
      # compiled programs use the stable loader and library path, never one exact system version
      NIX_DONT_SET_RPATH = "1";
      NIX_DONT_SET_RPATH_x86_64_unknown_linux_gnu = "1";
      NIX_LDFLAGS = "--dynamic-linker=/lib64/ld-linux-x86-64.so.2";
      NIX_LDFLAGS_x86_64_unknown_linux_gnu = "--dynamic-linker=/lib64/ld-linux-x86-64.so.2";
    };
    systemd.user.services.agent-home = oneshot homeSetup;
    systemd.user.services.agent-node-update = {
      path = [
        "/home/agent/.local"
        "/run/current-system/sw"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${homeSetup} update";
      };
    };
    systemd.user.services.agent-apt = oneshot aptSetup;
    systemd.user.services.agent-t3 = oneshot t3Setup;
    systemd.user.services.agent-apps = oneshot appSetup;
    services.cron.enable = true;
    virtualisation.podman = {
      enable = true;
      dockerCompat = true;
      defaultNetwork.settings.dns_enabled = true;
    };
    systemd.user.sockets.podman = {
      wantedBy = [ "sockets.target" ];
      socketConfig.TriggerLimitIntervalSec = 0;
    };
    virtualisation.containers.containersConf.settings.engine.runtimes.crun = [
      "${pkgs.vps.crun}/bin/crun"
    ];
    # `git status` remembers untracked files: twice as fast in a repo of 40,000 files
    programs.git = {
      enable = true;
      package = pkgs.vps.git;
      lfs.enable = true;
      config.core.untrackedCache = true;
    };
    # With nix-direnv: a project's shell is ready at once, and the nightly clean-up does not take it away
    programs.direnv = {
      enable = true;
      silent = true;
    };
    virtualisation.containers.registries.settings.unqualified-search-registries = [ "docker.io" ];
    fonts = {
      fontconfig.enable = true;
      packages = with pkgs; [
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-color-emoji
        liberation_ttf
        dejavu_fonts
      ];
    };
    environment.systemPackages =
      with pkgs;
      [
        coreutils
        vps.coreutils
        vps.agent-browser
        (rustShim "cargo")
        (rustShim "rustc")
        (rustShim "rustup")
        (rustShim "rustfmt")
        (homeShim "python3" "${pkgs.python3}/bin/python3")
        (homeShim "python" "${pkgs.python3}/bin/python3")
        (homeShim "node" "${pkgs.nodejs_26}/bin/node")
        (homeShim "npm" "${pkgs.nodejs_26}/bin/npm")
        podmanFront
        curl
        wget
        jq
        fd
        sd
        tmux
        btop
        hyperfine
        tokei
        unzip
        zip
        file
        vps.bun
        gcc
        gnumake
        cmake
        pkg-config
        pigz
        sqlite
        gnutar
        gzip
        xz
        bzip2
        zstd
        which
        procps
        psmisc
        lsof
        bc
        openssh
        dnsutils
        perl
        openssl
        rsync
        tree
        xxd
        net-tools
        netcat
        vim
        nano
        less
        strace
        patch
        diffutils
        gettext
        cacert
        ffmpeg-headless
        imagemagick
        vips
        yt-dlp
        go
        poppler-utils
        shfmt
        cloc
        tig
        socat
        gdb
        zsh
        xdg-utils
        xterm
        xset
        xrandr
        xauth
        xprop
        xwininfo
        xdotool
        xvfb-run
      ]
      ++ lib.attrVals (lib.attrNames (removeAttrs (lib.importJSON ./pkgs/newest.json) [ "bun" ])) vps;

    # The kernel stops the greediest agent first; SSH, Tailscale and T3 keep memory and CPU.
    systemd.slices."user-1000".sliceConfig = {
      MemoryHigh = "80%";
      MemoryMax = "88%";
      TasksMax = 12000;
    };
    systemd.services.sshd.serviceConfig = {
      OOMScoreAdjust = -900;
      MemoryMin = "64M";
      CPUWeight = 1000;
    };
    systemd.services.tailscaled.serviceConfig = {
      OOMScoreAdjust = -900;
      MemoryMin = "64M";
      CPUWeight = 1000;
    };
    systemd.user.slices."app-t3code-agents" = {
      overrideStrategy = "asDropin";
      sliceConfig = {
        CPUWeight = 50;
        MemoryMax = "75%";
      };
    };
    systemd.user.services.t3code = {
      overrideStrategy = "asDropin";
      enableDefaultPath = false;
      restartIfChanged = false;
      serviceConfig = {
        MemoryLow = "512M";
        CPUWeight = 500;
        OOMPolicy = "continue";
      };
    };
  };
}
