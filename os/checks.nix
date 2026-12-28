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
  rejectsSetting =
    field: vps:
    lib.any (a: !a.assertion && lib.hasPrefix "server.toml: ${field}" a.message)
      (server.extendModules {
        modules = [ { inherit vps; } ];
      }).config.assertions;
  minimalConfig = server.extendModules {
    modules = [
      {
        vps.updates.channel = lib.mkForce "";
        vps.updates.keys = lib.mkForce [ ];
        vps.backup.to = lib.mkForce "";
      }
    ];
  };
  channelWithoutKeyConfig = server.extendModules {
    modules = [
      {
        vps.updates.channel = lib.mkForce "https://example.com/channel";
        vps.updates.keys = lib.mkForce [ ];
      }
    ];
  };
in
{
  behaviour = import ./test.nix { inherit self pkgs; };
  system = server.config.system.build.toplevel;
  formatting = pkgs.nixfmt-tree.check nixFiles;
  bad-config =
    if
      lib.all (to: rejectsSetting "backup.to" { backup.to = lib.mkForce to; }) [
        "rest:https://user:pass@example.com/repo"
        "sftp:user:pass@example.com:/repo"
        "https://example.com/repo?token=test"
      ]
      && !rejectsSetting "backup.to" { backup.to = lib.mkForce "sftp:user@example.com:/repo"; }
      && lib.all (channel: rejectsSetting "updates.channel" { updates.channel = lib.mkForce channel; }) [
        "https://user@example.com/cache"
        "https://example.com/cache?token=test"
      ]
    then
      pkgs.runCommandLocal "check-bad-config" { } "touch $out"
    else
      throw "vps credential guards did not accept only the expected URLs";
  minimal-config =
    if lib.all (a: a.assertion) minimalConfig.config.assertions then
      builtins.seq minimalConfig.config.system.build.toplevel.drvPath (
        pkgs.runCommandLocal "check-minimal-config" { } "touch $out"
      )
    else
      throw "vps minimal config with empty updates.channel, updates.keys, backup.to did not evaluate cleanly";
  updates-channel-key-guard =
    if
      lib.any (
        a: !a.assertion && lib.hasInfix "updates.channel requires" a.message
      ) channelWithoutKeyConfig.config.assertions
    then
      pkgs.runCommandLocal "check-updates-channel-key-guard" { } "touch $out"
    else
      throw "vps.updates.channel without updates.keys did not get rejected";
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
        if [ -f "${scriptFiles}/install.sh" ]; then
          shellcheck -s bash -S warning "${scriptFiles}/install.sh"
          bash -n "${scriptFiles}/install.sh"
        fi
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
