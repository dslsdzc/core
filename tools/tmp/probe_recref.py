import sys, os, subprocess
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

type Ctx = <
    caller: int
    scopes: [int]
    inSpec: bool
>

fn top() -> Ctx:
    return <caller: -1, scopes: [7], inSpec: false>

fn countScopes(ctx: Ctx) -> int:
    return sequenceCount(ctx.scopes)

fn firstScope(ctx: Ctx) -> int:
    return ctx.scopes[0]

fn main() -> int:
    c := top()
    n := countScopes(c)
    f := firstScope(c)
    if n != 1:
        return 100 + n
    if f != 7:
        return 200 + f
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
open('build/probe_recref.s','w').write(asm)
r1 = subprocess.run(['as','-o','build/probe_recref.o','build/probe_recref.s'],capture_output=True,text=True)
if r1.returncode: print("as err", r1.stderr[:400]); sys.exit(1)
r2 = subprocess.run(['ld','-o','build/probe_recref','build/probe_recref.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:400]); sys.exit(1)
r3 = subprocess.run(['./build/probe_recref'])
print("program rc:", r3.returncode, "expected 0")
