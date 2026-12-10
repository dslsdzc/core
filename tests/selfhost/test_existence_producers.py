#!/usr/bin/env python3
"""M2 existence-structure field producers (S26/E2).

The v12 ENT fields are not a uniform default: recipe/persistence/authority/
location/replicability are derived from graph facts:
  * parameters/globals have no generating method (unrecomputable);
  * extern/dynamic calls, scheduler receives, free-pointer reads and platform
    `allocat` reads are external boundaries (unrecomputable, externally owned);
  * read-only platform regions and string constants are shared read-only;
  * writable platform regions forbid extra materializations (fail closed);
  * location is a logical class (frame / shared cell / device endpoint /
    external endpoint), never a physical address or stack offset;
  * string/int constants (identity_kind=1) and non-constant expression result
    nodes (identity_kind=2) produce anonymous entries (var_id=-1, identity =
    producing node) in a tail block after all function blocks.
"""

import os
import re
import struct
import subprocess
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
COREC = os.path.join(BASE, "build", "corec")
COREARCH = os.path.join(BASE, "build", "corearch")

ENT_TAG = 6
ENT_REC = 56
NOD_TAG = 5
IR_CONST = 1

ENT_LINE = re.compile(
    r"^existence e (\d+) var (-?\d+) id (\d+):(-?\d+) recipe (\d+) "
    r"auth (\d+) loc (\d+):(-?\d+) persist (\d+) repl (\d+)$")

REGIONS = """[regions.MMIO]
base = 0x1000
capacity = 4096
access = "read_write"

[regions.ROM]
base = 0x2000
capacity = 4096
access = "read_only"
"""

SOURCE = """extern fn ext_in() -> int

glob : int, mut = 3

fn add(a: int, b: int) -> int:
    return a + b

fn main() -> int:
    p := 7
    s := "literal"
    v := add(p, 2)
    e := ext_in()
    mmio := allocat(MMIO)
    rv := *mmio
    rom := allocat(ROM)
    ro := *rom
    q : *int = 4096
    unsafe:
        fv := *q
    k1 := 12345
    k2 := 12345
    return v + e + rv + ro + fv + k1 + k2
"""


def _run(cmd, timeout=240):
    return subprocess.run(
        [str(part) for part in cmd],
        capture_output=True,
        text=True,
        cwd=BASE,
        timeout=timeout,
    )


def _write_project(td, src=SOURCE):
    with open(os.path.join(td, "main.cr"), "w", encoding="utf-8") as fh:
        fh.write(src)
    with open(os.path.join(td, "Core.toml"), "w", encoding="utf-8") as fh:
        fh.write(REGIONS)


def _compile(td, name="probe"):
    ccr = os.path.join(td, name + ".ccr")
    r = _run([COREC, "ccr", td, "-o", ccr])
    data = None
    if os.path.exists(ccr):
        with open(ccr, "rb") as fh:
            data = fh.read()
    return r, ccr, data


def _segments(data):
    out = {}
    for i in range(8):
        tag, off, size = struct.unpack_from("<III", data, 16 + i * 12)
        out[tag] = data[off:off + size]
    return out


def _ent_rows(data):
    body = _segments(data)[ENT_TAG]
    (cnt,) = struct.unpack_from("<I", body, 0)
    assert len(body) == 4 + cnt * ENT_REC
    rows = []
    for i in range(cnt):
        rows.append(struct.unpack_from("<iIiIIIIiIIIiII", body, 4 + i * ENT_REC))
    return rows


def _nod_op(data, nod_id):
    nod = _segments(data)[NOD_TAG]
    (cnt,) = struct.unpack_from("<I", nod, 0)
    assert 0 <= nod_id < cnt
    (op,) = struct.unpack_from("<i", nod, 4 + nod_id * 40)
    return op


def _nod_record(data, nod_id):
    nod = _segments(data)[NOD_TAG]
    (cnt,) = struct.unpack_from("<I", nod, 0)
    assert 0 <= nod_id < cnt
    base = 4 + nod_id * 40
    op, dest = struct.unpack_from("<ii", nod, base)
    (s1,) = struct.unpack_from("<q", nod, base + 8)
    return op, dest, s1


