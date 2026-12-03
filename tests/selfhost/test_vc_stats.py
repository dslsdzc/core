#!/usr/bin/env python3
"""SMT stage 0: `corec vc-stats` theory classification.

Read-only reporting over existing spec VCs. Asserts the command runs the normal
frontend, emits one line per VC plus a summary, and classifies the supported
fragments without changing diagnostics/artifacts.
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


def run(src, args=None):
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(src.lstrip("\n"))
        path = fh.name
    try:
        cmd = [str(COREC), "vc-stats", path]
        if args:
            cmd += args
        return subprocess.run(cmd, cwd=BASE, capture_output=True, text=True,
                              timeout=120)
    finally:
        os.unlink(path)


def stat_lines(proc):
    return [ln for ln in proc.stdout.splitlines() if ln.startswith("[vc-stats]")]


def field(line, key):
    for tok in line.split():
        if tok.startswith(key + "="):
            return tok[len(key) + 1:]
    return None


def main():
    if not COREC.exists():
        print(f"[FAIL] missing {COREC} (run build_selfhost_native.py)")
        return 1

    # 1. Theory families + per-VC lines.
    src = (
        "fn f(x: int, y: int, b: bool) -> int:\n"
        "    #check(true && !false)\n"
        "    #check(1 + 2 == 3)\n"
        "    #check(x + 1 >= 0)\n"
        "    #check(1.5 + 2.5 > 3.0)\n"
        "    #check(forall(i: int): i >= 0 ==> i >= 0)\n"
        "    #check(x == y)\n"
        "    #check(\"a\" == \"a\")\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => true)\n"
        "    return x\n"
    )
    p = run(src)
    lines = stat_lines(p)
    check("vc-stats 正常前端 rc=0", p.returncode == 0, (p.stdout + p.stderr).strip())
    vc_lines = [ln for ln in lines if " vc " in ln and " total=" not in ln]
    summary = [ln for ln in lines if " total=" in ln]
    check("逐条 vc 行 + 一条 summary", len(vc_lines) == 8 and len(summary) == 1,
          f"vc={len(vc_lines)} summary={len(summary)}")
    if vc_lines and summary:
        s = summary[0]
        check("summary 总数/分项", field(s, "total") == "8"
              and field(s, "prop") == "1" and field(s, "euf") == "1"
              and field(s, "lia") == "3" and field(s, "lra") == "1"
              and field(s, "bv") == "0" and field(s, "array") == "0"
              and field(s, "quantifier") == "1" and field(s, "unsupported") == "1",
              s)
        check("Prop 行", field(vc_lines[0], "theory") == "Prop"
              and field(vc_lines[0], "reason") == "propositional", vc_lines[0])
        check("LIA 行", any(field(ln, "theory") == "LIA" for ln in vc_lines))
        check("LRA 行", any(field(ln, "theory") == "LRA" for ln in vc_lines))
        check("quantifier 行", any(field(ln, "theory") == "quantifier" for ln in vc_lines))
        check("EUF 行", any(field(ln, "theory") == "EUF" for ln in vc_lines))
        check("unsupported 行", any(field(ln, "theory") == "unsupported" for ln in vc_lines))
        check("行内带 fn/kind",
              all(field(ln, "fn") is not None and field(ln, "kind") is not None
                  for ln in vc_lines), vc_lines[0])

    # 2. No VCs -> total=0, still rc=0.
    p2 = run("fn f() -> int:\n    return 0\n")
    s2 = [ln for ln in stat_lines(p2) if " total=" in ln]
    check("无 VC 时 total=0", p2.returncode == 0 and len(s2) == 1
          and field(s2[0], "total") == "0", p2.stdout.strip())

    # 3. Diagnostics are not hidden: invalid source rc=1.
    p3 = run("fn f( -> int:\n    return 0\n")
    check("语法错误 rc=1", p3.returncode == 1, p3.stdout.strip())

    # 4. Deterministic output.
    p4 = run(src)
    check("两次输出一致", p.stdout == p4.stdout)

    # 5. Read-only: no ELF/ccr artifact next to the source.
    with tempfile.TemporaryDirectory() as td:
        path = Path(td) / "x.cr"
        path.write_text("fn f() -> int:\n    #check(1 == 1)\n    return 0\n")
        r = subprocess.run([str(COREC), "vc-stats", str(path)],
                           cwd=BASE, capture_output=True, text=True, timeout=120)
        leftovers = [p.name for p in Path(td).iterdir() if p.name != "x.cr"]
        check("vc-stats 只读（临时目录无产物）", r.returncode == 0 and leftovers == [],
              str(leftovers))

    print(f"=== vc-stats suite: {PASSED}/{PASSED + FAILED} passed ===")
    return 0 if FAILED == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
