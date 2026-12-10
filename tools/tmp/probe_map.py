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
for f in ('src/stdlib/word_ops.cr','src/stdlib/seq.cr','src/stdlib/hashmap.cr'):
    body = pathlib.Path(f).read_text(encoding='utf-8')
    body = '\n'.join(l for l in body.splitlines() if not l.strip().startswith('import '))
    prefix += body + "\n" 
src = prefix + '''
fn main() -> int:
    m: IntMap, mut = intMap()
    intMapPut(&mut m, 7, 11)
    v := intMapGet(&m, 7)
    n := intMapGet(&m, 7)
    match v:
        | none => return 100
        | found => return found
'''
ast = Parser(Lexer(src, v6=True).tokenize(), v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:2], "checker:", len(tc.errors))
mod = IRGen(r.symtab).gen_module(ast)
asm = X86_64StackAsmGen(mod).generate()
open('build/probe_map.s','w').write(asm)
subprocess.run(['as','-o','build/probe_map.o','build/probe_map.s'],check=True)
if os.path.exists('build/probe_map'): os.remove('build/probe_map')
r2 = subprocess.run(['ld','-o','build/probe_map','build/probe_map.o','build/runtime.o'],capture_output=True,text=True)
if r2.returncode: print("ld err", r2.stderr[:300]); sys.exit(1)
r3 = subprocess.run(['./build/probe_map'])
print("intMapGet ->", r3.returncode, "(expected 11)")
