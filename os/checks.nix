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
  server =
    if pkgs.stdenv.hostPlatform.isAarch64 then
      self.nixosConfigurations.server-aarch64
    else
      self.nixosConfigurations.server;
  badConfig = server.extendModules {
    modules = [
      {
        vps.backup.to = lib.mkForce "rest:https://user:pass@example.com/repo";
      }
    ];
  };
in
{
  behaviour = import ./test.nix { inherit self pkgs; };
  system = server.config.system.build.toplevel;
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
        for d in host tests apt-tables; do
          if [ -d "${scriptFiles}/$d" ]; then find "${scriptFiles}/$d" -name '*.sh' -exec shellcheck -S warning {} +; fi
        done
        shellcheck -s bash -S warning ${scriptFiles}/os/agent/*.sh
        if [ -f "${scriptFiles}/host/install.sh" ]; then
          rendered=install.rendered.sh
          sed \
            -e 's|@SYSTEM_SHA256@|0000000000000000000000000000000000000000000000000000000000000000|g' \
            -e 's|@TOML_SHA256@|0000000000000000000000000000000000000000000000000000000000000000|g' \
            -e 's|@RESTORE_SHA256@|0000000000000000000000000000000000000000000000000000000000000000|g' \
            -e 's|@RELEASE_KEY@|test-key|g' \
            -e 's|@NEED_GB@|1|g' \
            -e 's|@PUB_URL@|http://127.0.0.1:8099|g' \
            -e 's|@ARCH@|x86_64|g' \
            "${scriptFiles}/host/install.sh" > "$rendered"
          if grep -n '@[A-Z0-9_]*@' "$rendered"; then
            echo "install.sh still has an unfilled placeholder: stop" >&2
            exit 1
          fi
          bash -n "$rendered"
          while read -r placeholder; do
            if ! grep -Fq -- "-e \"s|$placeholder|" "${scriptFiles}/host/pack.sh"; then
              echo "pack.sh does not substitute $placeholder: stop" >&2
              exit 1
            fi
          done < <(grep -oE '@[A-Z0-9_]+@' "${scriptFiles}/host/install.sh" | sort -u)
        fi
        touch $out
      '';
}
