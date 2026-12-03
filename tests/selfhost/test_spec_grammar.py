#!/usr/bin/env python3
"""阶段 6（验证内核正式接入）判定依据套件：**正式规约语法 `#check` / `#ensure`**。

覆盖 A-S（语料入仓 = `tests/spec/*.cr`；本套件**独立可跑**——不依赖预置状态，
所有产物落 `tempfile` 并清理；`cwd = 仓库根`（`--static` 构建要读 `src/runtime/rt.cr`，
**这是既有 cwd 依赖**：`rt.cr` 只按 cwd/exe 相对路径找，见 `main.cr:112-122`））：

  A. **语法面**（T2）：标注链解析 + 位置约束 + 形态错**全部响亮**
      正控 4（无注解 / 单条 / 多条 / 重复链**合法**）· 负控 11（`#` 后非 IDENT · 未知标签 ·
      缺 `(` · 未闭合 `)` · 空 `#check()` · 签名前 · body 后 · **常量假** · **撞名形态** ·
      **body 内两形**）——负控一律 **rc=1 + 零产物**
  B. **检查面**（T3）：正控 4（形参域 / `#ensure(result)` / 双条 / `#ensure(常量真)`）·
      负控 7（非 bool V05 · `#ensure(result)` V05 · **`#ensure` 常量假 V01** · **`result` 撞形参 V04** ·
      域外名 N01 · **表达式含调用 V06** · **重复链含假 V01**）
  C. **dump 通道**（T4，`--dump-vcs`）：三态齐全 + **红也列**（不静默省略）· 红 ⇒ 诊断 rc=1 ·
      **红的 line/col 与诊断自洽** · **源序确定** · **开关不改产物**（ELF+`.ccr` sha 同）·
      **冷/暖 dump 同** · **五分支可用** · **侧表键防串台**（两 impl 同名方法各带注解 ⇒ 互不干扰）
  D. **`.ccr` 零足迹三段式**（裁-S12）：**ELF 逐字节同** · **除 STR 外 7 段逐字节同** ·
      **STR Δ 恰为公式值** `Δ = Σ(4 + len(m))`（`m` = **注解独有词素**）+ **零 Δ 用例必须绿**
  E. **VC 提取契约**（M3 第一阶段，I6/S18）：独立编号（源序 `vc-N`）· 命题/上下文/假设/
      依赖/来源/图身份/状态/证据/结果字段 · `#ensure` 假设 = 同函数更早的 `#check` ·
      **黄色/红色不得呈现为已解除** · `tests/kernel/vc_stub_check.py` 桩检查器（非 McTT
      内核，只验信封/状态映射）+ 其负例突变自证
  F. **`.csr` 侧车通道**（m3-kernel 的 CSR1）：通道/确定性/canonical 读回/桩模式非信任根
  G. **循环规约**（M3 第二阶段）：默认 parser 接受循环头 `#invariant`/`#variant`，生成
      `kind=invariant|variant` + `site=loop@line:col` 的 VC；variant 必须 int（V07）；
      invariant 常量假 V01；注解只允许在循环体第一条语句之前；ELF/`.ccr` 足迹公式
  H. **量词/蕴含/old/result**（M3 第二阶段）：`forall`/`exists` 解析 + 局部绑定 + 类型检查
      + 有限实例化（bool 穷举；int 在 0..32 / -1..-32 采样，找到证人可证、找到反例可驳，
      其余保持 yellow）；`==>` 仅规约层、右结合；`old(expr)` 仅 `#ensure`
      （V08）；`match result:` 完成状态两臂骨架（Ok 绑定=返回型、Err 绑定=dyn，仅
      `#ensure`，V09）；普通表达式面仍拒收这些 spec-only 构造
  I. **调用点前置义务**（M3 第二阶段）：直接调用带 `#check` 的被调者时，按实参→形参
      替换生成一条调用者 `kind=check` VC（CSR1 OBLG kind=0）；source=调用点、
      graph=调用者、assumes=调用者的 `#check`；常量假 V01、常量真 green；
      实参含调用不触发 C1 的 V06；无前置条件不生成
  J. **逐路径后置条件**（M3 第二阶段）：`#ensure(match result: ...)` 按显式 return
      路径展开为独立 VC；normal return 选 Ok 臂，`return Err ...` 选 Err 臂；
      arm 绑定替换为实际返回值（Err payload 用 `E.Variant` 的实际表达式类型，
      不再恒 dyn）；source 指向 return 行；无 Err 返回不生成 Err 路径
  K. **隐式落空与传播 Err**（M3 第二阶段）：函数末尾可落空（unit）也算一条 Ok
      路径；`return f()` 把 f 的 `return Err ...` 变体作为额外 Err 路径（递归经过
      `return g()`，只接受闭 payload 表达式）
  L. **循环义务拆分与 for 局部上下文**：`#invariant` → init/preserve/exit，
      `#variant` → well_founded/decrease（CSR1 kind 2..6）；for 绑定变量在
      invariant 中以 loop-local 上下文可见（当前 dyn），并进入 dump ctx
  M. **@[spec] 证明函数与小战术**：`@[spec]` 分类为证明专用、不产 IR 运行时代码；
      `spec.name(...)` 仅证明上下文可调用；`#induct/#cases/#simp` 最小解析/绑定；
      不支持战术 V12、非证明上下文 V11、runtime 调用 V10；支持战术不冒充已证
  N. **后置条件路径条件**：if/else 与 while 内 return 记录分支谓词，写成
      `pathcond ==> arm` 的 VC 命题；match/for 等无法精确化的路径不加谓词、保持 open
  O. **match/for 路径条件**：字面量 match pattern 与 guard 转成谓词；for range
      转成 `lower <= x && x < upper` 并绑定循环变量上下文；绑定/wildcard 等
      无法精确化的 pattern 保持 open
  P. **#cases(bool) 战术**：仅 @[spec] + bool 形参 + 单一 #ensure；展开为
      P[b=false]/P[b=true] 两条 kind=ensure VC，两条都折叠真才 green；
      非 bool/非形参 V12，多 ensure/无 ensure 保持 open
  R. **#cases(enum) 战术**：仅 @[spec] + 全变体无 payload 的 enum 形参 + 单一
      #ensure；每个变体一条 kind=ensure VC（e→Variant），全 green 才算完成；
      payload 变体/非 enum V12，多 ensure 保持 open
  S. **#simp 闭合化简**：仅 @[spec] + 单一 #simp + 单一 #ensure；闭合真正常
      folding/内核证书，闭合假或非闭合保持 open（不报 V01、不重写、不伪造）

**`Δ` 公式的机制（判定依据注释，勿删）**：`src/compiler/lexer.cr` 的 `add_tok_str` 对**每个**
IDENT/关键字词素都调 `str_intern` —— **既有行为、非本次引入**；只出现在注解里的词素
（如 `#check(...)` 的 `check`）必然进 `.ccr` 的 STR 段。⇒ **逐字节全同不可达**，
可构造最强形 = 「ELF 同 + 除 STR 外逐段同 + STR Δ 恰好等于可算值（多一字节即红）」。
（这条判定依据在 T3 首轮**当场抓到实现自身的 `str_intern("result")` 泄漏**：两用例 Δ 凭空 +10B。）

**时长（本机实测，2026-09-17；机器有 swap 抖动 ⇒ 仅供参考）**：见 `main()` 末打印的
`PASS n/m` 与 `[time]` 行；挂 `selfhost-tests`（run.sh）时以实测值为准。
"""
import hashlib
import os
import re
import resource
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
SPEC = BASE / "tests" / "spec"

SEG_NAMES = {1: "STR", 2: "SYM", 3: "NOD", 4: "ENT", 5: "REG", 6: "EDG", 7: "TYPE", 8: "IFACE"}

_PASS = 0
_FAIL = 0
_FAILED = []


def _no_core_dump():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def check(name, cond, detail=""):
    global _PASS, _FAIL
    if cond:
        _PASS += 1
        print(f"[PASS] {name}" + (f"  {detail}" if detail else ""))
    else:
        _FAIL += 1
        _FAILED.append(name)
        print(f"[FAIL] {name}  {detail}")
    return cond


def run_corec(args, timeout=300):
    """统一入口：cwd=仓库根（既有 cwd 依赖）+ nice -n 19（硬性规则 6）。"""
    return subprocess.run(
        ["nice", "-n", "19", str(COREC)] + [str(a) for a in args],
        cwd=BASE, capture_output=True, text=True, timeout=timeout,
    )


def build(src_name, extra=(), out=None, timeout=300):
    """构建到临时路径；返回 (proc, out_path:Path)。调用方负责 cleanup。"""
    if out is None:
        fd, tmp = tempfile.mkstemp(prefix="spec_", suffix=".bin")
        os.close(fd)
        os.unlink(tmp)
        out = Path(tmp)
    out = Path(out)
    proc = run_corec(["build", SPEC / src_name, "-o", out, "--static"] + list(extra), timeout=timeout)
    return proc, out


def cleanup(*paths):
    for p in paths:
        for suffix in ("", ".ccr"):
            try:
                os.unlink(str(p) + suffix)
            except FileNotFoundError:
                pass


def diag_code(text):
    m = re.search(r"error\[([A-Z0-9]+)\]", text)
    return m.group(1) if m else None


# ─── A/B：rc + 诊断码 + **零产物** 三合一一例 ────────────────────────────────
def case(name, src_name, expect_rc, expect_code=None):
    proc, out = build(src_name)
    try:
        got = diag_code(proc.stdout + proc.stderr)
        if proc.returncode == 0:
            return check(name, expect_rc == 0, f"rc=0 code={got}")
        # 非零：必须匹配期望 rc + 码，且**不得有产物**
        ok = (proc.returncode == expect_rc) and (expect_code is None or got == expect_code)
        if ok and os.path.exists(out):
            ok = False
            detail = "拒绝却产出二进制（零产物判定依据失败）"
        else:
            detail = f"rc={proc.returncode}（期望 {expect_rc}）code={got}（期望 {expect_code or 'any'}）"
        return check(name, ok, detail)
    finally:
        cleanup(out)


def case_reject(name, src_name, expect_code=None):
    return case(name, src_name, 1, expect_code)


# ─── C：dump 通道 ────────────────────────────────────────────────────────────
def dump_lines(proc):
    return [l for l in (proc.stdout + proc.stderr).splitlines() if l.startswith("[vcs]")]


