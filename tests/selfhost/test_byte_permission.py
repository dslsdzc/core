#!/usr/bin/env python3
"""BytePermission V6 regression (B00007).

The current pass is the typed-HDFG solver. Its checks are fail-closed:
read-only, unknown and possible writes are reported, and a contextual
parameter effect is checked at the call site instead of at the callee
body.
"""

import os
import subprocess
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def compile_ccr(src: str):
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as source:
        source.write(src)
        source_path = source.name
    output_path = source_path + ".ccr"
    try:
        result = subprocess.run(
            ["./build/corec", "ccr", source_path],
            capture_output=True, text=True, cwd=BASE, timeout=60,
        )
        return result, os.path.exists(output_path)
    finally:
        for path in (
            source_path,
            output_path,
            output_path + ".attest",
            source_path + ".cir",
            source_path + ".csr",
        ):
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass


def assert_rejected(src: str, needle: str):
    result, artifact = compile_ccr(src)
    assert result.returncode != 0, f"expected rejection, got rc=0\n{result.stdout}\n{result.stderr}"
    diagnostic = result.stdout + result.stderr
    assert "error[B00007]" in diagnostic, f"expected B00007 in diagnostic:\n{diagnostic}"
    assert needle in diagnostic, f"expected {needle!r} in diagnostic:\n{diagnostic}"
    assert not artifact, "rejected compile must not leave an artifact"


def assert_accepted(src: str):
    result, artifact = compile_ccr(src)
    diagnostic = result.stdout + result.stderr
    assert result.returncode == 0, f"expected rc=0, got {result.returncode}\n{diagnostic}"
    assert artifact, "accepted compile must produce an artifact"


def test_p1_direct_literal_write():
    assert_rejected(
        'fn main() -> int:\n    s := "abc"\n    s[0] = 65\n    return 0\n',
        "read-only memory",
    )


def test_p2_local_literal_copy_write():
    assert_rejected(
        'fn main() -> int:\n    s := "abc"\n    t := s\n    t[0] = 65\n    return 0\n',
        "read-only memory",
    )


def test_p3_wrapper_literal_write():
    assert_rejected(
        'fn put(s: string):\n    s[0] = 65\nfn main() -> int:\n    put("abc")\n    return 0\n',
        "call may write parameter",
    )


def test_p4_transitive_wrapper_literal_write():
    assert_rejected(
        'fn inner(s: string):\n    s[0] = 65\nfn outer(s: string):\n    inner(s)\nfn main() -> int:\n    outer("abc")\n    return 0\n',
        "call may write parameter",
    )


def test_p5_immutable_global_string_write():
    assert_rejected(
        'g : string = "abc"\nfn main() -> int:\n    g[0] = 65\n    return 0\n',
        "read-only memory",
    )


def test_p6_mutable_global_literal_value_write():
    assert_rejected(
        'g : string, mut = "abc"\nfn main() -> int:\n    g[0] = 65\n    return 0\n',
        "read-only memory",
    )


def test_p7_dynamic_index_literal_write():
    assert_rejected(
        'fn main() -> int:\n    s := "abc"\n    i: int, mut = 0\n    s[i] = 65\n    return 0\n',
        "read-only memory",
    )


def test_p8_loop_literal_write():
    assert_rejected(
        'fn main() -> int:\n    s := "abc"\n    i: int, mut = 0\n    while i < 3:\n        s[0] = 65\n        i += 1\n    return 0\n',
        "read-only memory",
    )


def test_r1_alloc_buffer_write():
    assert_accepted(
        "fn main() -> int:\n    b := alloc(8)\n    b[0] = 65\n    return 0\n"
    )


def test_r3_unsafe_literal_write():
    assert_accepted(
        'fn main() -> int:\n    s := "abc"\n    unsafe:\n        s[0] = 65\n    return 0\n'
    )


def test_r4_wrapper_alloc_buffer():
    assert_accepted(
        "fn put(s: string):\n    s[0] = 65\nfn main() -> int:\n    b := alloc(8)\n    put(b)\n    return 0\n"
    )


def test_r5_read_literal():
    assert_accepted(
        'fn main() -> int:\n    s := "abc"\n    return s[0] - 97\n'
    )


def test_r6_transitive_wrapper_alloc_buffer():
    assert_accepted(
        "fn inner(s: string):\n    s[0] = 65\nfn outer(s: string):\n    inner(s)\nfn main() -> int:\n    b := alloc(8)\n    outer(b)\n    return 0\n"
    )


if __name__ == "__main__":
    tests = [
        test_p1_direct_literal_write,
        test_p2_local_literal_copy_write,
        test_p3_wrapper_literal_write,
        test_p4_transitive_wrapper_literal_write,
        test_p5_immutable_global_string_write,
        test_p6_mutable_global_literal_value_write,
        test_p7_dynamic_index_literal_write,
        test_p8_loop_literal_write,
        test_r1_alloc_buffer_write,
        test_r3_unsafe_literal_write,
        test_r4_wrapper_alloc_buffer,
        test_r5_read_literal,
        test_r6_transitive_wrapper_alloc_buffer,
    ]
    failures = 0
    for test in tests:
        try:
            test()
            print(f"PASS {test.__name__}")
        except AssertionError as error:
            failures += 1
            print(f"FAIL {test.__name__}: {error}")
        except Exception as error:  # noqa: BLE001
            failures += 1
            print(f"ERROR {test.__name__}: {error!r}")
    print(f"{len(tests) - failures}/{len(tests)} passed")
    raise SystemExit(1 if failures else 0)
