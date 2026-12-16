# ADR 0009 — Flow gate: gate the action, not the text

- **Status:** **Accepted** (shipped — `claude/hooks/flow-gate.sh`, warn by default, ask under `strict`; CI-gated by `scripts/test-flow-gate.sh`)
- **Date:** 2026-12-15
- **Deciders:** Shekhar Mudarapu
- **Refines:** ADR-0005 (red-team hardening). Adds a second, independent mechanism beside the text detectors; removes nothing.

## Context

compass's injection defense reads text. `injection_findings` decodes a tool result and matches
it against patterns, and the score is published honestly: 100% on the corpus we wrote, **21%
recall on a held-out public set** (95% CI 13–34%), 41% with a local classifier added
([17](../17-red-team.md)). That is in the normal range for the technique — and the technique has
a ceiling. Two results from the literature make the ceiling explicit:

- Adaptive attackers defeat detection-based defenses. A 2025 study attacked twelve published
  defenses with gradient, RL, search and human red-teaming and reports attack success above 90%
  on most of them, against near-zero in their original papers (arXiv 2510.09023).
- The defenses that hold are structural. Information-flow control over the agent loop — label
  what came from outside, and check a deterministic policy before a consequential tool call —
  cut successful injections on a standard agent benchmark from 163 to 9 with a basic planner,
  none of them in the policy's scope (arXiv 2505.23643); the capability-interpreter line of work
  reports provable security at a utility cost (arXiv 2503.18813).

Those systems need a custom interpreter or a planner model. compass is a hook layer: it sees each
tool name, its input, and a session id — before and after the call. The question this ADR
answers is how much of the structural idea survives in that form factor, with no model call.

The useful simplification is the "lethal trifecta": an agent is exploitable for data theft when
it combines untrusted input, access to private data, and a way to communicate out. A coding agent
**always** has the second — the repository and the developer's environment are the private data.
So the policy reduces to one conjunction a hook can evaluate: *has this session read untrusted
content, and can this action carry data off the machine?*

## Decision

Add a **flow gate**: one hook on two events, with the rules in `lib/policy.sh` as pure functions.

1. **Taint (PostToolUse).** A result from outside the trust boundary — `WebFetch`, `WebSearch`,
   any `mcp__*` tool, a Bash command that fetched a URL, a `gh` read of issue/PR text — marks the
   session tainted in `${COMPASS_HOME}/sessions/<id>.taint`. The payload is **not read**: content
   that looks clean taints exactly like content that looks hostile, which is the property the
   text detectors cannot have.
2. **Taint is sticky.** Untrusted text stays in the context window and survives compaction as a
   summary; there is no sound moment to clear it. A new session starts clean. The human is the
   only declassifier.
3. **Gate (PreToolUse).** In a tainted session, an action that can carry data out is gated: a
   request to a host not on the allowlist, a raw socket or DNS tool, a `git push`, a GitHub
   write, a publish or cloud upload, a state-changing MCP tool, a `WebFetch` whose URL carries a
   query string or a long opaque path segment.
4. **Two modes, same convention as the red-team layer.** `flow=1` (default) warns the model and
   writes the audit record; nothing is blocked. `flow_enforce=1` (the `strict` profile) returns
   `permissionDecision: "ask"` — a prompt that names the source and the destination; in a headless
   run nobody can answer, so the action is denied. Both keys are tighten-only for a repo.
5. **The allowlist is user-level only** (`~/.compass/egress-allow`). A repo that adds a host is
   loosening, so `.compass/policy.conf` cannot. The shipped default hosts are trusted for reads only;
   an upload to one is gated (found in cross-audit: a registry accepts uploads).
6. **It is scored like everything else.** `scripts/flow-corpus.tsv` holds labeled *traces*
   (sequences of tool events), replayed through the real hook in CI: attacks by class, evasions,
   hard negatives, a `friction` class that counts legitimate egress the gate interrupts, and
   `gap` rows for what a string policy cannot see.

## Alternatives considered

- **Raise detector recall instead** (more patterns, a bigger classifier). Worth doing and still
  on the table, but it competes on the axis where adaptive attackers win. Rejected as the *only*
  investment.
- **A model call per action** ("does this action serve the user's request?"). Published variants
  report low attack success but cost a call per tool use and are themselves an LLM judge reading
  attacker-controlled text. Rejected for a local, deterministic layer; a user can already point
  `COMPASS_GUARDRAIL_BACKEND` at one.
- **Clear taint on the next user prompt.** Friendlier, and unsound: the injected text is still in
  context when the user types "ok, continue". Rejected; approval of the specific action is the
  declassification.
- **Treat every `Read` as taint.** Sound for a cloned hostile repo, but it taints every session
  in its first minute and the gate degenerates into "always ask". Rejected; recorded as a known
  gap, covered in part by the SessionStart scan of rules files.
- **Enforce by default.** The published cost of flow policies is utility — up to 40% fewer tasks
  completed under enforcement in the IFC study. compass has no measurement of prompt frequency in
  real sessions yet, so the default is warn and `strict` opts into ask. Revisit with data.

## Consequences

- **What it buys.** An injection that the detectors miss — paraphrased, translated, novel — still
  cannot silently send data out through a channel the policy can see when enforcement is on. The
  guarantee is about *channels*, not about *text*.
- **What it costs.** Prompts on legitimate egress after research (push, a third-party API, a docs
  search URL). The corpus's `friction` class makes that cost visible; the allowlist and the
  status-line badge (`⚑ untrusted`) are the mitigations.
- **What it does not do.** It is a string policy over tool inputs, not a sandbox. A script file
  that phones home, a command assembled at runtime, an install script, an injection read from a
  file in the repo, or fewer than 32 bytes smuggled in a URL path all pass — each is a `gap` row
  in the corpus, reported on every run. For a real boundary, restrict the network in a sandbox
  (`compass sandbox`, or the harness sandbox's allowed-domains list). In warn mode it blocks
  nothing at all: it relies on the model heeding the warning, which is exactly what an injection
  attacks.
- **Claude Code first.** `ask` is a Claude Code hook decision. The pure functions are
  harness-neutral; see the addendum for Codex and Gemini.
- **The corpus is self-authored.** 100% on it proves coverage of the cases we thought of. There is
  no public trace benchmark that runs offline without an agent in the loop; when one exists it
  becomes the held-out set, as with the injection corpus.

## Addendum — Codex CLI and Gemini CLI

`flow-gate.sh` takes a harness argument (`codex`, `gemini`; default Claude) that normalizes event
and tool names and maps the outcome; `policy.sh` is untouched, so there is still one policy.
Neither harness has `ask`, so `flow_enforce=1` becomes a **deny** whose reason names the way
forward (`compass flow allow HOST`, or a lower profile). That is stricter than Claude's prompt:
a human cannot approve in place. Codex cannot hook hosted tools, so web-search results never
taint a Codex session; this is a limit of the harness, documented rather than worked around.
The wiring is config only (`codex/hooks.json`, `hooks/hooks.json`). Neither was exercised
through a live model-driven tool call when written; the adapters are scored on fixtures in
`scripts/test-flow-gate.sh`. Not done: Codex `apply_patch`/file-write gating (not an egress
channel) and per-harness corpora.
