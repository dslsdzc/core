#!/usr/bin/env python3
"""M2 `allocat` + Core.toml platform regions (S13, syntax.md §15.5).

`allocat(ID)` admits a platform-provided external memory region. The logical id
is resolved against `[regions.<ID>]` in the project's Core.toml:

    [regions.UART_MMIO]
    base = 0x7fff0000
    capacity = 4096          # bytes
    access = "read_write"    # exactly read_only or read_write

No field has a default: a missing configuration, unknown id, missing/invalid
field, or unsupported access value is a compile error. `read_only` yields
`*int`, `read_write` yields `*mut int`. The address/capacity are compile-time
facts and the configuration content participates in the IR cache key.
"""

import os
import struct
import subprocess
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
COREC = os.path.join(BASE, "build", "corec")
ENT_AT_OP = 55


def _run(cmd, timeout=240):
    return subprocess.run(
        [str(part) for part in cmd],
        capture_output=True,
        text=True,
        cwd=BASE,
        timeout=timeout,
    )


def _write_project(td, regions, main_src, name="probe"):
    src = os.path.join(td, "main.cr")
    with open(src, "w", encoding="utf-8") as fh:
        fh.write(main_src)
    with open(os.path.join(td, "Core.toml"), "w", encoding="utf-8") as fh:
        fh.write(regions)
    return src


def _compile_project(td, out_name="probe"):
    ccr = os.path.join(td, out_name + ".ccr")
    r = _run([COREC, "ccr", td, "-o", ccr])
    data = None
    if os.path.exists(ccr):
        with open(ccr, "rb") as fh:
            data = fh.read()
    return r, ccr, data


def _compile_file(src, out_name):
    ccr = out_name + ".ccr"
    r = _run([COREC, "ccr", src, "-o", ccr])
    data = None
    if os.path.exists(ccr):
        with open(ccr, "rb") as fh:
            data = fh.read()
    return r, ccr, data


def _assert_accept(td, main_src, regions, expect_base=None):
    _src = _write_project(td, regions, main_src)
    r, ccr, data = _compile_project(td)
    text = r.stdout + r.stderr
    assert r.returncode == 0, f"expected acceptance, got rc={r.returncode}\n{text}"
    assert data is not None, "accepted program produced no .ccr"
    if expect_base is not None:
        bases = _alloc_at_bases(data)
        assert expect_base in bases, f"alloc_at base {expect_base} not in {bases}"
    return data


def _assert_reject(td, main_src, regions, needle):
    _src = _write_project(td, regions, main_src)
    r, ccr, data = _compile_project(td)
    text = r.stdout + r.stderr
    assert r.returncode != 0, f"expected rejection, got rc=0\n{text}"
    assert needle in text, f"expected {needle!r}:\n{text}"
    assert data is None, "rejected compile left a .ccr artifact"


def _alloc_at_bases(data):
    table = []
    for i in range(8):
        tag, off, size = struct.unpack_from("<III", data, 16 + i * 12)
        table.append((tag, off, size))
    nod = None
    for tag, off, size in table:
        if tag == 5:
            nod = data[off:off + size]
    assert nod is not None, "NOD segment missing"
    (cnt,) = struct.unpack_from("<I", nod, 0)
    out = []
    for i in range(cnt):
        base = 4 + i * 40
        op, _dest = struct.unpack_from("<ii", nod, base)
        if op == ENT_AT_OP:
            (s1,) = struct.unpack_from("<q", nod, base + 8)
            out.append(s1)
    return out


RW = """[regions.UART_MMIO]
base = 0x7fff0000
capacity = 4096
access = "read_write"
"""

RO = """[regions.ROM_REGION]
base = 0x10000000
capacity = 4096
access = "read_only"
"""


def test_read_write_region_is_writable():
    with tempfile.TemporaryDirectory() as td:
        _assert_accept(
            td,
            """fn main() -> int:
    mmio := allocat(UART_MMIO)
    *mmio = 42
    return *mmio
""",
            RW,
            expect_base=0x7FFF0000,
        )


def test_read_only_region_can_be_read():
    with tempfile.TemporaryDirectory() as td:
        _assert_accept(
            td,
            """fn main() -> int:
    rom := allocat(ROM_REGION)
    return *rom
""",
            RO,
            expect_base=0x10000000,
        )


def test_read_only_region_write_rejected():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    rom := allocat(ROM_REGION)
    *rom = 1
    return 0
""",
            RO,
            "error[TU03]",
        )


def test_read_only_region_cannot_be_retyped_writable():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p : *mut int = allocat(ROM_REGION)
    return 0
""",
            RO,
            "error[TA02]",
        )


def test_read_write_region_can_narrow_to_read_only():
    with tempfile.TemporaryDirectory() as td:
        _assert_accept(
            td,
            """fn main() -> int:
    p : *int = allocat(UART_MMIO)
    return *p
""",
            RW,
        )


