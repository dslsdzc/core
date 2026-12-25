#!/usr/bin/env python3
"""Independent V6 M1 corpus runner.

This runner is deliberately independent of the implementation: every case is a
plain `.cr` file under `tests/m1/cases/` with a machine-readable header.  The
expected verdict comes from the V6 specification, not from the current binary.

Judgement sources
-----------------
* `docs/developer/syntax.md` sections 3, 5, 6, 10, 11 and 17.7
* `docs/superpowers/plans/2026-11-29-core-v6-t0-implementation.md` M1 scope
  and decisions S2-S9 / S14 / S16 / S23
* `docs/superpowers/implementation/2026-11-29-v6-gap-register.md` M1-B1..B4

Header format (one directive per `// m1:` line)
------------------------------------------------
    // m1: feature=B1.expected-type/binding
    // m1: expect=accept
    // m1: judge=run
    // m1: exit=0

`expect=reject` cases use `code=<primary diagnostic>` (e.g. `code=TM03`), an
optional `forbid=<comma separated codes>`, and one of:

    judge=check   build-face `corec check`
    judge=v6      `corec check --v6` (the V6 semantic face target)
    judge=both    both faces must reject with the expected code

Accept cases always require `corec check --v6` to accept (the V6 acceptance
face), then:

    judge=check   build-face `corec check` accepts
    judge=run     build + run, process exit code == `exit`
    judge=v6      only the V6 acceptance gate

Every case is additionally parsed with `corec parse-v6`; the corpus is
syntactically valid V6, so a parse failure is a corpus bug rather than a
semantic verdict.

Usage
-----
    python3 tests/m1/run.py                 # all cases
    python3 tests/m1/run.py --case binding  # substring filter
    python3 tests/m1/run.py --group B1      # group filter
    python3 tests/m1/run.py --include-m2    # include M2 error-channel baseline
    python3 tests/m1/run.py --list

The runner never edits `src/` or `bootstrap/`.  Build artifacts go to
`tests/m1/.work/` and are removed on exit unless `--keep-work` is passed.
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
CASES_DIR = Path(__file__).resolve().parent / "cases"
WORK_DIR = Path(__file__).resolve().parent / ".work"
TIMEOUT = 240
NICE = ["nice", "-n", "19"]

HEADER_RE = re.compile(r"^\s*//\s*m1:\s*([A-Za-z_][A-Za-z0-9_-]*)\s*=\s*(.*?)\s*$")
CODE_RE = re.compile(r"error\[([A-Za-z][A-Za-z0-9]*)\]")
BARE_ERROR_RE = re.compile(r"^\s*error:\s*(.+)$", re.MULTILINE)


@dataclass
class Result:
    argv: list[str]
    rc: int
    stdout: str = ""
    stderr: str = ""
    timed_out: bool = False

    @property
    def text(self) -> str:
        return self.stdout + "\n" + self.stderr

    def codes(self) -> list[str]:
        return CODE_RE.findall(self.text)


@dataclass
class Case:
    path: Path
    meta: dict[str, str]
    rel: str
    group: str
    stem: str
    failures: list[tuple[str, str]] = field(default_factory=list)

    @property
    def feature(self) -> str:
        return self.meta.get("feature", "")

    @property
    def expect(self) -> str:
        return self.meta.get("expect", "")

    @property
    def judge(self) -> str:
        return self.meta.get("judge", "")

    @property
    def ok(self) -> bool:
        return not self.failures


def run_cmd(argv: list[str], cwd: Path = BASE) -> Result:
    cmd = [*NICE, *[str(a) for a in argv]]
    try:
        proc = subprocess.run(
            cmd, cwd=str(cwd), capture_output=True, text=True, timeout=TIMEOUT
        )
        return Result(cmd, proc.returncode, proc.stdout, proc.stderr)
    except subprocess.TimeoutExpired as exc:
        out = exc.stdout or ""
        err = exc.stderr or ""
        if isinstance(out, bytes):
            out = out.decode("utf-8", "replace")
        if isinstance(err, bytes):
            err = err.decode("utf-8", "replace")
        return Result(cmd, -999, out, err, timed_out=True)


def run_corec(args: list[str]) -> Result:
    return run_cmd([COREC, *args])


def parse_header(path: Path) -> dict[str, str]:
    meta: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        match = HEADER_RE.match(line)
        if match:
            meta[match.group(1)] = match.group(2).strip()
    return meta


def load_cases() -> list[Case]:
    cases: list[Case] = []
    for path in sorted(CASES_DIR.rglob("*.cr")):
        rel = path.relative_to(CASES_DIR).as_posix()
        group = rel.split("/", 1)[0]
        cases.append(
            Case(
                path=path,
                meta=parse_header(path),
                rel=rel,
                group=group,
                stem=path.stem,
            )
        )
    return cases


def first_error_line(result: Result) -> str:
    for line in result.text.splitlines():
        stripped = line.strip()
        if stripped.startswith("error"):
            return stripped[:240]
    return (result.text.strip().splitlines() or [""])[0][:240]


def validate_header(case: Case) -> None:
    missing = [key for key in ("feature", "expect", "judge") if not case.meta.get(key)]
    if missing:
        raise AssertionError(f"missing header directive(s): {', '.join(missing)}")
    if case.expect not in ("accept", "reject"):
        raise AssertionError(f"bad expect={case.expect!r}")
    if case.judge not in ("run", "check", "v6", "both"):
        raise AssertionError(f"bad judge={case.judge!r}")
    if case.expect == "accept" and case.judge == "both":
        raise AssertionError("accept cases cannot use judge=both")
    if case.expect == "accept" and case.judge == "run" and "exit" not in case.meta:
        raise AssertionError("judge=run requires exit=<code>")
    if case.expect == "reject" and case.judge == "run":
        raise AssertionError("reject cases cannot use judge=run")
    if case.expect == "reject" and not case.meta.get("code"):
        raise AssertionError("reject cases require code=<diagnostic>")


def fail(case: Case, kind: str, detail: str) -> None:
    case.failures.append((kind, detail))


def check_syntax(case: Case) -> bool:
    """`parse-v6` is the corpus hygiene gate for every case."""
    parsed = run_corec(["parse-v6", str(case.path)])
    if parsed.timed_out:
        fail(case, "timeout", "parse-v6 timed out")
        return False
    if parsed.rc != 0 or "unit " not in parsed.stdout:
        fail(
            case,
            "corpus-syntax",
            f"parse-v6 rc={parsed.rc}: {first_error_line(parsed)}",
        )
        return False
    return True


def check_accept(case: Case) -> None:
    v6 = run_corec(["check", "--v6", str(case.path)])
    if v6.timed_out:
        fail(case, "timeout", "check --v6 timed out")
        return
    if v6.rc != 0 or "ok" not in v6.stdout:
        fail(
            case,
            "v6-check",
            f"check --v6 rc={v6.rc}: {first_error_line(v6)}",
        )
        return

    if case.judge == "v6":
        return

    if case.judge == "check":
        checked = run_corec(["check", str(case.path)])
        if checked.timed_out:
            fail(case, "timeout", "build-face check timed out")
            return
        if checked.rc != 0 or "ok" not in checked.stdout:
            kind = "build-parse-gap" if is_parse_gap(checked) else "build-reject"
            fail(
                case,
                kind,
                f"build check rc={checked.rc} codes={','.join(checked.codes()) or '-'}: "
                f"{first_error_line(checked)}",
            )
        return

    # judge == "run"
    out_dir = WORK_DIR / case.group / case.stem
    out_dir.mkdir(parents=True, exist_ok=True)
    exe = out_dir / "case.bin"
    built = run_corec(["build", str(case.path), "-o", str(exe), "--static"])
    if built.timed_out:
        fail(case, "timeout", "build timed out")
        return
    if built.rc != 0 or not exe.exists():
        kind = "build-parse-gap" if is_parse_gap(built) else "build-reject"
        fail(
            case,
            kind,
            f"build rc={built.rc} codes={','.join(built.codes()) or '-'}: "
            f"{first_error_line(built)}",
        )
        return
    os.chmod(exe, 0o755)
    expected = int(case.meta["exit"])
    ran = run_cmd([str(exe)])
    if ran.timed_out:
        fail(case, "timeout", "built case timed out")
        return
    if ran.rc != expected:
        fail(
            case,
            "run-exit",
            f"expected exit {expected}, got {ran.rc}",
        )


def is_parse_gap(result: Result) -> bool:
    """A parser/desugar rejection, as opposed to a coded semantic diagnostic."""
    codes = result.codes()
    if codes:
        return all(code.startswith("P") for code in codes)
    return bool(BARE_ERROR_RE.search(result.text))


def check_reject_face(case: Case, face: str, expected_code: str) -> None:
    if face == "v6":
        result = run_corec(["check", "--v6", str(case.path)])
        label = "check --v6"
    else:
        result = run_corec(["check", str(case.path)])
        label = "build check"

    if result.timed_out:
        fail(case, "timeout", f"{label} timed out")
        return
    if result.rc == 0:
        fail(
            case,
            "reject-missing",
            f"{label} accepted a case expected to be rejected",
        )
        return

    text = result.text
    if f"error[{expected_code}]" not in text:
        observed = ",".join(result.codes()) or "-"
        kind = "code-mismatch"
        if face == "check" and not result.codes():
            # The legacy build face rejected with an uncoded parser message:
            # this is a read-path gap, not a semantic diagnostic mismatch.
            kind = "build-parse-gap"
        fail(
            case,
            kind,
            f"{label} rc={result.rc} codes={observed}, expected {expected_code}: "
            f"{first_error_line(result)}",
        )
        return

    for forbidden in [c.strip() for c in case.meta.get("forbid", "").split(",") if c.strip()]:
        if f"error[{forbidden}]" in text:
            fail(
                case,
                "forbidden-diagnostic",
                f"{label} emitted forbidden {forbidden}: {first_error_line(result)}",
            )
            return


def check_reject(case: Case) -> None:
    expected_code = case.meta["code"]
    if case.judge in ("v6", "both"):
        check_reject_face(case, "v6", expected_code)
    if case.judge in ("check", "both"):
        check_reject_face(case, "check", expected_code)


def run_case(case: Case) -> None:
    try:
        validate_header(case)
    except AssertionError as exc:
        fail(case, "header", str(exc))
        return
    if not check_syntax(case):
        return
    # Isolate cases from the function-level `.cir` cache.  The suite runner
    # does the same per fixture because warm replay can change IR for an
    # otherwise identical source.
    run_corec(["clean-cache"])
    if case.expect == "accept":
        check_accept(case)
    else:
        check_reject(case)


def select_cases(cases: list[Case], args: argparse.Namespace) -> list[Case]:
    # `m2_errors/` holds the M2 runtime error-channel baseline (Err payload,
    # catch propagation, error-set union). It stays in this corpus so both
    # layers share fixtures, but the default M1 run excludes it.
    if args.include_m2:
        selected = cases
    else:
        selected = [c for c in cases if c.group != "m2_errors"]
    if args.group:
        needle = args.group.lower()
        selected = [c for c in selected if needle in c.group.lower()]
    if args.case:
        needle = args.case.lower()
        selected = [
            c
            for c in selected
            if needle in c.rel.lower() or needle in c.stem.lower()
        ]
    return selected


def print_failure(case: Case, kind: str, detail: str) -> None:
    print(f"[FAIL] {case.rel} [{kind}]")
    print(f"       feature={case.feature}")
    print(f"       {detail}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="V6 M1 independent corpus runner")
    parser.add_argument("--case", help="substring filter on path or file stem")
    parser.add_argument("--group", help="substring filter on group directory")
    parser.add_argument(
        "--include-m2",
        action="store_true",
        help="also run the M2 runtime error-channel baseline (m2_errors/)",
    )
    parser.add_argument("--list", action="store_true", help="list selected cases")
    parser.add_argument(
        "--keep-work", action="store_true", help="keep tests/m1/.work artifacts"
    )
    args = parser.parse_args(argv)

    if not COREC.exists():
        print(f"[M1] missing compiler: {COREC}", file=sys.stderr)
        return 2

    all_cases = load_cases()
    if not all_cases:
        print(f"[M1] no cases under {CASES_DIR}", file=sys.stderr)
        return 2
    cases = select_cases(all_cases, args)
    if not cases:
        print("[M1] filter matched no cases", file=sys.stderr)
        return 2

    if args.list:
        for case in cases:
            print(f"{case.rel}\t{case.feature}\t{case.expect}\t{case.judge}")
        return 0

    if WORK_DIR.exists():
        shutil.rmtree(WORK_DIR)
    WORK_DIR.mkdir(parents=True, exist_ok=True)

    passed = 0
    failed = 0
    kind_counts: dict[str, int] = {}
    try:
        for case in cases:
            before = len(case.failures)
            run_case(case)
            if len(case.failures) == before:
                passed += 1
                suffix = ""
                if case.expect == "accept" and case.judge == "run":
                    suffix = f" (run exit {case.meta['exit']})"
                print(f"[PASS] {case.rel}{suffix}")
            else:
                failed += 1
                for kind, detail in case.failures:
                    kind_counts[kind] = kind_counts.get(kind, 0) + 1
                    print_failure(case, kind, detail)
    finally:
        if not args.keep_work:
            shutil.rmtree(WORK_DIR, ignore_errors=True)

    print()
    print(
        f"[M1] cases={len(cases)} passed={passed} failed={failed} "
        f"({passed * 100 // len(cases)}% pass)"
    )
    if kind_counts:
        print("[M1] failure kinds:")
        for kind in sorted(kind_counts):
            print(f"  {kind}: {kind_counts[kind]}")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
