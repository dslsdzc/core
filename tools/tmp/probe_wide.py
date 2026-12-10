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

type Wide = <
    a: int
    b: int
    c: int
>

fn make(n: int) -> [Wide]:
    items: [Wide], mut = []
    i: int, mut = 0
    while i < n:
        items = [...items, <a: i, b: i * 2, c: i * 3>]
        i += 1
    return items

fn main() -> int:
    w := make(5)
    n := sequenceCount(w)
    if n != 5:
        return 100 + n
    if w[4].c != 12:
        return 200 + w[4].c
    return 0
'''
ast = Parser(Lexer(src, v6=True).tokenize(), v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:2], "checker:", tc.errors[:2])
mod = IRGen(r.symtab).gen_module(ast)
asm = X86_64StackAsmGen(mod).generate()
open('build/probe_wide.s','w').write(asm)
subprocess.run(['as','-o','build/probe_wide.o','build/probe_wide.s'],check=True)
if os.path.exists('build/probe_wide'): os.remove('build/probe_wide')
r2 = subprocess.run(['ld','-o','build/probe_wide','build/probe_wide.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_wide'])
print("program rc:", r3.returncode, "(0 means length and wide-element indexing are correct)")
