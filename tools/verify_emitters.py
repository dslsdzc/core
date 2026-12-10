#!/usr/bin/env python3
"""Verify pure backend arithmetic against the bootstrap interpreter.

Extracts frameSize, frameOverhead, the sizes.cr helpers and layoutRoundUp from
the compiler tree, runs them through the V6 bootstrap pipeline, and checks the
alignment and overhead contracts. No assembler or linker is involved.
"""
import re
import sys

sys.path.insert(0, 'bootstrap')

from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.lambda_lift import lift_and_inline
from corec.frontend.v6_lower import lower_compilation_unit
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.backend.interpreter import Interpreter


def extract(path, name):
    src = open(path, encoding='utf-8').read()
    start = src.index(f'fn {name}(')
    end = src.index('\nfn ', start + 1)
    return src[start:end].strip()


def run(src):
    lex = Lexer(src, v6=True)
    ast = Parser(lex.tokenize(), v6=True).parse_compilation_unit()
    ast = lift_and_inline(ast)
    ast = lower_compilation_unit(ast)
    resolver = NameResolver()
    resolver.resolve(ast)
    ast = MatchDesugarer(resolver.symtab).desugar(ast)
    checker = TypeChecker(resolver.symtab)
    checker.check(ast)
    if resolver.errors or checker.errors:
        raise SystemExit(f"errors: {resolver.errors + checker.errors}")
    mod = IRGen(resolver.symtab).gen_module(ast)
    return Interpreter(mod).run('main', [])


def main() -> int:
    frame_size = extract('src/arch/x86_64/frame.cr', 'frameSize')
    frame_overhead = extract('src/arch/x86_64/frame.cr', 'frameOverhead')
    sizes = open('src/arch/x86_64/sizes.cr', encoding='utf-8').read()
    round_up = extract('src/targets/x86_64/linux/elf/frontend_target.cr', 'layoutRoundUp')
    src = (
        sizes + "\n\n"
        + frame_size + "\n\n"
        + frame_overhead + "\n\n"
        + round_up + "\n\n"
        + '''fn main() -> int:
    if frameSize(0, 0) != 0:
        return 1
    if frameSize(1, 0) != 16:
        return 2
    if frameSize(1, 1) != 8:
        return 3
    if frameSize(2, 0) != 16:
        return 4
    if frameSize(2, 1) != 24:
        return 5
    if frameSize(3, 1) != 24:
        return 6
    if layoutRoundUp(0, 8) != 0:
        return 7
    if layoutRoundUp(5, 8) != 8:
        return 8
    if layoutRoundUp(8, 8) != 8:
        return 9
    if layoutRoundUp(9, 1) != 9:
        return 10
    if frameOverhead(0, 0) != 6:
        return 11
    if frameOverhead(0, 1) != 24:
        return 12
    if frameOverhead(16, 0) != 14:
        return 13
    if frameOverhead(16, 1) != 32:
        return 14
    return 0
'''
    )
    result = run(src)
    if result != 0:
        print(f"[FAIL] emitter contract check returned {result}")
        return 1
    print("[PASS] frameSize alignment, frameOverhead and layoutRoundUp")
    return 0


if __name__ == '__main__':
    sys.exit(main())
