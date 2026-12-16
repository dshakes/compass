#!/usr/bin/env python3
"""pin.py -- tool-definition pinning (rug-pull defense). Python 3 stdlib only.

  pin.py write [--live]    hash MCP launch specs + skill/agent/command/hook/plugin/instruction files -> ${COMPASS_HOME}/pins.json
  pin.py check [--live]    compare the world to the lockfile; exit 1 on drift, 2 if no lockfile
  pin.py status            what the lockfile covers
  --hook                   (check) machine output for pin-check.sh: status<TAB>kind<TAB>name<TAB>label
  --project DIR  --timeout SECS (per server, --live only)

Pinned (sha256 each, content never stored):
  mcp   a server's LAUNCH definition: type/command/args/url + env and header KEY NAMES.
        Values are never read into the hash, so rotating a token is not drift.
  file  skills, agents, commands and hooks under ~/.claude (symlinks resolved) and the project's
        .claude/, plus plugin manifests/skills/hooks under ~/.claude/plugins.
  tool  (--live only) each tool's name+description+inputSchema, asked of the running stdio server.

--live SPAWNS the configured stdio servers (they get their configured env, as in a session).
Only the CLI does this; hooks never do. HTTP servers are reported "not checked".
The lockfile is user-level (COMPASS_HOME); a repo cannot supply or loosen it.
"""

import hashlib
import json
import os
import re
import select
import signal
import subprocess
import sys
import tempfile
import time

SUB = ("skills", "agents", "commands", "hooks", "output-styles", "workflows")
TOP = (
    "CLAUDE.md",
    "AGENTS.md",
)  # instruction files at the root of ~/.claude and ./.claude
SKIP = {".git", "node_modules", "__pycache__", ".venv", ".DS_Store"}
MAX_FILES, MAX_BYTES = 20000, 2_000_000


def sha(b):
    return hashlib.sha256(b).hexdigest()


def canon(o):
    return json.dumps(o, sort_keys=True, separators=(",", ":")).encode()


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            j = json.load(f)
        return j if isinstance(j, dict) else {}
    except (OSError, ValueError):
        return {}


def show(s):  # anything printed to a terminal: no control or escape bytes
    return re.sub(r"[^\x20-\x7e]", "?", str(s))


def safe(s):  # names that reach a model-visible message or a drift file: no free text
    return re.sub(r"[^A-Za-z0-9_.:/~@ -]", "_", str(s))[:80]


def server_name(n):  # how the harness spells a server inside mcp__<server>__<tool>
    return re.sub(r"[^A-Za-z0-9_-]", "_", n)


def env():
    home = os.environ.get("HOME") or os.path.expanduser("~")
    proj = os.path.realpath(os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd())
    chome = os.environ.get("COMPASS_HOME") or os.path.join(home, ".compass")
    return home, proj, chome


# ---- discovery --------------------------------------------------------------------------
def mcp_defs(home, proj):
    """[(scope, name, raw def)] from the files Claude Code reads (same set compass scan --config reads)."""
    out = []

    def take(path, getter, scope):
        servers = getter(load(path)) or {}
        for n, d in servers.items() if isinstance(servers, dict) else []:
            if isinstance(d, dict):
                out.append((scope, n, d))

    cj = os.path.join(home, ".claude.json")
    take(cj, lambda j: j.get("mcpServers"), "user")
    take(cj, lambda j: (j.get("projects") or {}).get(proj, {}).get("mcpServers"), proj)
    for f in ("settings.json", "settings.local.json"):
        take(os.path.join(home, ".claude", f), lambda j: j.get("mcpServers"), "user")
        take(os.path.join(proj, ".claude", f), lambda j: j.get("mcpServers"), proj)
    take(os.path.join(proj, ".mcp.json"), lambda j: j.get("mcpServers"), proj)
    return out


