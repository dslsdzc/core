#!/usr/bin/env python3
"""V6 M0 语法面：bootstrap parser（`Parser(..., v6=True)`）。

判定出处 = `docs/developer/syntax.md`（V6 唯一权威语法文档）。本套件覆盖 M0
语法正例与关键负例；M0 只建 AST，不检查类型/关系/穷尽性/执行语义。

覆盖分组：
  1. v4 默认路径不回归（v6 参数默认 False）
  2. 文件头（fileid / mod / 四形式 import，S12）
  3. 顶层声明（type/enum/interface/impl/fn、变量声明、`and` 组）
  4. 表达式（字面量/字符串族、关系、动态映射、调用/访问、范围、管道、
     `??`/`==>`/`>|`、if/match/loop/while/for、`match?`、go/await/yield、Region）
  5. Pattern（10.8–10.12 全种类、Guard 分组）
  6. Layout（单行逗号 / 多行 Layout 成员）
  7. 负例（旧 v4 语法、混用、关系消歧、布局错误）
"""

import sys
import textwrap

sys.path.insert(0, 'bootstrap')

from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.syntax.ast import (
    ArrayLit, AliasPattern, AnnotatedStmt, Await, BaseType, BinaryOp, Block,
    Call, CatchExpr, Compose, ComptimeBlock, ComptimeDecl, ConditionalBinding,
    ContinueStmt, DirectiveStmt, DynamicRelationLit, EnumConstructor, EnumDecl,
    EnumPattern, ExprStmt, For, FunctionDecl, FunctionRef, FunctionType,
    GuardGroupPattern, GuardPattern, Ident, IdentPattern, If, IfExpr,
    ImplDecl, InferredType, InterfaceDecl, InterpolatedString, Lambda,
    LetDecl, LetStmt, ListPattern, Literal, LiteralPattern, LocalFnDecl,
    Loop, MappingPattern, Match, MatchArm, NamedArg, NamedRelationLit,
    NamedRelationPattern, NamedRelationType, NonePattern, OrPattern,
    Param, PathExpr, PathType, Projection, PtrType, RangeExpr, RangePattern,
    RefType, RelationUpdate, RelativeEnumConstructor, RestPattern, ReturnExpr,
    SafeFieldAccess, SafeIndex, SliceType, Spread, StringHole, StructDecl,
    TupleLit, TuplePattern, TypeAliasDecl, TypePattern, Unsafe, While, Wildcard,
    Yield,
)

passed = 0
failed = 0


def check(name, fn):
    global passed, failed
    try:
        fn()
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: {type(e).__name__}: {e}')
        failed += 1


def eq(got, expected, what='value'):
    if got != expected:
        raise AssertionError(f'{what}: expected {expected!r}, got {got!r}')


def parse(src, filename='<v6-test>'):
    return Parser(Lexer(src, filename=filename, v6=True).tokenize(),
                  filename=filename, v6=True).parse_compilation_unit()


def first_decl(src):
    cu = parse(src)
    assert cu.declarations, 'expected at least one declaration'
    return cu.declarations[0]


def fn_body(src):
    """把 src 当作函数体的语句序列（自动缩进）。"""
    body = textwrap.indent(textwrap.dedent(src).strip('\n') + '\n', '    ')
    return first_decl('fn f():\n' + body).body


def expr(src):
    """把 src 当作 `x := <expr>` 求值表达式节点。"""
    body = fn_body('x := ' + src)
    stmt = body.stmts[0]
    assert isinstance(stmt, LetStmt), f'expected LetStmt, got {type(stmt).__name__}'
    return stmt.values[0]


def expect_error(src, needle=None):
    try:
        parse(src)
    except SyntaxError as e:
        if needle is not None and needle not in str(e):
            raise AssertionError(f'error message {str(e)!r} does not contain {needle!r}')
        return
    raise AssertionError(f'expected SyntaxError, source was accepted:\n{src}')


# ════════════════════════════════════════════════════════════════════════
# 1. v4 默认路径不回归（v6=False）
# ════════════════════════════════════════════════════════════════════════
def v4_default_parses_v4_struct():
    ast = Parser(Lexer('struct S:\n    x: int\n').tokenize()).parse_compilation_unit()
    assert isinstance(ast.declarations[0], StructDecl)


def v4_default_parses_v4_function():
    ast = Parser(Lexer('fn f(x: int) -> int:\n    return x\n').tokenize()).parse_compilation_unit()
    assert isinstance(ast.declarations[0], FunctionDecl)


def v6_rejects_v4_struct():
    expect_error('struct S:\n    x: int\n')


