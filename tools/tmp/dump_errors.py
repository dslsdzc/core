#!/usr/bin/env python3
"""Dump every resolver/checker diagnostic for the corec flat frontend unit."""
import sys, os

sys.path.insert(0, '/home/DslsDZC/core')
sys.path.insert(0, '/home/DslsDZC/core/bootstrap')
os.chdir('/home/DslsDZC/core')

import build_selfhost_native as B
from compiler_manifest import COREC_FILES
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.v6_lower import lower_compilation_unit
from corec.utils.module_loader import resolve_imports
from corec.frontend.name_resolver import NameResolver
from corec.frontend.type_checker import TypeChecker

excluded_axes = ('src/targets/', 'src/arch/', 'src/format/')
corec_files = [f for f in COREC_FILES if not f.startswith(excluded_axes)]
src, ranges = B.concat(corec_files, wrapper_fn='compiler_main', with_ranges=True)
print(f"files {len(corec_files)}")

lex = Lexer(src, v6=True)
tokens = lex.tokenize()
print(f"Tokens: {len(tokens)}")
ast = Parser(tokens, v6=True).parse_compilation_unit()
from corec.frontend.lambda_lift import lift_and_inline
ast = lift_and_inline(ast)
ast = lower_compilation_unit(ast)
resolve_imports(ast)
resolver = NameResolver()
resolver.resolve(ast)
from corec.frontend.desugar import MatchDesugarer
desugarer = MatchDesugarer(resolver.symtab)
ast = desugarer.desugar(ast)
checker = TypeChecker(resolver.symtab)
checker.check(ast)

from collections import Counter
print(f"resolver errors: {len(resolver.errors)}")
for msg, n in Counter(resolver.errors).most_common():
    print(f"  {n}x {msg}")
print(f"checker errors: {len(checker.errors)}")
for msg, n in Counter(checker.errors).most_common():
    print(f"  {n}x {msg}")
