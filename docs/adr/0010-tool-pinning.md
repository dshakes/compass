# ADR 0010 — Tool pinning: make a changed tool definition visible before it runs

- **Status:** **Accepted** (shipped — `claude/hooks/pin-check.sh`, `compass pin`; warn by default, ask under `strict`; CI-gated by `scripts/test-pin.sh`). `--live` is experimental.
- **Date:** 2026-12-16
- **Deciders:** Shekhar Mudarapu
- **Refines:** ADR-0009 (flow gate). Covers the update path the flow gate does not: a tool that was approved and later changed.

## Context

Everything compass checks about a tool is checked at the moment of use, against what the tool
looks like now. That misses a tool that was benign when you approved it and is not any more: a
skill file edited, an MCP server's launch command or package version changed, a plugin updated, a
remote server's tool descriptions rewritten. Tool descriptions are read by the model as
instructions, so the change is a prompt injection delivered through a channel you already trusted.
The roadmap (§17) carried this as design-only: hash the definitions, keep a lockfile, flag a
mismatch before the tool runs.

## Decision

Add **pinning**: a lockfile plus a hook that compares against it. Opt-in by the existence of the
lockfile.

1. **`compass pin`** writes `${COMPASS_HOME}/pins.json`: a sha256 per item.
   - MCP server launch definitions (type, command, args, url, and env/header **key names**), read from
     the files Claude Code reads (the same set `compass scan --config` reads).
   - Files that define model-visible behaviour: skills, agents, commands and hook scripts under
     `~/.claude` (symlinks resolved) and the project's `.claude/`, plus plugin manifests and the same
     subtrees under `~/.claude/plugins`.
   - `--live` (experimental): for stdio servers, `initialize` + `tools/list`, hashing each tool's
     name, description and input schema. CLI only.
2. **The lockfile is user-level.** A repo cannot supply, edit or loosen it. `pin` and `pin_enforce`
   are tighten-only for a repo, like `flow` and `flow_enforce`.
3. **SessionStart runs a static check** (no server spawn, no network), tells the model and the user
   what differs, audits it, and writes a per-session drift file naming the changed MCP servers,
   skills and plugins.
4. **PreToolUse (`mcp__.*|Skill`)** exits immediately when no drift file exists. Otherwise it matches
   the called server or skill against that file: `pin=1` warns, `pin_enforce=1` returns
   `permissionDecision: "ask"` (denied when headless). Unchanged tools are never touched.
5. **Values are never hashed or stored.** Env and header values are secrets; hashing them would put
   a guessable digest of a secret in a plain file and would flag every token rotation as drift.

## Alternatives considered

- **Run `--live` from the hook.** It is the only way to see a remote description change at session
  start. Rejected: spawning arbitrary configured servers from a hook on every session is slow,
  has side effects, and a hook that executes the thing it is checking is the wrong trust shape.
  `--live` stays an explicit CLI action.
- **Hash env values too.** Catches "same command, different endpoint". Rejected for the reasons
  in decision 5; recorded as a gap.
- **Block on drift by default.** Rejected, as for the flow gate: there is no measurement yet of how
  often legitimate updates trip it. Warn is the default; `strict` asks.
- **Re-hash on every PreToolUse.** Catches mid-session edits. Rejected: it puts a directory walk on
  the hot path of every MCP call. The check is at session start and the hot path is a file test.
- **A repo-level lockfile.** Lets a team share pins, but a repo that carries its own lockfile can
  also ship a lockfile that blesses its own malicious change. Rejected until there is a signed form.

## Consequences

- **What it buys.** A silent swap of a skill, agent, hook, plugin or MCP launch spec after approval
  becomes a visible event, with a prompt under `strict`.
- **What it costs.** A reviewing step after every legitimate update (`compass pin check`, then
  `compass pin`). Measured on the development machine: the fast path is about 13 ms per call, a
  matching call in a drifted session about 300 ms, and the SessionStart check about 0.5 s
  (`scripts/test-pin.sh` prints these; they vary by machine and tree size).
- **What it does not do.**
  - It detects change, not malice; a bad first version that you pinned stays pinned.
  - Without `--live`, a remote server's description change, or a package that changed behind an
    unchanged launch spec, is not seen.
  - A change made before the first check is trusted; an edit made mid-session is seen next session.
  - A change to an env or header value alone is not detected.
  - `--live` has been exercised only against a fake server in the test, not against a range of real ones.
- **Claude Code only, today.** `ask` is a Claude Code hook decision; the discovery covers the files
  Claude Code reads.
