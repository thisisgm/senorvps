# Starts a copy of the system and checks what agents and people rely on. Runs in `nix flake check`, also where virtual machines are not possible.
{ self, pkgs }:
pkgs.testers.runNixOSTest {
  name = "senorvps";
  node.pkgsReadOnly = false;
  containers.server = {
    imports = [
      self.nixosModules.default
      ./container.nix
    ];
    vps = {
      name = "server";
      admin.ssh_keys = [ "ssh-ed25519 AAAA test" ];
      updates = {
        channel = "http://127.0.0.1:1";
        keys = [ "test-1:AAAA" ];
      };
      backup.to = "/var/backup";
    };
  };
  testScript = ''
    import shlex

    def agent(command: str) -> str:
        return server.succeed("runuser -u agent -- env -i HOME=/home/agent USER=agent bash -lc " + shlex.quote("cd; " + command)).strip()

    server.wait_for_unit("multi-user.target")
    with subtest("ordinary paths exist"):
        server.succeed("test -x /bin/sh -a -x /usr/bin/env -a -e /usr/share/zoneinfo/UTC -a -e /usr/lib/x86_64-linux-gnu/libz.so.1")
        assert "bash" in server.succeed("readlink -f /bin/sh"), "parts of Nix need Bash here"
    with subtest("agent tools"):
        server.wait_for_unit("agent-root.service")
        assert server.succeed("readlink -f /run/current-system/agent/bin/sh").strip().endswith("/bin/dash"), "agent sh is dash"
        assert server.succeed("echo '{\"a\":1}' | /run/current-system/agent/bin/jq -r .a").strip() == "1"
        assert server.succeed("echo '0' | /run/current-system/agent/bin/jq -r 'strftime(\"%Y\")'").strip() == "1970"
    with subtest("settings arrive"):
        assert server.succeed("hostname").strip() == "server"
    with subtest("an agent is not root"):
        assert agent("id -un") == "agent"
        server.fail("runuser -u agent -- /run/wrappers/bin/sudo -n true")
        server.fail("runuser -u agent -- cat /etc/shadow")
    with subtest("tools answer"):
        assert agent("echo [3,4] | jq -c 'map(.+1)'") == "[4,5]"
        agent("for t in git rg fd uv bun pnpm gh yq just delta podman gcc; do $t --version || exit 1; done")
        agent("echo 'int main(){return 0;}' > m.c && gcc m.c -o m && ./m")
    with subtest("backup and restore"):
        server.succeed("mkdir -p /persist/vps /var/lib/vps /var/cron; touch /persist/vps/server.toml /persist/vps/release.pub; echo kept > /home/agent/note")
        server.succeed("systemctl start restic-backups-server", "restic-server restore latest --target /tmp/r", "grep kept /tmp/r/home/agent/note")
  '';
}
