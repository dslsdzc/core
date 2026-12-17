#!/usr/bin/env python3
"""Generate the raw concurrency runtime blob for the V6 channel surface.

The channel implementation is low-level runtime code: it holds pointer/word
values in integer slots and talks to the scheduler's assembly boundary. V6
source keeps only the typed channel API (`conc_chan_api.cr`); the implementation
is compiled here into raw machine code and embedded by corearch.

Only the functions reachable from the four channel entry points are kept. This
keeps the blob small and makes its dependency set explicit. The prelude is
always kept because sequence constructions emitted by the backend call its
`__seq_*` helpers directly.
"""

from __future__ import annotations

import dataclasses
import struct
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BASE / "bootstrap"))

from corec.backend.x86_64_stack_asm import X86_64StackAsmGen
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.ir_gen import IRGen
from corec.frontend.lambda_lift import lift_and_inline
from corec.frontend.lexer import Lexer
from corec.frontend.name_resolver import NameResolver
from corec.frontend.parser import Parser
from corec.frontend.type_checker import TypeChecker
from corec.frontend.v6_lower import lower_compilation_unit
from corec.syntax.ast import (
    ArrayLit, Builtin, Call, FunctionDecl, Ident, LetDecl, Literal, UnaryOp,
)


RUNTIME_DIR = BASE / "src" / "os" / "linux" / "runtime"
PRELUDE = RUNTIME_DIR / "conc_prelude.cr"
BODY_FILES = [
    RUNTIME_DIR / "conc.cr",
    RUNTIME_DIR / "arena.cr",
    RUNTIME_DIR / "conc_cpu.cr",
]
EXPORTS = [
    "conc_chan_make",
    "conc_sched_send_int",
    "conc_sched_recv_int",
    "conc_sched_close",
]

# Symbols the target runtime supplies. A new dependency must be added here
# deliberately; an unknown external is a generator error, not a link failure at
# run time.
EXTERNAL_RUNTIME = {
    "fiber_init",
    "fiber_switch",
    "rt_atomic_cas",
    "rt_atomic_fetch_add",
    "rt_atomic_load",
    "rt_atomic_store",
    "rt_current_arena",
    "rt_m_idx",
    "rt_set_current_arena",
    "rt_set_m_idx",
    "rt_sigreturn_stub",
    "rt_sp",
    "sched_call_0",
    "sched_call_1",
    "sched_call_2",
    "sched_call_3",
    "sched_call_4",
}


def walk(node):
    if isinstance(node, (list, tuple)):
        for item in node:
            yield from walk(item)
        return
    if not dataclasses.is_dataclass(node):
        return
    yield node
    for field in dataclasses.fields(node):
        yield from walk(getattr(node, field.name))


def collect_targets(node, targets: set[str]) -> bool:
    """Collect called/referenced function names. Return False on an indirect call."""
    direct = True
    for item in walk(node):
        if isinstance(item, Call):
            if isinstance(item.func, Ident):
                targets.add(item.func.name)
            else:
                direct = False
        elif isinstance(item, Builtin) and item.name == "$fnaddr":
            for argument in item.args:
                if isinstance(argument, Ident):
                    targets.add(argument.name)
    return direct


def read_source() -> tuple[str, set[str]]:
    prelude_src = PRELUDE.read_text(encoding="utf-8")
    prelude_ast = Parser(Lexer(prelude_src, v6=True).tokenize(), v6=True).parse_compilation_unit()
    prelude_names = {
        decl.name for decl in prelude_ast.declarations if isinstance(decl, FunctionDecl)
    }
    parts = [prelude_src]
    for path in BODY_FILES:
        lines = [
            line for line in path.read_text(encoding="utf-8").splitlines()
            if not line.lstrip().startswith("import ")
        ]
        parts.append("\n".join(lines))
    return "\n".join(parts), prelude_names


