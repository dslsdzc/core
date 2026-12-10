#!/usr/bin/env python3
"""Fact dependency scheduler: versions, gates, invalidation, retraction, stale snapshots."""

import subprocess
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"


def test_fact_scheduler_selftest():
    run = subprocess.run(
        [str(COREC), "selftest-facts"], capture_output=True, text=True, cwd=str(BASE), timeout=60
    )
    assert run.returncode == 0, run.stdout + run.stderr
    assert "fact scheduler: ok" in run.stdout, run.stdout + run.stderr