def norm(d):
    env_ = d.get("env") if isinstance(d.get("env"), dict) else {}
    hdr = d.get("headers") if isinstance(d.get("headers"), dict) else {}
    return {
        "type": d.get("type", ""),
        "command": d.get("command", ""),
        "args": [str(a) for a in (d.get("args") or [])],
        "url": d.get("url", ""),
        "env": sorted(env_),
        "headers": sorted(hdr),
    }


def walk(root):
    seen, n = set(), 0
    for dp, dns, fns in os.walk(root, followlinks=True):
        rp = os.path.realpath(dp)
        if rp in seen:
            dns[:] = []
            continue
        seen.add(rp)
        dns[:] = sorted(d for d in dns if d not in SKIP)
        for f in sorted(fns):
            if f in SKIP or n >= MAX_FILES:
                continue
            n += 1
            yield os.path.join(dp, f)


def file_items(root, scope, disp, rels, want=None):
    """Hash files under root/<rels...>; disp is how the root is shown (~ or .)."""
    items = {}
    for sub in rels:
        base = os.path.join(root, sub) if sub else root
        if not os.path.isdir(base):
            continue
        for full in walk(base):
            rel = os.path.relpath(full, root)
            parts = rel.split(os.sep)
            if want and not want(parts):
                continue
            try:
                st = os.stat(full)
                if st.st_size > MAX_BYTES:
                    # ponytail: too big to read on every session start, so pin size+mtime.
                    # Never drop it: a file padded past the cap must read as changed, not removed.
                    h = sha(("oversize:%d:%d" % (st.st_size, st.st_mtime_ns)).encode())
                else:
                    with open(full, "rb") as f:
                        h = sha(f.read())
            except OSError:
                continue
            skill = plugin = ""
            if "skills" in parts:
                i = parts.index("skills")
                if len(parts) >= i + 3:
                    skill = parts[i + 1]
            if parts[0] == "cache" and len(parts) > 3:
                plugin = parts[2]
            elif parts[0] == "marketplaces" and "plugins" in parts[:-1]:
                i = parts.index("plugins")
                plugin = parts[i + 1] if len(parts) > i + 2 else ""
            label = disp + "/" + rel.replace(os.sep, "/")
            items["file|%s|%s" % (scope, label)] = {
                "sha256": h,
                "scope": scope,
                "kind": "file",
                "name": skill,
                "plugin": plugin,
                "label": label,
            }
    return items


def plugin_want(parts):
    return parts[-1] in ("plugin.json", ".mcp.json", "hooks.json") or any(
        p in SUB for p in parts[:-1]
    )


def snapshot(home, proj):
    items = {}
    groups = {}
    for scope, n, d in mcp_defs(home, proj):
        groups.setdefault((scope, n), []).append(sha(canon(norm(d))))
    for (scope, n), hs in groups.items():
        tag = scope  # "user" or the project path: two repos never share a key
        items["mcp|%s|%s" % (tag, n)] = {
            "sha256": sha(canon(sorted(hs))),
            "scope": scope,
            "kind": "mcp",
            "name": server_name(n),
            "plugin": "",
            "label": "mcp server " + n,
        }
    items.update(file_items(os.path.join(home, ".claude"), "user", "~/.claude", SUB))
    items.update(
        file_items(
            os.path.join(home, ".claude", "plugins"),
            "user",
            "~/.claude/plugins",
            [""],
            plugin_want,
        )
    )
    items.update(file_items(os.path.join(proj, ".claude"), proj, "./.claude", SUB))
    for root, scope, disp in (
        (os.path.join(home, ".claude"), "user", "~/.claude"),
        (os.path.join(proj, ".claude"), proj, "./.claude"),
    ):
        for (
            name
        ) in TOP:  # read the two files directly: never walk the whole root for them
            try:
                with open(os.path.join(root, name), "rb") as f:
                    h = sha(f.read(MAX_BYTES + 1))
            except OSError:
                continue
            label = disp + "/" + name
            items["file|%s|%s" % (scope, label)] = {
                "sha256": h,
                "scope": scope,
                "kind": "file",
                "name": "",
                "plugin": "",
                "label": label,
            }
    return items


