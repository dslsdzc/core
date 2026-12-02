#!/usr/bin/env python3
"""M3 #cases(enum) kernel corpus test.

Builds `tests/kernel/cases_enum.cr`, emits CSR1, and runs the independent kernel
checker. Both payload-free variants must be proved and carry a CERT.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
CSR_CHECK = BASE / "tests" / "kernel" / "csr_check.py"
SRC = BASE / "tests" / "kernel" / "cases_enum.cr"


def fail(msg):
    print(f"[FAIL] {msg}")
    return 1


def main():
    if not COREC.exists():
        return fail(f"missing {COREC} (run build_selfhost_native.py)")
    if not Path(str(BASE / "build" / "kernel")).exists():
        return fail("missing build/kernel (run build_kernel.py)")
    fd, csr = tempfile.mkstemp(prefix="cases_enum_", suffix=".csr")
    os.close(fd)
    os.unlink(csr)
    try:
        p = subprocess.run(
            [str(COREC), "check", str(SRC), "--csr-out", csr],
            cwd=BASE, capture_output=True, text=True, timeout=120,
        )
        if p.returncode != 0:
            return fail(f"corec check failed rc={p.returncode}\n{p.stdout}\n{p.stderr}")
        dump = subprocess.run(
            [sys.executable, str(CSR_CHECK), "--dump", csr],
            cwd=BASE, capture_output=True, text=True, timeout=120,
        )
        vc = [ln for ln in dump.stdout.splitlines()
              if ln.startswith("vc ") and "kind=1 " in ln]
        if len(vc) != 2:
            return fail(f"expected 2 kind=1 VCs, got {len(vc)}\n{dump.stdout}")
        check = subprocess.run(
            [sys.executable, str(CSR_CHECK), "--check", csr],
            cwd=BASE, capture_output=True, text=True, timeout=120,
        )
        out = check.stdout + check.stderr
        if check.returncode != 0:
            return fail(f"csr_check failed rc={check.returncode}\n{out}")
        if "proved=2" not in check.stdout or "certs=2" not in check.stdout:
            return fail(f"expected proved=2 certs=2, got:\n{out}")
        if "kernel=mctt-core-v1" not in check.stdout:
            return fail(f"kernel unavailable or wrong version:\n{out}")
        print("[PASS] #cases(enum): 2/2 kernel-certified")
        return 0
    finally:
        try:
            os.unlink(csr)
        except FileNotFoundError:
            pass


if __name__ == "__main__":
    raise SystemExit(main())
