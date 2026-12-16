#!/usr/bin/env bash
# install.sh — wire this repo into your live ~/.claude and ~/.codex.
#
# Idempotent. Backs up anything it would replace into a timestamped folder.
# Default is symlink (edit in-repo, version it, `git pull` to update everyone).
#
#   ./install.sh                  # symlink into ~/.claude and ~/.codex
#   ./install.sh --copy           # copy instead of symlink
#   ./install.sh --dry-run        # show what would happen, change nothing
#   ./install.sh --claude-only    # skip Codex
#   ./install.sh --codex-only     # skip Claude
#   ./install.sh --gemini         # ALSO feed the same manual to Gemini CLI (~/.gemini/GEMINI.md)
#   ./install.sh --only budget    # ONLY the interactive-session spend cap (see docs/31-distribution.md)
#
# Every path it creates is written to ${COMPASS_HOME:-~/.compass}/install.json — the record
# `compass repair` and scripts/uninstall.sh work from (needs jq to write).
set -euo pipefail

# COMPASS_REPO_ROOT lets a packaged install (Homebrew) point the symlink sources at a
# stable path that survives upgrades. Unset → resolve from our own location (git clone).
REPO="${COMPASS_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
CLAUDE_SRC="$REPO/claude"
CODEX_SRC="$REPO/codex"
CLAUDE_DST="$HOME/.claude"
CODEX_DST="$HOME/.codex"
GEMINI_DST="$HOME/.gemini"
STAMP="$(date +%Y%m%d-%H%M%S)-$$"   # PID suffix: same-second re-runs get distinct backup dirs
BACKUP="$HOME/.claude/backups/compass-$STAMP"
trap 'printf "\ninstall aborted midway — nothing is lost: anything replaced is in %s\nre-run ./install.sh to finish (idempotent).\n" "$BACKUP" >&2' ERR

MODE="symlink"; ONLY=""; DRY=0; DO_CLAUDE=1; DO_CODEX=1; DO_GEMINI=0; DO_CLI=1
want_only=0
for arg in "$@"; do
  if [ "$want_only" = 1 ]; then ONLY="$arg"; want_only=0; continue; fi
  case "$arg" in
    --only) want_only=1 ;;
    --copy) MODE="copy" ;;
    --dry-run) DRY=1 ;;
    --claude-only) DO_CODEX=0 ;;
    --codex-only) DO_CLAUDE=0 ;;
    --gemini) DO_GEMINI=1 ;;
    --no-cli) DO_CLI=0 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown flag: $arg" >&2; exit 1 ;;
  esac
done
[ "$want_only" = 1 ] && { echo "install: --only takes: budget" >&2; exit 1; }
case "$ONLY" in ""|budget) ;; *) echo "install: --only takes: budget" >&2; exit 1 ;; esac

say()  { printf '  %s\n' "$*"; }
hdr()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
run()  { if [ "$DRY" = 1 ]; then say "[dry-run] $*"; else "$@"; fi; }

