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
  uplink = pkgs.writeShellApplication {
    name = "vps-uplink";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      mkdir -p /run/systemd/network
      cp /persist/vps/network/* /run/systemd/network/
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
      substituters = [ settings.updates.channel ];
      trusted-public-keys = settings.updates.keys;
      always-allow-substitutes = true;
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
      dates = "05:15";
      options = "--delete-older-than 7d";
      persistent = false;
    };
    optimise = {
      automatic = true;
      dates = "05:45";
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
  boot.kernelParams = [
    "console=tty0"
    "console=ttyS0,115200"
    "panic=20"
    "boot.panic_on_fail"
    "systemd.crash_action=reboot"
    "zswap.enabled=1"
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
      size = 1024;
    }
  ];

  # --- /etc is a read-only image, accounts come from here only ---
  system.etc.overlay = {
    enable = true;
    mutable = false;
  };
  services.userborn.enable = true;
  users.mutableUsers = false;
  environment.etc."NIXOS".text = "";
  environment.etc."vps/release".text = release.version;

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
  boot.kernel.sysctl = {
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    "vm.swappiness" = 60;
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
