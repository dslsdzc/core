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

fn streq(a: string, b: string) -> int:
    return 0

enum Slot:
    | Vacant
    | Occupied(<key: int, value: int>)

fn setSlot(slots: [Slot], i: int, slot: Slot) -> [Slot]:
    rebuilt: [Slot], mut = []
    position: int, mut = 0
    for existing in slots:
        if position == i:
            rebuilt = [...rebuilt, slot]
        else:
            rebuilt = [...rebuilt, existing]
        position += 1
    return rebuilt

fn main() -> int:
    slots: [Slot], mut = []
    slots = [...slots, Slot::Vacant]
    target := Slot::Occupied(<key: 9, value: 22>)
    slots = setSlot(slots, 0, target)
    return match slots[0]:
        | Slot::Occupied(<key: k, value: v>) => v
        | _ => 100
'''
ast = Parser(Lexer(src, v6=True).tokenize(), v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:2], "checker:", len(tc.errors))
mod = IRGen(r.symtab).gen_module(ast)
asm = X86_64StackAsmGen(mod).generate()
open('build/probe_setslot.s','w').write(asm)
subprocess.run(['as','-o','build/probe_setslot.o','build/probe_setslot.s'],check=True)
if os.path.exists('build/probe_setslot'): os.remove('build/probe_setslot')
r2 = subprocess.run(['ld','-o','build/probe_setslot','build/probe_setslot.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_setslot'])
print("rc:", r3.returncode, "(22 = payload survives; 100 = lost)")