def prune_to_channel_runtime(ast, prelude_names: set[str]):
    functions = {
        decl.name: decl for decl in ast.declarations if isinstance(decl, FunctionDecl)
    }
    calls: dict[str, set[str]] = {}
    roots: set[str] = set(EXPORTS) | set(prelude_names)
    indirect = False

    for decl in ast.declarations:
        if isinstance(decl, FunctionDecl):
            if decl.body is None:
                continue
            targets: set[str] = set()
            if not collect_targets(decl.body, targets):
                indirect = True
            calls[decl.name] = targets
        else:
            targets = set()
            if not collect_targets(decl, targets):
                indirect = True
            roots |= targets

    if indirect:
        raise SystemExit("concurrency runtime contains an unresolvable indirect call")

    reachable: set[str] = set()
    pending = list(roots)
    while pending:
        name = pending.pop()
        if name in reachable or name not in functions:
            continue
        reachable.add(name)
        for target in calls.get(name, ()):
            if target in functions and target not in reachable:
                pending.append(target)

    ast.declarations = [
        decl for decl in ast.declarations
        if not isinstance(decl, FunctionDecl)
        or decl.body is None
        or decl.name in reachable
    ]
    return reachable


class Elf:
    def __init__(self, data: bytes):
        self.data = data
        if data[:4] != b"\x7fELF" or data[4] != 2:
            raise SystemExit("not an ELF64 object")
        self.e_shoff = struct.unpack_from("<Q", data, 40)[0]
        self.e_shentsize = struct.unpack_from("<H", data, 58)[0]
        self.e_shnum = struct.unpack_from("<H", data, 60)[0]
        self.e_shstrndx = struct.unpack_from("<H", data, 62)[0]
        self.sections = []
        for index in range(self.e_shnum):
            offset = self.e_shoff + index * self.e_shentsize
            header = struct.unpack_from("<IIQQQQIIQQ", data, offset)
            self.sections.append({
                "name_off": header[0], "type": header[1], "flags": header[2],
                "addr": header[3], "offset": header[4], "size": header[5],
                "link": header[6], "info": header[7], "align": header[8],
                "entsize": header[9],
            })
        name_section = self.sections[self.e_shstrndx]
        names = data[name_section["offset"]:name_section["offset"] + name_section["size"]]
        for section in self.sections:
            end = names.find(b"\0", section["name_off"])
            section["name"] = names[section["name_off"]:end].decode("ascii")
        self.by_name = {section["name"]: index for index, section in enumerate(self.sections)}

    def section(self, name: str):
        return self.sections[self.by_name[name]]

    def section_data(self, name: str) -> bytes:
        section = self.section(name)
        return self.data[section["offset"]:section["offset"] + section["size"]]

    def symbols(self):
        symtab = self.section(".symtab")
        strings_section = self.sections[symtab["link"]]
        strings = self.data[strings_section["offset"]:strings_section["offset"] + strings_section["size"]]
        result = []
        for offset in range(symtab["offset"], symtab["offset"] + symtab["size"], 24):
            name_off, info, other, shndx, value, size = struct.unpack_from("<IBBHQQ", self.data, offset)
            end = strings.find(b"\0", name_off)
            name = strings[name_off:end].decode("ascii")
            result.append({
                "name": name, "info": info, "shndx": shndx,
                "value": value, "size": size,
            })
        return result

    def rela(self, name: str):
        section = self.section(name)
        entries = []
        for offset in range(section["offset"], section["offset"] + section["size"], 24):
            r_offset, r_info, r_addend = struct.unpack_from("<QQq", self.data, offset)
            entries.append((r_offset, r_info >> 32, r_info & 0xFFFFFFFF, r_addend))
        return entries


