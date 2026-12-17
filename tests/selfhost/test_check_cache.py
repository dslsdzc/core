#!/usr/bin/env python3
"""corec check cache: source/compiler/environment keyed diagnostics replay."""

import os
import pathlib
import shutil
import subprocess
import tempfile
import time

BASE = pathlib.Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"


VALID = """fn main() -> int:
    return 0
"""
INVALID = """fn main() -> int:
    return missing_name
"""


def run_check(source: pathlib.Path, env=None):
    return subprocess.run(
        ["nice", "-n", "19", str(COREC), "check", str(source)],
        capture_output=True,
        text=True,
        timeout=120,
        env=env,
    )


def main() -> int:
    if not COREC.exists():
        print("[FAIL] missing native compiler")
        return 1
    with tempfile.TemporaryDirectory(prefix="core-check-cache-") as temporary:
        source = pathlib.Path(temporary) / "probe.cr"
        cache_dir = pathlib.Path.cwd() / ".core" / "cache" / "check"
        existing = set(cache_dir.glob("*")) if cache_dir.exists() else set()
        source.write_text(VALID)
        first = run_check(source)
        if first.returncode != 0 or first.stderr != "":
            print("[FAIL] valid check failed:", first.stdout, first.stderr)
            return 1
        if pathlib.Path(str(source) + ".check.cache").exists():
            print("[FAIL] check created a source-adjacent cache sidecar")
            return 1
        created = list(set(cache_dir.glob("*")) - existing)
        if len(created) != 1:
            print("[FAIL] check did not create exactly one centralized cache")
            return 1
        cache = created[0]

        cache_mtime = cache.stat().st_mtime_ns
        time.sleep(0.02)
        second = run_check(source)
        if second.returncode != 0 or second.stderr != "":
            print("[FAIL] cached valid check changed its result")
            return 1
        if cache.stat().st_mtime_ns != cache_mtime:
            print("[FAIL] identical check rewrote its cache")
            return 1

        # A different compiler binary must invalidate the check cache too.
        original_identity = cache.read_text().splitlines()[1]
        alternate = pathlib.Path(temporary) / "corec_alt"
        shutil.copy2(COREC, alternate)
        with alternate.open("ab") as stream:
            stream.write(b"\0")
        alternate.chmod(0o755)
        time.sleep(0.02)
        alternate_run = subprocess.run(
            ["nice", "-n", "19", str(alternate), "check", str(source)],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if alternate_run.returncode != 0 or alternate_run.stderr != "":
            print("[FAIL] alternate compiler check failed:", alternate_run.stdout, alternate_run.stderr)
            return 1
        alternate_identity = cache.read_text().splitlines()[1]
        if alternate_identity == original_identity:
            print("[FAIL] alternate compiler did not invalidate the check cache")
            return 1
        alternate_mtime = cache.stat().st_mtime_ns
        time.sleep(0.02)
        original_again = run_check(source)
        if original_again.returncode != 0 or original_again.stderr != "":
            print("[FAIL] original compiler check failed after alternate run")
            return 1
        if cache.read_text().splitlines()[1] != original_identity:
            print("[FAIL] original compiler identity was not restored in the check cache")
            return 1
        if cache.stat().st_mtime_ns == alternate_mtime:
            print("[FAIL] original compiler did not rewrite the check cache")
            return 1

        # The cache also keys on the process environment. Even an environment
        # variable the compiler does not inspect must invalidate a cached result,
        # because the full environment is part of the cache key.
        original_env_key = cache.read_text().splitlines()[4]
        changed_environment = os.environ.copy()
        changed_environment["CORE_CHECK_CACHE_TEST"] = "1"
        time.sleep(0.02)
        env_run = run_check(source, changed_environment)
        if env_run.returncode != 0 or env_run.stderr != "":
            print("[FAIL] check with changed environment failed:", env_run.stdout, env_run.stderr)
            return 1
        if cache.read_text().splitlines()[4] == original_env_key:
            print("[FAIL] environment change did not invalidate the check cache")
            return 1
        env_mtime = cache.stat().st_mtime_ns
        time.sleep(0.02)
        restored_run = run_check(source)
        if restored_run.returncode != 0 or restored_run.stderr != "":
            print("[FAIL] check with restored environment failed:", restored_run.stdout, restored_run.stderr)
            return 1
        if cache.read_text().splitlines()[4] != original_env_key:
            print("[FAIL] restored environment key was not written back")
            return 1
        if cache.stat().st_mtime_ns == env_mtime:
            print("[FAIL] environment restore did not rewrite the check cache")
            return 1

        source.write_text(INVALID)
        time.sleep(0.02)
        failed = run_check(source)
        if failed.returncode == 0 or failed.stderr == "":
            print("[FAIL] invalid source was not rejected")
            return 1
        failed_mtime = cache.stat().st_mtime_ns
        expected_error = failed.stderr
        time.sleep(0.02)
        replayed = run_check(source)
        if replayed.returncode != failed.returncode or replayed.stderr != expected_error:
            print("[FAIL] cached failure did not replay exactly")
            return 1
        if cache.stat().st_mtime_ns != failed_mtime:
            print("[FAIL] cached failure rewrote its cache")
            return 1

    with tempfile.TemporaryDirectory(prefix="core-check-project-") as temporary:
        project = pathlib.Path(temporary)
        (project / "Core.toml").write_text('name = "check-project"\n', encoding="utf-8")
        (project / "_import.cr").write_text("import lib\n", encoding="utf-8")
        (project / "lib.cr").write_text("fn value() -> int:\n    return 7\n", encoding="utf-8")
        (project / "main.cr").write_text("fn main() -> int:\n    return value()\n", encoding="utf-8")
        (project / "probe.cr").write_text("fn probe() -> int:\n    return value()\n", encoding="utf-8")

        directory_run = run_check(project)
        if directory_run.returncode != 0 or directory_run.stderr != "":
            print("[FAIL] project directory check failed:", directory_run.stdout, directory_run.stderr)
            return 1
        if list(project.glob("*.check.cache")):
            print("[FAIL] project check created a source-adjacent cache sidecar")
            return 1

        file_run = run_check(project / "probe.cr")
        if file_run.returncode != 0 or file_run.stderr != "":
            print("[FAIL] single-file check did not inherit sibling _import.cr:", file_run.stdout, file_run.stderr)
            return 1
        if list(project.glob("*.check.cache")):
            print("[FAIL] single-file check created a source-adjacent cache sidecar")
            return 1

    print("[PASS] check cache hit and source invalidation")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
