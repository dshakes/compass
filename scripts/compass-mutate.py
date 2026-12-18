#!/usr/bin/env python3
"""compass mutate: mutate changed lines, run the tests, report which mutants survive."""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any, NoReturn

# Skipped: tests, non-code, blank and comment-only lines. ponytail: path heuristics, not language-aware.
TEST_PATH = re.compile(r"(^|/)(tests?|__tests__)/|(^|/)test_[^/]*$|_test\.[^/]*$|\.(test|spec)\.[^/]*$|(^|/)scripts/test-[^/]*\.sh$")
NON_CODE = {".md", ".json", ".yaml", ".yml", ".toml", ".txt", ".svg", ".html", ".css", ".lock"}
COMMENT = ("#", "//", "*", "--")

SH_TEST = r"(\[\[? |\btest )"
# Fixed order, first match wins. ponytail: text-level, one mutant per line, some mutants are equivalent.
OPS: list[tuple[str, str]] = [
    (r"(?<![=!<>])==(?!=)", "!="), (r"!=(?!=)", "=="),
    (r"(?<![<=!>-])<=(?![=>])", "<"), (r"(?<![-=>])>=(?!=)", ">"),
    (r"&&", "||"), (r"\|\|", "&&"),
    (r" and ", " or "), (r" or ", " and "),
    (r"\btrue\b", "false"), (r"\bfalse\b", "true"),
    (r"\bTrue\b", "False"), (r"\bFalse\b", "True"),
    (r"\s-eq\s", " -ne "), (r"\s-ne\s", " -eq "), (r"\s-lt\s", " -ge "), (r"\s-gt\s", " -le "),
    (SH_TEST + r"-z\b", r"\1-n"), (SH_TEST + r"-n\b", r"\1-z"),
    (r"\breturn 0\b", "return 1"), (r"\breturn 1\b", "return 0"),
    (r"\bexit 0\b", "exit 1"), (r"\bexit 1\b", "exit 0"),
]
OPS_C = [(re.compile(p), r) for p, r in OPS]
TAIL = re.compile(r"\s(#|//)\s")
LOGIC = re.compile(r"\b(if|elif|while|return|assert|not)\b|[=(]")
CTRL = re.compile(r"[\x00-\x1f\x7f-\x9f]")


def clean(s: str, n: int = 100) -> str:
    return CTRL.sub(" ", s).strip()[:n]


def die(msg: str) -> NoReturn:
    print(f"compass mutate: {msg}", file=sys.stderr)
    sys.exit(2)


def git(root: Path, *args: str, check: bool = True, data: str | None = None) -> str:
    p = subprocess.run(["git", "-C", str(root), *args], input=data, capture_output=True, text=True, errors="surrogateescape")
    if check and p.returncode:
        die(f"git {args[0]} failed: {clean(p.stderr)}")
    return p.stdout


def mutate_line(line: str) -> str | None:
    s = line.strip()
    if not s or s.startswith(COMMENT):
        return None
    # ponytail: a trailing comment is cut at the first " # " or " // "; one inside a string cuts early
    # and costs a mutant, never a wrong one. Prose in a docstring can still match.
    t = TAIL.search(line)
    code, tail = (line[:t.start()], line[t.start():]) if t else (line, "")
    for rx, rep in OPS_C:
        if rx.search(code):
            if rep in (" and ", " or ") and not LOGIC.search(code):
                continue  # "and"/"or" in a line with no condition or call is prose, not logic
            return rx.sub(rep, code, count=1) + tail
    return None


def skip_file(path: str) -> bool:
    return bool(TEST_PATH.search(path)) or Path(path).suffix in NON_CODE


def changed_lines(root: Path, base: str) -> dict[str, list[int]]:
    out: dict[str, list[int]] = {}
    cur = ""
    for ln in git(root, "-c", "core.quotepath=off", "diff", "-U0", "--no-color", "--no-ext-diff", base).splitlines():
        if ln.startswith("+++ "):
            cur = ln[6:] if ln.startswith("+++ b/") else ""
        elif ln.startswith("@@") and cur:
            m = re.match(r"@@ -\S+ \+(\d+)(?:,(\d+))? @@", ln)
            if m:
                s, n = int(m[1]), int(m[2] if m[2] is not None else 1)
                out.setdefault(cur, []).extend(range(s, s + n))
    return out


def read(p: Path) -> str:
    return p.read_text(encoding="utf-8", errors="surrogateescape", newline="")


def write(p: Path, t: str) -> None:
    p.write_text(t, encoding="utf-8", errors="surrogateescape", newline="")


