#!/usr/bin/env python3
"""M4-PC `corec pc-selftest`: finite-lattice obligations with kernel certificates.

The command is a test-only channel: it emits ten closed Nat/bool obligations
(five FIXPT, five MUTUAL) through the normal CSR1 writer, so the normal McTT
translation/proof generator/CERT path runs. The independent trust-root check is
`tests/kernel/csr_check.py --check FILE --require-kernel`, which invokes
`build/kernel` and re-checks every CERT.

This suite requires `build/kernel` (the McTT trust root). It does not run in the
default CI shard.

    python3 tests/kernel/test_pc_selftest.py
"""
import os
import pathlib
import subprocess
import sys
import tempfile

BASE = pathlib.Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
KERNEL = BASE / "build" / "kernel"
CSR_CHECK = BASE / "tests" / "kernel" / "csr_check.py"
sys.path.insert(0, str(BASE / "tests" / "kernel"))
import csr_check  # noqa: E402

PASS = 0
FAIL = 0


def check(name, cond, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"[PASS] {name}" + (f"  {detail}" if detail else ""))
    else:
        FAIL += 1
        print(f"[FAIL] {name}  {detail}")
    return cond


def run(cmd, timeout=300):
    return subprocess.run([str(c) for c in cmd], cwd=BASE, capture_output=True,
                          text=True, timeout=timeout)


def main():
    if not COREC.exists():
        print(f"[FAIL] missing {COREC} (run build_selfhost_native.py)")
        return 1
    if not KERNEL.exists():
        print(f"[FAIL] missing {KERNEL}; this suite needs the McTT trust root")
        return 1
    fd, cpath = tempfile.mkstemp(prefix="pcselftest_", suffix=".csr")
    os.close(fd)
    os.unlink(cpath)
    try:
        p = run(["nice", "-n", "19", COREC, "pc-selftest", "-o", cpath])
        out = p.stdout + p.stderr
        check("PCS1 pc-selftest rc=0", p.returncode == 0, out[-400:])
        check("PCS2 ten obligations, all proved, certificates built",
              "total=10 proved=10 certs=10" in out and "kernel=checked" in out,
              out[-400:])
        check("PCS3 only the all-verified path emits receipts",
              "verified_receipts=fixpt,mutual" in out, out[-300:])
        check("PCS4 obligation kinds 7/10/16 observable",
              out.count("kind=7") >= 8 and out.count("kind=10") >= 1
              and out.count("kind=16") >= 1, out[-500:])
        lines = [ln for ln in out.splitlines() if ln.startswith("[pc-selftest] obligation=")]
        check("PCS5 ten obligation lines", len(lines) == 10,
              "\n".join(lines))

        req = run([sys.executable, CSR_CHECK, "--check", cpath, "--require-kernel"])
        rtxt = req.stdout + req.stderr
        check("PCS6 independent kernel check accepts every CERT",
              req.returncode == 0 and "proved=10" in rtxt and "certs=10" in rtxt
              and "checked=10" in rtxt and "trust=kernel ok" in rtxt, rtxt[-500:])

        dump = run([sys.executable, CSR_CHECK, "--dump", cpath])
        rows = [ln for ln in dump.stdout.splitlines() if ln.startswith("vc ")]
        check("PCS7 dump: 10 VCs, 8×kind7 + kind10 + kind16",
              len(rows) == 10
              and sum(1 for ln in rows if " kind=7 " in ln) == 8
              and sum(1 for ln in rows if " kind=10 " in ln) == 1
              and sum(1 for ln in rows if " kind=16 " in ln) == 1,
              "\n".join(rows))
        check("PCS8 all dump rows result=proved and encoding=mctt",
              all("result=proved" in ln and "encoding=mctt" in ln for ln in rows),
              "\n".join(rows))

        can = run([sys.executable, CSR_CHECK, "--canonical", cpath])
        check("PCS9 canonical round-trip", can.returncode == 0,
              (can.stdout + can.stderr)[-300:])

        model = csr_check.parse(pathlib.Path(cpath).read_bytes())
        bad = []
        for i, o in enumerate(model["obligs"]):
            prov = model["provs"][o["provenance"]]
            gen = model["strs"][prov["generator_name_idx"]]
            if "pc-selftest[" not in gen or "kernel-checked" not in gen:
                bad.append(f"vc {i} gen={gen}")
            if o["kind"] not in (7, 10, 16):
                bad.append(f"vc {i} kind={o['kind']}")
        check("PCS10 PROV generator identifies pc-selftest obligations",
              not bad, "\n".join(bad))
        labels = " ".join(model["strs"][model["provs"][o["provenance"]]["generator_name_idx"]]
                          for o in model["obligs"])
        required = ["fixpt.carrier", "fixpt.order", "fixpt.operator",
                    "fixpt.monotone", "fixpt.fixpoint", "mutual.arity",
                    "mutual.joint", "mutual.unknown", "mutual.no_direction",
                    "mutual.coverage"]
        check("PCS11 all required obligations present", all(x in labels for x in required),
              labels)
        trsts = model["trsts"]
        tbad = []
        if len(trsts) != 1:
            tbad.append(f"trst_count={len(trsts)}")
        else:
            t = trsts[0]
            if t["kind"] != 1:
                tbad.append(f"kind={t['kind']}")
            if t["scope"] != 0:
                tbad.append(f"scope={t['scope']}")
            names = [model["strs"][t[k]] for k in
                     ("authority_name", "authority_version", "rationale", "policy")]
            if names[0] != "pc-finite-lattice-checker":
                tbad.append(f"authority={names[0]}")
            if names[1] != "1":
                tbad.append(f"version={names[1]}")
            if "finite {0,1} lattice" not in names[2]:
                tbad.append(f"rationale={names[2]}")
            if names[3] != "pc-selftest":
                tbad.append(f"policy={names[3]}")
        check("PCS12 TRST names the external finite-lattice trustee/reason/policy",
              not tbad, "\n".join(tbad))
        trust_edges = [d for d in model["deps"]
                       if d["target_kind"] == 1 and d["edge_kind"] == 2]
        check("PCS13 every pc-selftest obligation has a trust edge to TRST[0]",
              len(trust_edges) == 10
              and all(d["target"] == 0 for d in trust_edges)
              and len({d["source"] for d in trust_edges}) == 10,
              str(trust_edges))
    finally:
        for pth in (cpath,):
            try:
                os.unlink(pth)
            except FileNotFoundError:
                pass
    print(f"\n=== pc-selftest suite: {PASS}/{PASS + FAIL} passed ===")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
