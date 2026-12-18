#!/usr/bin/env bash
# compass-mutate.sh — mutation gate: do the tests for a change actually fail when the change is wrong?
#
#   compass mutate [--base REF] [--files PATH ...] [--all-lines] [--max N] [--min-score PCT]
#                  [--timeout SECS] [--in-place] [--json] -- TEST_CMD...
# Default: mutate lines changed vs REF in a throwaway git worktree; --in-place mutates the real
# files (refuses ones with uncommitted changes). Exit 1 under --min-score, 2 on usage/baseline error.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v python3 >/dev/null 2>&1 || { echo "compass mutate: python3 required" >&2; exit 2; }
case "${1:-}" in
  -h|--help|help) sed -n '2,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
exec python3 "$ROOT/scripts/compass-mutate.py" "$@"
