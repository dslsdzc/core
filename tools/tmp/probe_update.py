import sys, subprocess, os
sys.path.insert(0,'bootstrap')
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.v6_lower import lower_compilation_unit
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.backend.x86_64_stack_asm import X86_64StackAsmGen

src = '''
fn hp_load_config():
    return

fn sched_worker_run():
    return

type M = <
    items: [int]
    n: int
>

fn bump(m: M) -> M:
    return m... { items: [1, 2, 3], n: 1 }

fn main() -> int:
    empty: M = <items: [], n: 0>
    changed := bump(empty)
    count := sequenceCount(changed.items)
    if changed.n != 1:
        return 100 + changed.n
    if count != 3:
        return 200 + count
    return 0
'''
ast = Parser(Lexer(src, v6=True).tokenize(), v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:2], "checker:", len(tc.errors))
mod = IRGen(r.symtab).gen_module(ast)
asm = X86_64StackAsmGen(mod).generate()
open('build/probe_update.s','w').write(asm)
subprocess.run(['as','-o','build/probe_update.o','build/probe_update.s'],check=True)
if os.path.exists('build/probe_update'): os.remove('build/probe_update')
r2 = subprocess.run(['ld','-o','build/probe_update','build/probe_update.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_update'])
print("rc:", r3.returncode, "(0 = record update replaces both fields)")
