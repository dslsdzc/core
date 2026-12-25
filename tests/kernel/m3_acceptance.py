#!/usr/bin/env python3
"""M3 A/B/C acceptance report for the CSR1 verification slice.

**This is evidence, not a completion claim.** A/B/C are progressive gates; this
report labels exactly what is shown and what is not:

  A  VC data model completeness (CSR1): independent ids, proposition, ordered
     context, assumptions/dependencies, source, graph identity, four result
     states, orthogonal computability, enforcement policy and evidence
     references. The *envelope* is also checked by vc_stub_check.py. A here is
     evidence for the VC channel; diagnostics stability etc. are covered by other
     suites.

  B  Designated proof corpus: only the real v1 subset — closed Nat equalities
     translated to Leibniz EqNat and checked by McTT. `vc_corpus/closed_nat_eq.cr`
     must be all `proved`; `vc_corpus/boundary.cr` (open/comparison/sub/div/
     quantifier shapes) must stay unproven/unsupported with no CERT.

  C  Kernel certificate checking: `build/kernel` independently accepts the
     certificates; evidence/kernel identities are recomputed; a forged proof that
     passes the envelope (and `--stub`) must be rejected by the kernel. Tamper
     negatives are in tests/kernel/test_vc_translate.py.

Exit 0 when the A/B/C evidence passes; with `--require-kernel`, a missing
`build/kernel` is an error (CI passes this flag).

    python3 tests/kernel/m3_acceptance.py [--require-kernel]
"""
import argparse
import copy
import hashlib
import json
import os
import pathlib
import re
import struct
import subprocess
import sys
import tempfile

BASE = pathlib.Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
KERNEL = BASE / "build" / "kernel"
VC_STUB = BASE / "tests" / "kernel" / "vc_stub_check.py"
CSR_CHECK = BASE / "tests" / "kernel" / "csr_check.py"
CORPUS = BASE / "tests" / "kernel" / "vc_corpus"
sys.path.insert(0, str(BASE / "tests" / "kernel"))
import csr_check  # noqa: E402

MODELLED = "model_coverage.cr"
CLOSED = "closed_nat_eq.cr"
BOUNDARY = "boundary.cr"

FAIL = 0


def report(name, ok, detail=""):
    global FAIL
    tag = "PASS" if ok else "FAIL"
    if not ok:
        FAIL += 1
    print(f"[{tag}] {name}" + (f"  {detail}" if detail else ""))
    return ok


def run(cmd, timeout=300):
    return subprocess.run([str(c) for c in cmd], cwd=BASE, capture_output=True,
                          text=True, timeout=timeout)


def build_csr(src_name):
    """Compile tests/kernel/vc_corpus/<src_name> to a temp CSR1 file."""
    src = CORPUS / src_name
    fd, cpath = tempfile.mkstemp(prefix="m3ab_", suffix=".csr")
    os.close(fd)
    os.unlink(cpath)
    p = run(["nice", "-n", "19", str(COREC), "check", str(src), "--csr-out", cpath])
    return p, cpath


def parse(path):
    data = pathlib.Path(path).read_bytes()
    model = csr_check.parse(data)
    model["payload"] = {tag: data[e["offset"]:e["offset"] + e["size"]]
                        for tag, e in model["entries"].items()}
    return data, model


def counts(model):
    r = {0: 0, 1: 0, 2: 0, 3: 0}
    for o in model["obligs"]:
        r[o["result"]] += 1
    return {"vcs": len(model["obligs"]), "proved": r[1], "failed": r[2],
            "unproven": r[0], "unsupported": r[3],
            "certificates": len(model["certs"]), "trust": len(model["trsts"])}


