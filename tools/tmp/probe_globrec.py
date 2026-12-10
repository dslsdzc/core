import sys
sys.path.insert(0,'bootstrap')
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.v6_lower import lower_compilation_unit
from corec.utils.module_loader import resolve_imports
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.backend.x86_64_stack_asm import X86_64StackAsmGen

src = '''
type CliCmd = <
    name: string
    desc: string
>

g_cmds : [CliCmd], mut = []

fn addCmd(name: string, desc: string):
    g_cmds = [...g_cmds, CliCmd(<name: name, desc: desc>)]

fn cmdCount() -> int:
    return sequenceCount(g_cmds)

fn cmdName(i: int) -> string:
    return g_cmds[i].name

fn main() -> int:
    addCmd("a", "aa")
    addCmd("b", "bb")
    return cmdCount() + strlen(cmdName(1))
'''
lex = Lexer(src, v6=True)
tokens = lex.tokenize()
ast = Parser(tokens, v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
resolve_imports(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver errors:", r.errors)
print("checker errors:", tc.errors)
try:
    mod = IRGen(r.symtab).gen_module(ast)
    asm = X86_64StackAsmGen(mod).generate()
    print("asm ok", len(asm))
except Exception as e:
    print("FAIL:", type(e).__name__, e)
