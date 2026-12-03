#!/usr/bin/env python3
"""M2 closure environment materialization decisions (semantic layer).

The checker records the capture relation and uses the existing function-value
use-set to decide how a closure environment is materialized:

    eliminated  zero captures, or a capturing closure with no uses
    local       capturing closure whose sole use is a direct call (NONESC)
    long        passed / returned / otherwise escaping; arena lifetime is an
                explicit blocker, not a claim about machine stack placement

`CORE_M2_ESCAPE=1` prints one deterministic `[materialize]` line per lambda
creation site, in check order. This suite asserts those decisions, the
deterministic order, and that the optimized (eliminated) case still runs.

The ABI is unchanged: closure values are still [code, env] pairs; "eliminated"
means env is the empty-environment constant 0.
"""

import os
import subprocess
import tempfile


BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
COREC = os.path.join(BASE, "build", "corec")


LOCAL_SOURCE = """\
fn main() -> int:
    factor := 3
    f := fn(x: int): x * factor
    return f(2) - 6
"""

RETURNED_SOURCE = """\
fn make(factor: int):
    return fn(x: int): x + factor

fn main() -> int:
    f := make(10)
    return f(5) - 15
"""

PASSED_SOURCE = """\
fn apply(f: fn(int) -> int) -> int:
    return f(1)

fn main() -> int:
    factor := 2
    f := fn(x: int): x * factor
    return apply(f) - 2
"""

ZERO_CAPTURE_SOURCE = """\
fn apply(f: fn(int) -> int) -> int:
    return f(1)

fn main() -> int:
    return apply(fn(x: int): x + 1) - 2
"""

UNUSED_SOURCE = """\
fn main() -> int:
    factor := 3
    f := fn(x: int): x * factor
    return 7
"""

TWO_CAPTURES_SOURCE = """\
fn main() -> int:
    base := 2
    offset := 1
    f := fn(x: int): x * base + offset
    return f(2) - 5
"""

MUTABLE_SOURCE = """\
fn main() -> int:
    cell : ., mut = 3
    f := fn(x: int): x * cell
    cell = 4
    return f(2) - 8
"""


def _run(args, env_extra=None):
    env = os.environ.copy()
    if env_extra:
        env.update(env_extra)
    return subprocess.run(
        args, cwd=BASE, capture_output=True, text=True, timeout=120, env=env
    )


def _check(td, name, source):
    path = os.path.join(td, name + ".cr")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(source)
    run = _run([COREC, "check", path], {"CORE_M2_ESCAPE": "1"})
    assert run.returncode == 0, run.stdout + run.stderr
    return path, [line for line in run.stdout.splitlines() if line.startswith("[materialize]")]


def _one(lines):
    assert len(lines) == 1, lines
    return lines[0]


def _build_and_run(path, td, name, expected):
    elf = os.path.join(td, name + ".elf")
    built = _run([COREC, "build", path, "-o", elf, "--static"])
    assert built.returncode == 0, built.stdout + built.stderr
    run = subprocess.run([elf], cwd=BASE, capture_output=True, text=True, timeout=30)
    assert run.returncode == expected, (
        f"{name}: ELF returned {run.returncode}, expected {expected}: "
        f"{run.stdout}\n{run.stderr}")


def _build_only(path, td, name):
    elf = os.path.join(td, name + ".elf")
    built = _run([COREC, "build", path, "-o", elf, "--static"])
    assert built.returncode == 0, built.stdout + built.stderr


def test_zero_capture_is_eliminated():
    with tempfile.TemporaryDirectory() as td:
        path, lines = _check(td, "zero", ZERO_CAPTURE_SOURCE)
        line = _one(lines)
        assert "caps=0:" in line
        assert "decision=eliminated" in line
        assert "env=none" in line
        assert "evidence=zero-capture" in line
        assert "blocker=none" in line
        _build_only(path, td, "zero")


def test_direct_call_is_local_with_arena_env():
    with tempfile.TemporaryDirectory() as td:
        path, lines = _check(td, "local", LOCAL_SOURCE)
        line = _one(lines)
        assert "caps=1:factor" in line
        assert "decision=local" in line
        assert "env=arena" in line
        assert "evidence=non-escaping" in line
        assert "blocker=none" in line
        _build_and_run(path, td, "local", 0)


def test_capture_relation_lists_all_names_in_order():
    with tempfile.TemporaryDirectory() as td:
        _path, lines = _check(td, "two", TWO_CAPTURES_SOURCE)
        line = _one(lines)
        assert "caps=2:base,offset" in line
        assert "decision=local" in line


def test_mutable_capture_is_local_through_cell():
    with tempfile.TemporaryDirectory() as td:
        path, lines = _check(td, "mutable", MUTABLE_SOURCE)
        line = _one(lines)
        assert "caps=1:cell" in line
        assert "decision=local" in line
        _build_only(path, td, "mutable")


def test_returned_closure_is_long_with_arena_blocker():
    with tempfile.TemporaryDirectory() as td:
        path, lines = _check(td, "returned", RETURNED_SOURCE)
        line = _one(lines)
        assert "decision=long" in line
        assert "env=arena" in line
        assert "evidence=unbound-escape" in line
        assert "blocker=arena-lifetime" in line
        _build_and_run(path, td, "returned", 0)


def test_passed_closure_is_long_with_escape_evidence():
    with tempfile.TemporaryDirectory() as td:
        path, lines = _check(td, "passed", PASSED_SOURCE)
        line = _one(lines)
        assert "decision=long" in line
        assert "evidence=escape-passed" in line
        assert "blocker=arena-lifetime" in line
        _build_and_run(path, td, "passed", 0)


def test_unused_capturing_closure_is_eliminated_and_still_runs():
    with tempfile.TemporaryDirectory() as td:
        _path, lines = _check(td, "unused", UNUSED_SOURCE)
        line = _one(lines)
        assert "caps=1:factor" in line
        assert "decision=eliminated" in line
        assert "env=none" in line
        assert "evidence=unused" in line
        run = _run([COREC, "run", UNUSED_SOURCE])
        assert run.returncode == 7, run.stdout + run.stderr


def test_materialize_output_is_deterministic():
    with tempfile.TemporaryDirectory() as td:
        path = os.path.join(td, "det.cr")
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(TWO_CAPTURES_SOURCE)
        first = _run([COREC, "check", path], {"CORE_M2_ESCAPE": "1"})
        second = _run([COREC, "check", path], {"CORE_M2_ESCAPE": "1"})
        assert first.returncode == 0, first.stdout + first.stderr
        assert second.returncode == 0, second.stdout + second.stderr
        a = [x for x in first.stdout.splitlines() if x.startswith("[materialize]")]
        b = [x for x in second.stdout.splitlines() if x.startswith("[materialize]")]
        assert a and a == b, (a, b)


if __name__ == "__main__":
    tests = [
        test_zero_capture_is_eliminated,
        test_direct_call_is_local_with_arena_env,
        test_capture_relation_lists_all_names_in_order,
        test_mutable_capture_is_local_through_cell,
        test_returned_closure_is_long_with_arena_blocker,
        test_passed_closure_is_long_with_escape_evidence,
        test_unused_capturing_closure_is_eliminated_and_still_runs,
        test_materialize_output_is_deterministic,
    ]
    passed = 0
    failed = 0
    for test in tests:
        try:
            test()
            print(f"[PASS] {test.__name__}")
            passed += 1
        except Exception as exc:
            print(f"[FAIL] {test.__name__}: {exc}")
            failed += 1
    print(f"\n{passed}/{passed + failed} passed")
    raise SystemExit(1 if failed else 0)