def test_single_file_mode_uses_sibling_core_toml():
    with tempfile.TemporaryDirectory() as td:
        _write_project(
            td,
            RW,
            """fn main() -> int:
    mmio := allocat(UART_MMIO)
    return *mmio
""",
        )
        src = os.path.join(td, "main.cr")
        r, ccr, data = _compile_file(src, os.path.join(td, "single"))
        text = r.stdout + r.stderr
        assert r.returncode == 0, f"single-file allocat failed:\n{text}"
        assert data is not None
        assert 0x7FFF0000 in _alloc_at_bases(data)
        try:
            os.unlink(ccr)
        except FileNotFoundError:
            pass


def test_missing_platform_configuration_rejected():
    with tempfile.TemporaryDirectory() as td:
        _write_project(
            td,
            "",
            """fn main() -> int:
    mmio := allocat(UART_MMIO)
    return 0
""",
        )
        os.unlink(os.path.join(td, "Core.toml"))
        r, ccr, data = _compile_project(td)
        text = r.stdout + r.stderr
        assert r.returncode != 0, f"allocat without Core.toml was accepted\n{text}"
        assert "platform configuration" in text, text
        assert data is None


def test_unknown_region_rejected():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(NOT_DECLARED)
    return 0
""",
            RW,
            "Undefined platform region",
        )


def test_missing_access_rejected():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(UART_MMIO)
    return 0
""",
            """[regions.UART_MMIO]
base = 0x7fff0000
capacity = 4096
""",
            "Invalid platform region configuration",
        )


def test_unsupported_access_rejected():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(UART_MMIO)
    return 0
""",
            """[regions.UART_MMIO]
base = 0x7fff0000
capacity = 4096
access = "write_only"
""",
            "Invalid platform region configuration",
        )


def test_missing_capacity_rejected():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(UART_MMIO)
    return 0
""",
            """[regions.UART_MMIO]
base = 0x7fff0000
access = "read_write"
""",
            "Invalid platform region configuration",
        )


def test_misaligned_base_rejected():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(UART_MMIO)
    return 0
""",
            """[regions.UART_MMIO]
base = 0x7fff0004
capacity = 4096
access = "read_write"
""",
            "Invalid platform region configuration",
        )


def test_allocat_argument_must_be_identifier():
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(1 + 2)
    return 0
""",
            RW,
            "logical region identifier",
        )


def test_capacity_is_bytes_for_one_past():
    tiny = """[regions.TINY]
base = 0x1000
capacity = 16
access = "read_write"
"""
    with tempfile.TemporaryDirectory() as td:
        _assert_accept(
            td,
            """fn main() -> int:
    p := allocat(TINY)
    last := p + 1
    return *last
""",
            tiny,
        )
    with tempfile.TemporaryDirectory() as td:
        _assert_accept(
            td,
            """fn main() -> int:
    p := allocat(TINY)
    end := p + 2
    return 0
""",
            tiny,
        )
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(TINY)
    end := p + 2
    return *end
""",
            tiny,
            "error[TK01]",
        )
    with tempfile.TemporaryDirectory() as td:
        _assert_reject(
            td,
            """fn main() -> int:
    p := allocat(TINY)
    far := p + 3
    return 0
""",
            tiny,
            "error[TK01]",
        )


def test_config_change_invalidates_ir_cache():
    work = os.path.join(BASE, "build", "test_allocat_cache")
    os.makedirs(work, exist_ok=True)
    src = os.path.join(work, "probe.cr")
    ccr = os.path.join(work, "probe.ccr")
    try:
        with open(src, "w", encoding="utf-8") as fh:
            fh.write("""fn main() -> int:
    p := allocat(REG)
    return *p
""")
        _run([COREC, "clean-cache"])
        try:
            os.unlink(ccr)
        except FileNotFoundError:
            pass
        with open(os.path.join(work, "Core.toml"), "w", encoding="utf-8") as fh:
            fh.write("""[regions.REG]
base = 0x1000
capacity = 4096
access = "read_write"
""")
        r = _run([COREC, "ccr", src, "-o", ccr])
        assert r.returncode == 0, (r.stdout + r.stderr)
        with open(ccr, "rb") as fh:
            first = fh.read()
        assert 0x1000 in _alloc_at_bases(first)

        with open(os.path.join(work, "Core.toml"), "w", encoding="utf-8") as fh:
            fh.write("""[regions.REG]
base = 0x2000
capacity = 4096
access = "read_write"
""")
        r2 = _run([COREC, "ccr", src, "-o", ccr])
        assert r2.returncode == 0, (r2.stdout + r2.stderr)
        with open(ccr, "rb") as fh:
            second = fh.read()
        assert 0x2000 in _alloc_at_bases(second), (
            "config change reused stale IR: bases "
            f"{_alloc_at_bases(second)}")
        assert 0x1000 not in _alloc_at_bases(second)
    finally:
        for path in (src, ccr):
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass
        _run([COREC, "clean-cache"])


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