# ════════════════════════════════════════════════════════════════════════
# 2. 文件头（§2 / S12）
# ════════════════════════════════════════════════════════════════════════
def fileid_and_mod_and_imports():
    cu = parse(
        'fileid "helper"\n'
        'mod examples::pi\n'
        'import math\n'
        'import math : m\n'
        'import @acme math\n'
        'import @acme math : mm\n'
        'fn main() -> int: 0\n'
    )
    eq(cu.fileid, 'helper')
    eq([m.path for m in cu.modules], [['examples', 'pi']])
    eq([(i.path, i.alias, i.project) for i in cu.imports], [
        (['math'], None, None),
        (['math'], 'm', None),
        (['math'], None, 'acme'),
        (['math'], 'mm', 'acme'),
    ])


def fileid_defaults_to_filename():
    cu = parse('fn main() -> int: 0\n', filename='pkg/foo.cr')
    eq(cu.fileid, 'foo')


def fileid_duplicate_rejected():
    expect_error('fileid "a"\nfileid "b"\nfn f(): 1\n', 'duplicate')


def fileid_after_decl_rejected():
    expect_error('fn f(): 1\nfileid "a"\n', 'file header')


def fileid_invalid_identifier_rejected():
    expect_error('fileid "a-b"\nfn f(): 1\n', 'valid identifier')


def mod_duplicate_rejected():
    expect_error('mod a\nmod b\nfn f(): 1\n', 'duplicate')


def import_after_decl_rejected():
    expect_error('fn f(): 1\nimport m\n', 'file header')


# ════════════════════════════════════════════════════════════════════════
# 3. 顶层声明（§1.7 / §6 / §7 / §8 / §12）
# ════════════════════════════════════════════════════════════════════════
def type_alias_group():
    decls = parse(
        'type ExprNode = <cases: [ExprCase]>\n'
        'and ExprCase = <value: int, next: ExprNode?>\n'
    ).declarations
    eq(len(decls), 2)
    assert all(isinstance(d, TypeAliasDecl) for d in decls)
    named = decls[0].type_
    assert isinstance(named, NamedRelationType)
    assert isinstance(named.fields[0][1], SliceType)
    # `next` 是 v6 全局关键字，但字段位置按成员名接收（§1.7 的文档示例）。
    eq(decls[1].type_.fields[1][0], 'next')


def enum_decl_variants_and_payloads():
    d = first_decl(
        'enum Event:\n'
        ' | Moved(dex, dex)\n'
        ' | Renamed(<old: string, new: string>)\n'
        ' | Removed\n'
    )
    assert isinstance(d, EnumDecl)
    eq([v[0] for v in d.variants], ['Moved', 'Renamed', 'Removed'])
    eq(len(d.variants[0][1]), 2)
    assert isinstance(d.variants[1][1][0], NamedRelationType)
    eq(d.variants[2][1], [])


def enum_single_line_form():
    d = first_decl('enum E: | A | B(int)\n')
    eq([v[0] for v in d.variants], ['A', 'B'])


def enum_group():
    decls = parse('enum A:\n | X\nand B:\n | Y\n').declarations
    eq([d.name for d in decls], ['A', 'B'])
    assert all(isinstance(d, EnumDecl) for d in decls)


def interface_with_this_and_group():
    decls = parse(
        'interface Eq:\n'
        '    fn eq(this, other: this) -> bool\n'
        'and Ord:\n'
        '    fn compare(&this, other: this) -> int\n'
    ).declarations
    eq([d.name for d in decls], ['Eq', 'Ord'])
    eq(decls[0].methods[0][0], 'eq')
    eq(len(decls[0].methods[0][1]), 2)
    # `this` 接收者与 `&this` 接收者都保留在参数 Pattern/类型上。
    eq(decls[0].methods[0][1][0].pattern.name, 'this')
    assert isinstance(decls[1].methods[0][1][0].type_, RefType)


def interface_empty():
    d = first_decl('interface Empty:\n')
    eq(d.methods, [])


def interface_method_body_rejected():
    expect_error('interface I:\n    fn f(this) -> int: 1\n', 'must not have a body')


def impl_inherent_and_interface():
    d = first_decl(
        'impl Eq for Point:\n'
        '    fn eq(this, other: this) -> bool: this.x == other.x\n'
    )
    assert isinstance(d, ImplDecl)
    eq(d.trait, ['Eq'])
    eq(d.for_type, ['Point'])
    d2 = first_decl(
        'impl Point:\n'
        '    fn sum(&this) -> int: this.x + this.y\n'
        '    fn reset(&mut this): this.x = 0\n'
    )
    eq(d2.trait, None)
    eq(d2.for_type, ['Point'])
    eq(len(d2.methods), 2)
    assert isinstance(d2.methods[1].body, BinaryOp)


def impl_empty():
    d = first_decl('impl Point:\n')
    eq(d.methods, [])


