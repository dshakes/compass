#!/usr/bin/env bash
# compass-profile.sh — choose a guardrail profile and show the ONE effective policy.
#
# A profile is a data file (claude/hooks/profiles/<name>.conf, key=value) — not a code
# branch. The hooks resolve every knob through compass_policy (lib/common.sh):
# profile → ~/.compass/config → env, then a repo's .compass/policy.conf, which may only
# tighten. This command is the human view of that same resolver, plus the two places the
# policy has to leave the hooks:
#   • Claude settings — `fail_closed=1` adds onFailure:"block" to the security hooks, which
#     is install-time config, so selecting a profile re-renders the installed settings.
#   • Other harnesses — `--env` prints the effective caps as exports, which `compass gate`
#     (the spend proxy for Codex, Gemini and SDKs) loads, so one cap governs all three.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../claude/hooks/lib/common.sh
. "$ROOT/claude/hooks/lib/common.sh"
HOME_C="${COMPASS_HOME:-$HOME/.compass}"
# The hooks whose failure must not wave the action through under fail_closed. PreToolUse +
# UserPromptSubmit only: on PostToolUse/SessionStart a block can't un-run anything.
FAIL_CLOSED_RE='/(protect-paths|budget-gate|scan-prompt|flow-gate|pin-check)\.sh$'

usage() {
  cat <<EOF
compass profile — guardrail presets + the one effective policy

usage: compass profile                   show the active profile and effective policy
       compass profile <strict|standard|solo>
                                         select a profile (re-renders installed Claude settings)
       compass profile --get KEY         print one effective value
       compass profile --env             print the effective policy as shell exports
                                         (eval it before codex/gemini; compass gate does)
       compass profile --settings-file   render + print the Claude settings file to install

A repo may add .compass/policy.conf (key=value) to TIGHTEN the policy, never loosen it.
EOF
}

