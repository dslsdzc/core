#!/usr/bin/env python3
"""`.ccr` v12 ENT existence-structure fields (S26/E2).

The v12 ENT record is 56B: the six v11 slots (var_id/version/def_nod/
live_start/live_end/flags) followed by eight slots that carry the
existence-structure model from docs/maintainer/design/materialization-space.md:

    identity_kind  u32  0 = variable identity, 1 = constant producing node,
                        2 = non-constant expression result node
    identity_id    i32  variable id or producing NOD id
    recipe         u32  0 = recomputable, 1 = unrecomputable
    authority      u32  0 = single, 1 = shared-readonly, 2 = unresolved
    location_kind  u32  0 = unassigned, 1..5 = logical materialization classes
    location_ref   i32  logical descriptor within the class (-1 = none)
    persistence    u32  0 = free, 1 = transfer-required, 2 = externally-owned
    replicability  u32  0 = free, 1 = readonly-share, 2 = forbidden

`location` is a logical description only. It never stores a machine address,
byte extent, or register number. The physical `home` mapping is runtime mapper
state: it has no wire slot, the loader resets it to -1, and the allocator
rebuilds it after load.

This suite covers:
  1. writer persistence and the writer-side value policy;
  2. loader readback (--dump-existence) matching the bytes;
  3. non-default logical location round-trip without touching `home`;
  4. domain/relation rejection for malformed existence tuples;
  5. the v12 version gate rejecting v11;
  6. `home` staying off the wire and a fresh load rebuilding it;
  7. a stale v11-tagged cache file being rebuilt from source.
"""

import os
import re
import struct
import subprocess
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
COREC = os.path.join(BASE, "build", "corec")
COREARCH = os.path.join(BASE, "build", "corearch")

MAGIC = 0x31524343  # "CCR1"
VERSION = 0x000C0000
SEG_COUNT = 8
HEADER_TABLE = 16 + SEG_COUNT * 12  # 112
ENT_TAG = 6
ENT_REC = 56

# Wire slots inside one ENT record.
E_VAR = 0
E_VERSION = 4
E_DEF = 8
E_LIVE_START = 12
E_LIVE_END = 16
E_FLAGS = 20
E_IDENTITY_KIND = 24
E_IDENTITY_ID = 28
E_RECIPE = 32
E_AUTHORITY = 36
E_LOCATION_KIND = 40
E_LOCATION_REF = 44
E_PERSISTENCE = 48
E_REPLICABILITY = 52

# Value domains (independent mirror of ccr_schema.cr; same-source reuse is
# deliberately avoided so a drifted schema cannot self-agree here).
ID_VAR = 0
ID_NODE = 1
ID_EXPR = 2
RECIPE_RECOMPUTABLE = 0
RECIPE_UNRECOMPUTABLE = 1
AUTH_SINGLE = 0
AUTH_SHARED_READONLY = 1
AUTH_UNRESOLVED = 2
LOC_UNASSIGNED = 0
LOC_FRAME = 1
LOC_REGISTER_CLASS = 2
LOC_SHARED_CELL = 3
LOC_DEVICE_ENDPOINT = 4
LOC_EXTERNAL_ENDPOINT = 5
PERSIST_FREE = 0
PERSIST_TRANSFER_REQUIRED = 1
PERSIST_EXTERNALLY_OWNED = 2
REPL_FREE = 0
REPL_READONLY_SHARE = 1
REPL_FORBIDDEN = 2

SOURCE = """counter : int, mut = 3

fn pick(a: int, unused: int) -> int:
    return a

fn main() -> int:
    x: mut = 1
    x = x + 1
    return pick(counter, x)
"""

ENT_LINE = re.compile(
    r"^existence e (\d+) var (-?\d+) id (\d+):(-?\d+) recipe (\d+) "
    r"auth (\d+) loc (\d+):(-?\d+) persist (\d+) repl (\d+)$")


def _run(cmd, timeout=180):
    return subprocess.run(
        [str(part) for part in cmd],
        capture_output=True,
        text=True,
        cwd=BASE,
        timeout=timeout,
    )


