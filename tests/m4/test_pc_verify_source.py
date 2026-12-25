#!/usr/bin/env python3
"""`corec pc-verify-source` over ordinary finite bool fixed-point loops.

Recognised pattern (narrow, explicit producer command; normal `check` stays
UNKNOWN):

    x : bool, mut = ...
    loop:
        y := f(x)              # f: x, bool literals, !, &&, ||
        if y == x: break
        x = y

and the two-variable MUTUAL variant with `na/nb` and a joint break condition.

    python3 tests/m4/test_pc_verify_source.py
"""
import os
import pathlib
import subprocess
import sys
import tempfile

BASE = pathlib.Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
CSR_CHECK = BASE / "tests" / "kernel" / "csr_check.py"
SPECS = BASE / "tests" / "m4" / "pc_specs"
sys.path.insert(0, str(BASE / "tests" / "kernel"))
import csr_check  # noqa: E402

PASS = 0
FAIL = 0


def ok(name, cond, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"[PASS] {name}")
    else:
        FAIL += 1
        print(f"[FAIL] {name}" + (f"  {detail}" if detail else ""))


def run(args, timeout=300):
    return subprocess.run([str(a) for a in args], cwd=BASE, capture_output=True,
                          text=True, timeout=timeout)


def verify(src, out, receipt=None):
    cmd = ["nice", "-n", "19", COREC, "pc-verify-source",
           str(SPECS / src), "-o", str(out), "--require-kernel"]
    if receipt is not None:
        cmd += ["--receipt", str(receipt)]
    return run(cmd)


def check_receipt(pcr, src):
    return run(["nice", "-n", "19", COREC, "check", "--pc-receipt",
                str(pcr), str(src)])


