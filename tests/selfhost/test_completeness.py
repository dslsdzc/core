#!/usr/bin/env python3
"""Stage completeness barriers: HDFG, derivation, property analysis and settlement."""

import subprocess
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"


def test_completeness_selftest():
    run = subprocess.run(
        [str(COREC), "selftest-completeness"], capture_output=True, text=True, cwd=str(BASE), timeout=60
    )
    assert run.returncode == 0, run.stdout + run.stderr
    assert "completeness: ok" in run.stdout, run.stdout + run.stderr