def method_label_groups():
    d = first_decl(
        'impl Printable for int:\n'
        '    @[!pub]\n'
        '    fn render(this) -> string: int_str(this)\n'
    )
    assert d.methods[0].public
    i = first_decl(
        'interface I:\n'
        '    @[!pub]\n'
        '    fn f(this) -> int\n'
    )
    eq(i.methods[0][0], 'f')


def impl_missing_for_rejected():
    expect_error('impl Eq Point:\n    fn f(this) -> int: 1\n')


def function_forms():
    cu = parse(
        'fn single(x: int) -> int: x * x\n'
        'fn proc(x):\n'
        '    y := x + 1\n'
        '    return y\n'
        'fn empty():\n'
    )
    single, proc, empty = cu.declarations
    assert isinstance(single.body, BinaryOp)
    assert isinstance(proc.body, Block)
    eq(len(proc.body.stmts), 2)
    assert isinstance(empty.body, Block)
    eq(empty.body.stmts, [])


def local_function_decl():
    body = fn_body('fn g(x): x + 1\nreturn g(1)')
    assert isinstance(body.stmts[0], LocalFnDecl)


def function_labels():
    d = first_decl(
        '@[!pub]\n'
        '@[!flow, !comptime]\n'
        'fn f(x: int) -> int:\n'
        '    return x\n'
    )
    assert d.public
    eq([l[0] for l in d.labels], ['pub', 'flow', 'comptime'])
    assert isinstance(d.body, __import__('corec.syntax.ast', fromlist=['Flow']).Flow)


def extern_no_body_requires_forced_label():
    d = first_decl('@[!extern, !ffi("Python")]\nfn py_call(obj: dyn) -> dyn\n')
    assert d.extern
    eq(d.body, None)
    expect_error('fn f(fd: int) -> int\n', 'extern')
    expect_error('@[extern]\nfn f(fd: int) -> int\n', 'forced form')


def unsafe_spec_labels():
    d = first_decl('@[!unsafe]\nfn read_raw(ptr: *int) -> int:\n    unsafe: *ptr\n')
    eq(d.labels[0][0], 'unsafe')
    d2 = first_decl('@[spec]\nfn p(xs):\n    #induct(xs)\n    #simp\n')
    eq(d2.labels[0][0], 'spec')
    expect_error('@[unsafe]\nfn f(): 1\n', 'forced form')
    expect_error('@[!spec]\nfn f(): 1\n', 'bare form')


def label_group_errors():
    expect_error('@[nonesuch]\nfn f(): 1\n', 'unknown')
    expect_error('@[-pub]\nfn f(): 1\n', 'negative')
    expect_error('@[\n!pub\n]\nfn f(): 1\n', 'single line')
    expect_error('@[!pub]\n\nfn f(): 1\n', 'immediately')
    expect_error('@[!pub]\nstruct S:\n    x: int\n', 'functions')


def function_params():
    d = first_decl(
        'fn connect(host: string, port: int = 8080, (x, y): Point, <a, b>) -> int: 1\n'
    )
    params = d.params
    eq(len(params), 4)
    assert isinstance(params[0], Param)
    eq(params[0].pattern.name, 'host')
    eq(params[1].default.value, 8080)
    assert isinstance(params[2].pattern, TuplePattern)
    assert isinstance(params[3].pattern, NamedRelationPattern)


def function_directives():
    d = first_decl(
        'fn divide(a: int, b: int) -> int?:\n'
        '    #check(b != 0)\n'
        '    #ensure(match result: | Ok(value) => value != none)\n'
        '    if b == 0:\n'
        '        return none\n'
        '    return a / b\n'
    )
    eq([s.name for s in d.specs], ['check', 'ensure'])


def return_err_forms():
    body = fn_body(
        'if x == "":\n'
        '    return Err ConfigError::ParseError\n'
        'return Err "file not found"\n'
    )
    first_ret = body.stmts[0].expr.then_branch.stmts[0]
    assert isinstance(first_ret.value, EnumConstructor)
    eq(first_ret.value.path, ['Err'])


def top_level_bindings():
    cu = parse(
        'x := 42\n'
        'name: string = "Core"\n'
        'count: int, mut = 0\n'
        'shared: mut = 42\n'
        'a, b: int = 1, 2\n'
        '(p, q) := pair\n'
        '<name, age> := user\n'
        '{"k": k} := record\n'
    )
    decls = cu.declarations
    eq(len(decls), 8)
    assert all(isinstance(d, LetDecl) for d in decls)
    eq(decls[4].values[1].value, 2)
    assert decls[5].pattern is not None
    assert decls[6].pattern is not None
    assert decls[7].pattern is not None


def binding_tags():
    d = first_decl('count: int, mut = 0\n')
    eq(d.tags, ['mut'])
    d2 = first_decl('shared: mut = 42\n')
    eq(d2.tags, ['mut'])
    eq(d2.type_, None)