def collect_empty_sequence_globals(ast) -> list[str]:
    """Globals whose initializer is an empty sequence.

    The Python bootstrap backend writes scalar initializers into .data but has
    no runtime hook for a global sequence initializer. corearch gives these
    globals a shared empty record through a pointer patch. Any other
    non-scalar initializer would need a different mechanism, so reject it here
    instead of silently leaving a null pointer in the blob.
    """
    empty: list[str] = []
    for decl in ast.declarations:
        if not isinstance(decl, LetDecl):
            continue
        for name, value in zip(decl.names, decl.values):
            if isinstance(value, ArrayLit):
                if value.elements:
                    raise SystemExit(
                        f"global {name!r} has a non-empty sequence initializer"
                    )
                empty.append(name)
            elif isinstance(value, Literal):
                if value.kind == "string":
                    raise SystemExit(
                        f"global {name!r} has a string initializer; "
                        "the concurrency blob has no string-global initializer"
                    )
            elif isinstance(value, UnaryOp) and isinstance(value.operand, Literal):
                if value.operand.kind == "string":
                    raise SystemExit(
                        f"global {name!r} has a string initializer; "
                        "the concurrency blob has no string-global initializer"
                    )
            else:
                raise SystemExit(
                    f"global {name!r} has an unsupported initializer "
                    f"({type(value).__name__})"
                )
    return empty


def compile_runtime() -> tuple[bytes, list[str]]:
    source, prelude_names = read_source()
    ast = Parser(Lexer(source, v6=True).tokenize(), v6=True).parse_compilation_unit()
    ast = lift_and_inline(ast)
    ast = lower_compilation_unit(ast)
    empty_sequence_globals = collect_empty_sequence_globals(ast)
    kept = prune_to_channel_runtime(ast, prelude_names)
    print(f"kept {len(kept)} functions")

    resolver = NameResolver()
    resolver.resolve(ast)
    ast = MatchDesugarer(resolver.symtab).desugar(ast)
    checker = TypeChecker(resolver.symtab)
    checker.check(ast)
    if resolver.errors or checker.errors:
        errors = resolver.errors + checker.errors
        for error in errors:
            print(error)
        raise SystemExit(f"concurrency runtime type errors: {len(errors)}")

    module = IRGen(resolver.symtab, bigint_mode=False).gen_module(ast)
    assembly = X86_64StackAsmGen(module, runtime_only=True).generate()
    tmp = BASE / "build" / "conc_blob"
    tmp.mkdir(parents=True, exist_ok=True)
    asm_path = tmp / "conc_runtime.s"
    obj_path = tmp / "conc_runtime.o"
    asm_path.write_text(assembly + "\n", encoding="utf-8")
    result = subprocess.run(["as", "-o", str(obj_path), str(asm_path)],
                            capture_output=True, text=True)
    if result.returncode != 0:
        raise SystemExit(result.stderr)
    return obj_path.read_bytes(), empty_sequence_globals


def align_up(value: int, alignment: int) -> int:
    return (value + alignment - 1) // alignment * alignment


