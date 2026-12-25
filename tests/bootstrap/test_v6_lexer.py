#!/usr/bin/env python3
"""V6 M0 词法与布局层（bootstrap `Lexer(..., v6=True)`）。

判定出处：`docs/developer/syntax.md` §1.1–1.6。
覆盖：嵌套注释、标识符、关键字两层分类、统一十进制字面量、字符串族（原始/
三引号/插值边界）、新运算符最长匹配、Layout region（`()` 单行、`[]`/`{}`/`<>`
开 region）、诊断 fail-loud。另含 v4 默认路径不回归的正控。
"""
import sys

sys.path.insert(0, 'bootstrap')

from corec.frontend.lexer import Lexer
from corec.syntax.tokens import TokenType, v6_keyword_class

passed = 0
failed = 0

LAYOUT = (TokenType.NEWLINE, TokenType.INDENT, TokenType.DEDENT, TokenType.EOF)


def lex(src, v6=True, filename="<v6-test>"):
    return Lexer(src, filename=filename, v6=v6).tokenize()


def sig(src, v6=True):
    """去掉布局 token 后的 (类型名, 词素) 序列。"""
    return [(t.type.name, t.lexeme) for t in lex(src, v6) if t.type not in LAYOUT]


def types(src, v6=True):
    return [t.type for t in lex(src, v6) if t.type not in LAYOUT]


def layout_types(src, v6=True):
    return [t.type for t in lex(src, v6)
            if t.type in (TokenType.NEWLINE, TokenType.INDENT, TokenType.DEDENT)]


def check(name, fn):
    global passed, failed
    try:
        fn()
        print(f"[PASS] {name}")
        passed += 1
    except Exception as e:
        print(f"[FAIL] {name}: {e}")
        failed += 1


def eq(got, expected, what="value"):
    if got != expected:
        raise AssertionError(f"{what}: expected {expected!r}, got {got!r}")


def expect_error(src, needle=None):
    try:
        lex(src)
    except SyntaxError as e:
        if needle is not None and needle not in str(e):
            raise AssertionError(
                f"error message {str(e)!r} does not contain {needle!r}")
        return
    raise AssertionError(f"expected SyntaxError for {src!r}, none raised")


# ══════════════════════════════════════════════════════════════════════════
# 0. v4 默认路径不回归（v6 参数默认 False；v4 语料行为不变）
# ══════════════════════════════════════════════════════════════════════════
def v4_default_is_v4():
    toks = Lexer('in self 0x1f').tokenize()
    eq([t.type for t in toks if t.type not in LAYOUT],
       [TokenType.IN, TokenType.SELF, TokenType.INT_LIT])
    eq(toks[0].line, 1)


def v4_prefixed_numbers_still_work():
    toks = Lexer('0x1f 0o17 0b1010').tokenize()
    eq([int(t.lexeme) for t in toks if t.type == TokenType.INT_LIT],
       [31, 15, 10])


def v4_block_comment_is_not_nested():
    # v4 在第一个 `*/` 结束块注释：` c */` 仍是 token。
    got = [(t.type.name, t.lexeme) for t in Lexer('/* a /* b */ c */').tokenize()
           if t.type not in LAYOUT]
    eq(got, [('IDENT', 'c'), ('STAR', '*'), ('SLASH', '/')])


def v4_suppresses_layout_in_brackets():
    # v4 在 `[]` 内不产生 NEWLINE/INDENT/DEDENT（隐式续行）。
    eq(layout_types('x := [\n    1\n]\n', v6=False), [TokenType.NEWLINE])


# ══════════════════════════════════════════════════════════════════════════
# 1. 注释（§1.1）：`//` 与可嵌套 `/* */`；注释不产生 token
# ══════════════════════════════════════════════════════════════════════════
def comments_produce_no_tokens():
    eq(sig('// line\nx := 1 /* block */\n'),
       [('IDENT', 'x'), ('COLON_EQ', ':='), ('INT_LIT', '1')])


def nested_block_comment():
    eq(sig('/* a /* b /* c */ */ d */x'),
       [('IDENT', 'x')])


def multiline_nested_comment():
    eq(sig('/* a\n /* b */\n c */\nx'),
       [('IDENT', 'x')])