def _build_ccr(src, ccr):
    r = _run([COREC, "ccr", src, "-o", ccr])
    assert r.returncode == 0, f"corec ccr failed: {r.stdout}\n{r.stderr}"
    with open(ccr, "rb") as fh:
        return fh.read()


def _build_fixture(tmp, name="v12"):
    src = os.path.join(tmp, f"{name}.cr")
    ccr = os.path.join(tmp, f"{name}.ccr")
    with open(src, "w", encoding="utf-8") as fh:
        fh.write(SOURCE)
    return src, ccr, _build_ccr(src, ccr)


def _segments(data):
    table = []
    for i in range(SEG_COUNT):
        tag, off, size = struct.unpack_from("<III", data, 16 + i * 12)
        table.append((tag, off, size))
    return table


def _segment(data, tag_wanted):
    for tag, off, size in _segments(data):
        if tag == tag_wanted:
            return data[off:off + size]
    raise AssertionError(f"segment tag {tag_wanted} missing")


def _ent_rows(data):
    body = _segment(data, ENT_TAG)
    (count,) = struct.unpack_from("<I", body, 0)
    assert len(body) == 4 + count * ENT_REC, (
        f"ENT body {len(body)}B != 4 + {count}*{ENT_REC}")
    rows = []
    for i in range(count):
        rows.append(struct.unpack_from("<iIiIIIIiIIIiII", body, 4 + i * ENT_REC))
    return rows


def _patch(data, off, value, fmt="<I"):
    out = bytearray(data)
    struct.pack_into(fmt, out, off, value)
    return bytes(out)


def _segment_offset(data, tag_wanted):
    for tag, off, size in _segments(data):
        if tag == tag_wanted:
            return off
    raise AssertionError(f"segment tag {tag_wanted} missing")


def _first_def_row(rows):
    for i, row in enumerate(rows):
        if row[2] >= 0:  # def_nod
            return i
    raise AssertionError("fixture produced no defining entry")


def _write(tmp, data, name):
    path = os.path.join(tmp, f"{name}.ccr")
    with open(path, "wb") as fh:
        fh.write(data)
    return path


def _load_elf(tmp, data, name):
    path = _write(tmp, data, name)
    out = os.path.join(tmp, f"{name}.elf")
    r = _run([COREARCH, path, "--elf", "--static", "-o", out])
    return r, out


def _dump_existence(tmp, data, name, extra=()):
    path = _write(tmp, data, name)
    r = _run([COREARCH, path, "--debug", "existence", *extra])
    return r


def _parse_existence(out):
    rows = []
    for line in out.splitlines():
        m = ENT_LINE.match(line)
        if m:
            rows.append(tuple(int(g) for g in m.groups()))
    return rows


_cache = {}


def _fixture(tmp):
    if "data" not in _cache:
        _src, _ccr, data = _build_fixture(tmp)
        _cache["data"] = data
    return _cache["data"]


# ---------------------------------------------------------------------------
# 1. writer persistence
# ---------------------------------------------------------------------------


