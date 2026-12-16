#!/usr/bin/env bash
# compass-pin.sh — tool-definition pinning (rug-pull defense); the human side of claude/hooks/pin-check.sh.
#
#   compass pin [--live]          pin MCP launch definitions + skill/agent/command/hook/plugin files
#   compass pin check [--live]    what changed since you pinned (exit 1 on drift, 2 if no lockfile)
#   compass pin status            what the lockfile covers, and the effective policy
# --live spawns your configured stdio MCP servers to hash their tool descriptions (never run by a hook).
# Options: --timeout SECS (per server, default 20)  --project DIR.  Lockfile: ~/.compass/pins.json.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../claude/hooks/lib/common.sh
. "$ROOT/claude/hooks/lib/common.sh"
PY="$ROOT/claude/hooks/lib/pin.py"
have python3 || { echo "compass pin: python3 required" >&2; exit 2; }

case "${1:-}" in
  -h|--help|help) sed -n '2,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' ;;
  ''|--*) exec python3 "$PY" write "$@" ;;
  check) shift; exec python3 "$PY" check "$@" ;;
  status)
    shift; python3 "$PY" status "$@" || exit $?
    p="$(compass_policy pin)"; e="$(compass_policy pin_enforce)"; mode="warn (tell the model, log it)"
    [ "$e" = 1 ] && mode="ask (a human approves; denied when headless)"; [ "$p" = 0 ] && mode="off"
    printf 'policy: %s   [pin=%s pin_enforce=%s · profile %s]\n' "$mode" "$p" "$e" "$(compass_profile_name)" ;;
  *) echo "compass pin: unknown argument '$1'" >&2; exit 2 ;;
esac