def comment_only_lines_keep_layout_anchor():
    src = 'fn f():\n    x := 1\n    // note\n\n    /* a /* b */ c */\n    y := 2\n'
    toks = lex(src)
    # 注释行/空行不产生额外 NEWLINE：两条语句各一次行尾 NEWLINE。
    eq(sum(1 for t in toks if t.type == TokenType.NEWLINE), 3)
    eq([t.lexeme for t in toks if t.type == TokenType.IDENT], ['f', 'x', 'y'])


def line_comment_does_not_open_block():
    eq(sig('// /*\nx'), [('IDENT', 'x')])


def unterminated_block_comment():
    expect_error('/* unterminated', 'unterminated block comment')


def unterminated_nested_block_comment():
    expect_error('/* /* */', 'unterminated block comment')


def comment_between_operators():
    eq(sig('a /* + */ + b'),
       [('IDENT', 'a'), ('PLUS', '+'), ('IDENT', 'b')])


# ══════════════════════════════════════════════════════════════════════════
# 2. 标识符（§1.2）与关键字两层分类（§1.3）
# ══════════════════════════════════════════════════════════════════════════
def identifiers():
    got = sig("foo _bar x1 a'b _ _x _1 a'' é")
    eq(got, [
        ('IDENT', 'foo'), ('IDENT', '_bar'), ('IDENT', 'x1'),
        ('IDENT', "a'b"), ('UNDERSCORE', '_'), ('IDENT', '_x'),
        ('IDENT', '_1'), ('IDENT', "a''"), ('IDENT', 'é'),
    ])


def global_keywords():
    words = ('fn mut return if else loop while for break next enum interface '
             'impl match import mod go await unsafe yield type catch').split()
    expected = [
        TokenType.FN, TokenType.MUT, TokenType.RETURN, TokenType.IF,
        TokenType.ELSE, TokenType.LOOP, TokenType.WHILE, TokenType.FOR,
        TokenType.BREAK, TokenType.NEXT, TokenType.ENUM, TokenType.INTERFACE,
        TokenType.IMPL, TokenType.MATCH, TokenType.IMPORT, TokenType.MOD,
        TokenType.GO, TokenType.AWAIT, TokenType.UNSAFE, TokenType.YIELD,
        TokenType.TYPE, TokenType.CATCH,
    ]
    eq([t.type for t in lex(' '.join(words)) if t.type not in LAYOUT], expected)
    for w in words:
        eq(v6_keyword_class(w), 'global', f'class({w})')


def contextual_keywords_are_ident():
    words = 'in and as fileid this forall exists result old'.split()
    eq(types(' '.join(words)), [TokenType.IDENT] * len(words))
    for w in words:
        eq(v6_keyword_class(w), 'contextual', f'class({w})')


def retired_v4_keywords_are_ident():
    words = ('struct pub self auto cast flow continue unit never dyn extern '
             'fail spec is').split()
    eq(types(' '.join(words)), [TokenType.IDENT] * len(words))
    for w in words:
        eq(v6_keyword_class(w), None, f'class({w})')


def literals_are_not_keywords():
    eq(types('true false none'),
       [TokenType.TRUE, TokenType.FALSE, TokenType.NONE])
    for w in ('true', 'false', 'none'):
        eq(v6_keyword_class(w), 'literal', f'class({w})')
    # 普通状态构造器与已退役构造器都是普通标识符（§1.3.4）。
    eq(types('Ok Err some None Some'), [TokenType.IDENT] * 5)


def builtin_type_names_are_ident():
    # §1.3.3：内建类型名由类型环境提供，**不是**全局保留关键字。
    names = 'int dex bool string unit never dyn'.split()
    eq(types(' '.join(names)), [TokenType.IDENT] * len(names))
    for w in names:
        eq(v6_keyword_class(w), None, f'class({w})')


def in_is_not_global_in_v6():
    eq(types('in'), [TokenType.IDENT])
    eq(types('in', v6=False), [TokenType.IN])


def next_is_global_in_v6():
    # §1.3.1 表格把 `next` 列为全局保留关键字（v4 的 `continue` 退役为普通标识符）。
    eq(types('next'), [TokenType.NEXT])
    eq(v6_keyword_class('next'), 'global')