def check_dump():
    # C1 三态齐全 + 红也列（不静默省略）
    proc, out = build("t4_three_states.cr", extra=("--dump-vcs",))
    txt = proc.stdout + proc.stderr
    lines = dump_lines(proc)
    # 3 条声明级 VC（f 的 #check）+ main 调用 f(1) 的 3 条调用点 VC
    decl_rows = [l for l in lines if "fn=f " in l]
    call_rows = [l for l in lines if "fn=main " in l and "kind=check" in l]
    check("C1a dump 有 3 条声明 VC + 3 条调用点 VC",
          len(decl_rows) == 3 and len(call_rows) == 3,
          f"decl={len(decl_rows)} callsite={len(call_rows)}")
    check("C1b green 在列", any("status=green" in l for l in lines))
    check("C1c yellow 在列", any("status=yellow" in l for l in lines))
    check("C1d **red 在列（不静默省略）**", any("status=red" in l for l in lines))
    check("C1e 红 ⇒ 诊断通道 rc=1", proc.returncode == 1, f"rc={proc.returncode}")
    # C1f dump 的 line/col 与诊断自洽（**不比写死行号**：--static 会整体偏移）
    red = [l for l in lines if "status=red" in l]
    m_diag = re.search(r"--> (\d+):(\d+)", txt)
    m_dump = re.search(r"line=(\d+) col=(\d+)", red[0]) if red else None
    check("C1f 红的 line/col 与诊断自洽", bool(m_diag and m_dump and m_diag.groups() == m_dump.groups()),
          f"dump={m_dump.groups() if m_dump else None} diag={m_diag.groups() if m_diag else None}")
    cleanup(out)
    # C2 源序确定（两次逐字节同）
    p2, out2 = build("t4_three_states.cr", extra=("--dump-vcs",))
    check("C2 源序确定（两次 dump 逐字节同）",
          "\n".join(dump_lines(proc)) == "\n".join(dump_lines(p2)))
    cleanup(out2)
    # C3 开关不改产物（**只在绿/黄态可判**：红态 rc=1 无产物）
    run_corec(["clean-cache"])
    pa, outa = build("t4_yellow_only.cr")
    run_corec(["clean-cache"])
    pb, outb = build("t4_yellow_only.cr", extra=("--dump-vcs",))
    if outa.exists() and outb.exists():
        sa = hashlib.sha256(outa.read_bytes()).hexdigest()
        sb = hashlib.sha256(outb.read_bytes()).hexdigest()
        ca = hashlib.sha256(Path(str(outa) + ".ccr").read_bytes()).hexdigest() if Path(str(outa) + ".ccr").exists() else None
        cb = hashlib.sha256(Path(str(outb) + ".ccr").read_bytes()).hexdigest() if Path(str(outb) + ".ccr").exists() else None
        check("C3a 开关不改 ELF", sa == sb)
        check("C3b 开关不改 .ccr", ca is not None and ca == cb)
    else:
        check("C3 开关不改产物", False, f"缺产物 rc={pa.returncode}/{pb.returncode}")
    cleanup(outa, outb)
    # C4 冷/暖 dump 同
    run_corec(["clean-cache"])
    c1 = run_corec(["check", SPEC / "t4_three_states.cr", "--dump-vcs"])
    c2 = run_corec(["check", SPEC / "t4_three_states.cr", "--dump-vcs"])
    check("C4 冷/暖 dump 逐字节同", "\n".join(dump_lines(c1)) == "\n".join(dump_lines(c2)))
    # C5 五分支可用（check/ccr/cir/run；build 见 C1）
    for cmd in ("check", "ccr", "cir"):
        r = run_corec([cmd, SPEC / "t4_three_states.cr", "--dump-vcs"])
        check(f"C5 {cmd} 分支有 dump", "[vcs]" in (r.stdout + r.stderr))
    r = run_corec(["run", (SPEC / "t4_yellow_only.cr").read_text(), "--dump-vcs"])
    check("C5 run 分支有 dump", "[vcs]" in (r.stdout + r.stderr))
    # C6 侧表键防串台（两 impl 同名方法各带注解）
    rx, outx = build("t4_xtalk.cr", extra=("--dump-vcs",))
    lx = [l for l in dump_lines(rx) if "[vcs] vc" in l]
    check("C6a 同名方法不串台（rc=0，无伪 N01）", rx.returncode == 0, f"rc={rx.returncode}")
    check("C6b 两条各含自己的形参（alpha/beta）",
          len(lx) == 2 and all("status=yellow" in l for l in lx)
          and any("alpha" in l for l in lx) and any("beta" in l for l in lx),
          " | ".join(lx))
    cleanup(outx)


# ─── E：VC 提取契约（M3 第一阶段）────────────────────────────────────────────
# 编译侧数据源 = `--dump-vcs` 的 `[vcs]` 行（src/compiler/dump.cr::vcs_dump）。
# 本组只验信封和状态映射，不声称 McTT 内核验证：当前 VC 命题是 Core 规约表达式，
# src/kernel 的 McTT 项协议没有翻译层（也没有 bool/等式命题构造子），因此
# tests/kernel/vc_stub_check.py 是**接口桩**，不是信任根/求解器/内核。
VC_STUB = BASE / "tests" / "kernel" / "vc_stub_check.py"
CSR_CHECK = BASE / "tests" / "kernel" / "csr_check.py"


def vc_rows(lines):
    return [l for l in lines if "[vcs] vc " in l]


def vc_field(row, key):
    """Read a no-space field from a VC row. `expr`/`ctx` are not queried here."""
    m = re.search(r"(?:^|\s)" + re.escape(key) + r"=(\S+)", row)
    return m.group(1) if m else ""


def run_vc_check(source):
    """Run `corec check --dump-vcs` on a temp V6 source; return (proc, vcs lines)."""
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(source.lstrip("\n"))
        path = fh.name
    try:
        proc = run_corec(["check", path, "--dump-vcs"])
        return proc, dump_lines(proc)
    finally:
        os.unlink(path)


def run_vc_stub(dump_text):
    with tempfile.NamedTemporaryFile("w", suffix=".vcs", delete=False) as fh:
        fh.write(dump_text)
        path = fh.name
    try:
        return subprocess.run(
            [sys.executable, str(VC_STUB), path],
            cwd=BASE, capture_output=True, text=True, timeout=60,
        )
    finally:
        os.unlink(path)


def check_vc_extract():
    # E1 基本形状：#check → 前置 VC，#ensure → 后置 VC
    proc, lines = run_vc_check(
        "fn divide(a: int, b: int) -> int:\n"
        "    #check(b != 0)\n"
        "    #ensure(a == a)\n"
        "    return a / b\n"
    )
    rows = vc_rows(lines)
    check("E1a #check/#ensure 生成两条 VC", proc.returncode == 0 and len(rows) == 2,
          f"rc={proc.returncode} rows={len(rows)}")
    check("E1b schema 标记", any(l.strip() == "[vcs] schema=core-vc-v1" for l in lines))
    check("E1c count 与行数一致", any(l.strip() == "[vcs] count=2" for l in lines))
    if len(rows) == 2:
        r0, r1 = rows
        check("E1d 独立编号 vc-0/vc-1",
              vc_field(r0, "id") == "vc-0" and vc_field(r1, "id") == "vc-1",
              f"{vc_field(r0, 'id')}/{vc_field(r1, 'id')}")
        check("E1e 上下文含形参及类型",
              "ctx=(a:int,b:int)" in r0 and "ctx=(a:int,b:int)" in r1,
              f"{vc_field(r0, 'ctx')}/{vc_field(r1, 'ctx')}")
        check("E1f #ensure 假设 = 同函数更早的 #check",
              vc_field(r0, "assumes") == "-" and vc_field(r1, "assumes") == "vc-0",
              f"{vc_field(r0, 'assumes')}/{vc_field(r1, 'assumes')}")
        line, col = vc_field(r0, "line"), vc_field(r0, "col")
        src = re.search(r"\ssource=(\S+)", r0)
        check("E1g 来源 = 文件:行:列（与 line/col 自洽）",
              bool(src and src.group(1).endswith(f":{line}:{col}")),
              src.group(1) if src else "missing source")
        check("E1h 图身份 = 声明身份 fn#…/fi#…", 
              bool(re.search(r"\sgraph=fn#\d+/fi#\d+", r0)),
              vc_field(r0, "graph"))
        check("E1i HDFG 状态显式 pending（不冒充已建图）",
              vc_field(r0, "hdfg") == "pending")
        check("E1j 未证 ⇒ proof=none result=open",
              vc_field(r0, "proof") == "none" and vc_field(r0, "result") == "open")

    # E2 三态映射：常量真 = 折叠解除；变量条件 = 未证
    proc2, lines2 = run_vc_check(
        "fn f(x: int) -> bool:\n"
        "    #check(1 == 1)\n"
        "    #check(x > 0)\n"
        "    return true\n"
    )
    rows2 = vc_rows(lines2)
    check("E2a 两条 VC", proc2.returncode == 0 and len(rows2) == 2, f"rc={proc2.returncode}")
    if len(rows2) == 2:
        check("E2b 常量真 ⇒ green/proof=fold/result=discharged",
              "status=green" in rows2[0] and vc_field(rows2[0], "proof") == "fold"
              and vc_field(rows2[0], "result") == "discharged", rows2[0])
        check("E2c 变量条件 ⇒ yellow/proof=none/result=open",
              "status=yellow" in rows2[1] and vc_field(rows2[1], "proof") == "none"
              and vc_field(rows2[1], "result") == "open", rows2[1])

    # E3 红色仍列出（诊断 rc=1 之外，dump 不静默省略）
    proc3, lines3 = run_vc_check(
        "fn f() -> int:\n"
        "    #check(1 == 2)\n"
        "    return 0\n"
    )
    rows3 = vc_rows(lines3)
    check("E3a 常量假 ⇒ rc=1", proc3.returncode == 1, f"rc={proc3.returncode}")
    check("E3b 红 VC 仍列出且 proof=none/result=rejected",
          len(rows3) == 1 and "status=red" in rows3[0]
          and vc_field(rows3[0], "proof") == "none"
          and vc_field(rows3[0], "result") == "rejected",
          " | ".join(rows3))

    # E4 编号跨函数全局递增，上下文按函数取（不串台）
    proc4, lines4 = run_vc_check(
        "fn a(x: int) -> bool:\n"
        "    #check(x > 0)\n"
        "    return true\n"
        "\n"
        "fn b(flag: bool) -> bool:\n"
        "    #ensure(flag)\n"
        "    return flag\n"
    )
    rows4 = vc_rows(lines4)
    check("E4a 两函数各一条 VC", proc4.returncode == 0 and len(rows4) == 2,
          f"rc={proc4.returncode} rows={len(rows4)}")
    if len(rows4) == 2:
        check("E4b 编号跨函数连续（vc-0/vc-1）",
              vc_field(rows4[0], "id") == "vc-0" and vc_field(rows4[1], "id") == "vc-1")
        check("E4c 上下文不串台（x:int / flag:bool）",
              "ctx=(x:int)" in rows4[0] and "ctx=(flag:bool)" in rows4[1],
              f"{vc_field(rows4[0], 'ctx')}/{vc_field(rows4[1], 'ctx')}")
        check("E4d #ensure 不跨函数取假设",
              vc_field(rows4[1], "assumes") == "-", vc_field(rows4[1], "assumes"))

    # E5 桩检查器接受契约输出
    ok = run_vc_stub("\n".join(lines) + "\n")
    check("E5 桩检查器接受合法 VC 信封", ok.returncode == 0,
          (ok.stdout + ok.stderr).strip())

    # E6 桩检查器拒绝「未证冒充已解除」：yellow 行改 proof=fold/result=discharged
    if len(rows) == 2:
        bad = lines[:]
        idx = bad.index(rows[0])
        bad[idx] = rows[0].replace("proof=none result=open", "proof=fold result=discharged")
        r = run_vc_stub("\n".join(bad) + "\n")
        check("E6 桩拒绝未证冒充已解除（突变自证）", r.returncode == 1,
              (r.stdout + r.stderr).strip())

    # E7 桩检查器拒绝「green 缺折叠证据」
    if len(rows2) == 2:
        bad2 = lines2[:]
        idx2 = bad2.index(rows2[0])
        bad2[idx2] = rows2[0].replace("proof=fold result=discharged", "proof=none result=open")
        r2 = run_vc_stub("\n".join(bad2) + "\n")
        check("E7 桩拒绝 green 缺证据（突变自证）", r2.returncode == 1,
              (r2.stdout + r2.stderr).strip())

    # E8 桩检查器拒绝版本漂移
    drifted = [re.sub(r"schema=core-vc-v1", "schema=core-vc-v0", l) for l in lines]
    r3 = run_vc_stub("\n".join(drifted) + "\n")
    check("E8 桩拒绝 schema 版本漂移（突变自证）", r3.returncode == 1,
          (r3.stdout + r3.stderr).strip())


# ─── F：`.csr` 侧车通道（M3 第一阶段；CI 只跑信封/读回，不跑内核）────────────
# 内核证书检查走 `tests/kernel/csr_check.py` 的 kernel 模式，需要 build/kernel
# （由 build_kernel.py 构建，不在 build_selfhost_native.py 清单内），因此本组只
# 固定：通道可用、确定性、canonical 读回、桩模式明确“非信任根”（verified=0）。
def csr_lines(proc):
    return [l for l in (proc.stdout + proc.stderr).splitlines() if l.startswith("[csr]")]


def run_csr_check(args):
    return subprocess.run(
        [sys.executable, str(CSR_CHECK)] + [str(a) for a in args],
        cwd=BASE, capture_output=True, text=True, timeout=120,
    )