# ── `and` 组类别约束（§1.7 规则 1）────────────────────────────────────
def and_group_mixing_rejected():
    expect_error('type A = int\nand B:\n | X\n')
    expect_error('enum A:\n | X\nand B = int\n')
    expect_error('interface A:\n    fn f(this) -> bool\nand B = int\n')


def top_level_comptime_region():
    d = first_decl('@comptime:\n    value := calculate()\n    validate(value)\n')
    assert isinstance(d, ComptimeDecl)
    eq(len(d.block.stmts), 2)


# ════════════════════════════════════════════════════════════════════════
# 4. 表达式（§9 / §10 / §11 / §14 / §15）
# ════════════════════════════════════════════════════════════════════════
def literals():
    eq(expr('42').value, 42)
    eq(expr('true').value, True)
    eq(expr('false').value, False)
    assert isinstance(expr('()'), Literal)
    assert isinstance(expr('none'), Literal)
    # dex 定点缩放（_str_to_scaled，S=10^6）
    eq(expr('3.14').value, 3140000)
    eq(expr('.5').value, 500000)
    eq(expr('1e-3').value, 1000)


def tuple_and_group():
    t = expr('(1, 2)')
    assert isinstance(t, TupleLit)
    eq(len(t.elements), 2)
    # 单成员圆括号是分组，不是元组。
    assert isinstance(expr('(1)'), Literal)


def named_relation_literals():
    n = expr('<name: "Alice", age: 18>')
    assert isinstance(n, NamedRelationLit)
    eq([f[0] for f in n.fields], ['name', 'age'])
    empty = expr('<>')
    eq(empty.fields, [])
    shorthand = expr('<name, age>')
    eq(shorthand.fields, [('name', Ident('name')), ('age', Ident('age'))])


def named_relation_layout_and_nesting():
    n = expr('<\n'
             '    status: 200\n'
             '    body:\n'
             '        data: payload\n'
             '        cached: true\n'
             '>')
    eq([f[0] for f in n.fields], ['status', 'body'])
    nested = n.fields[1][1]
    assert isinstance(nested, NamedRelationLit)
    eq([f[0] for f in nested.fields], ['data', 'cached'])


def relation_disambiguation():
    # 已有表达式之后的 `<`/`>` 是比较（S1）。
    assert isinstance(expr('a < b'), BinaryOp)
    assert isinstance(expr('a > b'), BinaryOp)
    assert isinstance(expr('a < b > c'), BinaryOp)
    # 主表达式位置的 `<...>` 是具名关系。
    assert isinstance(expr('<a: 1>'), NamedRelationLit)
    # 成员值顶层裸 `>` 结束关系；比较必须加括号。
    inner = expr('<ok: (a > b)>').fields[0][1]
    assert isinstance(inner, BinaryOp)
    expect_error('fn f():\n    x := <ok: 1 > 2>\n')
    # `>=` 是独立 token，可作为比较（S1 的词法最长匹配结论）。
    assert isinstance(expr('<a: x >= y>').fields[0][1], BinaryOp)


def dynamic_relation_literals():
    d = expr('{\n'
             '    "theme": "dark"\n'
             '    [key]: value\n'
             '    named: 1\n'
             '}')
    assert isinstance(d, DynamicRelationLit)
    eq([e[0] for e in d.entries], ['static', 'computed', 'named'])
    assert isinstance(d.entries[1][1], Ident)


def projection_update_and_access():
    p = expr('user.{name, age, type}')
    assert isinstance(p, Projection)
    eq(p.fields, ['name', 'age', 'type'])
    u = expr('user... { name: "Bob", [k]: v, "s": 1 }')
    assert isinstance(u, RelationUpdate)
    eq([e[0] for e in u.entries], ['named', 'computed', 'static'])
    assert isinstance(expr('m.add(3, 5)'), Call)
    assert isinstance(expr('a.b'), __import__('corec.syntax.ast', fromlist=['FieldAccess']).FieldAccess)
    assert isinstance(expr('a[0]'), __import__('corec.syntax.ast', fromlist=['Index']).Index)
    assert isinstance(expr('a?.b'), SafeFieldAccess)
    assert isinstance(expr('a?[0]'), SafeIndex)
    assert isinstance(expr('a ?? b'), BinaryOp)
    assert isinstance(expr('a?.b ?? 1'), BinaryOp)


def call_named_arguments():
    c = expr('connect(host: "localhost", port: 9000)')
    assert isinstance(c, Call)
    assert isinstance(c.args[0], NamedArg)
    eq(c.args[0].label, 'host')