def _assert_valid_tuple(row, idx):
    (var, ver, def_nod, ls, le, flags, ik, iid, recipe, auth, lk, lr,
     persist, repl) = row
    assert ver >= 1, f"row {idx}: version {ver}"
    assert ls < le, f"row {idx}: interval"
    assert flags & 1 == 0 and flags <= 15, f"row {idx}: flags {flags}"
    assert ik in (0, 1, 2), f"row {idx}: identity kind {ik}"
    if ik == 0:
        assert var >= 0 and iid == var, f"row {idx}: var identity"
    else:
        assert var == -1 and iid == def_nod, f"row {idx}: node identity"
    assert recipe in (0, 1), f"row {idx}: recipe"
    assert auth in (0, 1, 2), f"row {idx}: authority"
    assert 1 <= lk <= 5 and lr >= 0, f"row {idx}: logical location {lk}:{lr}"
    assert persist in (0, 1, 2), f"row {idx}: persistence"
    assert repl in (0, 1, 2), f"row {idx}: replicability"
    if recipe == 1:
        assert persist != 0, f"row {idx}: unrecomputable free"
    if repl == 2:
        assert auth == 0, f"row {idx}: forbidden not single"


def test_fields_are_derived_not_uniform():
    with tempfile.TemporaryDirectory() as td:
        _write_project(td)
        r, ccr, data = _compile(td)
        assert r.returncode == 0, r.stdout + r.stderr
        rows = _ent_rows(data)
        assert rows, "no ENT rows"
        for i, row in enumerate(rows):
            _assert_valid_tuple(row, i)

        auth = {row[9] for row in rows}
        loc = {row[10] for row in rows}
        repl = {row[13] for row in rows}
        persist = {row[12] for row in rows}
        recipe = {row[8] for row in rows}
        assert auth == {0, 1}, f"authority producers missing: {auth}"
        assert {1, 3, 4, 5}.issubset(loc), f"location classes: {loc}"
        assert repl == {0, 1, 2}, f"replicability producers missing: {repl}"
        assert persist == {0, 1, 2}, f"persistence producers missing: {persist}"
        assert recipe == {0, 1}, f"recipe producers missing: {recipe}"


def test_platform_regions_drive_authority_and_replicability():
    with tempfile.TemporaryDirectory() as td:
        _write_project(td)
        r, ccr, data = _compile(td)
        assert r.returncode == 0, r.stdout + r.stderr
        rows = _ent_rows(data)
        # Read-only platform region: shared-readonly / readonly-share /
        # externally-owned / device endpoint.
        ro = [x for x in rows if x[9] == 1 and x[13] == 1 and x[10] == 4]
        assert ro, "no read-only platform read entry"
        assert all(x[8] == 1 and x[12] == 2 for x in ro), ro[:4]
        # Writable platform region: forbidden / single / externally-owned /
        # device endpoint.
        rw = [x for x in rows if x[13] == 2 and x[10] == 4]
        assert rw, "no writable platform read entry"
        assert all(x[8] == 1 and x[12] == 2 and x[9] == 0 for x in rw), rw[:4]


def test_string_constants_are_read_only_shared():
    with tempfile.TemporaryDirectory() as td:
        _write_project(td)
        r, ccr, data = _compile(td)
        assert r.returncode == 0, r.stdout + r.stderr
        rows = _ent_rows(data)
        shared = [x for x in rows if x[9] == 1 and x[13] == 1]
        assert shared, "no shared-readonly entry"
        # The string variable entry and/or the anonymous constant entry use the
        # shared/static logical cell class.
        assert any(x[10] == 3 for x in shared), shared[:4]


def test_anonymous_identity_tail():
    with tempfile.TemporaryDirectory() as td:
        _write_project(td)
        r, ccr, data = _compile(td)
        assert r.returncode == 0, r.stdout + r.stderr
        rows = _ent_rows(data)
        anon = [x for x in rows if x[0] == -1]
        assert anon, "no anonymous ENT rows"
        string_anon = 0
        int_anon = 0
        expr_anon = 0
        int_values = {}
        duplicate_value_seen = 0
        for row in anon:
            (var, ver, def_nod, ls, le, flags, ik, iid, recipe, auth, lk, lr,
             persist, repl) = row
            assert ik in (1, 2) and iid == def_nod
            assert ver == 1 and flags == 0
            op, dest, s1 = _nod_record(data, def_nod)
            if ik == 1:
                assert op == IR_CONST
                if auth == 1 and repl == 1 and lk == 3:
                    # String literal: read-only shared materialization.
                    string_anon += 1
                else:
                    # Int literal: rematerializable register-class constant,
                    # no read-only sharing. Equal values are separate node
                    # identities.
                    assert auth == 0 and repl == 0 and lk == 2, row
                    int_anon += 1
                    if s1 in int_values:
                        duplicate_value_seen = 1
                        assert int_values[s1] != iid, (
                            "equal int constant values must keep distinct node identities")
                    else:
                        int_values[s1] = iid
            else:
                # Non-constant expression result: node identity, recomputable,
                # logical register class, single authority, free replicability.
                assert ik == 2
                assert op != IR_CONST and dest >= 0, row
                assert recipe == 0 and auth == 0 and lk == 2 and repl == 0, row
                expr_anon += 1
        assert string_anon > 0, "no anonymous string constant entry"
        assert int_anon > 0, "no anonymous int constant entry"
        assert expr_anon > 0, "no anonymous expression result entry"
        assert duplicate_value_seen, "fixture produced no duplicate-valued int constants"
        # The writer must place every anonymous row in one contiguous tail
        # block, after all variable entries.
        first_anon_index = next(i for i, row in enumerate(rows) if row[0] == -1)
        assert all(row[0] == -1 for row in rows[first_anon_index:]), (
            "anonymous entries are not a contiguous tail block")
        # Anonymous rows must be a tail block: no function entry range includes
        # them, and the file still loads / the loader keeps them as existence
        # facts. dump-existence prints every row, including the tail.
        disp = _run([COREARCH, ccr, "--debug", "existence"])
        assert disp.returncode == 0, disp.stdout + disp.stderr
        dumped = [line for line in disp.stdout.splitlines()
                  if line.startswith("existence e ")]
        assert len(dumped) == len(rows), (len(dumped), len(rows))
        tail = [line for line in dumped if " var -1 " in line]
        assert len(tail) == len(anon), (len(tail), len(anon))