def build_blob(obj_data: bytes, empty_sequence_globals: list[str]):
    elf = Elf(obj_data)
    text = elf.section_data(".text")
    rodata = elf.section_data(".rodata")
    data = elf.section_data(".data")
    if elf.section(".bss")["size"] != 0:
        raise SystemExit("unexpected concurrency runtime .bss")
    for section_name in (".rela.data", ".rela.rodata"):
        if section_name in elf.by_name:
            raise SystemExit(f"unexpected {section_name}")

    rodata_base = align_up(len(text), 16)
    data_base = align_up(rodata_base + len(rodata), 8)
    data_end = data_base + len(data)
    record_base = 0
    if empty_sequence_globals:
        record_base = align_up(data_end, 8)
        total = align_up(record_base + 32 + 8, 16)
    else:
        total = align_up(data_end, 16)
    blob = bytearray(total)
    blob[0:len(text)] = text
    blob[rodata_base:rodata_base + len(rodata)] = rodata
    blob[data_base:data_base + len(data)] = data

    symbols = elf.symbols()
    section_bases = {
        elf.by_name[".text"]: 0,
        elf.by_name[".rodata"]: rodata_base,
        elf.by_name[".data"]: data_base,
    }
    pointer_patches = []
    if empty_sequence_globals:
        # The record points at its data header's elements; corearch turns both
        # fields into absolute addresses after the blob has a code position.
        pointer_patches.append((record_base, record_base + 32))
        for name in empty_sequence_globals:
            found = None
            for candidate in ("_g_g_" + name, "_g_" + name):
                for symbol in symbols:
                    if symbol["name"] == candidate and symbol["shndx"] == elf.by_name[".data"]:
                        found = symbol
                        break
                if found is not None:
                    break
            if found is None:
                raise SystemExit(f"empty sequence global {name!r} has no .data symbol")
            pointer_patches.append((data_base + found["value"], record_base))

    alloc_relocs = []
    external_relocs = []
    for r_offset, symbol_index, r_type, addend in elf.rela(".rela.text"):
        symbol = symbols[symbol_index]
        if symbol["name"] == "alloc" and symbol["shndx"] == 0:
            if r_type not in (2, 4) or addend != -4:
                raise SystemExit(f"unexpected alloc relocation at {r_offset:#x}")
            alloc_relocs.append(r_offset)
            struct.pack_into("<i", blob, r_offset, 0)
            continue
        if symbol["shndx"] not in section_bases:
            if symbol["shndx"] != 0:
                raise SystemExit(f"unresolved concurrency symbol {symbol['name']!r}")
            if symbol["name"] not in EXTERNAL_RUNTIME:
                raise SystemExit(
                    f"concurrency runtime needs undeclared external {symbol['name']!r}"
                )
            if r_type not in (2, 4) or addend != -4:
                raise SystemExit(
                    f"unexpected external relocation for {symbol['name']!r} at {r_offset:#x}"
                )
            external_relocs.append((symbol["name"], r_offset))
            struct.pack_into("<i", blob, r_offset, 0)
            continue
        target = section_bases[symbol["shndx"]] + symbol["value"]
        if r_type in (2, 4):
            value = target + addend - r_offset
            if value < -(1 << 31) or value >= (1 << 31):
                raise SystemExit(f"relocation overflow at {r_offset:#x}")
            struct.pack_into("<i", blob, r_offset, value)
        else:
            raise SystemExit(f"unsupported relocation type {r_type} at {r_offset:#x}")

    functions = {}
    for symbol in symbols:
        if symbol["shndx"] == elf.by_name[".text"] and symbol["name"] in EXPORTS:
            functions[symbol["name"]] = symbol["value"]
    missing = [name for name in EXPORTS if name not in functions]
    if missing:
        raise SystemExit(f"concurrency blob missing exports: {missing}")
    return bytes(blob), functions, alloc_relocs, external_relocs, pointer_patches