def test_writer_persists_seven_existence_fields():
    with tempfile.TemporaryDirectory() as td:
        data = _fixture(td)
        assert struct.unpack_from("<I", data, 0)[0] == MAGIC
        assert struct.unpack_from("<I", data, 4)[0] == VERSION
        assert struct.unpack_from("<I", data, 8)[0] == SEG_COUNT
        body = _segment(data, ENT_TAG)
        (count,) = struct.unpack_from("<I", body, 0)
        assert count > 0, "fixture produced no ENT rows (vacuous)"

        rows = _ent_rows(data)
        saw_recomputable = False
        saw_unrecomputable = False
        for i, row in enumerate(rows):
            (var_id, ver, def_nod, ls, le, flags, id_kind, id_id,
             recipe, auth, loc_kind, loc_ref, persist, repl) = row
            assert ver >= 1, f"row {i}: version {ver} < 1"
            assert ls < le, f"row {i}: bad interval"
            # Retired bit0 must stay clear; known bits only.
            assert flags & 1 == 0, f"row {i}: retired flags bit0 set: {flags}"
            assert flags <= 15, f"row {i}: flags {flags} out of domain"
            # identity: variable entry, or producing-node entry for anonymous.
            assert id_kind in (ID_VAR, ID_NODE, ID_EXPR), f"row {i}: identity kind {id_kind}"
            if id_kind == ID_VAR:
                assert id_id == var_id, f"row {i}: var identity {id_id} != {var_id}"
            else:
                assert var_id < 0 and id_id == def_nod, (
                    f"row {i}: node identity {id_id} != def {def_nod}")
            # A row without a defining node has no generating method. Rows with
            # a def may still be unrecomputable when the producer classifies
            # the defining node as an external boundary (extern call, platform
            # read, free-pointer read, dynamic call).
            if def_nod < 0:
                assert recipe == RECIPE_UNRECOMPUTABLE, (
                    f"row {i}: param/global row must be unrecomputable")
            assert recipe in (RECIPE_RECOMPUTABLE, RECIPE_UNRECOMPUTABLE)
            if recipe == RECIPE_UNRECOMPUTABLE:
                saw_unrecomputable = True
            else:
                saw_recomputable = True
            # Producer domains. location is always a logical class now (frame,
            # shared cell, device endpoint, external endpoint).
            assert auth in (AUTH_SINGLE, AUTH_SHARED_READONLY, AUTH_UNRESOLVED), (
                f"row {i}: authority {auth}")
            assert 1 <= loc_kind <= 5, f"row {i}: location kind {loc_kind}"
            assert loc_ref >= 0, f"row {i}: location ref {loc_ref}"
            assert persist in (PERSIST_FREE, PERSIST_TRANSFER_REQUIRED,
                               PERSIST_EXTERNALLY_OWNED), (
                f"row {i}: persistence {persist}")
            assert repl in (REPL_FREE, REPL_READONLY_SHARE, REPL_FORBIDDEN), (
                f"row {i}: replicability {repl}")
            # Two field relations.
            if recipe == RECIPE_UNRECOMPUTABLE:
                assert persist != PERSIST_FREE, (
                    f"row {i}: unrecomputable row is free")
            if repl == REPL_FORBIDDEN:
                assert auth == AUTH_SINGLE
        assert saw_recomputable, "no recomputable entry (vacuous)"
        assert saw_unrecomputable, "no unrecomputable entry (vacuous)"


def test_writer_is_deterministic():
    with tempfile.TemporaryDirectory() as td:
        src, ccr_a, data_a = _build_fixture(td, "det_a")
        ccr_b = os.path.join(td, "det_b.ccr")
        data_b = _build_ccr(src, ccr_b)
        assert data_a == data_b, "two v12 writer runs produced different bytes"


# ---------------------------------------------------------------------------
# 2. loader readback
# ---------------------------------------------------------------------------


def test_loader_reads_existence_fields_back():
    with tempfile.TemporaryDirectory() as td:
        data = _fixture(td)
        disk = _ent_rows(data)
        r = _dump_existence(td, data, "readback")
        assert r.returncode == 0, f"--dump-existence rc={r.returncode}: {r.stdout}\n{r.stderr}"
        got = _parse_existence(r.stdout)
        assert len(got) == len(disk), (
            f"loader dumped {len(got)} rows, file has {len(disk)}")
        for i, (row, dumped) in enumerate(zip(disk, got)):
            (var_id, ver, def_nod, ls, le, flags, id_kind, id_id,
             recipe, auth, loc_kind, loc_ref, persist, repl) = row
            assert dumped == (i, var_id, id_kind, id_id, recipe, auth,
                              loc_kind, loc_ref, persist, repl), (
                f"row {i}: loader view {dumped} != disk view")


# ---------------------------------------------------------------------------
# 3. logical location round-trip; home stays runtime state
# ---------------------------------------------------------------------------