# ══════════════════════════════════════════════════════════════════════════
# 3. 统一字面量（§1.4）：十进制、下划线、指数、浮点；拒绝 0x/0b/0o
# ══════════════════════════════════════════════════════════════════════════
def valid_decimal_literals():
    toks = [t for t in lex('42 0 1_000 3.14 .5 1e-3 1.25e3 1_0.2_5e+2 '
                           '1e1_0 .5e2 0.5')
            if t.type not in LAYOUT]
    eq([(t.type.name, t.lexeme) for t in toks], [
        ('INT_LIT', '42'), ('INT_LIT', '0'), ('INT_LIT', '1000'),
        ('FLOAT_LIT', '3.14'), ('FLOAT_LIT', '.5'),
        ('FLOAT_LIT', '1e-3'), ('FLOAT_LIT', '1.25e3'),
        ('FLOAT_LIT', '10.25e+2'),
        ('FLOAT_LIT', '1e10'), ('FLOAT_LIT', '.5e2'), ('FLOAT_LIT', '0.5'),
    ])


def dot_forms_do_not_collide():
    eq(sig('a.b .5 0..5 0..=10'), [
        ('IDENT', 'a'), ('DOT', '.'), ('IDENT', 'b'),
        ('FLOAT_LIT', '.5'),
        ('INT_LIT', '0'), ('DOT_DOT', '..'), ('INT_LIT', '5'),
        ('INT_LIT', '0'), ('DOT_DOT_EQ', '..='), ('INT_LIT', '10'),
    ])


def rejects_base_prefixed_literals():
    for bad in ('0x1f', '0XFF', '0b101', '0o17', '0B1', '0O7'):
        expect_error(bad, 'base-prefixed')


def rejects_bad_digit_separators():
    for bad in ('1__0', '1_', '1_.0', '1e_3', '.5_', '1_foo'):
        expect_error(bad, None)


def rejects_bad_numeric_shapes():
    for bad in ('123abc', '10f32', '1.2.3', '1e', '1e+', '1e-', '.5.6',
                '1.', '1.e3', '1._0'):
        expect_error(bad, None)


def v4_still_rejects_separators():
    # 对照：v4 的窄词法仍拒绝 `_` 分隔符（v6 才支持）。
    for bad in ('1_000', '1_000.5'):
        try:
            Lexer(bad).tokenize()
        except SyntaxError:
            continue
        raise AssertionError(f'v4 accepted {bad!r}')


# ══════════════════════════════════════════════════════════════════════════
# 4. 字符串族（§1.4 / §9.9）：普通、原始、三引号、插值边界
# ══════════════════════════════════════════════════════════════════════════
def normal_string_and_escapes():
    toks = [t for t in lex('"a\\nb\\t\\"\\\\ \\${x}"') if t.type == TokenType.STRING_LIT]
    eq(len(toks), 1)
    eq(toks[0].lexeme, 'a\nb\t"\\ ${x}')
    eq(toks[0].string_kind, 'normal')
    eq(toks[0].has_interpolation, False)


def empty_strings():
    eq([t.lexeme for t in lex('""') if t.type == TokenType.STRING_LIT], [''])
    # 六个双引号 = 空的三引号多行字符串。
    eq([t.lexeme for t in lex('""""""') if t.type == TokenType.STRING_LIT], [''])


def raw_string_keeps_escapes_and_interp_literal():
    toks = [t for t in lex(r'r"C:\Users\Core ${not_interp}"') if t.type == TokenType.STRING_LIT]
    eq(len(toks), 1)
    eq(toks[0].lexeme, r'C:\Users\Core ${not_interp}')
    eq(toks[0].string_kind, 'raw')
    eq(toks[0].has_interpolation, False)


def raw_multiline_string():
    src = 'r"""a\\n${x}\nb"""'
    toks = [t for t in lex(src) if t.type == TokenType.STRING_LIT]
    eq(len(toks), 1)
    eq(toks[0].lexeme, 'a\\n${x}\nb')
    eq(toks[0].string_kind, 'raw_multiline')
    eq(toks[0].has_interpolation, False)


