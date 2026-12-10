import sys
sys.path.insert(0,'bootstrap')
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.v6_lower import lower_compilation_unit
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.backend.interpreter import Interpreter

src = '''
type Slot = <
    kind: int
    key: int
>

fn make(n: int) -> [Slot]:
    items: [Slot], mut = []
    i: int, mut = 0
    while i < n:
        items = [...items, <kind: 0, key: i>]
        i += 1
    return items

fn main() -> int:
    s := make(16)
    n := sequenceCount(s)
    if n != 16:
        return 1000 + n
    return s[3].key
'''
lex = Lexer(src, v6=True); tokens = lex.tokenize()
ast = Parser(tokens, v6=True).parse_compilation_unit()
ast = lower_compilation_unit(ast)
r = NameResolver(); r.resolve(ast)
ast = MatchDesugarer(r.symtab).desugar(ast)
tc = TypeChecker(r.symtab); tc.check(ast)
print("resolver:", r.errors[:3])
print("checker:", tc.errors[:3])
mod = IRGen(r.symtab).gen_module(ast)
try:
    out = Interpreter(mod).run('main', [])
    print("result:", out, "(expected 3)")
except Exception as e:
    print("INTERP FAIL:", type(e).__name__, e)
