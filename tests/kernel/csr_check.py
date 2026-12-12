#!/usr/bin/env python3
"""CSR1 (`.csr`, Core Specification Record) loader / verifier.

Format authority: `docs/verifier/csr-format.md` (CSR1 / 1.0). This script is the
executable loader+verifier used by the tests: it validates the 80-byte header,
the 32-byte section directory, every REQUIRED section record, all cross-index
and identity bindings, and the McTT certificates. It is deliberately strict;
any parse failure rejects the file (never falls back to an empty VC set).

Kernel trust: `CERT` proof terms are checked by `build/kernel` (the McTT trust
root). The stub mode (`--stub`, or a missing kernel) validates the container and
identities only and reports `verified=0 trust=stub-not-trust-root`; it is not a
trust root. `--require-kernel` turns a missing kernel into an error.

Usage:
    python3 tests/kernel/csr_check.py --canonical FILE
    python3 tests/kernel/csr_check.py --check FILE [--stub|--require-kernel]
    python3 tests/kernel/csr_check.py --dump FILE
    python3 tests/kernel/csr_check.py --emit-query FILE OUT
"""
import argparse
import hashlib
import pathlib
import re
import struct
import subprocess
import sys
import tempfile

BASE = pathlib.Path(__file__).resolve().parents[2]
DEFAULT_KERNEL = BASE / "build" / "kernel"

MAGIC = b"CSR1"
FORMAT_VERSION = 0x00010000
HEADER_SIZE = 80
DIR_ENTRY = 32

REQUIRED = {b"CERT", b"CTXT", b"DEPS", b"META", b"OBLG", b"PROV",
            b"STRS", b"SYMB", b"TERM", b"TRST", b"TYPE"}
KNOWN = REQUIRED | {b"DIAG"}

KERNEL_VERSION = "mctt-core-v1"
MCTT_ABI_VERSION = 1
MCTT_TERM_ENCODING_VERSION = 1
LANGUAGE_VERSION = 6

SYMBOL_KINDS = {0, 1, 2, 3, 4, 5}
TYPE_KINDS = set(range(0, 11))
TERM_KINDS = set(range(0, 41))
OBLG_KINDS = set(range(0, 17))
RESULTS = {0: "unproven", 1: "proved", 2: "failed", 3: "unsupported"}
COMPUTABILITY = {0: "not_applicable", 1: "computable", 2: "noncomputable", 3: "unknown"}
ENCODINGS = {0: "mctt", 1: "unsupported"}
ENFORCEMENT = {0: "advisory", 1: "required"}
EDGE_KINDS = set(range(0, 7))
ORIGIN_KINDS = set(range(0, 8))
SCOPE_KINDS = set(range(0, 5))
TRUST_KINDS = {0, 1, 2}
DIAG_STAGES = set(range(0, 9))
DIAG_SEVERITY = set(range(0, 4))

# Canonical McTT combinators (must match src/kernel/term_io.cr and the compiler
# translator; also see docs/verifier/csr-format.md section 5).
MC_PLUS = "(fn (nat) (fn (nat) (natrec (nat) (var 1) (succ (var 0)) (var 0))))"
MC_MULT = "(fn (nat) (fn (nat) (natrec (nat) (zero) (app (app " + MC_PLUS + " (var 2)) (var 0)) (var 1))))"
MC_EQNAT = "(fn (nat) (fn (nat) (pi (pi (nat) (typ 0)) (pi (app (var 0) (var 2)) (app (var 1) (var 2))))))"
MC_REFL = "(fn (nat) (fn (pi (nat) (typ 0)) (fn (app (var 0) (var 1)) (var 0))))"
MC_FALSE = "(pi (typ 0) (var 0))"
MC_PRED = "(fn (nat) (natrec (nat) (zero) (var 1) (var 0)))"
MC_SUB = "(fn (nat) (fn (nat) (natrec (nat) (var 1) (app " + MC_PRED + " (var 0)) (var 0))))"
MC_ISZERO = "(fn (nat) (natrec (nat) (succ (zero)) (zero) (var 0)))"
MC_AND = "(fn (nat) (fn (nat) (natrec (nat) (zero) (var 2) (var 1))))"
MC_OR = "(fn (nat) (fn (nat) (natrec (nat) (var 0) (succ (zero)) (var 1))))"
MC_LE = "(fn (nat) (fn (nat) (app " + MC_ISZERO + " (app (app " + MC_SUB + " (var 1)) (var 0)))))"
MC_EQ = "(fn (nat) (fn (nat) (app (app " + MC_AND + " (app (app " + MC_LE + " (var 1)) (var 0))) (app (app " + MC_LE + " (var 0)) (var 1)))))"
MC_NE = "(fn (nat) (fn (nat) (app " + MC_ISZERO + " (app (app " + MC_EQ + " (var 1)) (var 0)))))"
MC_LT = "(fn (nat) (fn (nat) (app (app " + MC_AND + " (app (app " + MC_LE + " (var 1)) (var 0))) (app " + MC_ISZERO + " (app (app " + MC_EQ + " (var 1)) (var 0))))))"
MC_GT = "(fn (nat) (fn (nat) (app (app " + MC_LT + " (var 0)) (var 1))))"
MC_GE = "(fn (nat) (fn (nat) (app (app " + MC_LE + " (var 0)) (var 1))))"


def app2(f, a, b):
    return "(app (app " + f + " " + a + ") " + b + ")"


BOOL_KINDS = {0, 8, 9, 10, 13, 14, 15, 16, 17, 18}


class ContractError(Exception):
    pass


def fail(msg):
    raise ContractError(msg)


def sha256(*parts):
    h = hashlib.sha256()
    for p in parts:
        h.update(p)
    return h.digest()


def u16(v):
    return struct.pack("<H", v)


def u32(v):
    return struct.pack("<I", v)


def u64(v):
    return struct.pack("<Q", v)


def read_u16(b, off):
    if off + 2 > len(b):
        fail("truncated u16")
    return struct.unpack_from("<H", b, off)[0]


def read_u32(b, off):
    if off + 4 > len(b):
        fail("truncated u32")
    return struct.unpack_from("<I", b, off)[0]


def read_u64(b, off):
    if off + 8 > len(b):
        fail("truncated u64")
    return struct.unpack_from("<Q", b, off)[0]


def le_bytes(n, width):
    return n.to_bytes(width, "little")


def decode_bigint(payload):
    if len(payload) < 8:
        fail("bigint payload shorter than 8 bytes")
    sign = payload[0]
    if payload[1:4] != b"\x00\x00\x00":
        fail("bigint reserved bytes are not zero")
    n = read_u32(payload, 4)
    mag = payload[8:]
    if n != len(mag):
        fail(f"bigint magnitude_n={n} but {len(mag)} bytes")
    if sign == 0:
        if n != 0:
            fail("bigint sign=0 with non-empty magnitude")
        return 0
    if sign not in (1, 2):
        fail(f"bigint sign={sign}")
    if n == 0:
        fail("bigint non-zero with empty magnitude")
    if mag[-1] == 0:
        fail("bigint magnitude has leading zero byte")
    if n > 64:
        fail("bigint magnitude too large")
    v = int.from_bytes(mag, "little")
    return -v if sign == 2 else v


