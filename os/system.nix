{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  settings = config.vps;
  inherit (config.vps) release;
  slotOffset = if settings.fleet.slot > 1 then settings.fleet.slot - 1 else 0;
  pad2 = n: if n < 10 then "0${toString n}" else toString n;
  consoleParams =
    if pkgs.stdenv.hostPlatform.isAarch64 then
      [
        "console=tty0"
        "console=ttyAMA0,115200"
        "console=ttyS0,115200"
      ]
    else
      [
        "console=tty0"
        "console=ttyS0,115200"
      ];
  uplink = pkgs.writeShellApplication {
    name = "vps-uplink";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      mkdir -p /run/systemd/network
      cp /persist/vps/network/* /run/systemd/network/
    '';
  };
  swap = pkgs.writeShellApplication {
    name = "vps-swap";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.e2fsprogs
      pkgs.gnugrep
      pkgs.util-linux
    ];
    text = ''
      umask 077
      grep -Fq /persist/swapfile /proc/swaps && exit 0
      trap 'rm -f /persist/swapfile.new' EXIT
      mem_kb=0
      while read -r key value _; do
        if [ "$key" = "MemTotal:" ]; then mem_kb=$value; break; fi
      done < /proc/meminfo
      mem_mb=$(( mem_kb / 1024 ))
      target=$(( mem_mb / 2 ))
      if [ "$target" -lt 4096 ]; then target=4096; fi
      if [ "$target" -gt 16384 ]; then target=16384; fi
      current_mb=0
      if [ -f /persist/swapfile ]; then
        size_bytes=$(stat -c %s /persist/swapfile)
        current_mb=$(( size_bytes / 1024 / 1024 ))
      fi
      free_mb=$(df --output=avail -BM /persist | tail -n 1 | tr -dc '0-9')
      cap_mb=$(( (free_mb + current_mb) / 10 ))
      if [ "$cap_mb" -lt 1024 ]; then cap_mb=1024; fi
      if [ "$target" -gt "$cap_mb" ]; then target=$cap_mb; fi
      if [ "$current_mb" -gt 0 ]; then
        diff=$(( current_mb - target ))
        if [ "$diff" -lt 0 ]; then diff=$(( -diff )); fi
        if [ "$diff" -le 512 ]; then exit 0; fi
      fi
      tmp=/persist/swapfile.new
      rm -f "$tmp"
      if [ -e /persist/swapfile ] && [ "$target" -lt "$current_mb" ] && [ "$free_mb" -lt $(( target + 256 )) ]; then
        rm -f /persist/swapfile
      fi
      : > "$tmp"
      chattr +C "$tmp" 2>/dev/null || true
      dd if=/dev/zero of="$tmp" bs=1M count="$target" status=none
      mkswap "$tmp" >/dev/null
      chmod 600 "$tmp"
      mv -f "$tmp" /persist/swapfile
    '';
  };
  mthp = pkgs.writeShellApplication {
    name = "vps-mthp";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      echo always > /sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled
    '';
  };
in
{
  imports = [ "${modulesPath}/profiles/qemu-guest.nix" ];
  system.stateVersion = "26.11";
  system.nixos.label = "r${release.version}";
  system.nixos.distroId = "senorvps";
  system.nixos.distroName = "SenorVPS";
  system.nixos.extraOSReleaseArgs.ID_LIKE = "debian";
  documentation.nixos.enable = false;
  documentation.info.enable = false;
  documentation.doc.enable = false;
  networking.hostName = settings.name;
  time.timeZone = settings.timezone;
  i18n.defaultLocale = "C.UTF-8";
  nix = {
    channel.enable = false;
    package = pkgs.nixVersions.latest;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      allowed-users = [ "*" ];
      trusted-users = [ "root" ];
      substituters = lib.optional (settings.updates.channel != "") settings.updates.channel;
      trusted-public-keys = settings.updates.keys;
      always-allow-substitutes = true;
      max-jobs = "auto";
      max-substitution-jobs = 32;
      http-connections = 50;
      cores = 0;
      min-free = 2 * 1024 * 1024 * 1024;
      max-free = 5 * 1024 * 1024 * 1024;
      connect-timeout = 5;
      fsync-store-paths = true; # a sudden power loss must not leave half-written programs
      fallback = true;
      flake-registry = "";
      download-buffer-size = 64 * 1024 * 1024;
      stalled-download-timeout = 60;
      narinfo-cache-negative-ttl = 60;
    };
    daemonCPUSchedPolicy = "batch";
    daemonIOSchedClass = "idle";
    # The running and the previous system have their own entry in gcroots, so they always stay
    gc = {
      automatic = true;
      dates = "${pad2 (5 + slotOffset)}:15";
      options = "--delete-older-than 7d";
      persistent = false;
    };
    optimise = {
      automatic = true;
      dates = "${pad2 (5 + slotOffset)}:45";
      persistent = false;
    };
  };

  # --- boot: kernel and entry live beside the old system; disk ids arrive on the kernel command line ---
  boot.kernelPackages = pkgs."linuxPackages_${release.kernel}";
  boot.loader.external = {
    enable = true;
    installHook = "${config.system.build.vpsBoot}/bin/vps-boot";
  };
  boot.initrd.availableKernelModules = [
    "sd_mod"
    "ahci"
    "ata_piix"
    "nvme"
    "xen_blkfront"
  ];
  boot.initrd.supportedFilesystems = [ "ext4" ];
  boot.kernelParams = consoleParams ++ [
    "panic=20"
    "boot.panic_on_fail"
    "systemd.crash_action=reboot"
    "systemd.gpt_auto=0"
  ];
  boot.kernelModules = [ "tcp_bbr" ];
  boot.initrd.systemd.targets.emergency.unitConfig.SuccessAction = "reboot-force";
  boot.initrd.systemd.services.vps-initrd-deadline = {
    wantedBy = [ "sysinit.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig.Type = "simple";
    script = "sleep 420; systemctl reboot --force --force";
  };
  systemd.enableEmergencyMode = false;

  # --- root is empty at every boot; only this list survives ---
  fileSystems."/" = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "mode=755"
      "size=25%"
    ];
  };
  preservation = {
    enable = true;
    preserveAt."/persist" = {
      directories = [
        "/home"
        "/var/log"
        "/var/cache"
        "/var/cron"
        "/var/lib/systemd"
        "/var/lib/tailscale"
        "/var/lib/vps"
        {
          directory = "/var/lib/nixos";
          inInitrd = true;
        }
        {
          directory = "/tmp";
          mode = "1777";
        }
        {
          directory = "/var/tmp";
          mode = "1777";
        }
      ];
      files = [
        {
          file = "/etc/machine-id";
          inInitrd = true;
        }
      ];
    };
  };
  systemd.suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];
  services.journald.settings.Journal = {
    SystemMaxUse = "500M";
    MaxRetentionSec = "1month";
  };
  boot.tmp.cleanOnBoot = true;
  systemd.tmpfiles.rules = [ "d /run/vps 0700 root root" ]; # the whole disk is mounted below it, for root only
  swapDevices = [
    {
      device = "/persist/swapfile";
    }
  ];
  boot.zswap = {
    enable = true;
    compressor = "zstd";
    maxPoolPercent = 25;
    shrinkerEnabled = true;
    dynamicSwap = true;
  };
  services.fstrim.enable = true;
  systemd.services.fstrim.serviceConfig.ExecStart = [
    ""
    "${pkgs.util-linux}/bin/fstrim --verbose --quiet-unsupported /persist"
  ];
  systemd.services.vps-swap = lib.mkIf (!config.boot.isContainer) {
    description = "Size and initialise the persistent swapfile";
    wantedBy = [ "swap.target" ];
    conflicts = [ "shutdown.target" ];
    before = [
      "persist-swapfile.swap"
      "swap.target"
      "shutdown.target"
    ];
    restartIfChanged = false;
    stopIfChanged = false;
    unitConfig = {
      DefaultDependencies = false;
      ConditionPathIsMountPoint = "/persist";
      RequiresMountsFor = "/persist";
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
      ExecStart = "${swap}/bin/vps-swap";
    };
  };
  systemd.services.vps-mthp = lib.mkIf (!config.boot.isContainer) {
    description = "Enable 64 kB multi-size THP on hosts with at least 8 GiB RAM";
    wantedBy = [ "multi-user.target" ];
    unitConfig = {
      ConditionMemory = ">=7G";
      ConditionPathExists = "/sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled";
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${mthp}/bin/vps-mthp";
    };
  };

  # --- /etc is a read-only image, accounts come from here only ---
  system.etc.overlay = {
    enable = true;
    mutable = false;
  };
  services.userborn.enable = true;
  users.mutableUsers = false;
  environment.etc."NIXOS".text = "";
  environment.etc."vps/release".text = release.version;
  environment.etc."profile.d/vps-notices.sh".text = ''
    case $- in
      *i*) ;;
      *) return 0 ;;
    esac
    if [ "$(id -un)" = admin ]; then
      /etc/vps/trial-notice
    fi
    if [ "$(id -u)" -eq 1000 ]; then return 0; fi
    case " $(id -Gn 2>/dev/null) " in
      *" wheel "*) ;;
      *) return 0 ;;
    esac
    if [ -s /run/vps-notices ]; then
      printf '\n'
      cat /run/vps-notices
      printf '\n'
    fi
  '';
  environment.loginShellInit = ''
    . /etc/profile.d/vps-notices.sh
  '';

  # --- network ---
  networking.useNetworkd = true;
  networking.useDHCP = false;
  services.resolved.enable = true;
  networking.hosts = lib.zipAttrs (lib.mapAttrsToList (name: ip: { ${ip} = name; }) settings.hosts);
  systemd.services.vps-uplink = {
    description = "Give networkd the address copied from the old system";
    wantedBy = [ "systemd-networkd.service" ];
    before = [
      "systemd-networkd.service"
      "network-pre.target"
    ];
    wants = [ "network-pre.target" ];
    unitConfig = {
      DefaultDependencies = false;
      RequiresMountsFor = "/persist";
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      NoNewPrivileges = true;
      ExecStart = "${uplink}/bin/vps-uplink";
    };
  };
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "tailscale0" ];
  };
  # Cloud metadata can hold provider credentials: only root may ask for it
  networking.nftables.tables.vps-agents = {
    family = "inet";
    content = ''
      chain output { type filter hook output priority 0; policy accept;
        ip daddr 169.254.169.254 meta skuid != 0 reject
        ip6 daddr fd00:ec2::254 meta skuid != 0 reject
      }'';
  };

  # --- access: SSH only through Tailscale ---
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };
  services.openssh = {
    enable = true;
    openFirewall = false;
    authorizedKeysInHomedir = false;
    hostKeys = [
      {
        path = "/var/lib/vps/ssh/host_ed25519";
        type = "ed25519";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [
        "admin"
        "agent"
      ];
    };
  };
  systemd.oomd = {
    enable = true;
    enableRootSlice = true;
    enableUserSlices = true;
  };
  users.users.admin = {
    isNormalUser = true;
    uid = 1001;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = settings.admin.ssh_keys;
  };
  users.groups.agent.gid = 1000; # `chown $USER:$USER` is in many guides
  users.users.agent = {
    isNormalUser = true;
    uid = 1000;
    group = "agent";
    linger = true;
    openssh.authorizedKeys.keys = settings.admin.ssh_keys;
    extraGroups = lib.optional settings.agents.root "wheel";
    subUidRanges = [
      {
        startUid = 100000;
        count = 65536;
      }
    ];
    subGidRanges = [
      {
        startGid = 100000;
        count = 65536;
      }
    ];
  };
  security.sudo.enable = false;
  security.sudo-rs = {
    enable = true;
    wheelNeedsPassword = false;
    execWheelOnly = true;
  };

  # --- speed ---
  powerManagement.cpuFreqGovernor = lib.mkDefault "performance";
  boot.kernel.sysctl = {
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    "vm.swappiness" = 60;
    "vm.page-cluster" = 0;
    "vm.vfs_cache_pressure" = 50;
    "vm.dirty_background_bytes" = 67108864;
    "vm.dirty_bytes" = 268435456;
    "net.ipv4.tcp_wmem" = "4096 65536 16777216";
    "net.core.rmem_max" = 16777216;
    "net.core.wmem_max" = 16777216;
    "net.ipv4.tcp_mtu_probing" = 1;
    "net.ipv4.tcp_notsent_lowat" = 131072;
    "kernel.kptr_restrict" = 2;
    "kernel.dmesg_restrict" = 1;
    "kernel.unprivileged_bpf_disabled" = 1;
    "net.core.bpf_jit_harden" = 2;
    "kernel.yama.ptrace_scope" = 1;
    "fs.protected_fifos" = 2;
    "fs.protected_regular" = 2;
    "net.ipv4.conf.all.rp_filter" = 2;
    "net.ipv4.conf.default.rp_filter" = 2;
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    "net.ipv4.tcp_syncookies" = 1;
    "fs.inotify.max_user_watches" = 1048576;
    "net.ipv4.ip_unprivileged_port_start" = 80;
  };
  security.pam.loginLimits = [
    {
      domain = "*";
      item = "nofile";
      type = "-";
      value = "524288";
    }
  ];
}