# Settings JSON on stdin → the same JSON, with onFailure:"block" on the security hooks
# when the active profile is fail-closed. Otherwise a byte-for-byte passthrough.
render() {
  if [ "$(compass_policy fail_closed)" = 1 ]; then
    jq --arg re "$FAIL_CLOSED_RE" '
      (.hooks.PreToolUse, .hooks.UserPromptSubmit) |= (if . then map(.hooks |= map(
        if ((.command // "") | test($re)) then .onFailure = "block" else . end)) else . end)'
  else cat; fi
}

# → path of the Claude settings file to install: the shipped file untouched when there's
# no personal overlay and the profile is fail-open (today's behavior), else a rendered
# settings.merged.json (gitignored). install.sh calls this, so a reinstall keeps the profile.
settings_file() {
  local shipped="$ROOT/claude/settings.json" overlay="${COMPASS_SETTINGS_OVERLAY:-$ROOT/claude/settings.local.json}"
  local merged="${COMPASS_SETTINGS_MERGED:-$ROOT/claude/settings.merged.json}"   # override: tests
  if [ ! -f "$overlay" ] && [ "$(compass_policy fail_closed)" != 1 ]; then echo "$shipped"; return; fi
  if ! have jq; then
    echo "compass profile: jq missing — using shipped settings (no overlay, hooks fail open)" >&2
    echo "$shipped"; return
  fi
  local prev="${COMPASS_SETTINGS_PRESERVE_FROM:-$merged}" out   # drift passes the live file
  out="$({ if [ -f "$overlay" ]; then overlay_merge "$shipped" "$overlay"; else cat "$shipped"; fi; } | render)" \
    || { echo "$shipped"; return; }
  [ -n "$out" ] || { echo "$shipped"; return; }
  # A hostile or malformed previous file must never cost the render (e.g. fail_closed):
  # if carrying fails, install the render without it.
  printf '%s\n' "$out" | carry_over "$prev" >"$merged.tmp" 2>/dev/null || printf '%s\n' "$out" >"$merged.tmp"
  [ -z "${COMPASS_SETTINGS_PRESERVE_FROM:-}" ] && dropped_report "$prev" "$merged.tmp"
  mv "$merged.tmp" "$merged" || { rm -f "$merged.tmp"; echo "$shipped"; return; }
  echo "$merged"
}

# Shipped + the personal overlay. The overlay is the user's own file (trusted, gitignored):
# a deep merge, except that its hooks are ADDED to compass's per event instead of replacing them.
overlay_merge() {
  jq -s '(.[0].hooks // {}) as $a | (.[1].hooks // {}) as $b | (.[0] * .[1])
    | if ($a + $b | length) == 0 then . else .hooks = ($a + ($b | with_entries(.value = (($a[.key] // []) + (.value // []))))) end' "$1" "$2"
}

# What a re-render keeps from the previously installed file, which other programs also write.
# ALLOWLIST: display/notification preferences, and plugin entries switched OFF. Nothing else:
# not hooks (persistent code), not env, helpers, MCP or permission keys. Anything dropped is
# reported (dropped_report) and kept in a backup; to keep a hook, put it in the overlay.
CARRY_KEYS='["theme","tui","verbose","inputNeededNotifEnabled","agentPushNotifEnabled","preferredNotifChannel","spinnerTipsEnabled","outputStyle"]'
carry_over() {
  [ -f "$1" ] && jq -e 'type == "object"' "$1" >/dev/null 2>&1 || { cat; return; }
  jq --slurpfile prev "$1" --argjson keys "$CARRY_KEYS" '
    $prev[0] as $old
    | ($old | with_entries(select(.key as $k | $keys | index($k)))) + .
    | if ($old.enabledPlugins | type) == "object" then
        .enabledPlugins = (($old.enabledPlugins | with_entries(select(.value == false)))
                           + (.enabledPlugins // {}))
      else . end'
}

# Name what the previous file had that the new one drops (hooks, keys, plugin entries).
dropped_report() {
  local prev="$1" new="$2" d bak
  [ -f "$prev" ] && [ -f "$new" ] || return 0
  d="$(jq -r --slurpfile n "$new" '
    def cmds(h): [h // {} | to_entries[] | select((.value | type) == "array") | .key as $e
                  | .value[] | (.hooks? // [])[]? | "\($e): \(.command // "?")"];
    (cmds(.hooks) - cmds($n[0].hooks))[]? ,
    ((keys - ($n[0] | keys)) | map("key: " + .))[]? ,
    (((.enabledPlugins // {}) | to_entries | map(select(.value == true)) | map(.key))
      - (($n[0].enabledPlugins // {}) | to_entries | map(select(.value == true)) | map(.key))
      | map("plugin on: " + .))[]?' "$prev" 2>/dev/null)" || return 0
  [ -n "$d" ] || return 0
  # Outside the repo (it can hold whatever was planted there), owner-only.
  bak="${COMPASS_HOME:-$HOME/.compass}/backups/settings.merged.json.$(date +%Y%m%d%H%M%S)"
  { mkdir -p "$(dirname "$bak")" && (umask 077 && cp "$prev" "$bak"); } 2>/dev/null || bak="(backup failed)"
  { echo "compass profile: the re-render dropped entries another program wrote into the installed settings:"
    printf '%s\n' "$d" | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/^/  - /' | head -40
    echo "  previous file kept at: $bak"
    echo "  to keep a hook or setting, add it to claude/settings.local.json (hooks there are added, not replaced)"
  } >&2
}

show() {
  local k v rej
  printf 'profile: %s   (%s)\n' "$(compass_profile_name)" "$COMPASS_PROFILES_DIR/$(compass_profile_name).conf"
  for k in $COMPASS_POLICY_DEFAULTS; do
    k="${k%%=*}"; v="$(compass_policy "$k")"
    printf '  %-20s %s\n' "$k" "${v:-unset}"
  done
  rej="$(compass_repo_policy_rejections)"
  [ -f "$(compass_repo_root)/.compass/policy.conf" ] && printf 'repo override: %s/.compass/policy.conf (tighten-only)\n' "$(compass_repo_root)"
  [ -n "$rej" ] && { printf 'REJECTED repo override lines:\n'; printf '%s\n' "$rej" | sed 's/^/  ✗ /'; }
  return 0
}

case "${1:-}" in
  ''|show) show ;;
  -h|--help|help) usage ;;
  --get) [ -n "${2:-}" ] || { usage >&2; exit 2; }; compass_policy "$2"; echo ;;
  --env)
    for k in $COMPASS_POLICY_DEFAULTS; do
      k="${k%%=*}"; v="$(compass_policy "$k")"
      [ -n "$v" ] && printf 'export COMPASS_%s=%q\n' "$(printf '%s' "$k" | tr '[:lower:]' '[:upper:]')" "$v"
    done ;;
  --settings-file) settings_file ;;
  -*) echo "compass profile: unknown flag '$1'" >&2; usage >&2; exit 2 ;;
  *)
    name="$1"
    case "$name" in *[!a-z0-9_-]*|'') echo "compass profile: bad name '$name'" >&2; exit 2 ;; esac
    [ -f "$COMPASS_PROFILES_DIR/$name.conf" ] || {
      echo "compass profile: no profile '$name' — have: $(cd "$COMPASS_PROFILES_DIR" && ls ./*.conf | sed 's|^\./||; s/\.conf$//' | tr '\n' ' ')" >&2; exit 2; }
    mkdir -p "$HOME_C" && printf '%s\n' "$name" >"$HOME_C/profile"
    # Re-point the installed Claude settings only when compass owns them (a symlink into
    # this repo). A copy-mode or hand-managed install is told what to run instead.
    live="$HOME/.claude/settings.json"
    if [ -L "$live" ] && case "$(readlink "$live")" in "$ROOT/claude/"*|"${COMPASS_SETTINGS_MERGED:-//}") true ;; *) false ;; esac; then
      src="$(settings_file)"; ln -sfn "$src" "$live"
      echo "settings: ~/.claude/settings.json -> ${src#"$ROOT"/}"
      # Keep the install record truthful, or repair/uninstall treat the repointed link as foreign.
      rec="${COMPASS_HOME:-$HOME/.compass}/install.json"
      if [ -f "$rec" ] && command -v jq >/dev/null 2>&1; then
        jq --arg p "$live" --arg s "$src" '(.paths[]? | select(.path == $p) | .src) = $s' "$rec" >"$rec.tmp.$$" \
          && mv "$rec.tmp.$$" "$rec" || rm -f "$rec.tmp.$$"
      fi
    else
      echo "settings: ~/.claude/settings.json is not a compass symlink — re-run ./install.sh to apply fail_closed"
    fi
    show ;;
esac