def test_loader_reads_produced_fields_back():
    with tempfile.TemporaryDirectory() as td:
        _write_project(td)
        r, ccr, data = _compile(td)
        assert r.returncode == 0, r.stdout + r.stderr
        rows = _ent_rows(data)
        disp = _run([COREARCH, ccr, "--debug", "existence"])
        assert disp.returncode == 0, disp.stdout + disp.stderr
        got = []
        for line in disp.stdout.splitlines():
            m = ENT_LINE.match(line)
            if m:
                g = [int(x) for x in m.groups()]
                got.append((g[1], g[2], g[3], g[4], g[5], g[6], g[7], g[8], g[9]))
        assert len(got) == len(rows)
        for i, (row, back) in enumerate(zip(rows, got)):
            want = (row[0], row[6], row[7], row[8], row[9], row[10], row[11],
                    row[12], row[13])
            assert back == want, f"row {i}: loader {back} != disk {want}"


def test_anonymous_tail_roundtrip_through_elf():
    src = """glob : int, mut = 0
fn add(a: int, b: int) -> int:
    return a + b
fn main() -> int:
    s := "hello"
    return add(glob, 1)
"""
    with tempfile.TemporaryDirectory() as td:
        _write_project(td, src)
        ccr = os.path.join(td, "p.ccr")
        r = _run([COREC, "ccr", td, "-o", ccr])
        assert r.returncode == 0, r.stdout + r.stderr
        out = os.path.join(td, "p.elf")
        r2 = _run([COREARCH, ccr, "--elf", "--static", "-o", out])
        assert r2.returncode == 0, r2.stdout + r2.stderr
        assert os.path.exists(out)
        run = subprocess.run([out], capture_output=True, text=True, timeout=10)
        assert run.returncode == 1, (run.returncode, run.stdout, run.stderr)


def test_loader_rejects_malformed_anonymous_identity():
    with tempfile.TemporaryDirectory() as td:
        _write_project(td)
        r, ccr, data = _compile(td)
        assert r.returncode == 0, r.stdout + r.stderr
        rows = _ent_rows(data)
        first_anon = next((i for i, row in enumerate(rows) if row[0] == -1), -1)
        assert first_anon >= 0
        body = _segments(data)[ENT_TAG]
        ent_off = None
        for i in range(8):
            tag, off, _sz = struct.unpack_from("<III", data, 16 + i * 12)
            if tag == ENT_TAG:
                ent_off = off
        bad = bytearray(data)
        struct.pack_into("<I", bad, ent_off + 4 + first_anon * ENT_REC + 24, 0)
        bad_path = os.path.join(td, "bad.ccr")
        with open(bad_path, "wb") as fh:
            fh.write(bad)
        out = os.path.join(td, "bad.elf")
        rr = _run([COREARCH, bad_path, "--elf", "--static", "-o", out])
        assert rr.returncode != 0, "anonymous row with variable identity accepted"
        assert "invalid" in (rr.stdout + rr.stderr)

        # An anonymous row that is not in the tail (var_id rewritten to a
        # variable id) must also be rejected by the loader's tail check.
        bad2 = bytearray(data)
        struct.pack_into("<i", bad2, ent_off + 4 + first_anon * ENT_REC, 0)
        bad2_path = os.path.join(td, "bad2.ccr")
        with open(bad2_path, "wb") as fh:
            fh.write(bad2)
        rr2 = _run([COREARCH, bad2_path, "--elf", "--static", "-o", out])
        assert rr2.returncode != 0, "non-tail anonymous row accepted"
        assert "invalid" in (rr2.stdout + rr2.stderr)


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
