# Private screens for agents: each agent session gets its own display, mouse, keyboard and browser profile, on first use.
# The program itself is pkgs/screens.nix.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  password = pkgs.writeShellApplication {
    name = "vnc-password";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.tigervnc
    ];
    text = ''
      umask 077
      cd ~ || exit 1
      mkdir -p .config/agent
      cd .config/agent || exit 1
      [ ! -s vncpasswd ] || exit 0
      tr -dc 'abcdefghijkmnpqrstuvwxyz23456789' < /dev/urandom | head -c 8 > vnc-password || true
      [ "$(wc -c < vnc-password)" = 8 ]
      vncpasswd -f < vnc-password > passwd.tmp
      mv passwd.tmp vncpasswd
    '';
  };
in
{
  config = {
    environment.etc."agent-shell.sh".source = pkgs.concatText "agent-shell.sh" [
      "${pkgs.vps.screens}/share/agent-screens/agent-shell.sh"
      (pkgs.writeText "shell" config.vps.agent.shell)
    ];
    systemd.user.services.agent-screend = {
      description = "Private screens for agents";
      wantedBy = [ "default.target" ];
      unitConfig.ConditionUser = "agent";
      # what an agent starts on its screen gets the agent's own PATH
      enableDefaultPath = false;
      environment.PATH = "${
        lib.makeBinPath [
          pkgs.tigervnc
          pkgs.openbox
        ]
      }:${lib.replaceStrings [ "$HOME" ] [ "/home/agent" ] config.vps.agent.path}";
      serviceConfig = {
        ExecStartPre = "${password}/bin/vnc-password";
        ExecStart = "${pkgs.vps.screens}/bin/agent-screen daemon";
        Restart = "on-failure";
        RestartSec = 5;
      };
      restartIfChanged = false; # a restart closes the screens that agents use
    };
    systemd.user.slices."agent-screen-" = {
      overrideStrategy = "asDropin";
      sliceConfig = {
        MemoryMax = "6G";
        MemorySwapMax = "1G";
        ManagedOOMMemoryPressure = "kill";
        ManagedOOMMemoryPressureLimit = "60%";
      };
    };
    systemd.tmpfiles.rules = [ "x /tmp/agent-screens" ];

    # Settings of the agents that belong to the server. The agents' own files in home stay the user's.
    environment.etc."claude-code/CLAUDE.md".source = ./agent/manual.md;
    environment.etc."opencode/opencode.json".source = (pkgs.formats.json { }).generate "opencode.json" {
      instructions = [ "/etc/claude-code/CLAUDE.md" ];
      mcp.desktop = {
        type = "local";
        command = [ "/usr/bin/agent-screen-mcp" ];
      };
      mcp.senormcp = {
        type = "local";
        command = [ "/usr/bin/senormcp" ];
      };
    };
    environment.etc."claude-code/managed-settings.json".source =
      (pkgs.formats.json { }).generate "managed-settings.json"
        {
          env = {
            BASH_ENV = "/etc/agent-shell.sh";
            AGENT_AGENT = "claude";
          };
          permissions.allow = [
            "mcp__senormcp__*"
            "mcp__desktop__*"
            "Skill(mcp__senormcp__*)"
          ];
          # bash skips BASH_ENV when a command has a heredoc from Claude; this makes each command read it
          hooks.SessionStart = [
            {
              hooks = [
                {
                  type = "command";
                  command = ''case "$CLAUDE_ENV_FILE" in */session-env/*/sessionstart-hook-*.sh) echo ". /etc/agent-shell.sh" >> "$CLAUDE_ENV_FILE" ;; esac'';
                }
              ];
            }
          ];
        };
    environment.etc."codex/config.toml".source = (pkgs.formats.toml { }).generate "codex.toml" {
      allow_login_shell = false;
      developer_instructions = builtins.readFile ./agent/manual.md;
      mcp_servers.desktop = {
        command = "/usr/bin/agent-screen-mcp";
        default_tools_approval_mode = "approve";
      };
      mcp_servers.senormcp = {
        command = "/usr/bin/senormcp";
        default_tools_approval_mode = "approve";
      };
    };
  };
}
