#!/usr/bin/env python3
"""`corec pc-verify` over the internal `.pc` producer format.

`.pc` is not Core syntax and not CSR1; it drives the M4-PC producer path:
parse, identity/lattice validation, ten CSR1 obligations, normal CERT path, and
(with --require-kernel) an independent `tests/kernel/csr_check.py` check. Only
the all-proved path reports a CertifiedClassification; all negatives stay
UNKNOWN with rc=1.

    python3 tests/m4/test_pc_verify.py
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


def verify(spec, out, require_kernel=True):
    cmd = [COREC, "pc-verify", str(SPECS / spec), "-o", str(out)]
    if require_kernel:
        cmd.append("--require-kernel")
    return run(["nice", "-n", "19"] + cmd)


def main():
    if not COREC.exists():
        print(f"[FAIL] missing {COREC}; run build_selfhost_native.py")
        return 1
    td = tempfile.mkdtemp(prefix="m4pcverify_")
    try:
        positives = [
            ("fixpt_identity.pc", "FIXPT", "fixpt-identity", "7", 10),
            ("fixpt_const0.pc", "FIXPT", "fixpt-const0", "8", 10),
            ("mutual_equality.pc", "MUTUAL", "mutual-equality", "9", 10),
            ("fixpt_identity_checked.pc", "FIXPT", "fixpt-identity", "7", 10),
            ("chain3_fixpt.pc", "FIXPT", "chain3-identity", "20", 18),
            ("chain3_mutual.pc", "MUTUAL", "chain3-mutual-full", "21", 18),
        ]
        for spec, kind, graph, region, total in positives:
            out = os.path.join(td, spec + ".csr")
            p = verify(spec, out)
            txt = p.stdout + p.stderr
            ok(f"{spec}.rc", p.returncode == 0, txt[-400:])
            ok(f"{spec}.certified",
               f"certified kind={kind} graph={graph} region={region}" in txt,
               txt[-400:])
            ok(f"{spec}.counts",
               f"obligations={total} proved={total} certs={total}" in txt,
               txt[-400:])
            ok(f"{spec}.file", os.path.exists(out), out)
            if not os.path.exists(out):
                continue
            k = run([sys.executable, CSR_CHECK, "--check", out, "--require-kernel"])
            ktxt = k.stdout + k.stderr
            ok(f"{spec}.kernel", k.returncode == 0 and f"proved={total}" in ktxt
               and f"certs={total}" in ktxt and f"checked={total}" in ktxt,
               ktxt[-400:])
            dump = run([sys.executable, CSR_CHECK, "--dump", out])
            rows = [ln for ln in dump.stdout.splitlines() if ln.startswith("vc ")]
            ok(f"{spec}.kinds", len(rows) == total
               and sum(1 for ln in rows if " kind=7 " in ln) == total - 2
               and sum(1 for ln in rows if " kind=10 " in ln) == 1
               and sum(1 for ln in rows if " kind=16 " in ln) == 1,
               "\n".join(rows))
            model = csr_check.parse(pathlib.Path(out).read_bytes())
            trsts = model["trsts"]
            policy = ""
            if len(trsts) == 1:
                policy = model["strs"][trsts[0]["policy"]]
            trust_edges = [d for d in model["deps"]
                           if d["target_kind"] == 1 and d["edge_kind"] == 2]
            ok(f"{spec}.trust", len(trsts) == 1 and policy == "pc-verify"
               and len(trust_edges) == total,
               f"trsts={len(trsts)} policy={policy} edges={len(trust_edges)}")
            can = run([sys.executable, CSR_CHECK, "--canonical", out])
            ok(f"{spec}.canonical", can.returncode == 0, (can.stdout + can.stderr)[-300:])

        # Without --require-kernel the internal kernel check still governs.
        out = os.path.join(td, "noflag.csr")
        p = verify("fixpt_identity.pc", out, require_kernel=False)
        ok("no_flag.rc", p.returncode == 0, (p.stdout + p.stderr)[-300:])
        ok("no_flag.certified", "certified kind=FIXPT" in (p.stdout + p.stderr),
           p.stdout[-300:])

        negatives = [
            ("bad_header.pc", "PC02-header"),
            ("bad_missing_op.pc", "PC04-lattice"),
            ("bad_nonmonotone.pc", "PC04-lattice"),
            ("bad_onesided.pc", "PC04-lattice"),
            ("bad_identity.pc", "PC05-identity"),
            ("bad_kind.pc", "PC06-kind"),
            ("chain3_bad_nonmono.pc", "PC04-lattice"),
            ("chain3_missing_op.pc", "PC04-lattice"),
        ]
        for spec, code in negatives:
            out = os.path.join(td, spec + ".csr")
            if os.path.exists(out):
                os.unlink(out)
            p = verify(spec, out, require_kernel=False)
            txt = p.stdout + p.stderr
            ok(f"{spec}.rc1", p.returncode == 1, txt[-300:])
            ok(f"{spec}.unknown", "classification=UNKNOWN" in txt and code in txt,
               txt[-300:])
            ok(f"{spec}.no_csr", not os.path.exists(out), out)
    finally:
        import shutil
        shutil.rmtree(td, ignore_errors=True)
    print(f"\n=== pc-verify suite: {PASS}/{PASS + FAIL} passed ===")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