def run_tests(argv: list[str], cwd: Path, timeout: float | None) -> tuple[int, float]:
    t0 = time.monotonic()
    p = subprocess.Popen(argv, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    try:
        rc = p.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
        rc = 124  # a timeout counts as killed
    return rc, time.monotonic() - t0


def main() -> int:
    av = sys.argv[1:]
    if "--" not in av:
        die("usage: compass mutate [options] -- TEST_CMD...")
    i = av.index("--")
    cmd = av[i + 1:]
    if not cmd:
        die("no TEST_CMD after --")
    ap = argparse.ArgumentParser(prog="compass mutate")
    ap.add_argument("--base")
    ap.add_argument("--files", nargs="+", default=[])
    ap.add_argument("--all-lines", action="store_true")
    ap.add_argument("--max", type=int, default=20)
    ap.add_argument("--min-score", type=float, default=0)
    ap.add_argument("--timeout", type=float)
    ap.add_argument("--in-place", action="store_true")
    ap.add_argument("--json", action="store_true")
    try:
        a = ap.parse_args(av[:i])
    except SystemExit:
        return 2
    if a.max < 1:
        die("--max must be >= 1")
    argv = ["sh", "-c", cmd[0]] if len(cmd) == 1 else cmd

    top = git(Path.cwd(), "rev-parse", "--show-toplevel").strip()
    root = Path(top)
    sub = Path.cwd().resolve().relative_to(root.resolve())

    # candidates: (path, 1-based line, original, mutated)
    if a.files and a.all_lines:
        wanted = {str(Path(os.path.relpath(Path(f).resolve(), root.resolve()))): None for f in a.files}
    else:
        base = a.base
        if not base:
            has = subprocess.run(["git", "-C", top, "rev-parse", "--verify", "-q", "origin/main"], capture_output=True).returncode == 0
            base = "origin/main" if has else "HEAD~1"
        wanted = dict(changed_lines(root, base))  # type: ignore[arg-type]
        if a.files:
            keep = {os.path.relpath(Path(f).resolve(), root.resolve()) for f in a.files}
            wanted = {k: v for k, v in wanted.items() if k in keep}
    rroot = root.resolve()
    cands: list[tuple[str, int, str, str]] = []
    for path in sorted(wanted):
        f = root / path
        # A symlink, or a path that resolves outside the repo, would be read and written
        # through — outside the sandbox. Only plain files under the root are mutated.
        if skip_file(path) or f.is_symlink() or not f.is_file() or rroot not in f.resolve().parents:
            continue
        lines = read(f).split("\n")
        for n in sorted(set(wanted[path] or range(1, len(lines) + 1))):
            if 1 <= n <= len(lines) and (m := mutate_line(lines[n - 1])) is not None:
                cands.append((path, n, lines[n - 1], m))
    if not cands:
        print("no mutable changed lines")
        return 0

    # resource ceiling: evenly spaced deterministic sample
    total = len(cands)
    if total > a.max:
        cands = [cands[k * total // a.max] for k in range(a.max)]
    skipped = total - len(cands)

    if a.in_place:
        dirty = [p for p in sorted({c[0] for c in cands}) if git(root, "status", "--porcelain", "--", p).strip()]
        if dirty:
            die("--in-place refuses files with uncommitted changes (commit or stash first): " + ", ".join(clean(d) for d in dirty))

    box: Path | None = None
    survivors: list[dict[str, Any]] = []
    killed = 0
    sig_prev = signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        if a.in_place:
            work = root
        else:
            box = Path(tempfile.mkdtemp(prefix="compass-mutate."))
            work = box / "wt"
            git(root, "worktree", "add", "--detach", "-q", str(work), "HEAD")
            patch = git(root, "diff", "--binary", "HEAD")
            if patch:
                git(work, "apply", data=patch)
        cwd = work / sub
        rc, took = run_tests(argv, cwd, a.timeout)
        if rc != 0:
            hint = "" if a.in_place else " (the sandbox has no untracked deps such as node_modules; try --in-place)"
            die(f"baseline test run failed (exit {rc}); mutation results would be meaningless{hint}")
        tmo = a.timeout if a.timeout else max(10.0, 3 * took)
        for path, n, orig, mut in cands:
            f = work / path
            text = read(f)
            lines = text.split("\n")
            lines[n - 1] = mut
            try:
                write(f, "\n".join(lines))
                rc, _ = run_tests(argv, cwd, tmo)
            finally:
                write(f, text)
            if rc:
                killed += 1
            else:
                survivors.append({"file": clean(path), "line": n, "original": clean(orig), "mutated": clean(mut)})
    finally:
        signal.signal(signal.SIGTERM, sig_prev)
        if box is not None:
            git(root, "worktree", "remove", "--force", str(box / "wt"), check=False)
            git(root, "worktree", "prune", check=False)
            shutil.rmtree(box, ignore_errors=True)

    n = len(cands)
    score = 100.0 * killed / n
    if a.json:
        print(json.dumps({"mutants": n, "killed": killed, "survived": len(survivors), "score": round(score, 1),
                          "candidates": total, "skipped": skipped, "survivors": survivors}))
    else:
        print(f"mutants: {n}  killed: {killed}  survived: {len(survivors)}  score: {score:.0f}%")
        if skipped:
            print(f"sampled {n} of {total} candidates; {skipped} skipped (raise --max to cover them)")
        for s in survivors:
            print(f"{s['file']}:{s['line']}  {s['original']} → {s['mutated']}")
    return 1 if a.min_score > 0 and score < a.min_score else 0


if __name__ == "__main__":
    sys.exit(main())
