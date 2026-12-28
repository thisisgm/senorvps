# Every setting of server.toml, with its type. A wrong name or value stops the update before anything is built.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  option = type: description: mkOption { inherit type description; };
  optional =
    type: default: description:
    mkOption { inherit type default description; };
  internal =
    type: default:
    mkOption {
      inherit type default;
      internal = true;
    };
in
{
  options.vps = {
    name = option types.str "Name of the server.";
    timezone = optional types.str "UTC" "Time zone, for example Europe/Berlin.";
    hosts =
      optional (types.attrsOf types.str) { }
        "Names that lead to fixed addresses, as in /etc/hosts.";
    admin.ssh_keys = option (types.nonEmptyListOf types.singleLineStr) "SSH keys that may sign in, as admin and as agent.";
    agents.root = optional types.bool false "Whether agents may use sudo as root.";
    agents.t3_first =
      optional types.str ""
        "Version of T3 Code to install first. It updates itself after that.";
    updates.window =
      optional types.str "04:00"
        "When updates may be installed, as a systemd calendar time.";
    updates.channel = option types.str "Address of the signed releases.";
    updates.keys = option (types.nonEmptyListOf types.singleLineStr) "Public keys that releases must be signed with.";
    backup.at = optional types.str "03:30" "When the daily backup runs, as a systemd calendar time.";
    backup.to = option types.str "Restic repository. Passwords and cloud keys belong in /persist/vps/secrets/backup.env, never here.";

    release = {
      version = internal types.str "0";
      kernel = internal types.str "latest";
      break = internal (types.enum [
        ""
        "ssh"
        "boot"
      ]) ""; # test releases that are broken on purpose
    };
    agent = {
      path = internal types.str "";
      env = internal (types.attrsOf types.str) { };
      shell = internal types.lines "";
    };
  };
  # The settings end up in /nix/store, which every account can read
  config.assertions = [
    {
      assertion = builtins.match ".*://[^/@]*:[^/@]*@.*" config.vps.backup.to == null;
      message = "server.toml: backup.to holds a password that agents could read. Put it in /persist/vps/secrets/backup.env, for example RESTIC_REST_PASSWORD=...";
    }
  ];
}
