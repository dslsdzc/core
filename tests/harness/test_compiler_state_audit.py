#!/usr/bin/env python3
"""Compiler state ownership audit (Phase S0).

Every top-level mutable compiler global must be listed in the exact baseline
allowlist. Adding a global fails; removing one requires deleting its baseline
line in the same change. This is the source-audit gate for the migration to
explicit Workspace/CompilationSession ownership.
"""

from __future__ import annotations

import re
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
BASELINE = Path(__file__).resolve().parent / "compiler_state_baseline.txt"
DECL = re.compile(r"^([A-Za-z_]\w*)\s*:\s*[^,\n]+,\s*mut\b")


def scan() -> dict[str, tuple[str, int]]:
    found: dict[str, tuple[str, int]] = {}
    for path in sorted((BASE / "src" / "compiler").glob("*.cr")):
        for lineno, line in enumerate(path.read_text(errors="ignore").splitlines(), 1):
            m = DECL.match(line)
            if m:
                found[m.group(1)] = (str(path.relative_to(BASE)), lineno)
    return found


def baseline() -> set[str]:
    names: set[str] = set()
    for line in BASELINE.read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        names.add(line.split("\t", 1)[0])
    return names


def main() -> int:
    actual = scan()
    expected = baseline()
    added = sorted(set(actual) - expected)
    removed = sorted(expected - set(actual))
    if added:
        print(f"FAIL: {len(added)} new mutable compiler global(s) not in baseline:")
        for name in added[:40]:
            f, ln = actual[name]
            print(f"  {name}  {f}:{ln}")
        if len(added) > 40:
            print(f"  ... and {len(added) - 40} more")
    if removed:
        print(f"FAIL: {len(removed)} baseline global(s) no longer present; remove their baseline lines:")
        for name in removed[:40]:
            print(f"  {name}")
        if len(removed) > 40:
            print(f"  ... and {len(removed) - 40} more")
    if added or removed:
        print("S0 audit: FAIL")
        return 1
    print(f"S0 audit: PASS · {len(actual)} mutable globals, all in exact baseline")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
