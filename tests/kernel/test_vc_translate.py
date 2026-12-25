#!/usr/bin/env python3
"""V6 M3 (task-11): CSR1 binary `.csr` writer/loader/kernel-certificate tests.

Targeted suite; not part of default CI (needs `build/kernel`). The envelope-only
part is hooked into CI via `tests/selfhost/test_spec_grammar.py` group F. The
full McTT differential corpus needs the out-of-tree `~/mctt`, so it stays out of
CI (see tests/kernel/README.md).

    python3 tests/kernel/test_vc_translate.py
"""
import hashlib
import os
import pathlib
import struct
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
FAILED = []


def check(name, cond, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"[PASS] {name}" + (f"  {detail}" if detail else ""))
    else:
        FAIL += 1
        FAILED.append(name)
        print(f"[FAIL] {name}  {detail}")
    return cond


def run(cmd, timeout=300, env=None):
    return subprocess.run([str(c) for c in cmd], cwd=BASE, capture_output=True,
                          text=True, timeout=timeout, env=env)


def corec_csr(path):
    fd, cpath = tempfile.mkstemp(prefix="m3_", suffix=".csr")
    os.close(fd)
    os.unlink(cpath)
    p = run(["nice", "-n", "19", str(COREC), "check", path, "--csr-out", cpath])
    return p, cpath


def csr_check_cli(args):
    return run([sys.executable, str(CSR_CHECK)] + list(args))


def write_text(text, suffix):
    fd, path = tempfile.mkstemp(prefix="m3_", suffix=suffix)
    os.close(fd)
    pathlib.Path(path).write_text(text, encoding="utf-8")
    return path


def write_bytes(blob, suffix):
    fd, path = tempfile.mkstemp(prefix="m3_", suffix=suffix)
    os.close(fd)
    pathlib.Path(path).write_bytes(blob)
    return path


def load(path):
    data = pathlib.Path(path).read_bytes()
    model = csr_check.parse(data)
    model["payload"] = {tag: data[e["offset"]:e["offset"] + e["size"]]
                        for tag, e in model["entries"].items()}
    return data, model


FIXTURE = """\
fn enc(y: int) -> bool:
    #check(1 == 1)
    #check(2 + 2 == 4)
    #check(3 * 2 == 6)
    #ensure(1 == 1)
    return true

fn untr(x: int, b: int) -> bool:
    #check(x == x)
    #check(x > 0)
    #check(b != 0)
    #check(3 - 1 == 2)
    #check(1 / 0 == 2)
    #check(true && true)
    #check(1 != 2)
    #check(-1 == -1)
    return true
"""


