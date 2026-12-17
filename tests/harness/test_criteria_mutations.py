#!/usr/bin/env python3
"""判定依据强度**突变自证**（判定依据网加固阶段，2026-09-16；纯 python、无需编译器）。

目的（判定依据强度审计 §0 的机械承接面）：把「**什么坏实现能骗过这条断言？**」
从写注释时的自问，变成**可复跑的证据**——每个被判定依据网加固阶段改强的判定依据，此处
构造一个**能骗过旧（弱）形态、且真的坏**的输入，断言：

  ① **旧形态**对该输入**绿**（= 旧判定依据确实弱，如实记录弱点而非猜测）；
  ② **新形态**对该输入**红**（= 加固真的检出得住）。

被测判定依据（→ TODO 条目 → 审计表 B 编号）：
  M1 事件 1-4 step 模板        → #2026-09-16-22 / B2（test_hit_table.ev14_template_problems）
  M3 STR 段冷/暖**同态**契约（v21 重定）→ #2026-09-16-25 / B4（test_cir_warm_path.str_contract_equal）
     · v21（2026-09-18 串域阶段）前规则 = 「暖 = 冷**前缀**」且被当预存允许；该预存被证为缺陷本体
       ⇒ 前缀样本由正控改列为**坏实现**，正控改为「冷 = 暖逐条相同」
  M4 `--dump-tk-terms` 剔除面白名单 → #2026-09-16-26 / B5（test_ccr_types.dump_strip_face_problems）

规则：全部为**内存内**突变（不改仓库任何文件、不写盘、零副作用）——突变体 =
真实文件（真实 TOML 表文本 / 真实 ELF 区字节 / 真实 dump 文本）
的**最小坏实现**式改写。

判定依据自身失败即 rc=1（CI 挂 bootstrap-tests；见 src/ci/run.sh）。
"""

import sys
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(BASE / "tests" / "selfhost"))

import test_hit_table as HT          # noqa: E402
import test_ccr_types as CT          # noqa: E402
import test_cir_warm_path as CW      # noqa: E402


# ══════════════════════════════════════════════════════════════════════
# 旧（弱）形态的忠实复刻——**只用作「骗得过」的反证基线**，不参与任何判定依据
# ══════════════════════════════════════════════════════════════════════

def old_ev14_prefix_ok(events) -> bool:
    """#2026-09-16-22 旧形态：`stream[:2] == want`（只比 REX+opcode 前 2B）。"""
    for eid, want in ((1, [0x4D, 0x29]), (2, [0x4D, 0x21]),
                      (3, [0x4C, 0x8B]), (4, [0x4C, 0x89])):
        ev = HT._ev(events, eid)
        sf = ev["projs"][0]["steps"][0]
        rb = 0x40
        for bit, k in ((8, "rex_w"), (4, "rex_r"), (2, "rex_x"), (1, "rex_b")):
            if k in sf:
                rb |= bit * HT._tbl_int(sf[k])
        stream = ([HT._tbl_int(b) for b in HT._tbl_int_list(sf.get("prefix", "[]"))]
                  if "prefix" in sf else [])
        if rb != 0x40:
            stream.append(rb)
        stream += HT._tbl_int_list(sf["opcode"])
        if stream[:2] != want:
            return False
    return True


def old_str_size_only_ok(cold_seg: bytes, warm_seg: bytes) -> bool:
    """#2026-09-16-25 旧形态：STR 段只登记尺寸、**不入判定依据**（恒绿——差异被显式豁免）。"""
    return True


def old_strip_compare_ok(out_flag: str, out_plain: str) -> bool:
    """#2026-09-16-26 旧形态：黑盒逐行过滤（`[df-tk-terms]` 头 + `^-?\\d+\\t` 数据行）后比对。"""
    import re
    stripped = "\n".join(l for l in out_flag.splitlines()
                         if not l.startswith('[df-tk-terms]')
                         and not re.match(r'^-?\d+\t', l))
    return stripped == "\n".join(out_plain.splitlines())


# ══════════════════════════════════════════════════════════════════════
# 突变体（内存内）
# ══════════════════════════════════════════════════════════════════════

