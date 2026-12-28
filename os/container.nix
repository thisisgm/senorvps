# Same system, started as a container: only disk, boot and network are replaced. Used for the agent tasks.
{ lib, ... }:
{
  # the test container itself has only 65536 user numbers to give
  users.users.agent = {
    subUidRanges = lib.mkForce [
      {
        startUid = 2000;
        count = 60000;
      }
    ];
    subGidRanges = lib.mkForce [
      {
        startGid = 2000;
        count = 60000;
      }
    ];
  };
  boot.isContainer = true;
  boot.zswap.enable = lib.mkForce false;
  boot.loader.external.enable = lib.mkForce false;
  preservation.enable = lib.mkForce false;
  swapDevices = lib.mkForce [ ];
  systemd.suppressedSystemUnits = lib.mkForce [ ];
  fileSystems = lib.mkForce { };
  boot.tmp.cleanOnBoot = lib.mkForce false;
  networking.useNetworkd = lib.mkForce false;
  services.resolved.enable = lib.mkForce false;
  networking.useHostResolvConf = lib.mkForce false;
  networking.resolvconf.enable = lib.mkForce false;
  networking.nftables.enable = lib.mkForce false;
  networking.firewall.enable = lib.mkForce false;
  networking.nftables.tables = lib.mkForce { };
  systemd.services.vps-uplink.enable = lib.mkForce false;
  system.etc.overlay.enable = lib.mkForce false;
  system.etc.overlay.mutable = lib.mkForce true;
  services.tailscale.enable = lib.mkForce false;
}
