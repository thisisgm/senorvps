# Test only, added to the copy on the rented server: serves the releases from its own disk, and opens SSH to the internet
# (keys only) so that the test does not depend on Tailscale. Never part of a release.
{ pkgs, ... }: {
  networking.firewall.allowedTCPPorts = [ 22 ];
  systemd.services.bench-releases = {
    wantedBy = [ "multi-user.target" ];
    restartIfChanged = false;
    unitConfig.RequiresMountsFor = "/persist";
    serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8099 --bind 127.0.0.1 --directory /persist/bench/pub";
  };
}