def main() -> int:
    cases = []

    # ── M1（#2026-09-16-22/B2）事件 1-4 step 模板：4 个坏实现 ──────────────────────
    tbl = HT.TABLE.read_text()
    _ok0, events0, _rt = HT.load_v2_model(tbl)
    muts = [
        ("modrm_reg_role dst→src1",
         tbl.replace('modrm_reg_role = "src2"\nmodrm_rm_role = "dst"',
                     'modrm_reg_role = "src1"\nmodrm_rm_role = "dst"', 1)),
        ("opcode 尾追加 0x90",
         tbl.replace("opcode = [0x29]", "opcode = [0x29, 0x90]", 1)),
        ("rm_mode 0→1",
         tbl.replace('modrm_rm_role = "dst"\nrm_mode = 0',
                     'modrm_rm_role = "dst"\nrm_mode = 1', 1)),
    ]
    # 注（规则）：`rex_b 1→0` **不列入**——REX 位落在首字节，旧 `[:2]` 也检出得住
    # （它属「旧判定依据也够」的面，不是弱点样本；弱点是首 2B 之外的部分）。
    for label, mtxt in muts:
        _ok, mev, _r = HT.load_v2_model(mtxt)
        cases.append((f"M1/#2026-09-16-22 事件模板：{label}",
                      old_ev14_prefix_ok(mev), HT.ev14_template_problems(mev)))
    # 正控：真实表必须**零问题**（防「判定依据恒红」也当检出得住）
    cases.append(("M1/#2026-09-16-22 正控：真实 core-x86.toml",
                  old_ev14_prefix_ok(events0), HT.ev14_template_problems(events0),
                  {"expect_strong_clean": True}))

    # ── M3（#2026-09-16-25/B4）STR 冷/暖前缀契约：3 个坏实现 ───────────────────────
    def mk_str(entries):
        import struct as _s
        b = _s.pack("<I", len(entries))
        for e in entries:
            b += _s.pack("<I", len(e)) + e
        return b

    cold = mk_str([b"main", b"a", b"b", b"_eq0"])
    for label, warm in [
            ("同尺寸改内容", mk_str([b"main", b"a", b"XX", b"_eq0"])),
            # v21 判定依据重定（2026-09-18 串域阶段 · TODO #2026-09-18-9）：旧规则「暖 = 冷前缀」
            # 曾被当作**预存规则允许的差异**（老正控）；该「预存」已被证为**缺陷本体**
            # ⇒ 本样本由正控**改列为坏实现**（新判定依据下必红；旧 size-only 形态下恒绿）。
            ("暖态截短（旧规则「前缀」；v21 起必红）", mk_str([b"main", b"a", b"b"])),
            ("中间漏一条（后续条目错位）", mk_str([b"main", b"b", b"_eq0"])),
            ("暖态多一条", mk_str([b"main", b"a", b"b", b"_eq0", b"bin"]))]:
        ok_s, _det = CW.str_contract_equal(cold, warm)
        cases.append((f"M3/#2026-09-16-25 STR 契约：{label}",
                      old_str_size_only_ok(cold, warm), [] if ok_s else [label]))
    # 正控（v21 重定）：**冷 = 暖逐条相同**必须仍绿（新契约下唯一的合法形态；非空转锚）
    ok_eq, det_eq = CW.str_contract_equal(cold, mk_str([b"main", b"a", b"b", b"_eq0"]))
    cases.append(("M3/#2026-09-16-25 正控（v21 重定）：冷 = 暖逐条相同仍绿",
                  ok_eq, [] if ok_eq else [det_eq],
                  {"expect_strong_clean": True}))

    # ── M4（#2026-09-16-26/B5）剔除面白名单 + 计数 + 序数：3 个坏实现 ──────────────
    plain = "\n".join(["ccr ok: 12 nodes", "wrote build/x.cir"])
    flag_ok = "\n".join([
        "ccr ok: 12 nodes",
        "[df-tk-terms] nodes=3 with_term=3 bad_term=0 aux_nonzero=0 face_fail=0 "
        "terms=5 rows=12 mint=1,2,4,6,10,49,50",
        "0\t2\t1\t5\t1\t0\t0\t0\t0",
        "1\t2\t1\t5\t1\t0\t0\t0\t0",
        "2\t10\t1\t5\t1\t0\t0\t0\t0",
        "wrote build/x.cir"])
    assert not CT.dump_strip_face_problems(flag_ok, plain)[0], "M4 正控失败"
    extra_row = flag_ok.replace("wrote build/x.cir",
                                "3\t2\t1\t5\t1\t0\t0\t0\t0\nwrote build/x.cir")
    cases.append(("M4/#2026-09-16-26 剔除面：多印一行数据行（未计数）",
                  old_strip_compare_ok(extra_row, plain),
                  CT.dump_strip_face_problems(extra_row, plain)[0]))
    stray = flag_ok.replace("ccr ok: 12 nodes",
                            "ccr ok: 12 nodes\n9\t9\t9\t9\t9\t9\t9\t9\t9")
    cases.append(("M4/#2026-09-16-26 剔除面：非 dump 节处混入数据行",
                  old_strip_compare_ok(stray, plain),
                  CT.dump_strip_face_problems(stray, plain)[0]))
    reorder = flag_ok.replace("1\t2\t1\t5\t1\t0\t0\t0\t0",
                              "7\t2\t1\t5\t1\t0\t0\t0\t0")
    cases.append(("M4/#2026-09-16-26 剔除面：数据行序数错（同数量换行——序数断言维度）",
                  old_strip_compare_ok(reorder, plain),
                  CT.dump_strip_face_problems(reorder, plain)[0]))

    # ── 汇总 ───────────────────────────────────────────────────────────
    bad_cases = []
    for c in cases:
        name, weak_ok, strong_probs = c[0], c[1], c[2]
        clean = c[3] if len(c) > 3 else {}
        expect_clean = clean.get("expect_strong_clean", False)
        if expect_clean:
            good = weak_ok and not strong_probs
            why = "正控：新判定依据必须零问题" if good else "正控失败"
        else:
            good = weak_ok and bool(strong_probs)
            why = ("旧形态骗得过（绿）+ 新形态检出（红）" if good
                   else f"旧绿={weak_ok} 新问题数={len(strong_probs)}")
        print(f"[{'PASS' if good else 'FAIL'}] {name} —— {why}")
        if not good:
            bad_cases.append(name)
    n_mut = sum(1 for c in cases if not (len(c) > 3 and c[3]))
    total = len(cases)
    print(f"[criteria-mutations] {total - len(bad_cases)}/{total} PASS"
          f"（突变体 {n_mut} 例 + 正控 {len(cases) - n_mut} 例；"
          f"每例 = 旧形态绿 ∧ 新形态红）")
    return 0 if not bad_cases else 1


if __name__ == "__main__":
    sys.exit(main())
