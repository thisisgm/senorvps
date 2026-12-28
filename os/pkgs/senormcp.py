#!/usr/bin/env python3
"""SenorVPS MCP stdio server: MCP Skills extension and compact read-only tools."""

import argparse
import datetime
import hashlib
import http.server
import ipaddress
import json
import math
import os
import re
import shutil
import socket
import sqlite3
import stat
import sys
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

try:
    import yaml
except ImportError:
    yaml = None

SUPPORTED_PROTOCOLS = (
    "2026-07-28",
    "2025-11-25",
    "2025-06-18",
    "2025-03-26",
    "2024-11-05",
)
DEFAULT_PROTOCOL = "2026-07-28"
SERVER_INFO = {"name": "senormcp", "version": "1.0.0"}
SERVER_INSTRUCTIONS = (
    "Ubuntu-like Bash. Passwordless sudo, dpkg -i, "
    "systemctl --user, /etc/systemd/system. Preinstalled, no which or "
    "server_info probe: rg fd sd ast-grep tokei delta gh lazygit git "
    "shellcheck hyperfine just cargo-nextest sccache btop; Data/text: "
    "jq, sort, diff, wc (fast shims), yq, sqlite3, pdftotext; vips "
    "(vips thumbnail) magick ffmpeg yt-dlp pigz; "
    "node pnpm bun python3 uv go cargo rustc gcc g++ mold kache docker "
    "podman docker-compose; agent-browser (agent-browser skills get "
    "core), Playwright (channel: \"chrome\"), desktop MCP (screen_info "
    "first for logins). Persistent background jobs: systemd-run --user "
    "-d --unit=<name> --expand-environment=no <cmd>. Load skills only "
    "when relevant: senorvps-environment, senorvps-browser-and-screens, "
    "senorvps-services-and-databases. server_info only for live RAM, "
    "disk, CPU count, release version. fleet_status for multi-node "
    "load/drain-aware delegation alongside t3-code. "
    "MCP boundaries: use t3-code MCP for threads, delegation, PRs/CI, projects, "
    "linked environments, and the preview_* browser panel; use desktop MCP "
    "(screen_info first) for visible X11 desktop/login screens; use senormcp only "
    "for host/fleet headroom and OS/service skills."
)
DEFAULT_SKILLS_DIR = "/run/current-system/sw/share/senorvps/skills"
SKILL_PREFIX = "skill://senorvps/"
RESOURCE_TTL_MS = 300000


def server_instructions():
    if os.uname().machine == "aarch64":
        return (
            SERVER_INSTRUCTIONS
            + " apt table installs and auto-installed Chromium are x86_64-only for now. "
            "Native tools and local .deb installs work on arm64."
        )
    return SERVER_INSTRUCTIONS + " Use apt-get install for table packages."


TOOL_NAMES = (
    "rg",
    "fd",
    "sd",
    "ast-grep",
    "jq",
    "yq",
    "sort",
    "diff",
    "wc",
    "delta",
    "just",
    "tokei",
    "vips",
    "magick",
    "ffmpeg",
    "pdftotext",
    "yt-dlp",
    "pigz",
    "sqlite3",
    "shellcheck",
    "hyperfine",
    "cargo-nextest",
    "sccache",
    "btop",
    "kache",
    "mold",
    "gcc",
    "g++",
    "git",
    "node",
    "pnpm",
    "bun",
    "python3",
    "uv",
    "go",
    "cargo",
    "rustc",
    "gh",
    "lazygit",
    "agent-browser",
    "docker",
    "podman",
    "docker-compose",
    "google-chrome",
)

TOOLS = [
    {
        "name": "server_info",
        "description": "Report live release, kernel, architecture, CPU count, free memory, zswap, disk space, and present tools. Call only when you need live resource headroom or release version; preinstalled tools are already listed in server instructions.",
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
    },
    {
        "name": "fleet_status",
        "description": "Read-only multi-node health summary: queries self and configured [fleet] peers, ranks non-draining nodes by score, and names the recommended node for load- and drain-aware delegation.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "timeout_ms": {
                    "type": "integer",
                    "minimum": 200,
                    "maximum": 5000,
                    "default": 1500,
                }
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "skill_list",
        "description": "List installed SenorVPS skills (senorvps-environment, senorvps-browser-and-screens, senorvps-services-and-databases). Usually unnecessary when you already know the skill name for skill_read.",
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
    },
    {
        "name": "skill_read",
        "description": "Read SKILL.md for a SenorVPS skill: senorvps-environment, senorvps-browser-and-screens, or senorvps-services-and-databases.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "name": {
                    "type": "string",
                    "description": "Skill directory name, for example senorvps-environment.",
                }
            },
            "required": ["name"],
            "additionalProperties": False,
        },
    },
]


