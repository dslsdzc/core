#!/usr/bin/env python3
"""SourceClosure identity: deterministic, order-independent, content-sensitive."""

import subprocess
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"


def test_source_closure_selftest():
    run = subprocess.run(
        [str(COREC), "selftest-closure"], capture_output=True, text=True, cwd=str(BASE), timeout=60
    )
    assert run.returncode == 0, run.stdout + run.stderr
    assert "source closure: ok" in run.stdout, run.stdout + run.stderr