def main():
    if not COREC.exists():
        print(f"[FAIL] missing {COREC}; run build_selfhost_native.py")
        return 1
    td = tempfile.mkdtemp(prefix="m4pcsrc_")
    try:
        positives = [
            ("source_fixpt.cr", "FIXPT", "main"),
            ("source_fixpt_const.cr", "FIXPT", "main"),
            ("source_mutual.cr", "MUTUAL", "main"),
            ("source_fixpt_renamed.cr", "FIXPT", "main"),
            ("source_mutual_renamed.cr", "MUTUAL", "main"),
            ("source_nested.cr", "FIXPT", "main"),
        ]
        for src, kind, fname in positives:
            out = os.path.join(td, src + ".csr")
            p = verify(src, out)
            txt = p.stdout + p.stderr
            ok(f"{src}.rc", p.returncode == 0, txt[-400:])
            ok(f"{src}.certified", f"certified kind={kind}" in txt
               and f"graph=source:{src}#" in txt and f"@{fname}:" in txt,
               txt[-400:])
            cert_lines = [ln for ln in txt.splitlines()
                          if ln.startswith("[pc-verify-source] certified")]
            digest_ok = False
            if len(cert_lines) == 1:
                try:
                    seg = cert_lines[0].split("graph=source:", 1)[1]
                    digest = seg.split("#", 1)[1].split("@", 1)[0]
                    digest_ok = len(digest) == 64
                except IndexError:
                    digest_ok = False
            ok(f"{src}.digest", digest_ok, cert_lines[0] if cert_lines else txt[-300:])
            ok(f"{src}.counts", "obligations=10 proved=10 certs=10" in txt,
               txt[-400:])
            ok(f"{src}.file", os.path.exists(out), out)
            if not os.path.exists(out):
                continue
            k = run([sys.executable, CSR_CHECK, "--check", out, "--require-kernel"])
            ktxt = k.stdout + k.stderr
            ok(f"{src}.kernel", k.returncode == 0 and "proved=10" in ktxt
               and "certs=10" in ktxt and "checked=10" in ktxt, ktxt[-400:])
            dump = run([sys.executable, CSR_CHECK, "--dump", out])
            rows = [ln for ln in dump.stdout.splitlines() if ln.startswith("vc ")]
            ok(f"{src}.kinds", len(rows) == 10
               and sum(1 for ln in rows if " kind=7 " in ln) == 8
               and sum(1 for ln in rows if " kind=10 " in ln) == 1
               and sum(1 for ln in rows if " kind=16 " in ln) == 1,
               "\n".join(rows))
            model = csr_check.parse(pathlib.Path(out).read_bytes())
            trsts = model["trsts"]
            policy = model["strs"][trsts[0]["policy"]] if len(trsts) == 1 else ""
            edges = [d for d in model["deps"]
                     if d["target_kind"] == 1 and d["edge_kind"] == 2]
            ok(f"{src}.trust", len(trsts) == 1 and policy == "pc-verify-source"
               and len(edges) == 10,
               f"trsts={len(trsts)} policy={policy} edges={len(edges)}")
            can = run([sys.executable, CSR_CHECK, "--canonical", out])
            ok(f"{src}.canonical", can.returncode == 0,
               (can.stdout + can.stderr)[-300:])

        # Receipt flow: producer writes .pcr; check re-validates it and registers
        # a VerifiedProofReceipt that enters classification/mapping.
        for src, kind in (("source_fixpt.cr", "FIXPT"),
                          ("source_mutual.cr", "MUTUAL")):
            csr = os.path.join(td, src + ".receipt.csr")
            pcr = os.path.join(td, src + ".pcr")
            p = verify(src, csr, receipt=pcr)
            ptxt = p.stdout + p.stderr
            ok(f"pcr.{src}.producer", p.returncode == 0 and os.path.exists(pcr),
               ptxt[-300:])
            if not os.path.exists(pcr):
                continue
            body = pathlib.Path(pcr).read_text()
            ok(f"pcr.{src}.format",
               body.startswith("pcr 1\n") and "source_digest " in body
               and "csr_digest " in body and body.count("\ncert ") == 10,
               body[:300])
            c = check_receipt(pcr, SPECS / src)
            ctxt = c.stdout + c.stderr
            ok(f"pcr.{src}.check_rc", c.returncode == 0, ctxt[-300:])
            ok(f"pcr.{src}.registered",
               f"[pc-receipt] classification={kind}" in ctxt
               and "plan=Causalization" in ctxt and "registered kind=" in ctxt,
               ctxt[-500:])

        # Source content change: receipt digest no longer matches -> UNKNOWN.
        changed = os.path.join(td, "changed.cr")
        pathlib.Path(changed).write_text(
            (SPECS / "source_fixpt.cr").read_text() + "\n// changed\n")
        pcr0 = os.path.join(td, "source_fixpt.cr.pcr")
        if os.path.exists(pcr0):
            c = check_receipt(pcr0, changed)
            ctxt = c.stdout + c.stderr
            ok("pcr.changed.rc", c.returncode == 1, ctxt[-300:])
            ok("pcr.changed.unknown", "classification=UNKNOWN" in ctxt
               and "PC10-source-digest" in ctxt and "registered" not in ctxt,
               ctxt[-400:])

        # Identity tamper: receipt identity no longer matches.
        if os.path.exists(pcr0):
            tampered = os.path.join(td, "tampered.pcr")
            body = pathlib.Path(pcr0).read_text()
            lines = []
            for ln in body.splitlines():
                if ln.startswith("identity "):
                    v = int(ln.split()[1]) + 1
                    ln = f"identity {v}"
                lines.append(ln)
            pathlib.Path(tampered).write_text("\n".join(lines) + "\n")
            c = check_receipt(tampered, SPECS / "source_fixpt.cr")
            ctxt = c.stdout + c.stderr
            ok("pcr.identity.rc", c.returncode == 1, ctxt[-300:])
            ok("pcr.identity.unknown", "PC12-identity" in ctxt
               and "registered" not in ctxt, ctxt[-400:])

            # Missing certificate evidence: strip cert lines -> UNKNOWN.
            nocert = os.path.join(td, "nocert.pcr")
            pathlib.Path(nocert).write_text(
                "\n".join(ln for ln in body.splitlines()
                           if not ln.startswith("cert ")) + "\n")
            c = check_receipt(nocert, SPECS / "source_fixpt.cr")
            ctxt = c.stdout + c.stderr
            ok("pcr.missing_cert.rc", c.returncode == 1, ctxt[-300:])
            ok("pcr.missing_cert.unknown", "PC11-missing-cert" in ctxt
               and "registered" not in ctxt, ctxt[-400:])

            # CSR content digest: appending a byte invalidates the receipt.
            tampered_csr = os.path.join(td, "tampered.csr")
            pathlib.Path(tampered_csr).write_bytes(
                pathlib.Path(csr := os.path.join(td, "source_fixpt.cr.receipt.csr")).read_bytes()
                + b"\x00")
            csr_tampered_pcr = os.path.join(td, "csr_tampered.pcr")
            lines = [ln for ln in body.splitlines() if not ln.startswith("csr ")]
            lines.append(f"csr {tampered_csr}")
            pathlib.Path(csr_tampered_pcr).write_text("\n".join(lines) + "\n")
            c = check_receipt(csr_tampered_pcr, SPECS / "source_fixpt.cr")
            ctxt = c.stdout + c.stderr
            ok("pcr.csr_digest.rc", c.returncode == 1, ctxt[-300:])
            ok("pcr.csr_digest.unknown", "PC15-csr-digest" in ctxt
               and "registered" not in ctxt, ctxt[-400:])

            # Missing CSR file is also fail-closed.
            no_csr_pcr = os.path.join(td, "no_csr.pcr")
            lines = [ln for ln in body.splitlines() if not ln.startswith("csr ")]
            lines.append(f"csr {os.path.join(td, 'does_not_exist.csr')}")
            pathlib.Path(no_csr_pcr).write_text("\n".join(lines) + "\n")
            c = check_receipt(no_csr_pcr, SPECS / "source_fixpt.cr")
            ctxt = c.stdout + c.stderr
            ok("pcr.missing_csr.rc", c.returncode == 1, ctxt[-300:])
            ok("pcr.missing_csr.unknown", "PC11-missing-cert" in ctxt, ctxt[-400:])

        # Normal check stays UNKNOWN: no CertifiedClassification is emitted.
        for src in ("source_fixpt.cr", "source_mutual.cr"):
            p = run(["nice", "-n", "19", COREC, "check", str(SPECS / src)])
            txt = p.stdout + p.stderr
            ok(f"{src}.check_ok", p.returncode == 0 and "ok" in txt, txt[-300:])
            ok(f"{src}.check_no_cert", "certified" not in txt, txt[-300:])
            ok(f"{src}.check_no_receipt", "[pc-receipt]" not in txt, txt[-300:])

        negatives = [
            ("source_bad_op.cr", "PCS01-pattern"),
            ("source_bad_shape.cr", "PCS01-pattern"),
            ("source_while_false.cr", "PCS01-pattern"),
        ]
        for src, reason in negatives:
            out = os.path.join(td, src + ".csr")
            if os.path.exists(out):
                os.unlink(out)
            p = verify(src, out)
            txt = p.stdout + p.stderr
            ok(f"{src}.rc1", p.returncode == 1, txt[-300:])
            ok(f"{src}.unknown", "classification=UNKNOWN" in txt and reason in txt,
               txt[-300:])
            ok(f"{src}.no_csr", not os.path.exists(out), out)
    finally:
        import shutil
        shutil.rmtree(td, ignore_errors=True)
    print(f"\n=== pc-verify-source suite: {PASS}/{PASS + FAIL} passed ===")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