def multiline_string_keeps_newlines():
    src = 'm := """line1\nline2 ${x}"""\n'
    toks = [t for t in lex(src) if t.type == TokenType.STRING_LIT]
    eq(len(toks), 1)
    eq(toks[0].lexeme, 'line1\nline2 ${x}')
    eq(toks[0].string_kind, 'multiline')
    eq(toks[0].has_interpolation, True)


def multiline_string_continues_logical_line():
    # 三引号字符串后的同物理行 token 不产生伪 NEWLINE。
    toks = [t for t in lex('m := """a\nb""" + 1\n') if t.type not in LAYOUT]
    eq([(t.type.name, t.lexeme) for t in toks],
       [('IDENT', 'm'), ('COLON_EQ', ':='), ('STRING_LIT', 'a\nb'),
        ('PLUS', '+'), ('INT_LIT', '1')])


def interpolation_boundaries():
    # 洞内的 `}`（来自嵌套字符串/嵌套插值）不提前结束外层字符串。
    cases = [
        ('"Hello, ${name}!"', 'Hello, ${name}!'),
        ('"pre ${f("}")} post"', 'pre ${f("}")} post'),
        ('"a${ "${b}" }c"', 'a${ "${b}" }c'),
        ('"${amount:.2f}"', '${amount:.2f}'),
        ('"${ {a: 1} }"', '${ {a: 1} }'),
        ('"${ /* } */ x }"', '${ /* } */ x }'),
    ]
    for src, expected in cases:
        toks = [t for t in lex(src) if t.type == TokenType.STRING_LIT]
        eq(len(toks), 1, f'string token count for {src}')
        eq(toks[0].lexeme, expected, src)
        eq(toks[0].has_interpolation, True, src)


def triple_string_interpolation():
    src = '"""Hello, ${name}!\nline2"""'
    toks = [t for t in lex(src) if t.type == TokenType.STRING_LIT]
    eq(len(toks), 1)
    eq(toks[0].lexeme, 'Hello, ${name}!\nline2')
    eq(toks[0].has_interpolation, True)


def interpolation_spans_distinguish_escaped_hole():
    # `\${a}` 是字面量 `${a}`，不是插值洞；只有第二个 `${b}` 是真正的洞。
    toks = [t for t in lex('"\\${a} and ${b}"') if t.type == TokenType.STRING_LIT]
    eq(len(toks), 1)
    eq(toks[0].lexeme, '${a} and ${b}')
    eq(toks[0].has_interpolation, True)
    eq(toks[0].interpolation_spans, ((9, 13),))
    # 洞的区间必须精确落在 `lexeme` 上。
    start, end = toks[0].interpolation_spans[0]
    eq(toks[0].lexeme[start:end], '${b}')
    # 多个洞按出现顺序记录。
    multi = [t for t in lex('"${a}+${b}"') if t.type == TokenType.STRING_LIT][0]
    eq(multi.lexeme, '${a}+${b}')
    eq(multi.interpolation_spans, ((0, 4), (5, 9)))


def interpolation_comments_in_multiline_string():
    # 三引号字符串的插值洞内允许换行与注释（§9.9「注释中的内容按其自身边界解析」）。
    src = '"""a ${ x // }\n + 1 } b"""'
    toks = [t for t in lex(src) if t.type == TokenType.STRING_LIT]
    eq(len(toks), 1)
    eq(toks[0].lexeme, 'a ${ x // }\n + 1 } b')
    eq(toks[0].has_interpolation, True)


def paren_rule_inside_interpolation():
    expect_error('"""${ f(\n1) }"""', 'single line')
    expect_error('"""${ f(1 }"""', 'unclosed parenthesis')


def bad_strings():
    expect_error('"unterminated', 'unterminated string')
    expect_error('"""unterminated', 'unterminated string')
    expect_error(r'r"unterminated', 'unterminated string')
    expect_error('"line\nbreak"', 'triple quotes')
    expect_error('"bad \\q escape"', 'invalid escape')
    expect_error('"${}"', 'empty string interpolation')
    expect_error('"${   }"', 'empty string interpolation')
    expect_error('"${a"', None)          # 洞内嵌套字符串未闭合
    expect_error('"${a}', None)          # 洞已闭合但外层字符串未闭合
    expect_error('"line \\', None)       # 转义在行尾截断