# ---- live: ask stdio servers for their tools ----------------------------------------------
def live_tools(d, cwd, timeout):
    """-> (tools list, None) or (None, reason). Env VALUES go to the child only; never printed."""
    cmd = d.get("command")
    if not cmd:
        return None, "remote server (http/sse): not checked"
    child_env = dict(os.environ)
    child_env.update({k: str(v) for k, v in (d.get("env") or {}).items()})
    try:
        p = subprocess.Popen(
            [cmd] + [str(a) for a in (d.get("args") or [])],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=child_env,
            cwd=cwd,
            start_new_session=True,
        )
    except OSError as e:
        return None, "could not start: %s" % e.strerror
    deadline, buf = time.monotonic() + timeout, b""

    def send(o):
        p.stdin.write(canon(o) + b"\n")
        p.stdin.flush()

    def recv(rid):
        nonlocal buf
        while True:
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                try:
                    m = json.loads(line)
                except ValueError:
                    continue
                if isinstance(m, dict) and m.get("id") == rid and "method" not in m:
                    return m
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([p.stdout], [], [], left)[0]:
                raise TimeoutError
            chunk = os.read(p.stdout.fileno(), 65536)
            if not chunk:
                raise EOFError
            buf += chunk

    try:
        send(
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": {
                    "protocolVersion": "2024-11-05",
                    "capabilities": {},
                    "clientInfo": {"name": "compass-pin", "version": "1"},
                },
            }
        )
        if "error" in recv(1):
            return None, "initialize refused"
        send({"jsonrpc": "2.0", "method": "notifications/initialized"})
        tools, cursor, rid = [], None, 1
        for _ in range(50):
            rid += 1
            send(
                {
                    "jsonrpc": "2.0",
                    "id": rid,
                    "method": "tools/list",
                    "params": {"cursor": cursor} if cursor else {},
                }
            )
            m = recv(rid)
            if "error" in m:
                return None, "tools/list refused (auth?)"
            res = m.get("result") or {}
            tools += [t for t in res.get("tools", []) if isinstance(t, dict)]
            cursor = res.get("nextCursor")
            if not cursor:
                return tools, None
        return None, "tools/list did not terminate"
    except TimeoutError:
        return None, "timed out after %ss" % timeout
    except (EOFError, BrokenPipeError, OSError):
        return None, "server exited before answering"
    finally:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            pass
        p.wait()


def live_items(home, proj, timeout, project_servers=False):
    items, skipped, seen = {}, {}, set()
    for scope, n, d in mcp_defs(home, proj):
        tag = scope  # "user" or the project path: two repos never share a key
        skey = "mcp|%s|%s" % (tag, n)
        if skey in seen:
            continue
        seen.add(skey)
        if scope != "user" and not project_servers:
            # a repo's .mcp.json is the repo's code: never start it just because it is there
            skipped[skey] = (
                "project server, not started (--project-servers runs this repo's commands)"
            )
            continue
        tools, why = live_tools(d, proj, timeout)
        if tools is None:
            skipped[skey] = why
            continue
        for t in tools:
            nm = str(t.get("name", ""))
            h = sha(
                canon(
                    {
                        "name": nm,
                        "description": t.get("description", ""),
                        "inputSchema": t.get("inputSchema", {}),
                    }
                )
            )
            items["tool|%s|%s/%s" % (tag, n, nm)] = {
                "sha256": h,
                "scope": scope,
                "kind": "tool",
                "name": server_name(n),
                "plugin": "",
                "label": "tool %s/%s" % (n, nm),
                "server": skey,
            }
    return items, skipped


# ---- lockfile ----------------------------------------------------------------------------
def lockpath(chome):
    return os.path.join(chome, "pins.json")


def write_lock(chome, proj, items):
    old = (load(lockpath(chome)).get("items")) or {}
    keep = {
        k: v for k, v in old.items() if v.get("scope") not in ("user", proj)
    }  # other projects stay
    keep.update(items)
    os.makedirs(chome, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=chome, prefix=".pins.")
    with os.fdopen(fd, "w") as f:
        json.dump(
            {
                "version": 1,
                "created": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                "items": keep,
            },
            f,
            indent=1,
            sort_keys=True,
        )
    os.replace(tmp, lockpath(chome))


