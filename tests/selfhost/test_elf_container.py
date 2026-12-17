#!/usr/bin/env python3
"""ELF container coverage: static/dynamic sections, symbols, and .so reading.

The container layer owns the ELF64 headers, program headers, section headers,
symbol/string tables and the section table. These checks exercise both the
static and dynamic paths from `corec build`, and verify that the linker's
container reader selects the real `.text` section of a shared object instead of
an earlier executable section such as `.init`.
"""

import os
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
COREARCH = BASE / "build" / "corearch"


def _run(args, timeout=120, env=None):
    return subprocess.run(args, cwd=BASE, capture_output=True, text=True, timeout=timeout, env=env)


def _read_u16(buf, off):
    return struct.unpack_from("<H", buf, off)[0]


def _read_u32(buf, off):
    return struct.unpack_from("<I", buf, off)[0]


def _read_u64(buf, off):
    return struct.unpack_from("<Q", buf, off)[0]


def _sections(elf):
    shoff = _read_u64(elf, 40)
    shnum = _read_u16(elf, 60)
    shstrndx = _read_u16(elf, 62)
    raw = []
    for index in range(shnum):
        pos = shoff + index * 64
        raw.append({
            "name_off": _read_u32(elf, pos),
            "type": _read_u32(elf, pos + 4),
            "flags": _read_u64(elf, pos + 8),
            "addr": _read_u64(elf, pos + 16),
            "offset": _read_u64(elf, pos + 24),
            "size": _read_u64(elf, pos + 32),
            "link": _read_u32(elf, pos + 40),
            "info": _read_u32(elf, pos + 44),
            "align": _read_u64(elf, pos + 48),
            "entsize": _read_u64(elf, pos + 56),
        })
    shstr = raw[shstrndx]
    names = []
    for section in raw:
        start = shstr["offset"] + section["name_off"]
        end = elf.find(b"\x00", start)
        names.append(elf[start:end].decode("ascii", errors="replace"))
    return raw, names


def _symbol_names(elf, sections, names):
    sym_index = names.index(".symtab")
    symtab = sections[sym_index]
    strtab = sections[symtab["link"]]
    count = symtab["size"] // 24
    symbols = []
    for index in range(count):
        pos = symtab["offset"] + index * 24
        name_off = _read_u32(elf, pos)
        info = elf[pos + 4]
        value = _read_u64(elf, pos + 8)
        start = strtab["offset"] + name_off
        end = elf.find(b"\x00", start)
        symbols.append({
            "name": elf[start:end].decode("ascii", errors="replace"),
            "bind": info >> 4,
            "kind": info & 0xf,
            "value": value,
        })
    return symbols


def _check_container(elf, expected_type, expected_phnum, required_sections):
    assert elf[:4] == b"\x7fELF", "missing ELF magic"
    assert elf[4] == 2 and elf[5] == 1, "expected ELF64 little-endian"
    assert _read_u16(elf, 16) == expected_type, "wrong ELF type"
    assert _read_u16(elf, 18) == 62, "wrong machine id"
    assert _read_u16(elf, 56) == expected_phnum, "wrong program header count"
    for section in _sections(elf)[0][1:]:
        align = section["align"]
        if align > 0 and section["type"] != 8:
            assert section["offset"] % align == 0, f"section offset 0x{section['offset']:x} is not {align}-aligned"
            assert section["addr"] % align == 0, f"section address 0x{section['addr']:x} is not {align}-aligned"
    sections, names = _sections(elf)
    assert names[0] == "", "section zero must have the empty name"
    for required in required_sections:
        assert required in names, f"missing section {required}"
    return sections, names