def check_csr_channel():
    """F：CSR1 二进制 sidecar（80B header + section 目录 + 必需 section + 读回）。

    CI 只跑信封/确定性/canonical/桩模式；证书的内核检查在 tests/kernel/
    test_vc_translate.py（需要 build/kernel，不在默认 CI 构建）。
    """
    src = (
        "fn f(x: int) -> bool:\n"
        "    #check(1 == 1)\n"
        "    #check(2 + 2 == 4)\n"
        "    #check(x > 0)\n"
        "    return true\n"
    )
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(src)
        path = fh.name
    fd, cpath = tempfile.mkstemp(prefix="csr1_", suffix=".csr")
    os.close(fd)
    os.unlink(cpath)
    fd2, cpath2 = tempfile.mkstemp(prefix="csr1b_", suffix=".csr")
    os.close(fd2)
    os.unlink(cpath2)
    try:
        p1 = run_corec(["check", path, "--csr-out", cpath])
        p2 = run_corec(["check", path, "--csr-out", cpath2])
        data = Path(cpath).read_bytes() if os.path.exists(cpath) else b""
        data2 = Path(cpath2).read_bytes() if os.path.exists(cpath2) else b""
        check("F1 CSR1 二进制通道（rc/magic/80B header）",
              p1.returncode == 0 and data[:4] == b"CSR1"
              and int.from_bytes(data[8:12], "little") == 80,
              f"rc={p1.returncode} len={len(data)} magic={data[:4]!r}")
        check("F2 CSR1 确定性（两次逐字节同）", data == data2 and len(data) > 0)
        d = run_csr_check(["--dump", cpath])
        out = d.stdout
        check("F3 必需 section 目录齐全（11 段）",
              d.returncode == 0 and all(f"section {t} " in out for t in
              ("CERT", "CTXT", "DEPS", "META", "OBLG", "PROV", "STRS",
               "SYMB", "TERM", "TRST", "TYPE")),
              (d.stdout + d.stderr).strip())
        check("F4 OBLG 四态/可计算性/策略字段可观察",
              d.returncode == 0 and "computability=not_applicable" in out
              and "enforcement=advisory" in out and "encoding=mctt" in out
              and "result=unsupported" in out,
              out.splitlines()[-1] if out.splitlines() else "")
        c = run_csr_check(["--canonical", cpath])
        check("F5 CSR1 canonical 读回逐字节同", c.returncode == 0,
              (c.stdout + c.stderr).strip())
        k = run_csr_check(["--check", cpath, "--stub"])
        check("F6 桩模式信封校验并明确非信任根",
              k.returncode == 0 and "verified=0" in k.stdout
              and "trust=stub-not-trust-root" in k.stdout,
              (k.stdout + k.stderr).strip())
        bad = bytearray(data)
        if len(bad) > 0:
            bad[0] ^= 0xFF
        fd3, badpath = tempfile.mkstemp(prefix="csr1bad_", suffix=".csr")
        os.close(fd3)
        Path(badpath).write_bytes(bytes(bad))
        try:
            r = run_csr_check(["--canonical", badpath])
            check("F7 损坏文件拒收（magic/body_digest 负例）", r.returncode == 1,
                  (r.stdout + r.stderr).strip())
        finally:
            os.unlink(badpath)
    finally:
        os.unlink(path)
        for p in (cpath, cpath2):
            if os.path.exists(p):
                os.unlink(p)


# ─── G：循环规约 #invariant / #variant（M3 第二阶段）────────────────────────
def build_temp_source(source):
    """Build a temp V6 source to a temp ELF; return (proc, src, out)."""
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(source.lstrip("\n"))
        src = fh.name
    fd, out = tempfile.mkstemp(prefix="vc_loop_")
    os.close(fd)
    os.unlink(out)
    proc = run_corec(["build", src, "-o", out, "--static"])
    return proc, src, out