def ranges_pipeline_and_operators():
    r = expr('0..10')
    assert isinstance(r, RangeExpr) and not r.inclusive
    r2 = expr('0..=10')
    assert r2.inclusive
    # `|>` 按 M0 约定降为 `f(a)`，左结合。
    pipe = expr('1 |> inc |> dbl')
    assert isinstance(pipe, Call) and pipe.func.name == 'dbl'
    assert isinstance(pipe.args[0], Call) and pipe.args[0].func.name == 'inc'
    # `>|` 左结合，且优先级高于 `|>`。
    comp = expr('source |> f >| g')
    assert isinstance(comp, Call)
    assert isinstance(comp.func, Compose)
    # 优先级/结合性：`==>` 右结合。
    imp = expr('a ==> b ==> c')
    assert imp.op == '==>' and imp.right.op == '==>'
    # `*` 高于 `+`。
    add = expr('a + b * c')
    eq(add.op, '+')
    assert isinstance(add.right, BinaryOp)


def multi_line_pipeline_continuation():
    body = fn_body(
        'adults := users\n'
        '    |> where(fn(user): user.age >= 18)\n'
        '    |> map(fn(user): user.{name, age})\n'
    )
    values = body.stmts[0].values[0]
    assert isinstance(values, Call)


def pipeline_continuation_in_control():
    # 续写缩进在结果位置也必须正确闭合（`else`/下一臂不被 DEDENT 隔断）。
    body = fn_body(
        'x := if c => users\n'
        '     |> normalize\n'
        '     else => other\n'
        'y := match v:\n'
        ' | A => users\n'
        '     |> normalize\n'
        ' | B => other\n'
    )
    assert isinstance(body.stmts[0].values[0], IfExpr)
    assert isinstance(body.stmts[1].values[0], Match)


def if_result_and_process():
    r = expr('if x < 0 => "negative" else => "non-negative"')
    assert isinstance(r, IfExpr)
    body = fn_body(
        'if ready:\n'
        '    start()\n'
        'else:\n'
        '    wait()\n'
    )
    assert isinstance(body.stmts[0].expr, If)
    chain = fn_body(
        'x := if a => 1\n'
        '     else if b => 2\n'
        '     else => 3\n'
    )
    assert isinstance(chain.stmts[0].values[0], IfExpr)


def if_condition_binding():
    r = expr('if <name: name, age: age> := find_user(id) => 1 else => 0')
    assert isinstance(r, IfExpr)
    assert isinstance(r.cond, ConditionalBinding)
    assert isinstance(r.cond.pattern, NamedRelationPattern)


def if_mixing_rejected():
    expect_error('fn f():\n    if c => 1 else: 2\n')
    expect_error('fn f():\n    if c: 1 else => 2\n')


def match_result_and_process():
    r = expr('match v:\n'
             ' | 0 => "zero"\n'
             ' | 1..=10 => "small"\n'
             ' | _ => "other"')
    assert isinstance(r, Match)
    eq(r.form, 'result')
    assert isinstance(r.arms[1].pattern, RangePattern)
    assert r.arms[1].pattern.inclusive
    p = fn_body(
        'match event:\n'
        ' | Message::Text(content):\n'
        '     print(content)\n'
        ' | Message::Closed:\n'
        '     shutdown()\n'
    ).stmts[0].expr
    assert isinstance(p, Match)
    eq(p.form, 'process')
    assert isinstance(p.arms[0].body, Block)


def match_partial():
    r = expr('match? event:\n | Message::Text(text) => text')
    assert isinstance(r, Match)
    assert r.partial


def match_guard_and_guard_group():
    g = expr('match v:\n | n if n > 0 => 1\n | _ => 0')
    assert isinstance(g.arms[0].pattern, GuardPattern)
    grp = expr(
        'match t:\n'
        '    | Tree::Leaf => 1\n'
        '    | Tree::Node(node) match:\n'
        '        | value < node.left => 2\n'
        '        | value >= node.left => 3\n'
    )
    pat = grp.arms[1].pattern
    assert isinstance(pat, GuardGroupPattern)
    eq(len(pat.arms), 2)
    eq(grp.arms[1].body, None)


def match_mixing_rejected():
    expect_error('fn f():\n    match v:\n     | A => 1\n     | B: print(2)\n',
                 'cannot mix')


def loops_and_for_patterns():
    body = fn_body(
        'while cond:\n'
        '    work()\n'
        'loop:\n'
        '    if done:\n'
        '        break\n'
        '    next\n'
        'for i in 0..10:\n'
        '    process(i)\n'
        'for (x, y) in points:\n'
        '    draw(x, y)\n'
        'for <name, age> in users:\n'
        '    show(name, age)\n'
    )
    kinds = [type(s.expr).__name__ if isinstance(s, ExprStmt) else type(s).__name__
             for s in body.stmts]
    eq(kinds, ['While', 'Loop', 'For', 'For', 'For'])
    assert isinstance(body.stmts[1].expr.block.stmts[1], ContinueStmt)
    for_node = body.stmts[2].expr
    assert isinstance(for_node, For)
    eq(for_node.var, 'i')
    assert isinstance(for_node.iter, RangeExpr)
    assert isinstance(body.stmts[3].expr.pattern, TuplePattern)
    assert isinstance(body.stmts[4].expr.pattern, NamedRelationPattern)