def test_writer_and_loader():
    spath = write_text(FIXTURE, ".cr")
    p, cpath = corec_csr(spath)
    try:
        check("W1 corec check --csr-out rc=0", p.returncode == 0,
              (p.stdout + p.stderr).strip()[-200:])
        if not os.path.exists(cpath):
            check("W2 CSR1 文件存在", False, "missing")
            return None
        data, model = load(cpath)
        check("W2 CSR1 magic/version/header_size",
              data[:4] == b"CSR1" and model["header"]["version"] == 0x00010000
              and len(data) >= 80)
        check("W3 11 个必需 section + 目录有序",
              len(model["entries"]) == 11
              and list(model["entries"]) == sorted(model["entries"]))
        check("W4 body_digest 校验", True)  # parse already enforced it
        n = len(model["obligs"])
        proved = sum(1 for o in model["obligs"] if o["result"] == 1)
        unsup = sum(1 for o in model["obligs"] if o["result"] == 3)
        check("W5 12 条 OBLG；6 条 unsupported", n == 12 and unsup == 6,
              f"vcs={n} unsupported={unsup}")
        if KERNEL.exists():
            check("W6 内核可用时 6 条 proved + 6 条 CERT",
                  proved == 6 and len(model["certs"]) == 6,
                  f"proved={proved} certs={len(model['certs'])}")
        else:
            check("W6 内核缺失时 0 条 proved + 0 条 CERT（不伪造）",
                  proved == 0 and len(model["certs"]) == 0,
                  f"proved={proved} certs={len(model['certs'])}")
        check("W7 kind 映射（#check/#ensure）",
              model["obligs"][0]["kind"] == 0 and model["obligs"][3]["kind"] == 1)
        check("W8 computability/encoding/enforcement 默认值",
              all(o["computability"] == 0 and o["enforcement"] == 0
                  for o in model["obligs"])
              and all((o["encoding"] == 1) == (o["result"] == 3)
                      for o in model["obligs"]))
        check("W9 DEPS 假设边（#ensure 依赖同函数更早 #check）",
              model["obligs"][3]["dep_count"] == 3
              and model["obligs"][0]["dep_count"] == 0)
        check("W10 STRS 排序且可 UTF-8 解码", model["strs"] == sorted(model["strs"]))
        check("W11 CERT 绑定 VC/上下文/证据身份",
              all(c["obligation"] < n and c["proof"] for c in model["certs"]))
        # canonical + stub
        c = csr_check_cli(["--canonical", cpath])
        check("W12 canonical 读回逐字节同", c.returncode == 0,
              (c.stdout + c.stderr).strip())
        s = csr_check_cli(["--check", cpath, "--stub"])
        check("W13 桩模式明确非信任根",
              s.returncode == 0 and "verified=0" in s.stdout
              and "trust=stub-not-trust-root" in s.stdout,
              (s.stdout + s.stderr).strip())
        if KERNEL.exists():
            k = csr_check_cli(["--check", cpath, "--require-kernel"])
            check("W14 内核独立检查 6 张证书", k.returncode == 0
                  and "proved=6" in k.stdout and "checked=6" in k.stdout,
                  (k.stdout + k.stderr).strip())
            kb = hashlib.sha256(KERNEL.read_bytes()).digest()
            check("W15 kernel_build_id = SHA256(build/kernel)",
                  model["certs"][0]["kernel_build_id"] == kb)
        # determinism: same source path, two process runs
        p2, cpath2 = corec_csr(spath)
        same = pathlib.Path(cpath2).read_bytes() == data
        os.unlink(spath)
        os.unlink(cpath2)
        check("W16 确定性（同一源码路径两次逐字节同）", same)
        return cpath, data, model
    finally:
        pass


def tamper(data, model):
    def reject(name, blob, mode="--stub"):
        p = write_bytes(blob, ".csr")
        try:
            r = csr_check_cli(["--check", p, mode])
        finally:
            os.unlink(p)
        check(name, r.returncode == 1, (r.stdout + r.stderr).strip()[:160])

    def reject_canon(name, blob):
        p = write_bytes(blob, ".csr")
        try:
            r = csr_check_cli(["--canonical", p])
        finally:
            os.unlink(p)
        check(name, r.returncode == 1, (r.stdout + r.stderr).strip()[:160])

    b = bytearray(data)
    b[0] ^= 0xFF
    reject_canon("N1 magic 被篡改 ⇒ 拒收", bytes(b))
    b = bytearray(data)
    b[48] ^= 0xFF
    reject_canon("N2 body_digest 被篡改 ⇒ 拒收", bytes(b))
    reject_canon("N3 截断（少 8 字节）⇒ 拒收", data[:-8])
    b = bytearray(data)
    struct.pack_into("<I", b, 4, 0x00020000)
    reject_canon("N4 主版本漂移 ⇒ 拒收", bytes(b))
    b = bytearray(data)
    struct.pack_into("<I", b, 16, 1)
    reject_canon("N5 header flags 非零 ⇒ 拒收", bytes(b))
    # duplicate section tag: copy first tag onto second entry
    b = bytearray(data)
    i = 80 + 32
    b[i:i + 4] = bytes(data[80:84])
    reject_canon("N6 重复 section tag ⇒ 拒收", bytes(b))
    # unknown REQUIRED section
    b = bytearray(data)
    i = 80
    b[i:i + 4] = b"ZZZZ"
    reject_canon("N7 未知 REQUIRED section ⇒ 拒收", bytes(b))
    # proof digest byte flip
    cert = model["entries"][b"CERT"]
    b = bytearray(data)
    if cert["size"] > 0:
        b[cert["offset"] + 216] ^= 0xFF  # proof_digest field
    reject("N8 CERT proof_digest 被篡改 ⇒ 拒收", bytes(b), "--stub")
    # result/evidence contradiction on first proved VC
    oblg = model["entries"][b"OBLG"]
    proved = [i for i, o in enumerate(model["obligs"]) if o["result"] == 1]
    if proved:
        b = bytearray(data)
        i = proved[0]
        b[oblg["offset"] + i * 112 + 38] = 0  # result=unproven, evidence kept
        reject("N9 unproven 却带 CERT ⇒ 拒收", bytes(b), "--stub")