def check_loop_specs():
    # G1 循环头两条注解 → invariant/variant VC，带 loop site
    proc, lines = run_vc_check(
        "fn sum(n: int) -> int:\n"
        "    i : ., mut = 0\n"
        "    loop:\n"
        "        #invariant(i >= 0)\n"
        "        #variant(n - i)\n"
        "        if i >= n:\n"
        "            break\n"
        "        i += 1\n"
        "    return i\n"
    )
    rows = vc_rows(lines)
    check("G1a #invariant 拆 3 条 + #variant 拆 2 条（共 5 条 VC）",
          proc.returncode == 0 and len(rows) == 5,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 5:
        kinds = [vc_field(r, "kind") for r in rows]
        check("G1b kind 拆分 invariant_init/preserve/exit + variant_well_founded/decrease",
              kinds == ["invariant_init", "invariant_preserve", "invariant_exit",
                        "variant_well_founded", "variant_decrease"],
              str(kinds))
        check("G1c 五条 site=loop@3:<col>",
              all(re.search(r"\ssite=loop@3:\d+", r) for r in rows),
              " | ".join(vc_field(r, "site") for r in rows))
        check("G1d 循环 VC 上下文仍带函数形参",
              all("ctx=(n:int)" in r for r in rows),
              str([vc_field(r, "ctx") for r in rows]))
        check("G1e 未证 → yellow/proof=none/result=open",
              all("status=yellow" in r and vc_field(r, "proof") == "none"
                  and vc_field(r, "result") == "open" for r in rows))

    # G2 常量假 invariant 是硬错（V01，red）
    proc2, lines2 = run_vc_check(
        "fn f() -> int:\n"
        "    loop:\n"
        "        #invariant(1 == 2)\n"
        "        break\n"
        "    return 0\n"
    )
    rows2 = vc_rows(lines2)
    check("G2a invariant 常量假 → rc=1 + V01",
          proc2.returncode == 1 and "error[V01]" in (proc2.stdout + proc2.stderr))
    check("G2b 三条 invariant 子义务都仍列出且 result=rejected",
          len(rows2) == 3
          and all("kind=invariant_" in r and "status=red" in r
                  and vc_field(r, "result") == "rejected" for r in rows2),
          " | ".join(rows2))

    # G3 variant 必须是 int（V07）
    proc3, lines3 = run_vc_check(
        "fn f(flag: bool) -> int:\n"
        "    loop:\n"
        "        #variant(flag)\n"
        "        break\n"
        "    return 0\n"
    )
    rows3 = vc_rows(lines3)
    check("G3a variant 非 int → rc=1 + V07",
          proc3.returncode == 1 and "error[V07]" in (proc3.stdout + proc3.stderr),
          f"rc={proc3.returncode}")
    check("G3b 两条 variant 子义务都仍列出",
          len(rows3) == 2 and all("kind=variant_" in r and "status=red" in r
                                  and vc_field(r, "result") == "rejected" for r in rows3),
          " | ".join(rows3))

    # G4 注解必须在循环体第一条语句之前
    proc4, _ = run_vc_check(
        "fn f() -> int:\n"
        "    loop:\n"
        "        x := 1\n"
        "        #invariant(x > 0)\n"
        "        break\n"
        "    return 0\n"
    )
    check("G4 循环体中段 #invariant 仍拒收（rc=1）", proc4.returncode == 1,
          f"rc={proc4.returncode}")

    # G5 循环头不接受 #check（只接受 invariant/variant；V02）
    proc5, _ = run_vc_check(
        "fn f() -> int:\n"
        "    loop:\n"
        "        #check(1 == 1)\n"
        "        break\n"
        "    return 0\n"
    )
    check("G5 循环头 #check 拒收（V02）",
          proc5.returncode == 1 and "error[V02]" in (proc5.stdout + proc5.stderr),
          f"rc={proc5.returncode}")

    # G6 while / for 体同样接受循环注解
    proc6, lines6 = run_vc_check(
        "fn w(n: int) -> int:\n"
        "    i : ., mut = 0\n"
        "    while i < n:\n"
        "        #invariant(i >= 0)\n"
        "        i += 1\n"
        "    return i\n"
    )
    check("G6 while 体 invariant 拆成三条",
          proc6.returncode == 0 and len(vc_rows(lines6)) == 3,
          f"rc={proc6.returncode}")

    # G7 循环注解的产物足迹：ELF 逐字节同；.ccr 仅 STR 增加注解词素
    plain = (
        "fn sum(n: int) -> int:\n"
        "    i : ., mut = 0\n"
        "    loop:\n"
        "        if i >= n:\n"
        "            break\n"
        "        i += 1\n"
        "    return i\n"
    )
    annot = (
        "fn sum(n: int) -> int:\n"
        "    i : ., mut = 0\n"
        "    loop:\n"
        "        #invariant(i >= 0)\n"
        "        #variant(n - i)\n"
        "        if i >= n:\n"
        "            break\n"
        "        i += 1\n"
        "    return i\n"
    )
    pa, sa, oa = build_temp_source(plain)
    pb, sb, ob = build_temp_source(annot)
    try:
        if pa.returncode == 0 and pb.returncode == 0:
            check("G7a 循环注解不改 ELF（逐字节同）",
                  hashlib.sha256(Path(oa).read_bytes()).hexdigest()
                  == hashlib.sha256(Path(ob).read_bytes()).hexdigest())
            ca = ccr_segments(str(oa) + ".ccr")
            cb = ccr_segments(str(ob) + ".ccr")
            diff = [k for k in ca if ca[k][1] != cb[k][1]]
            check("G7b 除 STR 外 7 段逐字节同", diff in ([], ["STR"]), f"变化段={diff}")
            delta = cb["STR"][1] - ca["STR"][1]
            want = 4 + len("invariant") + 4 + len("variant")
            check(f"G7c STR Δ={delta}（期望 {want}）", delta == want)
        else:
            check("G7 循环注解产物足迹", False,
                  f"build rc={pa.returncode}/{pb.returncode}")
    finally:
        for p in (sa, sb, oa, ob):
            for suffix in ("", ".ccr"):
                try:
                    os.unlink(str(p) + suffix)
                except FileNotFoundError:
                    pass

    # G8 循环 VC 进 CSR1 sidecar：invariant→kind 2，variant→kind 5；
    # 未证项必须 result=unsupported，且桩只验信封（verified=0）
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(
            "fn sum(n: int) -> int:\n"
            "    i : ., mut = 0\n"
            "    loop:\n"
            "        #invariant(i >= 0)\n"
            "        #variant(n - i)\n"
            "        if i >= n:\n"
            "            break\n"
            "        i += 1\n"
            "    return i\n"
        )
        src8 = fh.name
    fd, csr8 = tempfile.mkstemp(prefix="vc_loop_", suffix=".csr")
    os.close(fd)
    os.unlink(csr8)
    try:
        p8 = run_corec(["check", src8, "--csr-out", csr8])
        dump8 = run_csr_check(["--dump", csr8])
        check("G8a CSR1 sidecar 生成成功", p8.returncode == 0 and dump8.returncode == 0,
              f"rc={p8.returncode}/{dump8.returncode}")
        kinds8 = set(int(m.group(1)) for m in
                     re.finditer(r"^vc \d+ kind=(\d+) ", dump8.stdout, re.M))
        check("G8b 五个 CSR1 OBLG kind = {2,3,4,5,6}",
              kinds8 == {2, 3, 4, 5, 6}, str(sorted(kinds8)))
        check("G8c 五条未证循环义务不冒充：result=unsupported",
              dump8.stdout.count("result=unsupported") == 5, dump8.stdout.strip())
        stub8 = run_csr_check(["--check", csr8, "--stub"])
        check("G8d 桩信封校验且明确非信任根",
              stub8.returncode == 0 and "verified=0" in stub8.stdout
              and "trust=stub-not-trust-root" in stub8.stdout,
              (stub8.stdout + stub8.stderr).strip())
    finally:
        for p in (src8, csr8):
            try:
                os.unlink(p)
            except FileNotFoundError:
                pass


# ─── H：量词/蕴含/old（M3 第二阶段）───────────────────────────────────────
def check_quantified_specs():
    # H1 forall + ==>；exists；old
    proc, lines = run_vc_check(
        "fn f(x: int) -> bool:\n"
        "    #check(forall(i: int): i >= 0 ==> i >= 0)\n"
        "    #ensure(exists(j: int): j == j)\n"
        "    #ensure(old(x) == x)\n"
        "    return true\n"
    )
    rows = vc_rows(lines)
    check("H1a forall/exists/old/==> 默认面接受（rc=0，三条 VC）",
          proc.returncode == 0 and len(rows) == 3,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 3:
        check("H1b forall + ==> 文本",
              "forall i:int." in rows[0] and "==>" in rows[0], rows[0])
        check("H1c exists 文本",
              "exists j:int." in rows[1], rows[1])
        check("H1d old(expr) 文本",
              "old(x)" in rows[2], rows[2])
        check("H1e int forall/old 保持未证，exists 有证人则解除",
              "status=yellow" in rows[0] and vc_field(rows[0], "result") == "open"
              and "status=green" in rows[1] and vc_field(rows[1], "result") == "discharged"
              and "status=yellow" in rows[2] and vc_field(rows[2], "result") == "open",
              f"{rows[0]} | {rows[1]} | {rows[2]}")

    # H2 蕴含右结合
    proc2, lines2 = run_vc_check(
        "fn f(a: bool, b: bool, c: bool) -> bool:\n"
        "    #ensure(a ==> b ==> c)\n"
        "    return true\n"
    )
    rows2 = vc_rows(lines2)
    check("H2 ==> 右结合（a ==> (b ==> c)）",
          len(rows2) == 1 and "(a ==> (b ==> c))" in rows2[0], " | ".join(rows2))

    # H3 量词体必须是 bool（V05）
    proc3, lines3 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(forall(i: int): i)\n"
        "    return true\n"
    )
    rows3 = vc_rows(lines3)
    check("H3a 量词体非 bool → rc=1 + V05",
          proc3.returncode == 1 and "error[V05]" in (proc3.stdout + proc3.stderr))
    check("H3b 量词体非 bool → 红色 VC",
          len(rows3) == 1 and "status=red" in rows3[0], " | ".join(rows3))

    # H4 蕴含两侧必须是 bool（V05）
    proc4, lines4 = run_vc_check(
        "fn f(a: int, b: bool) -> bool:\n"
        "    #check(a ==> b)\n"
        "    return true\n"
    )
    rows4 = vc_rows(lines4)
    check("H4a 蕴含非 bool 操作数 → rc=1 + V05",
          proc4.returncode == 1 and "error[V05]" in (proc4.stdout + proc4.stderr))
    check("H4b 蕴含非 bool → 红色 VC",
          len(rows4) == 1 and "status=red" in rows4[0], " | ".join(rows4))

    # H5 old 只在 #ensure（V08）
    proc5, _ = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #check(old(a) == a)\n"
        "    return a\n"
    )
    check("H5 old 在 #check 中拒收（V08）",
          proc5.returncode == 1 and "error[V08]" in (proc5.stdout + proc5.stderr))

    # H6 ==> 仍是 spec-only：普通表达式面拒收
    proc6, _ = run_vc_check(
        "fn f(a: bool, b: bool) -> bool:\n"
        "    return a ==> b\n"
    )
    check("H6 ==> 在普通表达式中仍拒收（rc=1）", proc6.returncode == 1,
          f"rc={proc6.returncode}")

    # H7 forall 仍是 spec-only：普通表达式面拒收
    proc7, _ = run_vc_check(
        "fn f() -> bool:\n"
        "    return forall(i: int): i >= 0\n"
    )
    check("H7 forall 在普通表达式中仍拒收（rc=1）", proc7.returncode == 1,
          f"rc={proc7.returncode}")

    # H8 result 完成状态：Ok/Err 两臂都检查；Ok 绑定 = 声明返回型
    proc8, lines8 = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(value) => value == value | Err(e) => true)\n"
        "    return a\n"
    )
    rows8 = vc_rows(lines8)
    check("H8a match result 完成状态骨架接受（rc=0）",
          proc8.returncode == 0 and len(rows8) == 1,
          f"rc={proc8.returncode} rows={len(rows8)}")
    if len(rows8) == 1:
        check("H8b kind=ensure 且仍为未证",
              "kind=ensure" in rows8[0] and "status=yellow" in rows8[0],
              rows8[0])
        check("H8c 正常 return 路径选 Ok 臂并替换绑定（a == a）",
              "expr=(a == a)" in rows8[0], rows8[0])
        check("H8d 上下文含函数形参", "ctx=(a:int)" in rows8[0], rows8[0])

    # H9 match result 只在 #ensure（V09）
    proc9, _ = run_vc_check(
        "fn f(a: int) -> bool:\n"
        "    #check(match result: | Ok(value) => value == value | Err(e) => true)\n"
        "    return true\n"
    )
    check("H9 match result 在 #check 中拒收（V09）",
          proc9.returncode == 1 and "error[V09]" in (proc9.stdout + proc9.stderr),
          f"rc={proc9.returncode}")

    # H10 任一臂非 bool（V05）
    proc10, _ = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(value) => value | Err(e) => true)\n"
        "    return a\n"
    )
    check("H10 result match 非 bool 臂拒收（V05）",
          proc10.returncode == 1 and "error[V05]" in (proc10.stdout + proc10.stderr),
          f"rc={proc10.returncode}")

    # H11 缺 Err 臂 → V03
    proc11, _ = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(value) => value == value)\n"
        "    return a\n"
    )
    check("H11 缺 Err 臂拒收（V03）",
          proc11.returncode == 1 and "error[V03]" in (proc11.stdout + proc11.stderr),
          f"rc={proc11.returncode}")

    # H12 量词绑定是局部的（不泄漏到后续标注）
    proc12, _ = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(forall(i: int): i >= 0)\n"
        "    #check(i >= 0)\n"
        "    return true\n"
    )
    check("H12 量词绑定不泄漏（第二条 #check 的 i 未定义 ⇒ rc=1）",
          proc12.returncode == 1, f"rc={proc12.returncode}")

    # H13 嵌套量词
    proc13, lines13 = run_vc_check(
        "fn f(x: int) -> bool:\n"
        "    #check(forall(i: int): exists(j: int): i == j)\n"
        "    return true\n"
    )
    check("H13 嵌套量词接受（rc=0，一条 VC）",
          proc13.returncode == 0 and len(vc_rows(lines13)) == 1,
          f"rc={proc13.returncode}")

    # H14 exists 依赖未绑定参数：无证人可枚举 ⇒ 保持未证（不得冒充已证）
    proc14, lines14 = run_vc_check(
        "fn f(x: int) -> bool:\n"
        "    #check(exists(i: int): i == x)\n"
        "    return true\n"
    )
    rows14 = vc_rows(lines14)
    check("H14 exists 依赖开放上下文 ⇒ 保持 yellow/open",
          proc14.returncode == 0 and len(rows14) == 1
          and "status=yellow" in rows14[0] and vc_field(rows14[0], "result") == "open",
          " | ".join(rows14))

    # H15 完成状态两臂按合取折叠：任一臂常量假 ⇒ V01
    proc15, lines15 = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(value) => 1 == 2 | Err(e) => true)\n"
        "    return a\n"
    )
    rows15 = vc_rows(lines15)
    check("H15 result match 常量假臂 ⇒ V01 + red",
          proc15.returncode == 1 and "error[V01]" in (proc15.stdout + proc15.stderr)
          and len(rows15) == 1 and "status=red" in rows15[0],
          " | ".join(rows15))

    # H16 两臂常量真 ⇒ 合取真，green/discharged（仍只是折叠证据，不是内核验证）
    proc16, lines16 = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(value) => true | Err(e) => true)\n"
        "    return a\n"
    )
    rows16 = vc_rows(lines16)
    check("H16 result match 两臂恒真 ⇒ green/discharged",
          proc16.returncode == 0 and len(rows16) == 1
          and "status=green" in rows16[0]
          and vc_field(rows16[0], "result") == "discharged",
          " | ".join(rows16))

    # H17 bool 有限域：forall 穷举可证
    proc17, lines17 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(forall(b: bool): b == b)\n"
        "    return true\n"
    )
    rows17 = vc_rows(lines17)
    check("H17 bool forall 穷举 ⇒ green/discharged",
          proc17.returncode == 0 and len(rows17) == 1
          and "status=green" in rows17[0],
          " | ".join(rows17))

    # H18 bool 有限域：forall 反例 ⇒ V01
    proc18, lines18 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(forall(b: bool): b)\n"
        "    return true\n"
    )
    rows18 = vc_rows(lines18)
    check("H18 bool forall 反例 ⇒ V01/red",
          proc18.returncode == 1 and "error[V01]" in (proc18.stdout + proc18.stderr)
          and len(rows18) == 1 and "status=red" in rows18[0],
          " | ".join(rows18))

    # H19 bool 有限域：exists 两值都假 ⇒ V01
    proc19, lines19 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(exists(b: bool): b && !b)\n"
        "    return true\n"
    )
    rows19 = vc_rows(lines19)
    check("H19 bool exists 无证人 ⇒ V01/red",
          proc19.returncode == 1 and "error[V01]" in (proc19.stdout + proc19.stderr)
          and len(rows19) == 1 and "status=red" in rows19[0],
          " | ".join(rows19))

    # H20 int exists：小范围字面量搜索找到证人 ⇒ green
    proc20, lines20 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(exists(i: int): i == 5)\n"
        "    return true\n"
    )
    rows20 = vc_rows(lines20)
    check("H20 int exists 找到证人 ⇒ green",
          proc20.returncode == 0 and len(rows20) == 1
          and "status=green" in rows20[0],
          " | ".join(rows20))

    # H21 int exists：搜索范围外找不到 ⇒ 保持 open（不冒充已证/未证）
    proc21, lines21 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(exists(i: int): i == 100)\n"
        "    return true\n"
    )
    rows21 = vc_rows(lines21)
    check("H21 int exists 找不到 ⇒ 保持 yellow/open",
          proc21.returncode == 0 and len(rows21) == 1
          and "status=yellow" in rows21[0]
          and vc_field(rows21[0], "result") == "open",
          " | ".join(rows21))

    # H22 int forall：具体反例 ⇒ V01（有限采样只用于反驳）
    proc22, lines22 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(forall(i: int): i == 100)\n"
        "    return true\n"
    )
    rows22 = vc_rows(lines22)
    check("H22 int forall 反例 ⇒ V01/red",
          proc22.returncode == 1 and "error[V01]" in (proc22.stdout + proc22.stderr)
          and len(rows22) == 1 and "status=red" in rows22[0],
          " | ".join(rows22))

    # H23 int forall：采样全真也不得升为已证
    proc23, lines23 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(forall(i: int): i == i)\n"
        "    return true\n"
    )
    rows23 = vc_rows(lines23)
    check("H23 int forall 采样全真仍保持 yellow/open",
          proc23.returncode == 0 and len(rows23) == 1
          and "status=yellow" in rows23[0]
          and vc_field(rows23[0], "result") == "open",
          " | ".join(rows23))

    # H24 嵌套同名量词：内层绑定遮蔽外层（实例化按“最新绑定”取值）
    proc24, lines24 = run_vc_check(
        "fn f() -> bool:\n"
        "    #check(forall(b: bool): (exists(b: bool): b) ==> b)\n"
        "    return true\n"
    )
    rows24 = vc_rows(lines24)
    check("H24 嵌套同名量词按内层遮蔽 ⇒ V01/red",
          proc24.returncode == 1 and "error[V01]" in (proc24.stdout + proc24.stderr)
          and len(rows24) == 1 and "status=red" in rows24[0],
          " | ".join(rows24))


