#!/usr/bin/env python3
"""V6 T0-05/M0：`tools/v6_migrate.py` 的判定面（纯 Python，无编译器依赖）。

覆盖：
  R1  `self` / `&self` / `&mut self` / `Self` -> `this`（区分接收者与类型位）
  R2  `continue` -> `next`（含 `next` 标识符冲突负例）
  R3  `, pub:` / `pub fn` -> `@[!pub]`（含位置/缩进、非函数 `pub` 落点）
  R4  `0x`/`0b`/`0o` -> 十进制（注释/字符串不参与）
  R5  `struct` 声明 -> `type ... = <...>`（layout 子句/非字段行 = 不可转换登记）
  R6  `Type { f = v }` -> `<f: v>`（单行/多行/嵌套/空；Pattern = 不可转换登记）
  R7  `@ffi`/`@hotpatch`/`flow`/执行域标签形 -> `@[..]`；不确定的登记
  R8  不可转换类别：跨行圆括号、cast/auto、字符串插值
  R9  反向规范化：可逆文件纯文本逐字节还原；全部文件 ledger 逐字节还原
  R10 CLI 接口（migrate/check/reverse --ledger/report），且不原地改文件

判定纪律：本套件只测“工具是否按登记的规则机械改写”，不声明任何 V6 语义已实现，
也不把结构名消失等不可逆变化当成仍可双向对拍。
"""

import json
import os
import subprocess
import sys
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOLS = os.path.join(BASE, 'tools')
sys.path.insert(0, TOOLS)
import v6_migrate as M  # noqa: E402

PASSED = 0
FAILED = 0


def check(name, fn):
    global PASSED, FAILED
    try:
        fn()
    except Exception as exc:
        FAILED += 1
        print(f'[FAIL] {name}: {type(exc).__name__}: {exc}')
    else:
        PASSED += 1
        print(f'[PASS] {name}')


def eq(actual, expected, what=''):
    if actual != expected:
        raise AssertionError(f'{what}: {actual!r} != {expected!r}')


def has(text, needle):
    if needle not in text:
        raise AssertionError(f'缺少 {needle!r}；实际：\n{text}')


def lacks(text, needle):
    if needle in text:
        raise AssertionError(f'不应出现 {needle!r}；实际：\n{text}')


def rules(res):
    return {r.rule for r in res.untranslatable}


def irrev_rules(res):
    return [r.rule for r in res.irreversible]


def roundtrip_ok(src, res):
    ok, msgs = M.verify_roundtrip(src, res)
    if not ok:
        raise AssertionError('反向规范化失败：' + '；'.join(msgs))


