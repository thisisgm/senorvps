# `nix flake check`: the whole system builds, scripts are clean, and a started copy behaves.
{ self, pkgs }:
let
  inherit (pkgs) lib;
  nixFiles = lib.fileset.toSource {
    root = ./..;
    fileset = lib.fileset.fileFilter (f: f.hasExt "nix") ./..;
  };
  scriptFiles = lib.fileset.toSource {
    root = ./..;
    fileset = lib.fileset.fileFilter (f: f.hasExt "sh") ./..;
  };
  badConfig = self.nixosConfigurations.server.extendModules {
    modules = [
      {
        vps.backup.to = lib.mkForce "rest:https://user:pass@example.com/repo";
      }
    ];
  };
in
{
  behaviour = import ./test.nix { inherit self pkgs; };
  system = self.nixosConfigurations.server.config.system.build.toplevel;
  formatting = pkgs.nixfmt-tree.check nixFiles;
  bad-config =
    if lib.any (a: !a.assertion && lib.hasInfix "backup.to" a.message) badConfig.config.assertions then
      pkgs.runCommandLocal "check-bad-config" { } "touch $out"
    else
      throw "vps.backup.to password guard did not reject a URL holding a password";
  scripts =
    pkgs.runCommandLocal "check-scripts"
      {
        nativeBuildInputs = [ pkgs.shellcheck ];
      }
      ''
        find ${scriptFiles}/host ${scriptFiles}/tests ${scriptFiles}/apt-tables -name '*.sh' -exec shellcheck -S warning {} +
        shellcheck -s bash -S warning ${scriptFiles}/os/agent/*.sh
        touch $out
      '';
}