# ─── I：调用点前置义务（M3 第二阶段）─────────────────────────────────────
def check_callsite_preconditions():
    src = (
        "fn callee(x: int) -> int:\n"
        "    #check(x > 0)\n"
        "    return x\n"
        "\n"
        "fn caller(a: int) -> int:\n"
        "    #check(a >= 0)\n"
        "    return callee(a - 1)\n"
    )
    proc, lines = run_vc_check(src)
    rows = vc_rows(lines)
    check("I1a 调用点生成第三条 VC", proc.returncode == 0 and len(rows) == 3,
          f"rc={proc.returncode} rows={len(rows)}")
    calls = [r for r in rows if "fn=caller" in r and "callee" not in r
             and "(a - 1)" in r]
    check("I1b 调用点 VC 用实参替换形参（(a - 1) > 0）",
          len(calls) == 1 and "expr=((a - 1) > 0)" in calls[0],
          " | ".join(calls))
    if len(calls) == 1:
        c = calls[0]
        check("I1c 归属调用者（ctx=(a:int)）", "ctx=(a:int)" in c, c)
        line, col = vc_field(c, "line"), vc_field(c, "col")
        m = re.search(r"\ssource=(\S+)", c)
        check("I1d source = 调用点 source:line:col",
              bool(m and m.group(1).endswith(f":{line}:{col}")),
              m.group(1) if m else "missing source")
        check("I1e graph = 调用者函数身份", bool(re.search(r"\sgraph=fn#\d+/fi#\d+", c)),
              vc_field(c, "graph"))
        # 调用者自己的 #check 在 callsite 之前；callsite 假设它
        caller_checks = [r for r in rows
                         if "fn=caller" in r and "expr=(a >= 0)" in r]
        want = vc_field(caller_checks[0], "id") if caller_checks else ""
        check("I1f assumes 引用调用者的 #check，而不是其他 callsite",
              want != "" and vc_field(c, "assumes") == want,
              f"assumes={vc_field(c, 'assumes')} want={want}")

    # I2 实参常量假 ⇒ callsite V01/red（不是 callee 自身义务）
    proc2, lines2 = run_vc_check(
        "fn callee(x: int) -> int:\n"
        "    #check(x > 0)\n"
        "    return x\n"
        "\n"
        "fn caller() -> int:\n"
        "    return callee(0)\n"
    )
    rows2 = vc_rows(lines2)
    call2 = [r for r in rows2 if "fn=caller" in r]
    check("I2a callsite 常量假 ⇒ V01",
          proc2.returncode == 1
          and "call-site precondition is statically false" in (proc2.stdout + proc2.stderr),
          f"rc={proc2.returncode}")
    check("I2b callsite 红 VC 在列（result=rejected）",
          len(call2) == 1 and "status=red" in call2[0]
          and vc_field(call2[0], "result") == "rejected",
          " | ".join(call2))

    # I3 实参常量真 ⇒ callsite green/discharged
    proc3, lines3 = run_vc_check(
        "fn callee(x: int) -> int:\n"
        "    #check(x > 0)\n"
        "    return x\n"
        "\n"
        "fn caller() -> int:\n"
        "    return callee(1)\n"
    )
    rows3 = vc_rows(lines3)
    call3 = [r for r in rows3 if "fn=caller" in r]
    check("I3 callsite 常量真 ⇒ green/discharged",
          proc3.returncode == 0 and len(call3) == 1
          and "status=green" in call3[0]
          and vc_field(call3[0], "result") == "discharged",
          " | ".join(call3))

    # I4 实参表达式含调用：不得被 C1 的 V06 误伤
    proc4, lines4 = run_vc_check(
        "fn g(x: int) -> int:\n"
        "    return x\n"
        "\n"
        "fn callee(x: int) -> int:\n"
        "    #check(x > 0)\n"
        "    return x\n"
        "\n"
        "fn caller(a: int) -> int:\n"
        "    return callee(g(a))\n"
    )
    rows4 = vc_rows(lines4)
    call4 = [r for r in rows4 if "fn=caller" in r]
    check("I4a 含调用的实参不触发 V06", proc4.returncode == 0
          and "error[V06]" not in (proc4.stdout + proc4.stderr),
          f"rc={proc4.returncode}")
    check("I4b callsite 仍生成且 deps 标记 call",
          len(call4) == 1 and "deps=call" in call4[0], " | ".join(call4))

    # I5 无 #check 的被调者不生成 callsite VC
    proc5, lines5 = run_vc_check(
        "fn plain(x: int) -> int:\n"
        "    return x\n"
        "\n"
        "fn caller(a: int) -> int:\n"
        "    return plain(a)\n"
    )
    check("I5 无前置条件的调用不生成 callsite VC",
          proc5.returncode == 0 and len(vc_rows(lines5)) == 0,
          f"rows={len(vc_rows(lines5))}")

    # I6 量词内部也做实参替换：形参 x → 实参 a，绑定 i 不被替换
    proc6, lines6 = run_vc_check(
        "fn callee(x: int) -> bool:\n"
        "    #check(forall(i: int): i >= x)\n"
        "    return true\n"
        "\n"
        "fn caller(a: int) -> bool:\n"
        "    return callee(a)\n"
    )
    rows6 = vc_rows(lines6)
    call6 = [r for r in rows6 if "fn=caller" in r]
    check("I6a 量词内形参替换（i >= a，i 不被替换）",
          proc6.returncode == 0 and len(call6) == 1
          and "forall i:int." in call6[0] and "(i >= a)" in call6[0],
          " | ".join(call6))

    # I7 CSR1：callsite 进 OBLG kind=0；stub 只验信封
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(src)
        src6 = fh.name
    fd, csr6 = tempfile.mkstemp(prefix="vc_call_", suffix=".csr")
    os.close(fd)
    os.unlink(csr6)
    try:
        p6 = run_corec(["check", src6, "--csr-out", csr6])
        dump6 = run_csr_check(["--dump", csr6])
        check("I7a callsite 进入 CSR1", p6.returncode == 0 and dump6.returncode == 0,
              f"rc={p6.returncode}/{dump6.returncode}")
        vc_lines6 = [l for l in dump6.stdout.splitlines() if l.startswith("vc ")]
        check("I7b callsite 映射 OBLG kind=0（共三条 kind=0）",
              len(vc_lines6) == 3 and all("kind=0 " in l for l in vc_lines6),
              " | ".join(vc_lines6))
        stub6 = run_csr_check(["--check", csr6, "--stub"])
        check("I7c callsite CSR1 信封通过（非信任根）",
              stub6.returncode == 0 and "verified=0" in stub6.stdout,
              (stub6.stdout + stub6.stderr).strip())
    finally:
        for p in (src6, csr6):
            try:
                os.unlink(p)
            except FileNotFoundError:
                pass


# ─── J：逐路径后置条件（M3 第二阶段）─────────────────────────────────────
def check_path_postconditions():
    # J1 单函数多 normal return：每个 return 一条 VC，Ok 臂按路径替换
    src = (
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(err) => true)\n"
        "    if a > 0:\n"
        "        return a\n"
        "    return 0 - a\n"
    )
    proc, lines = run_vc_check(src)
    rows = vc_rows(lines)
    check("J1a 两个 normal return ⇒ 两条 ensure VC",
          proc.returncode == 0 and len(rows) == 2,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 2:
        check("J1b 两条都选 Ok 臂并分别替换 return 值",
              "expr=((a > 0) ==> (a >= 0))" in rows[0]
              and "expr=((0 - a) >= 0)" in rows[1],
              f"{rows[0]} | {rows[1]}")
        lines_ok = [vc_field(r, "line") for r in rows]
        check("J1c 两条 source 行不同（分别指向 return）",
              len(set(lines_ok)) == 2, str(lines_ok))
        check("J1d 均仍为未证（yellow/open）",
              all("status=yellow" in r and vc_field(r, "result") == "open" for r in rows))

    # J2 Err 路径：选 Err 臂，payload 用 return Err E.Bad 的实际变体替换
    proc2, lines2 = run_vc_check(
        "enum E:\n"
        "    Bad\n"
        "\n"
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v == a | Err(e) => e == E.Bad)\n"
        "    if a > 0:\n"
        "        return a\n"
        "    return Err E.Bad\n"
    )
    rows2 = vc_rows(lines2)
    check("J2a Ok + Err 两条路径 VC",
          proc2.returncode == 0 and len(rows2) == 2,
          f"rc={proc2.returncode} rows={len(rows2)}")
    if len(rows2) == 2:
        check("J2b Ok 路径带 if 分支谓词（(a > 0) ==> (a == a)）",
              "expr=((a > 0) ==> (a == a))" in rows2[0], rows2[0])
        check("J2c Err 路径 payload 替换为 E.Bad（不再显示 e）",
              "expr=(E.Bad == E.Bad)" in rows2[1], rows2[1])
        check("J2d Err 路径 source 指向 Err return",
              "status=yellow" in rows2[1]
              and vc_field(rows2[1], "line") != vc_field(rows2[0], "line"),
              rows2[1])

    # J3 只有 normal return 时不应生成 Err 路径
    proc3, lines3 = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v == v | Err(e) => e == e)\n"
        "    return a\n"
    )
    rows3 = vc_rows(lines3)
    check("J3 无 Err 返回 ⇒ 只展开 Ok 路径（1 条）",
          proc3.returncode == 0 and len(rows3) == 1
          and "expr=(a == a)" in rows3[0], " | ".join(rows3))

    # J4 某一路径常量假 ⇒ 该路径 red/V01；另一路径仍独立存在
    proc4, lines4 = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => 1 == 2 | Err(e) => true)\n"
        "    if a > 0:\n"
        "        return a\n"
        "    return 0 - a\n"
    )
    rows4 = vc_rows(lines4)
    check("J4a 两条路径都生成", len(rows4) == 2, f"rows={len(rows4)}")
    check("J4b 无谓词的第 2 条路径常量假 red；带谓词的第 1 条保持 open",
          proc4.returncode == 1 and len(rows4) == 2
          and "status=yellow" in rows4[0] and "status=red" in rows4[1],
          " | ".join(rows4))

    # J5 CSR1：路径 VC kind=1，数量一致
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(src)
        src5 = fh.name
    fd, csr5 = tempfile.mkstemp(prefix="vc_path_", suffix=".csr")
    os.close(fd)
    os.unlink(csr5)
    try:
        p5 = run_corec(["check", src5, "--csr-out", csr5])
        dump5 = run_csr_check(["--dump", csr5])
        check("J5a 路径 VC 进入 CSR1", p5.returncode == 0 and dump5.returncode == 0,
              f"rc={p5.returncode}/{dump5.returncode}")
        vc5 = [l for l in dump5.stdout.splitlines() if l.startswith("vc ")]
        check("J5b 两条 CSR1 OBLG kind=1",
              len(vc5) == 2 and all("kind=1 " in l for l in vc5), " | ".join(vc5))
        stub5 = run_csr_check(["--check", csr5, "--stub"])
        check("J5c 路径 CSR1 信封通过（非信任根）",
              stub5.returncode == 0 and "verified=0" in stub5.stdout,
              (stub5.stdout + stub5.stderr).strip())
    finally:
        for p in (src5, csr5):
            try:
                os.unlink(p)
            except FileNotFoundError:
                pass


