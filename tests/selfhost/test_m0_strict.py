#!/usr/bin/env python3
"""M0 strict: default build/check rejects v4 syntax; CORE_LEGACY=1 opts in."""

from __future__ import annotations

import os
import subprocess
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"

CASES = [
    ("struct", """\
struct P:
    x: int

fn main() -> int:
    return 0
"""),
    ("pub_fn", """\
pub fn value() -> int:
    return 1

fn main() -> int:
    return value() - 1
"""),
    ("self_receiver", """\
type S = <x: int>

impl S:
    fn get(&self) -> int:
        return self.x

fn main() -> int:
    s : S = <x: 3>
    return s.get() - 3
"""),
    ("continue", """\
fn main() -> int:
    i : ., mut = 0
    loop:
        i = i + 1
        if i >= 1:
            continue
        break
    return i - 1
"""),
    ("auto", """\
fn main() -> int:
    x : auto = 1
    return x - 1
"""),
    ("cast", """\
fn main() -> int:
    x := 1 cast int
    return x - 1
"""),
    ("struct_literal", """\
struct Q:
    x: int

fn main() -> int:
    q := Q { x = 2 }
    return q.x - 2
"""),
    ("pub_binding", """\
fn main() -> int:
    x : int, pub = 1
    return x - 1
"""),
]


def run(path: Path, legacy: bool) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    if legacy:
        env["CORE_LEGACY"] = "1"
    else:
        env.pop("CORE_LEGACY", None)
    return subprocess.run(
        [str(COREC), "check", str(path)],
        cwd=BASE, env=env, capture_output=True, text=True, timeout=120,
    )


def main() -> int:
    failed = 0
    with tempfile.TemporaryDirectory(prefix="m0_strict_") as td:
        root = Path(td)
        for name, source in CASES:
            src = root / f"{name}.cr"
            src.write_text(source, encoding="utf-8")
            strict = run(src, False)
            text = strict.stdout + strict.stderr
            if strict.returncode != 1 or "v4 syntax" not in text:
                print(f"FAIL strict_{name}: rc={strict.returncode} diag={text[-300:]!r}")
                failed += 1
            else:
                print(f"PASS strict_{name}")
            legacy = run(src, True)
            ltext = legacy.stdout + legacy.stderr
            if legacy.returncode != 0:
                print(f"FAIL legacy_{name}: rc={legacy.returncode} diag={ltext[-300:]!r}")
                failed += 1
            else:
                print(f"PASS legacy_{name}")
        # 0x is rejected by the V6 lexer in both modes; it is not a legacy
        # compatibility form. Keep a strict-only assertion that the diagnostic
        # is the decimal-only message, not a silent parse.
        hex_src = root / "hex_literal.cr"
        hex_src.write_text("fn main() -> int:\n    return 0x10 - 16\n", encoding="utf-8")
        hx = run(hex_src, False)
        htext = hx.stdout + hx.stderr
        if hx.returncode != 1 or "base-prefixed" not in htext:
            print(f"FAIL strict_hex_literal: rc={hx.returncode} diag={htext[-300:]!r}")
            failed += 1
        else:
            print("PASS strict_hex_literal")
    total = len(CASES) * 2 + 1
    print(f"{total - failed}/{total} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