def test_logical_location_roundtrip_keeps_home_runtime():
    with tempfile.TemporaryDirectory() as td:
        data = _fixture(td)
        rows = _ent_rows(data)
        idx = _first_def_row(rows)
        # A logical frame position: class = frame-local, descriptor = 3.
        off = _segment_offset(data, ENT_TAG) + 4 + idx * ENT_REC
        mutated = _patch(data, off + E_LOCATION_KIND, LOC_FRAME)
        mutated = _patch(mutated, off + E_LOCATION_REF, 3, "<i")
        r = _dump_existence(td, mutated, "loc")
        assert r.returncode == 0, f"logical location rejected: {r.stdout}\n{r.stderr}"
        got = _parse_existence(r.stdout)
        assert got[idx][6:8] == (LOC_FRAME, 3), (
            f"logical location did not round-trip: {got[idx]}")
        # The physical home is not derived from the logical location: a fresh
        # load still starts unassigned, and the entry table keeps two separate
        # slots (logical description vs runtime mapping).
        path = _write(td, mutated, "loc_entries")
        r2 = _run([COREARCH, path, "--debug", "entries"])
        assert r2.returncode == 0, f"--dump-entries rc={r2.returncode}"
        homes = [int(h) for h in re.findall(r" home (-?\d+)", r2.stdout)]
        assert homes, "no entry rows dumped (vacuous)"
        assert all(h == -1 for h in homes), (
            f"logical location leaked into the physical home slot: {set(homes)}")
        r3, out = _load_elf(td, mutated, "loc_elf")
        assert r3.returncode == 0, f"logical location broke ELF emission: {r3.stdout}"
        assert os.path.exists(out)


def test_home_not_on_wire_and_reload_rebuilds_it():
    with tempfile.TemporaryDirectory() as td:
        data = _fixture(td)
        body = _segment(data, ENT_TAG)
        (count,) = struct.unpack_from("<I", body, 0)
        # No hidden home slot: the body is exactly 4 + count * 56 and the
        # fourteen slots are the documented ones.
        assert len(body) == 4 + count * ENT_REC
        # Fresh loads start from the same unassigned state and emit identical
        # machine code, i.e. the runtime mapping is reconstructed each time.
        path = _write(td, data, "reload")
        dumps = []
        for _ in range(2):
            r = _run([COREARCH, path, "--debug", "entries"])
            assert r.returncode == 0
            dumps.append([int(h) for h in re.findall(r" home (-?\d+)", r.stdout)])
        assert dumps[0] and dumps[0] == dumps[1], "reload changed the home view"
        assert all(h == -1 for h in dumps[0]), (
            f"loader surfaced a persisted home: {set(dumps[0])}")
        out_a = os.path.join(td, "reload_a.elf")
        out_b = os.path.join(td, "reload_b.elf")
        for out in (out_a, out_b):
            r = _run([COREARCH, path, "--elf", "--static", "-o", out])
            assert r.returncode == 0, f"reload failed: {r.stdout}"
        with open(out_a, "rb") as fh:
            a = fh.read()
        with open(out_b, "rb") as fh:
            b = fh.read()
        assert a == b, "reload reconstructed a different mapping"


# ---------------------------------------------------------------------------
# 4. malformed existence tuples are rejected, not tolerated
# ---------------------------------------------------------------------------


def _expect_rejected(td, data, name, why):
    r, _out = _load_elf(td, data, name)
    assert r.returncode != 0, f"loader accepted {why}"
    assert "invalid" in (r.stdout + r.stderr), (
        f"{why}: unexpected diagnostic: {r.stdout}{r.stderr}")