# ─── K：隐式落空 return 与传播 Err（M3 第二阶段）───────────────────────────
def check_implicit_and_propagated():
    # K1 函数末尾无显式 return（unit 函数落空）⇒ 仍生成一条 Ok 路径
    proc, lines = run_vc_check(
        "fn f(a: int):\n"
        "    #ensure(match result: | Ok(v) => true | Err(e) => false)\n"
        "    a\n"
    )
    rows = vc_rows(lines)
    check("K1a 隐式落空 ⇒ 一条 Ok 路径 VC",
          proc.returncode == 0 and len(rows) == 1,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 1:
        line, col = vc_field(rows[0], "line"), vc_field(rows[0], "col")
        m = re.search(r"\ssource=(\S+)", rows[0])
        check("K1b 隐式路径有 source:line:col 且 green",
              bool(m and m.group(1).endswith(f":{line}:{col}"))
              and "status=green" in rows[0], rows[0])

    # K2 直接 return f()：Ok 路径 + callee 的 Err 变体路径
    src2 = (
        "enum E:\n"
        "    Bad\n"
        "\n"
        "fn callee(a: int) -> int:\n"
        "    if a > 0:\n"
        "        return a\n"
        "    return Err E.Bad\n"
        "\n"
        "fn caller(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => e == E.Bad)\n"
        "    return callee(a)\n"
    )
    proc2, lines2 = run_vc_check(src2)
    rows2 = vc_rows(lines2)
    check("K2a 传播 Err ⇒ Ok + Err 两条路径 VC",
          proc2.returncode == 0 and len(rows2) == 2,
          f"rc={proc2.returncode} rows={len(rows2)}")
    if len(rows2) == 2:
        check("K2b Ok 路径用调用结果（callee(a) >= 0），且不再 V06",
              "expr=(callee(a) >= 0)" in rows2[0]
              and "error[V06]" not in (proc2.stdout + proc2.stderr), rows2[0])
        check("K2c Err 路径来自 callee 的 E.Bad",
              "expr=(E.Bad == E.Bad)" in rows2[1], rows2[1])
        check("K2d 两条路径都保持 yellow/open",
              all("status=yellow" in r and vc_field(r, "result") == "open"
                  for r in rows2))

    # K3 传播经过中间函数（mid -> callee）
    proc3, lines3 = run_vc_check(
        "enum E:\n"
        "    Bad\n"
        "\n"
        "fn callee(a: int) -> int:\n"
        "    return Err E.Bad\n"
        "\n"
        "fn mid(a: int) -> int:\n"
        "    return callee(a)\n"
        "\n"
        "fn caller(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => e == E.Bad)\n"
        "    return mid(a)\n"
    )
    rows3 = vc_rows(lines3)
    call3 = [r for r in rows3 if "fn=caller" in r]
    check("K3 间接传播 Err（mid -> callee）仍生成 Err 路径",
          proc3.returncode == 0 and len(call3) == 2
          and any("expr=(E.Bad == E.Bad)" in r for r in call3),
          " | ".join(call3))

    # K4 payload 携带变体：E.Worse(1) 是闭表达式，可作为 Err 路径 payload
    proc4, lines4 = run_vc_check(
        "enum E:\n"
        "    Worse(int)\n"
        "\n"
        "fn callee(a: int) -> int:\n"
        "    return Err Worse(1)\n"
        "\n"
        "fn caller(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => true | Err(e) => e == Worse(1))\n"
        "    return callee(a)\n"
    )
    rows4 = vc_rows(lines4)
    call4 = [r for r in rows4 if "fn=caller" in r]
    check("K4 payload 变体 Worse(1) 进入 Err 路径",
          proc4.returncode == 0 and len(call4) == 2
          and any("Worse(1) == Worse(1)" in r for r in call4),
          " | ".join(call4))

    # K5 callee 无 Err ⇒ 不生成 Err 路径
    proc5, lines5 = run_vc_check(
        "fn callee(a: int) -> int:\n"
        "    return a + 1\n"
        "\n"
        "fn caller(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v > 0 | Err(e) => true)\n"
        "    return callee(a)\n"
    )
    call5 = [r for r in vc_rows(lines5) if "fn=caller" in r]
    check("K5 callee 无 Err ⇒ 只有 Ok 路径",
          proc5.returncode == 0 and len(call5) == 1, " | ".join(call5))

    # K6 CSR1：传播路径 VC kind=1
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(src2)
        src6 = fh.name
    fd, csr6 = tempfile.mkstemp(prefix="vc_prop_", suffix=".csr")
    os.close(fd)
    os.unlink(csr6)
    try:
        p6 = run_corec(["check", src6, "--csr-out", csr6])
        dump6 = run_csr_check(["--dump", csr6])
        check("K6a 传播路径进入 CSR1", p6.returncode == 0 and dump6.returncode == 0,
              f"rc={p6.returncode}/{dump6.returncode}")
        vc6 = [l for l in dump6.stdout.splitlines()
               if l.startswith("vc ") and "kind=1 " in l]
        # callee 自身没有 #ensure；caller 的 Ok/Err 两条路径
        check("K6b 传播路径 OBLG kind=1 两条", len(vc6) == 2, " | ".join(vc6))
    finally:
        for p in (src6, csr6):
            try:
                os.unlink(p)
            except FileNotFoundError:
                pass


# ─── L：for 循环局部绑定上下文（M3 循环义务拆分）──────────────────────────
def check_for_loop_context():
    # L1 for 绑定变量在 invariant 中可见（不再 N01），并进入 ctx
    proc, lines = run_vc_check(
        "fn f(n: int) -> int:\n"
        "    for x in 0..n:\n"
        "        #invariant(x >= 0)\n"
        "        break\n"
        "    return n\n"
    )
    rows = vc_rows(lines)
    check("L1a for 循环 invariant 接受（rc=0，拆三条）",
          proc.returncode == 0 and len(rows) == 3,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 3:
        check("L1b 上下文含 for 绑定 x:dyn",
              all("ctx=(n:int,x:dyn)" in r for r in rows),
              " | ".join(vc_field(r, "ctx") for r in rows))
        check("L1c 三条 invariant 子义务保持 yellow/open",
              all("status=yellow" in r and vc_field(r, "result") == "open"
                  for r in rows))
        check("L1d 不因循环变量未定义而报 N01",
              "error[N01]" not in (proc.stdout + proc.stderr))

    # L2 while/loop 不产生 loop 绑定上下文（ctx 只有函数形参）
    proc2, lines2 = run_vc_check(
        "fn f(n: int) -> int:\n"
        "    i : ., mut = 0\n"
        "    while i < n:\n"
        "        #invariant(i >= 0)\n"
        "        i += 1\n"
        "    return i\n"
    )
    rows2 = vc_rows(lines2)
    check("L2 while invariant 的 ctx 不含 loop 绑定",
          proc2.returncode == 0 and len(rows2) == 3
          and all("ctx=(n:int)" in r and "x:" not in r for r in rows2),
          " | ".join(vc_field(r, "ctx") for r in rows2))


# ─── M：@[spec] 证明函数与小战术（M3 证明函数）────────────────────────────
def cir_function_body(source, name):
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(source.lstrip("\n"))
        path = fh.name
    try:
        proc = run_corec(["cir", path])
    finally:
        os.unlink(path)
    lines = (proc.stdout + proc.stderr).splitlines()
    start = None
    for i, ln in enumerate(lines):
        if ln.strip() == "Function: " + name:
            start = i + 1
            break
    if start is None:
        return None
    body = []
    for ln in lines[start:]:
        if ln.startswith("Function:"):
            break
        if ln.strip():
            body.append(ln.strip())
    return body


def check_proof_functions():
    src = (
        "@[spec]\n"
        "fn helper(x: int) -> bool:\n"
        "    #simp\n"
        "    return true\n"
        "\n"
        "@[spec]\n"
        "fn prove(x: int) -> bool:\n"
        "    #induct(x)\n"
        "    #simp\n"
        "    #ensure(spec.helper(x))\n"
        "    return true\n"
        "\n"
        "fn main() -> int:\n"
        "    return 0\n"
    )
    proc, lines = run_vc_check(src)
    rows = vc_rows(lines)
    check("M1a @[spec] + 小战术 + spec.name 调用接受（rc=0）",
          proc.returncode == 0, f"rc={proc.returncode}")
    check("M1b 证明函数的 #ensure 生成 VC 且保持 yellow/open",
          len(rows) == 1 and "fn=prove" in rows[0]
          and "status=yellow" in rows[0]
          and vc_field(rows[0], "result") == "open"
          and "spec.helper(x)" in rows[0], " | ".join(rows))
    helper_body = cir_function_body(src, "helper")
    prove_body = cir_function_body(src, "prove")
    check("M1c @[spec] 函数不产运行时代码（helper IR body 为空）",
          helper_body == [], str(helper_body))
    check("M1d @[spec] 函数不产运行时代码（prove IR body 为空）",
          prove_body == [], str(prove_body))

    # M2 runtime 直接调用 proof function ⇒ V10
    proc2, _ = run_vc_check(
        "@[spec]\n"
        "fn helper(x: int) -> bool:\n"
        "    return true\n"
        "\n"
        "fn main() -> int:\n"
        "    h := helper(1)\n"
        "    return 0\n"
    )
    check("M2 runtime 直接调用 proof fn ⇒ V10",
          proc2.returncode == 1 and "error[V10]" in (proc2.stdout + proc2.stderr),
          f"rc={proc2.returncode}")

    # M3 runtime 通过 spec.name 调用 ⇒ V10
    proc3, _ = run_vc_check(
        "@[spec]\n"
        "fn helper(x: int) -> bool:\n"
        "    return true\n"
        "\n"
        "fn main() -> int:\n"
        "    h := spec.helper(1)\n"
        "    return 0\n"
    )
    check("M3 runtime 经 spec.name 调用 ⇒ V10",
          proc3.returncode == 1 and "error[V10]" in (proc3.stdout + proc3.stderr),
          f"rc={proc3.returncode}")

    # M4 #induct 未定义变量 ⇒ N01
    proc4, _ = run_vc_check(
        "@[spec]\n"
        "fn prove(x: int) -> bool:\n"
        "    #induct(missing)\n"
        "    return true\n"
    )
    check("M4 #induct(未定义变量) ⇒ N01",
          proc4.returncode == 1 and "error[N01]" in (proc4.stdout + proc4.stderr),
          f"rc={proc4.returncode}")

    # M5 不支持战术 ⇒ V12；VC 保持 yellow/open，不因常量折叠冒充已证
    proc5, lines5 = run_vc_check(
        "@[spec]\n"
        "fn prove(x: int) -> bool:\n"
        "    #smt\n"
        "    #ensure(true)\n"
        "    return true\n"
    )
    rows5 = vc_rows(lines5)
    check("M5a 不支持战术 ⇒ V12",
          proc5.returncode == 1 and "error[V12]" in (proc5.stdout + proc5.stderr),
          f"rc={proc5.returncode}")
    check("M5b 不支持战术的证明义务保持 yellow/open",
          len(rows5) == 1 and "status=yellow" in rows5[0]
          and vc_field(rows5[0], "result") == "open", " | ".join(rows5))

    # M6 战术在非 @[spec] 函数中 ⇒ V11
    proc6, _ = run_vc_check(
        "fn f(x: int) -> bool:\n"
        "    #induct(x)\n"
        "    return true\n"
    )
    check("M6 非 @[spec] 函数中的战术 ⇒ V11",
          proc6.returncode == 1 and "error[V11]" in (proc6.stdout + proc6.stderr),
          f"rc={proc6.returncode}")

    # M7 #simp 不冒充证明：非闭合 ensure 仍 yellow/open
    proc7, lines7 = run_vc_check(
        "@[spec]\n"
        "fn prove(x: int) -> bool:\n"
        "    #simp\n"
        "    #ensure(x == x)\n"
        "    return true\n"
    )
    rows7 = vc_rows(lines7)
    check("M7 #simp 不把未闭合 ensure 标为已证",
          proc7.returncode == 0 and len(rows7) == 1
          and "status=yellow" in rows7[0]
          and vc_field(rows7[0], "result") == "open", " | ".join(rows7))


# ─── N：后置条件路径条件精化（M3 路径条件）──────────────────────────────
def check_path_conditions():
    # N1 if/else 两路径分别记录 then/else 谓词
    proc, lines = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => true)\n"
        "    if a > 0:\n"
        "        return a\n"
        "    else:\n"
        "        return 0 - a\n"
    )
    rows = vc_rows(lines)
    check("N1a if/else 两条路径 VC", proc.returncode == 0 and len(rows) == 2,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 2:
        check("N1b then 路径谓词 (a > 0)",
              "expr=((a > 0) ==> (a >= 0))" in rows[0], rows[0])
        check("N1c else 路径谓词 (!(a > 0))",
              "expr=(!(a > 0) ==> ((0 - a) >= 0))" in rows[1], rows[1])
        check("N1d 两条仍 open（谓词未证明）",
              all("status=yellow" in r and vc_field(r, "result") == "open" for r in rows))

    # N2 Err 返回也在 if 分支内，带谓词
    proc2, lines2 = run_vc_check(
        "enum E:\n"
        "    Bad\n"
        "\n"
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => true | Err(e) => e == E.Bad)\n"
        "    if a < 0:\n"
        "        return Err E.Bad\n"
        "    return 0\n"
    )
    rows2 = vc_rows(lines2)
    check("N2a Err 路径带 if 谓词",
          proc2.returncode == 0 and len(rows2) == 2
          and any("((a < 0) ==> (E.Bad == E.Bad))" in r for r in rows2),
          " | ".join(rows2))

    # N3 while 内 return：谓词包含 while 条件；循环外的 return 无谓词
    proc3, lines3 = run_vc_check(
        "fn f(n: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => true | Err(e) => true)\n"
        "    i : ., mut = 0\n"
        "    while i < n:\n"
        "        if i > 0:\n"
        "            return i\n"
        "        i += 1\n"
        "    return 0\n"
    )
    rows3 = vc_rows(lines3)
    check("N3a 循环内 return 谓词含 while 条件与 if 条件",
          proc3.returncode == 0 and len(rows3) == 2
          and any("i < n" in r and "i > 0" in r and "==>" in r for r in rows3),
          " | ".join(rows3))
    check("N3b 循环外 return 不带谓词",
          any("==>" not in r for r in rows3), " | ".join(rows3))

    # N4 match 分支没有精确谓词：不伪造 implication，保持 open
    proc4, lines4 = run_vc_check(
        "enum E:\n"
        "    A\n"
        "    B\n"
        "\n"
        "fn f(e: E, a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(er) => true)\n"
        "    match e:\n"
        "        | A:\n"
        "            return a\n"
        "        | B:\n"
        "            return a\n"
    )
    rows4 = vc_rows(lines4)
    check("N4 match 分支无法精确化 ⇒ 不加谓词且保持 open",
          proc4.returncode == 0 and len(rows4) == 2
          and all("==>" not in r for r in rows4)
          and all("status=yellow" in r and vc_field(r, "result") == "open" for r in rows4),
          " | ".join(rows4))


