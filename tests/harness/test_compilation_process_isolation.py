#!/usr/bin/env python3
"""S1b process-boundary isolation probe.

Two independent `corec` invocations may run concurrently without sharing
diagnostics or outputs. This proves only the OS-process boundary; same-process
`Compilation` isolation remains blocked until the S2-S5 state migration removes
the shared mutable globals. The test prints that boundary explicitly so it
cannot be mistaken for the final S1 exit.
"""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"


def main() -> int:
    if not COREC.exists():
        print("SKIP: build/corec missing (bootstrap job)")
        return 0
    with tempfile.TemporaryDirectory(prefix="core_isolation_") as td:
        root = Path(td)
        good = root / "good.cr"
        bad = root / "bad.cr"
        good.write_text("fn main() -> int:\n    return 0\n")
        bad.write_text("fn main() -> int:\n    return missing_name\n")
        p1 = subprocess.Popen([str(COREC), "check", str(good)],
                              cwd=BASE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        p2 = subprocess.Popen([str(COREC), "check", str(bad)],
                              cwd=BASE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        o1, _ = p1.communicate(timeout=120)
        o2, _ = p2.communicate(timeout=120)
    ok = True
    if p1.returncode != 0:
        print(f"FAIL: clean file rc={p1.returncode}\n{o1}")
        ok = False
    if p2.returncode == 0:
        print(f"FAIL: bad file unexpectedly accepted\n{o2}")
        ok = False
    if "missing_name" not in o2:
        print(f"FAIL: bad-file diagnostic missing\n{o2}")
        ok = False
    if "missing_name" in o1:
        print(f"FAIL: clean-file output contaminated\n{o1}")
        ok = False
    if ok:
        print("PASS: two corec processes isolated (diagnostics/outputs)")
        print("BLOCKED: same-process Compilation isolation requires S2-S5 global-state migration")
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
