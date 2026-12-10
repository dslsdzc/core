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
import @std hashmap

fn main() -> int:
    m: IntMap, mut = intMap()
    intMapPut(&mut m, 7, 11)
    n := intMapSize(&m)
    v := intMapGet(&m, 7)
    match v:
        | none => return 100 + n
        | found => return found + n
'''
lex = Lexer(src, v6=True); tokens = lex.tokenize()
ast = Parser(tokens, v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
resolve_imports(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:3])
print("checker:", tc.errors[:3])
mod = IRGen(r.symtab).gen_module(ast)
try:
    out = Interpreter(mod).run('main', [])
    print("interp result:", out, "(expected 12)")
except Exception as e:
    print("INTERP FAIL:", type(e).__name__, e)
