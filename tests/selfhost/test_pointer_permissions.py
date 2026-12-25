#!/usr/bin/env python3
"""M2 pointer permissions, free pointers, and one-past formation.

Rules under test (docs/developer/syntax.md §15):
  * `*T` is read-only, `*mut T` is read-write; permission may only narrow
    (`*mut T` -> `*T`), never widen.
  * `unsafe` relaxes the address-source check only; it never grants write
    permission to a `*T` / `&T` value.
  * Integer-to-pointer construction is a free pointer: the explicit pointer
    annotation supplies the target type and permission, the value is known but
    not valid by itself, so dereference still requires `unsafe`.
  * Pointer arithmetic may form an element pointer or the one-past position;
    one-past may be stored/copied/compared but never dereferenced, and anything
    further is rejected.
"""

import os
import subprocess
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
COREC = os.path.join(BASE, "build", "corec")


def _run(cmd, timeout=180):
    return subprocess.run(
        [str(part) for part in cmd],
        capture_output=True,
        text=True,
        cwd=BASE,
        timeout=timeout,
    )


def _compile(src, name="ptr"):
    with tempfile.TemporaryDirectory() as td:
        src_path = os.path.join(td, name + ".cr")
        ccr_path = os.path.join(td, name + ".ccr")
        with open(src_path, "w", encoding="utf-8") as fh:
            fh.write(src)
        r = _run([COREC, "ccr", src_path, "-o", ccr_path])
        return r, os.path.exists(ccr_path)


def _build(src, name="ptr"):
    with tempfile.TemporaryDirectory() as td:
        src_path = os.path.join(td, name + ".cr")
        out_path = os.path.join(td, name + ".elf")
        with open(src_path, "w", encoding="utf-8") as fh:
            fh.write(src)
        r = _run([COREC, "build", src_path, "-o", out_path, "--static"])
        return r, os.path.exists(out_path)


def _assert_accept(src, codegen=False):
    r, artifact = _build(src) if codegen else _compile(src)
    text = r.stdout + r.stderr
    assert r.returncode == 0, f"expected acceptance, got rc={r.returncode}\n{text}"
    assert artifact, "accepted program produced no artifact"


def _assert_reject(src, code):
    r, artifact = _compile(src)
    text = r.stdout + r.stderr
    assert r.returncode != 0, f"expected rejection, got rc=0\n{text}"
    assert code in text, f"expected {code!r}:\n{text}"
    assert not artifact, "rejected compile left an artifact"


def _assert_check_reject(src, code):
    """Check-face rejection: diagnostics that are build-exempt (e.g. TF07)
    still make `corec check` fail, so the permission judgment is observable."""
    with tempfile.TemporaryDirectory() as td:
        src_path = os.path.join(td, "ptr.cr")
        with open(src_path, "w", encoding="utf-8") as fh:
            fh.write(src)
        r = _run([COREC, "check", src_path])
        text = r.stdout + r.stderr
        assert r.returncode != 0, f"expected check rejection, got rc=0\n{text}"
        assert code in text, f"expected {code!r}:\n{text}"


# ---------------------------------------------------------------------------
# *mut T surface and write permission
# ---------------------------------------------------------------------------


def test_mut_pointer_type_parses_and_writes():
    _assert_accept(
        """fn main() -> int:
    p : *mut int = 4096 cast *mut int
    unsafe:
        *p = 1
        return *p
""",
        codegen=True,
    )


def test_read_only_pointer_write_rejected_even_in_unsafe():
    _assert_reject(
        """fn main() -> int:
    p : *int = 4096 cast *int
    unsafe:
        *p = 1
    return 0
""",
        "error[TU03]",
    )


def test_mut_reference_write_accepted():
    _assert_accept(
        """fn main() -> int:
    x : int, mut = 0
    r := &mut x
    *r = 1
    return *r
""",
        codegen=True,
    )


