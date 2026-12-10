import sys, os, pathlib
sys.path.insert(0,'/home/DslsDZC/core'); sys.path.insert(0,'/home/DslsDZC/core/bootstrap')
os.chdir('/home/DslsDZC/core')
import build_selfhost_native as B
from compiler_manifest import COREC_FILES
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.v6_lower import lower_compilation_unit
from corec.frontend.lambda_lift import lift_and_inline
from corec.utils.module_loader import resolve_imports
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.syntax.ast import FunctionDecl
from corec.backend.x86_64_stack_asm import X86_64StackAsmGen

excluded = ('src/targets/','src/arch/','src/format/')
files = [f for f in COREC_FILES if not f.startswith(excluded)]
src, ranges = B.concat(files, wrapper_fn='compiler_main', with_ranges=True)
module_aliases = {'fmt': ranges['src/stdlib/fmt.cr']}
ast = Parser(Lexer(src, v6=True).tokenize(), v6=True).parse_compilation_unit()
ast = lift_and_inline(ast)
ast = lower_compilation_unit(ast)
if module_aliases:
    for alias, (start, end) in module_aliases.items():
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl) and start <= decl.line <= end:
                decl._module_alias = alias
resolve_imports(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", len(r.errors), "checker:", len(tc.errors))
mod = IRGen(r.symtab).gen_module(ast)
asm = X86_64StackAsmGen(mod).generate()
lines = asm.splitlines()
pathlib.Path('build/corec_dump.s').write_text(asm, encoding='utf-8')
hits = [i for i,l in enumerate(lines) if 'err_cont_25021' in l]
print("hits:", hits)
print("asm lines:", len(lines))
i = hits[0]
fn = None
for j in range(i, 0, -1):
    s = lines[j].strip()
    if s.endswith(':') and not s.startswith('.') and not s.startswith('err_') and not s.startswith('L') and not s.startswith('bb'):
        fn = s
        break
print("enclosing label:", fn)