# ══════════════════════════════════════════════════════════════════════════
# 5. 运算符与结构记号（§1.5）：最长匹配与非组合记号
# ══════════════════════════════════════════════════════════════════════════
def operator_sequence():
    src = '..= ?. ?? ==> |> >| >= <= == => := :: -> .. ... @ #'
    eq([t.lexeme for t in lex(src) if t.type not in LAYOUT], [
        '..=', '?.', '??', '==>', '|>', '>|', '>=', '<=', '==', '=>',
        ':=', '::', '->', '..', '...', '@', '#',
    ])


def longest_match_priority():
    eq(sig('a ==> b'), [('IDENT', 'a'), ('IMPLIES', '==>'), ('IDENT', 'b')])
    eq(sig('a == b'), [('IDENT', 'a'), ('EQ_EQ', '=='), ('IDENT', 'b')])
    eq(sig('a => b'), [('IDENT', 'a'), ('FAT_ARROW', '=>'), ('IDENT', 'b')])
    eq(sig('a >= b'), [('IDENT', 'a'), ('GT_EQ', '>='), ('IDENT', 'b')])
    eq(sig('a >| b'), [('IDENT', 'a'), ('GT_PIPE', '>|'), ('IDENT', 'b')])
    eq(sig('a > b'), [('IDENT', 'a'), ('GT', '>'), ('IDENT', 'b')])
    eq(sig('a |> b'), [('IDENT', 'a'), ('PIPE_GT', '|>'), ('IDENT', 'b')])
    eq(sig('a || b'), [('IDENT', 'a'), ('PIPE_PIPE', '||'), ('IDENT', 'b')])
    eq(sig('a ..= b'), [('IDENT', 'a'), ('DOT_DOT_EQ', '..='), ('IDENT', 'b')])
    eq(sig('a .. b'), [('IDENT', 'a'), ('DOT_DOT', '..'), ('IDENT', 'b')])
    eq(sig('a ... b'), [('IDENT', 'a'), ('DOT_DOT_DOT', '...'), ('IDENT', 'b')])
    eq(sig('a?.b'), [('IDENT', 'a'), ('QUESTION_DOT', '?.'), ('IDENT', 'b')])
    eq(sig('a ?? b'), [('IDENT', 'a'), ('QUESTION_QUESTION', '??'), ('IDENT', 'b')])
    eq(sig('a ? b'), [('IDENT', 'a'), ('QUESTION', '?'), ('IDENT', 'b')])


def angle_brackets_are_independent():
    # §1.6：`<>` 不是词法组合记号；`<`/`>` 独立，由 parser 按上下文判具名关系。
    eq(types('<>'), [TokenType.LT, TokenType.GT])
    eq(sig('<name: "A">'),
       [('LT', '<'), ('IDENT', 'name'), ('COLON_DECL', ':'),
        ('STRING_LIT', 'A'), ('GT', '>')])
    eq(types('a<b>c'),
       [TokenType.IDENT, TokenType.LT, TokenType.IDENT, TokenType.GT,
        TokenType.IDENT])


def compound_assignments():
    eq(types('a += b -= c *= d /= e'),
       [TokenType.IDENT, TokenType.PLUS_EQ,
        TokenType.IDENT, TokenType.MINUS_EQ,
        TokenType.IDENT, TokenType.STAR_EQ,
        TokenType.IDENT, TokenType.SLASH_EQ,
        TokenType.IDENT])


def label_and_directive_tokens():
    eq(types('@[pub]'), [TokenType.AT, TokenType.LBRACK, TokenType.IDENT,
                         TokenType.RBRACK])
    eq(types('@[!-pub, !unsafe]'),
       [TokenType.AT, TokenType.LBRACK,
        TokenType.BANG, TokenType.MINUS, TokenType.IDENT, TokenType.COMMA,
        TokenType.BANG, TokenType.UNSAFE, TokenType.RBRACK])
    eq(types('#check(x)'),
       [TokenType.HASH, TokenType.IDENT, TokenType.LPAREN, TokenType.IDENT,
        TokenType.RPAREN])