def encode_bigint(v):
    if v == 0:
        return b"\x00\x00\x00\x00" + u32(0)
    sign = 1 if v > 0 else 2
    mag = abs(v).to_bytes((abs(v).bit_length() + 7) // 8, "little")
    return bytes([sign, 0, 0, 0]) + u32(len(mag)) + mag


# ─── container ─────────────────────────────────────────────────────────────
def parse_header(data):
    if len(data) < HEADER_SIZE:
        fail(f"file shorter than {HEADER_SIZE} bytes")
    magic = data[0:4]
    version = read_u32(data, 4)
    header_size = read_u32(data, 8)
    section_count = read_u32(data, 12)
    flags = read_u32(data, 16)
    reserved = read_u32(data, 20)
    file_size = read_u64(data, 24)
    directory_offset = read_u64(data, 32)
    directory_size = read_u64(data, 40)
    body_digest = data[48:80]
    if magic != MAGIC:
        fail(f"magic {magic!r} (expected {MAGIC!r})")
    if version != FORMAT_VERSION:
        fail(f"format_version 0x{version:08x} (expected 0x{FORMAT_VERSION:08x})")
    if header_size != HEADER_SIZE:
        fail(f"header_size {header_size} (expected {HEADER_SIZE})")
    if flags != 0:
        fail(f"header flags {flags} must be 0")
    if reserved != 0:
        fail(f"header reserved {reserved} must be 0")
    if file_size != len(data):
        fail(f"file_size {file_size} but file has {len(data)} bytes")
    if directory_offset != HEADER_SIZE:
        fail(f"directory_offset {directory_offset} (expected {HEADER_SIZE})")
    if directory_size != section_count * DIR_ENTRY:
        fail(f"directory_size {directory_size} != section_count*{DIR_ENTRY}")
    if directory_offset + directory_size > file_size:
        fail("directory runs past end of file")
    want = sha256(data[directory_offset:file_size])
    if body_digest != want:
        fail(f"body_digest mismatch (file {body_digest.hex()} want {want.hex()})")
    return {
        "version": version, "section_count": section_count,
        "file_size": file_size, "body_digest": body_digest,
    }


def parse_directory(data, header):
    count = header["section_count"]
    off = HEADER_SIZE
    entries = {}
    order = []
    for i in range(count):
        if off + DIR_ENTRY > len(data):
            fail("directory entry runs past end of file")
        tag = data[off:off + 4]
        flags = read_u32(data, off + 4)
        soff = read_u64(data, off + 8)
        size = read_u64(data, off + 16)
        record_count = read_u32(data, off + 24)
        reserved = read_u32(data, off + 28)
        off += DIR_ENTRY
        if tag in entries:
            fail(f"duplicate section {tag!r}")
        if flags & ~1:
            fail(f"section {tag!r} has unknown flag bits 0x{flags:x}")
        if reserved != 0:
            fail(f"section {tag!r} reserved must be 0")
        if soff % 8 != 0:
            fail(f"section {tag!r} offset {soff} not 8-aligned")
        if soff < HEADER_SIZE + header["section_count"] * DIR_ENTRY:
            fail(f"section {tag!r} overlaps header/directory")
        if soff + size > header["file_size"]:
            fail(f"section {tag!r} runs past end of file")
        entries[tag] = {"tag": tag, "flags": flags, "offset": soff, "size": size,
                        "record_count": record_count}
        order.append(tag)
    if order != sorted(order):
        fail("directory tags are not in ascending ASCII order")
    for tag in order:
        if tag in REQUIRED:
            if entries[tag]["flags"] & 1 == 0:
                fail(f"required section {tag!r} lacks REQUIRED flag")
        elif tag not in KNOWN:
            if entries[tag]["flags"] & 1:
                fail(f"unknown REQUIRED section {tag!r}")
    missing = REQUIRED - set(entries)
    if missing:
        fail(f"missing required section(s): {sorted(t.decode() for t in missing)}")
    # No overlap, increasing order, zero padding, exact end.
    ranges = []
    for tag in order:
        e = entries[tag]
        ranges.append((e["offset"], e["offset"] + e["size"], tag))
    for (a0, a1, at), (b0, b1, bt) in zip(ranges, ranges[1:]):
        if b0 < a1:
            fail(f"sections {at!r} and {bt!r} overlap")
    cursor = HEADER_SIZE + header["section_count"] * DIR_ENTRY
    for start, end, tag in ranges:
        if start < cursor:
            fail(f"section {tag!r} overlaps the previous region")
        if start > cursor:
            if any(b != 0 for b in data[cursor:start]):
                fail(f"non-zero padding before section {tag!r}")
        cursor = end
    if cursor > header["file_size"]:
        fail("sections run past end of file")
    if cursor < header["file_size"]:
        if any(b != 0 for b in data[cursor:header["file_size"]]):
            fail("non-zero trailing bytes after last section")
        fail("unexplained trailing bytes after last section")
    return entries


# ─── STRS ──────────────────────────────────────────────────────────────────
def parse_strs(payload, rc):
    out = []
    off = 0
    for _ in range(rc):
        if off + 4 > len(payload):
            fail("STRS truncated")
        n = read_u32(payload, off)
        off += 4
        if off + n > len(payload):
            fail("STRS string runs past end")
        raw = payload[off:off + n]
        off += n
        if b"\x00" in raw:
            fail("STRS string contains NUL")
        try:
            s = raw.decode("utf-8")
        except UnicodeDecodeError:
            fail(f"STRS string is not valid UTF-8: {raw!r}")
        if out and raw <= out[-1][0]:
            fail("STRS strings are not strictly ascending by UTF-8 bytes")
        out.append((raw, s))
    if off != len(payload):
        fail("STRS has trailing bytes")
    return [s for _, s in out]


# ─── META ──────────────────────────────────────────────────────────────────
def parse_meta(payload, rc):
    if rc != 1 or len(payload) != 256:
        fail(f"META must be one 256-byte record (rc={rc}, bytes={len(payload)})")
    d = payload

    def dig(off):
        return d[off:off + 32]

    meta = {
        "module_id": dig(0),
        "source_closure_digest": dig(32),
        "graph_manifest_digest": dig(64),
        "compiler_semantics_id": dig(96),
        "vc_generator_id": dig(128),
        "spec_encoder_id": dig(160),
        "target_manifest_digest": dig(192),
        "language_version": read_u32(d, 224),
        "hdfg_schema_version": read_u32(d, 228),
        "mctt_abi_version": read_u32(d, 232),
        "mctt_term_encoding_version": read_u32(d, 236),
        "module_name_idx": read_u32(d, 240),
        "flags": read_u32(d, 244),
        "reserved": read_u64(d, 248),
    }
    if meta["language_version"] != LANGUAGE_VERSION:
        fail(f"META language_version {meta['language_version']} (expected 6)")
    if meta["hdfg_schema_version"] == 0:
        fail("META hdfg_schema_version must be non-zero")
    if meta["mctt_abi_version"] != MCTT_ABI_VERSION:
        fail(f"META mctt_abi_version {meta['mctt_abi_version']} (expected {MCTT_ABI_VERSION})")
    if meta["mctt_term_encoding_version"] != MCTT_TERM_ENCODING_VERSION:
        fail("META mctt_term_encoding_version mismatch")
    if meta["flags"] != 0 or meta["reserved"] != 0:
        fail("META flags/reserved must be zero")
    return meta


# ─── TYPE ──────────────────────────────────────────────────────────────────
def parse_type_section(payload, rc):
    types = []
    off = 0
    for idx in range(rc):
        if off + 20 > len(payload):
            fail("TYPE record header truncated")
        rsize = read_u32(payload, off)
        tid = read_u32(payload, off + 4)
        kind = read_u16(payload, off + 8)
        flags = read_u16(payload, off + 10)
        cc = read_u32(payload, off + 12)
        plen = read_u32(payload, off + 16)
        if rsize != 20 + 4 * cc + plen:
            fail(f"TYPE[{idx}] record_size {rsize} != 20+4*{cc}+{plen}")
        if off + rsize > len(payload):
            fail(f"TYPE[{idx}] runs past section")
        if tid != idx:
            fail(f"TYPE[{idx}] type_id {tid} (expected zero-based index)")
        if kind not in TYPE_KINDS:
            fail(f"TYPE[{idx}] unknown kind {kind}")
        if flags != 0:
            fail(f"TYPE[{idx}] flags must be 0")
        children = []
        p = off + 20
        for _ in range(cc):
            c = read_u32(payload, p)
            p += 4
            if c >= idx:
                fail(f"TYPE[{idx}] child {c} is not < current index")
            children.append(c)
        body = payload[p:p + plen]
        # payload shape per kind
        expect = {0: (0, 0), 1: (0, 0), 2: (0, 0), 3: (0, 0), 4: (2, 0),
                  5: (cc, 0), 6: (cc, 4), 7: (1, 0), 8: (1, 0),
                  9: (1, 8), 10: (0, 8)}[kind]
        if kind in (0, 1, 2, 3):
            if cc != 0 or plen != 0:
                fail(f"TYPE[{idx}] kind {kind} must have no children/payload")
        elif kind == 4:
            if cc != 2 or plen != 0:
                fail(f"TYPE[{idx}] FUNCTION must have 2 children")
        elif kind == 5:
            if plen != 0:
                fail(f"TYPE[{idx}] TUPLE payload must be empty")
        elif kind == 6:
            if plen != 4:
                fail(f"TYPE[{idx}] ENUM payload must be 4 bytes")
        elif kind in (7, 8):
            if cc != 1 or plen != 0:
                fail(f"TYPE[{idx}] kind {kind} must have 1 child and no payload")
        elif kind == 9:
            if cc != 1 or plen != 8:
                fail(f"TYPE[{idx}] FIXED_ARRAY must have 1 child and 8-byte payload")
        elif kind == 10:
            if cc != 0 or plen != 8:
                fail(f"TYPE[{idx}] OPAQUE must have no child and 8-byte payload")
        types.append({"kind": kind, "children": children, "payload": body,
                      "p1": read_u32(body, 0) if plen >= 4 else 0,
                      "p2": read_u32(body, 4) if plen >= 8 else 0})
        off += rsize
    if off != len(payload):
        fail("TYPE section has trailing bytes")
    return types


# ─── TERM ──────────────────────────────────────────────────────────────────
def parse_term_section(payload, rc, type_count):
    terms = []
    off = 0
    for idx in range(rc):
        if off + 24 > len(payload):
            fail("TERM record header truncated")
        rsize = read_u32(payload, off)
        term_id = read_u32(payload, off + 4)
        kind = read_u16(payload, off + 8)
        flags = read_u16(payload, off + 10)
        tid = read_u32(payload, off + 12)
        cc = read_u32(payload, off + 16)
        plen = read_u32(payload, off + 20)
        if rsize != 24 + 4 * cc + plen:
            fail(f"TERM[{idx}] record_size {rsize} != 24+4*{cc}+{plen}")
        if off + rsize > len(payload):
            fail(f"TERM[{idx}] runs past section")
        if term_id != idx:
            fail(f"TERM[{idx}] term_id {term_id} (expected zero-based index)")
        if kind not in TERM_KINDS:
            fail(f"TERM[{idx}] unknown kind {kind}")
        if flags != 0:
            fail(f"TERM[{idx}] flags must be 0")
        if tid >= type_count:
            fail(f"TERM[{idx}] type_id {tid} out of range")
        children = []
        p = off + 24
        for _ in range(cc):
            c = read_u32(payload, p)
            p += 4
            if c >= idx:
                fail(f"TERM[{idx}] child {c} is not < current index")
            children.append(c)
        body = payload[p:p + plen]
        check_term_shape(idx, kind, children, body)
        terms.append({"kind": kind, "type": tid, "children": children,
                      "payload": body})
        off += rsize
    if off != len(payload):
        fail("TERM section has trailing bytes")
    return terms


def check_term_shape(idx, kind, children, body):
    def need_cc(n):
        if len(children) != n:
            fail(f"TERM[{idx}] kind {kind} needs {n} children (got {len(children)})")

    def need_plen(n):
        if len(body) != n:
            fail(f"TERM[{idx}] kind {kind} payload must be {n} bytes")

    if kind == 0:
        need_cc(0)
        need_plen(1)
        if body[0] not in (0, 1):
            fail(f"TERM[{idx}] BOOL_CONST must be 0/1")
    elif kind == 1:
        need_cc(0)
        decode_bigint(body)
    elif kind == 2:
        need_cc(0)
        if len(body) < 4:
            fail("NAT_CONST payload truncated")
        n = read_u32(body, 0)
        mag = body[4:]
        if n != len(mag):
            fail("NAT_CONST magnitude_n mismatch")
        if n == 0:
            fail("NAT_CONST zero must use magnitude_n=0")
        if mag[-1] == 0:
            fail("NAT_CONST magnitude leading zero")
    elif kind == 3:
        need_cc(0)
        need_plen(4)
    elif kind == 4:
        need_cc(0)
        need_plen(4)
    elif kind == 5:
        need_cc(0)
        need_plen(52)
    elif kind == 6:
        need_cc(0)
        need_plen(4)
    elif kind == 7:
        need_cc(1)
        need_plen(0)
    elif kind == 8:
        need_cc(1)
        need_plen(0)
    elif kind in (9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 26):
        need_cc(2)
        need_plen(0)
    elif kind == 24:
        need_cc(1)
        need_plen(0)
    elif kind == 25:
        need_cc(3)
        need_plen(0)
    elif kind in (27, 28, 29):
        need_cc(1)
        need_plen(4)
    elif kind == 30:
        need_cc(2)
        need_plen(4)
    elif kind == 31:
        need_plen(0)
    elif kind == 32:
        need_cc(1)
        need_plen(4)
    elif kind == 33:
        need_plen(8)
    elif kind == 34:
        need_cc(1)
        need_plen(4)
    elif kind == 35:
        need_cc(2)
        need_plen(0)
    elif kind == 36:
        need_cc(1)
        need_plen(0)
    elif kind == 37:
        need_cc(2)
        need_plen(0)
    elif kind == 38:
        need_cc(3)
        need_plen(0)
    elif kind == 39:
        need_plen(4)
    elif kind == 40:
        need_cc(0)
        need_plen(8)
    else:
        fail(f"TERM[{idx}] unhandled kind {kind}")


# ─── CTXT / PROV / SYMB / TRST / DEPS / OBLG / CERT ────────────────────────
def parse_ctxt(payload, rc, type_count, symb_count, strs_count):
    out = []
    off = 0
    for idx in range(rc):
        if off + 16 > len(payload):
            fail("CTXT record truncated")
        rsize = read_u32(payload, off)
        cid = read_u32(payload, off + 4)
        bc = read_u32(payload, off + 8)
        flags = read_u32(payload, off + 12)
        if rsize != 16 + 16 * bc:
            fail(f"CTXT[{idx}] record_size {rsize} != 16+16*{bc}")
        if off + rsize > len(payload):
            fail(f"CTXT[{idx}] runs past section")
        if cid != idx:
            fail(f"CTXT[{idx}] context_id {cid} (expected index)")
        if flags != 0:
            fail(f"CTXT[{idx}] flags must be 0")
        binders = []
        p = off + 16
        for _ in range(bc):
            si = read_u32(payload, p)
            ti = read_u32(payload, p + 4)
            ni = read_u32(payload, p + 8)
            fl = read_u32(payload, p + 12)
            p += 16
            if ti >= type_count:
                fail(f"CTXT[{idx}] binder type_id {ti} out of range")
            if si != 0xFFFFFFFF and si >= symb_count:
                fail(f"CTXT[{idx}] binder symbol_idx {si} out of range")
            if ni != 0xFFFFFFFF and ni >= strs_count:
                fail(f"CTXT[{idx}] binder name_idx {ni} out of range")
            if fl != 0:
                fail(f"CTXT[{idx}] binder flags must be 0")
            binders.append({"symbol": si, "type": ti, "name": ni, "flags": fl})
        out.append({"binders": binders})
        off += rsize
    if off != len(payload):
        fail("CTXT section has trailing bytes")
    return out


def parse_symb(payload, rc, type_count, prov_count, strs_count):
    out = []
    off = 0
    for idx in range(rc):
        if off + 88 > len(payload):
            fail("SYMB record truncated")
        rsize = read_u32(payload, off)
        sid = payload[off + 4:off + 36]
        mid = payload[off + 36:off + 68]
        kind = read_u16(payload, off + 68)
        flags = read_u16(payload, off + 70)
        ni = read_u32(payload, off + 72)
        ti = read_u32(payload, off + 76)
        pi = read_u32(payload, off + 80)
        reserved = read_u32(payload, off + 84)
        if rsize != 88:
            fail(f"SYMB[{idx}] record_size {rsize} != 88")
        if kind not in SYMBOL_KINDS:
            fail(f"SYMB[{idx}] kind {kind}")
        if flags != 0 or reserved != 0:
            fail(f"SYMB[{idx}] flags/reserved must be 0")
        if ni >= strs_count:
            fail(f"SYMB[{idx}] name_idx {ni} out of range")
        if ti != 0xFFFFFFFF and ti >= type_count:
            fail(f"SYMB[{idx}] type_id {ti} out of range")
        if pi >= prov_count:
            fail(f"SYMB[{idx}] provenance_id {pi} out of range")
        out.append({"symbol_id": sid, "module_id": mid, "kind": kind,
                    "name_idx": ni, "type_id": ti, "provenance_id": pi})
        off += 88
    if off != len(payload):
        fail("SYMB section has trailing bytes")
    return out


def parse_prov(payload, rc, strs_count, symb_count, check_sym=1):
    out = []
    off = 0
    for idx in range(rc):
        if off + 140 > len(payload):
            fail("PROV record truncated")
        rsize = read_u32(payload, off)
        pid = read_u32(payload, off + 4)
        ok = read_u16(payload, off + 8)
        sk = read_u16(payload, off + 10)
        spi = read_u32(payload, off + 12)
        gni = read_u32(payload, off + 16)
        sdig = payload[off + 20:off + 52]
        sstart = read_u64(payload, off + 52)
        send = read_u64(payload, off + 60)
        sl = read_u32(payload, off + 68)
        sc = read_u32(payload, off + 72)
        el = read_u32(payload, off + 76)
        ec = read_u32(payload, off + 80)
        gdig = payload[off + 84:off + 116]
        fsi = read_u32(payload, off + 116)
        rli = read_u64(payload, off + 120)
        nli = read_u64(payload, off + 128)
        pc = read_u32(payload, off + 136)
        if rsize != 140 + 4 * pc:
            fail(f"PROV[{idx}] record_size {rsize} != 140+4*{pc}")
        if off + rsize > len(payload):
            fail(f"PROV[{idx}] runs past section")
        if pid != idx:
            fail(f"PROV[{idx}] provenance_id {pid} (expected index)")
        if ok not in ORIGIN_KINDS:
            fail(f"PROV[{idx}] origin_kind {ok}")
        if sk not in SCOPE_KINDS:
            fail(f"PROV[{idx}] scope_kind {sk}")
        if spi != 0xFFFFFFFF and spi >= strs_count:
            fail(f"PROV[{idx}] source_path_idx out of range")
        if gni != 0xFFFFFFFF and gni >= strs_count:
            fail(f"PROV[{idx}] generator_name_idx out of range")
        if check_sym and fsi != 0xFFFFFFFF and fsi >= symb_count:
            fail(f"PROV[{idx}] function_symbol_idx out of range")
        parents = []
        p = off + 140
        for _ in range(pc):
            v = read_u32(payload, p)
            p += 4
            if v >= idx:
                fail(f"PROV[{idx}] parent {v} is not < current index")
            parents.append(v)
        out.append({"origin": ok, "scope": sk, "source_path_idx": spi,
                    "generator_name_idx": gni, "source_digest": sdig,
                    "source_start": sstart, "source_end": send,
                    "start_line": sl, "start_col": sc, "end_line": el, "end_col": ec,
                    "graph_digest": gdig, "function_symbol_idx": fsi,
                    "region_local_id": rli, "node_local_id": nli,
                    "parents": parents})
        off += rsize
    if off != len(payload):
        fail("PROV section has trailing bytes")
    return out


def parse_trst(payload, rc, term_count, prov_count, strs_count):
    out = []
    off = 0
    for idx in range(rc):
        if off + 72 > len(payload):
            fail("TRST record truncated")
        rsize = read_u32(payload, off)
        tid = payload[off + 4:off + 36]
        kind = read_u16(payload, off + 36)
        flags = read_u16(payload, off + 38)
        pterm = read_u32(payload, off + 40)
        pid = read_u32(payload, off + 44)
        an = read_u32(payload, off + 48)
        av = read_u32(payload, off + 52)
        ra = read_u32(payload, off + 56)
        pol = read_u32(payload, off + 60)
        sk = read_u16(payload, off + 64)
        reserved = payload[off + 66:off + 72]
        if rsize != 72:
            fail(f"TRST[{idx}] record_size {rsize} != 72")
        if kind not in TRUST_KINDS:
            fail(f"TRST[{idx}] kind {kind}")
        if flags != 0 or any(b != 0 for b in reserved):
            fail(f"TRST[{idx}] flags/reserved must be 0")
        if pterm >= term_count:
            fail(f"TRST[{idx}] proposition_term_id out of range")
        if pid >= prov_count:
            fail(f"TRST[{idx}] provenance_id out of range")
        for name, v in (("authority_name_idx", an), ("authority_version_idx", av),
                        ("rationale_idx", ra), ("policy_id_idx", pol)):
            if v >= strs_count:
                fail(f"TRST[{idx}] {name} out of range")
        if sk not in SCOPE_KINDS:
            fail(f"TRST[{idx}] scope_kind {sk}")
        out.append({"trust_id": tid, "kind": kind, "proposition": pterm,
                    "provenance": pid, "authority_name": an,
                    "authority_version": av, "rationale": ra,
                    "policy": pol, "scope": sk})
        off += 72
    if off != len(payload):
        fail("TRST section has trailing bytes")
    return out


def parse_deps(payload, rc, oblg_count, trst_count):
    out = []
    off = 0
    for idx in range(rc):
        if off + 20 > len(payload):
            fail("DEPS record truncated")
        rsize = read_u32(payload, off)
        src = read_u32(payload, off + 4)
        tk = payload[off + 8]
        ek = payload[off + 9]
        flags = read_u16(payload, off + 10)
        ti = read_u32(payload, off + 12)
        reserved = read_u32(payload, off + 16)
        if rsize != 20:
            fail(f"DEPS[{idx}] record_size {rsize} != 20")
        if src >= oblg_count:
            fail(f"DEPS[{idx}] source_obligation_index out of range")
        if tk not in (0, 1):
            fail(f"DEPS[{idx}] target_kind {tk}")
        if ek not in EDGE_KINDS:
            fail(f"DEPS[{idx}] edge_kind {ek}")
        if flags != 0 or reserved != 0:
            fail(f"DEPS[{idx}] flags/reserved must be 0")
        if tk == 0 and ti >= oblg_count:
            fail(f"DEPS[{idx}] OBLG target_index out of range")
        if tk == 1 and ti >= trst_count:
            fail(f"DEPS[{idx}] TRST target_index out of range")
        out.append({"source": src, "target_kind": tk, "edge_kind": ek,
                    "target": ti})
        off += 20
    if off != len(payload):
        fail("DEPS section has trailing bytes")
    keys = [(d["source"], d["target_kind"], d["target"], d["edge_kind"]) for d in out]
    if keys != sorted(keys):
        fail("DEPS is not sorted by (source,target_kind,target_index,edge_kind)")
    return out


def parse_oblg(payload, rc, term_count, ctxt_count, prov_count, deps_count):
    out = []
    if len(payload) != rc * 112:
        fail(f"OBLG size {len(payload)} != record_count*112")
    for idx in range(rc):
        off = idx * 112
        rsize = read_u32(payload, off)
        oid = payload[off + 4:off + 36]
        kind = read_u16(payload, off + 36)
        result = payload[off + 38]
        comp = payload[off + 39]
        enc = payload[off + 40]
        enf = payload[off + 41]
        flags = read_u16(payload, off + 42)
        pterm = read_u32(payload, off + 44)
        ctxt = read_u32(payload, off + 48)
        prov = read_u32(payload, off + 52)
        dstart = read_u32(payload, off + 56)
        dcount = read_u32(payload, off + 60)
        ev = read_u32(payload, off + 64)
        tdig = payload[off + 68:off + 100]
        reserved = payload[off + 100:off + 112]
        if rsize != 112:
            fail(f"OBLG[{idx}] record_size {rsize} != 112")
        if kind not in OBLG_KINDS:
            fail(f"OBLG[{idx}] kind {kind}")
        if result not in RESULTS:
            fail(f"OBLG[{idx}] result {result}")
        if comp not in COMPUTABILITY:
            fail(f"OBLG[{idx}] computability {comp}")
        if enc not in ENCODINGS:
            fail(f"OBLG[{idx}] encoding {enc}")
        if enf not in ENFORCEMENT:
            fail(f"OBLG[{idx}] enforcement {enf}")
        if flags != 0 or any(b != 0 for b in reserved):
            fail(f"OBLG[{idx}] flags/reserved must be 0")
        if pterm >= term_count:
            fail(f"OBLG[{idx}] proposition_term_id out of range")
        if ctxt >= ctxt_count:
            fail(f"OBLG[{idx}] context_id out of range")
        if prov >= prov_count:
            fail(f"OBLG[{idx}] provenance_id out of range")
        if dstart + dcount > deps_count:
            fail(f"OBLG[{idx}] dependency range out of range")
        out.append({"obligation_id": oid, "kind": kind, "result": result,
                    "computability": comp, "encoding": enc, "enforcement": enf,
                    "proposition": pterm, "context": ctxt, "provenance": prov,
                    "dep_start": dstart, "dep_count": dcount, "evidence": ev,
                    "target_descriptor_digest": tdig})
    return out


def parse_cert(payload, rc, oblg_count):
    out = []
    off = 0
    for idx in range(rc):
        if off + 252 > len(payload):
            fail("CERT record header truncated")
        rsize = read_u32(payload, off)
        eid = payload[off + 4:off + 36]
        oi = read_u32(payload, off + 36)
        kind = read_u16(payload, off + 40)
        flags = read_u16(payload, off + 42)
        abi = read_u32(payload, off + 44)
        tenc = read_u32(payload, off + 48)
        kbid = payload[off + 52:off + 84]
        trid = payload[off + 84:off + 116]
        pdig = payload[off + 116:off + 148]
        cdig = payload[off + 148:off + 180]
        adig = payload[off + 180:off + 212]
        prdig = payload[off + 212:off + 244]
        ptlen = read_u64(payload, off + 244)
        if rsize != 252 + ptlen:
            fail(f"CERT[{idx}] record_size {rsize} != 252+{ptlen}")
        if off + rsize > len(payload):
            fail(f"CERT[{idx}] runs past section")
        if kind not in (0, 1):
            fail(f"CERT[{idx}] kind {kind}")
        if flags != 0:
            fail(f"CERT[{idx}] flags must be 0")
        if oi >= oblg_count:
            fail(f"CERT[{idx}] obligation_index out of range")
        if abi != MCTT_ABI_VERSION:
            fail(f"CERT[{idx}] kernel_abi_version {abi}")
        if tenc != MCTT_TERM_ENCODING_VERSION:
            fail(f"CERT[{idx}] term_encoding_version {tenc}")
        proof = payload[off + 252:off + rsize]
        if sha256(proof) != prdig:
            fail(f"CERT[{idx}] proof_digest mismatch")
        # proof term must be fully consumed by the wire parser
        node, consumed = wire_parse(proof, 0, 0)
        if consumed != len(proof):
            fail(f"CERT[{idx}] proof_term has trailing bytes")
        out.append({"evidence_id": eid, "obligation": oi, "kind": kind,
                    "kernel_build_id": kbid, "translator_id": trid,
                    "proposition_digest": pdig, "context_digest": cdig,
                    "assumptions_digest": adig, "proof_digest": prdig,
                    "proof": proof, "wire": node})
        off += rsize
    if off != len(payload):
        fail("CERT section has trailing bytes")
    return out


def parse_diag(payload, rc, oblg_count, strs_count, cert_count):
    out = []
    off = 0
    for idx in range(rc):
        if off + 28 > len(payload):
            fail("DIAG record truncated")
        rsize = read_u32(payload, off)
        oi = read_u32(payload, off + 4)
        stage = read_u16(payload, off + 8)
        sev = read_u16(payload, off + 10)
        code = read_u32(payload, off + 12)
        msg = read_u32(payload, off + 16)
        rel = read_u32(payload, off + 20)
        plen = read_u32(payload, off + 24)
        if rsize != 28 + plen:
            fail(f"DIAG[{idx}] record_size {rsize} != 28+{plen}")
        if off + rsize > len(payload):
            fail(f"DIAG[{idx}] runs past section")
        if oi >= oblg_count:
            fail(f"DIAG[{idx}] obligation_index out of range")
        if stage not in DIAG_STAGES:
            fail(f"DIAG[{idx}] stage {stage}")
        if sev not in DIAG_SEVERITY:
            fail(f"DIAG[{idx}] severity {sev}")
        if code >= strs_count or msg >= strs_count:
            fail(f"DIAG[{idx}] string index out of range")
        if rel != 0xFFFFFFFF and rel >= cert_count:
            fail(f"DIAG[{idx}] related_evidence_index out of range")
        out.append({"obligation": oi, "stage": stage, "severity": sev,
                    "code": code, "message": msg, "related": rel,
                    "payload": payload[off + 28:off + rsize]})
        off += rsize
    if off != len(payload):
        fail("DIAG section has trailing bytes")
    return out


# ─── McTT wire / translation ───────────────────────────────────────────────
WIRE_TAGS = {0: "typ", 1: "nat", 2: "zero", 3: "succ", 4: "natrec",
             5: "pi", 6: "fn", 7: "app", 8: "var", 9: "sub"}


def wire_parse(data, pos, depth):
    if depth > 10000:
        fail("McTT proof term nesting too deep")
    if pos >= len(data):
        fail("McTT proof term truncated")
    tag = data[pos]
    pos += 1
    if tag not in WIRE_TAGS:
        fail(f"McTT proof term unknown tag {tag}")
    if tag == 1:
        return ("atom", "(nat)"), pos
    if tag == 2:
        return ("atom", "(zero)"), pos
    if tag == 0 or tag == 8:
        if pos + 4 > len(data):
            fail("McTT proof term truncated u32")
        v = read_u32(data, pos)
        return ("atom", f"({WIRE_TAGS[tag]} {v})"), pos + 4
    if tag == 3:
        child, pos = wire_parse(data, pos, depth + 1)
        return ("app", WIRE_TAGS[tag], [child]), pos
    if tag in (4,):
        kids = []
        for _ in range(4):
            k, pos = wire_parse(data, pos, depth + 1)
            kids.append(k)
        return ("app", "natrec", kids), pos
    if tag in (5, 6, 7):
        a, pos = wire_parse(data, pos, depth + 1)
        b, pos = wire_parse(data, pos, depth + 1)
        return ("app", WIRE_TAGS[tag], [a, b]), pos
    if tag == 9:
        e, pos = wire_parse(data, pos, depth + 1)
        s, pos = wire_parse_sub(data, pos, depth + 1)
        return ("app", "sub", [e, s]), pos
    fail(f"McTT proof term tag {tag} unhandled")


def wire_parse_sub(data, pos, depth):
    if depth > 10000:
        fail("McTT substitution nesting too deep")
    if pos >= len(data):
        fail("McTT substitution truncated")
    tag = data[pos]
    pos += 1
    if tag == 0:
        return ("atom", "(id)"), pos
    if tag == 1:
        return ("atom", "(weaken)"), pos
    if tag == 2:
        a, pos = wire_parse_sub(data, pos, depth + 1)
        b, pos = wire_parse_sub(data, pos, depth + 1)
        return ("app", "compose", [a, b]), pos
    if tag == 3:
        s, pos = wire_parse_sub(data, pos, depth + 1)
        e, pos = wire_parse(data, pos, depth + 1)
        return ("app", "extend", [s, e]), pos
    fail(f"McTT substitution unknown tag {tag}")


def render_wire(node):
    if node[0] == "atom":
        return node[1]
    _, op, kids = node
    return "(" + op + " " + " ".join(render_wire(k) for k in kids) + ")"


def canon_type(tid, types, strs):
    t = types[tid]
    k = t["kind"]
    ch = t["children"]
    if k == 0:
        return "bool"
    if k == 1:
        return "int"
    if k == 2:
        return "nat"
    if k == 3:
        return "unit"
    if k == 4:
        return "fn(" + canon_type(ch[0], types, strs) + "->" + canon_type(ch[1], types, strs) + ")"
    if k == 5:
        return "tuple(" + ",".join(canon_type(c, types, strs) for c in ch) + ")"
    if k == 6:
        return "enum(" + str(t["p1"]) + ";" + ",".join(canon_type(c, types, strs) for c in ch) + ")"
    if k == 7:
        return "optional(" + canon_type(ch[0], types, strs) + ")"
    if k == 8:
        return "seq(" + canon_type(ch[0], types, strs) + ")"
    if k == 9:
        return "array(" + canon_type(ch[0], types, strs) + ";" + str(read_u64(t["payload"], 0)) + ")"
    if k == 10:
        reason = strs[t["p2"]] if t["p2"] < len(strs) else "?"
        return "opaque(" + str(t["p1"]) + ";" + reason + ")"
    fail(f"unknown TYPE kind {k}")


def canon_term(tid, terms, types, strs):
    t = terms[tid]
    k = t["kind"]
    ch = t["children"]
    ty = canon_type(t["type"], types, strs)
    if k == 0:
        return "b:" + str(t["payload"][0]) + ":" + ty
    if k == 1:
        return "i:" + str(decode_bigint(t["payload"])) + ":" + ty
    if k == 2:
        n = read_u32(t["payload"], 0)
        return "n:" + t["payload"][4:].hex() + ":" + ty
    if k == 3:
        return "#" + str(read_u32(t["payload"], 0)) + ":" + ty
    if k == 4:
        return "s" + str(read_u32(t["payload"], 0)) + ":" + ty
    if k == 5:
        return "g:" + t["payload"].hex() + ":" + ty
    if k == 6:
        return "r" + str(read_u32(t["payload"], 0)) + ":" + ty
    if k in (27, 28, 29, 30):
        extra = "p" + str(read_u32(t["payload"], 0)) if len(t["payload"]) == 4 else ""
        return f"op{k}:{ty}:{extra}(" + ",".join(canon_term(c, terms, types, strs) for c in ch) + ")"
    if k == 32 or k == 34 or k == 39:
        extra = "p" + str(read_u32(t["payload"], 0)) if len(t["payload"]) == 4 else ""
        return f"op{k}:{ty}:{extra}(" + ",".join(canon_term(c, terms, types, strs) for c in ch) + ")"
    if k == 33:
        extra = "p" + t["payload"].hex()
        return f"op{k}:{ty}:{extra}(" + ",".join(canon_term(c, terms, types, strs) for c in ch) + ")"
    if k == 40:
        return "opaque:" + ty + ":" + t["payload"].hex()
    return f"op{k}:{ty}(" + ",".join(canon_term(c, terms, types, strs) for c in ch) + ")"


def canon_ctx(ctx, types, strs):
    return "ctx(" + ",".join(canon_type(b["type"], types, strs) for b in ctx["binders"]) + ")"


def numeral(n):
    s = "(zero)"
    for _ in range(n):
        s = "(succ " + s + ")"
    return s


def nat_term(tid, terms, types, strs, depth=0):
    if depth > 2000:
        fail("proposition translation too deep")
    t = terms[tid]
    k = t["kind"]
    ch = t["children"]
    if k in BOOL_KINDS:
        return bool_term(tid, terms, types, strs, depth + 1)
    if k == 1:
        v = decode_bigint(t["payload"])
        if v < 0:
            fail("negative INT cannot translate to Nat")
        if v > 4096:
            fail("INT too large for Nat translation")
        return numeral(v)
    if k == 2:
        if len(t["payload"]) - 4 > 2:
            fail("NAT_CONST too large for Nat translation")
        v = int.from_bytes(t["payload"][4:], "little")
        return numeral(v)
    if k == 19:  # ADD
        return app2(MC_PLUS, nat_term(ch[0], terms, types, strs, depth + 1),
                    nat_term(ch[1], terms, types, strs, depth + 1))
    if k == 21:  # MUL
        return app2(MC_MULT, nat_term(ch[0], terms, types, strs, depth + 1),
                    nat_term(ch[1], terms, types, strs, depth + 1))
    fail(f"term kind {k} is not in the v1 Nat translation subset")


def bool_term(tid, terms, types, strs, depth=0):
    """Translate a closed bool proposition to a Nat 0/1 McTT term."""
    if depth > 2000:
        fail("boolean translation too deep")
    t = terms[tid]
    k = t["kind"]
    ch = t["children"]
    if k == 0:
        return "(succ (zero))" if t["payload"][0] != 0 else "(zero)"
    if k == 8:  # NOT
        return "(app " + MC_ISZERO + " " + bool_term(ch[0], terms, types, strs, depth + 1) + ")"
    if k == 9:  # AND
        return app2(MC_AND, bool_term(ch[0], terms, types, strs, depth + 1),
                    bool_term(ch[1], terms, types, strs, depth + 1))
    if k == 10:  # OR
        return app2(MC_OR, bool_term(ch[0], terms, types, strs, depth + 1),
                    bool_term(ch[1], terms, types, strs, depth + 1))
    comb = {13: MC_EQ, 14: MC_NE, 15: MC_LT, 16: MC_LE, 17: MC_GT, 18: MC_GE}.get(k)
    if comb:
        return app2(comb, nat_term(ch[0], terms, types, strs, depth + 1),
                    nat_term(ch[1], terms, types, strs, depth + 1))
    fail(f"term kind {k} is not in the v1 bool translation subset")


def prop_type(tid, terms, types, strs, depth=0):
    # All v1 propositions are encoded as EqNat (bool-term) 1.
    bt = bool_term(tid, terms, types, strs, depth)
    return "(app (app " + MC_EQNAT + " " + bt + ") (succ (zero)))"


# ─── identities ────────────────────────────────────────────────────────────
def defdigest(prefix, *parts):
    return sha256(prefix.encode("utf-8"), *parts)


def recompute_module_id(meta, strs):
    name = strs[meta["module_name_idx"]].encode("utf-8")
    package = defdigest("CORE-ADHOC-PACKAGE-1", name)
    path = name
    return defdigest("CORE-MODULE-1", package, u32(len(path)), path)


def recompute_symbol_id(sym, meta, module_id, types, strs):
    name = strs[sym["name_idx"]].encode("utf-8")
    if sym["type_id"] == 0xFFFFFFFF:
        sig = b""
    else:
        sig = canon_type(sym["type_id"], types, strs).encode("utf-8")
    decl = b"fn:" + name + b"|" + sig
    return defdigest("CORE-SYMBOL-1", module_id, decl)


def graph_digest_of(prov):
    # The graph identity text is not stored; the validator binds the digest it
    # was given. HDFG re-derivation is a verifier-side step (recompile sources).
    return prov["graph_digest"]


def assumptions_for(idx, obligs, deps, certs, trsts, terms, types, strs):
    ids = []
    for d in deps:
        if d["source"] != idx:
            continue
        if d["edge_kind"] in (1, 2):
            if d["target_kind"] == 0:
                ids.append(obligs[d["target"]]["obligation_id"])
            else:
                ids.append(trsts[d["target"]]["trust_id"])
    ids.sort()
    return ids


def recompute_obligation_id(idx, meta, module_id, oblig, prov, ctxt, prop_digest,
                            ctx_digest, assumption_ids):
    h = hashlib.sha256()
    h.update(b"CORE-CSR-VC-1")
    h.update(module_id)
    h.update(graph_digest_of(prov))
    h.update(u16(oblig["kind"]))
    h.update(prop_digest)
    h.update(ctx_digest)
    h.update(u32(len(assumption_ids)))
    for a in assumption_ids:
        h.update(a)
    h.update(u32(0))  # sorted_proof_dependency_ids count (v1: none)
    h.update(b"\x00" * 32)  # target_descriptor_digest
    h.update(meta["vc_generator_id"])
    return h.digest()


# ─── model parse/validate ──────────────────────────────────────────────────
def parse(data):
    header = parse_header(data)
    entries = parse_directory(data, header)
    payload = {tag: data[e["offset"]:e["offset"] + e["size"]]
               for tag, e in entries.items()}
    counts = {tag: e["record_count"] for tag, e in entries.items()}
    strs = parse_strs(payload[b"STRS"], counts[b"STRS"])
    meta = parse_meta(payload[b"META"], counts[b"META"])
    if meta["module_name_idx"] >= len(strs):
        fail("META module_name_idx out of range")
    types = parse_type_section(payload[b"TYPE"], counts[b"TYPE"])
    terms = parse_term_section(payload[b"TERM"], counts[b"TERM"], len(types))
    provs = parse_prov(payload[b"PROV"], counts[b"PROV"], len(strs), -1, 0)
    symbs = parse_symb(payload[b"SYMB"], counts[b"SYMB"], len(types), len(provs), len(strs))
    provs = parse_prov(payload[b"PROV"], counts[b"PROV"], len(strs), len(symbs))
    ctxts = parse_ctxt(payload[b"CTXT"], counts[b"CTXT"], len(types), len(symbs), len(strs))
    trsts = parse_trst(payload[b"TRST"], counts[b"TRST"], len(terms), len(provs), len(strs))
    obligs = parse_oblg(payload[b"OBLG"], counts[b"OBLG"], len(terms), len(ctxts),
                        len(provs), counts[b"DEPS"])
    deps = parse_deps(payload[b"DEPS"], counts[b"DEPS"], len(obligs), len(trsts))
    certs = parse_cert(payload[b"CERT"], counts[b"CERT"], len(obligs))
    diags = []
    if b"DIAG" in entries:
        diags = parse_diag(payload[b"DIAG"], counts[b"DIAG"], len(obligs),
                           len(strs), len(certs))
    model = {"header": header, "entries": entries, "strs": strs, "meta": meta,
             "types": types, "terms": terms, "provs": provs, "symbs": symbs,
             "ctxts": ctxts, "trsts": trsts, "obligs": obligs, "deps": deps,
             "certs": certs, "diags": diags}
    validate_model(model)
    return model


def validate_model(m):
    meta = m["meta"]
    strs = m["strs"]
    module_id = recompute_module_id(meta, strs)
    if module_id != meta["module_id"]:
        fail(f"META module_id mismatch (stored {meta['module_id'].hex()} want {module_id.hex()})")
    for i, sym in enumerate(m["symbs"]):
        if sym["module_id"] != module_id:
            fail(f"SYMB[{i}] module_id does not match META")
        want = recompute_symbol_id(sym, meta, module_id, m["types"], strs)
        if want != sym["symbol_id"]:
            fail(f"SYMB[{i}] symbol_id mismatch")
    # DEPS ranges + acyclicity
    groups = {}
    for di, d in enumerate(m["deps"]):
        groups.setdefault(d["source"], []).append(di)
    cursor = 0
    for i, o in enumerate(m["obligs"]):
        g = groups.get(i, [])
        if o["dep_start"] != cursor:
            fail(f"OBLG[{i}] dependency_start {o['dep_start']} != {cursor}")
        if o["dep_count"] != len(g):
            fail(f"OBLG[{i}] dependency_count {o['dep_count']} != {len(g)}")
        if g and g != list(range(cursor, cursor + len(g))):
            fail(f"OBLG[{i}] dependency edges are not contiguous")
        cursor += len(g)
    if cursor != len(m["deps"]):
        fail("DEPS edges are not fully covered by OBLG dependency ranges")
    # acyclic proof deps among OBLG targets
    adj = {i: [] for i in range(len(m["obligs"]))}
    for d in m["deps"]:
        if d["target_kind"] == 0:
            adj[d["source"]].append(d["target"])
    color = {i: 0 for i in range(len(m["obligs"]))}

    def dfs(u):
        color[u] = 1
        for v in adj[u]:
            if color[v] == 1:
                fail("proof dependency graph has a cycle")
            if color[v] == 0:
                dfs(v)
        color[u] = 2
    for i in range(len(m["obligs"])):
        if color[i] == 0:
            dfs(i)
    # evidence binding
    referenced = {}
    for ci, c in enumerate(m["certs"]):
        oi = c["obligation"]
        if oi in referenced:
            fail(f"OBLG[{oi}] is referenced by multiple CERT records")
        referenced[oi] = ci
    for i, o in enumerate(m["obligs"]):
        res = o["result"]
        enc = o["encoding"]
        if res == 3 and enc != 1:
            fail(f"OBLG[{i}] unsupported result requires encoding=1")
        if enc == 1 and res != 3:
            fail(f"OBLG[{i}] encoding=1 requires result=unsupported")
        if res in (1, 2):
            if o["evidence"] == 0xFFFFFFFF:
                fail(f"OBLG[{i}] result={RESULTS[res]} has no evidence")
            if referenced.get(i) != o["evidence"]:
                fail(f"OBLG[{i}] evidence_index is not a CERT for this VC")
            c = m["certs"][o["evidence"]]
            if res == 1 and c["kind"] != 0:
                fail(f"OBLG[{i}] proved requires proof certificate")
            if res == 2 and c["kind"] != 1:
                fail(f"OBLG[{i}] failed requires counterexample certificate")
        else:
            if o["evidence"] != 0xFFFFFFFF:
                fail(f"OBLG[{i}] unproven/unsupported must not reference evidence")
        if o["enforcement"] == 1 and res not in (1, 2):
            fail(f"OBLG[{i}] required VC is {RESULTS[res]} (fail-closed)")
    for ci, c in enumerate(m["certs"]):
        if c["obligation"] not in referenced or referenced[c["obligation"]] != ci:
            fail(f"CERT[{ci}] is an orphan")
    # identities: per obligation
    for i, o in enumerate(m["obligs"]):
        prop_digest = defdigest("CORE-CSR-PROP-1",
                                canon_term(o["proposition"], m["terms"], m["types"], strs).encode("utf-8"))
        ctx_digest = defdigest("CORE-CSR-CTX-1",
                               canon_ctx(m["ctxts"][o["context"]], m["types"], strs).encode("utf-8"))
        ass = assumptions_for(i, m["obligs"], m["deps"], m["certs"], m["trsts"],
                              m["terms"], m["types"], strs)
        adig = sha256(b"CORE-CSR-ASSUME-1", u32(len(ass)), *ass)
        want = recompute_obligation_id(i, meta, module_id, o, m["provs"][o["provenance"]],
                                       m["ctxts"][o["context"]], prop_digest, ctx_digest, ass)
        if want != o["obligation_id"]:
            fail(f"OBLG[{i}] obligation_id mismatch")
        if o["evidence"] != 0xFFFFFFFF:
            c = m["certs"][o["evidence"]]
            if c["proposition_digest"] != prop_digest:
                fail(f"CERT evidence {o['evidence']} proposition_digest mismatch")
            if c["context_digest"] != ctx_digest:
                fail(f"CERT evidence {o['evidence']} context_digest mismatch")
            if c["assumptions_digest"] != adig:
                fail(f"CERT evidence {o['evidence']} assumptions_digest mismatch")
            if c["translator_id"] != meta["spec_encoder_id"]:
                fail(f"CERT evidence {o['evidence']} translator_id != META.spec_encoder_id")
            if c["kernel_build_id"] == b"\x00" * 32:
                fail(f"CERT evidence {o['evidence']} requires a kernel build id")
            want_eid = sha256(b"CORE-CSR-EVIDENCE-1", o["obligation_id"],
                              u16(c["kind"]), c["kernel_build_id"], c["translator_id"],
                              c["proof_digest"])
            if want_eid != c["evidence_id"]:
                fail(f"CERT evidence {o['evidence']} evidence_id mismatch")
    # TRST identities
    for ti, t in enumerate(m["trsts"]):
        prop_digest = defdigest("CORE-CSR-PROP-1",
                                canon_term(t["proposition"], m["terms"], m["types"], strs).encode("utf-8"))
        prov_digest = sha256(b"CORE-CSR-PROV-1",
                             canon_prov(m["provs"][t["provenance"]], m["types"], strs).encode("utf-8"))
        an = strs[t["authority_name"]].encode("utf-8")
        av = strs[t["authority_version"]].encode("utf-8")
        pol = strs[t["policy"]].encode("utf-8")
        want = sha256(b"CORE-CSR-TRUST-1", u16(t["kind"]), prop_digest, prov_digest,
                      u32(len(an)), an, u32(len(av)), av, u16(t["scope"]),
                      u32(len(pol)), pol)
        if want != t["trust_id"]:
            fail(f"TRST[{ti}] trust_id mismatch")
    # DIAG string/cert indices already checked
    # meta graph manifest and source closure are inputs from the compiler; the
    # verifier re-derives them from sources/HDFG when those are available.


def canon_prov(p, types, strs):
    path = strs[p["source_path_idx"]] if p["source_path_idx"] != 0xFFFFFFFF else ""
    gen = strs[p["generator_name_idx"]] if p["generator_name_idx"] != 0xFFFFFFFF else ""
    return ("prov(" + str(p["origin"]) + "," + str(p["scope"]) + "," + path + "," +
            gen + "," + p["source_digest"].hex() + "," + str(p["start_line"]) + ":" +
            str(p["start_col"]) + "," + p["graph_digest"].hex() + ")")


# ─── kernel verification ───────────────────────────────────────────────────
def cert_queries(m):
    if PathKernel.missing():
        return [], []
    lines = ["version"]
    plan = []
    for ci, c in enumerate(m["certs"]):
        o = m["obligs"][c["obligation"]]
        bt = bool_term(o["proposition"], m["terms"], m["types"], m["strs"])
        prop = prop_type(o["proposition"], m["terms"], m["types"], m["strs"])
        proof = render_wire(c["wire"])
        if c["kind"] == 0:
            # task-22: convert decides the Nat 0/1 proposition; check validates
            # the refl proof term as the CSR1 certificate.
            lines.append("convert (ctx) " + bt + " (succ (zero)) (nat)")
            lines.append("check (ctx) " + proof + " " + prop)
        else:
            lines.append("convert (ctx) " + bt + " (zero) (nat)")
            notp = "(pi " + prop + " " + MC_FALSE + ")"
            lines.append("check (ctx) " + proof + " " + notp)
        plan.append((ci, c["kind"]))
    return lines, plan


class PathKernel:
    path = DEFAULT_KERNEL

    @classmethod
    def missing(cls):
        return not pathlib.Path(cls.path).exists()


def run_kernel(m):
    lines, plan = cert_queries(m)
    if not plan:
        return [], []
    with tempfile.NamedTemporaryFile("w", suffix=".csr.queries", delete=False) as fh:
        fh.write("\n".join(lines) + "\n")
        qpath = pathlib.Path(fh.name)
    try:
        proc = subprocess.run(["nice", "-n", "19", str(PathKernel.path), str(qpath)],
                              cwd=BASE, capture_output=True, text=True, timeout=300)
    finally:
        qpath.unlink(missing_ok=True)
    out = [ln for ln in proc.stdout.splitlines() if ln.strip()]
    if proc.returncode != 0:
        fail(f"kernel exited {proc.returncode}: {proc.stderr.strip()}")
    want = 1 + 2 * len(plan)
    if len(out) != want:
        fail(f"kernel produced {len(out)} lines (expected {want})")
    mres = re.match(r"^version: (\S+)$", out[0])
    if not mres:
        fail(f"kernel version line malformed: {out[0]!r}")
    if mres.group(1) != KERNEL_VERSION:
        fail(f"kernel version {mres.group(1)!r} != {KERNEL_VERSION!r}")
    verdicts = []
    for i, (ci, kind) in enumerate(plan):
        cv = out[1 + i * 2]
        ck = out[2 + i * 2]
        want_cv = "convert: yes" if kind == 0 else "convert: no"
        if cv != want_cv:
            fail(f"CERT[{ci}] conversion verdict {cv!r} (expected {want_cv!r})")
        if ck != "check: accept":
            fail(f"CERT[{ci}] rejected by kernel: {ck!r}")
        verdicts.append((ci, kind))
    return mres.group(1), verdicts


# ─── canonical re-serialization ────────────────────────────────────────────
def serialize(m):
    tags = sorted(m["entries"])
    n = len(tags)
    base = HEADER_SIZE + n * DIR_ENTRY
    dir_entries = []
    body = bytearray()
    for tag in tags:
        payload = m["payload"][tag]
        off = base + len(body)
        dir_entries.append((tag, m["entries"][tag]["flags"], off, len(payload),
                            m["entries"][tag]["record_count"]))
        body += payload
        if tag != tags[-1]:
            pad = (-(off + len(payload))) % 8
            body += b"\x00" * pad
    directory = bytearray()
    for tag, flags, off, size, rc in dir_entries:
        directory += tag + u32(flags) + u64(off) + u64(size) + u32(rc) + u32(0)
    file_size = base + len(body)
    body_digest = sha256(bytes(directory + body))
    head = bytearray()
    head += MAGIC + u32(FORMAT_VERSION) + u32(HEADER_SIZE) + u32(n)
    head += u32(0) + u32(0) + u64(file_size) + u64(HEADER_SIZE)
    head += u64(n * DIR_ENTRY) + body_digest
    return bytes(head + directory + body)


def read_model_payload(model, data):
    # payload bytes are needed for re-serialization; keep them on the model.
    model["payload"] = {tag: data[e["offset"]:e["offset"] + e["size"]]
                        for tag, e in model["entries"].items()}
    return model


# ─── CLI ───────────────────────────────────────────────────────────────────
def cmd_canonical(path):
    data = pathlib.Path(path).read_bytes()
    model = parse(data)
    read_model_payload(model, data)
    out = serialize(model)
    if out != data:
        fail(f"not canonical: re-serialized {len(out)} bytes vs file {len(data)} bytes")
    print(f"[csr][canonical] ok bytes={len(data)} sections={len(model['entries'])} "
          f"vcs={len(model['obligs'])}")
    return 0


def cmd_dump(path):
    data = pathlib.Path(path).read_bytes()
    m = parse(data)
    h = m["header"]
    print(f"header version=0x{h['version']:08x} size={h['file_size']} "
          f"sections={h['section_count']} body_digest={h['body_digest'].hex()}")
    for tag in sorted(m["entries"]):
        e = m["entries"][tag]
        print(f"section {tag.decode()} rc={e['record_count']} size={e['size']} flags={e['flags']}")
    print(f"meta module_id={m['meta']['module_id'].hex()} "
          f"mctt_abi={m['meta']['mctt_abi_version']} "
          f"term_encoding={m['meta']['mctt_term_encoding_version']}")
    for i, o in enumerate(m["obligs"]):
        print(f"vc {i} kind={o['kind']} result={RESULTS[o['result']]} "
              f"computability={COMPUTABILITY[o['computability']]} "
              f"encoding={ENCODINGS[o['encoding']]} "
              f"enforcement={ENFORCEMENT[o['enforcement']]} "
              f"obligation_id={o['obligation_id'].hex()} "
              f"evidence={'none' if o['evidence'] == 0xFFFFFFFF else o['evidence']}")
    return 0


def cmd_emit_query(path, out_path):
    data = pathlib.Path(path).read_bytes()
    m = parse(data)
    lines, _ = cert_queries(m)
    pathlib.Path(out_path).write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"[csr][query] wrote {out_path} lines={len(lines)}")
    return 0