def test_static_and_dynamic_build(tmp):
    source = tmp / "container.cr"
    source.write_text(
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n\n"
        "fn main() -> int:\n"
        "    return add(2, 3)\n"
    )
    static_out = tmp / "static_bin"
    r = _run([str(COREC), "build", str(source), "-o", str(static_out), "--static"])
    assert r.returncode == 0, r.stdout + r.stderr
    assert static_out.exists(), "static build produced no executable"
    assert (tmp / "static_bin.ccr").exists(), "static build produced no .ccr"
    assert (tmp / "static_bin.cir").exists(), "static build produced no .cir"
    static_elf = static_out.read_bytes()
    sections, names = _check_container(
        static_elf,
        2,
        5,
        [
            ".text", ".rodata", ".data", ".bss", ".symtab", ".strtab",
            ".shstrtab", ".tbss", ".note.gnu.build-id", ".note.ABI-tag",
            ".heap",
        ],
    )
    symbols = _symbol_names(static_elf, sections, names)
    assert any(s["name"] == "main" and s["bind"] == 1 and s["kind"] == 2 for s in symbols), \
        "main is not a global function symbol"
    assert any(s["name"] == "__core_main_tls" and s["kind"] == 6 for s in symbols), \
        "main TLS symbol is missing"
    static_by_name = {name: sections[i] for i, name in enumerate(names)}
    assert static_by_name[".tbss"]["type"] == 8 and static_by_name[".tbss"]["flags"] & 1024, \
        "TLS section is not an allocated TLS NOBITS section"
    assert static_by_name[".note.gnu.build-id"]["type"] == 7, \
        "build-id note section is missing"
    assert static_by_name[".note.ABI-tag"]["type"] == 7, \
        "ABI-tag note section is missing"
    # The static image now carries PT_NOTE and PT_TLS before GNU_STACK.
    ph_types = [_read_u32(static_elf, 64 + index * 56) for index in range(5)]
    assert ph_types == [1, 1, 4, 7, 0x6474e551], f"unexpected program headers: {ph_types}"
    run = _run([str(static_out)], timeout=10)
    assert run.returncode == 0, f"static image did not execute: {run.stderr}"

    dynamic_out = tmp / "dynamic_bin"
    r = _run([str(COREC), "build", str(source), "-o", str(dynamic_out)])
    assert r.returncode == 0, r.stdout + r.stderr
    dynamic_elf = dynamic_out.read_bytes()
    dynamic_sections, dynamic_names = _check_container(
        dynamic_elf,
        2,
        11,
        [
            ".interp", ".text", ".plt", ".got.plt", ".dynamic", ".dynsym",
            ".dynstr", ".rela.plt", ".rela.dyn", ".tbss", ".note.gnu.build-id",
            ".note.ABI-tag", ".hash", ".gnu.hash", ".heap",
        ],
    )
    by_name = {name: dynamic_sections[i] for i, name in enumerate(dynamic_names)}
    assert by_name[".dynamic"]["type"] == 6
    assert by_name[".dynsym"]["type"] == 11
    assert by_name[".rela.plt"]["type"] == 4
    assert by_name[".hash"]["type"] == 5
    assert by_name[".gnu.hash"]["type"] == 1879048182
    load_flags = []
    for index in range(11):
        p_type = _read_u32(dynamic_elf, 64 + index * 56)
        if p_type == 1:
            load_flags.append(_read_u32(dynamic_elf, 64 + index * 56 + 4))
    assert all((flags & 3) != 3 for flags in load_flags), \
        f"a load segment is both writable and executable: {load_flags}"
    tls_align = _read_u64(dynamic_elf, 64 + 8 * 56 + 48)
    tls_vaddr = _read_u64(dynamic_elf, 64 + 8 * 56 + 16)
    assert tls_align == 8 and tls_vaddr % tls_align == 0, "PT_TLS alignment is invalid"