def label_group_is_single_line():
    # §1.3.5：`@[]` 不支持跨行；嵌套 `[]` 不误判为标签组结束。
    eq(types('@[syntax([1, 2])]'),
       [TokenType.AT, TokenType.LBRACK, TokenType.IDENT, TokenType.LPAREN,
        TokenType.LBRACK, TokenType.INT_LIT, TokenType.COMMA,
        TokenType.INT_LIT, TokenType.RBRACK, TokenType.RPAREN,
        TokenType.RBRACK])
    expect_error('@[\n    pub\n]', 'label group must be written on a single line')
    expect_error('@[pub,\n    comptime]', 'label group must be written on a single line')
    expect_error('@["""a\nb"""]', 'label group must be written on a single line')
    # token 层不保留空白：`@ [` 与 `@[` 同为标签组（与 parser 的 AT+LBRACK 判定一致）。
    expect_error('@ [\n    pub\n]', 'label group must be written on a single line')
    expect_error('@[pub', 'unclosed function label group')


def unexpected_characters():
    for bad in ('$', '~', '^', '\\'):
        expect_error(bad, 'Unexpected character')


# ══════════════════════════════════════════════════════════════════════════
# 6. Layout region（§1.6）
# ══════════════════════════════════════════════════════════════════════════
def block_layout():
    src = 'fn add(a: int, b: int) -> int:\n    return a + b\n'
    toks = lex(src)
    eq([t.type for t in toks if t.type in LAYOUT],
       [TokenType.NEWLINE, TokenType.INDENT, TokenType.NEWLINE,
        TokenType.DEDENT, TokenType.EOF])
    # region 头 `:` 是 COLON_BLOCK（行尾），形参区 `:` 是 COLON_DECL（行内）。
    eq([t.type for t in toks if t.type in (TokenType.COLON_BLOCK,
                                           TokenType.COLON_DECL)],
       [TokenType.COLON_DECL, TokenType.COLON_DECL, TokenType.COLON_BLOCK])


def colon_after_nested_comment_is_block():
    toks = lex('fn f(): /* a /* b */ c */\n    return 1\n')
    eq([t.type for t in toks if t.type in (TokenType.COLON_BLOCK,
                                           TokenType.COLON_DECL)],
       [TokenType.COLON_BLOCK])


def colon_before_nested_comment_stays_decl():
    # 行内 `:`：注释之后同一物理行仍有 token ⇒ COLON_DECL。
    eq(sig('<name: /* a /* b */ */ "A">'),
       [('LT', '<'), ('IDENT', 'name'), ('COLON_DECL', ':'),
        ('STRING_LIT', 'A'), ('GT', '>')])


def square_bracket_opens_region():
    src = 'values := [\n    10\n    20\n]\n'
    toks = lex(src)
    eq([t.type for t in toks if t.type in LAYOUT],
       [TokenType.NEWLINE, TokenType.INDENT, TokenType.NEWLINE,
        TokenType.NEWLINE, TokenType.DEDENT, TokenType.NEWLINE,
        TokenType.EOF])
    eq([t.lexeme for t in toks if t.type == TokenType.INT_LIT], ['10', '20'])


def brace_opens_region():
    src = 'config := {\n    "theme": "dark"\n    "debug": true\n}\n'
    toks = lex(src)
    eq(sum(1 for t in toks if t.type == TokenType.INDENT), 1)
    eq(sum(1 for t in toks if t.type == TokenType.DEDENT), 1)
    eq(sum(1 for t in toks if t.type == TokenType.NEWLINE), 4)


def angle_relation_opens_region():
    src = 'user := <\n    name: "Alice"\n    age: 18\n>\n'
    toks = lex(src)
    eq(sum(1 for t in toks if t.type == TokenType.INDENT), 1)
    eq(sum(1 for t in toks if t.type == TokenType.DEDENT), 1)
    eq([t.lexeme for t in toks if t.type == TokenType.IDENT],
       ['user', 'name', 'age'])


def empty_containers():
    eq(types('()'), [TokenType.LPAREN, TokenType.RPAREN])
    eq(types('[]'), [TokenType.LBRACK, TokenType.RBRACK])
    eq(types('{}'), [TokenType.LBRACE, TokenType.RBRACE])
    eq(types('<>'), [TokenType.LT, TokenType.GT])