def cmd_check(path, force_stub, require_kernel):
    data = pathlib.Path(path).read_bytes()
    m = parse(data)
    n = len(m["obligs"])
    proved = sum(1 for o in m["obligs"] if o["result"] == 1)
    failed = sum(1 for o in m["obligs"] if o["result"] == 2)
    openv = sum(1 for o in m["obligs"] if o["result"] == 0)
    unsup = sum(1 for o in m["obligs"] if o["result"] == 3)
    certs = len(m["certs"])
    use_kernel = (not force_stub) and not PathKernel.missing()
    if require_kernel and not use_kernel:
        print(f"[csr][FAIL] kernel required but not available at {PathKernel.path}", file=sys.stderr)
        return 2
    common = (f"vcs={n} proved={proved} failed={failed} unproven={openv} "
              f"unsupported={unsup} certs={certs}")
    if not use_kernel:
        print(f"[csr][stub] {common} envelope=ok verified=0 "
              f"trust=stub-not-trust-root kernel=unavailable")
        return 0
    version, verdicts = run_kernel(m)
    if m["certs"]:
        kb = m["certs"][0]["kernel_build_id"]
        binary = pathlib.Path(PathKernel.path).read_bytes()
        actual = sha256(binary)
        side = pathlib.Path(str(PathKernel.path) + ".buildid")
        if side.exists():
            want = side.read_bytes()
            if want != actual:
                fail("build/kernel.buildid does not match build/kernel bytes")
        else:
            want = actual
        if kb != want:
            fail("CERT kernel_build_id does not match build/kernel build id")
    print(f"[csr][kernel] {common} checked={len(verdicts)} "
          f"kernel={version} trust=kernel ok")
    return 0


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--canonical", metavar="FILE")
    ap.add_argument("--check", metavar="FILE")
    ap.add_argument("--dump", metavar="FILE")
    ap.add_argument("--emit-query", nargs=2, metavar=("FILE", "OUT"))
    ap.add_argument("--kernel", default=str(DEFAULT_KERNEL))
    ap.add_argument("--stub", action="store_true")
    ap.add_argument("--require-kernel", action="store_true")
    args = ap.parse_args(argv[1:])
    PathKernel.path = args.kernel
    try:
        if args.emit_query:
            return cmd_emit_query(*args.emit_query)
        if args.canonical:
            return cmd_canonical(args.canonical)
        if args.dump:
            return cmd_dump(args.dump)
        if args.check:
            return cmd_check(args.check, args.stub, args.require_kernel)
        ap.print_usage(sys.stderr)
        return 2
    except ContractError as exc:
        print(f"[csr][FAIL] {exc}", file=sys.stderr)
        return 1
    except OSError as exc:
        print(f"[csr][FAIL] {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
