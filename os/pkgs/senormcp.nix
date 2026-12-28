# Read-only MCP server for SenorVPS skills and server information.
{
  lib,
  stdenvNoCC,
  makeBinaryWrapper,
  python3,
}:
stdenvNoCC.mkDerivation {
  pname = "senormcp";
  version = "1.0.0";
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  nativeBuildInputs = [ makeBinaryWrapper ];
  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin" "$out/share/senorvps"
    install -Dm644 ${./senormcp.py} "$out/share/senorvps/senormcp.py"
    cp -r ${../agent/skills} "$out/share/senorvps/skills"
    chmod -R u+w "$out/share/senorvps/skills"
    makeBinaryWrapper ${python3}/bin/python3 "$out/bin/senormcp" \
      --add-flags "$out/share/senorvps/senormcp.py --skills-dir $out/share/senorvps/skills"
    runHook postInstall
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    ${python3}/bin/python3 - "$out/bin/senormcp" "$out/share/senorvps/skills" <<'PY'
    import hashlib
    import json
    import os
    import subprocess
    import sys

    server_bin = sys.argv[1]
    skills_dir = sys.argv[2]
    expected = [
        "senorvps-browser-and-screens",
        "senorvps-environment",
        "senorvps-services-and-databases",
    ]

    proc = subprocess.Popen(
        [server_bin],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
    )
    counter = 0

    def send(message):
        proc.stdin.write(json.dumps(message) + "\n")
        proc.stdin.flush()

    def read_response():
        line = proc.stdout.readline()
        if not line:
            raise AssertionError("server closed stdout early: " + proc.stderr.read())
        return json.loads(line)

    def rpc(method, params=None):
        global counter
        counter += 1
        message = {"jsonrpc": "2.0", "id": counter, "method": method}
        if params is not None:
            message["params"] = params
        send(message)
        reply = read_response()
        assert reply.get("id") == counter, reply
        return reply

    init = rpc(
        "initialize",
        {
            "protocolVersion": "2026-07-28",
            "capabilities": {},
            "clientInfo": {"name": "senormcp-check", "version": "1"},
        },
    )
    assert init["result"]["protocolVersion"] == "2026-07-28", init
    assert init["result"]["serverInfo"] == {
        "name": "senormcp",
        "version": "1.0.0",
    }, init
    caps = init["result"]["capabilities"]
    assert "resources" in caps and "tools" in caps, caps
    skill_cap = caps["extensions"]["io.modelcontextprotocol/skills"]
    assert skill_cap["directoryRead"] is False, caps

    send({"jsonrpc": "2.0", "method": "notifications/initialized"})
    proc.stdin.write("\n")
    proc.stdin.flush()
    assert rpc("ping")["result"] == {}

    listed = rpc("skills/list")
    result = listed["result"]
    assert result["resultType"] == "complete", result
    assert result["ttlMs"] == 300000 and result["cacheScope"] == "public", result
    skills = result["skills"]
    names = sorted(skill["frontmatter"]["name"] for skill in skills)
    assert names == expected, names
    for skill in skills:
        assert skill["uri"] == "skill://senorvps/" + skill["frontmatter"]["name"] + "/SKILL.md"
        assert isinstance(skill["frontmatter"].get("description"), str)
        assert skill["resources"], skill
        assert any(item["uri"] == skill["uri"] for item in skill["resources"])

    target = next(skill for skill in skills if skill["frontmatter"]["name"] == "senorvps-environment")
    got = rpc("skills/get", {"uri": target["uri"]})
    assert got["result"]["resultType"] == "complete", got
    assert got["result"]["skill"] == target, got
    missing = rpc("skills/get", {"uri": "skill://senorvps/no-such-skill/SKILL.md"})
    assert missing["error"]["code"] == -32002, missing

    manifest = rpc("resources/list")["result"]["resources"]
    manifest_uris = sorted(item["uri"] for item in manifest)
    all_uris = sorted(
        entry["uri"]
        for skill in skills
        for entry in skill["resources"]
    )
    assert manifest_uris == all_uris, (manifest_uris, all_uris)
    for item in manifest:
        assert item["name"] and item["mimeType"] in ("text/markdown", "text/plain"), item

    for skill in skills:
        for entry in skill["resources"]:
            read = rpc("resources/read", {"uri": entry["uri"]})
            contents = read["result"]["contents"]
            assert len(contents) == 1, read
            content = contents[0]
            assert content["uri"] == entry["uri"], content
            assert content["mimeType"] in ("text/markdown", "text/plain"), content
            data = content["text"].encode("utf-8")
            assert len(data) == entry["size"], (entry["uri"], len(data), entry["size"])
            digest = "sha256:" + hashlib.sha256(data).hexdigest()
            assert digest == entry["digest"], (entry["uri"], digest, entry["digest"])
            relpath = entry["uri"][len("skill://senorvps/"):]
            with open(os.path.join(skills_dir, relpath), "rb") as handle:
                actual = handle.read()
            assert data == actual, entry["uri"]

    traversal = rpc("resources/read", {"uri": "skill://senorvps/../../etc/passwd"})
    assert traversal["error"]["code"] == -32002, traversal

    tool_names = sorted(tool["name"] for tool in rpc("tools/list")["result"]["tools"])
    assert tool_names == ["server_info", "skill_list", "skill_read"], tool_names

    info_reply = rpc("tools/call", {"name": "server_info", "arguments": {}})
    info_content = info_reply["result"]["content"]
    assert info_reply["result"]["isError"] is False, info_reply
    info = json.loads(info_content[0]["text"])
    for key in ("release", "kernel", "arch", "nproc", "memory", "disk", "tools", "skills"):
        assert key in info, (key, info)
    assert info["skills"] == expected, info["skills"]

    list_reply = rpc("tools/call", {"name": "skill_list", "arguments": {}})
    assert list_reply["result"]["isError"] is False, list_reply
    skill_list = json.loads(list_reply["result"]["content"][0]["text"])
    assert [entry["name"] for entry in skill_list] == expected, skill_list
    for entry in skill_list:
        assert set(entry) == {"name", "uri", "description"}, entry
        assert entry["uri"].startswith("skill://senorvps/"), entry
        assert entry["description"], entry

    read_reply = rpc(
        "tools/call",
        {"name": "skill_read", "arguments": {"name": "senorvps-environment"}},
    )
    assert read_reply["result"]["isError"] is False, read_reply
    text = read_reply["result"]["content"][0]["text"]
    assert text.startswith("---\nname: senorvps-environment\n"), text[:80]
    unknown_reply = rpc(
        "tools/call",
        {"name": "skill_read", "arguments": {"name": "../../etc/passwd"}},
    )
    assert unknown_reply["result"]["isError"] is True, unknown_reply

    proc.stdin.close()
    code = proc.wait(timeout=10)
    assert code == 0, (code, proc.stderr.read())
    print("senormcp install check passed")
    PY
    runHook postInstallCheck
  '';
  meta = {
    description = "Read-only MCP server for SenorVPS skills and server information";
    license = lib.licenses.mit;
    mainProgram = "senormcp";
    platforms = [ "x86_64-linux" ];
  };
}