def test_so_reader_selects_text(tmp):
    gcc = shutil.which("gcc")
    if gcc is None:
        print("[SKIP] gcc is not available for the .so reader check")
        return
    c_source = tmp / "shim.c"
    c_source.write_text(
        "int shim_value(int x) {\n"
        "    __asm__ volatile(\".byte 0xde, 0xad, 0xbe, 0xef\");\n"
        "    return x + 1;\n"
        "}\n"
    )
    shim = tmp / "shim.so"
    r = _run([gcc, "-shared", "-fPIC", "-O2", str(c_source), "-o", str(shim)], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr

    core_source = tmp / "extern.cr"
    core_source.write_text(
        "@[!extern]\n"
        "fn shim_value(x: int) -> int\n\n"
        "fn main() -> int:\n"
        "    return shim_value(1)\n"
    )
    r = _run([str(COREC), "ccr", str(core_source)])
    assert r.returncode == 0, r.stdout + r.stderr
    ccr = tmp / "extern.cr.ccr"
    assert ccr.exists(), "corec ccr wrote no .ccr"

    linked = tmp / "linked"
    r = _run([
        str(COREARCH), str(ccr), "--elf", "--link", str(shim),
        "--static", "-o", str(linked),
    ])
    assert r.returncode == 0, r.stdout + r.stderr
    assert linked.exists(), "corearch wrote no linked executable"

    elf = linked.read_bytes()
    shim_bytes = shim.read_bytes()
    shim_sections, shim_names = _sections(shim_bytes)
    text = shim_sections[shim_names.index(".text")]
    text_bytes = shim_bytes[text["offset"]:text["offset"] + text["size"]]
    assert b"\xde\xad\xbe\xef" in text_bytes, "the C shim lost its marker bytes"
    assert text_bytes in elf, "the linker copied a section other than .text"
    linked_sections, _linked_names = _sections(elf)
    assert any(section["type"] == 2 for section in linked_sections), \
        "linked executable lost its .symtab container section"


def test_external_function_targets(tmp):
    gcc = shutil.which("gcc")
    if gcc is None:
        print("[SKIP] gcc is not available for external function-target checks")
        return
    shim_c = tmp / "shim_raw.c"
    shim_c.write_text(
        "int shim_value(int x) {\n"
        "    const char msg[] = \"S\\n\";\n"
        "    long ret;\n"
        "    __asm__ volatile(\"syscall\" : \"=a\"(ret) : \"a\"(1), \"D\"(1), \"S\"(msg), \"d\"(2) : \"rcx\", \"r11\", \"memory\");\n"
        "    return x + 1;\n"
        "}\n"
    )
    shim = tmp / "shim_raw.so"
    r = _run([gcc, "-shared", "-fPIC", "-nostdlib", "-O2", str(shim_c), "-o", str(shim)], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    source = tmp / "external_targets.cr"
    source.write_text(
        "@[!extern]\n"
        "fn shim_value(x: int) -> int\n\n"
        "fn apply(f: extern fn(int) -> int, x: int) -> int:\n"
        "    return f(x)\n\n"
        "fn main() -> int:\n"
        "    shim_value(1)\n"
        "    f := fn.shim_value\n"
        "    f(2)\n"
        "    apply(fn.shim_value, 3)\n"
        "    return 0\n"
    )
    r = _run([str(COREC), "ccr", str(source)], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    ccr = tmp / "external_targets.cr.ccr"
    assert ccr.exists(), "extern target test produced no .ccr"
    static_out = tmp / "external_targets_static"
    r = _run([str(COREARCH), str(ccr), "--link", str(shim), "--static", "-o", str(static_out)], timeout=120)
    assert r.returncode == 0, r.stdout + r.stderr
    r = _run([str(static_out)], timeout=10)
    assert r.returncode == 0 and r.stdout == "S\nS\nS\n", (r.returncode, r.stdout, r.stderr)
    dynamic_out = tmp / "external_targets_dynamic"
    r = _run([str(COREARCH), str(ccr), "--link", str(shim), "-o", str(dynamic_out)], timeout=120)
    assert r.returncode == 0, r.stdout + r.stderr
    environment = os.environ.copy()
    environment["LD_LIBRARY_PATH"] = str(tmp)
    r = _run([str(dynamic_out)], timeout=10, env=environment)
    assert r.returncode == 0 and r.stdout == "S\nS\nS\n", (r.returncode, r.stdout, r.stderr)
    version_map = tmp / "shim.map"
    version_map.write_text("SHIM_1.0 { global: shim_value; local: *; };\n")
    versioned_shim = tmp / "shim_versioned.so"
    r = _run([
        gcc, "-shared", "-fPIC", "-nostdlib", "-O2", str(shim_c),
        "-Wl,--version-script=" + str(version_map), "-o", str(versioned_shim),
    ], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    versioned_out = tmp / "external_targets_versioned"
    r = _run([str(COREARCH), str(ccr), "--link", str(versioned_shim), "-o", str(versioned_out)], timeout=120)
    assert r.returncode == 0, r.stdout + r.stderr
    r = _run([str(versioned_out)], timeout=10, env=environment)
    assert r.returncode == 0 and r.stdout == "S\nS\nS\n", (r.returncode, r.stdout, r.stderr)
    versioned_sections, versioned_names = _sections(versioned_out.read_bytes())
    assert ".gnu.version" in versioned_names and ".gnu.version_r" in versioned_names, \
        "versioned external symbol emitted no GNU version sections"


def test_static_archive(tmp):
    gcc = shutil.which("gcc")
    ar = shutil.which("ar")
    if gcc is None or ar is None:
        print("[SKIP] gcc/ar is not available for static-archive checks")
        return
    add_c = tmp / "archive_add.c"
    add_c.write_text("int archive_value = 5;\nint shim_add(int x) { return x + 1; }\n")
    mark_c = tmp / "archive_mark.c"
    mark_c.write_text(
        "int shim_add(int x);\n"
        "extern int archive_value;\n"
        "static int archive_counter = 5;\n"
        "static int archive_zero;\n"
        "int shim_mark(int x) {\n"
        "    archive_counter += 1;\n"
        "    archive_zero += 2;\n"
        "    int y = shim_add(x);\n"
        "    const char *msg = \"A\\n\";\n"
        "    long ret;\n"
        "    __asm__ volatile(\"syscall\" : \"=a\"(ret) : \"a\"(1), \"D\"(1), \"S\"(msg), \"d\"(2) : \"rcx\", \"r11\", \"memory\");\n"
        "    return y + archive_counter + archive_zero + archive_value - 13;\n"
        "}\n"
    )
    flags = ["-c", "-fPIC", "-fno-stack-protector", "-O2"]
    add_o = tmp / "archive_add.o"
    mark_o = tmp / "archive_mark.o"
    r = _run([gcc] + flags + [str(add_c), "-o", str(add_o)], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    r = _run([gcc] + flags + [str(mark_c), "-o", str(mark_o)], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    archive = tmp / "libshim.a"
    r = _run([ar, "rcs", str(archive), str(add_o), str(mark_o)], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    source = tmp / "static_archive.cr"
    source.write_text(
        "@[!extern]\n"
        "fn shim_mark(x: int) -> int\n\n"
        "fn main() -> int:\n"
        "    shim_mark(41)\n"
        "    return 0\n"
    )
    r = _run([str(COREC), "ccr", str(source)], timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    ccr = tmp / "static_archive.cr.ccr"
    out = tmp / "static_archive"
    r = _run([str(COREARCH), str(ccr), "--link", str(archive), "--static", "-o", str(out)], timeout=120)
    assert r.returncode == 0, r.stdout + r.stderr
    r = _run([str(out)], timeout=10)
    assert r.returncode == 0 and r.stdout == "A\n", (r.returncode, r.stdout, r.stderr)


def main():
    if not COREC.exists() or not COREARCH.exists():
        print("[FAIL] build/corec or build/corearch is missing")
        return 1
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        test_static_and_dynamic_build(tmp)
        test_so_reader_selects_text(tmp)
        test_external_function_targets(tmp)
        test_static_archive(tmp)
    print("[PASS] ELF container static/dynamic sections, symbols, and .so reader")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