def go_await_yield_unsafe():
    body = fn_body(
        'handle := go some_work(arg1, arg2)\n'
        'result := await handle\n'
        'value := unsafe: @str_of(buf)\n'
        'raw := unsafe:\n'
        '    a := 1\n'
        '    a + 1\n'
        'yield 1\n'
    )
    eq(type(body.stmts[0].values[0]).__name__, 'Go')
    assert isinstance(body.stmts[1].values[0], Await)
    assert isinstance(body.stmts[2].values[0], Unsafe)
    inner = body.stmts[2].values[0].block
    assert isinstance(inner.expr, __import__('corec.syntax.ast',
                                             fromlist=['Builtin']).Builtin)
    assert isinstance(body.stmts[3].values[0].block.expr, BinaryOp)
    assert isinstance(body.stmts[4], ExprStmt) and isinstance(body.stmts[4].expr, Yield)


def lambda_and_function_values():
    body = fn_body(
        'double := fn(x: int): x * 2\n'
        'square := fn.square\n'
        'variant := .Variant(1)\n'
    )
    assert isinstance(body.stmts[0].values[0], Lambda)
    assert isinstance(body.stmts[1].values[0], FunctionRef)
    assert isinstance(body.stmts[2].values[0], RelativeEnumConstructor)


def enum_paths_and_builtins():
    assert isinstance(expr('Status::Running'), EnumConstructor)
    assert isinstance(expr('Message::Text("hello")'), EnumConstructor)
    assert isinstance(expr('math::add(1, 2)'), Call)
    assert isinstance(expr('math::add'), PathExpr)
    assert isinstance(expr('@sizeOf(value)'), __import__('corec.syntax.ast',
                                                         fromlist=['Builtin']).Builtin)


def string_family_and_interpolation():
    s = expr('"a${b}c"')
    assert isinstance(s, InterpolatedString)
    eq([p if isinstance(p, str) else type(p).__name__ for p in s.parts],
       ['a', 'StringHole', 'c'])
    hole = s.parts[1]
    assert isinstance(hole, StringHole) and isinstance(hole.expr, Ident) and hole.format_spec is None
    fmt = expr('"${amount:.2f}"')
    eq(fmt.parts[0].format_spec, '.2f')
    eq(expr('r"C:\\Users\\Core"').kind, 'string')
    eq(expr('"""a\nb"""').kind, 'string')


def list_and_spread():
    a = expr('[...values, 4]')
    assert isinstance(a, ArrayLit)
    assert isinstance(a.elements[0], Spread)
    eq(expr('[]').elements, [])


def relation_spread():
    r = expr('<a: 1, ...base>')
    assert r.fields[1][0] == '...'
    assert isinstance(r.fields[1][1], Spread)


def unsafe_label_region_and_annotation_stmt():
    body = fn_body(
        '@executionDomain(gpu)\n'
        'loop:\n'
        '    process_batch()\n'
        '@comptime:\n'
        '    value := calculate()\n'
    )
    assert isinstance(body.stmts[0], AnnotatedStmt)
    assert isinstance(body.stmts[1], ExprStmt)
    assert isinstance(body.stmts[1].expr, ComptimeBlock)


def catch_post_clause():
    body = fn_body(
        'cfg := parse_config(text)\n'
        'catch:\n'
        ' | ConfigError::ParseError => default_config()\n'
        ' | e => return Err e\n'
    )
    stmt = body.stmts[0]
    assert isinstance(stmt, LetStmt)
    assert isinstance(stmt.values[0], CatchExpr)
    eq(len(stmt.values[0].arms), 2)
    assert isinstance(stmt.values[0].arms[1].body, ReturnExpr)