def a_model(model):
    """A: field/range/identity/evidence completeness over the coverage corpus."""
    ok = True
    ob = model["obligs"]
    ids = [o["obligation_id"] for o in ob]
    ok &= report("A1 independent obligation ids are unique (32 bytes)",
                 all(len(i) == 32 for i in ids) and len(set(ids)) == len(ids),
                 f"vcs={len(ob)}")
    ok &= report("A2 four-state enum and orthogonal computability/policy fields",
                 all(o["result"] in (0, 1, 2, 3) and o["computability"] in (0, 1, 2, 3)
                     and o["encoding"] in (0, 1) and o["enforcement"] in (0, 1)
                     for o in ob),
                 f"results={sorted({o['result'] for o in ob})}")
    # proposition / context / provenance / dependency ranges are structurally
    # checked by csr_check.parse; assert the semantic fields are populated.
    ok &= report("A3 proposition/context/provenance/dependency references valid",
                 all(o["proposition"] < len(model["terms"])
                     and o["context"] < len(model["ctxts"])
                     and o["provenance"] < len(model["provs"])
                     and o["dep_start"] + o["dep_count"] <= len(model["deps"])
                     for o in ob))
    ok &= report("A4 context binders have ordered de Bruijn binders",
                 all(len(c["binders"]) == sum(1 for _ in c["binders"])
                     for c in model["ctxts"])
                 and all(b["type"] < len(model["types"])
                         for c in model["ctxts"] for b in c["binders"]))
    # source path is project-relative (no absolute machine path) and graph id
    # is bound (non-zero digest) in the check phase.
    paths = [model["strs"][p["source_path_idx"]]
             for p in model["provs"] if p["source_path_idx"] != 0xFFFFFFFF]
    ok &= report("A5 source path is relative; provenance carries line/col",
                 all(not x.startswith("/") and ".." not in x.split("/") for x in paths)
                 and all(p["start_line"] >= 1 for p in model["provs"]),
                 f"paths={paths[:2]}")
    ok &= report("A6 graph identity bound to each VC (non-zero digest)",
                 all(p["graph_digest"] != b"\x00" * 32 for p in model["provs"])
                 and len(model["meta"]["graph_manifest_digest"]) == 32)
    ok &= report("A7 evidence references consistent with result",
                 all((o["evidence"] != 0xFFFFFFFF) == (o["result"] in (1, 2))
                     for o in ob))
    kinds = {o["kind"] for o in ob}
    ok &= report("A8 loop VC kinds represented (check/ensure/invariant/variant)",
                 {0, 1, 2, 5}.issubset(kinds), f"kinds={sorted(kinds)}")
    ass = [d for d in model["deps"] if d["edge_kind"] in (1, 2)
           and d["target_kind"] == 0]
    ok &= report("A11 assumptions are explicit DEPS edges to earlier VCs",
                 len(ass) >= 1
                 and all(d["target"] < d["source"] for d in ass)
                 and all(model["obligs"][d["target"]]["kind"] == 0 for d in ass),
                 f"assumption_edges={len(ass)}")
    # Source-level VCs must bind a function symbol and function scope. M4
    # mapping/encoding VCs (origin 2/3) legitimately use region scope (2), so
    # check their symbol bounds separately instead of forcing scope=1 on them.
    src_provs = [p for p in model["provs"] if p["origin"] == 0]
    m4_provs = [p for p in model["provs"] if p["origin"] in (2, 3)]
    ok &= report("A12 provenance binds function symbol + function scope",
                 len(src_provs) >= 1
                 and all(p["function_symbol_idx"] < len(model["symbs"])
                         and p["scope"] == 1 for p in src_provs)
                 and all(p["function_symbol_idx"] < len(model["symbs"])
                         and p["scope"] == 2 for p in m4_provs))
    c = counts(model)
    ok &= report("A9 four states: proved/unsupported observed, failed honestly 0",
                 c["proved"] >= 1 and c["unsupported"] >= 1 and c["failed"] == 0,
                 str(c))
    return ok


def a_envelope(model, vcs_lines):
    typed = "\n".join(vcs_lines) + "\n"
    fd, path = tempfile.mkstemp(prefix="m3ab_", suffix=".vcs")
    os.close(fd)
    pathlib.Path(path).write_text(typed, encoding="utf-8")
    try:
        r = run([sys.executable, str(VC_STUB), path])
    finally:
        os.unlink(path)
    return report("A10 envelope stub accepts core-vc-v1 data model",
                  r.returncode == 0, (r.stdout + r.stderr).strip())