# ─── O：match/for 路径条件（M3 路径条件第二阶段）──────────────────────────
def check_match_for_path_conditions():
    # O1 字面量 match pattern ⇒ scrutinee == literal 谓词
    proc, lines = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => true)\n"
        "    match a:\n"
        "        | 1:\n"
        "            return a\n"
        "        | _:\n"
        "            return a\n"
    )
    rows = vc_rows(lines)
    check("O1a match 两条路径", proc.returncode == 0 and len(rows) == 2,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 2:
        check("O1b 字面量 arm 谓词 a == 1",
              "expr=((a == 1) ==> (a >= 0))" in rows[0], rows[0])
        check("O1c wildcard arm 无谓词（保持 open）",
              "expr=(a >= 0)" in rows[1] and "status=yellow" in rows[1], rows[1])

    # O2 literal pattern + guard：pattern 与 guard 取合取
    proc2, lines2 = run_vc_check(
        "fn f(a: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => true)\n"
        "    match a:\n"
        "        | 1 if a > 0:\n"
        "            return a\n"
        "        | _:\n"
        "            return a\n"
    )
    rows2 = vc_rows(lines2)
    check("O2 字面量 pattern + guard ⇒ (a == 1) && (a > 0)",
          proc2.returncode == 0 and len(rows2) == 2
          and any("(a == 1) && (a > 0)" in r for r in rows2),
          " | ".join(rows2))

    # O3 for range 迭代边界 ⇒ (0 <= x) && (x < n)，并绑定 x 局部上下文
    proc3, lines3 = run_vc_check(
        "fn f(n: int) -> int:\n"
        "    #ensure(match result: | Ok(v) => true | Err(e) => true)\n"
        "    for x in 0..n:\n"
        "        if x > 0:\n"
        "            return x\n"
        "    return 0\n"
    )
    rows3 = vc_rows(lines3)
    inside = [r for r in rows3 if "0 <= x" in r]
    check("O3a for range 路径谓词含下界/上界/if 条件",
          proc3.returncode == 0 and len(inside) == 1
          and "x < n" in inside[0] and "x > 0" in inside[0] and "==>" in inside[0],
          " | ".join(inside))
    check("O3b 路径 VC 绑定 for 变量 x:dyn",
          len(inside) == 1 and "ctx=(n:int,x:dyn)" in inside[0],
          " | ".join(inside))
    check("O3c 循环外 return 不带谓词",
          any("==>" not in r for r in rows3), " | ".join(rows3))


# ─── P：#cases(bool) 战术执行（M3 战术）────────────────────────────────────
def check_cases_tactic():
    # P1 两条分支都真 ⇒ 两条 ensure VC 都 green，走闭 bool 证书路径
    proc, lines = run_vc_check(
        "@[spec]\n"
        "fn prove(b: bool) -> bool:\n"
        "    #cases(b)\n"
        "    #ensure(b || !b)\n"
        "    return true\n"
    )
    rows = vc_rows(lines)
    check("P1a #cases(b) 展开两条 ensure VC",
          proc.returncode == 0 and len(rows) == 2,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 2:
        check("P1b 替换 b=false / b=true",
              "expr=(false || !false)" in rows[0]
              and "expr=(true || !true)" in rows[1],
              f"{rows[0]} | {rows[1]}")
        check("P1c 两条都 green 且带 convert 证书",
              all("status=green" in r and "cert=convert expected=yes" in r
                  for r in rows),
              " | ".join(rows))

    # P2 一条假 ⇒ 两条都保持 open，不报 V01
    proc2, lines2 = run_vc_check(
        "@[spec]\n"
        "fn prove(b: bool) -> bool:\n"
        "    #cases(b)\n"
        "    #ensure(b)\n"
        "    return true\n"
    )
    rows2 = vc_rows(lines2)
    check("P2a 分支未全证 ⇒ rc=0、不报 V01",
          proc2.returncode == 0
          and "error[V01]" not in (proc2.stdout + proc2.stderr),
          f"rc={proc2.returncode}")
    check("P2b 两条都保持 yellow/open",
          len(rows2) == 2
          and all("status=yellow" in r and vc_field(r, "result") == "open"
                  for r in rows2), " | ".join(rows2))

    # P3 非 bool 参数 ⇒ V12
    proc3, _ = run_vc_check(
        "@[spec]\n"
        "fn prove(b: int) -> bool:\n"
        "    #cases(b)\n"
        "    #ensure(true)\n"
        "    return true\n"
    )
    check("P3 #cases 非 bool 参数 ⇒ V12",
          proc3.returncode == 1 and "error[V12]" in (proc3.stdout + proc3.stderr),
          f"rc={proc3.returncode}")

    # P4 多 #ensure ⇒ 不展开（保持原样，不伪造）
    proc4, lines4 = run_vc_check(
        "@[spec]\n"
        "fn prove(b: bool) -> bool:\n"
        "    #cases(b)\n"
        "    #ensure(b || !b)\n"
        "    #ensure(true)\n"
        "    return true\n"
    )
    rows4 = vc_rows(lines4)
    check("P4 多 ensure 时不展开 #cases",
          proc4.returncode == 0 and len(rows4) == 2
          and not any("expr=(false " in r or "expr=(true " in r for r in rows4),
          " | ".join(rows4))

    # P5 无 ensure ⇒ 只解析战术，不生成 VC
    proc5, lines5 = run_vc_check(
        "@[spec]\n"
        "fn prove(b: bool) -> bool:\n"
        "    #cases(b)\n"
        "    return true\n"
    )
    check("P5 无 ensure ⇒ 不生成 VC",
          proc5.returncode == 0 and len(vc_rows(lines5)) == 0,
          f"rc={proc5.returncode} rows={len(vc_rows(lines5))}")

    # P6 #cases 参数不是函数形参 ⇒ V12
    proc6, _ = run_vc_check(
        "@[spec]\n"
        "fn prove(b: bool) -> bool:\n"
        "    #cases(missing)\n"
        "    #ensure(true)\n"
        "    return true\n"
    )
    check("P6 #cases 非形参 ⇒ V12",
          proc6.returncode == 1 and "error[V12]" in (proc6.stdout + proc6.stderr),
          f"rc={proc6.returncode}")

    # P7 CSR1/kernel 路径：内核可用时两条 proved + CERT；不可用则保持 unsupported
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(
            "@[spec]\n"
            "fn prove(b: bool) -> bool:\n"
            "    #cases(b)\n"
            "    #ensure(b || !b)\n"
            "    return true\n"
        )
        src7 = fh.name
    fd, csr7 = tempfile.mkstemp(prefix="cases_", suffix=".csr")
    os.close(fd)
    os.unlink(csr7)
    try:
        p7 = run_corec(["check", src7, "--csr-out", csr7])
        dump7 = run_csr_check(["--dump", csr7])
        check("P7a cases 进入 CSR1（两条 kind=1）",
              p7.returncode == 0 and dump7.returncode == 0
              and sum(1 for l in dump7.stdout.splitlines()
                      if l.startswith("vc ") and "kind=1 " in l) == 2,
              dump7.stdout.strip())
        kernel7 = run_csr_check(["--check", csr7])
        if "kernel=unavailable" in (kernel7.stdout + kernel7.stderr):
            check("P7b 内核不可用时保持 unsupported（不冒充）",
                  "trust=stub-not-trust-root" in kernel7.stdout
                  or "kernel=unavailable" in kernel7.stdout,
                  (kernel7.stdout + kernel7.stderr).strip())
        else:
            check("P7b 内核检查两条 proved + certs=2",
                  "proved=2" in kernel7.stdout and "certs=2" in kernel7.stdout,
                  (kernel7.stdout + kernel7.stderr).strip())
    finally:
        for p in (src7, csr7):
            try:
                os.unlink(p)
            except FileNotFoundError:
                pass


# ─── R：#cases(enum) 战术执行（M3 战术）───────────────────────────────────
def check_cases_enum_tactic():
    src = (
        "enum E:\n"
        "    A\n"
        "    B\n"
        "\n"
        "@[spec]\n"
        "fn prove(e: E) -> bool:\n"
        "    #cases(e)\n"
        "    #ensure(e == A || e == B)\n"
        "    return true\n"
    )
    proc, lines = run_vc_check(src)
    rows = vc_rows(lines)
    check("R1a #cases(enum) 每个无 payload 变体一条 ensure VC",
          proc.returncode == 0 and len(rows) == 2,
          f"rc={proc.returncode} rows={len(rows)}")
    if len(rows) == 2:
        check("R1b 变体替换 e → A/B",
              "expr=((A == A) || (A == B))" in rows[0]
              and "expr=((B == A) || (B == B))" in rows[1],
              f"{rows[0]} | {rows[1]}")
        check("R1c 两条都 green/discharged（内核证书由 R6 验）",
              all("status=green" in r and "proof=fold result=discharged" in r
                  for r in rows),
              " | ".join(rows))

    # R2 enum 有 payload 变体 ⇒ V12，不展开
    proc2, _ = run_vc_check(
        "enum E:\n"
        "    A(int)\n"
        "    B\n"
        "\n"
        "@[spec]\n"
        "fn prove(e: E) -> bool:\n"
        "    #cases(e)\n"
        "    #ensure(true)\n"
        "    return true\n"
    )
    check("R2 payload 变体 ⇒ V12",
          proc2.returncode == 1 and "error[V12]" in (proc2.stdout + proc2.stderr),
          f"rc={proc2.returncode}")

    # R3 非 enum/int 参数 ⇒ V12
    proc3, _ = run_vc_check(
        "@[spec]\n"
        "fn prove(e: int) -> bool:\n"
        "    #cases(e)\n"
        "    #ensure(true)\n"
        "    return true\n"
    )
    check("R3 非 enum 参数 ⇒ V12",
          proc3.returncode == 1 and "error[V12]" in (proc3.stdout + proc3.stderr),
          f"rc={proc3.returncode}")

    # R4 多 ensure ⇒ 不展开
    proc4, lines4 = run_vc_check(
        "enum E:\n"
        "    A\n"
        "    B\n"
        "\n"
        "@[spec]\n"
        "fn prove(e: E) -> bool:\n"
        "    #cases(e)\n"
        "    #ensure(e == A || e == B)\n"
        "    #ensure(true)\n"
        "    return true\n"
    )
    rows4 = vc_rows(lines4)
    check("R4 多 ensure 时不展开 enum #cases",
          proc4.returncode == 0 and len(rows4) == 2
          and not any("expr=((A == A)" in r for r in rows4),
          " | ".join(rows4))

    # R5 三个变体 ⇒ 三条 VC
    proc5, lines5 = run_vc_check(
        "enum E:\n"
        "    A\n"
        "    B\n"
        "    C\n"
        "\n"
        "@[spec]\n"
        "fn prove(e: E) -> bool:\n"
        "    #cases(e)\n"
        "    #ensure(e == A || e == B || e == C)\n"
        "    return true\n"
    )
    check("R5 三个变体 ⇒ 三条 ensure VC 且全 green",
          proc5.returncode == 0 and len(vc_rows(lines5)) == 3
          and all("status=green" in r for r in vc_rows(lines5)),
          f"rows={len(vc_rows(lines5))}")

    # R6 CSR1/kernel：两条都 proved + CERT
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(src)
        src6 = fh.name
    fd, csr6 = tempfile.mkstemp(prefix="cases_enum_", suffix=".csr")
    os.close(fd)
    os.unlink(csr6)
    try:
        p6 = run_corec(["check", src6, "--csr-out", csr6])
        dump6 = run_csr_check(["--dump", csr6])
        check("R6a enum cases 进入 CSR1（两条 kind=1）",
              p6.returncode == 0 and dump6.returncode == 0
              and sum(1 for l in dump6.stdout.splitlines()
                      if l.startswith("vc ") and "kind=1 " in l) == 2,
              dump6.stdout.strip())
        kernel6 = run_csr_check(["--check", csr6])
        if "kernel=unavailable" in (kernel6.stdout + kernel6.stderr):
            check("R6b 内核不可用时保持 unsupported（不冒充）",
                  "trust=stub-not-trust-root" in kernel6.stdout
                  or "kernel=unavailable" in kernel6.stdout,
                  (kernel6.stdout + kernel6.stderr).strip())
        else:
            check("R6b 内核检查两条 proved + certs=2",
                  "proved=2" in kernel6.stdout and "certs=2" in kernel6.stdout
                  and "kernel=mctt-core-v1" in kernel6.stdout,
                  (kernel6.stdout + kernel6.stderr).strip())
    finally:
        for p in (src6, csr6):
            try:
                os.unlink(p)
            except FileNotFoundError:
                pass


# ─── S：#simp 闭合化简（M3 战术）──────────────────────────────────────────
def check_simp_tactic():
    # S1 闭合真 ⇒ 正常折叠 green，并走 kernel cert
    proc, lines = run_vc_check(
        "@[spec]\n"
        "fn prove() -> bool:\n"
        "    #simp\n"
        "    #ensure(1 == 1)\n"
        "    return true\n"
    )
    rows = vc_rows(lines)
    check("S1a #simp + 闭合真 ⇒ 一条 green ensure",
          proc.returncode == 0 and len(rows) == 1
          and "status=green" in rows[0], " | ".join(rows))
    check("S1b 证书路径 convert expected=yes",
          len(rows) == 1 and "cert=convert expected=yes" in rows[0],
          " | ".join(rows))

    # S2 闭合假 ⇒ 保持 open，不报 V01
    proc2, lines2 = run_vc_check(
        "@[spec]\n"
        "fn prove() -> bool:\n"
        "    #simp\n"
        "    #ensure(1 == 2)\n"
        "    return true\n"
    )
    rows2 = vc_rows(lines2)
    check("S2a #simp + 闭合假 ⇒ rc=0 且无 V01",
          proc2.returncode == 0 and "error[V01]" not in (proc2.stdout + proc2.stderr),
          f"rc={proc2.returncode}")
    check("S2b VC 保持 yellow/open",
          len(rows2) == 1 and "status=yellow" in rows2[0]
          and vc_field(rows2[0], "result") == "open", " | ".join(rows2))

    # S3 非闭合 ⇒ 保持 open
    proc3, lines3 = run_vc_check(
        "@[spec]\n"
        "fn prove(x: int) -> bool:\n"
        "    #simp\n"
        "    #ensure(x == x)\n"
        "    return true\n"
    )
    rows3 = vc_rows(lines3)
    check("S3 #simp + 非闭合 ⇒ yellow/open",
          proc3.returncode == 0 and len(rows3) == 1
          and "status=yellow" in rows3[0]
          and vc_field(rows3[0], "result") == "open", " | ".join(rows3))

    # S4 对照：无 #simp 的闭合假仍 V01
    proc4, _ = run_vc_check(
        "fn f() -> bool:\n"
        "    #ensure(1 == 2)\n"
        "    return true\n"
    )
    check("S4 无 #simp 时闭合假仍 V01",
          proc4.returncode == 1 and "error[V01]" in (proc4.stdout + proc4.stderr),
          f"rc={proc4.returncode}")

    # S5 多 ensure 时 #simp 不 gate（保持普通语义）
    proc5, lines5 = run_vc_check(
        "@[spec]\n"
        "fn prove() -> bool:\n"
        "    #simp\n"
        "    #ensure(1 == 1)\n"
        "    #ensure(1 == 2)\n"
        "    return true\n"
    )
    check("S5 多 ensure 时 #simp 不改变普通折叠（假仍 V01）",
          proc5.returncode == 1 and "error[V01]" in (proc5.stdout + proc5.stderr),
          f"rc={proc5.returncode}")

    # S6 CSR1/kernel：闭合真一条 proved + CERT
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as fh:
        fh.write(
            "@[spec]\n"
            "fn prove() -> bool:\n"
            "    #simp\n"
            "    #ensure(1 == 1)\n"
            "    return true\n"
        )
        src6 = fh.name
    fd, csr6 = tempfile.mkstemp(prefix="simp_", suffix=".csr")
    os.close(fd)
    os.unlink(csr6)
    try:
        p6 = run_corec(["check", src6, "--csr-out", csr6])
        kernel6 = run_csr_check(["--check", csr6])
        if "kernel=unavailable" in (kernel6.stdout + kernel6.stderr):
            check("S6 内核不可用时 #simp 不冒充已证",
                  "trust=stub-not-trust-root" in kernel6.stdout
                  or "kernel=unavailable" in kernel6.stdout,
                  (kernel6.stdout + kernel6.stderr).strip())
        else:
            check("S6 #simp 闭合真经 CSR1 内核 cert",
                  p6.returncode == 0 and "proved=1" in kernel6.stdout
                  and "certs=1" in kernel6.stdout
                  and "kernel=mctt-core-v1" in kernel6.stdout,
                  (kernel6.stdout + kernel6.stderr).strip())
    finally:
        for p in (src6, csr6):
            try:
                os.unlink(p)
            except FileNotFoundError:
                pass


# ─── D：`.ccr` 零足迹三段式 ──────────────────────────────────────────────────
def ccr_segments(path):
    d = Path(path).read_bytes()
    _magic, _ver, cnt, _res = struct.unpack_from("<IIII", d, 0)
    off = 16
    seg = {}
    for _ in range(cnt):
        tag, o, s = struct.unpack_from("<III", d, off)
        off += 12
        seg[SEG_NAMES.get(tag, str(tag))] = (o, s)
    return seg


def delta_case(name, plain, annot, expect_delta):
    """Δ = Σ(4 + len(m)) over 注解独有词素；零 Δ 用例（词素已在他处驻留）必须绿。"""
    _pa, outa = build(plain)
    _pb, outb = build(annot)
    try:
        ok = True
        sha_ok = hashlib.sha256(outa.read_bytes()).hexdigest() == hashlib.sha256(outb.read_bytes()).hexdigest()
        check(f"D-{name}a ELF 逐字节同", sha_ok)
        ok = ok and sha_ok
        sa, sb = ccr_segments(str(outa) + ".ccr"), ccr_segments(str(outb) + ".ccr")
        diff = [k for k in sa if sa[k][1] != sb[k][1]]
        seg_ok = diff in ([], ["STR"])
        check(f"D-{name}b 除 STR 外 7 段逐字节同", seg_ok, f"变化段={diff}")
        ok = ok and seg_ok
        delta = sb["STR"][1] - sa["STR"][1]
        check(f"D-{name}c STR Δ={delta}（期望公式值 {expect_delta}；多一字节即红）", delta == expect_delta)
        ok = ok and (delta == expect_delta)
        return ok
    finally:
        cleanup(outa, outb)


def main():
    t0 = time.time()
    if not COREC.exists():
        print(f"[FAIL] 缺编译器 {COREC}（先 python3 build_selfhost_native.py）")
        return 1
    print("=== A. 语法面（T2）===")
    case("A1 无注解", "t2_pos_plain.cr", 0)
    case("A2 单条 #check", "t2_pos_check.cr", 0)
    case("A3 多条（check×2 + ensure）", "t2_pos_multi.cr", 0)
    case("A4 重复链合法", "t2_pos_dup.cr", 0)
    case_reject("A5 # 后非 IDENT", "t2_neg_nonident.cr", "V02")
    case_reject("A6 未知标签", "t2_neg_unknowntag.cr", "V02")
    case_reject("A7 缺 (", "t2_neg_nolparen.cr", "V03")
    case_reject("A8 未闭合 )", "t2_neg_unclosed.cr", "V03")
    case_reject("A9 空 #check()", "t2_neg_empty.cr", "V03")
    case_reject("A10 签名前位置", "t2_neg_before.cr", "V02")
    case_reject("A11 body 后位置", "t2_neg_after.cr", "V02")
    case_reject("A12 常量假 #check", "t2_neg_constfalse.cr", "V01")
    case_reject("A13 **撞名形态（注解名=真实函数）**", "t2_neg_collide.cr", "V01")
    case_reject("A14 body 内（同语句行）", "t2_neg_inbody.cr")
    case_reject("A15 body 内（独立行）", "t2_neg_stmt.cr")

    print("=== B. 检查面（T3）===")
    case("B1 #check(形参)", "t3_pos_check_param.cr", 0)
    case("B2 #ensure(result …)", "t3_pos_ensure_result.cr", 0)
    case("B3 check + ensure", "t3_pos_both.cr", 0)
    case("B4 #ensure(常量真)", "t3_pos_ensure_true.cr", 0)
    case_reject("B5 非 bool（#check(1)）", "t3_neg_nonbool.cr", "V05")
    case_reject("B6 #ensure(result) 非 bool", "t3_neg_ensure_nonbool.cr", "V05")
    case_reject("B7 **#ensure 常量假**", "t3_neg_ensure_false.cr", "V01")
    case_reject("B8 **result 撞形参**", "t3_neg_result_shadow.cr", "V04")
    case_reject("B9 域外名", "t3_neg_domain.cr", "N01")
    case_reject("B10 **表达式含调用**", "t3_neg_call_banned.cr", "V06")
    case_reject("B11 **重复链含假**", "t3_neg_dup_false.cr", "V01")

    print("=== C. dump 通道（T4）===")
    check_dump()

    print("=== E. VC 提取契约（M3 第一阶段）===")
    check_vc_extract()

    print("=== F. `.csr` 侧车通道（M3 第一阶段）===")
    check_csr_channel()

    print("=== G. 循环规约 #invariant/#variant（M3 第二阶段）===")
    check_loop_specs()

    print("=== H. 量词/蕴含/old（M3 第二阶段）===")
    check_quantified_specs()

    print("=== I. 调用点前置义务（M3 第二阶段）===")
    check_callsite_preconditions()

    print("=== J. 逐路径后置条件（M3 第二阶段）===")
    check_path_postconditions()

    print("=== K. 隐式落空与传播 Err（M3 第二阶段）===")
    check_implicit_and_propagated()

    print("=== L. 循环义务拆分与 for 局部上下文（M3 循环义务拆分）===")
    check_for_loop_context()

    print("=== M. @[spec] 证明函数与小战术（M3 证明函数）===")
    check_proof_functions()

    print("=== N. 后置条件路径条件（M3 路径条件）===")
    check_path_conditions()

    print("=== O. match/for 路径条件（M3 路径条件第二阶段）===")
    check_match_for_path_conditions()

    print("=== P. #cases(bool) 战术执行（M3 战术）===")
    check_cases_tactic()

    print("=== R. #cases(enum) 战术执行（M3 战术）===")
    check_cases_enum_tactic()

    print("=== S. #simp 闭合化简（M3 战术）===")
    check_simp_tactic()

    print("=== D. `.ccr` 零足迹三段式（Δ 公式）===")
    delta_case("d9", "delta_d9_plain.cr", "delta_d9_annot.cr", 4 + len("check"))
    delta_case("d0 **零 Δ 用例**", "delta_d0_plain.cr", "delta_d0_annot.cr", 0)

    el = time.time() - t0
    print(f"\n=== 阶段 6 规约语法套件：{_PASS}/{_PASS + _FAIL} passed  [time] {el:.1f}s ===")
    if _FAILED:
        print("FAILED:", ", ".join(_FAILED))
    return 0 if _FAIL == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
