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

prefix = "fn hp_load_config():\n    return\n\nfn sched_worker_run():\n    return\n\n"
body = pathlib.Path('src/stdlib/seq.cr').read_text(encoding='utf-8')
body = '\n'.join(l for l in body.splitlines() if not l.strip().startswith('import '))
src = prefix + body + '''
type Slot = <
    kind: int
    key: int
    value: int
>

fn main() -> int:
    items: [Slot], mut = []
    items = [...items, <kind: 0, key: 7, value: 11>]
    items = replaceItem(items, 0, <kind: 1, key: 9, value: 22>)
    if sequenceCount(items) != 1:
        return 100 + sequenceCount(items)
    return items[0].value
'''
ast = Parser(Lexer(src, v6=True).tokenize(), v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:2], "checker:", len(tc.errors))
mod = IRGen(r.symtab).gen_module(ast)
asm = X86_64StackAsmGen(mod).generate()
open('build/probe_replace.s','w').write(asm)
subprocess.run(['as','-o','build/probe_replace.o','build/probe_replace.s'],check=True)
if os.path.exists('build/probe_replace'): os.remove('build/probe_replace')
r2 = subprocess.run(['ld','-o','build/probe_replace','build/probe_replace.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:200]); sys.exit(1)
r3 = subprocess.run(['./build/probe_replace'])
print("items[0].value ->", r3.returncode, "(expected 22)")