# ── R1 self / Self ───────────────────────────────────────────────────────────
def r1_self_forms():
    src = (
        'impl Point:\n'
        '    fn norm(&self) -> int:\n'
        '        return self.x\n'
        '    fn move_by(&mut self, dx: int):\n'
        '        self.x = self.x + dx\n'
        '    fn same(&self, other: &Self) -> Self:\n'
        '        return self\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    has(res.text, 'fn norm(&this) -> int')
    has(res.text, 'fn move_by(&mut this, dx: int)')
    has(res.text, 'other: &this')
    has(res.text, '-> this:')
    lacks(res.text, 'self')
    lacks(res.text, 'Self')
    eq(res.applied.get('self_receiver_to_this'), 7, 'receiver count')
    eq(res.applied.get('self_type_to_this'), 2, 'type count')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r1_self_collision():
    src = 'fn f():\n    this := 1\n    self.x = this\n'
    res = M.migrate_text(src)
    eq(res.status, 'untranslatable', 'status')
    has(res.text, 'self.x')
    has(rules(res), 'this_identifier_ambiguity')
    has(rules(res), 'self_this_collision')
    roundtrip_ok(src, res)


def r1_lexical_isolation():
    src = (
        '// self Self continue 0x10\n'
        'fn f():\n'
        '    s := "self Self continue 0x10"\n'
        '    return s\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    eq(res.applied, {}, '无 token 级替换')
    has(res.text, '// self Self continue 0x10')
    has(res.text, '"self Self continue 0x10"')


# ── R2 continue ─────────────────────────────────────────────────────────────
def r2_continue():
    src = 'fn f():\n    loop:\n        if done:\n            continue\n'
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    has(res.text, '            next\n')
    eq(res.applied.get('continue_to_next'), 1, 'continue count')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r2_next_collision():
    src = 'fn f():\n    next := alloc(8)\n    loop:\n        continue\n'
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    has(res.text, 'next_slot := alloc(8)')
    has(res.text, '        next\n')
    eq(res.applied.get('next_ident_rename'), 1, 'next rename count')
    eq(res.applied.get('continue_to_next'), 1, 'continue count')
    has(irrev_rules(res), 'next_ident_rename')
    roundtrip_ok(src, res)


# ── R3 visibility ───────────────────────────────────────────────────────────
def r3_fn_tail_pub():
    src = (
        'fn top(a: int) -> int, pub:\n'
        '    return a\n'
        'impl P:\n'
        '    fn m(&self) -> int, pub:\n'
        '        return self.x\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    has(res.text, '@[!pub]\nfn top(a: int) -> int:')
    has(res.text, '    @[!pub]\n    fn m(&this) -> int:')
    lacks(res.text, ', pub:')
    eq(res.applied.get('fn_pub_tag'), 2, 'pub tag count')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r3_pub_prefix():
    src = 'pub fn f(x: int), pub:\n    return x\n'
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    eq(res.text.count('@[!pub]'), 1, '只应有一个标签组')
    lacks(res.text, 'pub fn')
    has(irrev_rules(res), 'pub_prefix_to_tag')
    roundtrip_ok(src, res)


def r3_pub_other_positions():
    src = (
        'G : int, pub = 1\n'
        'enum E, pub:\n'
        ' | A\n'
        'interface I, pub:\n'
        '    fn f(&self)\n'
        'type T = int, pub\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    has(res.text, 'G : int, pub = 1')  # 绑定标签保留（V6 §2.6 缺口，见工具注）
    has(res.text, 'enum E:')
    has(res.text, 'interface I:')
    has(res.text, 'type T = int')
    lacks(res.text, 'enum E, pub')
    eq(res.applied.get('pub_binding_dropped'), None, 'binding pub 不再删除')
    eq(res.applied.get('pub_decl_dropped'), 3, 'decl pub')
    roundtrip_ok(src, res)


def r3_struct_field_pub():
    src = 'struct S:\n    a: int, pub\n    b: int\n'
    res = M.migrate_text(src)
    has(res.text, '    a: int\n')
    eq(res.applied.get('pub_field_dropped'), 1, 'field pub')
    has(irrev_rules(res), 'pub_field_dropped')
    roundtrip_ok(src, res)


def r3_lexical_negative():
    src = 'fn f():\n    s := "fn g(), pub:"\n    publish := 1\n    return s\n'
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    eq(res.applied, {}, '不应匹配字符串/前缀标识符')
    has(res.text, 'publish := 1')


# ── R4 numeric literals ─────────────────────────────────────────────────────
def r4_numeric():
    src = (
        '// 0x10 0b101 0o17\n'
        'fn f() -> int:\n'
        '    a := 0x10\n'
        '    b := 0b101\n'
        '    c := 0o17\n'
        '    d := 0x1_F\n'
        '    e := -0x10\n'
        '    s := "0x10"\n'
        '    return a\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    has(res.text, 'a := 16')
    has(res.text, 'b := 5')
    has(res.text, 'c := 15')
    has(res.text, 'd := 31')
    has(res.text, 'e := -16')
    has(res.text, '// 0x10 0b101 0o17')
    has(res.text, '"0x10"')
    eq(res.applied.get('hex_to_decimal'), 3, 'hex count')
    eq(res.applied.get('binary_to_decimal'), 1, 'binary count')
    eq(res.applied.get('octal_to_decimal'), 1, 'octal count')
    eq(sum(1 for r in res.irreversible if r.rule.endswith('_to_decimal')), 5,
       '不可逆登记')
    roundtrip_ok(src, res)


def r4_decimal_untouched():
    src = 'fn f():\n    a := 16\n    b := 3.14\n    return a\n'
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    eq(res.applied, {}, '十进制不变')


# ── R5 struct declarations ──────────────────────────────────────────────────
def r5_struct_decl():
    src = (
        'struct Point:\n'
        '    x: int\n'
        '    y: int\n'
        '\n'
        'fn f() -> int:\n'
        '    return 0\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    eq(res.text.count('type Point = <'), 1, 'type alias')
    has(res.text, '    x: int\n')
    has(res.text, '    y: int\n')
    has(res.text, '\n>\n')
    lacks(res.text, 'struct Point')
    eq(res.applied.get('struct_decl_to_type_alias'), 1, 'decl count')
    has(irrev_rules(res), 'struct_decl_to_type_alias')
    roundtrip_ok(src, res)


def r5_empty_struct():
    src = 'struct Empty:\n'
    res = M.migrate_text(src)
    eq(res.text, 'type Empty = <>\n', '空 struct')
    eq(res.applied.get('struct_decl_to_type_alias'), 1, 'decl count')
    roundtrip_ok(src, res)


def r5_struct_pub_and_comment():
    src = 'pub struct S, pub:  // keep\n    a: int\n'
    res = M.migrate_text(src)
    has(res.text, 'type S = <  // keep\n')
    has(irrev_rules(res), 'pub_decl_dropped')
    roundtrip_ok(src, res)


def r5_struct_trailing_commas():
    src = (
        'struct Layout, pub:\n'
        '    a: int, pub,\n'
        '    b: int,\n'
    )
    res = M.migrate_text(src)
    has(res.text, '    a: int\n')
    has(res.text, '    b: int\n')
    lacks(res.text, 'int,')
    eq(res.applied.get('pub_field_dropped'), 1, 'field pub')
    roundtrip_ok(src, res)


def r5_struct_multifield_lines():
    src = (
        'struct Argv4:\n'
        '    a: string, b: string, c: string, d: int\n'
    )
    res = M.migrate_text(src)
    has(res.text, '    a: string\n    b: string\n    c: string\n    d: int\n')
    eq(res.text.count('\n    '), 4, '每个字段一行')
    roundtrip_ok(src, res)


def r5_struct_layout_negative():
    src = 'struct H layout(packed, align(4)):\n    a: bool\n'
    res = M.migrate_text(src)
    eq(res.status, 'untranslatable', 'status')
    eq(res.text, src, '不猜测：原文保留')
    has(rules(res), 'struct_layout_clause')
    roundtrip_ok(src, res)


def r5_struct_field_shape_negative():
    src = 'struct S:\n    fn f():\n        return 1\n'
    res = M.migrate_text(src)
    eq(res.status, 'untranslatable', 'status')
    has(rules(res), 'struct_field_shape')
    eq(res.text, src, '不猜测：原文保留')
    roundtrip_ok(src, res)


# ── R6 struct literals ──────────────────────────────────────────────────────
def r6_single_line():
    src = 'fn f():\n    p := Point { x = 1, y = 2 }\n'
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    has(res.text, 'p := <x: 1, y: 2>')
    lacks(res.text, 'Point')
    eq(res.applied.get('struct_literal_to_named_relation'), 1, 'literal count')
    has(irrev_rules(res), 'struct_literal_to_named_relation')
    roundtrip_ok(src, res)


def r6_nested_and_empty():
    src = (
        'fn f():\n'
        '    a := Outer { inner = Inner { x = 1 }, y = S {} }\n'
    )
    res = M.migrate_text(src)
    has(res.text, 'a := <inner: <x: 1>, y: <>')
    eq(res.applied.get('struct_literal_to_named_relation'), 3, '三个字面量')
    roundtrip_ok(src, res)


def r6_multiline():
    src = (
        'fn f():\n'
        '    a := Point {\n'
        '        x = 1,\n'
        '        y = 2,\n'
        '        }\n'
    )
    res = M.migrate_text(src)
    has(res.text, '    a := <\n')
    has(res.text, '        x: 1\n')
    has(res.text, '        y: 2\n')
    has(res.text, '    >\n')
    lacks(res.text, '1,')
    roundtrip_ok(src, res)


def r6_pattern_negative():
    src = (
        'fn f(p):\n'
        '    match p:\n'
        '        | Point { x = 1 } => 1\n'
        '        | _ => 0\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'untranslatable', 'status')
    eq(res.text, src, 'Pattern 不改写')
    has(rules(res), 'struct_pattern')
    roundtrip_ok(src, res)


def r6_dynamic_map_untouched():
    src = 'fn f():\n    a := {"theme": "dark"}\n'
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    eq(res.text, src, '动态映射不动')


# ── R7 tags ─────────────────────────────────────────────────────────────────
def r7_ffi_extern():
    src = '@ffi("Python")\nextern fn py_call(obj: dyn) -> dyn\n'
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    has(res.text, '@[!ffi("Python")]')
    has(res.text, '@[!extern]\nfn py_call')
    lacks(res.text, 'extern fn')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r7_hotpatch():
    src = '@hotpatch(ver=1)\nfn h(x: dyn) -> dyn:\n    return x\n\n@hotpatch\nfn g(x: dyn) -> dyn:\n    return x\n'
    res = M.migrate_text(src)
    has(res.text, '@[!hotpatch(ver=1)]')
    has(res.text, '@[!hotpatch]')
    eq(res.applied.get('hotpatch_tag'), 2, 'hotpatch count')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r7_extern_no_body_pub():
    src = '@ffi("C")\nextern fn f(x: int) -> int, pub\n'
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    has(res.text, '@[!pub]')
    has(res.text, '@[!extern]')
    lacks(res.text, ', pub')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r7_flow():
    src = 'flow counter():\n    yield 1\n'
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    has(res.text, '@[!flow]\nfn counter():')
    lacks(res.text, 'flow counter')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r7_domains():
    src = (
        '@preferredDomain(gpu)\n'
        'fn transform(data: [dex]) -> [dex]:\n'
        '    return data\n'
        '\n'
        '@executionDomain(fpgaA)\n'
        'fn encode(x: int) -> int:\n'
        '    return x\n'
        '\n'
        'fn f():\n'
        '    @preferredDomain(gpu)\n'
        '    loop:\n'
        '        work()\n'
        '    @executionDomain(fpgaA)\n'
        '    unsafe:\n'
        '        work()\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    has(res.text, '@[executionDomain(gpu)]')
    has(res.text, '@[!executionDomain(fpgaA)]')
    has(res.text, '    @executionDomain(gpu)\n    loop:')
    has(res.text, '    @!executionDomain(fpgaA)\n    unsafe:')
    eq(res.applied.get('execution_domain_tag'), 2, '函数标签')
    eq(res.applied.get('region_domain_tag'), 2, '局部 Region')
    roundtrip_ok(src, res)
    eq(M.reverse_text(res.text).text, src, '纯文本反向')


def r7_comptime_untouched():
    src = (
        '@comptime:\n'
        '    value := calculate()\n'
        '\n'
        'fn f():\n'
        '    r := @comptime(square(12))\n'
        '    return r\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'clean', 'status')
    eq(res.text, src, '@comptime 两种形式都不动')


def r7_removed_annotations():
    src = (
        'fn f() -> int:\n'
        '    @fast\n'
        '    @unroll(4)\n'
        '    r := @inline(f)(3)\n'
        '    return r\n'
    )
    res = M.migrate_text(src)
    eq(res.status, 'untranslatable', 'status')
    has(rules(res), 'removed_source_annotation')
    eq(res.text, src, '不能机械映射的注解原文保留')
    roundtrip_ok(src, res)


# ── R8 untranslatable categories ───────────────────────────────────────────
def r8_multiline_paren():
    src = 'fn f():\n    a := g(1,\n        2)\n'
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    eq(res.text, 'fn f():\n    a := g(1, 2)\n', '跨行圆括号折叠为单行')
    eq(res.applied.get('multiline_paren_fold'), 1, 'fold count')
    has(irrev_rules(res), 'multiline_paren_fold')
    roundtrip_ok(src, res)


def r8_multiline_paren_comment():
    src = ('fn f():\n    a := g(1, // keep\n'
           '        2)\n')
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    eq(res.text, 'fn f():\n    a := g(1, /* keep */ 2)\n',
       '组内行注释转为单行块注释')
    eq(res.applied.get('paren_line_comment_to_block'), 1, 'comment count')
    roundtrip_ok(src, res)


def r8_match_arm_bar():
    src = ('fn f(x: int) -> int:\n'
           '    return match x:\n'
           '        1 => 10\n'
           '        2 => 20\n'
           '        _ => 0\n')
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    eq(res.text,
       'fn f(x: int) -> int:\n'
       '    return match x:\n'
       '        | 1 => 10\n'
       '        | 2 => 20\n'
       '        | _ => 0\n',
       '跨行 Match 臂首补 |')
    eq(res.applied.get('match_arm_bar'), 3, 'arm count')
    has(irrev_rules(res), 'match_arm_bar')
    roundtrip_ok(src, res)


def r8_arrow_colon_arm():
    src = ('fn f(x: int) -> int:\n'
           '    return match x:\n'
           '        | 1 =>:\n'
           '            return 2\n'
           '        | _ =>:\n'
           '            return 0\n')
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    eq(res.text,
       'fn f(x: int) -> int:\n'
       '    return match x:\n'
       '        | 1:\n'
       '            return 2\n'
       '        | _:\n'
       '            return 0\n',
       '旧 =>: 臂体改 : 过程体')
    eq(res.applied.get('arrow_colon_arm'), 2, 'arm count')
    has(irrev_rules(res), 'arrow_colon_arm')
    roundtrip_ok(src, res)


def r8_cast_auto():
    src = 'fn f(x):\n    a := x cast int\n    b : auto = 1\n'
    res = M.migrate_text(src)
    eq(res.status, 'untranslatable', 'status')
    has(rules(res), 'cast_conversion')
    eq(res.text, 'fn f(x):\n    a := x cast int\n    b : . = 1\n',
       'auto -> .；cast 原文保留')
    has(irrev_rules(res), 'auto_to_inferred_placeholder')
    roundtrip_ok(src, res)


def r8_auto_placeholder():
    src = 'G : auto, pub, mut = 42\n'
    res = M.migrate_text(src)
    eq(res.status, 'irreversible', 'status')
    eq(res.text, 'G : ., pub, mut = 42\n', 'auto -> .；绑定 pub 标签保留')
    eq(res.applied.get('auto_to_inferred_placeholder'), 1, 'auto count')
    has(irrev_rules(res), 'auto_to_inferred_placeholder')
    roundtrip_ok(src, res)


def r8_string_interpolation():
    src = 'fn f(name: string) -> string:\n    return "hi ${name}"\n'
    res = M.migrate_text(src)
    eq(res.status, 'untranslatable', 'status')
    has(rules(res), 'string_interpolation')
    eq(res.text, src, '插值内嵌表达式不猜')
    # 原始字符串不解释插值；转义 `\${` 也不是插值洞。
    for raw in ('fn f():\n    return r"${x}"\n',
                'fn f():\n    return "\\${x}"\n'):
        res = M.migrate_text(raw)
        eq(res.status, 'clean', '原始/转义字符串不应登记插值')


# ── R9 roundtrip ────────────────────────────────────────────────────────────
REVERSIBLE_SAMPLE = (
    'impl Point:\n'
    '    fn eq(&self, other: &Self) -> bool, pub:\n'
    '        if self.x == other.x:\n'
    '            continue\n'
    '        return false\n'
    '\n'
    '@ffi("Python")\n'
    'extern fn py_call(obj: dyn) -> dyn\n'
    '\n'
    '@hotpatch(ver=1)\n'
    'fn handle(x: dyn) -> dyn:\n'
    '    return x\n'
    '\n'
    '@preferredDomain(gpu)\n'
    'fn transform(data: [dex]) -> [dex]:\n'
    '    return data\n'
    '\n'
    'flow counter():\n'
    '    yield 1\n'
)


def r9_reversible_roundtrip():
    res = M.migrate_text(REVERSIBLE_SAMPLE)
    eq(res.status, 'clean', 'status')
    ok, msgs = M.verify_roundtrip(REVERSIBLE_SAMPLE, res)
    if not ok:
        raise AssertionError('；'.join(msgs))
    rev = M.reverse_text(res.text)
    eq(rev.text, REVERSIBLE_SAMPLE, '纯文本反向逐字节')
    eq(rev.ambiguous, [], '无歧义')


IRREVERSIBLE_SAMPLE = (
    'struct Point:\n'
    '    x: int\n'
    '\n'
    'fn main() -> int:\n'
    '    p := Point { x = 0x10 }\n'
    '    return p.x\n'
)


def r9_ledger_roundtrip():
    res = M.migrate_text(IRREVERSIBLE_SAMPLE)
    eq(res.status, 'irreversible', 'status')
    restored = M.reverse_with_ledger(res.text, json.loads(json.dumps(res.ledger())))
    eq(restored, IRREVERSIBLE_SAMPLE, 'ledger 逐字节还原（含不可逆规则）')
    ok, msgs = M.verify_roundtrip(IRREVERSIBLE_SAMPLE, res)
    if not ok:
        raise AssertionError('；'.join(msgs))
    rev = M.reverse_text(res.text)
    got = {r.rule for r in rev.ambiguous}
    has(got, 'named_relation_literal_irreversible')
    has(got, 'struct_decl_alias_irreversible')


def r9_rule_table_complete():
    res = M.migrate_text(IRREVERSIBLE_SAMPLE)
    for key in res.applied:
        if key == 'function_tags':
            continue
        if key not in M.RULES:
            raise AssertionError(f'applied 规则未登记在 RULES：{key}')
    for rec in res.irreversible:
        if rec.rule not in M.RULES:
            raise AssertionError(f'irreversible 规则未登记在 RULES：{rec.rule}')


def r9_verify_not_vacuous():
    # ① 删掉不可逆登记 ⇒ 校验必须转红。
    res = M.migrate_text(IRREVERSIBLE_SAMPLE)
    res.irreversible = []
    ok, _ = M.verify_roundtrip(IRREVERSIBLE_SAMPLE, res)
    if ok:
        raise AssertionError('删除 irreversible 登记后 verify 仍通过（判定依据无效）')
    # ② 篡改迁移文本 ⇒ ledger 对拍必须转红。
    res = M.migrate_text('fn f():\n    continue\n')
    res.text = res.text.replace('next', 'next ') + '\n'
    ok, _ = M.verify_roundtrip('fn f():\n    continue\n', res)
    if ok:
        raise AssertionError('篡改文本后 verify 仍通过（判定依据无效）')
    # ③ ledger 位置被篡改 ⇒ 精确反向必须拒绝。
    res = M.migrate_text(IRREVERSIBLE_SAMPLE)
    led = json.loads(json.dumps(res.ledger()))
    led[0]['new'] = led[0]['new'] + 'x'
    try:
        M.reverse_with_ledger(res.text, led)
    except M.MigrateError:
        pass
    else:
        raise AssertionError('ledger 被篡改后 reverse_with_ledger 未拒绝')


# ── R10 CLI ─────────────────────────────────────────────────────────────────
def _run(args):
    return subprocess.run([sys.executable, os.path.join(TOOLS, 'v6_migrate.py')] + args,
                          capture_output=True, text=True, cwd=BASE)


def r10_cli_migrate_check_reverse():
    with tempfile.TemporaryDirectory() as td:
        srcp = os.path.join(td, 'sample.cr')
        outp = os.path.join(td, 'sample.v6.cr')
        ledp = os.path.join(td, 'sample.ledger.json')
        backp = os.path.join(td, 'sample.back.cr')
        text = 'fn f(a: int) -> int, pub:\n    return a\n'
        with open(srcp, 'w', encoding='utf-8') as fh:
            fh.write(text)
        p = _run(['check', srcp])
        eq(p.returncode, 0, 'check rc >' + p.stdout + p.stderr)
        has(p.stdout, '[PASS]')
        p = _run(['migrate', srcp, '--output', outp, '--ledger-out', ledp])
        eq(p.returncode, 0, 'migrate rc')
        has(open(outp, encoding='utf-8').read(), '@[!pub]')
        eq(open(srcp, encoding='utf-8').read(), text, '默认不原地改源文件')
        p = _run(['reverse', outp, '--ledger', ledp, '--output', backp])
        eq(p.returncode, 0, 'reverse rc')
        eq(open(backp, encoding='utf-8').read(), text, 'CLI ledger 反向')


def r10_cli_report():
    with tempfile.TemporaryDirectory() as td:
        with open(os.path.join(td, 'a.cr'), 'w', encoding='utf-8') as fh:
            fh.write('fn f():\n    continue\n')
        with open(os.path.join(td, 'b.cr'), 'w', encoding='utf-8') as fh:
            fh.write('fn f():\n    a := g(1,\n        2)\n')
        with open(os.path.join(td, 'c.cr'), 'w', encoding='utf-8') as fh:
            fh.write('fn f(x):\n    a := x cast int\n')
        p = _run(['report', td, '--json'])
        eq(p.returncode, 0, 'report rc')
        data = json.loads(p.stdout)
        eq(data['totals']['files'], 3, 'files')
        eq(data['totals']['clean'], 1, 'clean')
        eq(data['totals']['untranslatable'], 1, 'untranslatable')
        eq(data['totals']['irreversible'], 1, 'irreversible')
        eq(data['untranslatable_categories'].get('cast_conversion'), 1, '类别')
        p = _run(['report', td, '--details'])
        eq(p.returncode, 0, 'report --details rc')
        has(p.stdout, 'b.cr')
        has(p.stdout, 'multiline_paren_fold')


def main():
    cases = [
        ('R1 self/Self 接收者与类型位', r1_self_forms),
        ('R1 this 标识符冲突负例', r1_self_collision),
        ('R1 注释/字符串不参与替换', r1_lexical_isolation),
        ('R2 continue -> next', r2_continue),
        ('R2 next 标识符冲突负例', r2_next_collision),
        ('R3 函数尾 , pub:', r3_fn_tail_pub),
        ('R3 pub fn 前缀', r3_pub_prefix),
        ('R3 非函数 pub 落点', r3_pub_other_positions),
        ('R3 struct 字段 pub', r3_struct_field_pub),
        ('R3 pub 词法负例', r3_lexical_negative),
        ('R4 0x/0b/0o -> 十进制', r4_numeric),
        ('R4 十进制不动', r4_decimal_untouched),
        ('R5 struct 声明 -> type alias', r5_struct_decl),
        ('R5 空 struct', r5_empty_struct),
        ('R5 pub struct 与行尾注释', r5_struct_pub_and_comment),
        ('R5 struct 字段尾逗号', r5_struct_trailing_commas),
        ('R5 struct 单行多字段拆分', r5_struct_multifield_lines),
        ('R5 layout 子句负例', r5_struct_layout_negative),
        ('R5 非字段行负例', r5_struct_field_shape_negative),
        ('R6 单行 struct 字面量', r6_single_line),
        ('R6 嵌套/空 struct 字面量', r6_nested_and_empty),
        ('R6 多行 struct 字面量', r6_multiline),
        ('R6 struct Pattern 负例', r6_pattern_negative),
        ('R6 动态映射不动', r6_dynamic_map_untouched),
        ('R7 @ffi + extern', r7_ffi_extern),
        ('R7 @hotpatch', r7_hotpatch),
        ('R7 无体 extern 的 , pub', r7_extern_no_body_pub),
        ('R7 flow 声明', r7_flow),
        ('R7 执行域函数/Region', r7_domains),
        ('R7 @comptime 形式不动', r7_comptime_untouched),
        ('R7 无 V6 映射的注解', r7_removed_annotations),
        ('R8 跨行圆括号', r8_multiline_paren),
        ('R8 跨行圆括号内的行注释', r8_multiline_paren_comment),
        ('R8 跨行 Match 臂补齐 |', r8_match_arm_bar),
        ('R8 旧 =>: 臂体', r8_arrow_colon_arm),
        ('R8 cast/auto', r8_cast_auto),
        ('R8 auto -> .', r8_auto_placeholder),
        ('R8 字符串插值', r8_string_interpolation),
        ('R9 可逆文件纯文本反向', r9_reversible_roundtrip),
        ('R9 ledger 逐字节反向', r9_ledger_roundtrip),
        ('R9 规则表完备', r9_rule_table_complete),
        ('R9 校验非空转（突变自证）', r9_verify_not_vacuous),
        ('R10 CLI migrate/check/reverse', r10_cli_migrate_check_reverse),
        ('R10 CLI report', r10_cli_report),
    ]
    for name, fn in cases:
        check(name, fn)
    total = PASSED + FAILED
    print(f'{PASSED}/{total} 通过' + ('' if FAILED == 0 else f'，{FAILED} 失败'))
    return 0 if FAILED == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
