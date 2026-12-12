#!/usr/bin/env python3
"""V6 M0 expression slices in the bootstrap frontend (currently `|>`)."""
import sys

sys.path.insert(0, 'bootstrap')

from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.backend.interpreter import Interpreter

passed = 0
failed = 0


def run(name, src, expected):
    global passed, failed
    try:
        lex = Lexer(src)
        ast = Parser(lex.tokenize()).parse_compilation_unit()
        resolver = NameResolver()
        resolver.resolve(ast)
        ast = MatchDesugarer(resolver.symtab).desugar(ast)
        checker = TypeChecker(resolver.symtab)
        checker.check(ast)
        if resolver.errors or checker.errors:
            raise AssertionError(f'errors={resolver.errors + checker.errors}')
        mod = IRGen(resolver.symtab).gen_module(ast)
        got = Interpreter(mod).run('main', [])
        if got != expected:
            raise AssertionError(f'expected {expected}, got {got}')
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: {e}')
        failed += 1


TOKEN_CASES = [
    ('pipe-gt lexes as one token', '1 |> f', '|>'),
]
for name, src, lexeme in TOKEN_CASES:
    try:
        toks = [t for t in Lexer(src).tokenize() if t.lexeme == '|>']
        assert len(toks) == 1 and toks[0].lexeme == lexeme
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: {e}')
        failed += 1

run(
    'single stage pipeline lowers to a call',
    'fn inc(x: int) -> int:\n    return x + 1\n'
    'fn main() -> int:\n'
    '    r := 7 |> inc\n'
    '    return r\n',
    8,
)

run(
    'pipeline is left associative',
    'fn inc(x: int) -> int:\n    return x + 1\n'
    'fn dbl(x: int) -> int:\n    return x * 2\n'
    'fn main() -> int:\n'
    '    r := 3 |> inc |> dbl\n'
    '    return r\n',
    8,
)

print(f'\n{passed}/{passed + failed} passed')
if failed:
    print(f', {failed} failed')
    sys.exit(1)
