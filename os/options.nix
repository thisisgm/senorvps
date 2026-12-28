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
  peerLabel = "[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?";
  peerPort = "[1-9][0-9]{0,3}|[1-5][0-9]{4}|6[0-4][0-9]{3}|65[0-4][0-9]{2}|655[0-2][0-9]|6553[0-5]";
  ipv4Octet = "(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])";
  isValidGroups =
    groups: builtins.all (group: builtins.match "[0-9a-fA-F]{1,4}" group != null) groups;
  isValidIpv4 = address: builtins.match "^${ipv4Octet}(\\.${ipv4Octet}){3}$" address != null;
  isValidIpv6 =
    address:
    builtins.match "[0-9a-fA-F:]+" address != null
    && lib.hasInfix ":" address
    && !lib.hasInfix ":::" address
    && (
      let
        parts = lib.splitString "::" address;
        splitGroups = part: if part == "" then [ ] else lib.splitString ":" part;
      in
      if builtins.length parts == 1 then
        let
          groups = splitGroups address;
        in
        builtins.length groups == 8 && isValidGroups groups
      else if builtins.length parts == 2 then
        let
          left = splitGroups (builtins.elemAt parts 0);
          right = splitGroups (builtins.elemAt parts 1);
        in
        isValidGroups left && isValidGroups right && builtins.length left + builtins.length right <= 7
      else
        false
    );
  isValidHost =
    host:
    if lib.hasPrefix "[" host && lib.hasSuffix "]" host then
      isValidIpv6 (lib.removePrefix "[" (lib.removeSuffix "]" host))
    else if builtins.match "[0-9.]+" host != null then
      isValidIpv4 host
    else
      let
        trimmed = lib.removeSuffix "." host;
        labels = lib.splitString "." trimmed;
      in
      trimmed != ""
      && builtins.stringLength trimmed <= 253
      && builtins.match "${peerLabel}(\\.${peerLabel})*" trimmed != null
      && builtins.match "[0-9]+" (lib.last labels) == null;
  isValidPeer =
    peer:
    if lib.hasPrefix "[" peer then
      let
        match = builtins.match "^([[][0-9a-fA-F:]+[]])(:(${peerPort}))?$" peer;
      in
      match != null && isValidHost (builtins.elemAt match 0)
    else
      let
        match = builtins.match "^([^:]+)(:(${peerPort}))?$" peer;
      in
      match != null && isValidHost (builtins.elemAt match 0);
in
{
  options.vps = {
    name = option (types.strMatching "[a-zA-Z0-9]([a-zA-Z0-9_-]{0,61}[a-zA-Z0-9])?") "Name of the server.";
    timezone = optional types.singleLineStr "UTC" "Time zone, for example Europe/Berlin.";
    hosts =
      optional (types.attrsOf types.singleLineStr) { }
        "Names that lead to fixed addresses, as in /etc/hosts.";
    admin.ssh_keys = option (types.nonEmptyListOf types.singleLineStr) "SSH keys that may sign in, as admin and as agent.";
    agents.root = optional types.bool false "Whether agents may use sudo as root.";
    agents.t3_first =
      optional (types.strMatching "^$|^[0-9]+\\.[0-9]+\\.[0-9]+([.-][a-zA-Z0-9]+)*$") ""
        "Initial T3 Code version to install, or \"\" for the latest release. It updates itself after that.";
    updates.window =
      optional types.singleLineStr "04:00"
        "When updates may be installed, as a systemd calendar time.";
    updates.channel =
      optional (types.strMatching "^$|(https?|file)://[^[:space:]'\"]+") ""
        "Address of the signed releases, or empty to skip automatic updates.";
    updates.keys =
      optional (types.listOf types.singleLineStr) [ ]
        "Public keys that releases must be signed with.";
    updates.max_defer_days =
      optional types.ints.positive 7
        "Maximum days a reboot or T3 restart waits for active agents to go idle.";
    updates.urgent_defer_hours =
      optional types.ints.positive 24
        "Maximum hours an urgent security reboot waits for active agents to go idle.";
    updates.tailscale_expiry_warn_days =
      optional types.ints.positive 14
        "Days before Tailscale node key expiry to warn about in notices and status.";
    backup.at =
      optional types.singleLineStr "03:30"
        "When the daily backup runs, as a systemd calendar time.";
    backup.to =
      optional types.singleLineStr ""
        "Restic repository, or empty to skip automatic backups. Passwords and cloud keys belong in /persist/vps/secrets/backup.env, never here.";
    maintenance.t3_compact_at =
      optional types.singleLineStr "Sun 04:30"
        "When weekly T3 database compaction and cache cleanup runs, as a systemd calendar time.";
    maintenance.t3_retention_days =
      optional types.ints.positive 30
        "Days to keep old provider caches and agent transcripts outside SQLite.";
    maintenance.provider_cache_max_gb =
      optional types.ints.positive 10
        "Maximum gigabytes of disposable provider caches, logs, and old transcripts before oldest items are trimmed.";
    fleet.slot =
      optional (types.ints.between 0 6) 0
        "Stagger slot (1 to 6) to offset default backup, update, compaction, Nix garbage collection, and Nix optimisation times by (slot - 1) hours; 0 keeps defaults.";
    fleet.peers = optional (types.listOf (
      types.addCheck types.singleLineStr isValidPeer
    )) [ ] "Tailscale hostnames or IPs of sibling SenorVPS servers for fleet_status health checks.";
    fleet.health_port =
      optional (types.ints.between 1024 65535) 9108
        "Tailnet-only port for the read-only fleet health JSON endpoint.";

    release = {
      version = internal types.str "0";
      kernel = internal types.str "latest";
      tuned_gcc = internal types.bool false;
      break = internal (types.enum [
        ""
        "ssh"
        "boot"
      ]) ""; # test releases that are broken on purpose
    };
    agent = {
      path = internal types.envVar "";
      env = internal (types.attrsOf types.str) { };
      shell = internal types.lines "";
    };
  };
  # The settings end up in /nix/store, which every account can read
  config.assertions = [
    {
      assertion =
        builtins.match ".*://[^/@]*:[^/@]*@.*|sftp:[^/@]*:[^/@]*@.*|.*[?].*" config.vps.backup.to == null;
      message = "server.toml: backup.to must be free of passwords and query strings. Put credentials in /persist/vps/secrets/backup.env.";
    }
    {
      assertion = builtins.match ".*[@?].*" config.vps.updates.channel == null;
      message = "server.toml: updates.channel must be free of user info and query strings";
    }
    {
      assertion = config.vps.updates.channel == "" || config.vps.updates.keys != [ ];
      message = "server.toml: updates.channel requires at least one public key in updates.keys";
    }
  ];
}