# ════════════════════════════════════════════════════════════════════════
# 5. Pattern（§10.8–§10.12）
# ════════════════════════════════════════════════════════════════════════
def pattern_kinds():
    m = expr(
        'match v:\n'
        ' | 42 => 1\n'
        ' | 3.14 => 2\n'
        ' | "ok" => 3\n'
        ' | true => 4\n'
        ' | none => 5\n'
        ' | A::B(x) => 6\n'
        ' | (x, y) => 7\n'
        ' | <name: n, ..rest> => 8\n'
        ' | {"k": q, ..rest} => 9\n'
        ' | [a, b, ..rest] => 10\n'
        ' | 0..10 => 11\n'
        ' | 1 | 2 => 12\n'
        ' | p as whole => 13\n'
        ' | (x, y): Point => 14\n'
        ' | n if n > 0 => 15\n'
        ' | _ => 16\n'
    )
    pats = [a.pattern for a in m.arms]
    assert isinstance(pats[0], LiteralPattern)
    assert isinstance(pats[1], LiteralPattern) and pats[1].lit.kind == 'dex'
    assert isinstance(pats[2], LiteralPattern) and pats[2].lit.kind == 'string'
    assert isinstance(pats[4], NonePattern)
    assert isinstance(pats[5], EnumPattern) and pats[5].path == ['A', 'B']
    assert isinstance(pats[6], TuplePattern)
    assert isinstance(pats[7], NamedRelationPattern) and pats[7].rest == 'rest'
    assert isinstance(pats[8], MappingPattern) and pats[8].rest == 'rest'
    assert isinstance(pats[9], ListPattern) and pats[9].rest == 'rest'
    assert isinstance(pats[10], RangePattern)
    assert isinstance(pats[11], OrPattern)
    assert isinstance(pats[12], AliasPattern) and pats[12].name == 'whole'
    assert isinstance(pats[13], TypePattern)
    assert isinstance(pats[14], GuardPattern)
    assert isinstance(pats[15], Wildcard)


def pattern_shorthand_and_rest():
    m = expr('match u:\n | <name, age, ..rest> => 1')
    pat = m.arms[0].pattern
    eq([f[0] for f in pat.fields], ['name', 'age'])
    assert all(isinstance(f[1], IdentPattern) for f in pat.fields)
    eq(pat.rest, 'rest')


def destructuring_bindings():
    body = fn_body(
        '(x, y) := point\n'
        '<name, age> := user\n'
        '{"name": n, "age": a} := record\n'
        '<position: (px, py), size: (w, h)> := window\n'
    )
    assert isinstance(body.stmts[0].pattern, TuplePattern)
    assert isinstance(body.stmts[1].pattern, NamedRelationPattern)
    assert isinstance(body.stmts[2].pattern, MappingPattern)
    nested = body.stmts[3].pattern
    assert isinstance(nested, NamedRelationPattern)
    assert isinstance(nested.fields[0][1], TuplePattern)


# ════════════════════════════════════════════════════════════════════════
# 6. 类型表达式（§5）
# ════════════════════════════════════════════════════════════════════════
def type_expressions():
    d = first_decl('fn f(a: *int, b: *mut int, c: &mut T, d: [int; 16], '
                   'e: [int], f: fn(int, int) -> int, g: ., h: T?) -> (): 1\n')
    params = d.params
    eq(type(params[0].type_), PtrType)
    eq(params[1].type_.mutable, True)
    eq(type(params[2].type_), RefType)
    assert isinstance(params[3].type_, __import__('corec.syntax.ast',
                                                 fromlist=['ArrayType']).ArrayType)
    assert isinstance(params[4].type_, SliceType)
    assert isinstance(params[5].type_, FunctionType)
    assert isinstance(params[6].type_, InferredType)
    assert type(params[7].type_).__name__ == 'OptionalType'


def named_relation_types():
    t = first_decl('type Packet = <header: Header, metadata: <source: string>, values: [int]>').type_
    assert isinstance(t, NamedRelationType)
    eq(len(t.fields), 3)
    assert isinstance(t.fields[1][1], NamedRelationType)
    assert isinstance(t.fields[2][1], SliceType)
    eq(first_decl('type Empty = <>').type_.fields, [])


# ════════════════════════════════════════════════════════════════════════
# 7. 负例：旧 v4 语法 / 布局错误（§1.6）
# ════════════════════════════════════════════════════════════════════════
def old_v4_syntax_rejected():
    expect_error('pub fn f() -> int: 1\n')
    expect_error('fn f() -> int { return 1 }\n')
    expect_error('fn f(&self) -> int: 1\n')
    expect_error('fn f(&mut self) -> int: 1\n')
    expect_error('fn f(), pub:\n    1\n')
    expect_error('fn f():\n    p := Point { x = 1 }\n')
    expect_error('fn f():\n    flow: work()\n')
    expect_error('fn f():\n    move x = 1\n')
    expect_error('x := 1;\n')
    expect_error('fn f(): match x {\n | A => 1\n}\n')
    expect_error('fn f(): let x = 1\n')
    expect_error('fn f(): x: auto = 1\n')
    expect_error('fn f<T>(x: T): x\n')
    expect_error('fn f() = 1\n')
    expect_error('@hotpatch(ver=1)\nfn f(): 1\n')
    expect_error('fn f():\n    let x = 1\n')


