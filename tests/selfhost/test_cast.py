#!/usr/bin/env python3
"""Removed `cast` / `as` conversion syntax must be rejected.

Core has no cast operator (docs/developer/syntax.md): numeric and pointer
conversions belong to explicit standard-library APIs with named source/target
semantics. The old infix spellings and the `cast<T>(expr)` form are therefore
negative examples on the current check and ccr surfaces.
"""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = os.environ.get("COREC_BIN") or str(BASE / "build" / "corec")

CASES = [
    ("old_operator_int_to_dex",
     "fn main() -> int:\n    d : dex = 7 cast dex\n    return 0\n",
     "error[S00003]"),
    ("old_operator_dex_to_int",
     "fn main() -> int:\n    return 1.5 cast int\n",
     "error[S00003]"),
    ("old_operator_pointer",
     "fn main() -> int:\n    p : *int = 4096 cast *int\n    return 0\n",
     "error[S00003]"),
    ("old_as_operator",
     "fn main() -> int:\n    return 1.5 as int\n",
     "error[S00003]"),
    ("old_angle_cast",
     "fn main() -> int:\n    return cast<int>(1)\n",
     "error[T00007]"),
]


def run(args, env, timeout=60):
    try:
        return subprocess.run(
            [str(COREC), *args],
            cwd=BASE,
            capture_output=True,
            text=True,
            timeout=timeout,
            env=env,
        )
    except subprocess.TimeoutExpired:
        return None


def main() -> int:
    env = dict(os.environ)
    env.pop("CORE_LEGACY", None)
    passed = 0
    for name, source, code in CASES:
        with tempfile.TemporaryDirectory(prefix="core_cast_removed_") as tmp:
            src = Path(tmp) / "main.cr"
            src.write_text(source, encoding="utf-8")
            check = run(["check", str(src)], env)
            ccr = run(["ccr", str(src)], env)
            check_text = "" if check is None else check.stdout + check.stderr
            ccr_text = "" if ccr is None else ccr.stdout + ccr.stderr
            artifact = Path(str(src) + ".ccr")
            ok = (
                check is not None
                and ccr is not None
                and check.returncode != 0
                and ccr.returncode != 0
                and code in check_text
                and code in ccr_text
                and not artifact.exists()
            )
            if ok:
                passed += 1
                print(f"[PASS] {name}: check/ccr reject with {code}")
            else:
                print(f"[FAIL] {name}")
                print(f"  check rc={None if check is None else check.returncode}")
                print(f"  ccr rc={None if ccr is None else ccr.returncode}")
                print(f"  expected {code}")
                print(check_text)
                print(ccr_text)
    print(f"{passed}/{len(CASES)} passed")
    return 0 if passed == len(CASES) else 1


if __name__ == "__main__":
    sys.exit(main())
