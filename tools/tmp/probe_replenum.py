import sys, subprocess, os, pathlib
sys.path.insert(0,'bootstrap')
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.v6_lower import lower_compilation_unit
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.backend.x86_64_stack_asm import X86_64StackAsmGen

prefix = "fn hp_load_config():\n    return\n\nfn sched_worker_run():\n    return\n\nfn streq(a: string, b: string) -> int:\n    return 0\n\n"
body = pathlib.Path('src/stdlib/seq.cr').read_text(encoding='utf-8')
body = '\n'.join(l for l in body.splitlines() if not l.strip().startswith('import '))
src = prefix + body + '''
enum Slot:
    | Vacant
    | Occupied(<key: int, value: int>)

fn main() -> int:
    slots: [Slot], mut = []
    slots = [...slots, Slot::Vacant]
    slots = replaceItem(slots, 0, Slot::Occupied(<key: 9, value: 22>))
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
open('build/probe_replenum.s','w').write(asm)
subprocess.run(['as','-o','build/probe_replenum.o','build/probe_replenum.s'],check=True)
if os.path.exists('build/probe_replenum'): os.remove('build/probe_replenum')
r2 = subprocess.run(['ld','-o','build/probe_replenum','build/probe_replenum.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_replenum'])
print("rc:", r3.returncode, "(22 = replaceItem works on payload enums; 100 = slot still vacant)")
