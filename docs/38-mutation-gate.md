# 38 — Mutation gate

An agent that writes a patch and its tests can produce tests that pass and assert nothing. A green
run says the tests ran; it does not say they would notice a wrong change. The mutation gate asks that
directly: break each changed line in a small, mechanical way, rerun the tests, and count how many
breaks the tests catch. A break that no test fails on is a *survivor*, and a survivor is a line your
tests do not actually check.

It is a command you run, not a hook. It never edits your working tree unless you ask.

## When to use it

Before you trust tests an agent wrote for its own change, and as an optional gate in a loop after the
test step. It is cheap to reason about and deterministic: the same diff gives the same mutants.

## Quick start

```bash
compass mutate -- npm test                          # lines changed vs origin/main (else HEAD~1)
compass mutate --base HEAD~3 --min-score 80 -- bash scripts/test-x.sh   # exit 1 below 80%
compass mutate --files src/policy.sh --all-lines --max 40 -- make test   # every line of a file
compass mutate --in-place -- npm test               # use your real checkout (see limits)
compass mutate --json -- pytest -q                  # one JSON object
```

Everything after `--` is the test command. One argument runs under `sh -c`; several run as given.

## What it does

1. Finds candidate lines: added or changed vs `--base` (committed and uncommitted tracked changes), or
   every line of `--files` with `--all-lines`. Test files, non-code files (docs, config, lockfiles),
   blank lines and comment-only lines are skipped.
2. Makes at most one mutant per line, from a fixed ordered list: `==`/`!=`, `<=`→`<`, `>=`→`>`,
   `&&`/`||`, ` and `/` or `, `true`/`false`, `True`/`False`, shell `-eq`/`-ne`, `-lt`→`-ge`,
   `-gt`→`-le`, `-z`/`-n` inside `[ ]`/`[[ ]]`/`test`, `return 0`/`1`, `exit 0`/`1`. First match on the
   line wins, first occurrence only.
3. If there are more candidates than `--max` (default 20), takes an evenly spaced deterministic sample
   and says how many were skipped. That is the cost ceiling.
4. Runs your test command once unmutated. If that fails it stops with exit 2: a mutation score on a red
   baseline means nothing.
5. For each mutant: apply, run the tests, restore. Non-zero exit = killed, zero = survived. A timeout
   (`--timeout`, else the larger of 10s and 3x the baseline) counts as killed.

By default all of this happens in a throwaway `git worktree` of `HEAD` with your uncommitted tracked
changes applied; the worktree is removed at the end, even on error. `--in-place` mutates the real file
and restores it afterwards, including on Ctrl-C and SIGTERM, and refuses any target file that has
uncommitted changes so a crash is always recoverable with git.

## Reading the result

```
mutants: 12  killed: 9  survived: 3  score: 75%
src/policy.sh:42  if [ "$n" -gt 0 ]; then → if [ "$n" -le 0 ]; then
```

Each survivor is `path:line  original → mutated`. Ask: if the original line were replaced by the
mutated one, should some test have failed? If yes, add or sharpen a test. If the two are equivalent in
practice, ignore it. Exit codes: 0 report-only (default), 1 score below `--min-score`, 2 usage or
failing baseline.

## Limits

- **Equivalent mutants.** Some mutants change the text but not the behavior (a `<=` whose boundary is
  unreachable). They survive and look like gaps. Judge survivors; do not chase 100%.
- **Text-level operators.** Matching is by regex on a line, not by syntax. It can hit a string or a
  docstring, and it knows nothing about your language. A trailing comment is left alone. One mutant per line, a small fixed set.
- **Sandbox lacks untracked files.** The worktree has tracked files only: no `node_modules`, virtualenv,
  build output or new untracked files. If the baseline fails there, use `--in-place`. A new source file
  is only mutated once it is tracked (`git add` it first).
- **Cost.** One full test run per mutant, plus the baseline. `--max` bounds it; a slow suite times 20
  is still slow.
- **A sample, not a proof.** A high score means the sampled breaks were caught, not that the rest
  would be.