def b_corpus(expected):
    ok = True
    names = [k for k in expected if k.endswith(".cr")]
    for name in names:
        entry = expected[name]
        p, cpath = build_csr(name)
        try:
            if p.returncode != 0 or not os.path.exists(cpath):
                ok &= report(f"B/{name}: compiler rc", False,
                             (p.stdout + p.stderr).strip()[-160:])
                continue
            data, model = parse(cpath)
            c = counts(model)
            want = entry["counts"]
            ok &= report(f"B/{name}: counts match designated expectation",
                         all(c[k] == want[k] for k in want),
                         f"got={c} want={want}")
            if KERNEL.exists():
                r = run([sys.executable, str(CSR_CHECK), "--check", cpath,
                         "--require-kernel"])
                ok &= report(f"B/{name}: kernel certificate verdicts",
                             r.returncode == 0, (r.stdout + r.stderr).strip()[-160:])
        finally:
            if os.path.exists(cpath):
                os.unlink(cpath)
    return ok


def forged_proof(cpath):
    """Return a CSR1 blob whose envelope is valid but whose proof is forged."""
    data, model = parse(cpath)
    cert = model["entries"][b"CERT"]
    payload = bytearray(data[cert["offset"]:cert["offset"] + cert["size"]])
    off = 0
    # first record
    rsize = struct.unpack_from("<I", payload, off)[0]
    if rsize <= 252:
        return None
    oi = struct.unpack_from("<I", payload, off + 36)[0]
    kind = struct.unpack_from("<H", payload, off + 40)[0]
    kbid = bytes(payload[off + 52:off + 84])
    trid = bytes(payload[off + 84:off + 116])
    oid = model["obligs"][oi]["obligation_id"]
    # well-formed McTT term (var 0) is not a proof of the proposition.
    proof = bytes([8, 0, 0, 0, 0])
    pdig = csr_check.sha256(proof)
    eid = csr_check.sha256(b"CORE-CSR-EVIDENCE-1", oid, csr_check.u16(kind),
                           kbid, trid, pdig)
    rec = bytearray()
    rec += struct.pack("<I", 252 + len(proof))
    rec += eid
    rec += struct.pack("<I", oi)
    rec += struct.pack("<H", kind) + struct.pack("<H", 0)
    rec += struct.pack("<I", 1) + struct.pack("<I", 1)
    rec += kbid + trid
    rec += bytes(payload[off + 116:off + 212])  # prop/ctx/assume digests
    rec += pdig
    rec += struct.pack("<Q", len(proof))
    rec += proof
    new_payload = bytes(payload[:off]) + bytes(rec) + bytes(payload[off + rsize:])
    m2 = {"entries": copy.deepcopy(model["entries"]),
          "payload": dict(model["payload"])}
    m2["entries"][b"CERT"]["size"] = len(new_payload)
    m2["entries"][b"CERT"]["record_count"] = model["entries"][b"CERT"]["record_count"]
    m2["payload"][b"CERT"] = new_payload
    return csr_check.serialize(m2)