def test_read_only_pointer_can_still_read():
    _assert_accept(
        """fn rd(p: *int) -> int:
    unsafe:
        return *p
fn main() -> int:
    p : *int = 4096 cast *int
    return 0
"""
    )


def test_mut_pointer_reads_as_read_only():
    _assert_accept(
        """fn rd(p: *int) -> int:
    unsafe:
        return *p
fn main() -> int:
    p : *mut int = 4096 cast *mut int
    return rd(p)
"""
    )


# ---------------------------------------------------------------------------
# Permission narrowing only
# ---------------------------------------------------------------------------


def test_mut_to_read_only_assignment_accepted():
    _assert_accept(
        """fn main() -> int:
    q : *mut int = 4096 cast *mut int
    p : *int = q
    return 0
"""
    )


def test_read_only_to_mut_assignment_rejected():
    _assert_reject(
        """fn main() -> int:
    p : *int = 4096 cast *int
    q : *mut int = p
    return 0
""",
        "error[TA02]",
    )


def test_mut_to_read_only_return_accepted():
    _assert_accept(
        """fn give() -> *int:
    q : *mut int = 4096 cast *mut int
    return q
fn main() -> int:
    return 0
"""
    )


def test_read_only_to_mut_parameter_rejected():
    _assert_check_reject(
        """fn wr(p: *mut int):
    unsafe:
        *p = 1
fn main() -> int:
    p : *int = 4096 cast *int
    wr(p)
    return 0
""",
        "error[TF07]",
    )


def test_cast_cannot_add_write_permission():
    _assert_reject(
        """fn main() -> int:
    p : *int = 4096 cast *int
    q := p cast *mut int
    return 0
""",
        "error[TA09]",
    )


def test_cast_can_narrow_write_permission():
    _assert_accept(
        """fn main() -> int:
    q : *mut int = 4096 cast *mut int
    p := q cast *int
    return 0
"""
    )


# ---------------------------------------------------------------------------
# Free pointers and unsafe
# ---------------------------------------------------------------------------


def test_free_pointer_annotation_accepted():
    _assert_accept(
        """fn main() -> int:
    p : *mut int = 4096
    return 0
"""
    )


def test_free_pointer_deref_requires_unsafe():
    _assert_reject(
        """fn main() -> int:
    p : *int = 4096
    return *p
""",
        "error[TU03]",
    )


def test_free_pointer_deref_inside_unsafe_accepted():
    _assert_accept(
        """fn main() -> int:
    p : *mut int = 4096
    unsafe:
        *p = 7
        return *p
""",
        codegen=True,
    )


# ---------------------------------------------------------------------------
# one-past
# ---------------------------------------------------------------------------


def test_one_past_can_be_formed():
    _assert_accept(
        """fn main() -> int:
    p := alloc_at(2147418112, 4096, align(4096))
    end := p + 512
    return 0
""",
        codegen=True,
    )


def test_one_past_cannot_be_dereferenced():
    _assert_reject(
        """fn main() -> int:
    p := alloc_at(2147418112, 4096, align(4096))
    end := p + 512
    return *end
""",
        "error[TK01]",
    )


def test_pointer_beyond_one_past_rejected():
    _assert_reject(
        """fn main() -> int:
    p := alloc_at(2147418112, 4096, align(4096))
    far := p + 513
    return 0
""",
        "error[TK01]",
    )


def test_last_element_is_inside():
    _assert_accept(
        """fn main() -> int:
    p := alloc_at(2147418112, 4096, align(4096))
    last := p + 511
    return *last
""",
        codegen=True,
    )


if __name__ == "__main__":
    tests = [
        value
        for name, value in sorted(globals().items())
        if name.startswith("test_") and callable(value)
    ]
    failed = 0
    for test in tests:
        try:
            test()
        except Exception as exc:  # noqa: BLE001
            failed += 1
            print(f"FAIL {test.__name__}: {exc!r}")
        else:
            print(f"PASS {test.__name__}")
    print(f"{len(tests) - failed}/{len(tests)} passed")
    raise SystemExit(1 if failed else 0)
