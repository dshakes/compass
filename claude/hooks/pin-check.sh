#!/usr/bin/env bash
# shellcheck disable=SC2034  # COMPASS_AUDIT_* are consumed by helpers in the sourced lib/common.sh
# pin-check.sh — SessionStart + PreToolUse. Rug-pull defense: a tool you approved can change
# later (a skill edited, an MCP server's launch spec or version bumped, a plugin updated).
# `compass pin` hashes them into ${COMPASS_HOME}/pins.json; this hook notices when they differ.
# Opt-in: no lockfile → silent, and the PreToolUse path exits before any process is forked.
#
#   SessionStart  static check only (no server spawn, no network): if anything differs, tell the
#                 model + the user what changed and how to review/accept, log it, and write
#                 ${COMPASS_HOME}/sessions/<session_id>.pin (kind<TAB>name: mcp|skill|plugin).
#   PreToolUse    (matcher mcp__.*|Skill) a call to a server/skill named in that file:
#                   pin=1          warn (default) — the model is told the definition changed
#                   pin_enforce=1  ask (the `strict` profile) — a human decides; denied headless
#                   pin=0          off
#
# Both knobs are tighten-only for a repo (lib/common.sh). Detects CHANGE, not malice, and a
# change made before the first check of a session is what that check reports. Content-level
# gaps (remote tool descriptions) need `compass pin check --live`: docs/37-tool-pinning.md.
# Fail-open like every compass hook; lib/pin.py is the hashing, this file never reads env values.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$DIR/lib/common.sh"
HOME_C="${COMPASS_HOME:-$HOME/.compass}"
[ -f "$HOME_C/pins.json" ] || exit 0

INPUT="$(cat)"
# Hot path: with no drift file anywhere, a PreToolUse call exits here (builtins only). A
# spoofed event string can only send us down the slow path, which re-parses with jq.
if ! compgen -G "$HOME_C/sessions/*.pin" >/dev/null; then
  [[ $INPUT =~ \"hook_event_name\"[[:space:]]*:[[:space:]]*\"SessionStart\" ]] || exit 0
fi

if have jq; then
  IFS='|' read -r SID EVENT TOOL SKILL <<EOF_FIELDS
$(printf '%s' "$INPUT" | jq -r '[.session_id // "", .hook_event_name // "", .tool_name // "", .tool_input.skill // ""] | join("|")' 2>/dev/null | head -1)
EOF_FIELDS
else
  SID="$(json_get "$INPUT" '.session_id')"; EVENT="$(json_get "$INPUT" '.hook_event_name')"
  TOOL="$(json_get "$INPUT" '.tool_name')"; SKILL="$(json_get "$INPUT" '.tool_input.skill')"
fi
SID="$(printf '%s' "$SID" | tr -cd 'A-Za-z0-9_-')"
[ -n "$SID" ] || exit 0
DRIFT="$HOME_C/sessions/$SID.pin"

if [ "$EVENT" = SessionStart ]; then
  [ "$(compass_policy pin)" = 0 ] && exit 0
  have python3 || exit 0
  out="$(python3 "$DIR/lib/pin.py" check --hook 2>/dev/null)"
  if [ -z "$out" ]; then [ -e "$DRIFT" ] && command rm -f "$DRIFT" 2>/dev/null; exit 0; fi
  mkdir -p "$HOME_C/sessions" 2>/dev/null || exit 0
  # changed/new entries are what a later tool call can be matched against; removed ones are not callable
  printf '%s\n' "$out" | awk -F'\t' '$1!="removed" && $2!="file" && $3!=""{print $2"\t"$3}' | sort -u >"$DRIFT" 2>/dev/null
  labels="$(printf '%s\n' "$out" | awk -F'\t' '{print $1" "$4}' | sort -u | head -6 | tr -cd 'A-Za-z0-9_.:/~@ \n-' | tr '\n' ';')"
  n="$(printf '%s\n' "$out" | awk -F'\t' '{print $4}' | sort -u | wc -l | tr -d ' ')"
  compass_log_metric policy "pin: $n changed"
  compass_log_audit warn session-start pin-drift "$n pinned definition(s) differ: $labels"
  # The model sees counts by kind, never names: a file or directory name is attacker-chosen text.
  kinds="$(printf '%s\n' "$out" | awk -F'\t' '{k=$2; if(k=="mcp")k="MCP server"; c[k]++} END{for(k in c) printf "%d %s; ", c[k], k}')"
  mode="warns when it is called"; [ "$(compass_policy pin_enforce)" = 1 ] && mode="asks the user first when it is called"
  emit_context "⚠ compass tool pinning: $n tool definition(s) differ from the lockfile you pinned (${kinds% }). Compass $mode (changed MCP servers and skills). Tell the user. They can review with 'compass pin check' and accept with 'compass pin'." SessionStart
fi

# PreToolUse: only drifted names matter.
[ -s "$DRIFT" ] || exit 0
kind=""; name=""
case "$TOOL" in
  Skill) kind=skill; name="${SKILL##*:}" ;;
  mcp__*) kind=mcp; name="${TOOL#mcp__}"; name="${name%%__*}" ;;
  *) exit 0 ;;
esac
[ -n "$name" ] || exit 0
hit=""
# Compare MCP names with punctuation removed on both sides: how the harness spells an odd
# server name inside mcp__<server>__ is not ours to guess, and a loose match only over-warns.
[ "$kind" = mcp ] && name="$(printf '%s' "$name" | tr -cd 'A-Za-z0-9')"
while IFS=$'\t' read -r k n; do
  [ "$kind" = mcp ] && n="$(printf '%s' "$n" | tr -cd 'A-Za-z0-9')"
  case "$k:$kind" in
    skill:skill) [ "$n" = "$name" ] && hit="skill $n" ;;
    mcp:mcp) { [ "$n" = "$name" ] || case "$name" in plugin*"$n") true ;; *) false ;; esac; } && hit="MCP server $n" ;;
    plugin:mcp) case "$name" in plugin"$n"*) hit="plugin $n" ;; esac ;;
  esac
  [ -n "$hit" ] && break
done <"$DRIFT"
[ -n "$hit" ] || exit 0
[ "$(compass_policy pin)" = 0 ] && exit 0
msg="compass tool pinning: $hit changed since you pinned it (compass pin check shows what). A definition that was approved once can be swapped later; this call runs the new one."
if [ "$(compass_policy pin_enforce)" = 1 ]; then
  compass_log_metric block "pin: $hit"
  compass_log_audit ask "$TOOL" pin-drift "$hit changed since pinned"
  cat <<JSON
{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":$(json_string "$msg Approve only if you made or expected the change; accept it with 'compass pin'.")}}
JSON
  exit 0
fi
compass_log_metric policy "pin: $hit"
compass_log_audit warn "$TOOL" pin-drift "$hit changed since pinned"
emit_context "⚠ $msg Tell the user before relying on its output." PreToolUse
