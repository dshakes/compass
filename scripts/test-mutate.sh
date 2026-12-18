#!/usr/bin/env bash
# test-mutate.sh — compass mutate: strong vs weak tests, exit codes, sampling, sandbox hygiene,
# --in-place safety, --json, and operator care. Hermetic: tiny throwaway git repos in a temp dir.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
M="$ROOT/scripts/compass-mutate.sh"

pass=0; fail=0
ok() { printf '  \033[32mok\033[0m   %s\n' "$1"; pass=$((pass + 1)); }
no() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=$((fail + 1)); }
has()   { case "$2" in *"$3"*) ok "$1" ;; *) no "$1 (missing '$3' in: $2)" ;; esac; }
lacks() { case "$2" in *"$3"*) no "$1 (unexpectedly contains '$3')" ;; *) ok "$1" ;; esac; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (got '$2', want '$3')"; fi; }
jget()  { python3 -c "import json,sys;print(json.load(sys.stdin)['$1'])"; }

command -v python3 >/dev/null 2>&1 || { echo "python3 required for mutate tests" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "git required for mutate tests" >&2; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/compass-mutate.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# newrepo NAME — an empty repo at $TMP/NAME with one base commit of f (a single line).
newrepo() {
  mkdir -p "$TMP/$1/tests"; git -C "$TMP/$1" init -q
  printf '# base\n' >"$TMP/$1/app.sh"; printf 'x\n' >"$TMP/$1/tests/t.sh"
  git -C "$TMP/$1" add -A; git -C "$TMP/$1" commit -qm base
}

newrepo r1; R="$TMP/r1"
cat >"$R/app.sh" <<'EOS'
# base
# a comment with == in it
check() { if [ "$1" == "ok" ]; then return 0; fi; return 1; }
EOS
printf 'if [ 1 == 1 ]; then :; fi\n' >"$R/tests/t.sh"
git -C "$R" add -A; git -C "$R" commit -qm change
# shellcheck disable=SC2016  # evaluated by the inner bash, not here
STRONG='[ "$(bash -c ". ./app.sh; check ok && echo y")" = y ] && ! bash -c ". ./app.sh; check no"'
WEAK='bash -c ". ./app.sh; check ok; true"'
cd "$R" || exit 1

echo "mutate — kill / survive / exit codes:"
OUT="$("$M" --base HEAD~1 -- bash -c "$STRONG" 2>&1)"; RC=$?
has "strong test: score 100" "$OUT" "score: 100%"; eq "strong test: report-only exit 0" "$RC" 0
OUT="$("$M" --base HEAD~1 --min-score 80 -- bash -c "$WEAK" 2>&1)"; RC=$?
has "weak test: survivor listed" "$OUT" "app.sh:3"; has "weak test: score 0" "$OUT" "score: 0%"
eq "weak test + --min-score 80 exits 1" "$RC" 1
OUT="$("$M" --base HEAD~1 -- bash -c "$WEAK" 2>&1)"; RC=$?
eq "weak test, report-only exits 0" "$RC" 0
OUT="$("$M" --base HEAD~1 -- bash -c 'exit 1' 2>&1)"; RC=$?
eq "failing baseline exits 2" "$RC" 2; has "baseline hint mentions --in-place" "$OUT" "--in-place"
OUT="$("$M" --base HEAD~1 2>&1)"; RC=$?; eq "missing test command exits 2" "$RC" 2
"$M" --base HEAD~1 -- 'exit 0' >/dev/null 2>&1; eq "single arg runs under sh -c" "$?" 0

echo "mutate — what is (not) mutated:"
OUT="$("$M" --base HEAD~1 --json -- bash -c "$WEAK" 2>&1)"
eq "only the code line is a candidate (comment + test file skipped)" "$(printf '%s' "$OUT" | jget mutants)" 1
eq "json parses, survived=1" "$(printf '%s' "$OUT" | jget survived)" 1

echo "mutate — operators leave redirects and arrows alone:"
newrepo r2; R2="$TMP/r2"
cat >"$R2/app.sh" <<'EOS'
cmd 2>&1
x => y
a << b
p->q
f > out
EOS
git -C "$R2" add -A; git -C "$R2" commit -qm change
cd "$R2" || exit 1
OUT="$("$M" --base HEAD~1 -- true 2>&1)"; has "redirect/arrow lines: nothing to mutate" "$OUT" "no mutable changed lines"
printf 'if a <= b; then :; fi\n' >app.sh; git commit -qam le
OUT="$("$M" --base HEAD~1 -- true 2>&1)"
has "<= is mutated to <" "$OUT" "a < b"
printf 'x=1  # ready == done\nfruit and veg, salt or pepper\n' >app.sh; git commit -qam prose
OUT="$("$M" --base HEAD~1 -- true 2>&1)"; has "comment tail and prose are not mutated" "$OUT" "no mutable changed lines"
printf 'if a == b; then :; fi  # same == same\n' >app.sh; git commit -qam tail
OUT="$("$M" --base HEAD~1 -- true 2>&1)"; has "code before a comment tail is mutated, the tail kept" "$OUT" "a != b; then :; fi  # same == same"

echo "mutate — symlinks and paths outside the repo are never mutated:"
printf 'if a == b; then :; fi\n' >"$TMP/outside.sh"; cp "$TMP/outside.sh" "$TMP/outside.orig"
ln -s "$TMP/outside.sh" link.sh; git add link.sh; git commit -qm link
OUT="$("$M" --files link.sh "$TMP/outside.sh" --all-lines -- true 2>&1)"
has "symlink and outside path: nothing to mutate" "$OUT" "no mutable changed lines"
if cmp -s "$TMP/outside.sh" "$TMP/outside.orig"; then ok "file outside the repo untouched"; else no "file outside the repo was modified"; fi

echo "mutate — sampling ceiling:"
newrepo r3; R3="$TMP/r3"
for i in 1 2 3 4 5 6 7 8 9 10; do echo "[ $i -eq $i ] || exit 1"; done >"$R3/app.sh"
git -C "$R3" add -A; git -C "$R3" commit -qm change; cd "$R3" || exit 1
OUT="$("$M" --base HEAD~1 --max 4 -- true 2>&1)"
has "--max 4 caps mutants" "$OUT" "mutants: 4"; has "reports skipped candidates" "$OUT" "6 skipped"
A="$("$M" --base HEAD~1 --max 4 --json -- true)"; B="$("$M" --base HEAD~1 --max 4 --json -- true)"
eq "sampling is deterministic" "$A" "$B"

echo "mutate — the working tree is never touched in sandbox mode:"
cd "$R" || exit 1
printf 'echo extra\n' >>app.sh   # uncommitted tracked change
before="$(cksum app.sh tests/t.sh; git status --porcelain)"
"$M" --base HEAD~1 -- bash -c "$WEAK" >/dev/null 2>&1
eq "tree byte-identical after sandbox run" "$(cksum app.sh tests/t.sh; git status --porcelain)" "$before"
OUT="$("$M" --base HEAD~1 -- bash -c "$WEAK" 2>&1)"; has "uncommitted tracked change carried into the sandbox" "$OUT" "mutants: 1"
eq "no stray worktree left" "$(git worktree list | wc -l | tr -d ' ')" 1
git checkout -q app.sh

echo "mutate — --in-place:"
before="$(cksum app.sh)"
OUT="$("$M" --base HEAD~1 --in-place -- bash -c "$WEAK" 2>&1)"
eq "--in-place restores the file" "$(cksum app.sh)" "$before"; has "--in-place runs" "$OUT" "mutants: 1"
printf '# dirty\n' >>app.sh
OUT="$("$M" --base HEAD~1 --in-place -- bash -c "$WEAK" 2>&1)"; RC=$?
eq "--in-place refuses a dirty file (exit 2)" "$RC" 2; has "refusal says why" "$OUT" "uncommitted"
git checkout -q app.sh

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