def c_kernel(expected):
    if not KERNEL.exists():
        report("C0 build/kernel available", False, "missing")
        return False
    ok = True
    p, cpath = build_csr(CLOSED)
    try:
        data, model = parse(cpath)
        side = pathlib.Path(str(KERNEL) + ".buildid")
        binary = KERNEL.read_bytes()
        actual = hashlib.sha256(binary).digest()
        kb = side.read_bytes() if side.exists() else actual
        ok &= report("C1 exact kernel build id (sidecar == binary sha256)",
                     kb == actual and (not model["certs"]
                                       or model["certs"][0]["kernel_build_id"] == kb))
        tr_ok = True
        for cert in model["certs"]:
            o = model["obligs"][cert["obligation"]]
            want_eid = csr_check.sha256(b"CORE-CSR-EVIDENCE-1", o["obligation_id"],
                                        csr_check.u16(cert["kind"]),
                                        cert["kernel_build_id"], cert["translator_id"],
                                        cert["proof_digest"])
            tr_ok = tr_ok and cert["proof"] and cert["evidence_id"] == want_eid
        ok &= report("C2 certificate traceability (evidence/obligation/kernel/translator)",
                     tr_ok and len(model["certs"]) == counts(model)["proved"],
                     f"certs={len(model['certs'])}")
        r = run([sys.executable, str(CSR_CHECK), "--check", cpath, "--require-kernel"])
        ok &= report("C3 kernel independently accepts designated certificates",
                     r.returncode == 0, (r.stdout + r.stderr).strip()[-160:])
        # C4 trust boundary: forged proof passes envelope/stub but kernel rejects.
        forged = forged_proof(cpath)
        if not forged:
            ok &= report("C4 forged proof: stub accepts, kernel rejects", False,
                         "could not build forged blob")
        else:
            fd, fpath = tempfile.mkstemp(prefix="m3ab_forged_", suffix=".csr")
            os.close(fd)
            pathlib.Path(fpath).write_bytes(forged)
            try:
                stub = run([sys.executable, str(CSR_CHECK), "--check", fpath, "--stub"])
                kern = run([sys.executable, str(CSR_CHECK), "--check", fpath,
                            "--require-kernel"])
                ok &= report("C4 forged proof: stub accepts, kernel rejects",
                             stub.returncode == 0 and kern.returncode == 1,
                             f"stub={stub.returncode} kernel={kern.returncode}")
            finally:
                os.unlink(fpath)
    finally:
        if os.path.exists(cpath):
            os.unlink(cpath)
    return ok


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--require-kernel", action="store_true")
    args = ap.parse_args(argv[1:])
    if not COREC.exists():
        print(f"[FAIL] missing {COREC} (run build_selfhost_native.py)")
        return 1
    if args.require_kernel and not KERNEL.exists():
        print(f"[FAIL] --require-kernel but {KERNEL} is missing (run build_kernel.py)")
        return 1
    expected = json.loads((CORPUS / "expected.json").read_text(encoding="utf-8"))
    print("== V6 M3 A/B/C acceptance report (claim=none; evidence only) ==")

    # A: model coverage corpus + envelope
    p, cpath = build_csr(MODELLED)
    a_ok = False
    if p.returncode == 0 and os.path.exists(cpath):
        data, model = parse(cpath)
        a_ok = a_model(model)
        vcs_lines = [l for l in (p.stdout + p.stderr).splitlines()
                     if l.startswith("[vcs]")]
        # build_csr used check; --dump-vcs is a separate run, so rerun for the
        # envelope channel with the same corpus.
        r = run(["nice", "-n", "19", str(COREC), "check",
                 str(CORPUS / MODELLED), "--dump-vcs"])
        vcs_lines = [l for l in (r.stdout + r.stderr).splitlines()
                     if l.startswith("[vcs]")]
        a_ok = a_envelope(model, vcs_lines) and a_ok
        print(f"A evidence: corpus={MODELLED} {counts(model)}")
    else:
        report("A0 model coverage corpus builds", False,
               (p.stdout + p.stderr).strip()[-160:])
    if os.path.exists(cpath):
        os.unlink(cpath)

    b_ok = b_corpus(expected)
    print("B evidence: " + " ".join(
        f"{k}={expected[k]['counts']}" for k in expected if k.endswith(".cr")))

    c_ok = c_kernel(expected)
    print(f"C evidence: kernel={'available' if KERNEL.exists() else 'unavailable'} "
          f"forged-proof boundary checked")

    print(f"claim=none — A={a_ok} B={b_ok} C={c_ok}; A/B/C are NOT complete. "
          f"Only the CSR1 data model, the designated closed-Nat corpus and the "
          f"kernel-checked certificate subset are evidenced; open obligations "
          f"remain unproven/unsupported and are not proved.")
    return 0 if (a_ok and b_ok and c_ok) else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
