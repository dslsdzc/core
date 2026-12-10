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

type Slot = <
    kind: int
    key: int
    value: int
>

fn valueAt(items: [Slot], i: int) -> int:
    return items[i].value

fn main() -> int:
    items: [Slot], mut = []
    items = [...items, <kind: 0, key: 7, value: 11>]
    items = [...items, <kind: 0, key: 8, value: 12>]
    constant := items[1].value
    dynamic := valueAt(items, 1)
    if constant != 12:
        return 100 + constant
    if dynamic != 12:
        return 200 + dynamic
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
open('build/probe_dynidx.s','w').write(asm)
subprocess.run(['as','-o','build/probe_dynidx.o','build/probe_dynidx.s'],check=True)
if os.path.exists('build/probe_dynidx'): os.remove('build/probe_dynidx')
r2 = subprocess.run(['ld','-o','build/probe_dynidx','build/probe_dynidx.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_dynidx'])
print("rc:", r3.returncode, "(0 = constant and dynamic index agree; 100+x or 200+y = wrong)")
