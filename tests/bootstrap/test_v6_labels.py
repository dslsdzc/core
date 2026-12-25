#!/usr/bin/env python3
"""V6 M0: function label groups `@[...]` in the bootstrap frontend.

Covers parsing of pub/flow labels, group shape errors, and compatibility of the
legacy `pub fn` / `@hotpatch(...)` forms. No semantic lowering beyond the existing
FunctionDecl.public/Flow fields is expected in M0.
"""
import sys

sys.path.insert(0, 'bootstrap')

from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.syntax.ast import FunctionDecl, Flow

passed = 0
failed = 0


def parse(src):
    return Parser(Lexer(src).tokenize()).parse_compilation_unit()


def expect_ok(name, src, check):
    global passed, failed
    try:
        ast = parse(src)
        check(ast)
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: {e}')
        failed += 1


def expect_error(name, src):
    global passed, failed
    try:
        parse(src)
    except SyntaxError:
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: wrong exception {type(e).__name__}: {e}')
        failed += 1
    else:
        print(f'[FAIL] {name}: accepted but should be rejected')
        failed += 1


def fn(ast):
    return ast.declarations[0]


expect_ok(
    'strong pub label sets public',
    '@[!pub]\nfn f(x: int) -> int:\n    return x\n',
    lambda ast: None if fn(ast).public else (_ for _ in ()).throw(AssertionError('not public')),
)

expect_ok(
    'advice pub label is adopted by bootstrap',
    '@[pub]\nfn f(x: int) -> int:\n    return x\n',
    lambda ast: None if fn(ast).public else (_ for _ in ()).throw(AssertionError('not public')),
)

expect_ok(
    'flow label wraps body in Flow',
    '@[!pub, !flow]\nfn f(x: int) -> int:\n    return x\n',
    lambda ast: (
        None
        if fn(ast).public and isinstance(fn(ast).body, Flow)
        else (_ for _ in ()).throw(AssertionError('label semantics not applied'))
    ),
)

expect_ok(
    'consecutive single-line groups combine',
    '@[!pub]\n@[comptime]\nfn f(x: int) -> int:\n    return x\n',
    lambda ast: None if fn(ast).public else (_ for _ in ()).throw(AssertionError('not public')),
)

expect_ok(
    'empty label group is accepted',
    '@[]\nfn f(x: int) -> int:\n    return x\n',
    lambda ast: None if not fn(ast).public else (_ for _ in ()).throw(AssertionError('unexpected pub')),
)

expect_ok(
    'extern label without body is accepted',
    '@[!extern]\nfn f(x: int) -> int\n',
    lambda ast: None if fn(ast).body is None else (_ for _ in ()).throw(AssertionError('expected no body')),
)

expect_ok(
    'spec label keyword token is accepted',
    '@[spec]\nfn f(x: int) -> int:\n    return x\n',
    lambda ast: None,
)

expect_ok(
    'legacy pub keyword still accepted',
    'pub fn f(x: int) -> int:\n    return x\n',
    lambda ast: None if fn(ast).public else (_ for _ in ()).throw(AssertionError('not public')),
)

expect_ok(
    'legacy @hotpatch annotation still accepted',
    '@hotpatch(ver=1)\nfn f(x: int) -> int:\n    return x\n',
    lambda ast: None,
)

expect_error('negative pub is rejected', '@[-pub]\nfn f(x: int) -> int:\n    return x\n')
expect_error('unknown label is rejected', '@[nonesuch]\nfn f(x: int) -> int:\n    return x\n')
expect_error(
    'multi-line label group is rejected',
    '@[\n!pub\n]\nfn f(x: int) -> int:\n    return x\n',
)
expect_error('label group on struct is rejected', '@[!pub]\nstruct S:\n    x: int\n')

print(f'\n{passed}/{passed + failed} passed')
if failed:
    print(f', {failed} failed')
    sys.exit(1)
