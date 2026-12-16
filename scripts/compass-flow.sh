#!/usr/bin/env bash
# compass-flow.sh — the human view of the flow gate (claude/hooks/flow-gate.sh).
#
#   compass flow                 effective policy, the egress allowlist, recent gated actions
#   compass flow --eval          replay the labeled trace corpus through the real hook
#   compass flow allow HOST...   add hosts to ~/.compass/egress-allow (user-level only)
#   compass flow check CMD       would this Bash command be gated in a tainted session?
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../claude/hooks/lib/common.sh
. "$ROOT/claude/hooks/lib/common.sh"
# shellcheck source=../claude/hooks/lib/policy.sh
. "$ROOT/claude/hooks/lib/policy.sh"
HOME_C="${COMPASS_HOME:-$HOME/.compass}"
ALLOW="$HOME_C/egress-allow"

usage() { sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

case "${1:-}" in
  -h|--help|help) usage ;;
  --eval) exec bash "$ROOT/scripts/test-flow-gate.sh" ;;
  allow)
    shift; [ $# -gt 0 ] || { usage >&2; exit 2; }
    mkdir -p "$HOME_C"
    for h in "$@"; do
      h="$(printf '%s' "$h" | tr '[:upper:]' '[:lower:]')"
      case "$h" in ''|*[!a-z0-9.:_-]*) echo "compass flow: '$h' is not a hostname (use host or .suffix, no scheme or path)" >&2; exit 2 ;; esac
      grep -qxF "$h" "$ALLOW" 2>/dev/null || printf '%s\n' "$h" >>"$ALLOW"
      echo "allowed: $h"
    done ;;
  check)
    shift; [ $# -gt 0 ] || { usage >&2; exit 2; }
    why="$(flow_egress_reason Bash "$*" "$ALLOW")"
    if [ -n "$why" ]; then echo "gated in a tainted session: $why"; exit 1; fi
    echo "not gated: no outbound action a string policy can see" ;;
  '')
    f="$(compass_policy flow)"; e="$(compass_policy flow_enforce)"
    mode="warn (tell the model, log it)"; [ "$e" = 1 ] && mode="ask (a human approves; denied when headless)"
    [ "$f" = 0 ] && mode="off"
    printf 'flow gate: %s   [flow=%s flow_enforce=%s · profile %s]\n' "$mode" "$f" "$e" "$(compass_profile_name)"
    printf 'allowlist: %s\n' "$POLICY_EGRESS_ALLOW_DEFAULT"
    if [ -s "$ALLOW" ]; then printf '   + yours (%s): %s\n' "$ALLOW" "$(grep -v '^[[:space:]]*#' "$ALLOW" | tr '\n' ' ')"
    else printf '   + yours: none   (compass flow allow HOST)\n'; fi
    n="$(find "$HOME_C/sessions" -name '*.taint' -mtime -1 2>/dev/null | wc -l | tr -d ' ')"
    printf 'sessions that read untrusted content in the last 24h: %s\n' "$n"
    if [ -f "$HOME_C/audit.jsonl" ] && have jq; then
      printf 'recent gated actions:\n'
      jq -r 'select(.rule=="flow-egress") | "  \(.ts)  \(.decision)  \(.repo)  \(.detail)"' "$HOME_C/audit.jsonl" 2>/dev/null | tail -8 | grep . \
        || printf '  none yet\n'
    fi ;;
  *) echo "compass flow: unknown argument '$1'" >&2; usage >&2; exit 2 ;;
esac
