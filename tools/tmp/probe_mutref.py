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

type Env = <
    slots: [int]
    count: int
>

fn put(e: &mut Env, v: int):
    *e = e... { slots: [...e.slots, v], count: e.count + 1 }

fn addOne(e: &mut Env, v: int):
    e.count = e.count + 1

fn main() -> int:
    direct: Env, mut = <slots: [], count: 0>
    addOne(&mut direct, 1)
    if direct.count != 1:
        return 50 + direct.count
    env: Env, mut = <slots: [], count: 0>
    put(&mut env, 7)
    if env.count != 1:
        return 100 + env.count
    n := sequenceCount(env.slots)
    if n != 1:
        return 200 + n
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
open('build/probe_mutref.s','w').write(asm)
subprocess.run(['as','-o','build/probe_mutref.o','build/probe_mutref.s'],check=True)
if os.path.exists('build/probe_mutref'): os.remove('build/probe_mutref')
r2 = subprocess.run(['ld','-o','build/probe_mutref','build/probe_mutref.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_mutref'])
print("rc:", r3.returncode, "(0 = both field write and whole-record write through &mut persist)")
