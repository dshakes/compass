# 37 — Tool pinning

A tool you approved can change after you approved it: a skill file is edited, an MCP server's
launch command or package version is bumped, a plugin updates, a remote server rewrites its tool
descriptions. Tool descriptions are read by the model as instructions, so a changed description is a
changed prompt, delivered by something you already trusted. Pinning is the layer that notices the
change. It does not judge whether the change is malicious; it makes sure a change is never silent.

It is opt-in. With no lockfile, every part of it is silent.

## What you see

- **SessionStart** — if anything differs from your lockfile, the model and you are told what changed
  and how to review it. Nothing else happens.
- **Before a call** to a changed MCP server or skill:
  - default (`pin=1`): the model is told the definition changed since you pinned it, and to say so;
    the event is audited. Nothing is blocked.
  - `compass profile strict` (`pin_enforce=1`): a permission prompt. Headless, nobody can answer, so
    the call is denied.
- Calls to anything unchanged are never touched, even in a session that has drift elsewhere.

## Quick start

```bash
compass pin                # pin MCP launch specs + skill/agent/command/hook/plugin files
compass pin check          # what changed since? exit 1 on drift, 2 if you never pinned
compass pin status         # what the lockfile covers + the effective policy
compass pin                # after reviewing a change: re-pin to accept it
compass pin --live         # experimental: also hash each stdio server's tool descriptions
compass pin check --live   # ...and compare them (spawns the servers; see below)
```

The lockfile is `~/.compass/pins.json` (`$COMPASS_HOME/pins.json`). It is user-level only: a repo's
`.compass/policy.conf` can switch `pin` and `pin_enforce` on, never off, and cannot supply or edit the
lockfile.

## What is pinned

Each item is a sha256. File contents and env values are never stored.

| Item | Where it comes from | What is hashed |
|---|---|---|
| MCP server launch definition | `~/.claude.json` (user, and this project's entry), `~/.claude/settings*.json`, `<project>/.claude/settings*.json`, `<project>/.mcp.json` | type, command, args, url, and the **names** of env vars and headers |
| Skills, agents, commands, hook scripts | `~/.claude/{skills,agents,commands,hooks}` (symlinks resolved) and `<project>/.claude/...` | every file under them, so `SKILL.md` and its siblings |
| Instruction and style files | `CLAUDE.md` / `AGENTS.md` at the root of `~/.claude` and `<project>/.claude`, plus `output-styles/` and `workflows/` | the file contents |
| Installed plugins | `~/.claude/plugins` | the plugin manifest, `.mcp.json`, `hooks.json`, and files under `skills/`, `agents/`, `commands/`, `hooks/` |
| MCP tool definitions (`--live`) | the running stdio server | name + description + inputSchema, per tool |

MCP discovery covers the same files `compass scan --config` reads.

**Env and header values are not hashed.** Rotating a token is not drift, and the lockfile never holds
a secret. The cost: changing only a value (for example pointing `API_URL` somewhere else) is not
detected. Env and header key names are hashed, so adding or removing one is.

## `--live` (experimental)

A launch spec says which package runs, not what it says to the model. `--live` closes part of that
gap: for each stdio server it spawns the configured command, sends `initialize` and `tools/list` over
JSON-RPC, and hashes each tool's name, description and input schema.

- Only the CLI does this. Hooks never spawn a server and never touch the network.
- **Only your user-level servers are started.** A project's `.mcp.json` is that repo's code, so its
  servers are reported as "not started" unless you add `--project-servers` — do that only for a repo
  you trust, never to inspect one you just cloned.
- The server is started with its configured env, as a session would. Do not run `--live` against a
  server you would not start. Each server has a hard timeout (`--timeout SECS`, default 20) and its
  process group is killed afterwards.
- HTTP/SSE servers are reported as "not checked". So is a server that exits, times out or refuses
  `tools/list`; those servers are skipped, never counted as drift.
- Tested against a small fake server in `scripts/test-pin.sh`. Real servers differ in handshake
  details; treat it as best-effort until you have seen it work with yours.

## How it is wired

`claude/hooks/pin-check.sh` is registered on SessionStart and on PreToolUse (matcher
`mcp__.*|Skill`). SessionStart runs a static check and writes
`$COMPASS_HOME/sessions/<session_id>.pin`, listing the changed MCP server, skill and plugin names.
PreToolUse exits at once when no `.pin` file exists, and otherwise matches only the called server or
skill against that file. Hashing lives in `claude/hooks/lib/pin.py` (Python 3 standard library). The
hook is fail-open like every compass hook; under `compass profile strict` its wiring is rendered
`onFailure: "block"`. Decision record: [ADR-0010](adr/0010-tool-pinning.md).

## Limits

- **Without `--live`, a remote server's description change is not seen**, and neither is a package
  that changed behind an unchanged launch spec (an unpinned `npx`, a floating tag). Pin versions
  (`compass scan --config` flags unpinned servers).
- **A change between pinning and the first check is trusted.** The lockfile records what you pinned,
  so pin after you have reviewed, and re-pin only after you have reviewed a reported change.
- **Drift is detected at SessionStart.** An edit made mid-session is seen next session. The
  PreToolUse path matches names recorded at start; it does not re-hash.
- **It detects change; it does not judge it.** A malicious first version pinned by you stays pinned.
- Env and header values are not hashed (above). A server changed by editing a file it loads, outside
  `~/.claude`, the project's `.claude/` and the plugin directory, is not seen.
- A file over 2 MB is pinned by size and modification time, not content. A tree over 20,000 files
  is only hashed up to that count.
- `settings.json` (permissions and hook wiring) is not pinned: it changes every time you approve a
  permission. `compass scan --config` audits it instead.
- **Directories another tool rewrites show up as drift.** A skills folder that a sync service
  refreshes will differ from the lockfile through no action of yours; re-pin after reviewing it.
- Checked in a real headless session for a changed project skill: reported at session start,
  warned on use, and refused under `pin_enforce=1`. The MCP path is covered by fixtures; a plugin
  server's tool-name prefix was read off a live tool list, not exercised end to end.
- What the model is told at session start is a count by kind, never a file or server name — names
  are attacker-chosen text. `compass pin check` in your terminal shows the names.
- Defense-in-depth, not a sandbox. It composes with the [flow gate](36-flow-gate.md): pinning asks
  "is this the tool I approved?", the flow gate asks "can this action carry data out?".