def test_rejects_invalid_existence_tuples():
    with tempfile.TemporaryDirectory() as td:
        data = _fixture(td)
        rows = _ent_rows(data)
        idx = _first_def_row(rows)
        base = _segment_offset(data, ENT_TAG) + 4 + idx * ENT_REC

        cases = []
        # recipe/persistence relation: unrecomputable cannot be free.
        bad = _patch(data, base + E_RECIPE, RECIPE_UNRECOMPUTABLE)
        bad = _patch(bad, base + E_PERSISTENCE, PERSIST_FREE)
        cases.append((bad, "recipe=unrecomputable/persistence=free", "recipe-relation"))
        # replicability/authority relation: forbidden implies single.
        bad = _patch(data, base + E_AUTHORITY, AUTH_SHARED_READONLY)
        bad = _patch(bad, base + E_REPLICABILITY, REPL_FORBIDDEN)
        cases.append((bad, "replicability=forbidden/authority=shared", "repl-relation"))
        # Domain violations.
        cases.append((_patch(data, base + E_RECIPE, 2), "recipe=2", "recipe-domain"))
        cases.append((_patch(data, base + E_AUTHORITY, 3), "authority=3", "auth-domain"))
        cases.append((_patch(data, base + E_LOCATION_KIND, 6),
                      "location_kind=6", "loc-domain"))
        bad = _patch(data, base + E_LOCATION_KIND, LOC_UNASSIGNED)
        bad = _patch(bad, base + E_LOCATION_REF, 2, "<i")
        cases.append((bad,
                      "location unassigned with ref", "loc-unassigned-ref"))
        cases.append((_patch(data, base + E_PERSISTENCE, 3),
                      "persistence=3", "persist-domain"))
        cases.append((_patch(data, base + E_REPLICABILITY, 3),
                      "replicability=3", "repl-domain"))
        cases.append((_patch(data, base + E_IDENTITY_KIND, 3),
                      "identity_kind=3", "identity-domain"))
        cases.append((_patch(data, base + E_IDENTITY_ID, 123456, "<i"),
                      "var identity_id mismatch", "identity-id"))
        # Retired v12 flags bit0.
        cases.append((_patch(data, base + E_FLAGS, rows[idx][5] | 1),
                      "flags bit0 set", "flags-bit0"))
        # Every case must be rejected before code emission.
        for n, (bad, why, name) in enumerate(cases):
            _expect_rejected(td, bad, f"bad{n}", why)


# ---------------------------------------------------------------------------
# 5. v12 gate: v11 is not backfilled
# ---------------------------------------------------------------------------


def test_rejects_v11_wire_version():
    with tempfile.TemporaryDirectory() as td:
        data = _fixture(td)
        v11 = _patch(data, 4, 0x000B0000)
        r, out = _load_elf(td, v11, "v11")
        assert r.returncode != 0, "loader accepted a v11 file"
        assert "invalid" in (r.stdout + r.stderr)
        assert not os.path.exists(out), "v11 input produced an artifact"


# ---------------------------------------------------------------------------
# 6. stale cache path: rebuilt from source, never reused
# ---------------------------------------------------------------------------


def test_stale_v11_cache_is_rebuilt_from_source():
    with tempfile.TemporaryDirectory() as td:
        src, ccr, data = _build_fixture(td, "stale")
        # Pretend an older compiler left a v11-tagged cache file at the target.
        with open(ccr, "wb") as fh:
            fh.write(_patch(data, 4, 0x000B0000))
        fresh = _build_ccr(src, ccr)
        assert struct.unpack_from("<I", fresh, 4)[0] == VERSION, (
            "corec reused the stale v11 cache instead of rebuilding")
        r, out = _load_elf(td, fresh, "stale_rebuilt")
        assert r.returncode == 0, f"rebuilt file rejected: {r.stdout}"
        assert os.path.exists(out)


# ---------------------------------------------------------------------------
# standalone runner
# ---------------------------------------------------------------------------


def main():
    tests = [
        value
        for name, value in sorted(globals().items())
        if name.startswith("test_") and callable(value)
    ]
    failed = 0
    for test in tests:
        try:
            test()
        except Exception as exc:  # noqa: BLE001 - report every failure shape
            failed += 1
            print(f"FAIL {test.__name__}: {exc!r}")
        else:
            print(f"PASS {test.__name__}")
    print(f"{len(tests) - failed}/{len(tests)} passed")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
