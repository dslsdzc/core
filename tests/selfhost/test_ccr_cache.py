#!/usr/bin/env python3
"""ccr incremental cache: compiler/source/target identity and artifact digest.

The cache is a cache, not an authority: a second run with identical inputs must
not rewrite the artifact, while source changes, a corrupt artifact, a missing
artifact, or a different compiler binary must all miss and rebuild.
"""

import pathlib
import shutil
import struct
import subprocess
import sys
import tempfile
import time

BASE = pathlib.Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"

PROBE = """fn main() -> int:
    return 0
"""

MODULUS = 2305843009213693951


def content_digest(data: bytes) -> str:
    def pass_(base: int, seed: int) -> int:
        value = seed % MODULUS
        for byte in data:
            value = (value * base + byte) % MODULUS
        return value

    return f"{pass_(131, 1469598103)}-{pass_(1000003, 1099511628)}-{len(data)}"


def fnv1_64(data: bytes) -> int:
    """Independent implementation of the running-binary FNV-1 identity."""
    h = -3750763034362895579
    i = 0
    n = len(data)
    while i + 8 <= n:
        h = (h * 1099511628211 + int.from_bytes(data[i:i + 8], "little", signed=True)) % (1 << 64)
        i += 8
    while i < n:
        h = (h * 1099511628211 + data[i]) % (1 << 64)
        i += 1
    h = (h * 1099511628211 + n) % (1 << 64)
    return h - (1 << 64) if h >= (1 << 63) else h


def run_ccr(source: pathlib.Path) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["nice", "-n", "19", str(COREC), "ccr", str(source)],
        capture_output=True,
        text=True,
        timeout=120,
    )