def emit_core(blob: bytes, functions: dict[str, int], alloc_relocs: list[int],
              external_relocs: list[tuple[str, int]],
              pointer_patches: list[tuple[int, int]]) -> str:
    lines = []
    lines.append("// === conc_blob.cr ===")
    lines.append("// Generated by tools/gen_conc_blob.py from the concurrency runtime")
    lines.append("// implementation. Do not edit by hand. The channel API is declared in")
    lines.append("// conc_chan_api.cr; this blob is the raw implementation behind it.")
    lines.append("")
    lines.append(f"CONC_BLOB_SIZE : int = {len(blob)}")
    lines.append("")
    lines.append("fn conc_blob_hex() -> string:")
    hx = blob.hex()
    chunk = 256
    first = True
    for index in range(0, len(hx), chunk):
        part = hx[index:index + chunk]
        if first:
            lines.append(f'    h: mut = "{part}"')
            first = False
        else:
            lines.append(f'    h = h + "{part}"')
    if first:
        lines.append('    h: mut = ""')
    lines.append("    return h")
    lines.append("")
    lines.append("fn conc_blob_byte_from_hex(character: int) -> int:")
    lines.append("    if character >= 48 && character <= 57:")
    lines.append("        return character - 48")
    lines.append("    if character >= 97 && character <= 102:")
    lines.append("        return character - 87")
    lines.append("    return character - 55")
    lines.append("")
    lines.append("fn conc_blob_bytes() -> string:")
    lines.append("    h := conc_blob_hex()")
    lines.append("    hl := strlen(h)")
    lines.append("    n := hl / 2")
    lines.append("    out := alloc(n + 1)")
    lines.append("    i: mut = 0")
    lines.append("    loop:")
    lines.append("        if i >= n:")
    lines.append("            break")
    lines.append("        hi := conc_blob_byte_from_hex(byteLoad(h, i * 2))")
    lines.append("        lo := conc_blob_byte_from_hex(byteLoad(h, i * 2 + 1))")
    lines.append("        byteStore(out, i, hi * 16 + lo)")
    lines.append("        i = i + 1")
    lines.append("    byteStore(out, n, 0)")
    lines.append("    return out")
    lines.append("")
    lines.append("fn conc_blob_symbol(name: string) -> int?:")
    for name, offset in sorted(functions.items()):
        lines.append(f'    if streq(name, "{name}") != 0:')
        lines.append(f"        return {offset}")
    lines.append("    return none")
    lines.append("")
    lines.append("fn conc_blob_symbol_count() -> int:")
    lines.append(f"    return {len(functions)}")
    lines.append("")
    lines.append("fn conc_blob_symbol_name(index: int) -> string:")
    for index, name in enumerate(sorted(functions)):
        lines.append(f"    if index == {index}:")
        lines.append(f'        return "{name}"')
    lines.append('    return ""')
    lines.append("")
    lines.append("fn conc_blob_alloc_count() -> int:")
    lines.append(f"    return {len(alloc_relocs)}")
    lines.append("")
    lines.append("fn conc_blob_alloc_off(index: int) -> int?:")
    for index, offset in enumerate(alloc_relocs):
        lines.append(f"    if index == {index}:")
        lines.append(f"        return {offset}")
    lines.append("    return none")
    lines.append("")
    lines.append("fn conc_blob_external_count() -> int:")
    lines.append(f"    return {len(external_relocs)}")
    lines.append("")
    lines.append("fn conc_blob_external_name(index: int) -> string:")
    for index, (name, _offset) in enumerate(external_relocs):
        lines.append(f"    if index == {index}:")
        lines.append(f'        return "{name}"')
    lines.append('    return ""')
    lines.append("")
    lines.append("fn conc_blob_external_off(index: int) -> int?:")
    for index, (_name, offset) in enumerate(external_relocs):
        lines.append(f"    if index == {index}:")
        lines.append(f"        return {offset}")
    lines.append("    return none")
    lines.append("")
    lines.append("fn conc_blob_pointer_count() -> int:")
    lines.append(f"    return {len(pointer_patches)}")
    lines.append("")
    lines.append("fn conc_blob_pointer_field(index: int) -> int?:")
    for index, (field, _target) in enumerate(pointer_patches):
        lines.append(f"    if index == {index}:")
        lines.append(f"        return {field}")
    lines.append("    return none")
    lines.append("")
    lines.append("fn conc_blob_pointer_target(index: int) -> int?:")
    for index, (_field, target) in enumerate(pointer_patches):
        lines.append(f"    if index == {index}:")
        lines.append(f"        return {target}")
    lines.append("    return none")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    obj, empty_sequence_globals = compile_runtime()
    blob, functions, alloc_relocs, external_relocs, pointer_patches = build_blob(
        obj, empty_sequence_globals
    )
    output = RUNTIME_DIR / "conc_blob.cr"
    output.write_text(
        emit_core(blob, functions, alloc_relocs, external_relocs, pointer_patches),
        encoding="utf-8",
    )
    print(
        f"wrote {output} ({len(blob)} bytes, {len(functions)} symbols, "
        f"{len(alloc_relocs)} alloc calls, {len(external_relocs)} external calls, "
        f"{len(pointer_patches)} pointer patches)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
