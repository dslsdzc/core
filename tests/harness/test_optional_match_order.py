#!/usr/bin/env python3
"""Guard optional-match arm order in Core source.

An optional match arm that is a plain binding matches the whole optional value.
If such an arm precedes `| none`, the `none` arm is unreachable for that value
and the binding receives the optional value where a concrete payload is expected.
Honest Core source puts `none` first.  This test finds the ordering hazard
without compiling and also self-checks that the scanner detects a known-bad
snippet.
"""

from __future__ import annotations

import pathlib
import re
import sys

BASE = pathlib.Path(__file__).resolve().parents[2]
SRC = BASE / "src"

_ARM_RE = re.compile(r"^\s*\| ")
_PLAIN_BINDING_RE = re.compile(r"^\| [A-Za-z_][A-Za-z0-9_]*\s*=>")


def blocks(text: str) -> list[list[str]]:
    """Return groups of match arms that share an indentation level."""
    lines = text.splitlines()
    active: dict[int, dict] = {}
    result: list[list[str]] = []

    for line in lines:
        stripped = line.lstrip(" ")
        indent = len(line) - len(stripped)

        if _ARM_RE.match(line) and "=>" in stripped:
            block = active.get(indent)
            if block is None:
                block = {"start": 0, "arms": []}
                active[indent] = block
                result.append(block)
            block["arms"].append(stripped)
            for level in [x for x in active if x > indent]:
                del active[level]
        elif not stripped.strip() or stripped.lstrip().startswith("//"):
            continue
        else:
            for level in [x for x in active if indent <= x]:
                del active[level]

    return [block["arms"] for block in result]


def hazard(arms: list[str]) -> bool:
    first_none = -1
    for index, arm in enumerate(arms):
        if arm.startswith("| none") and (len(arm) == len("| none") or arm[len("| none")] in " \t"):
            first_none = index
            break
    if first_none <= 0:
        return False
    return bool(_PLAIN_BINDING_RE.match(arms[0]))


def scan_file(path: pathlib.Path) -> list[tuple[int, list[str]]]:
    found: list[tuple[int, list[str]]] = []
    for arms in blocks(path.read_text(encoding="utf-8")):
        if hazard(arms):
            found.append((0, arms))
    return found


def main() -> int:
    # Scanner self-proof: a plain binding before none must be reported.
    mutation = [
        "match value:",
        "    | found => use(found)",
        "    | none => fallback()",
    ]
    if not any(hazard(arms) for arms in blocks("\n".join(mutation))):
        print("[FAIL] optional match ordering scanner did not detect its negative sample")
        return 1

    failures: list[str] = []
    for path in sorted(SRC.rglob("*.cr")):
        for _, arms in scan_file(path):
            failures.append(f"{path.relative_to(BASE)}: {arms}")

    if failures:
        for failure in failures:
            print("[FAIL] optional binding precedes none: " + failure)
        return 1

    print("[PASS] optional match arm ordering: no plain binding before none")
    return 0


if __name__ == "__main__":
    sys.exit(main())