def test_build_sidecar():
    src = """\
fn add(a: int, b: int) -> int:
    #ensure(1 == 1)
    return a + b
"""
    spath = write_text(src, ".cr")
    out = pathlib.Path(write_text("", ".bin"))
    try:
        p = run(["nice", "-n", "19", str(COREC), "build", spath, "-o", out,
                 "--static", "-s"])
        csr = pathlib.Path(str(out) + ".csr")
        if p.returncode != 0 or not csr.exists():
            check("B1 build -s 产出 CSR1 二进制", False, f"rc={p.returncode}")
            return
        data, model = load(csr)
        # The build path carries the source VCs plus the M4 mapping/special
        # obligations; the exact count is not a contract, presence is.
        check("B1 build -s 产出 CSR1 二进制", data[:4] == b"CSR1"
              and len(model["obligs"]) >= 1)
        # build path carries the HDFG-annotated graph digest, not the check path
        prov = model["provs"][0]
        check("B2 PROV 携带图摘要（构建路径）",
              prov["graph_digest"] != b"\x00" * 32)
        kinds = [o["kind"] for o in model["obligs"]]
        check("B5 映射义务 kind=8/9 进入构建侧车", 8 in kinds and 9 in kinds,
              f"kinds={kinds}")
        mapping = [i for i, o in enumerate(model["obligs"]) if o["kind"] in (8, 9)]
        cert_map = {c["obligation"] for c in model["certs"]}
        check("B6 映射义务保持 unsupported 且无 CERT",
              all(model["obligs"][i]["result"] == 3 for i in mapping)
              and not (set(mapping) & cert_map),
              f"mapping={mapping} certs={sorted(cert_map)}")
        bad = []
        for i in mapping:
            p = model["provs"][model["obligs"][i]["provenance"]]
            gen = model["strs"][p["generator_name_idx"]]
            want_origin = 3 if model["obligs"][i]["kind"] == 9 else 2
            if "placement=PLACED" not in gen or "domain=cpu" not in gen:
                bad.append(f"vc {i} gen={gen}")
            if p["origin"] != want_origin or p["scope"] != 2:
                bad.append(f"vc {i} origin={p['origin']} scope={p['scope']}")
        check("B7 干净 placement 写入 PROV（origin/scope/cpu）",
              not bad and b"DIAG" not in model["entries"],
              "\n".join(bad) + f" sections={sorted(model['entries'])}")
        check("B3 构建侧车 canonical 可读回",
              csr_check_cli(["--canonical", str(csr)]).returncode == 0)
        if KERNEL.exists():
            check("B4 构建侧车内核证书检查",
                  csr_check_cli(["--check", str(csr), "--require-kernel"]).returncode == 0)
    finally:
        for pth in (spath, str(out), str(out) + ".csr", str(out) + ".ccr"):
            try:
                os.unlink(pth)
            except FileNotFoundError:
                pass