def layout_errors():
    # 圆括号组必须单行（v6 lexer 负责诊断）。
    expect_error('fn f():\n    x := (\n1\n)\n', 'single line')
    # 缩进不一致（v6 lexer 负责诊断）。
    expect_error('fn f():\n        x := 1\n    y := 2\n', 'layout')
    # 关系成员缺逗号（parser 负责诊断）。
    expect_error('fn f():\n    x := <a: 1 b: 2>\n')
    # 具名关系成员缺值。
    expect_error('fn f():\n    x := <a: >\n')


def guard_in_mismatched_context_rejected():
    # Guard 分组内 `|` 后是布尔条件，不是新 Pattern；Pattern 语法混入会响亮失败。
    expect_error('fn f():\n    match v:\n     | A(n) match:\n         | => 1\n')


CASES = [
    # v4 默认路径
    ('v4 default parses struct', v4_default_parses_v4_struct),
    ('v4 default parses function', v4_default_parses_v4_function),
    ('v6 rejects v4 struct', v6_rejects_v4_struct),
    # 文件头
    ('fileid/mod/import four forms', fileid_and_mod_and_imports),
    ('fileid defaults to filename', fileid_defaults_to_filename),
    ('duplicate fileid rejected', fileid_duplicate_rejected),
    ('fileid after decl rejected', fileid_after_decl_rejected),
    ('invalid fileid rejected', fileid_invalid_identifier_rejected),
    ('duplicate mod rejected', mod_duplicate_rejected),
    ('import after decl rejected', import_after_decl_rejected),
    # 顶层声明
    ('type alias group', type_alias_group),
    ('enum variants and payloads', enum_decl_variants_and_payloads),
    ('enum single-line form', enum_single_line_form),
    ('enum group', enum_group),
    ('interface with this and group', interface_with_this_and_group),
    ('interface empty', interface_empty),
    ('interface method body rejected', interface_method_body_rejected),
    ('impl inherent and interface', impl_inherent_and_interface),
    ('impl empty', impl_empty),
    ('method label groups', method_label_groups),
    ('impl missing for rejected', impl_missing_for_rejected),
    ('function forms', function_forms),
    ('local function decl', local_function_decl),
    ('function labels', function_labels),
    ('extern no-body requires forced label', extern_no_body_requires_forced_label),
    ('unsafe/spec labels', unsafe_spec_labels),
    ('label group errors', label_group_errors),
    ('function params', function_params),
    ('function directives', function_directives),
    ('return Err forms', return_err_forms),
    ('top-level bindings', top_level_bindings),
    ('binding tags', binding_tags),
    ('and group mixing rejected', and_group_mixing_rejected),
    ('top-level comptime region', top_level_comptime_region),
    # 表达式
    ('literals', literals),
    ('tuple and group', tuple_and_group),
    ('named relation literals', named_relation_literals),
    ('named relation layout and nesting', named_relation_layout_and_nesting),
    ('relation disambiguation', relation_disambiguation),
    ('dynamic relation literals', dynamic_relation_literals),
    ('projection/update/access', projection_update_and_access),
    ('call named arguments', call_named_arguments),
    ('ranges/pipeline/operators', ranges_pipeline_and_operators),
    ('multi-line pipeline continuation', multi_line_pipeline_continuation),
    ('pipeline continuation in control', pipeline_continuation_in_control),
    ('if result and process', if_result_and_process),
    ('if condition binding', if_condition_binding),
    ('if mixing rejected', if_mixing_rejected),
    ('match result and process', match_result_and_process),
    ('match?', match_partial),
    ('match guard and guard group', match_guard_and_guard_group),
    ('match mixing rejected', match_mixing_rejected),
    ('loops and for patterns', loops_and_for_patterns),
    ('go/await/yield/unsafe', go_await_yield_unsafe),
    ('lambda and function values', lambda_and_function_values),
    ('enum paths and builtins', enum_paths_and_builtins),
    ('string family and interpolation', string_family_and_interpolation),
    ('list and spread', list_and_spread),
    ('relation spread', relation_spread),
    ('annotation statement and comptime block', unsafe_label_region_and_annotation_stmt),
    ('catch post clause', catch_post_clause),
    # Pattern
    ('pattern kinds', pattern_kinds),
    ('pattern shorthand and rest', pattern_shorthand_and_rest),
    ('destructuring bindings', destructuring_bindings),
    # 类型
    ('type expressions', type_expressions),
    ('named relation types', named_relation_types),
    # 负例
    ('old v4 syntax rejected', old_v4_syntax_rejected),
    ('layout errors', layout_errors),
    ('guard mismatch rejected', guard_in_mismatched_context_rejected),
]

for name, fn in CASES:
    check(name, fn)

print(f'\n{passed}/{passed + failed} passed')
if failed:
    print(f', {failed} failed')
    sys.exit(1)
