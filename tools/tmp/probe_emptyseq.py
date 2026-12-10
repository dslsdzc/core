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

fn main() -> int:
    xs: [int], mut = []
    if sequenceCount(xs) != 0:
        return 100
    xs = [...xs, 5]
    xs = [...xs, 6]
    if sequenceCount(xs) != 2:
        return 200 + sequenceCount(xs)
    return xs[1]
'''
ast = Parser(Lexer(src, v6=True).tokenize(), v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:2], "checker:", len(tc.errors))
mod = IRGen(r.symtab).gen_module(ast)
asm = X86_64StackAsmGen(mod).generate()
open('build/probe_emptyseq.s','w').write(asm)
subprocess.run(['as','-o','build/probe_emptyseq.o','build/probe_emptyseq.s'],check=True)
if os.path.exists('build/probe_emptyseq'): os.remove('build/probe_emptyseq')
r2 = subprocess.run(['ld','-o','build/probe_emptyseq','build/probe_emptyseq.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_emptyseq'])
print("rc:", r3.returncode, "(6 = empty sequence length/append/index all correct)")