def main() -> int:
    if not COREC.exists():
        print("[FAIL] missing native compiler")
        return 1
    with tempfile.TemporaryDirectory(prefix="core-ccr-cache-") as temporary:
        source = pathlib.Path(temporary) / "probe.cr"
        artifact = pathlib.Path(str(source) + ".ccr")
        attestation = pathlib.Path(str(source) + ".ccr.attest")
        cir = pathlib.Path(str(source) + ".cir")
        csr = pathlib.Path(str(source) + ".csr")
        cache_dir = pathlib.Path.cwd() / ".core" / "cache" / "ccr"
        existing = set(cache_dir.glob("*")) if cache_dir.exists() else set()
        source.write_text(PROBE)

        first = run_ccr(source)
        if first.returncode != 0:
            print("[FAIL] first ccr run failed:", first.stderr)
            return 1
        if pathlib.Path(str(source) + ".ccr.cache").exists():
            print("[FAIL] ccr created a source-adjacent cache sidecar")
            return 1
        created = list(set(cache_dir.glob("*")) - existing)
        if len(created) != 1:
            print("[FAIL] ccr did not create exactly one centralized cache")
            return 1
        cache = created[0]
        if not artifact.exists() or not attestation.exists() or not cir.exists() or not csr.exists():
            print("[FAIL] ccr did not create artifact, .cir, .csr and attestation")
            return 1
        csr_original = csr.read_bytes()
        csr_check = BASE / "tests" / "kernel" / "csr_check.py"
        csr_canonical = subprocess.run(
            [sys.executable, str(csr_check), "--canonical", str(csr)],
            capture_output=True,
            text=True,
            timeout=60,
        )
        if csr_canonical.returncode != 0:
            print("[FAIL] generated .csr is not canonical CSR1:", csr_canonical.stderr)
            return 1
        csr_envelope = subprocess.run(
            [sys.executable, str(csr_check), "--check", str(csr), "--stub"],
            capture_output=True,
            text=True,
            timeout=60,
        )
        if csr_envelope.returncode != 0:
            print("[FAIL] generated .csr failed CSR1 envelope validation:", csr_envelope.stderr)
            return 1
        lines = cache.read_text().splitlines()
        if len(lines) < 6 or lines[0] != "CCR_CACHE_V2":
            print("[FAIL] unexpected cache header")
            return 1
        attestation_text = attestation.read_text()
        if not attestation_text.startswith("CORE_ARTIFACT_ATTEST_V1"):
            print("[FAIL] unexpected attestation header")
            return 1
        if "\ncomplete false\n" not in attestation_text or "\nverified true\n" not in attestation_text or "\nstatus components-verified\n" not in attestation_text:
            print("[FAIL] attestation did not record completeness/verification/status honestly")
            return 1
        if "component .cir present " not in attestation_text:
            print("[FAIL] attestation did not record the .cir artifact identity")
            return 1
        if "component .csr present " not in attestation_text:
            print("[FAIL] attestation did not record the .csr artifact identity")
            return 1
        expected_identity = str(fnv1_64(COREC.read_bytes()))
        if lines[1] != expected_identity:
            print("[FAIL] compiler identity is not the running binary hash")
            return 1
        expected_cir_text = cir.read_text()
        cir_run = subprocess.run(
            ["nice", "-n", "19", str(COREC), "cir", str(source)],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if cir_run.returncode != 0 or cir_run.stdout != expected_cir_text:
            print("[FAIL] .cir artifact is not the canonical HDFG dump")
            return 1
        cir.unlink()
        cir_sidecar_run = subprocess.run(
            ["nice", "-n", "19", str(COREC), "cir", str(source)],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if (cir_sidecar_run.returncode != 0 or not cir.exists()
                or cir.read_text() != cir_sidecar_run.stdout):
            print("[FAIL] cir command did not write the canonical .cir sidecar")
            return 1
        custom_cir = pathlib.Path(temporary) / "custom.cir"
        cir_output_run = subprocess.run(
            ["nice", "-n", "19", str(COREC), "cir", str(source), "-o", str(custom_cir)],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if (cir_output_run.returncode != 0 or not custom_cir.exists()
                or custom_cir.read_text() != cir_output_run.stdout):
            print("[FAIL] cir -o did not write the requested .cir path")
            return 1

        artifact_mtime = artifact.stat().st_mtime_ns
        attestation_mtime = attestation.stat().st_mtime_ns
        cir_mtime = cir.stat().st_mtime_ns
        csr_mtime = csr.stat().st_mtime_ns
        cache_mtime = cache.stat().st_mtime_ns
        time.sleep(0.02)
        second = run_ccr(source)
        if second.returncode != 0:
            print("[FAIL] cache-hit ccr run failed:", second.stderr)
            return 1
        if (artifact.stat().st_mtime_ns != artifact_mtime
                or attestation.stat().st_mtime_ns != attestation_mtime
                or cir.stat().st_mtime_ns != cir_mtime
                or csr.stat().st_mtime_ns != csr_mtime
                or cache.stat().st_mtime_ns != cache_mtime):
            print("[FAIL] identical inputs rewrote the cached artifact")
            return 1

        # A damaged .csr sidecar must invalidate the cache and be rebuilt.
        csr.write_bytes(b"not a csr")
        time.sleep(0.02)
        rebuilt_csr = run_ccr(source)
        if rebuilt_csr.returncode != 0:
            print("[FAIL] rebuild after damaged .csr failed:", rebuilt_csr.stderr)
            return 1
        if csr.read_bytes() != csr_original:
            print("[FAIL] damaged .csr was not rebuilt")
            return 1

        # A manifest whose bytes match the cache but whose identity lines
        # disagree with the cached source/target/compiler must still be rejected.
        original_attestation = attestation.read_bytes()
        tampered_attestation = original_attestation.replace(b"compiler ", b"compiler tampered ", 1)
        attestation.write_bytes(tampered_attestation)
        cache_lines = cache.read_text().splitlines()
        cache_lines[5] = content_digest(tampered_attestation)
        cache.write_text("\n".join(cache_lines) + "\n")
        time.sleep(0.02)
        rejected = run_ccr(source)
        if rejected.returncode != 0:
            print("[FAIL] rebuild after inconsistent attestation failed:", rejected.stderr)
            return 1
        if attestation.read_bytes() != original_attestation:
            print("[FAIL] inconsistent attestation was not rebuilt")
            return 1

        # A different compiler binary must invalidate both the cache hit and the
        # recorded identity, even when the source and artifact are unchanged.
        alternate = pathlib.Path(temporary) / "corec_alt"
        shutil.copy2(COREC, alternate)
        with alternate.open("ab") as stream:
            stream.write(b"\0")
        alternate.chmod(0o755)
        alternate_identity = str(fnv1_64(alternate.read_bytes()))
        time.sleep(0.02)
        alternate_run = subprocess.run(
            ["nice", "-n", "19", str(alternate), "ccr", str(source)],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if alternate_run.returncode != 0:
            print("[FAIL] alternate compiler ccr run failed:", alternate_run.stderr)
            return 1
        if cache.read_text().splitlines()[1] != alternate_identity:
            print("[FAIL] alternate compiler identity did not invalidate the cache")
            return 1
        restored_identity = str(fnv1_64(COREC.read_bytes()))
        time.sleep(0.02)
        original_run = run_ccr(source)
        if original_run.returncode != 0:
            print("[FAIL] original compiler ccr run failed:", original_run.stderr)
            return 1
        if cache.read_text().splitlines()[1] != restored_identity:
            print("[FAIL] original compiler identity was not restored")
            return 1

        source.write_text(PROBE + "\n// changed\n")
        time.sleep(0.02)
        changed = run_ccr(source)
        if changed.returncode != 0:
            print("[FAIL] rebuild after source change failed:", changed.stderr)
            return 1
        if artifact.stat().st_mtime_ns == artifact_mtime:
            print("[FAIL] source change did not invalidate the cache")
            return 1
        if cache.read_text().splitlines()[2] == lines[2]:
            print("[FAIL] source change did not change the cached source identity")
            return 1

        expected_artifact = artifact.read_bytes()
        expected_attestation = attestation.read_bytes()
        artifact.write_bytes(b"garbage")
        time.sleep(0.02)
        repaired = run_ccr(source)
        if repaired.returncode != 0:
            print("[FAIL] rebuild after artifact corruption failed:", repaired.stderr)
            return 1
        if artifact.read_bytes() != expected_artifact:
            print("[FAIL] corrupt artifact was not rebuilt from the sources")
            return 1

        attestation.write_bytes(b"garbage")
        time.sleep(0.02)
        reattested = run_ccr(source)
        if reattested.returncode != 0:
            print("[FAIL] rebuild after attestation corruption failed:", reattested.stderr)
            return 1
        if attestation.read_bytes() != expected_attestation:
            print("[FAIL] corrupt attestation was not rebuilt from the sources")
            return 1

        expected_cir = cir.read_bytes()
        cir.write_bytes(b"garbage")
        time.sleep(0.02)
        repaired_cir = run_ccr(source)
        if repaired_cir.returncode != 0:
            print("[FAIL] rebuild after .cir corruption failed:", repaired_cir.stderr)
            return 1
        if cir.read_bytes() != expected_cir:
            print("[FAIL] corrupt .cir was not rebuilt from the sources")
            return 1

        cir.unlink()
        time.sleep(0.02)
        recreated_cir = run_ccr(source)
        if recreated_cir.returncode != 0 or not cir.exists():
            print("[FAIL] missing .cir was not rebuilt:", recreated_cir.stderr)
            return 1

        artifact.unlink()
        time.sleep(0.02)
        recreated = run_ccr(source)
        if recreated.returncode != 0 or not artifact.exists():
            print("[FAIL] missing artifact was not rebuilt:", recreated.stderr)
            return 1

        directive_source = pathlib.Path(temporary) / "directive.cr"
        directive_source.write_text("fn main() -> int:\n    #check(true)\n    return 0\n")
        directive_run = run_ccr(directive_source)
        if directive_run.returncode != 0:
            print("[FAIL] directive ccr run failed:", directive_run.stderr)
            return 1
        directive_csr = pathlib.Path(str(directive_source) + ".csr")
        if not directive_csr.exists():
            print("[FAIL] directive source did not produce a .csr with obligations")
            return 1
        directive_canonical = subprocess.run(
            [sys.executable, str(csr_check), "--canonical", str(directive_csr)],
            capture_output=True,
            text=True,
            timeout=60,
        )
        if directive_canonical.returncode != 0:
            print("[FAIL] directive .csr is not canonical CSR1:", directive_canonical.stderr)
            return 1
        directive_check = subprocess.run(
            [sys.executable, str(csr_check), "--check", str(directive_csr), "--stub"],
            capture_output=True,
            text=True,
            timeout=60,
        )
        if directive_check.returncode != 0 or "unsupported=" not in directive_check.stdout or "unsupported=0" in directive_check.stdout:
            print("[FAIL] directive .csr did not record unsupported obligations:", directive_check.stdout, directive_check.stderr)
            return 1
        directive_dump = subprocess.run(
            [sys.executable, str(csr_check), "--dump", str(directive_csr)],
            capture_output=True,
            text=True,
            timeout=60,
        )
        if (directive_dump.returncode != 0
                or "kind=16 result=unsupported" not in directive_dump.stdout
                or "kind=7 result=unsupported" not in directive_dump.stdout):
            print("[FAIL] directive .csr dump did not expose directive and inferred-property obligations")
            return 1

    print("[PASS] ccr cache identity, hit and invalidation")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