class RpcError(Exception):
    def __init__(self, code, message, data=None):
        super().__init__(message)
        self.code = code
        self.message = message
        self.data = data


class ResourceNotFound(RpcError):
    def __init__(self, message="Resource not found"):
        super().__init__(-32002, message)


def _parse_scalar(raw):
    value = raw.strip()
    if len(value) >= 2 and value[0] == value[-1] == '"':
        try:
            decoded = json.loads(value)
        except json.JSONDecodeError:
            return value[1:-1]
        return decoded if isinstance(decoded, str) else value[1:-1]
    if len(value) >= 2 and value[0] == value[-1] == "'":
        return value[1:-1].replace("''", "'")
    return value


def _split_inline_list(body):
    items = []
    current = []
    quote = None
    escaped = False
    for char in body:
        if escaped:
            current.append(char)
            escaped = False
            continue
        if quote == '"' and char == "\\":
            current.append(char)
            escaped = True
            continue
        if quote is not None:
            current.append(char)
            if char == quote:
                quote = None
            continue
        if char in ("'", '"'):
            quote = char
            current.append(char)
        elif char == ",":
            items.append(_parse_scalar("".join(current)))
            current = []
        else:
            current.append(char)
    tail = "".join(current).strip()
    if tail:
        items.append(_parse_scalar(tail))
    return items


def _yaml_key(key):
    if isinstance(key, str):
        return key
    if isinstance(key, (datetime.date, datetime.datetime)):
        return key.isoformat()
    if isinstance(key, bool):
        return "true" if key else "false"
    if key is None:
        return "null"
    return str(key)


def _server_capabilities():
    return {
        "resources": {},
        "tools": {},
        "extensions": {
            "io.modelcontextprotocol/skills": {
                "directoryRead": False,
            }
        },
    }


def _normalize_yaml_value(value, seen=None):
    if seen is None:
        seen = set()
    if value is None or isinstance(value, (bool, int, float, str)):
        return value
    if isinstance(value, (dict, list, tuple)):
        marker = id(value)
        if marker in seen:
            raise ValueError("cyclic YAML frontmatter")
        seen.add(marker)
        try:
            if isinstance(value, dict):
                return {
                    _yaml_key(key): _normalize_yaml_value(item, seen)
                    for key, item in value.items()
                }
            return [_normalize_yaml_value(item, seen) for item in value]
        finally:
            seen.remove(marker)
    if isinstance(value, (datetime.date, datetime.datetime)):
        return value.isoformat()
    return str(value)


def _parse_frontmatter_stdlib(lines, end):
    result = {}
    current_key = None
    index = 1
    while index < end:
        line = lines[index]
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            index += 1
            continue
        if stripped.startswith("- ") and current_key is not None:
            if not isinstance(result.get(current_key), list):
                result[current_key] = []
            result[current_key].append(_parse_scalar(stripped[2:]))
            index += 1
            continue
        match = re.match(r"^([A-Za-z0-9_.-]+)\s*:(.*)$", line)
        if not match:
            index += 1
            continue
        key = match.group(1)
        rest = match.group(2).strip()
        current_key = key
        if rest == "":
            result[key] = ""
        elif rest in ("|", "|-", "|+", ">", ">-", ">+"):
            block = []
            probe = index + 1
            while probe < end:
                candidate = lines[probe]
                if candidate.strip() and not candidate.startswith((" ", "\t")):
                    break
                block.append(candidate)
                probe += 1
            indents = [
                len(item) - len(item.lstrip(" \t"))
                for item in block
                if item.strip()
            ]
            trim = min(indents) if indents else 0
            cleaned = [
                item[trim:] if item.strip() else "" for item in block
            ]
            if rest.startswith(">"):
                result[key] = " ".join(
                    part.strip() for part in cleaned if part.strip()
                )
            else:
                result[key] = "\n".join(cleaned).rstrip("\n")
            index = probe
            continue
        elif rest.startswith("[") and rest.endswith("]"):
            result[key] = _split_inline_list(rest[1:-1])
        else:
            result[key] = _parse_scalar(rest)
        index += 1
    return result


def parse_frontmatter(text):
    lines = text.splitlines()
    if not lines or lines[0].lstrip("\ufeff").strip() != "---":
        return {}
    end = None
    for index in range(1, len(lines)):
        if lines[index].strip() == "---":
            end = index
            break
    if end is None:
        return {}
    block = "\n".join(lines[1:end])
    if yaml is not None:
        try:
            data = yaml.safe_load(block)
            if data is None:
                return {}
            if not isinstance(data, dict):
                return None
            return _normalize_yaml_value(data)
        except (yaml.YAMLError, RecursionError, ValueError):
            return None
    try:
        return _parse_frontmatter_stdlib(lines, end)
    except RecursionError:
        return None


