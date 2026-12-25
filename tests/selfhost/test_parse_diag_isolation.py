#!/usr/bin/env python3
"""S2a: lexical/syntax diagnostics live in an explicit per-compile handle.

Two sequential compilations must not leak errors into each other, and a clean
compilation after a failing one must stay clean.
"""
import os
import subprocess
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"


def check(path: Path) -> subprocess.CompletedProcess:
    return subprocess.run(
        [str(COREC), "check", str(path)],
        cwd=BASE, capture_output=True, text=True, timeout=120,
    )


def main() -> int:
    failed = 0
    with tempfile.TemporaryDirectory(prefix="parse_diag_iso_") as td:
        root = Path(td)
        bad_a = root / "bad_a.cr"
        bad_a.write_text("fn main() -> int:\n    return 1 +\n", encoding="utf-8")
        bad_b = root / "bad_b.cr"
        bad_b.write_text("fn main( -> int:\n    return 0\n", encoding="utf-8")
        good = root / "good.cr"
        good.write_text("fn main() -> int:\n    return 0\n", encoding="utf-8")

        a = check(bad_a)
        atext = a.stdout + a.stderr
        b = check(bad_b)
        btext = b.stdout + b.stderr
        g = check(good)
        gtext = g.stdout + g.stderr

        checks = [
            ("first_compile_rejected", a.returncode != 0),
            ("second_compile_rejected", b.returncode != 0),
            ("second_does_not_repeat_first", "bad_a" not in btext),
            ("clean_after_errors", g.returncode == 0 and "error" not in gtext.lower()),
        ]
        for name, ok in checks:
            if ok:
                print(f"PASS {name}")
            else:
                print(f"FAIL {name}: a={atext[-200:]!r} b={btext[-200:]!r} g={gtext[-200:]!r}")
                failed += 1
    total = 4
    print(f"{total - failed}/{total} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
