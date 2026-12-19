<div align="center">

# 🧭 compass

### Let your coding agent off the leash — not off the rails.

Guardrails, a hard budget cap, and a self-fixing PR loop for your AI coding agent.
`eval-gated guardrails 100/100` · `a budget cap that actually halts` · `you always merge`

[![ci](https://github.com/dshakes/compass/actions/workflows/ci.yml/badge.svg)](https://github.com/dshakes/compass/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/dshakes/compass?color=8A63D2)](https://github.com/dshakes/compass/releases)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-plugin-8A63D2.svg)](docs/05-plugin.md)
[![Codex](https://img.shields.io/badge/Codex-plugin-111111.svg)](docs/05-plugin.md)
[![Gemini](https://img.shields.io/badge/Gemini-extension-4285F4.svg)](docs/05-plugin.md)
[![status: beta](https://img.shields.io/badge/status-beta-8A63D2.svg)](#safety-honesty--status)
[![OpenSSF Scorecard](https://api.securityscorecards.dev/projects/github.com/dshakes/compass/badge)](https://securityscorecards.dev/viewer/?uri=github.com/dshakes/compass)

### 🧭 &nbsp;[**Explore the interactive site →**](https://dshakes.github.io/compass/)

<sub>the guided tour — live demos, clickable architecture, one-click install</sub>

</div>

<p align="center">
  <a href="docs/02-cost-and-models.md" title="Live budget ceiling — docs/02-cost-and-models.md"><img src="assets/budget-real.gif" alt="Real Claude Code session with COMPASS_MAX_USD=0.05: 'run ls' executes while session cost climbs $0.09 → $0.35, then 'run git log' is BLOCKED — 'Budget ceiling reached: this session has spent ~$0.35, at or over your $0.05 cap. Stopping before it spends more.'" width="820"></a>
</p>

<p align="center"><sub><b>Real session, no edits:</b> the cost climbs to $0.35, then the next action is <b>HALTED</b> at the $0.05 cap — before it spends more.</sub></p>

**compass is a local-first config layer for Claude Code, Codex & Gemini that stops your agent from doing three things it shouldn't** — burning your budget, running unsafe commands, and merging unverified code. Set `COMPASS_MAX_USD=5` and the session hard-stops at the cap; catastrophic commands are blocked before they run — and the guardrail policy is scored **100/100 in CI against a labeled corpus, not asserted.** You install it once, and **you always merge.**

```bash
# read-then-run, fully reversible — then just open any repo in your agent
git clone https://github.com/dshakes/compass ~/compass && cd ~/compass && ./quickstart.sh
# or, inside Claude Code:   /plugin marketplace add dshakes/compass
```

<p align="center">
  <a href="https://dshakes.github.io/compass/">🌐 Site</a> &nbsp;·&nbsp; <a href="#why-its-different--measured-not-vibes">Why it's different</a> &nbsp;·&nbsp; <a href="#-the-part-people-screenshot-it-fixes-its-own-prs">The self-fixing PR loop</a> &nbsp;·&nbsp; <a href="#loops-all-the-way-up">Loops</a> &nbsp;·&nbsp; <b><a href="#install">Install</a></b> &nbsp;·&nbsp; <a href="#whats-in-the-box">What's in the box</a> &nbsp;·&nbsp; <a href="docs/11-using-compass.md">📚 Docs</a>
</p>

---

<div align="center">

### ⭐ The part people screenshot: it fixes its own PRs.

</div>

<p align="center">
  <a href="https://github.com/dshakes/compass-loop-demo/pull/1" title="The actual PR in this recording — click through and inspect every event"><img src="assets/loop.gif" alt="Real screen recording of the loop on a live PR: the Reviewer posts Blocking findings and labels agent:needs-fix → the Builder pushes 'fix: correct off-by-one' to the PR's own branch → re-review goes clean and agent:reviewed-clean replaces agent:needs-fix. No human touched it; the merge stays yours." width="820"></a>
</p>

<div align="center">

Open a PR and compass **reviews it, security-checks it, runs the tests, cross-audits it with two more models — three cross-model gates (Claude review · Codex audit · Gemini audit) — then pushes its own fixes until it's green.** You merge. **☝ That's a real PR** — every event above is inspectable.

**The idea in one line: the loop is the unit of work.** A one-shot agent stops at its first wrong answer. compass *loops* — **generate → test → critique → fix → repeat against a gate** — so quality comes from iteration, not one lucky prompt. → [how the loop works](docs/09-sdlc.md) · [the thesis](docs/loop-engineering.md)

</div>

---

## Why it's different — measured, not vibes

Every AI-agent config claims "safe" and "cheap." compass is the one that hands you the **number** — and lets a skeptic reproduce it in 30 seconds. Everyone has the same models; the edge is *configuration you can trust*. Six claims, six commands:

**🛡 Guardrails with a score.** Catastrophic commands and secret writes are blocked *before they run* — and the policy is eval-gated in CI, not asserted.

```bash
compass bench     # → guardrail 100% precision/recall (72-case bench corpus; a separate 154-case bypass corpus gates CI), router 96.9%
# then ask the agent to `rm -rf /` or write a .env → denied; `rm -rf ./build` → allowed
```

**🧪 Red-team resistance, measured.** Prompt-injection (direct/indirect/paste), agent-config poisoning, local safety-override, malware & insecure-code — scored against a labeled corpus that gates CI, obfuscation-resistant (`--attack`), with optional escalation to a managed guardrails backend. *A poisoned repo or web page can't quietly turn your agent against you — and you can measure how well that holds.* 413 cases across 12 attack classes, scored **per class** (not one blended number), with hard negatives and 4 documented known gaps. MCP tool results are scanned like web pages, as untrusted data. On a public held-out set nobody tuned for, it catches **21%** of attacks (n=60, 95% CI 13–34%) at **100%** precision (13 flagged, CI 77–100%); pattern rules generalize to phrasings, not ideas, so pair them with a model-grade backend for paraphrase.

```bash
compass redteam            # → injection corpus 100% P/R (413 cases) + 95% obfuscation-robust (1440/1512), then scans THIS repo's config/MCP/settings
compass redteam --detector ./my-guardrail.sh   # → benchmark ANY guardrail on the same corpus (stdin payload, exit 0 = clean), same per-class table
compass redteam --external --split=test  # → a public corpus we DIDN'T write, held out: 100% precision, 21% recall (CI 13–34%)
```
<sub>Most tools show you 100% on their own test set. We show that too — <b>and</b> the number against someone else's corpus, because a floor you can only hit on your own cases isn't a floor.</sub>

**⚑ A gate that doesn't depend on catching the text.** Detectors have a ceiling, so the flow gate never reads the payload: once a session has read outside content (web, MCP, a fetch, issue text), the next action that can carry data out — an unknown host, `git push`, a state-changing MCP tool — gets a warning, or a prompt under `strict` (denied when headless). Scored on 121 labeled traces in CI: 73 of 73 gating rows correct, 40 hard negatives pass, 8 known gaps listed — a corpus we wrote, so a coverage check, not a benchmark win. It is not a sandbox; warn mode blocks nothing. Adapters for two other agent CLIs ship too (deny instead of ask), checked against fixtures only so far.

```bash
compass flow            # mode, allowlist, sessions tainted today, recent gated actions
compass flow --eval     # replay the labeled traces through the real hook
compass profile strict  # warn → ask
```

<p align="center">
  <a href="docs/36-flow-gate.md"><img src="assets/flow-gate.svg" alt="compass flow gate: outside content (web, search, MCP results, curl, gh issue view) marks the session tainted without the content being read; the next action is checked for a way out; local work, reads and allowlisted hosts pass, an outbound action warns by default or asks the human under strict." width="900"></a>
</p>

**💸 A budget ceiling that actually stops it.** Usage trackers *report* spend; compass *enforces* it — the session is **halted before the next tool call** once your dollar cap is reached. An agent can't quietly run up a $40 bill while you're away.

```bash
export COMPASS_MAX_USD=5     # this session hard-stops at $5 — blocked, not warned
compass spend --max-usd 5    # the same ceiling on the ledger, for scheduled / fleet runs
./install.sh --only budget   # just the interactive-session cap, nothing else touched (docs/31)
```

**📉 Cost routing that's measured.** Cheap work goes to cheap models — **~62% cheaper than all-Opus at 96.9% routing accuracy** on the 32-case routing evalset, with the pricing table and token assumptions stated in the output. Run the number, don't take it.

```bash
compass route "redesign the auth model"    # → opus
compass route "fix a typo"                 # → haiku
compass bench                              # → routed vs all-Opus: ~62% cheaper (assumptions printed)
```

**🎚 One policy, tighten-only.** `compass profile strict|standard|solo` picks a preset; a repo's `.compass/policy.conf` can only make rules **stricter** (lower a cap, turn a scan on) — a project can't grant itself an exception. Under `strict`, security hooks **fail closed**: a guardrail that crashes or times out blocks instead of waving the action through. One resolver serves every harness, so `compass gate` holds Codex and Gemini to the same spend caps, priced from the same table as the hook.

```bash
compass profile strict      # show/select; REJECTED lists any repo override that tried to loosen
compass scan --config       # audit YOUR existing Claude/Codex/Gemini/MCP config (read-only; exits 1 on HIGH)
```

<p align="center">
  <a href="docs/30-advanced-config.md"><img src="assets/policy-chain.svg" alt="Policy resolution: profile, then ~/.compass/config, then COMPASS_ env, then the repo's .compass/policy.conf which may only tighten, resolving to one effective policy shared by hooks, compass gate and compass profile." width="900"></a>
</p>

**🔏 Supply chain you can verify.** Releases carry keyless SLSA provenance — a tampered or look-alike download is rejected, and the one-line installer checks it **before** extracting or running the release — and the repo publishes an OpenSSF Scorecard. And before you trust *someone else's* plugin, scan it.

```bash
compass verify                 # resolves the latest release → ✓ provenance verified
compass audit-plugin ./their-marketplace   # injection · tool-poisoning · unpinned MCP · fetch-and-execute hooks — before you install
```

<p align="center">
  <a href="docs/17-red-team.md"><img src="assets/red-team.svg" alt="compass red-team layer: untrusted input (prompt/paste · web/MCP/tool output · CLAUDE.md/AGENTS.md · .claude/settings.json) → decode &amp; normalize (base64/hex/entity/zero-width/ASCII-smuggling/homoglyph/leet) → detectors (injection · authority-spoof · MCP tool-poisoning · context-poisoning · safety-override · data/DNS exfil · malware · insecure-code · prompt-leak), eval-gated 100% P/R → warn+audit / block / optional managed backend; config and plugin scanners also emit SARIF → human merge gate." width="900"></a>
</p>

No service, no telemetry, no `--dangerously-skip-permissions`; `git pull` to update. The work it can't safely own, it hands back — **you keep the merge.**

---

## See it work

**The day-to-day feel** — guardrails, the cost-aware status line, the loop, and the crew, in ~25 seconds:

<p align="center">
  <a href="docs/11-using-compass.md"><img src="demo/preview.gif" alt="Terminal demo: compass blocks 'rm -rf /' (red) while 'rm -rf ./build' is allowed (green), shows the cost-aware status line, then the autonomous PR loop — review · security · tests · second-model audit → BLOCKING auto-fixes on the branch and re-reviews → CLEAN → you merge." width="800"></a>
</p>

**How the loop works** — review · security · tests · cross-audit run in parallel; Blocking findings get auto-fixed and re-reviewed (round-capped) until green, then it stops at you:

<p align="center">
  <a href="docs/09-sdlc.md"><img src="assets/sdlc-loop.svg" alt="Autonomous SDLC loop: push a PR → Reviewer, Auditor (second model), Security, QA run in parallel → BLOCKING labels agent:needs-fix → the Builder fixes on the branch and pushes → re-review (round cap ×3) → CLEAN → checks green → human merge gate → you merge." width="860"></a>
</p>

<p align="center"><sub>Run it locally in 30s with <code>~/compass/sdlc/orchestrate.sh "&lt;task&gt;"</code> (no tokens), or wire the GitHub loop for every PR. → <a href="docs/09-sdlc.md">how it works</a> · <a href="sdlc/SMOKETEST.md">reproduce it</a></sub></p>

And the everyday status line quietly keeps score, so you watch it earn its keep:
```text
Opus 4.8 · myrepo · main* · 45k ctx · $1.23 · 🧭 🛡1 🧹2 💡1 📉~$1.65
```
<sub>session spend, then today's compass activity: **🛡** footguns blocked · **🧹** files formatted · **💡** policy nudges · **📉~$** estimated saved vs all-Opus. Nothing leaves your machine.</sub>

---

## Loops all the way up

Autonomy here isn't one big magic button — it's the *same closed loop* applied at five scales. Each runs until a gate says "done," then stops at a human. That's the whole trick: **iteration under a gate beats a single confident guess.**

| | Loop | What it drives | Where it stops |
|---|---|---|---|
| 🔁 | **The task loop** | generate → test → critique → fix → repeat — one change driven to green | when tests + review pass |
| 🔎 | **The review loop** | review → auto-fix the Blocking findings → re-review, round-capped (×3) | hands off to a human if still red |
| 🩺 | **The CI-fix loop** | any check suite goes red → failure log + auto-fix on the PR; main goes red → one free rerun, then a `ci-fix/*` PR | round cap → a human; never merges |
| 🛰️ | **The fleet loop** | the whole pipeline, scheduled across *every repo you own*, overnight, test-gated | a PR per repo, **approve from your phone** |
| 👥 | **The workflow loops** | parallel agents that fan out, fact-check each other, and converge | one synthesized answer |

**The newest turn of the crank — `pr-shepherd`:** every open PR taken end-to-end — diagnose the red check from its log, classify it, fix + verify the mechanical ones, and stop at a merge gate that's **enforced server-side** (required checks + ruleset, not the agent's honor). Run it on demand (`/pr-shepherd`), on an interval (`/loop 15m /pr-shepherd`), or unattended: `compass schedule add pr-shepherd --twice-daily`.

<p align="center">
  <a href="docs/20-loops.md"><img src="assets/shepherd-loop.svg" alt="The PR shepherd loop: 1 enumerate every open PR (skip drafts, forks stay read-only) → 2 diagnose by reading the failing log, never guessing → 3 classify environmental / mechanical / real defect → 4 fix mechanical failures and pass the gate locally first → 5 push to the PR's own branch (three-strikes cap) → all checks green? → squash-merge (green + session authority; gate enforced server-side by required checks + ruleset) or inbox where a human decides (real defects are never auto-fixed silently — the diagnosis is already written on the PR). State persists in state/shepherd.md and the loop fires twice daily, or on an interval via /loop." width="860"></a>
</p>

A loop that runs while you sleep is five moves — **discovery → handoff → verification → persistence → scheduling** — and compass ships a primitive for each. It also guards the four costs a loop runs up *silently* (verification debt, comprehension rot, cognitive surrender, token blowout): an independent evaluator that assumes broken and *runs* it, `compass digest` to keep you understanding what merged, the permanent human gate, and per-day + live budget caps. → [the five moves & four guards](docs/20-loops.md) · [the thesis](docs/loop-engineering.md)

Every loop ends the same way — **you merge.** That gate never moves.

---

## Install

**Pick the door that fits — all reversible and version-pinnable; the one-liner verifies provenance before it extracts or runs the release.** You need an AI assistant ([Claude Code](https://code.claude.com); Codex/Gemini optional) + `git`. No API keys for the manual, guardrails, crew, and CLI; the [autonomous PR loop and fleet](docs/09-sdlc.md) need model auth when you opt in.

**🍺 Homebrew** — managed & versioned
```bash
brew install dshakes/tap/compass         # latest release · --HEAD to track main
compass quickstart                       # previews, asks, then wires it into ~/.claude
```

**📦 Git clone** — own & edit your config *(recommended)*
```bash
git clone https://github.com/dshakes/compass ~/compass && cd ~/compass
git checkout "$(git describe --tags --abbrev=0)"   # optional: pin to the latest release
./quickstart.sh          # previews every change, asks first, fully reversible
```

**🧩 Claude Code plugin** — no terminal *(ideal for a team)*
```text
/plugin marketplace add dshakes/compass
/plugin install compass@compass
```

**🔏 Verified one-liner** — checks the signed release attestation *before* extracting or running the release (the small installer script itself arrives over HTTPS — read it first, or use the clone door); refuses without `gh` ≥ 2.49
```bash
curl -fsSL https://raw.githubusercontent.com/dshakes/compass/main/install-remote.sh | bash
# pin: ... | COMPASS_VERSION=vX.Y.Z bash -s -- --copy     (read the script first if you like)
```

**💸 Budget cap only** — the interactive-session spend cap and nothing else (edits nothing in `~/.claude`; add one hook, see [docs/31](docs/31-distribution.md))
```bash
./install.sh --only budget && export COMPASS_MAX_USD=5
```

**🛠️ By hand:** `make dry-run` (preview) → `make install` → `make doctor`. → [Team rollout](docs/05-plugin.md)

**🚀 Put your other repos on it — one command each (or a list):**
```bash
compass enable --schedule owner/repo ~/code/another-repo   # config + PR gates + secrets-from-env
                                                           # + required-checks ruleset + auto-merge
                                                           # + twice-daily pr-shepherd (--dry-run to preview)
```

> **What install actually does:** replaces your global `~/.claude` config (settings, `CLAUDE.md`, agents, skills, hooks…) with symlinks into the repo — so `git pull`/`brew upgrade` updates everything. Anything it replaces is **backed up first** to `~/.claude/backups/`; `--copy` copies instead of linking; `make uninstall` removes exactly what the install record (`~/.compass/install.json`) lists; `compass repair` restores missing links. Personal overrides (your model, plugins, UI prefs) live in `claude/settings.local.json` — gitignored, deep-merged at install, so your prefs never fight the shipped defaults.

<p align="center">
  <a href="docs/31-distribution.md"><img src="assets/install-flow.svg" alt="Verified install: download the release tarball, verify its attestation before extracting, refuse and install nothing on failure, then install.sh writes an install record used by repair and uninstall." width="900"></a>
</p>

### One config, every agent

| Agent | Native install (no terminal) | or own the files |
|---|---|---|
| **Claude Code** | `/plugin marketplace add dshakes/compass` → `/plugin install compass@compass` | `make install` |
| **Codex** | `codex plugin marketplace add dshakes/compass` → `/plugin install` | `make install` (`~/.codex/AGENTS.md` + `config.toml`) |
| **Gemini CLI** | `gemini extensions install https://github.com/dshakes/compass` | `./install.sh --gemini` (`~/.gemini/GEMINI.md`) |
| **Cursor · Copilot · OpenCode · Windsurf** | read the `AGENTS.md` in your repo — `scripts/new-repo.sh` creates one ([AGENTS.md](https://agents.md/) standard) | clone + `make install` |

`CLAUDE.md` · `AGENTS.md` · `GEMINI.md` are **one file** (symlinks), and the plugin/extension manifests are generated from one source and CI-checked (`scripts/check-vendor.sh`) — a `git pull` updates every agent at once and a manifest can't drift. The manifests are structure-validated in CI; the live `gemini extensions install` / `codex plugin marketplace add` paths are verified manually (those CLIs aren't in the runner).

**Enforcement, not just the manual.** Claude Code gets the full hook layer (guardrails, budget gate, scans). For everything else — Codex, Gemini, Cursor, any SDK — the **budget cap travels via `compass gate`**, a localhost proxy you point `ANTHROPIC_BASE_URL`/`OPENAI_BASE_URL` at, so the hard dollar ceiling holds for any agent, not only the one with hooks. → [02-cost](docs/02-cost-and-models.md)

### ✅ Verify → your first run
```bash
compass doctor      # validate the install — expect "0 error" (quickstart now exits non-zero if it fails)
compass status      # is compass active here, and what's loaded?
```
The plugin install gives you the hooks, agents and commands, but not the `compass` CLI — `doctor`, `status`, `bench`, `redteam`, `gate` and the rest need the clone/quickstart or Homebrew install.

Then open your agent as usual. Feel it in a minute: ask for a dangerous command (blocked), run `/review` on your diff, or `compass route "<task>"` to see the tier it picks. No tokens, no signup.

---

## What's in the box

Everything below is **on after one install** or a single opt-in — the autonomous loops sit on top. Each row links to the detail.

| | Capability | One line | Deep dive |
|---|---|---|---|
| 🔁 | **Autonomous SDLC** | the review → security → tests → cross-audit → **auto-fix → re-review** loop; you merge | [09-sdlc](docs/09-sdlc.md) |
| 🩺 | **CI auto-fix** | no CI failure goes unhandled: red PR checks feed the fix loop; red main gets one free rerun, then a `ci-fix/*` PR | [09-sdlc](docs/09-sdlc.md) |
| 🔄 | **Loop engineering** | the five moves wired up: `morning-triage` discovery · `pr-shepherd` takes every open PR to the merge gate (on demand, `/loop 15m /pr-shepherd`, or `compass schedule add pr-shepherd --twice-daily` unattended) · an acting/skeptic evaluator · `compass digest` · per-day budget cap | [20-loops](docs/20-loops.md) |
| 🛰️ | **The fleet** | the loop, scheduled across *all* your repos through a test gate; approve from your phone | [14-fleet](docs/14-fleet.md) |
| 👥 | **The crew + workflows** | cost-tiered expert subagents · slash-commands · dynamic workflows that fact-check each other | [agents roster](docs/agents-roster.md) · [12](docs/12-every-agent.md) · [13](docs/13-workflows.md) |
| 🛡 | **Guardrails & scanning** | a hook layer that blocks disasters, catches secrets (write-hook + `compass scan`), auto-formats, keeps a JSONL audit log | [16-hardening](docs/16-hardening-and-frontier.md) |
| 🧪 | **Red-team hardening** | 413-case, 12-class corpus with per-class P/R; `--detector` benchmarks any guardrail; defends vs prompt-injection, config poisoning, safety-override, malware & insecure code | [17-red-team](docs/17-red-team.md) |
| ⚑ | **Flow gate** | taint a session on outside content, then warn/ask before an action that can carry data out · `compass flow` · `⚑ untrusted` status badge · not a sandbox | [36-flow-gate](docs/36-flow-gate.md) |
| 📌 | **Tool pinning** | hash MCP launch specs, skills, agents, commands, hook scripts and plugins into a lockfile; flag what changed since you approved it, warn/ask when a changed one is called · `compass pin` · detects change, not malice | [37-tool-pinning](docs/37-tool-pinning.md) |
| 🧬 | **Mutation gate** | break the changed lines one at a time in a throwaway worktree and check your tests fail; survivors are tests that assert nothing · `compass mutate` · text-level, one test run per mutant | [38-mutation-gate](docs/38-mutation-gate.md) |
| 🧭 | **Cost-tier router** | a standalone, reusable module — keyword heuristic → optional classifier → judge cascade; eval-gated | [router/](router/) |
| 🎚 | **Profiles & one policy** | `compass profile strict\|standard\|solo` · tighten-only `.compass/policy.conf` · fail-closed hooks · `compass scan --config` audits your own agent config | [30-advanced](docs/30-advanced-config.md) |
| 🔏 | **Verified install** | one-line install that verifies the attestation first · install record · `compass repair` · record-driven uninstall · `--only budget` | [31-distribution](docs/31-distribution.md) |
| 🧰 | **The compass CLI** | `onboard · impact · drift · scan · profile · flow · redteam · audit-plugin · gate · sandbox · verify · repair · audit-log · spend · dashboard` | [11-using](docs/11-using-compass.md) |
| 🚦 | **Cross-agent enforcement** | `compass gate` — a localhost proxy that hard-caps spend for Codex/Gemini/any SDK, not just Claude Code | [02-cost](docs/02-cost-and-models.md) |
| 🔍 | **Plugin-security scanner** | `compass audit-plugin` — vet a third-party plugin/marketplace (injection · tool-poisoning · unpinned MCP · fetch-exec) before you install it | [17-red-team](docs/17-red-team.md) |
| 📋 | **Procurement evidence** | the five questions a security review asks, each answered with a local artifact: SIEM-exportable audit trail, OWASP Agentic mapping, SARIF from the scanners (`--sarif`), what a local-first layer can't claim | [32-procurement](docs/32-procurement.md) · [33-sarif](docs/33-sarif.md) |
| 🔌 | **MCP + LSP** | curated, **version-pinned** MCP servers + opt-in language-server intelligence | [04](docs/04-mcp.md) · [06](docs/06-lsp.md) |
| 🪪 | **Every agent, one source** | Claude Code · Codex · Gemini — plus Cursor/Windsurf/Copilot via the [`AGENTS.md`](https://agents.md/) standard | [12-every-agent](docs/12-every-agent.md) |
| 💸 | **Live budget ceiling** | a hard cap that halts the session before the next tool call (`COMPASS_MAX_USD`), plus a per-day cap for unattended loops | [02-cost](docs/02-cost-and-models.md) |

---

## Safety, honesty & status

Built to be **trusted before it's run** — and honest about its limits.

- **You own the irreversible.** Agents prepare; humans push, merge, deploy. Required checks + code-owner approval enforce it.
- **Readable & reversible.** The one-line installer verifies the release's provenance before extracting or running it and refuses without a verifier; the installer backs up what it replaces and uninstall removes only what the install record lists. Pin a tag, not `main`.
- **Guardrails reduce footguns; they are not a security boundary.** Keep least-privilege credentials and review your diffs. For untrusted code, `compass sandbox` is a real boundary. Red-team hardening is defense-in-depth, not immunity — the cardinal rule (external content is data, not instructions) and the human gate are what actually hold.
- **What talks to the network.** compass phones home to nothing. The pinned MCP servers reach the endpoints you'd expect (library docs, URLs you request); hooks are short, commented shell scripts in `claude/hooks/` — disable any in your settings.

> **Status: beta.** The core — manual, hooks, subagents, commands, MCP, plugin — is stable, dogfooded daily, and eval-gated in CI (guardrails + red-team scored on labeled corpora; run `compass bench` yourself). The **SDLC pipeline** is newer: statically validated in CI, exercised via a smoke-test you run on your own repo. Managed-guardrail adapters are contract-tested, with live cloud-backend calls unverified in CI (need your creds). **Dynamic workflows** are a research preview. The human merge/deploy gate is permanent, by design. → [full details](docs/17-red-team.md)

---

## Docs

**[Start here → Using compass](docs/11-using-compass.md)** — install, the pieces in plain language, the daily workflow.
**[The thesis → Loop engineering](docs/loop-engineering.md)** — why iteration-under-a-gate beats a one-shot guess.
**[In practice → The five moves](docs/20-loops.md)** — each move of a self-running loop, mapped to the primitive that builds it.
**[Config → Advanced config](docs/30-advanced-config.md)** — profiles, tighten-only repo overrides, fail-closed hooks, one policy for every harness, `compass scan --config`.
**[Install → Distribution](docs/31-distribution.md)** — verified one-line install, install record, repair, uninstall, budget-only install.

**[Enterprise → Procurement evidence](docs/32-procurement.md)** — what to hand a security review; **[SARIF output](docs/33-sarif.md)** — compose the scanners with GitHub code scanning and native security review. **[Review benchmark](docs/34-review-benchmark.md)** — labeled PR corpus, any reviewer plugs in, precision/recall with intervals; **[Native-guard head-to-head](docs/35-native-head-to-head.md)** — the harness that scores the harness's own classifier on the same corpus.
**[Flow gate](docs/36-flow-gate.md)** — taint on untrusted input, a gate on actions that can carry data out; what it stops, what it doesn't, and the corpus behind it.

**[Tool pinning](docs/37-tool-pinning.md)** — a tool you approved can change later; a lockfile of what you approved, and what a static check can and cannot see.
**[Mutation gate](docs/38-mutation-gate.md)** — do the tests for a change fail when the change is wrong? Break each changed line, rerun, count survivors.
**[Fundamentals → The layers](docs/22-the-layers.md)** — prompt/context/harness/loop/graph, dated and evidence-graded, with a rubric for the next one.
**[Fundamentals → Context](docs/23-context.md)** — the context window as a budget you spend, not a container you fill.
**[Fundamentals → Harness](docs/24-harness.md)** — everything around the model that isn't the model, and the evidence it moves outcomes more than the model does.
**[Fundamentals → The gate](docs/25-the-gate.md)** — a loop without a gate is just an agent talking to itself; generator vs. evaluator, and what makes a gate real vs. asserted.
**[Fundamentals → Verification](docs/26-verification.md)** — the ladder of what counts as proof, from "the model said so" to a human watching it run.
**[Fundamentals → Orchestration](docs/27-orchestration.md)** — when fan-out earns its cost, the single-agent vs multi-agent disagreement, and graph engineering graded honestly.
**[Fundamentals → Ablation](docs/28-ablation.md)** — make every config rule defend itself with a number, or admit your corpus never tested it.
**[Fundamentals → Glossary](docs/29-glossary.md)** — every term from this series, alphabetized and graded, so you can look one up mid-sentence.

[Philosophy](docs/00-philosophy.md) · [Architecture](docs/01-architecture.md) · [Cost & models](docs/02-cost-and-models.md) · [Customize](docs/03-customize.md) · [Advanced config](docs/30-advanced-config.md) · [Distribution](docs/31-distribution.md) · [MCP](docs/04-mcp.md) · [Plugin & team rollout](docs/05-plugin.md) · [LSP](docs/06-lsp.md) · [Practices](docs/07-practices.md) · [Defaults](docs/08-defaults.md) · [SDLC](docs/09-sdlc.md) · [Roadmap](docs/10-roadmap.md) · [Every agent](docs/12-every-agent.md) · [Workflows](docs/13-workflows.md) · [Fleet](docs/14-fleet.md) · [Competitive audit](docs/15-competitive-audit.md) · [Hardening](docs/16-hardening-and-frontier.md) · [Red-team](docs/17-red-team.md) · [Benchmark](docs/18-benchmark.md) · [Provenance](docs/19-provenance.md) · [Loops](docs/20-loops.md) · [Run any framework](docs/21-run-any-framework.md) · [The layers](docs/22-the-layers.md) · [Context](docs/23-context.md) · [Harness](docs/24-harness.md) · [The gate](docs/25-the-gate.md) · [Verification](docs/26-verification.md) · [Orchestration](docs/27-orchestration.md) · [Ablation](docs/28-ablation.md) · [Glossary](docs/29-glossary.md) · [Flow gate](docs/36-flow-gate.md) · [Agents roster](docs/agents-roster.md) · [Router module](router/README.md) · [ADRs](docs/adr/)

<div align="center"><br><sub>MIT · built to be shared · contributions welcome</sub></div>