def _mime_type(relpath):
    lowered = relpath.lower()
    if lowered.endswith(".md") or lowered.endswith(".markdown"):
        return "text/markdown"
    return "text/plain"


def _within(base, path):
    try:
        return os.path.commonpath([base, path]) == base
    except ValueError:
        return False


def _skill_files(skill_dir):
    base = os.path.realpath(skill_dir)
    files = []
    for root, dirs, names in os.walk(skill_dir, followlinks=False):
        kept_dirs = []
        for name in sorted(dirs):
            candidate = os.path.join(root, name)
            if os.path.islink(candidate):
                target = os.path.realpath(candidate)
                if not _within(base, target):
                    continue
                continue
            kept_dirs.append(name)
        dirs[:] = kept_dirs
        for name in sorted(names):
            candidate = os.path.join(root, name)
            if os.path.islink(candidate):
                target = os.path.realpath(candidate)
                if not _within(base, target):
                    continue
                if not os.path.isfile(candidate):
                    continue
            else:
                info = os.lstat(candidate)
                if not stat.S_ISREG(info.st_mode):
                    continue
            relpath = os.path.relpath(candidate, skill_dir).replace(os.sep, "/")
            if (
                not relpath
                or relpath == ".."
                or relpath.startswith("../")
                or relpath.startswith("/")
            ):
                raise ValueError("unsafe skill path: " + candidate)
            files.append((relpath, candidate))
    files.sort(key=lambda item: item[0])
    return files


class Catalog:
    def __init__(self, skills_dir):
        self.skills_dir = skills_dir
        self.skills = []
        self.by_name = {}
        self.by_entry_uri = {}
        self.resources = []
        self.by_uri = {}
        self._load()

    def _load(self):
        if not self.skills_dir or not os.path.isdir(self.skills_dir):
            return
        root_real = os.path.realpath(self.skills_dir)
        try:
            entries = sorted(os.listdir(self.skills_dir))
        except OSError as error:
            print(
                "senormcp: cannot read skills directory %s: %s"
                % (self.skills_dir, error),
                file=sys.stderr,
            )
            return
        for name in entries:
            entry_path = os.path.join(self.skills_dir, name)
            skill_real = os.path.realpath(entry_path)
            if skill_real == root_real or not _within(root_real, skill_real):
                print(
                    "senormcp: skipping skill %s: path escapes skills directory"
                    % name,
                    file=sys.stderr,
                )
                continue
            skill_md = os.path.join(skill_real, "SKILL.md")
            if not os.path.isdir(skill_real) or not os.path.isfile(skill_md):
                continue
            try:
                files = _skill_files(skill_real)
            except (OSError, ValueError) as error:
                print(
                    "senormcp: skipping skill %s: %s" % (name, error),
                    file=sys.stderr,
                )
                continue
            base = skill_real
            manifest = []
            file_map = {}
            entry_text = None
            for relpath, path in files:
                try:
                    with open(path, "rb") as handle:
                        data = handle.read()
                except OSError as error:
                    print(
                        "senormcp: skipping skill %s: %s" % (name, error),
                        file=sys.stderr,
                    )
                    manifest = []
                    break
                digest = "sha256:" + hashlib.sha256(data).hexdigest()
                uri = SKILL_PREFIX + name + "/" + relpath
                mime = _mime_type(relpath)
                manifest.append(
                    {"uri": uri, "digest": digest, "size": len(data)}
                )
                file_map[uri] = {
                    "path": path,
                    "base": base,
                    "digest": digest,
                    "size": len(data),
                    "mime": mime,
                }
                if relpath == "SKILL.md":
                    try:
                        entry_text = data.decode("utf-8")
                    except UnicodeDecodeError:
                        print(
                            "senormcp: skipping skill %s: SKILL.md is not UTF-8"
                            % name,
                            file=sys.stderr,
                        )
                        manifest = []
                        break
            if not manifest or entry_text is None:
                continue
            entry_uri = SKILL_PREFIX + name + "/SKILL.md"
            if entry_uri not in file_map:
                continue
            frontmatter = parse_frontmatter(entry_text)
            if frontmatter is None:
                print(
                    "senormcp: skipping skill %s: invalid frontmatter" % name,
                    file=sys.stderr,
                )
                continue
            skill = {
                "name": name,
                "uri": entry_uri,
                "frontmatter": frontmatter,
                "resources": manifest,
            }
            skill["_files"] = file_map
            self.skills.append(skill)
            self.by_name[name] = skill
            self.by_entry_uri[entry_uri] = skill
            for item in manifest:
                self.resources.append(item)
                self.by_uri[item["uri"]] = dict(
                    file_map[item["uri"]], skill=name, uri=item["uri"]
                )

    def public_skill(self, skill):
        return {
            "uri": skill["uri"],
            "frontmatter": skill["frontmatter"],
            "resources": skill["resources"],
        }

    def read_resource(self, uri):
        if not isinstance(uri, str):
            raise RpcError(-32602, "Invalid params")
        meta = self.by_uri.get(uri)
        if meta is None:
            raise RpcError(-32602, "Invalid params")
        path = meta["path"]
        if not _within(meta["base"], os.path.realpath(path)):
            raise ResourceNotFound("Resource is outside its skill directory")
        try:
            with open(path, "rb") as handle:
                data = handle.read()
        except OSError as error:
            raise ResourceNotFound("Resource could not be read: " + str(error))
        digest = "sha256:" + hashlib.sha256(data).hexdigest()
        if len(data) != meta["size"] or digest != meta["digest"]:
            raise ResourceNotFound("Resource changed since it was indexed")
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            raise ResourceNotFound("Resource is not UTF-8 text")
        return meta["mime"], text