# Install record: one "type<TAB>path<TAB>src" line per thing we create (symlink|copy|rcline|block).
RECORD=""
rec() { [ "$DRY" = 1 ] || RECORD="$RECORD$1"$'\t'"$2"$'\t'"$3"$'\n'; }
write_record() {
  [ "$DRY" = 1 ] && return
  local home="${COMPASS_HOME:-$HOME/.compass}" f ver sha old
  f="$home/install.json"
  command -v jq >/dev/null 2>&1 || { say "warn: jq missing — install record not written (repair/uninstall fall back to legacy behavior)"; return; }
  ver="$(jq -r .version "$REPO/plugins/core/.claude-plugin/plugin.json" 2>/dev/null)"
  sha="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo "${COMPASS_INSTALL_SHA:-}")"
  old="$(cat "$f" 2>/dev/null || true)"; [ -n "$old" ] || old='{}'
  # A corrupt record must not abort an install that already changed files: keep it aside, start fresh.
  printf '%s' "$old" | jq -e 'type == "object"' >/dev/null 2>&1 || { mv "$f" "$f.corrupt.$$" 2>/dev/null; say "warn: install record was not valid JSON — moved aside"; old='{}'; }
  mkdir -p "$home"
  # Re-install updates the record; entries from earlier runs (e.g. a prior --codex-only) are kept.
  printf '%s' "$RECORD" | jq -R -s --argjson old "$old" --arg v "$ver" --arg sha "$sha" --arg mode "$MODE" \
    --arg repo "$REPO" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{version:$v, sha:$sha, mode:$mode, repo:$repo, installed_at:$ts,
      paths: (((split("\n") | map(select(length>0) | split("\t") | {type:.[0], path:.[1], src:.[2]})) + ($old.paths // [])) | unique_by(.path))}' \
    >"$f.tmp.$$" && mv "$f.tmp.$$" "$f" && say "install record: ${f#$HOME/}"
}

# Link or copy SRC -> DST, backing up an existing real DST first.
# Only removes symlinks that point into this repo; anything else — a real
# file, a dir, or a symlink owned by the user's own setup — is backed up.
place() {
  local src="$1" dst="$2"
  [ -e "$src" ] || { say "skip (missing): $src"; return; }
  if [ -L "$dst" ] && readlink "$dst" | grep -qF "$REPO"; then
    run rm -f "$dst"                                     # ours from a previous run — replace
  elif [ -e "$dst" ] || [ -L "$dst" ]; then              # -L: preserve foreign symlinks too
    run mkdir -p "$BACKUP/$(dirname "${dst#$HOME/}")"
    run mv "$dst" "$BACKUP/${dst#$HOME/}"
    say "backed up: ${dst#$HOME/}"
  fi
  run mkdir -p "$(dirname "$dst")"
  if [ "$MODE" = "symlink" ]; then run ln -s "$src" "$dst"; rec symlink "$dst" "$src"; say "linked: ${dst#$HOME/} -> ${src#$REPO/}"
  else run cp -R "$src" "$dst"; rec copy "$dst" "$src"; say "copied: ${dst#$HOME/}"; fi
}

# Shipped settings + optional personal overlay (claude/settings.local.json,
# gitignored). Overlay present → deep-merge into settings.merged.json (also
# gitignored) and place that; absent → place the shipped file untouched.
# The active `compass profile` can also re-render it (fail_closed → onFailure:"block" on
# the security hooks); scripts/compass-profile.sh owns that render so both paths agree.
place_settings() {
  local shipped="$CLAUDE_SRC/settings.json" overlay="$CLAUDE_SRC/settings.local.json" src
  local fc; fc="$("$REPO/scripts/compass-profile.sh" --get fail_closed 2>/dev/null)"
  if [ ! -f "$overlay" ] && [ "$fc" != 1 ]; then place "$shipped" "$CLAUDE_DST/settings.json"; return; fi
  if ! command -v jq >/dev/null 2>&1; then
    say "warn: settings.local.json or a fail-closed profile present but jq missing — installing shipped defaults only"
    place "$shipped" "$CLAUDE_DST/settings.json"; return
  fi
  if [ "$DRY" = 1 ]; then
    say "[dry-run] render settings.json (+ settings.local.json, profile) -> settings.merged.json, then link it"
    return
  fi
  src="$("$REPO/scripts/compass-profile.sh" --settings-file)"
  [ -f "$overlay" ] && say "merged personal overlay: settings.local.json"
  [ "$fc" = 1 ] && say "profile is fail-closed: security hooks get onFailure=block"
  place "$src" "$CLAUDE_DST/settings.json"
}

chmodx() { [ "$DRY" = 1 ] && return; find "$1" -name '*.sh' -not -path '*/fixtures/*' -exec chmod +x {} + 2>/dev/null || true; }

# Bake the `compass` CLI onto PATH: symlink into ~/.local/bin (repo-location-independent)
# and, if that dir isn't on PATH, add it to the shell rc once (marker-tagged for clean removal).
install_cli() {
  local bindir="$HOME/.local/bin" src="$REPO/bin/compass" dst
  dst="$bindir/compass"
  hdr "compass CLI  →  $dst"
  run mkdir -p "$bindir"
  chmodx "$REPO/scripts"; [ "$DRY" = 1 ] || chmod +x "$src" 2>/dev/null || true
  if [ -L "$dst" ] && readlink "$dst" | grep -qF "$REPO"; then run rm -f "$dst"
  elif [ -e "$dst" ] || [ -L "$dst" ]; then run mkdir -p "$BACKUP"; run mv "$dst" "$BACKUP/compass"; say "backed up: ~/.local/bin/compass"; fi
  run ln -s "$src" "$dst"; rec symlink "$dst" "$src"; say "linked: ~/.local/bin/compass -> ${src#$REPO/}"
  case ":$PATH:" in
    *":$bindir:"*) say "~/.local/bin already on PATH ✓  — try: compass impact" ;;
    *)
      local rc=""
      case "${SHELL##*/}" in
        zsh)  rc="$HOME/.zshrc" ;;
        bash) # first rc bash actually sources: .bashrc, else .bash_profile, else .profile (Ubuntu default)
          for f in "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.profile"; do
            [ -f "$f" ] && { rc="$f"; break; }
          done
          [ -n "$rc" ] || rc="$HOME/.profile" ;;
      esac
      if [ -n "$rc" ] && [ "$DRY" = 0 ]; then
        if grep -q 'compass CLI on PATH' "$rc" 2>/dev/null; then rec rcline "$rc" -; say "PATH line already in ${rc#$HOME/}"
        else printf '\n# compass CLI on PATH (added by compass install)\nexport PATH="$HOME/.local/bin:$PATH"\n' >>"$rc"
          rec rcline "$rc" -
          say "added ~/.local/bin to PATH in ${rc#$HOME/} — run: source ~/${rc#$HOME/}"; fi
      else say "add ~/.local/bin to your PATH, then: compass impact"; fi ;;
  esac
}

# Codex config is precious (plugins, marketplaces, trusted projects). Never
# clobber it: if it exists, append our cost profiles once (marker-delimited,
# inert until `--profile` is used). Only symlink the full template when absent.
MARK_BEGIN="# >>> compass profiles >>>"
MARK_END="# <<< compass profiles <<<"
merge_codex_profiles() {
  local dst="$1"
  if [ ! -e "$dst" ]; then place "$CODEX_SRC/config.toml" "$dst"; return; fi
  if grep -qF "$MARK_BEGIN" "$dst" 2>/dev/null; then [ "$DRY" = 1 ] || rec block "$dst" -; say "profiles already present: ${dst#$HOME/}"; return; fi
  say "appending cost profiles to existing config (preserving plugins/projects): ${dst#$HOME/}"
  [ "$DRY" = 1 ] && return
  rec block "$dst" -
  cat >>"$dst" <<TOML

$MARK_BEGIN
# Cost/quality tiers — parity with the Claude subagent model tiers.
# Use with: codex --profile {deep|standard|cheap}. Inert otherwise.
[profiles.deep]
model_reasoning_effort = "xhigh"
approval_policy = "on-request"

[profiles.standard]
model_reasoning_effort = "high"
approval_policy = "on-request"

[profiles.cheap]
model_reasoning_effort = "low"
approval_policy = "on-failure"
$MARK_END
TOML
}

# Codex hooks (flow gate): never clobber an existing hooks.json. The template's repo path is
# rendered into ${COMPASS_HOME}/codex-hooks.json (writable even for a packaged install), which
# is then placed like any other file. Codex asks you to trust the hook on first run (/hooks).
place_codex_hooks() {
  local dst="$1" home="${COMPASS_HOME:-$HOME/.compass}"
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    if [ -L "$dst" ] && readlink "$dst" | grep -qF "$home/codex-hooks.json"; then run rm -f "$dst"; else say "kept existing ${dst#$HOME/} (add the flow gate by hand: codex/hooks.json)"; return; fi
  fi
  [ "$DRY" = 1 ] && { say "[dry-run] render codex/hooks.json -> ${home#$HOME/}/codex-hooks.json, place at ${dst#$HOME/}"; return; }
  mkdir -p "$home"
  python3 -c 'import sys;print(open(sys.argv[1]).read().replace("__COMPASS_REPO__",sys.argv[2]),end="")' \
    "$CODEX_SRC/hooks.json" "$REPO" >"$home/codex-hooks.json" || { say "warn: could not render Codex hooks"; return; }
  place "$home/codex-hooks.json" "$dst"
}

# Standalone spend cap: just budget-gate.sh (+ the lib/profiles it sources) under
# ~/.compass/budget/. Touches NOTHING in ~/.claude — you paste the hook snippet yourself.
if [ "$ONLY" = budget ]; then
  B="${COMPASS_HOME:-$HOME/.compass}/budget"
  hdr "compass budget cap only  →  $B"
  run mkdir -p "$B"
  for n in budget-gate.sh lib profiles; do place "$CLAUDE_SRC/hooks/$n" "$B/$n"; done
  [ "$DRY" = 1 ] || chmod +x "$CLAUDE_SRC/hooks/budget-gate.sh" 2>/dev/null || true
  write_record
  hdr "Next"
  say "1. add to ~/.claude/settings.json under hooks:"
  say '   "PreToolUse": [{"matcher": "*", "hooks": [{"type": "command", "command": "$HOME/.compass/budget/budget-gate.sh"}]}]'
  say "2. set a cap:  export COMPASS_MAX_USD=5   (session)   COMPASS_MAX_USD_DAY=20   (daily)"
  say "details: docs/31-distribution.md"
  exit 0
fi

hdr "compass installer  (mode: $MODE$( [ "$DRY" = 1 ] && printf ', dry-run' ))"
say "repo:   $REPO"

if [ "$DO_CLAUDE" = 1 ]; then
  hdr "Claude Code  →  $CLAUDE_DST"
  say "note: replaces your global ~/.claude config (settings, CLAUDE.md, agents, skills, hooks…)"
  say "      with links into this repo. Originals are backed up; --copy avoids symlinks;"
  say "      personal overrides go in claude/settings.local.json (kept out of git)."
  run mkdir -p "$CLAUDE_DST"
  place_settings
  place "$CLAUDE_SRC/CLAUDE.md"       "$CLAUDE_DST/CLAUDE.md"
  place "$CLAUDE_SRC/statusline.sh"   "$CLAUDE_DST/statusline.sh"
  place "$CLAUDE_SRC/agents"          "$CLAUDE_DST/agents"
  place "$CLAUDE_SRC/commands"        "$CLAUDE_DST/commands"
  place "$CLAUDE_SRC/skills"          "$CLAUDE_DST/skills"
  place "$CLAUDE_SRC/workflows"       "$CLAUDE_DST/workflows"
  place "$CLAUDE_SRC/hooks"           "$CLAUDE_DST/hooks"
  place "$CLAUDE_SRC/output-styles"   "$CLAUDE_DST/output-styles"
  chmodx "$CLAUDE_SRC/hooks"; chmodx "$CLAUDE_SRC/skills"
  [ "$DRY" = 1 ] || chmod +x "$CLAUDE_SRC/statusline.sh" 2>/dev/null || true
fi

if [ "$DO_CODEX" = 1 ]; then
  hdr "Codex  →  $CODEX_DST"
  run mkdir -p "$CODEX_DST"
  merge_codex_profiles "$CODEX_DST/config.toml"   # never clobbers an existing config
  place "$CODEX_SRC/AGENTS.md" "$CODEX_DST/AGENTS.md"
  place_codex_hooks "$CODEX_DST/hooks.json"
fi

if [ "$DO_GEMINI" = 1 ]; then
  hdr "Gemini CLI  →  $GEMINI_DST"
  run mkdir -p "$GEMINI_DST"
  # Same operating manual, one source. Gemini CLI reads ~/.gemini/GEMINI.md by default.
  place "$CLAUDE_SRC/CLAUDE.md" "$GEMINI_DST/GEMINI.md"
  say "tip: to also use per-repo AGENTS.md in Gemini, set context.fileName in ~/.gemini/settings.json:"
  say '      { "context": { "fileName": ["AGENTS.md", "GEMINI.md"] } }'
fi

[ "$DO_CLI" = 1 ] && install_cli

write_record
hdr "Done."
[ -d "$BACKUP" ] && say "Backups of anything replaced: $BACKUP"
say "Next: open Claude Code and run /agents, /status, and /doctor to confirm."
say "      Validate config anytime with:  make doctor"