def test_build_sidecar_placement():
    src = """\
@[!executionDomain(gpu)]
fn add(a: int, b: int) -> int:
    return a + b
fn main() -> int:
    return add(1, 2)
"""
    spath = write_text(src, ".cr")
    out = pathlib.Path(write_text("", ".bin"))
    env = dict(os.environ)
    env["CORE_EXECUTION_DOMAINS"] = "gpu"
    try:
        p = run(["nice", "-n", "19", str(COREC), "build", spath, "-o", out,
                 "--static", "-s"], env=env)
        csr = pathlib.Path(str(out) + ".csr")
        if p.returncode != 0 or not csr.exists():
            check("P1 build -s 跨域 placement 产出 CSR1", False,
                  f"rc={p.returncode} {(p.stdout + p.stderr)[-200:]}")
            return
        data, model = load(csr)
        check("P1 build -s 跨域 placement 产出 CSR1", data[:4] == b"CSR1")
        check("P2 非最终 placement 增加 DIAG section",
              b"DIAG" in model["entries"] and len(model["entries"]) == 12,
              f"sections={sorted(model['entries'])}")
        check("P3 迁移 UNKNOWN 有 DIAG blocker",
              len(model["diags"]) >= 2
              and all(model["strs"][d["code"]] in ("PLACE-MIGRATION", "PLACE-BACKEND")
                      for d in model["diags"]),
              f"diags={[(model['strs'][d['code']], d['severity']) for d in model['diags']]}")
        bad = []
        for i, o in enumerate(model["obligs"]):
            if o["kind"] not in (8, 9):
                continue
            pv = model["provs"][o["provenance"]]
            gen = model["strs"][pv["generator_name_idx"]]
            if "domain=gpu" not in gen and "placement=UNKNOWN" not in gen:
                continue
            if "placement=UNKNOWN" not in gen or "migration_required=1" not in gen:
                bad.append(f"vc {i} gen={gen}")
            if o["result"] != 3:
                bad.append(f"vc {i} result={o['result']}")
        check("P4 PROV 保留 UNKNOWN/migration 且仍 unsupported", not bad,
              "\n".join(bad))
        check("P5 映射义务无 CERT", len(model["certs"]) == 0,
              f"certs={len(model['certs'])}")
        can = csr_check_cli(["--canonical", csr])
        check("P6 含 DIAG 的 canonical 读回", can.returncode == 0,
              (can.stdout + can.stderr).strip())
        stub = csr_check_cli(["--check", csr, "--stub"])
        check("P7 含 DIAG 的信封通过（非信任根）",
              stub.returncode == 0 and "verified=0" in stub.stdout,
              (stub.stdout + stub.stderr).strip())
    finally:
        for pth in (spath, str(out), str(out) + ".csr", str(out) + ".ccr"):
            try:
                os.unlink(pth)
            except FileNotFoundError:
                pass


def test_hdfg_identity_differs():
    # A check-mode sidecar has hdfg=pending; a build-mode sidecar has nodes#...
    # The graph digest therefore differs for the same VC. This pins that the
    # identity is not silently shared across the two phases.
    src = "fn f() -> bool:\n    #ensure(1 == 1)\n    return true\n"
    spath = write_text(src, ".cr")
    p, cpath = corec_csr(spath)
    try:
        d1, m1 = load(cpath)
    finally:
        os.unlink(cpath)
    out = pathlib.Path(write_text("", ".bin"))
    try:
        p = run(["nice", "-n", "19", str(COREC), "build", spath, "-o", out, "--static", "-s"])
        if p.returncode == 0 and pathlib.Path(str(out) + ".csr").exists():
            d2, m2 = load(str(out) + ".csr")
            check("H1 check/build 两相图身份不混同",
                  m1["provs"][0]["graph_digest"] != m2["provs"][0]["graph_digest"]
                  and m1["obligs"][0]["obligation_id"] != m2["obligs"][0]["obligation_id"])
        else:
            check("H1 check/build 两相图身份不混同", False, f"build rc={p.returncode}")
    finally:
        for pth in (spath, str(out), str(out) + ".csr", str(out) + ".ccr"):
            try:
                os.unlink(pth)
            except FileNotFoundError:
                pass


def main():
    if not COREC.exists():
        print(f"[FAIL] missing {COREC} (run build_selfhost_native.py)")
        return 1
    got = test_writer_and_loader()
    if got:
        cpath, data, model = got
        try:
            tamper(data, model)
        finally:
            os.unlink(cpath)
    test_build_sidecar()
    test_build_sidecar_placement()
    test_hdfg_identity_differs()
    print(f"\n=== CSR1 suite: {PASS}/{PASS + FAIL} passed ===")
    if FAILED:
        print("FAILED:", ", ".join(FAILED))
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
