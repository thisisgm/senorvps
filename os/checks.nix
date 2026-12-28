# `nix flake check`: the whole system builds, scripts are clean, and a started copy behaves.
{ self, pkgs }: {
  behaviour = import ./test.nix { inherit self pkgs; };
  system = self.nixosConfigurations.server.config.system.build.toplevel;
  scripts = pkgs.runCommandLocal "check-scripts" {
    nativeBuildInputs = [ pkgs.shellcheck ];
  } "shellcheck -s bash -S warning ${./agent}/*.sh; touch $out";
}