def v6_does_not_suppress_bracket_layout():
    # 与 v4 的关键差异：v6 的 `[]`/`{}` 开 region（不再隐式续行）。
    src = 'x := [\n    1\n]\n'
    eq(TokenType.INDENT in layout_types(src, v6=True), True)
    eq(TokenType.INDENT in layout_types(src, v6=False), False)


def nested_bracket_regions():
    src = 'x := {\n    "a": [\n        1\n    ]\n}\n'
    toks = lex(src)
    eq([t.type for t in toks if t.type in (TokenType.INDENT, TokenType.DEDENT)],
       [TokenType.INDENT, TokenType.INDENT, TokenType.DEDENT, TokenType.DEDENT])


def parentheses_single_line_ok():
    eq(types('f(a, (b), c)'),
       [TokenType.IDENT, TokenType.LPAREN, TokenType.IDENT, TokenType.COMMA,
        TokenType.LPAREN, TokenType.IDENT, TokenType.RPAREN, TokenType.COMMA,
        TokenType.IDENT, TokenType.RPAREN])


def parentheses_newline_rejected():
    expect_error('x := (\n1\n)', 'single line')
    expect_error('x := (1\n+ 2)', 'single line')
    expect_error('f(a,\n b)', 'single line')


def parentheses_multiline_string_rejected():
    expect_error('x := ("""a\nb""")', 'single line')


def parentheses_unclosed_rejected():
    expect_error('x := (1', 'unclosed parenthesis')
    expect_error(')', "unmatched ')'")


def blank_and_comment_lines_keep_anchor():
    src = 'fn f():\n    x := 1\n\n    // note\n    y := 2\n'
    eq([t.lexeme for t in lex(src) if t.type == TokenType.IDENT],
       ['f', 'x', 'y'])


def multiple_dedents():
    src = 'fn f():\n    if c:\n        x := 1\ny := 2\n'
    toks = lex(src)
    ne = [t.type for t in toks if t.type in
          (TokenType.NEWLINE, TokenType.INDENT, TokenType.DEDENT)]
    # 在 `y` 之前必须连续发出两层 DEDENT。
    eq(ne, [TokenType.NEWLINE, TokenType.INDENT, TokenType.NEWLINE,
            TokenType.INDENT, TokenType.NEWLINE, TokenType.DEDENT,
            TokenType.DEDENT, TokenType.NEWLINE])


def inconsistent_dedent_rejected():
    expect_error('fn f():\n        x := 1\n    y := 2\n', 'layout anchor')
    expect_error('fn f():\n    if c:\n            x := 1\n        y := 2\n',
                 'dedent')


def shallower_than_base_rejected():
    expect_error('    fn f():\nx := 1\n', 'shallower than the unit base anchor')


def empty_and_comment_only_sources():
    eq([t.type for t in lex('')], [TokenType.EOF])
    eq([t.type for t in lex('// only comment')], [TokenType.EOF])
    eq([t.type for t in lex('/* only /* nested */ comment */')],
       [TokenType.EOF])


def doc_layout_example_tokenizes():
    # §1.6 的完整示例（布局层不接受非法缩进/未闭合定界符）。
    src = (
        'fn add(a: int, b: int) -> int: a + b\n'
        '\n'
        'point: (int, int) = (10, 20)\n'
        '\n'
        'user := <\n'
        '    name: "Alice"\n'
        '    age: 18\n'
        '>\n'
        '\n'
        'config := {\n'
        '    "theme": "dark"\n'
        '    "debug": true\n'
        '}\n'
        '\n'
        'values := [\n'
        '    10\n'
        '    20\n'
        '    30\n'
        ']\n'
    )
    toks = lex(src)
    eq(toks[-1].type, TokenType.EOF)
    # 三个跨行 region（`<>`、`{}`、`[]`）；`fn` 体是单行 region，不产生 INDENT。
    eq(sum(1 for t in toks if t.type == TokenType.INDENT), 3)
    eq(sum(1 for t in toks if t.type == TokenType.DEDENT), 3)


