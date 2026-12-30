# Starts a copy of the system and checks what agents and people rely on. Runs in `nix flake check`, also where virtual machines are not possible.
{ self, pkgs }:
let
  multiarch = if pkgs.stdenv.hostPlatform.isAarch64 then "aarch64-linux-gnu" else "x86_64-linux-gnu";
in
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
    import time

    def agent(command: str) -> str:
        return server.succeed("runuser -u agent -- env -i HOME=/home/agent USER=agent bash -lc " + shlex.quote("cd; " + command)).strip()

    server.wait_for_unit("multi-user.target")
    with subtest("ordinary paths exist"):
        server.succeed("test -x /bin/sh -a -x /usr/bin/env -a -e /usr/share/zoneinfo/UTC -a -e /usr/lib/${multiarch}/libz.so.1")
        assert "bash" in server.succeed("readlink -f /bin/sh"), "parts of Nix need Bash here"
    with subtest("agent tools"):
        server.wait_for_unit("agent-root.service")
        assert server.succeed("readlink -f /run/current-system/agent/bin/sh").strip().endswith("/bin/dash"), "agent sh is dash"
        assert server.succeed("echo '{\"a\":1}' | /run/current-system/agent/bin/jq -r .a").strip() == "1"
        assert server.succeed("echo '0' | /run/current-system/agent/bin/jq -r 'strftime(\"%Y\")'").strip() == "1970"
    with subtest("settings arrive"):
        assert server.succeed("hostname").strip() == "server"
    with subtest("notices reach admin only"):
        server.succeed("printf 'pending notice\\n' > /run/vps-notices")
        admin_notices = server.succeed("runuser -u admin -- env -i HOME=/tmp USER=admin bash -lic true 2>/dev/null").strip()
        assert "pending notice" in admin_notices, admin_notices
        agent_notices = server.succeed("runuser -u agent -- env -i HOME=/home/agent USER=agent bash -lic true 2>/dev/null").strip()
        assert "pending notice" not in agent_notices, agent_notices
        server.succeed("rm -f /run/vps-notices")
    with subtest("an agent is not root"):
        assert agent("id -un") == "agent"
        server.fail("runuser -u agent -- /run/wrappers/bin/sudo -n true")
        server.fail("runuser -u agent -- cat /etc/shadow")
    with subtest("tools answer"):
        assert agent("echo [3,4] | jq -c 'map(.+1)'") == "[4,5]"
        agent("for t in git rg fd uv bun pnpm gh yq just delta podman gcc cargo-nextest sccache btop secretspec fcb; do $t --version || exit 1; done")
        agent("echo 'int main(){return 0;}' > m.c && gcc m.c -o m && ./m")
    with subtest("fleet health and status"):
        server.succeed("test -e /etc/vps/fleet.json")
        assert "SenorVPS status" in server.succeed("env -i /run/current-system/sw/bin/vps-status")
        server.wait_for_unit("vps-fleet-health.service")
        assert server.succeed("systemctl is-active vps-fleet-health.service").strip() == "active"
        fleet_health_check = """
    import json, urllib.request
    with urllib.request.urlopen("http://127.0.0.1:9108/health", timeout=3) as response:
        assert response.status == 200, response.status
        assert response.headers["Server"] == "senorvps-health", response.headers
        assert response.headers["Connection"] == "close", response.headers
        data = json.loads(response.read().decode("utf-8"))
    assert data["draining"] is False, data
    assert isinstance(data["score"], (int, float)) and data["score"] > 0, data
    """
        server.wait_until_succeeds("python3 -c " + shlex.quote(fleet_health_check))
    with subtest("senormcp and skills"):
        server.succeed("test -e /run/current-system/sw/share/senorvps/skills/senorvps-environment/SKILL.md")
        server.succeed("grep -Fq senormcp /etc/codex/config.toml")
        server.succeed("grep -Fq senormcp /etc/opencode/opencode.json")
        server.succeed("grep -Fq senormcp /etc/claude-code/managed-settings.json")
        mcp_check = """
    import json, subprocess
    p = subprocess.Popen(["/run/current-system/agent/bin/senormcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    def rpc(i, method, params=None):
        msg = {"jsonrpc": "2.0", "id": i, "method": method}
        if method != "initialize":
            if params is None:
                params = {}
            meta = params.setdefault("_meta", {})
            meta.setdefault("io.modelcontextprotocol/protocolVersion", "2026-07-28")
            meta.setdefault("io.modelcontextprotocol/clientCapabilities", {})
        if params is not None:
            msg["params"] = params
        p.stdin.write(json.dumps(msg) + "\\n")
        p.stdin.flush()
        line = p.stdout.readline()
        assert line, method
        out = json.loads(line)
        assert out["id"] == i, out
        return out
    discover = rpc(1, "server/discover")["result"]
    assert discover["resultType"] == "complete", discover
    assert "2026-07-28" in discover["supportedVersions"], discover
    assert discover["_meta"]["io.modelcontextprotocol/serverInfo"]["name"] == "senormcp", discover
    assert isinstance(discover.get("instructions"), str) and discover["instructions"].strip(), discover
    assert discover["ttlMs"] == 300000 and discover["cacheScope"] == "public", discover
    dcaps = discover["capabilities"]
    assert dcaps["extensions"]["io.modelcontextprotocol/skills"]["directoryRead"] is False, dcaps
    bad_discover = rpc(100, "server/discover", {"_meta": {"io.modelcontextprotocol/protocolVersion": "1900-01-01"}})
    assert bad_discover["error"]["code"] == -32022, bad_discover
    assert "2026-07-28" in bad_discover["error"]["data"]["supported"], bad_discover
    assert bad_discover["error"]["data"]["requested"] == "1900-01-01", bad_discover
    bad_skills = rpc(101, "skills/list", {"_meta": {"io.modelcontextprotocol/protocolVersion": "1900-01-01"}})
    assert bad_skills["error"]["code"] == -32022, bad_skills
    assert "2026-07-28" in bad_skills["error"]["data"]["supported"], bad_skills
    assert bad_skills["error"]["data"]["requested"] == "1900-01-01", bad_skills
    init = rpc(2, "initialize", {"protocolVersion": "2026-07-28", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
    assert init["result"]["protocolVersion"] == "2025-11-25", init
    assert isinstance(init["result"].get("instructions"), str) and init["result"]["instructions"].strip(), init
    caps = init["result"]["capabilities"]
    assert "io.modelcontextprotocol/skills" in caps["extensions"], caps
    assert "resources" in caps and "tools" in caps, caps
    legacy = rpc(3, "initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
    assert legacy["result"]["protocolVersion"] == "2025-11-25", legacy
    default_init = rpc(4, "initialize", {"capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
    assert default_init["result"]["protocolVersion"] == "2025-11-25", default_init
    listed = rpc(5, "skills/list")["result"]
    assert listed["resultType"] == "complete" and listed["ttlMs"] == 300000 and listed["cacheScope"] == "public", listed
    skills = listed["skills"]
    assert len(skills) == 4, skills
    skill_list_reply = rpc(6, "tools/call", {"name": "skill_list", "arguments": {}})
    assert skill_list_reply["result"]["resultType"] == "complete", skill_list_reply
    skill_entries = json.loads(skill_list_reply["result"]["content"][0]["text"])
    assert "secrets" in [entry["name"] for entry in skill_entries], skill_entries
    tools = rpc(7, "tools/list")["result"]
    assert tools["resultType"] == "complete" and tools["ttlMs"] == 300000 and tools["cacheScope"] == "public", tools
    assert "fleet_status" in [tool["name"] for tool in tools["tools"]], tools
    resources = rpc(8, "resources/list")["result"]
    assert resources["resultType"] == "complete" and resources["ttlMs"] == 300000 and resources["cacheScope"] == "public", resources
    uri = "skill://senorvps/senorvps-environment/SKILL.md"
    read = rpc(9, "resources/read", {"uri": uri})["result"]
    assert read["resultType"] == "complete" and read["ttlMs"] == 300000 and read["cacheScope"] == "public", read
    text = read["contents"][0]["text"]
    assert "name: senorvps-environment" in text, text[:80]
    next_id = 10
    for method, params in (("skills/get", {"uri": "skill://senorvps/../../etc/passwd"}), ("skills/get", {"uri": "skill://senorvps/missing/SKILL.md"}), ("resources/read", {"uri": "skill://senorvps/../../etc/passwd"}), ("resources/read", {"uri": "skill://senorvps/missing/SKILL.md"}), ("skills/get", {}), ("resources/read", {})):
        bad = rpc(next_id, method, params)
        assert bad["error"]["code"] == -32602, (method, params, bad)
        next_id += 1
    info = rpc(next_id, "tools/call", {"name": "server_info", "arguments": {}})["result"]
    assert info["resultType"] == "complete", info
    assert info.get("isError") is not True, info
    payload = json.loads(info["content"][0]["text"])
    assert "senorvps-environment" in payload["skills"], payload
    assert isinstance(payload["tools"], list), payload
    assert isinstance(payload["incidents"], list), payload
    fleet = rpc(next_id + 1, "tools/call", {"name": "fleet_status", "arguments": {}})["result"]
    assert fleet["resultType"] == "complete", fleet
    assert fleet.get("isError") is not True, fleet
    fleet_payload = json.loads(fleet["content"][0]["text"])
    assert fleet_payload["self"] == "server", fleet_payload
    assert fleet_payload["recommended"] == "server", fleet_payload
    assert [node["peer"] for node in fleet_payload["nodes"]] == ["self"], fleet_payload
    p.stdin.close()
    assert p.wait(timeout=10) == 0
    """
        server.succeed("python3 -c " + shlex.quote(mcp_check))
        user_active = server.succeed("systemctl is-active user@1000.service || true").strip() == "active"
        if user_active:
            for _ in range(20):
                if server.succeed("test -e /home/agent/.agents/skills/senorvps-environment/SKILL.md && echo yes || echo no").strip() == "yes":
                    break
                time.sleep(0.5)
            server.succeed("test -e /home/agent/.agents/skills/senorvps-environment/SKILL.md")
            server.succeed("test -e /home/agent/.claude/skills/senorvps-environment/SKILL.md")
            server.succeed("test -e /home/agent/.codex/skills/senorvps-environment/SKILL.md")
            server.succeed("test -e /home/agent/.config/opencode/skills/senorvps-environment/SKILL.md")
            server.succeed("test -e /home/agent/.pi/agent/skills/senorvps-environment/SKILL.md")
    with subtest("backup and restore"):
        server.succeed("mkdir -p /persist/vps /var/lib/vps /var/cron; touch /persist/vps/server.toml /persist/vps/release.pub; echo kept > /home/agent/note")
        server.succeed("systemctl start restic-backups-server", "restic-server restore latest --target /tmp/r", "grep kept /tmp/r/home/agent/note")
  '';
}
