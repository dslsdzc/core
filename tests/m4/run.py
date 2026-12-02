#!/usr/bin/env python3
"""V6 M4 first-batch corpus: deterministic `@comptime`.

Judgement sources
-----------------
* `docs/developer/syntax.md` §17.1, §17.8.2, §17.8.3
* T0 plan M4 / T0-13, decisions I7, S21, entries V6-139 and V6-149

Scope of this batch
-------------------
The expression form `@comptime(expr)` on the Λ0 build face (`corec check` /
`corec build`). The evaluated subset is deterministic: int/bool literals,
unary `-`/`!`, int/bool binary operators, `if`, blocks with immutable `let`
bindings, `return`, and calls to ordinary Core functions that stay inside that
subset. Recursion is allowed and consumes a step/depth budget.

Out of scope for this batch (reported as gaps, not asserted here):
`@comptime:` block/declaration form (V6 AST nodes have no semantics yet),
string/dex/char values, loops, `match`, declaration generation, reflection
schema and `syntax(...)` expansion.

Case header (one directive per `// m4:` line)
---------------------------------------------
    // m4: feature=comptime.pure-call
    // m4: expect=accept
    // m4: judge=run
    // m4: exit=144

`expect=reject` cases use `code=CTxx` and `judge=check|build`. A build-face
reject must also leave no artifact.

Accept judges:
    check   `corec check` accepts
    run     build + run; process exit code == `exit`
    ir      `corec ccr --dump-ir-text`; `assert-const=<N>` must appear in the
            `main` region and `assert-no-call=<fn>` must not

The runner additionally checks three properties that do not belong to a single
source file:
  1. cache identity: the same source path with a changed `@comptime` expression
     must not reuse the previous cached function body;
  2. determinism: two builds of the same source are byte-identical;
  3. no runtime fallback: a rejected build writes no output artifact.

Usage
-----
    python3 tests/m4/run.py
    python3 tests/m4/run.py --case comptime
    python3 tests/m4/run.py --list
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import shutil
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
CASES_DIR = Path(__file__).resolve().parent / "cases"
WORK_DIR = Path(__file__).resolve().parent / ".work"
TIMEOUT = 120
NICE = ["nice", "-n", "19"]

HEADER_RE = re.compile(r"^\s*//\s*m4:\s*([A-Za-z_][A-Za-z0-9_-]*)\s*=\s*(.*?)\s*$")
CT_CODE_RE = re.compile(r"error\[(CT[0-9]{2})\]")


def run_corec(args: list[str], timeout: int = TIMEOUT, extra_env: dict[str, str] | None = None) -> subprocess.CompletedProcess:
    env = None
    if extra_env:
        env = {**os.environ, **extra_env}
    return subprocess.run(
        [*NICE, str(COREC), *args],
        cwd=BASE,
        capture_output=True,
        text=True,
        timeout=timeout,
        env=env,
    )


def case_env(text: str) -> dict[str, str]:
    env: dict[str, str] = {}
    for item in header_values(text, "case-env"):
        if "=" in item:
            k, v = item.split("=", 1)
            env[k] = v
    return env


def parse_header(text: str) -> dict[str, str]:
    meta: dict[str, str] = {}
    for line in text.splitlines():
        m = HEADER_RE.match(line)
        if m:
            meta[m.group(1)] = m.group(2)
    return meta


def header_values(text: str, key: str) -> list[str]:
    vals: list[str] = []
    for line in text.splitlines():
        m = HEADER_RE.match(line)
        if m and m.group(1) == key:
            vals.append(m.group(2))
    return vals


def assert_stdout(text: str, want: list[str]) -> tuple[bool, str]:
    for needle in want:
        if needle not in text:
            return False, f"stdout missing {needle!r}"
    return True, ""


def fail_item(name: str, reason: str) -> None:
    print(f"[FAIL] {name}: {reason}")


def main_region(ir_text: str) -> str:
    start = ir_text.find("Function: main")
    if start < 0:
        return ""
    end = ir_text.find("\nFunction:", start + 1)
    if end < 0:
        return ir_text[start:]
    return ir_text[start:end]


def check_project_case(text: str, meta: dict[str, str]) -> tuple[bool, str]:
    name = header_values(text, "project")[0]
    fdir = BASE / "tests" / "m4" / "fixtures" / name
    if not fdir.is_dir():
        return False, f"missing project fixture {name}"
    proj = WORK_DIR / "projects" / name
    if proj.exists():
        shutil.rmtree(proj)
    shutil.copytree(fdir, proj)
    out_bin = proj / "out.bin"
    res = run_corec(["build", str(proj), "-o", str(out_bin), "--static"])
    out = res.stdout + res.stderr
    if meta.get("expect") != "accept":
        want = meta.get("code")
        if res.returncode == 0:
            return False, "project unexpectedly accepted"
        if want and f"error[{want}]" not in out:
            return False, f"expected error[{want}]\n{out}"
        return True, f"project rejected with {want}"
    if res.returncode != 0:
        return False, f"project build failed\n{out}"
    proc = subprocess.run([str(out_bin)], cwd=BASE, capture_output=True, text=True, timeout=TIMEOUT)
    want = int(meta.get("exit", "0"))
    if proc.returncode != want:
        return False, f"project exit={proc.returncode}, want {want}"
    return True, f"project exit={want}"


def check_case(path: Path, keep_work: bool) -> tuple[bool, str]:
    text = path.read_text(encoding="utf-8")
    meta = parse_header(text)
    stem = path.stem
    if "expect" not in meta:
        return False, "missing 'expect' header"
    src = WORK_DIR / "cases" / f"{stem}.cr"
    src.parent.mkdir(parents=True, exist_ok=True)
    projs = header_values(text, "project")
    if projs:
        return check_project_case(text, meta)
    src.write_text(text, encoding="utf-8")
    for fx in header_values(text, "fixture"):
        fdir = BASE / "tests" / "m4" / "fixtures" / fx
        if not fdir.is_dir():
            return False, f"missing fixture directory {fx}"
        for item in sorted(fdir.iterdir()):
            if item.is_file():
                shutil.copyfile(item, src.parent / item.name)
    cenv = case_env(text)

    expect = meta["expect"]
    if expect == "accept":
        judge = meta.get("judge", "check")
        extra = header_values(text, "case-args")
        if judge == "check":
            res = run_corec(["check", *extra, str(src)], extra_env=cenv)
            if res.returncode != 0:
                return False, f"check rejected (rc={res.returncode})\n{res.stdout}{res.stderr}"
            ok, why = assert_stdout(res.stdout + res.stderr, header_values(text, "assert-stdout"))
            if not ok:
                return False, why
            return True, "check accepted"
        if judge == "run":
            out = WORK_DIR / "bin" / stem
            out.parent.mkdir(parents=True, exist_ok=True)
            res = run_corec(["build", *extra, str(src), "-o", str(out), "--static"], extra_env=cenv)
            if res.returncode != 0:
                return False, f"build failed (rc={res.returncode})\n{res.stdout}{res.stderr}"
            ok, why = assert_stdout(res.stdout + res.stderr, header_values(text, "assert-stdout"))
            if not ok:
                return False, why
            try:
                proc = subprocess.run([str(out)], cwd=BASE, capture_output=True, text=True, timeout=TIMEOUT)
            except subprocess.TimeoutExpired:
                return False, "program timed out"
            want = int(meta.get("exit", "0"))
            if proc.returncode != want:
                return False, f"exit={proc.returncode}, want {want}\n{proc.stdout}{proc.stderr}"
            return True, f"run exit={want}"
        if judge == "ir":
            ccr = WORK_DIR / "ccr" / f"{stem}.ccr"
            ccr.parent.mkdir(parents=True, exist_ok=True)
            res = run_corec(["ccr", str(src), "-o", str(ccr), "--dump-ir-text"])
            if res.returncode != 0:
                return False, f"ccr failed (rc={res.returncode})\n{res.stdout}{res.stderr}"
            ok, why = assert_stdout(res.stdout + res.stderr, header_values(text, "assert-stdout"))
            if not ok:
                return False, why
            region = main_region(res.stdout)
            if not region:
                return False, "no 'Function: main' region in IR dump"
            want_const = meta.get("assert-const")
            if want_const is not None:
                pat = re.compile(r"const\s+int\s*=\s*" + re.escape(want_const) + r"\b")
                if not pat.search(region):
                    return False, f"main IR has no folded const {want_const}"
            no_call = meta.get("assert-no-call")
            if no_call is not None:
                pat = re.compile(r"\bcall\b.*\b" + re.escape(no_call) + r"\b")
                if pat.search(region):
                    return False, f"main IR still calls {no_call} (no compile-time fold)"
            for no_fn in header_values(text, "assert-no-func"):
                if f"Function: {no_fn}" in res.stdout:
                    return False, f"unreferenced generated function {no_fn} was materialized"
            return True, "IR folded"
        return False, f"unknown accept judge '{judge}'"

    if expect == "reject":
        code = meta.get("code")
        if not code:
            return False, "reject case missing 'code'"
        judge = meta.get("judge", "check")
        extra = header_values(text, "case-args")
        if judge == "check":
            res = run_corec(["check", *extra, str(src)], extra_env=cenv)
            out = res.stdout + res.stderr
            if res.returncode == 0:
                return False, "check accepted a rejected case"
            if f"error[{code}]" not in out:
                found = sorted(set(CT_CODE_RE.findall(out)))
                return False, f"expected error[{code}], got {found}"
            ok, why = assert_stdout(out, header_values(text, "assert-stdout"))
            if not ok:
                return False, why
            return True, f"rejected with {code}"
        if judge == "build":
            out_bin = WORK_DIR / "reject" / f"{stem}.bin"
            out_bin.parent.mkdir(parents=True, exist_ok=True)
            if out_bin.exists():
                out_bin.unlink()
            res = run_corec(["build", *extra, str(src), "-o", str(out_bin), "--static"], extra_env=cenv)
            out = res.stdout + res.stderr
            if res.returncode == 0:
                return False, "build accepted a rejected case"
            if f"error[{code}]" not in out:
                found = sorted(set(CT_CODE_RE.findall(out)))
                return False, f"expected error[{code}], got {found}"
            if out_bin.exists():
                return False, "rejected build left an output artifact"
            ok, why = assert_stdout(out, header_values(text, "assert-stdout"))
            if not ok:
                return False, why
            return True, f"build rejected with {code}, no artifact"
        return False, f"unknown reject judge '{judge}'"

    return False, f"unknown expect '{expect}'"


def cache_identity_check() -> tuple[bool, str]:
    """A changed @comptime expression at the same path must invalidate the cache."""
    src = WORK_DIR / "properties" / "cache_identity.cr"
    src.parent.mkdir(parents=True, exist_ok=True)
    out = WORK_DIR / "properties" / "cache_identity.bin"
    programs = [
        ("fn main() -> int:\n    return @comptime(2 + 3)\n", 5),
        ("fn main() -> int:\n    return @comptime(2 + 4)\n", 6),
    ]
    for i, (text, want) in enumerate(programs):
        src.write_text(text, encoding="utf-8")
        res = run_corec(["build", str(src), "-o", str(out), "--static"])
        if res.returncode != 0:
            return False, f"build {i} failed\n{res.stdout}{res.stderr}"
        proc = subprocess.run([str(out)], cwd=BASE, capture_output=True, text=True, timeout=TIMEOUT)
        if proc.returncode != want:
            return False, f"build {i} exit={proc.returncode}, want {want} (stale cache?)"
    return True, "same path, changed expression recompiled"


def determinism_check() -> tuple[bool, str]:
    """Two cold builds of the same source are byte-identical."""
    src = WORK_DIR / "properties" / "deterministic.cr"
    src.parent.mkdir(parents=True, exist_ok=True)
    src.write_text(
        "fn square(x: int) -> int:\n    return x * x\n\nfn main() -> int:\n    return @comptime(square(12))\n",
        encoding="utf-8",
    )
    digests = []
    for i in range(2):
        out = WORK_DIR / "properties" / f"deterministic{i}.bin"
        res = run_corec(["build", str(src), "-o", str(out), "--static"])
        if res.returncode != 0:
            return False, f"build {i} failed\n{res.stdout}{res.stderr}"
        digests.append(hashlib.sha256(out.read_bytes()).hexdigest())
    if digests[0] != digests[1]:
        return False, f"builds differ: {digests[0]} vs {digests[1]}"
    return True, "two builds identical"


def budget_cache_identity_check() -> tuple[bool, str]:
    """Explicit budget overrides are part of the incremental-cache identity."""
    src = WORK_DIR / "properties" / "budget_cache.cr"
    src.parent.mkdir(parents=True, exist_ok=True)
    out = WORK_DIR / "properties" / "budget_cache.bin"
    src.write_text(
        "fn square(x: int) -> int:\n    return x * x\n\nfn main() -> int:\n    return @comptime(square(12))\n",
        encoding="utf-8",
    )
    res = run_corec(["build", "--comptime-fuel", "5000000", str(src), "-o", str(out), "--static"])
    if res.returncode != 0:
        return False, f"override build failed\n{res.stdout}{res.stderr}"
    cache = BASE / ".core" / "cache" / "cir"
    keys = [p.name for p in cache.glob("*.cir")] if cache.is_dir() else []
    if not any("_ctf5000000" in k for k in keys):
        return False, "cache key has no _ctf5000000 suffix"
    # A default build of the same source must not use the override key.
    res2 = run_corec(["build", str(src), "-o", str(out), "--static"])
    if res2.returncode != 0:
        return False, f"default build failed\n{res2.stdout}{res2.stderr}"
    keys2 = [p.name for p in cache.glob("*.cir")] if cache.is_dir() else []
    if not any("budget_cache" in k and "_ctf" not in k for k in keys2):
        return False, "default cache entry missing after override entry"
    return True, "override suffix present; default entry distinct"


def syntax_budget_check() -> tuple[bool, str]:
    """Expansion budget: 1100 expansions exceed the documented limit of 1024."""
    src = WORK_DIR / "properties" / "syntax_budget.cr"
    src.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        '@[!syntax(expression)]',
        'fn inc(x):',
        '    "inc" x: Identifier => x + 1',
        '',
        'fn main() -> int:',
        '    x := 0',
    ]
    for i in range(1100):
        lines.append(f"    a{i} := inc x")
    lines.append("    return 0")
    src.write_text("\n".join(lines) + "\n", encoding="utf-8")
    res = run_corec(["check", str(src)])
    out = res.stdout + res.stderr
    if res.returncode == 0:
        return False, "budget case accepted 1100 expansions"
    if "error[SX03]" not in out:
        return False, "expected SX03 expansion-budget diagnostic"
    return True, "SX03 after 1024 expansions"


def execution_cpu_cpu_parity_check() -> tuple[bool, str]:
    """Two cpu-backend logical domains: same source/path, ELF+ccr byte-identical."""
    fdir = BASE / "tests" / "m4" / "fixtures" / "exec_two_cpu_remote"
    proj = WORK_DIR / "projects" / "parity_shared"
    if proj.exists():
        shutil.rmtree(proj)
    shutil.copytree(fdir, proj)
    out = proj / "out.bin"
    remote_cfg = (proj / "Core.toml").read_text(encoding="utf-8")
    local_cfg = remote_cfg.replace('device = "1"', 'device = "0"')
    (proj / "Core.toml").write_text(local_cfg, encoding="utf-8")
    res = run_corec(["build", str(proj), "-o", str(out), "--static"])
    if res.returncode != 0:
        return False, "local-domain build failed"
    lb = out.read_bytes()
    lc = Path(str(out) + ".ccr").read_bytes()
    (proj / "Core.toml").write_text(remote_cfg, encoding="utf-8")
    res2 = run_corec(["build", str(proj), "-o", str(out), "--static", "--emit-csr"])
    if res2.returncode != 0:
        return False, "remote-domain build failed"
    rb = out.read_bytes()
    rc = Path(str(out) + ".ccr").read_bytes()
    if lb != rb:
        return False, "ELF differs between the two cpu domains"
    if lc != rc:
        return False, ".ccr differs between the two cpu domains"
    csr = Path(str(out) + ".csr").read_bytes()
    for want in (b"domain=cpu2", b"placement=PLACED", b"backend=cpu", b"device=1"):
        if want not in csr:
            return False, f"CSR missing {want!r}"
    return True, "cpu domains: ELF/ccr parity, CSR domain/device recorded"


def execution_config_cache_check() -> tuple[bool, str]:
    """Core.toml execution config participates in cache identity."""
    fdir = BASE / "tests" / "m4" / "fixtures" / "exec_alias"
    proj = WORK_DIR / "projects" / "exec_cache"
    if proj.exists():
        shutil.rmtree(proj)
    shutil.copytree(fdir, proj)
    out = proj / "out.bin"
    res = run_corec(["build", str(proj), "-o", str(out), "--static"])
    if res.returncode != 0:
        return False, "initial config build failed"
    toml = (proj / "Core.toml").read_text(encoding="utf-8")
    (proj / "Core.toml").write_text(toml.replace('alias = "fast"', 'alias = "slow"'), encoding="utf-8")
    res2 = run_corec(["build", str(proj), "-o", str(out), "--static"])
    out2 = res2.stdout + res2.stderr
    if res2.returncode == 0:
        return False, "stale cache: changed Core.toml config still built"
    if "error[ED04]" not in out2:
        return False, "config change did not surface ED04"
    return True, "Core.toml change invalidated cache and surfaced ED04"


def generated_cache_identity_check() -> tuple[bool, str]:
    """A changed generated function body at the same path invalidates the cache."""
    src = WORK_DIR / "properties" / "generated_cache.cr"
    src.parent.mkdir(parents=True, exist_ok=True)
    out = WORK_DIR / "properties" / "generated_cache.bin"
    for value, want in (("1", 1), ("7", 7)):
        src.write_text(
            "@comptime:\n"
            "    fn gen_value() -> int:\n"
            f"        return {value}\n"
            "\n"
            "fn main() -> int:\n"
            "    return gen_value()\n",
            encoding="utf-8",
        )
        res = run_corec(["build", str(src), "-o", str(out), "--static"])
        if res.returncode != 0:
            return False, f"generated build failed\n{res.stdout}{res.stderr}"
        proc = subprocess.run([str(out)], cwd=BASE, capture_output=True, text=True, timeout=TIMEOUT)
        if proc.returncode != want:
            return False, f"exit={proc.returncode}, want {want} (stale generated cache?)"
    return True, "generated body change recompiled"


def main() -> int:
    ap = argparse.ArgumentParser(description="V6 M4 @comptime first-batch corpus")
    ap.add_argument("--case", default=None, help="substring filter on case file name")
    ap.add_argument("--list", action="store_true", help="list cases")
    ap.add_argument("--keep-work", action="store_true", help="keep tests/m4/.work")
    ap.add_argument("--no-clean", action="store_true", help="do not clean the shared .cir cache")
    args = ap.parse_args()

    if not COREC.exists():
        print(f"[FAIL] missing native compiler {COREC}; run python3 build_selfhost_native.py")
        return 1
    if not CASES_DIR.is_dir():
        print(f"[FAIL] missing case directory {CASES_DIR}")
        return 1

    if WORK_DIR.exists() and not args.keep_work:
        shutil.rmtree(WORK_DIR)
    WORK_DIR.mkdir(parents=True, exist_ok=True)

    cases = sorted(CASES_DIR.glob("*.cr"))
    if args.case:
        cases = [c for c in cases if args.case in c.name]
    if args.list:
        for c in cases:
            print(c.name)
        return 0
    if not cases:
        print("[FAIL] no cases selected")
        return 1

    if not args.no_clean:
        run_corec(["clean-cache"])

    passed = 0
    failed = 0
    for case in cases:
        name = case.stem
        try:
            ok, detail = check_case(case, args.keep_work)
        except Exception as exc:  # noqa: BLE001 - report and continue
            ok, detail = False, f"exception: {exc}"
        if ok:
            passed += 1
            print(f"[PASS] {name}: {detail}")
        else:
            failed += 1
            fail_item(name, detail)

    for name, fn in (
        ("property.cache-identity", cache_identity_check),
        ("property.budget-cache-identity", budget_cache_identity_check),
        ("property.syntax-budget", syntax_budget_check),
        ("property.generated-cache-identity", generated_cache_identity_check),
        ("property.execution-config-cache", execution_config_cache_check),
        ("property.execution-cpu-parity", execution_cpu_cpu_parity_check),
        ("property.determinism", determinism_check),
    ):
        try:
            ok, detail = fn()
        except Exception as exc:  # noqa: BLE001
            ok, detail = False, f"exception: {exc}"
        if ok:
            passed += 1
            print(f"[PASS] {name}: {detail}")
        else:
            failed += 1
            fail_item(name, detail)

    if not args.keep_work:
        shutil.rmtree(WORK_DIR, ignore_errors=True)

    print(f"\n{passed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
