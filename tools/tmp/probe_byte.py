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
from corec.backend.interpreter import Interpreter

src = '''
fn byteAt(s: string, i: int) -> int:
    return s[i]

fn setByte(s: string, i: int, v: int):
    s[i] = v

fn main() -> int:
    s := alloc(16)
    setByte(s, 1, 90)
    setByte(s, 0, 97)
    return byteAt(s, 0) + byteAt(s, 1) * 256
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
mod = IRGen(r.symtab).gen_module(ast)
try:
    out = Interpreter(mod).run('main', [])
    print("interp result:", out, "expected:", 97 + 90*256)
except Exception as e:
    print("INTERP FAIL:", type(e).__name__, e)
from corec.backend.x86_64_stack_asm import X86_64StackAsmGen
asm = X86_64StackAsmGen(mod).generate()
import re
print("asm byte loads:", len(re.findall(r'movzx r\d+, byte ptr|movzx eax, BYTE PTR', asm)))
print("asm byte stores:", len(re.findall(r', r\d+b|, dl', asm)))
