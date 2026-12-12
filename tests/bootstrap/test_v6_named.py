#!/usr/bin/env python3
"""V6 M0: `<>` named relation literals and types (S1, single-line subset)."""
import sys

sys.path.insert(0, 'bootstrap')
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.syntax.ast import NamedRelationLit, NamedRelationType, BinaryOp, Ident

passed = failed = 0


def parse(src):
    return Parser(Lexer(src).tokenize()).parse_compilation_unit()


def ok(name, fn):
    global passed, failed
    try:
        fn()
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: {e}')
        failed += 1


def bad(name, src):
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
        print(f'[FAIL] {name}: accepted')
        failed += 1


def expr_of(stmt):
    cu = parse(stmt)
    return cu.declarations[0].body.stmts[0].values[0] if cu.declarations else None


ok('literal with fields', lambda: (
    None if isinstance(parse('fn f() -> int:\n    x := <a: 1, b: 2>\n    return 0\n').declarations[0].body.stmts[0].values[0], NamedRelationLit)
    else (_ for _ in ()).throw(AssertionError('not NamedRelationLit'))
))
ok('empty relation', lambda: (
    None if parse('fn f() -> int:\n    x := <>\n    return 0\n').declarations[0].body.stmts[0].values[0].fields == []
    else (_ for _ in ()).throw(AssertionError('empty fields'))
))
ok('field shorthand', lambda: (
    None if parse('fn f() -> int:\n    x := <a, b>\n    return 0\n').declarations[0].body.stmts[0].values[0].fields == [('a', Ident('a')), ('b', Ident('b'))]
    else (_ for _ in ()).throw(AssertionError('shorthand'))
))
ok('comparison after operand still parses as comparison', lambda: (
    None if isinstance(parse('fn f() -> int:\n    x := 1 < 2\n    return 0\n').declarations[0].body.stmts[0].values[0], BinaryOp)
    else (_ for _ in ()).throw(AssertionError('not comparison'))
))
ok('parenthesized comparison inside member', lambda: (
    None if isinstance(parse('fn f() -> int:\n    x := <ok: (1 > 2)>\n    return 0\n').declarations[0].body.stmts[0].values[0].fields[0][1], BinaryOp)
    else (_ for _ in ()).throw(AssertionError('comparison not parsed'))
))
ok('type alias named relation', lambda: (
    None if isinstance(parse('type P = <x: int, y: int>\n').declarations[0].type_, NamedRelationType)
    else (_ for _ in ()).throw(AssertionError('not NamedRelationType'))
))
ok('empty type relation', lambda: (
    None if parse('type P = <>\n').declarations[0].type_.fields == []
    else (_ for _ in ()).throw(AssertionError('empty type'))
))
bad('bare comparison member must be parenthesized', 'fn f() -> int:\n    x := <ok: 1 > 2>\n    return 0\n')
bad('missing member value', 'fn f() -> int:\n    x := <a: >\n    return 0\n')

print(f'\n{passed}/{passed + failed} passed')
if failed:
    print(f', {failed} failed')
    sys.exit(1)