# ══════════════════════════════════════════════════════════════════════════
# 用例表
# ══════════════════════════════════════════════════════════════════════════
CASES = [
    # v4 正控
    ('v4 default path unchanged', v4_default_is_v4),
    ('v4 prefixed numbers still work', v4_prefixed_numbers_still_work),
    ('v4 block comment is not nested', v4_block_comment_is_not_nested),
    ('v4 suppresses layout in brackets', v4_suppresses_layout_in_brackets),
    ('v4 rejects digit separators', v4_still_rejects_separators),
    # 注释
    ('comments produce no tokens', comments_produce_no_tokens),
    ('nested block comment', nested_block_comment),
    ('multiline nested comment', multiline_nested_comment),
    ('comment-only lines keep anchor', comment_only_lines_keep_layout_anchor),
    ('line comment does not open block', line_comment_does_not_open_block),
    ('unterminated block comment rejected', unterminated_block_comment),
    ('unterminated nested comment rejected', unterminated_nested_block_comment),
    ('comment between operators', comment_between_operators),
    # 标识符 / 关键字
    ('identifiers', identifiers),
    ('global keywords', global_keywords),
    ('contextual keywords are IDENT', contextual_keywords_are_ident),
    ('retired v4 keywords are IDENT', retired_v4_keywords_are_ident),
    ('literals are not keywords', literals_are_not_keywords),
    ('builtin type names are IDENT', builtin_type_names_are_ident),
    ('in is not global in v6', in_is_not_global_in_v6),
    ('next is global in v6', next_is_global_in_v6),
    # 数值
    ('valid decimal literals', valid_decimal_literals),
    ('dot forms do not collide', dot_forms_do_not_collide),
    ('reject base-prefixed literals', rejects_base_prefixed_literals),
    ('reject bad digit separators', rejects_bad_digit_separators),
    ('reject bad numeric shapes', rejects_bad_numeric_shapes),
    # 字符串
    ('normal string and escapes', normal_string_and_escapes),
    ('empty strings', empty_strings),
    ('raw string', raw_string_keeps_escapes_and_interp_literal),
    ('raw multiline string', raw_multiline_string),
    ('multiline string keeps newlines', multiline_string_keeps_newlines),
    ('multiline string continues logical line', multiline_string_continues_logical_line),
    ('interpolation boundaries', interpolation_boundaries),
    ('triple string interpolation', triple_string_interpolation),
    ('interpolation spans distinguish escaped hole', interpolation_spans_distinguish_escaped_hole),
    ('interpolation comments in multiline string', interpolation_comments_in_multiline_string),
    ('paren rule inside interpolation', paren_rule_inside_interpolation),
    ('bad strings rejected', bad_strings),
    # 运算符
    ('operator sequence', operator_sequence),
    ('longest match priority', longest_match_priority),
    ('angle brackets independent', angle_brackets_are_independent),
    ('compound assignments', compound_assignments),
    ('label and directive tokens', label_and_directive_tokens),
    ('label group is single line', label_group_is_single_line),
    ('unexpected characters rejected', unexpected_characters),
    # Layout
    ('block layout', block_layout),
    ('colon after nested comment is block', colon_after_nested_comment_is_block),
    ('colon before nested comment stays decl', colon_before_nested_comment_stays_decl),
    ('square bracket opens region', square_bracket_opens_region),
    ('brace opens region', brace_opens_region),
    ('angle relation opens region', angle_relation_opens_region),
    ('empty containers', empty_containers),
    ('v6 does not suppress bracket layout', v6_does_not_suppress_bracket_layout),
    ('nested bracket regions', nested_bracket_regions),
    ('parentheses single line ok', parentheses_single_line_ok),
    ('parentheses newline rejected', parentheses_newline_rejected),
    ('parentheses multiline string rejected', parentheses_multiline_string_rejected),
    ('parentheses unclosed rejected', parentheses_unclosed_rejected),
    ('blank/comment lines keep anchor', blank_and_comment_lines_keep_anchor),
    ('multiple dedents', multiple_dedents),
    ('inconsistent dedent rejected', inconsistent_dedent_rejected),
    ('shallower than base rejected', shallower_than_base_rejected),
    ('empty and comment-only sources', empty_and_comment_only_sources),
    ('doc layout example tokenizes', doc_layout_example_tokenizes),
]

for name, fn in CASES:
    check(name, fn)

print(f"\n{passed}/{passed + failed} passed")
if failed:
    print(f", {failed} failed")
    sys.exit(1)