def compare(cur, locked, proj, live, skipped):
    mine = {
        k: v
        for k, v in locked.items()
        if v.get("scope") in ("user", proj)
        and (live or v.get("kind") != "tool")
        and v.get("server") not in skipped
    }
    out = []
    for k, v in cur.items():
        if k not in mine:
            out.append(("new", v))
        elif mine[k].get("sha256") != v["sha256"]:
            out.append(("changed", v))
    out += [("removed", v) for k, v in mine.items() if k not in cur]
    return out


def hook_lines(drift):
    for status, v in drift:
        label = safe(v.get("label", ""))
        if v.get("kind") == "mcp" or v.get("kind") == "tool":
            yield (status, "mcp", safe(v.get("name", "")), label)
        if v.get("name") and v.get("kind") == "file":
            yield (status, "skill", safe(v["name"]), label)
        if v.get("plugin"):
            yield (status, "plugin", safe(v["plugin"]), label)
        if v.get("kind") == "file" and not v.get("name") and not v.get("plugin"):
            yield (status, "file", "", label)


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    cmd, rest = argv[0], argv[1:]
    live, hook, timeout = "--live" in rest, "--hook" in rest, 20
    home, proj, chome = env()
    for i, a in enumerate(rest):
        if a == "--project" and i + 1 < len(rest):
            proj = os.path.realpath(rest[i + 1])
        if a == "--timeout" and i + 1 < len(rest):
            timeout = float(rest[i + 1])
    cur = snapshot(home, proj)
    skipped = {}
    if live and cmd in ("write", "check"):
        extra, skipped = live_items(home, proj, timeout, "--project-servers" in rest)
        cur.update(extra)
    if cmd == "write":
        write_lock(chome, proj, cur)
        kinds = {}
        for v in cur.values():
            kinds[v["kind"]] = kinds.get(v["kind"], 0) + 1
        print(
            "pinned %d items (%s) -> %s"
            % (
                len(cur),
                ", ".join("%d %s" % (n, k) for k, n in sorted(kinds.items())),
                lockpath(chome),
            )
        )
        for k, why in sorted(skipped.items()):
            print("  not checked live: %s -- %s" % (show(k.split("|", 2)[2]), why))
        return 0
    lock = load(lockpath(chome))
    if not lock.get("items"):
        if not hook:
            print(
                "no lockfile at %s -- run: compass pin" % lockpath(chome),
                file=sys.stderr,
            )
        return 2
    if cmd == "status":
        its = [v for v in lock["items"].values() if v.get("scope") in ("user", proj)]
        print("lockfile: %s (written %s)" % (lockpath(chome), lock.get("created", "?")))
        for kind in ("mcp", "file", "tool"):
            print(
                "  %-5s %d pinned for this user/project"
                % (kind, sum(1 for v in its if v.get("kind") == kind))
            )
        return 0
    if cmd != "check":
        print("pin.py: unknown command %r" % cmd, file=sys.stderr)
        return 2
    drift = compare(cur, lock["items"], proj, live, skipped)
    if hook:
        for row in hook_lines(drift):
            print("\t".join(row))
        return 1 if drift else 0
    for status, v in sorted(drift, key=lambda d: (d[0], d[1]["label"])):
        print("  %-8s %s" % (status, show(v["label"])))
    for k, why in sorted(skipped.items()):
        print("  not checked: %s -- %s" % (show(k.split("|", 2)[2]), why))
    if not live:
        print(
            "  (static check: a remote server's tool descriptions, or a package that changed behind an unchanged"
            " launch spec, are only seen with --live)"
        )
    print(
        "DRIFT: %d item(s) differ from the lockfile. Review, then accept with: compass pin"
        % len(drift)
        if drift
        else "clean: nothing differs from the lockfile"
    )
    return 1 if drift else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
