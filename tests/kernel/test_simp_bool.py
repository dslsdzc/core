#!/usr/bin/env python3
"""M3 #simp kernel corpus test (closed bool only)."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
CSR_CHECK = BASE / "tests" / "kernel" / "csr_check.py"
SRC = BASE / "tests" / "kernel" / "simp_bool.cr"


def fail(msg):
    print(f"[FAIL] {msg}")
    return 1


def main():
    if not COREC.exists():
        return fail(f"missing {COREC} (run build_selfhost_native.py)")
    if not Path(str(BASE / "build" / "kernel")).exists():
        return fail("missing build/kernel (run build_kernel.py)")
    fd, csr = tempfile.mkstemp(prefix="simp_bool_", suffix=".csr")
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
        if len(vc) != 1:
            return fail(f"expected 1 kind=1 VC, got {len(vc)}\n{dump.stdout}")
        check = subprocess.run(
            [sys.executable, str(CSR_CHECK), "--check", csr],
            cwd=BASE, capture_output=True, text=True, timeout=120,
        )
        out = check.stdout + check.stderr
        if check.returncode != 0:
            return fail(f"csr_check failed rc={check.returncode}\n{out}")
        if "proved=1" not in check.stdout or "certs=1" not in check.stdout:
            return fail(f"expected proved=1 certs=1, got:\n{out}")
        if "kernel=mctt-core-v1" not in check.stdout:
            return fail(f"kernel unavailable or wrong version:\n{out}")
        print("[PASS] #simp closed bool: 1/1 kernel-certified")
        return 0
    finally:
        try:
            os.unlink(csr)
        except FileNotFoundError:
            pass


if __name__ == "__main__":
    raise SystemExit(main())