def _read_text_file(path, limit=None):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            data = handle.read(limit) if limit is not None else handle.read()
        return data.strip() if data else data
    except OSError:
        return None


def _memory_summary():
    wanted = {
        "MemTotal": "mem_total_kb",
        "MemAvailable": "mem_available_kb",
        "MemFree": "mem_free_kb",
        "SwapTotal": "swap_total_kb",
        "SwapFree": "swap_free_kb",
    }
    memory = {}
    try:
        with open("/proc/meminfo", "r", encoding="utf-8", errors="replace") as handle:
            for line in handle:
                if ":" not in line:
                    continue
                key, rest = line.split(":", 1)
                name = wanted.get(key)
                if name is None:
                    continue
                fields = rest.strip().split()
                if fields:
                    try:
                        memory[name] = int(fields[0])
                    except ValueError:
                        pass
    except OSError:
        pass
    zswap = {}
    zswap_dir = "/sys/module/zswap/parameters"
    try:
        for name in sorted(os.listdir(zswap_dir)):
            data = _read_text_file(os.path.join(zswap_dir, name), limit=256)
            if data is not None:
                zswap[name] = data
    except OSError:
        pass
    memory["zswap"] = zswap
    return memory


def _disk_summary():
    result = {}
    for mount in ("/", "/persist"):
        try:
            usage = shutil.disk_usage(mount)
        except OSError:
            result[mount] = None
        else:
            result[mount] = {
                "total": usage.total,
                "used": usage.used,
                "free": usage.free,
            }
    return result


def _cpu_count():
    try:
        return len(os.sched_getaffinity(0))
    except (AttributeError, OSError):
        return os.cpu_count() or 0


_ALLOWED_IPV4_NETWORKS = (
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("100.64.0.0/10"),
)
_ALLOWED_IPV6_NETWORKS = (
    ipaddress.ip_network("::1/128"),
    ipaddress.ip_network("fd7a:115c:a1e0::/48"),
)


def is_allowed_client_ip(addr: str) -> bool:
    if not isinstance(addr, str):
        return False
    try:
        ip = ipaddress.ip_address(addr)
    except ValueError:
        return False
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
        ip = ip.ipv4_mapped
    if isinstance(ip, ipaddress.IPv4Address):
        return any(ip in network for network in _ALLOWED_IPV4_NETWORKS)
    return any(ip in network for network in _ALLOWED_IPV6_NETWORKS)


