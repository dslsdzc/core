#!/usr/bin/env python3
"""SMT stage 1: `corec vc-smt` directory and --single export modes.

Default mode: one self-contained vc-<i>.smt2 per exported VC, plus
manifest.tsv (vc/fn/kind/theory/file/status). Unsupported VCs appear only in the
manifest. `--single FILE` preserves the aggregate mode.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
PASSED = 0
FAILED = 0


def check(name, ok, detail=""):
    global PASSED, FAILED
    if ok:
        PASSED += 1
        print(f"[PASS] {name}")
    else:
        FAILED += 1
        print(f"[FAIL] {name}  {detail}")


def run(src, out, single=False):
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(src.lstrip("\n"))
        path = fh.name
    try:
        cmd = [str(COREC), "vc-smt", path]
        cmd += ["--single", str(out)] if single else ["-o", str(out)]
        return subprocess.run(cmd, cwd=BASE, capture_output=True, text=True,
                              timeout=120)
    finally:
        os.unlink(path)


def read(p):
    try:
        return Path(p).read_text()
    except FileNotFoundError:
        return ""


def manifest_rows(d):
    text = read(Path(d) / "manifest.tsv")
    lines = [ln for ln in text.splitlines() if ln]
    return lines[0] if lines else "", lines[1:]


def main():
    if not COREC.exists():
        print(f"[FAIL] missing {COREC} (run build_selfhost_native.py)")
        return 1

    ok_src = (
        "fn f(x: int, y: int, b: bool) -> int:\n"
        "    #check(x + 1 >= y)\n"
        "    #check(b ==> b)\n"
        "    #check(x == y)\n"
        "    #check(forall(i: int): i >= 0 ==> i + 1 > i)\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => true)\n"
        "    return x\n"
    )
    with tempfile.TemporaryDirectory() as td:
        d1 = Path(td) / "out1"
        p = run(ok_src, d1)
        check("默认模式 rc=0 并创建目录", p.returncode == 0 and d1.is_dir(),
              (p.stdout + p.stderr).strip())
        header, rows = manifest_rows(d1)
        check("manifest 六列表头",
              header == "vc\tfn\tkind\ttheory\tfile\tstatus", header)
        check("manifest 覆盖全部 VC", len(rows) == 5, str(rows))
        check("manifest 每行六列", all(len(r.split("\t")) == 6 for r in rows), str(rows))
        exported = [r.split("\t") for r in rows if r.split("\t")[5] == "exported"]
        unsupported = [r.split("\t") for r in rows if r.split("\t")[5] == "unsupported"]
        check("5 条全部可导出", len(exported) == 5 and not unsupported, str(rows))
        check("文件数量 = exported 数量", len(list(d1.glob("vc-*.smt2"))) == 5,
              str(sorted(x.name for x in d1.iterdir())))
        ok_files = True
        detail = []
        for row in exported:
            vc, fn, kind, theory, fname, status = row
            fp = d1 / fname
            text = read(fp)
            # Self-contained: own header, declarations, exactly one assert and
            # one check-sat; no other VC's named assertion or include.
            if not (fp.is_file() and text.startswith("; core-vc-smt v1")
                    and "(set-logic ALL)" in text
                    and "(declare-const v_f_" in text
                    and text.count("(assert (! (not ") == 1
                    and text.count("(check-sat)") == 1
                    and f":named vc{int(vc)}" in text
                    and text.count(":named vc") == 1
                    and "(include " not in text):
                ok_files = False
                detail.append(fname)
        check("每个文件独立自包含（单 assert/check-sat，无跨 VC 依赖）", ok_files, str(detail))
        check("文件名与 vc 编号一致",
              all((d1 / f"vc-{int(r[0])}.smt2").is_file() for r in exported),
              str([r[4] for r in exported]))

        # Determinism: same output directory and a fresh one.
        out2 = Path(td) / "out2"
        p2 = run(ok_src, out2)
        same = p2.returncode == 0
        for row in exported:
            fname = row[4]
            if read(d1 / fname) != read(out2 / fname):
                same = False
        check("两次目录输出逐字节一致", same)
        # Rerun into d1 should not leave stale files.
        (d1 / "vc-999.smt2").write_text("stale")
        p3 = run(ok_src, d1)
        check("重跑清理旧 vc-*.smt2（无 stale）",
              p3.returncode == 0 and not (d1 / "vc-999.smt2").exists())

        # Unsupported: manifest only, no fake file.
        bad_src = (
            "fn g(x: int, y: int) -> int:\n"
            "    #check(1.5 > 1.0)\n"
            "    #check(x * y == 0)\n"
            "    return x\n"
        )
        db = Path(td) / "bad"
        pb = run(bad_src, db)
        hb, rb = manifest_rows(db)
        check("unsupported 只出现在 manifest",
              pb.returncode == 0 and len(rb) == 2
              and all(r.split("\t")[5] == "unsupported" for r in rb)
              and all(r.split("\t")[4] == "-" for r in rb), str(rb))
        check("unsupported 不生成文件", len(list(db.glob("vc-*.smt2"))) == 0,
              str([x.name for x in db.iterdir()]))

        # Aggregated --single mode remains available.
        single = Path(td) / "all.smt2"
        ps = run(ok_src, single, single=True)
        ts = read(single)
        check("--single 聚合模式 rc=0", ps.returncode == 0 and single.is_file(),
              (ps.stdout + ps.stderr).strip())
        check("--single 每个 VC 一条 named assert + check-sat",
              ts.count("(assert (! (not ") == 5 and ts.count("(check-sat)") == 5,
              f"assert={ts.count('(assert')} sat={ts.count('(check-sat)')}")
        check("--single 保留 unsupported 注释",
              "; unsupported" in ts or "unsupported=" in ts, ts[-120:])

        # Empty source.
        de = Path(td) / "empty"
        pe = run("fn h() -> int:\n    return 0\n", de)
        he, re_ = manifest_rows(de)
        check("无 VC：manifest 只有表头、无文件",
              pe.returncode == 0 and re_ == [] and len(list(de.glob("vc-*.smt2"))) == 0,
              str(re_))

        # Missing outputs.
        with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
            fh.write("fn f() -> int:\n    return 0\n")
            path = fh.name
        try:
            pmiss = subprocess.run([str(COREC), "vc-smt", path],
                                   cwd=BASE, capture_output=True, text=True, timeout=120)
        finally:
            os.unlink(path)
        check("缺 -o/--single ⇒ rc=1", pmiss.returncode == 1, pmiss.stdout.strip())

        # Diagnostics abort before writing.
        dd = Path(td) / "diag"
        pd = run("fn f( -> int:\n    return 0\n", dd)
        check("语法错误 rc=1 且不创建目录", pd.returncode == 1 and not dd.exists(),
              pd.stdout.strip())

        # Read-only: only requested output directories/files in td.
        allowed = {"out1", "out2", "bad", "empty", "all.smt2"}
        names = {x.name for x in Path(td).iterdir()}
        check("临时目录只出现请求的输出", names == allowed, str(sorted(names)))

    print(f"=== vc-smt suite: {PASSED}/{PASSED + FAILED} passed ===")
    return 0 if FAILED == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
