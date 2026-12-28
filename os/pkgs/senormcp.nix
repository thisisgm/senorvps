# Read-only MCP server for SenorVPS skills and server information.
{
  lib,
  stdenvNoCC,
  makeBinaryWrapper,
  python3,
}:
let
  pythonEnv = python3.withPackages (ps: [ ps.pyyaml ]);
in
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
    makeBinaryWrapper ${pythonEnv}/bin/python3 "$out/bin/senormcp" \
      --add-flags "$out/share/senorvps/senormcp.py --skills-dir $out/share/senorvps/skills"
    runHook postInstall
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    ${pythonEnv}/bin/python3 - "$out/bin/senormcp" "$out/share/senorvps/skills" "$out/share/senorvps/senormcp.py" <<'PY'
    import hashlib
    import importlib.util
    import json
    import os
    import subprocess
    import sys
    import tempfile
    import yaml

    server_bin = sys.argv[1]
    skills_dir = sys.argv[2]
    script_path = sys.argv[3]
    expected = [
        "senorvps-browser-and-screens",
        "senorvps-environment",
        "senorvps-services-and-databases",
    ]

    spec = importlib.util.spec_from_file_location("senormcp", script_path)
    senormcp = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(senormcp)
    assert senormcp.yaml is not None, "PyYAML must be available to the server"
    frontmatter_doc = """---
    name: nested-skill
    description: "quoted: value"
    enabled: true
    retries: 3
    ratio: 0.5
    tags:
      - alpha
      - beta
    metadata:
      owner: "platform"
      active: false
      levels: [1, 2, 3]
    # comment inside frontmatter
    nested:
      deep:
        count: 7
        label: ok
    ---
    body
    """
    frontmatter_lines = frontmatter_doc.splitlines()
    closing = frontmatter_lines.index("---", 1)
    yaml_block = "\n".join(frontmatter_lines[1:closing])
    expected_frontmatter = yaml.safe_load(yaml_block)
    parsed_frontmatter = senormcp.parse_frontmatter(frontmatter_doc)
    assert parsed_frontmatter == expected_frontmatter, (
        parsed_frontmatter,
        expected_frontmatter,
    )
    assert parsed_frontmatter["enabled"] is True, parsed_frontmatter
    assert parsed_frontmatter["metadata"]["active"] is False, parsed_frontmatter
    assert parsed_frontmatter["metadata"]["levels"] == [1, 2, 3], parsed_frontmatter
    assert parsed_frontmatter["nested"]["deep"]["count"] == 7, parsed_frontmatter
    dated = senormcp.parse_frontmatter("---\nwhen: 2025-11-25\n---\n")
    assert dated == {"when": "2025-11-25"}, dated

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

    discover = rpc("server/discover")["result"]
    assert discover["resultType"] == "complete", discover
    assert discover["supportedVersions"] == [
        "2026-07-28",
        "2025-11-25",
        "2025-06-18",
        "2025-03-26",
        "2024-11-05",
    ], discover
    assert discover["_meta"]["io.modelcontextprotocol/serverInfo"] == {
        "name": "senormcp",
        "version": "1.0.0",
    }, discover
    assert discover["ttlMs"] == 300000, discover
    assert discover["cacheScope"] == "public", discover
    dcaps = discover["capabilities"]
    assert "resources" in dcaps and "tools" in dcaps, dcaps
    dskill = dcaps["extensions"]["io.modelcontextprotocol/skills"]
    assert dskill["directoryRead"] is False, dcaps

    for bad_method in ("server/discover", "skills/list"):
        bad_version = rpc(
            bad_method,
            {"_meta": {"io.modelcontextprotocol/protocolVersion": "1900-01-01"}},
        )
        assert bad_version["error"]["code"] == -32022, bad_version
        assert "2026-07-28" in bad_version["error"]["data"]["supported"], bad_version
        assert bad_version["error"]["data"]["requested"] == "1900-01-01", bad_version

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
    required_terms = (
        "rg",
        "ast-grep",
        "vips",
        "mold",
        "tokei",
        "agent-browser",
        "senorvps-environment",
    )
    for label, payload in (
        ("server/discover", discover),
        ("initialize", init["result"]),
    ):
        instructions = payload.get("instructions")
        assert isinstance(instructions, str) and instructions.strip(), (
            label,
            instructions,
        )
        for term in required_terms:
            assert term in instructions, (label, term, instructions)

    send({"jsonrpc": "2.0", "method": "notifications/initialized"})
    proc.stdin.write("\n")
    proc.stdin.flush()
    assert rpc("ping")["result"] == {}

    legacy_init = rpc(
        "initialize",
        {
            "protocolVersion": "2025-11-25",
            "capabilities": {},
            "clientInfo": {"name": "senormcp-check", "version": "1"},
        },
    )
    assert legacy_init["result"]["protocolVersion"] == "2025-11-25", legacy_init
    no_version_init = rpc(
        "initialize",
        {
            "capabilities": {},
            "clientInfo": {"name": "senormcp-check", "version": "1"},
        },
    )
    assert no_version_init["result"]["protocolVersion"] == "2026-07-28", no_version_init
    bogus_init = rpc(
        "initialize",
        {
            "protocolVersion": "1900-01-01",
            "capabilities": {},
            "clientInfo": {"name": "senormcp-check", "version": "1"},
        },
    )
    assert bogus_init["result"]["protocolVersion"] == "2026-07-28", bogus_init
    bad_meta_init = rpc(
        "initialize",
        {
            "protocolVersion": "2025-11-25",
            "capabilities": {},
            "clientInfo": {"name": "senormcp-check", "version": "1"},
            "_meta": {
                "io.modelcontextprotocol/protocolVersion": "1900-01-01"
            },
        },
    )
    assert bad_meta_init["error"]["code"] == -32022, bad_meta_init
    assert (
        "2026-07-28" in bad_meta_init["error"]["data"]["supported"]
    ), bad_meta_init
    assert (
        bad_meta_init["error"]["data"]["requested"] == "1900-01-01"
    ), bad_meta_init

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
    assert missing["error"]["code"] == -32602, missing
    skills_traversal = rpc("skills/get", {"uri": "skill://senorvps/../../etc/passwd"})
    assert skills_traversal["error"]["code"] == -32602, skills_traversal
    skills_no_uri = rpc("skills/get", {})
    assert skills_no_uri["error"]["code"] == -32602, skills_no_uri

    resources_result = rpc("resources/list")["result"]
    assert resources_result["resultType"] == "complete", resources_result
    assert resources_result["ttlMs"] == 300000, resources_result
    assert resources_result["cacheScope"] == "public", resources_result
    manifest = resources_result["resources"]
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
            assert read["result"]["resultType"] == "complete", read
            assert read["result"]["ttlMs"] == 300000, read
            assert read["result"]["cacheScope"] == "public", read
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
    assert traversal["error"]["code"] == -32602, traversal
    missing_resource = rpc(
        "resources/read", {"uri": "skill://senorvps/no-such-skill/SKILL.md"}
    )
    assert missing_resource["error"]["code"] == -32602, missing_resource
    resource_no_uri = rpc("resources/read", {})
    assert resource_no_uri["error"]["code"] == -32602, resource_no_uri

    tools_result = rpc("tools/list")["result"]
    assert tools_result["resultType"] == "complete", tools_result
    assert tools_result["ttlMs"] == 300000, tools_result
    assert tools_result["cacheScope"] == "public", tools_result
    tool_names = sorted(tool["name"] for tool in tools_result["tools"])
    assert tool_names == ["server_info", "skill_list", "skill_read"], tool_names

    info_reply = rpc("tools/call", {"name": "server_info", "arguments": {}})
    info_content = info_reply["result"]["content"]
    assert info_reply["result"]["resultType"] == "complete", info_reply
    assert info_reply["result"]["isError"] is False, info_reply
    info = json.loads(info_content[0]["text"])
    for key in ("release", "kernel", "arch", "nproc", "memory", "disk", "tools", "skills"):
        assert key in info, (key, info)
    assert info["skills"] == expected, info["skills"]
    assert isinstance(info["tools"], list), info["tools"]
    assert all(isinstance(item, str) for item in info["tools"]), info["tools"]
    assert info["tools"] == sorted(info["tools"]), info["tools"]

    list_reply = rpc("tools/call", {"name": "skill_list", "arguments": {}})
    assert list_reply["result"]["resultType"] == "complete", list_reply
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
    assert read_reply["result"]["resultType"] == "complete", read_reply
    assert read_reply["result"]["isError"] is False, read_reply
    text = read_reply["result"]["content"][0]["text"]
    assert text.startswith("---\nname: senorvps-environment\n"), text[:80]
    unknown_reply = rpc(
        "tools/call",
        {"name": "skill_read", "arguments": {"name": "../../etc/passwd"}},
    )
    assert unknown_reply["result"]["resultType"] == "complete", unknown_reply
    assert unknown_reply["result"]["isError"] is True, unknown_reply

    def send_raw(line):
        proc.stdin.write(line + "\n")
        proc.stdin.flush()

    surrogate_reply = rpc(
        "tools/call",
        {"name": "skill_read", "arguments": {"name": "\ud800"}},
    )
    assert surrogate_reply["result"]["resultType"] == "complete", surrogate_reply
    assert surrogate_reply["result"]["isError"] is True, surrogate_reply
    assert rpc("ping")["result"] == {}

    send_raw('{"jsonrpc":"2.0","id":' + "9" * 5000 + ',"method":"ping"}')
    big_id_reply = read_response()
    assert big_id_reply["error"]["code"] == -32700, big_id_reply
    assert rpc("ping")["result"] == {}

    send_raw(
        '{"jsonrpc":"2.0","id":1,"method":"ping","params":{"x":'
        + "[" * 1500
        + "]" * 1500
        + "}}"
    )
    deep_reply = read_response()
    assert deep_reply["error"]["code"] == -32700, deep_reply
    assert rpc("ping")["result"] == {}

    proc.stdin.close()
    code = proc.wait(timeout=10)
    assert code == 0, (code, proc.stderr.read())

    with tempfile.TemporaryDirectory() as tmp:
        tskills = os.path.join(tmp, "skills")
        os.makedirs(tskills)
        good_dir = os.path.join(tskills, "good-skill")
        os.makedirs(good_dir)
        with open(os.path.join(good_dir, "SKILL.md"), "w", encoding="utf-8") as handle:
            handle.write("---\nname: good-skill\ndescription: good\n---\nbody\n")
        outside = os.path.join(tmp, "outside-skill")
        os.makedirs(outside)
        with open(os.path.join(outside, "SKILL.md"), "w", encoding="utf-8") as handle:
            handle.write("---\nname: outside-skill\ndescription: outside\n---\nbody\n")
        os.symlink(outside, os.path.join(tskills, "outside-link"))
        os.symlink(tskills, os.path.join(tskills, "self-link"))
        cyclic_dir = os.path.join(tskills, "cyclic-skill")
        os.makedirs(cyclic_dir)
        with open(os.path.join(cyclic_dir, "SKILL.md"), "w", encoding="utf-8") as handle:
            handle.write(
                "---\nname: cyclic-skill\ndescription: cyclic\na: &x\n  self: *x\n---\nbody\n"
            )
        env = dict(os.environ, SENORMCP_SKILLS_DIR=tskills)
        tproc = subprocess.Popen(
            [server_bin],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            env=env,
        )
        tid = [0]

        def tsend(message):
            tproc.stdin.write(json.dumps(message) + "\n")
            tproc.stdin.flush()

        def trpc(method, params=None):
            tid[0] += 1
            message = {"jsonrpc": "2.0", "id": tid[0], "method": method}
            if params is not None:
                message["params"] = params
            tsend(message)
            line = tproc.stdout.readline()
            if not line:
                raise AssertionError("temp server closed stdout early: " + tproc.stderr.read())
            reply = json.loads(line)
            assert reply.get("id") == tid[0], reply
            return reply

        tlisted = trpc("skills/list")["result"]["skills"]
        tnames = sorted(item["frontmatter"]["name"] for item in tlisted)
        assert tnames == ["good-skill"], tnames
        assert tlisted[0]["uri"] == "skill://senorvps/good-skill/SKILL.md", tlisted
        for bad_uri in (
            "skill://senorvps/outside-link/SKILL.md",
            "skill://senorvps/self-link/SKILL.md",
            "skill://senorvps/cyclic-skill/SKILL.md",
        ):
            for method in ("skills/get", "resources/read"):
                reply = trpc(method, {"uri": bad_uri})
                assert reply["error"]["code"] == -32602, (method, bad_uri, reply)
        assert trpc("ping")["result"] == {}
        tproc.stdin.close()
        tcode = tproc.wait(timeout=10)
        terr = tproc.stderr.read()
        assert tcode == 0, (tcode, terr)
        assert "outside-link" in terr and "path escapes skills directory" in terr, terr
        assert "self-link" in terr and "path escapes skills directory" in terr, terr
        assert "cyclic-skill" in terr and "invalid frontmatter" in terr, terr
    print("senormcp install check passed")
    PY
    runHook postInstallCheck
  '';
  meta = {
    description = "Read-only MCP server for SenorVPS skills and server information";
    license = lib.licenses.mit;
    mainProgram = "senormcp";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