def load_fleet_config(path=None):
    cfg_path = path or os.environ.get("SENORVPS_FLEET_CONFIG", "/etc/vps/fleet.json")
    config = {
        "name": socket.gethostname() or "unknown",
        "slot": 0,
        "health_port": 9108,
        "peers": [],
    }
    try:
        with open(cfg_path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return config
    if not isinstance(data, dict):
        return config
    name = data.get("name")
    if isinstance(name, str) and name.strip():
        config["name"] = name.strip()
    slot = data.get("slot")
    if isinstance(slot, int) and not isinstance(slot, bool):
        config["slot"] = max(0, min(6, slot))
    port = data.get("health_port")
    if isinstance(port, int) and not isinstance(port, bool) and 1 <= port <= 65535:
        config["health_port"] = port
    peers = data.get("peers")
    if isinstance(peers, list):
        config["peers"] = [
            peer.strip()
            for peer in peers
            if isinstance(peer, str) and peer.strip()
        ]
    return config


def _load_average():
    data = _read_text_file("/proc/loadavg", limit=256)
    values = []
    if data:
        for field in data.split()[:2]:
            try:
                values.append(float(field))
            except ValueError:
                values.append(0.0)
    while len(values) < 2:
        values.append(0.0)
    return values[0], values[1]


def _read_meminfo():
    values = {}
    try:
        with open("/proc/meminfo", "r", encoding="utf-8", errors="replace") as handle:
            for line in handle:
                if ":" not in line:
                    continue
                key, rest = line.split(":", 1)
                fields = rest.strip().split()
                if not fields:
                    continue
                try:
                    values[key] = int(fields[0])
                except ValueError:
                    pass
    except OSError:
        pass
    return values


def _statvfs_free_gb(path, fallback=None):
    try:
        stats = os.statvfs(path)
    except OSError:
        if fallback is None:
            return 0.0
        try:
            stats = os.statvfs(fallback)
        except OSError:
            return 0.0
    return round((stats.f_bavail * stats.f_frsize) / (1024.0 ** 3), 2)


def _active_runs():
    db_path = os.environ.get("SENORVPS_T3_DB")
    if not db_path:
        db_path = os.path.expanduser("~/.t3/userdata/statev2.sqlite")
    if not db_path or not os.path.isfile(db_path):
        return 0
    encoded = urllib.parse.quote(os.path.abspath(db_path), safe="/")
    uri = "file:" + encoded + "?mode=ro"
    try:
        connection = sqlite3.connect(uri, uri=True, timeout=0.5)
        try:
            row = connection.execute(
                "SELECT COUNT(*) FROM orchestration_thread_sessions "
                "WHERE status IN ('starting','running','waiting')"
            ).fetchone()
        finally:
            connection.close()
    except (sqlite3.Error, OSError):
        return 0
    if not row or not isinstance(row[0], int):
        return 0
    return max(0, row[0])


def _drain_state():
    update_dir = os.environ.get("SENORVPS_UPDATE_DIR") or "/persist/vps/update"
    rebooting_file = (
        os.environ.get("SENORVPS_REBOOTING_FILE") or "/run/vps-rebooting"
    )
    if os.path.exists(rebooting_file):
        return True, "rebooting"
    if os.path.exists(os.path.join(update_dir, "reboot-pending")):
        return True, "reboot-pending"
    if os.path.exists(os.path.join(update_dir, "t3-pending")):
        return True, "t3-pending"
    return False, None


def collect_local_health(fleet_cfg=None):
    if not isinstance(fleet_cfg, dict):
        fleet_cfg = load_fleet_config()
    name = fleet_cfg.get("name")
    if not isinstance(name, str) or not name:
        name = socket.gethostname() or "unknown"
    slot = fleet_cfg.get("slot", 0)
    if isinstance(slot, bool) or not isinstance(slot, int):
        slot = 0
    slot = max(0, min(6, slot))
    load1, load5 = _load_average()
    nproc = os.cpu_count() or 1
    meminfo = _read_meminfo()
    mem_total_mb = round(meminfo.get("MemTotal", 0) / 1024.0, 1)
    mem_avail_mb = round(meminfo.get("MemAvailable", 0) / 1024.0, 1)
    swap_used_mb = round(
        max(0, meminfo.get("SwapTotal", 0) - meminfo.get("SwapFree", 0))
        / 1024.0,
        1,
    )
    disk_persist_free_gb = _statvfs_free_gb("/persist", fallback="/")
    disk_tmp_free_gb = _statvfs_free_gb("/tmp")
    active_runs = _active_runs()
    draining, drain_reason = _drain_state()
    if draining:
        score = 0.0
    else:
        cpu = max(0.0, 1.0 - load1 / max(nproc, 1))
        mem = mem_avail_mb / max(mem_total_mb, 1.0)
        dp = min(1.0, disk_persist_free_gb / 20.0)
        dt = min(1.0, disk_tmp_free_gb / 2.0)
        raw = (
            40.0 * cpu
            + 35.0 * mem
            + 15.0 * dp
            + 10.0 * dt
            - 5.0 * min(active_runs, 6)
        )
        score = round(min(100.0, max(0.0, raw)), 1)
    return {
        "name": name,
        "release": _read_text_file("/etc/vps/release", limit=256),
        "arch": os.uname().machine,
        "slot": slot,
        "load1": load1,
        "load5": load5,
        "nproc": nproc,
        "mem_total_mb": mem_total_mb,
        "mem_avail_mb": mem_avail_mb,
        "swap_used_mb": swap_used_mb,
        "disk_persist_free_gb": disk_persist_free_gb,
        "disk_tmp_free_gb": disk_tmp_free_gb,
        "active_runs": active_runs,
        "draining": draining,
        "drain_reason": drain_reason,
        "score": score,
    }


class _HealthRequestHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 2.0

    def log_message(self, format, *args):
        return

    def __getattr__(self, name):
        if name.startswith("do_"):
            return self._handle_health_request
        raise AttributeError(name)

    def _respond(self, status, payload, head_only=False, extra_headers=None):
        body = json.dumps(
            payload, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if extra_headers:
            for key, value in extra_headers.items():
                self.send_header(key, value)
        self.end_headers()
        if not head_only:
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def _handle_health_request(self):
        head_only = self.command == "HEAD"
        if not is_allowed_client_ip(self.client_address[0]):
            self._respond(
                403, {"error": "forbidden"}, head_only=head_only
            )
            return
        if self.command not in ("GET", "HEAD"):
            self._respond(
                405,
                {"error": "method not allowed"},
                extra_headers={"Allow": "GET, HEAD"},
            )
            return
        path = urllib.parse.urlsplit(self.path).path
        if path != "/health":
            self._respond(404, {"error": "not found"}, head_only=head_only)
            return
        self._respond(200, collect_local_health(), head_only=head_only)


class _HealthHTTPServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True
    request_queue_size = 32


class _DualStackHealthHTTPServer(_HealthHTTPServer):
    address_family = socket.AF_INET6

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


def _create_health_server(host, port):
    if host:
        return _HealthHTTPServer((host, port), _HealthRequestHandler)
    if socket.has_ipv6:
        try:
            return _DualStackHealthHTTPServer(
                ("::", port), _HealthRequestHandler
            )
        except OSError:
            pass
    return _HealthHTTPServer(("0.0.0.0", port), _HealthRequestHandler)


def serve_health(host, port):
    server = _create_health_server(host, port)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


def _fetch_health_json(url, timeout_s):
    with urllib.request.urlopen(url, timeout=timeout_s) as response:
        raw = response.read(65537)
    if len(raw) > 65536:
        raise ValueError("health response too large")
    data = json.loads(raw.decode("utf-8"))
    if not isinstance(data, dict):
        raise ValueError("health response is not a JSON object")
    name = data.get("name")
    score = data.get("score")
    draining = data.get("draining")
    if not isinstance(name, str):
        raise ValueError("health response has invalid name")
    if isinstance(score, bool) or not isinstance(score, (int, float)):
        raise ValueError("health response has invalid score")
    if not math.isfinite(float(score)):
        raise ValueError("health response has invalid score")
    if not isinstance(draining, bool):
        raise ValueError("health response has invalid draining")
    return data


def fleet_status(timeout_ms=1500):
    if isinstance(timeout_ms, bool) or not isinstance(timeout_ms, int):
        timeout_ms = 1500
    timeout_ms = max(200, min(5000, timeout_ms))
    timeout_s = timeout_ms / 1000.0
    fleet_cfg = load_fleet_config()
    self_name = fleet_cfg["name"]
    port = fleet_cfg["health_port"]
    targets = [("self", "http://127.0.0.1:%d/health" % port)]
    for peer in fleet_cfg["peers"]:
        if ":" in peer:
            url = "http://%s/health" % peer
        else:
            url = "http://%s:%d/health" % (peer, port)
        targets.append((peer, url))
    max_workers = min(8, max(1, len(targets)))
    nodes = []
    unreachable = []
    with ThreadPoolExecutor(max_workers=max_workers) as executor:
        futures = [
            (label, executor.submit(_fetch_health_json, url, timeout_s))
            for label, url in targets
        ]
        for label, future in futures:
            try:
                data = future.result()
            except Exception:
                data = None
            if data is None:
                if label == "self":
                    nodes.append(collect_local_health(fleet_cfg))
                else:
                    unreachable.append(label)
            else:
                nodes.append(data)
    nodes.sort(key=lambda node: node["name"])
    nodes.sort(
        key=lambda node: (not node["draining"], float(node["score"])),
        reverse=True,
    )
    recommended = None
    for node in nodes:
        if not node["draining"]:
            recommended = node["name"]
            break
    return {
        "self": self_name,
        "recommended": recommended,
        "nodes": nodes,
        "unreachable": unreachable,
    }


def server_info(catalog):
    uname = os.uname()
    tools = sorted(name for name in TOOL_NAMES if shutil.which(name))
    fleet_cfg = load_fleet_config()
    health = collect_local_health(fleet_cfg)
    info = {
        "release": _read_text_file("/etc/vps/release", limit=256),
        "kernel": uname.release,
        "arch": uname.machine,
        "nproc": _cpu_count(),
        "memory": _memory_summary(),
        "disk": _disk_summary(),
        "disk_tmp_free_gb": health["disk_tmp_free_gb"],
        "draining": health["draining"],
        "drain_reason": health["drain_reason"],
        "active_runs": health["active_runs"],
        "score": health["score"],
        "fleet_slot": fleet_cfg["slot"],
        "fleet_peers": fleet_cfg["peers"],
        "tools": tools,
        "skills": sorted(catalog.by_name),
    }
    return json.dumps(info, sort_keys=True, separators=(",", ":"))


def _text_result(text, is_error=False):
    return {
        "content": [{"type": "text", "text": text}],
        "isError": bool(is_error),
        "resultType": "complete",
    }


def call_tool(catalog, name, arguments):
    if name == "server_info":
        return _text_result(server_info(catalog))
    if name == "fleet_status":
        timeout_ms = arguments.get("timeout_ms", 1500)
        if isinstance(timeout_ms, bool) or not isinstance(timeout_ms, int):
            return _text_result("timeout_ms must be an integer", True)
        if timeout_ms < 200 or timeout_ms > 5000:
            return _text_result("timeout_ms must be between 200 and 5000", True)
        payload = fleet_status(timeout_ms)
        return _text_result(
            json.dumps(payload, sort_keys=True, separators=(",", ":"))
        )
    if name == "skill_list":
        entries = []
        for skill in sorted(catalog.skills, key=lambda item: item["name"]):
            description = skill["frontmatter"].get("description", "")
            if not isinstance(description, str):
                description = str(description)
            entries.append(
                {
                    "name": skill["name"],
                    "uri": skill["uri"],
                    "description": description,
                }
            )
        return _text_result(json.dumps(entries, separators=(",", ":")))
    if name == "skill_read":
        skill_name = arguments.get("name")
        if not isinstance(skill_name, str) or not skill_name:
            return _text_result("Missing skill name", True)
        skill = catalog.by_name.get(skill_name)
        if skill is None:
            return _text_result("Unknown skill: " + skill_name, True)
        try:
            _mime, text = catalog.read_resource(skill["uri"])
        except RpcError as error:
            return _text_result(error.message, True)
        return _text_result(text)
    raise RpcError(-32602, "Unknown tool: " + str(name))


def handle_request(message, catalog):
    if not isinstance(message, dict):
        return _error(None, -32600, "Invalid Request")
    has_id = "id" in message
    request_id = message.get("id")
    if has_id and not (
        request_id is None
        or isinstance(request_id, str)
        or (isinstance(request_id, int) and not isinstance(request_id, bool))
    ):
        return _error(None, -32600, "Invalid Request")
    method = message.get("method")
    if message.get("jsonrpc") != "2.0" or not isinstance(method, str):
        if has_id:
            return _error(request_id, -32600, "Invalid Request")
        return _error(None, -32600, "Invalid Request")
    params = message.get("params", {})
    if params is None:
        params = {}
    if not isinstance(params, dict):
        if not has_id:
            return None
        return _error(request_id, -32602, "Invalid params")
    try:
        result = dispatch(method, params, catalog)
    except RpcError as error:
        if not has_id:
            return None
        return _error(request_id, error.code, error.message, error.data)
    except Exception as error:  # Keep server alive on unexpected failures.
        print("senormcp: internal error: %s" % (error,), file=sys.stderr)
        if not has_id:
            return None
        return _error(request_id, -32603, "Internal error")
    if not has_id:
        return None
    return {"jsonrpc": "2.0", "id": request_id, "result": result}


def dispatch(method, params, catalog):
    if isinstance(params, dict):
        meta = params.get("_meta")
        if isinstance(meta, dict) and "io.modelcontextprotocol/protocolVersion" in meta:
            req_ver = meta["io.modelcontextprotocol/protocolVersion"]
            if not isinstance(req_ver, str) or req_ver not in SUPPORTED_PROTOCOLS:
                raise RpcError(
                    -32022,
                    "Unsupported protocol version",
                    data={
                        "supported": list(SUPPORTED_PROTOCOLS),
                        "requested": req_ver,
                    },
                )
    if method == "initialize":
        protocol = params.get("protocolVersion", DEFAULT_PROTOCOL)
        if not isinstance(protocol, str):
            raise RpcError(-32602, "Invalid params")
        if protocol not in SUPPORTED_PROTOCOLS:
            protocol = DEFAULT_PROTOCOL
        return {
            "protocolVersion": protocol,
            "capabilities": _server_capabilities(),
            "serverInfo": dict(SERVER_INFO),
            "instructions": server_instructions(),
        }
    if method == "server/discover":
        return {
            "resultType": "complete",
            "supportedVersions": list(SUPPORTED_PROTOCOLS),
            "capabilities": _server_capabilities(),
            "instructions": server_instructions(),
            "_meta": {
                "io.modelcontextprotocol/serverInfo": dict(SERVER_INFO),
            },
            "ttlMs": RESOURCE_TTL_MS,
            "cacheScope": "public",
        }
    if method in ("notifications/initialized", "notifications/cancelled"):
        return {}
    if method == "ping":
        return {}
    if method == "skills/list":
        return {
            "resultType": "complete",
            "skills": [catalog.public_skill(skill) for skill in catalog.skills],
            "ttlMs": RESOURCE_TTL_MS,
            "cacheScope": "public",
        }
    if method == "skills/get":
        uri = params.get("uri")
        if not isinstance(uri, str):
            raise RpcError(-32602, "Invalid params")
        skill = catalog.by_entry_uri.get(uri)
        if skill is None:
            raise RpcError(-32602, "Invalid params")
        return {
            "resultType": "complete",
            "skill": catalog.public_skill(skill),
            "ttlMs": RESOURCE_TTL_MS,
            "cacheScope": "public",
        }
    if method == "resources/list":
        resources = []
        for item in sorted(catalog.resources, key=lambda entry: entry["uri"]):
            meta = catalog.by_uri[item["uri"]]
            relpath = item["uri"][len(SKILL_PREFIX) :]
            resources.append(
                {
                    "uri": item["uri"],
                    "name": relpath,
                    "mimeType": meta["mime"],
                }
            )
        return {
            "resultType": "complete",
            "resources": resources,
            "ttlMs": RESOURCE_TTL_MS,
            "cacheScope": "public",
        }
    if method == "resources/read":
        uri = params.get("uri")
        if not isinstance(uri, str):
            raise RpcError(-32602, "Invalid params")
        mime, text = catalog.read_resource(uri)
        return {
            "resultType": "complete",
            "contents": [
                {
                    "uri": uri,
                    "mimeType": mime,
                    "text": text,
                }
            ],
            "ttlMs": RESOURCE_TTL_MS,
            "cacheScope": "public",
        }
    if method == "tools/list":
        return {
            "resultType": "complete",
            "tools": [dict(tool) for tool in TOOLS],
            "ttlMs": RESOURCE_TTL_MS,
            "cacheScope": "public",
        }
    if method == "tools/call":
        name = params.get("name")
        arguments = params.get("arguments", {})
        if not isinstance(name, str):
            raise RpcError(-32602, "Invalid params")
        if arguments is None:
            arguments = {}
        if not isinstance(arguments, dict):
            raise RpcError(-32602, "Invalid params")
        return call_tool(catalog, name, arguments)
    raise RpcError(-32601, "Method not found")


def _error(request_id, code, message, data=None):
    error = {"code": code, "message": message}
    if data is not None:
        error["data"] = data
    return {
        "jsonrpc": "2.0",
        "id": request_id,
        "error": error,
    }


def _resolve_skills_dir(arg_dir):
    env_dir = os.environ.get("SENORMCP_SKILLS_DIR", "").strip()
    candidates = []
    if env_dir:
        candidates.append(env_dir)
    if arg_dir:
        candidates.append(arg_dir)
    candidates.append(DEFAULT_SKILLS_DIR)
    for candidate in candidates:
        if os.path.isdir(candidate):
            return candidate
    return candidates[0]


def _json_nesting_exceeded(text, limit=512):
    depth = 0
    in_string = False
    escaped = False
    for char in text:
        if in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            continue
        if char == '"':
            in_string = True
        elif char in "[{":
            depth += 1
            if depth > limit:
                return True
        elif char in "]}":
            depth -= 1
    return False


def main(argv=None):
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--skills-dir", default=None)
    parser.add_argument("--serve-health", action="store_true")
    parser.add_argument("--host", default=None)
    parser.add_argument("--port", type=int, default=None)
    args = parser.parse_args(argv)
    if args.serve_health:
        port = args.port
        if port is None:
            port = load_fleet_config()["health_port"]
        return serve_health(args.host, port)
    catalog = Catalog(_resolve_skills_dir(args.skills_dir))

    stdout = sys.stdout.buffer
    stdin = sys.stdin.buffer

    def send(payload):
        data = json.dumps(payload, ensure_ascii=True, separators=(",", ":"))
        stdout.write(data.encode("utf-8") + b"\n")
        stdout.flush()

    for raw_line in stdin:
        if not raw_line.strip():
            continue
        try:
            text = raw_line.decode("utf-8")
            if _json_nesting_exceeded(text):
                send(_error(None, -32700, "Parse error"))
                continue
            message = json.loads(text)
        except (UnicodeDecodeError, ValueError, RecursionError):
            send(_error(None, -32700, "Parse error"))
            continue
        response = handle_request(message, catalog)
        if response is not None:
            send(response)
    return 0


if __name__ == "__main__":
    sys.exit(main())
