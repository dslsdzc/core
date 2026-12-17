#!/usr/bin/env python3
"""Bootstrap pipeline tests — Core source → lex → parse → resolve → desugar → typecheck → ir_gen → interpret."""
import sys
sys.path.insert(0, 'bootstrap')

from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser
from corec.frontend.name_resolver import NameResolver
from corec.frontend.desugar import MatchDesugarer
from corec.frontend.type_checker import TypeChecker
from corec.frontend.ir_gen import IRGen
from corec.frontend.v6_lower import lower_compilation_unit
from corec.frontend.lambda_lift import lift_and_inline
from corec.backend.interpreter import Interpreter


def run_test(name, src, expected, v6=False):
    """Compile Core source through the full bootstrap pipeline and compare interpreter result."""
    try:
        lex = Lexer(src, v6=v6)
        ast = Parser(lex.tokenize(), v6=v6).parse_compilation_unit()
        if v6:
            ast = lift_and_inline(ast)
            ast = lower_compilation_unit(ast)
        resolver = NameResolver()
        resolver.resolve(ast)
        desugarer = MatchDesugarer(resolver.symtab)
        ast = desugarer.desugar(ast)
        checker = TypeChecker(resolver.symtab)
        checker.check(ast)
        if resolver.errors or checker.errors:
            print(f"[FAIL] {name}: errors={resolver.errors + checker.errors}")
            return False
        ir_gen = IRGen(resolver.symtab)
        mod = ir_gen.gen_module(ast)
        interp = Interpreter(mod)
        result = interp.run('main', [])
        if result == expected:
            print(f"[PASS] {name}: got {result}")
            return True
        else:
            print(f"[FAIL] {name}: expected {expected}, got {result}")
            return False
    except Exception as e:
        print(f"[ERROR] {name}: {e}")
        import traceback; traceback.print_exc()
        return False


def run_test_raw(name, src, expected):
    """Like run_test but for non-int return types (string, float)."""
    lex = Lexer(src)
    ast = Parser(lex.tokenize()).parse_compilation_unit()
    resolver = NameResolver()
    resolver.resolve(ast)
    desugarer = MatchDesugarer(resolver.symtab)
    ast = desugarer.desugar(ast)
    checker = TypeChecker(resolver.symtab)
    checker.check(ast)
    if resolver.errors or checker.errors:
        print(f"[FAIL] {name}: errors={resolver.errors + checker.errors}")
        return False
    ir_gen = IRGen(resolver.symtab)
    mod = ir_gen.gen_module(ast)
    interp = Interpreter(mod)
    result = interp.run('main', [])
    if result == expected:
        print(f"[PASS] {name}: got {result!r}")
        return True
    else:
        print(f"[FAIL] {name}: expected {expected!r}, got {result!r}")
        return False


passed = 0
failed = 0

def test(name, src, expected):
    global passed, failed
    if run_test(name, src, expected):
        passed += 1
    else:
        failed += 1

def test_v6(name, src, expected):
    global passed, failed
    if run_test(name, src, expected, v6=True):
        passed += 1
    else:
        failed += 1

def test_raw(name, src, expected):
    global passed, failed
    if run_test_raw(name, src, expected):
        passed += 1
    else:
        failed += 1


# ── Arithmetic & Function Calls ──
test('Arithmetic & Call', '''
fn add(a: int, b: int) -> int:
    return a + b
fn main() -> int:
    return add(3, 4)
''', 7)

test('old is an identifier', '''
fn main() -> int:
    old := 40
    return old + 2
''', 42)

test('V4 layout and contracts have zero runtime footprint', '''
fn bounded(x: int) -> int:
    #check(x >= 0)
    #ensure(result >= x)
    return x + 1

fn main() -> int:
    value := bounded(41)
    if value == 42:
        return value
    else:
        return 0
''', 42)

test('V4 layout struct and impl', '''
struct Point:
    x: int
    y: int

impl Point:
    fn sum(&self) -> int:
        return self.x + self.y

fn main() -> int:
    p := Point { x = 20, y = 22 }
    return p.sum()
''', 42)

test('V4 layout enum and multiline match arm', '''
enum Mode:
 | Server
 | Client

fn main() -> int:
    mode := Server
    value := match mode:
     | Server =>
        base := 40
        base + 2
     | Client => 0
    return value
''', 42)

test('V4 lowercase none', '''
fn main() -> int:
    value := none
    return match value:
     | none => 42
     | _ => 0
''', 42)

# ── Loop & Break ──
test('Loop & Break', '''
fn sum(n: int) -> int:
    i: mut = 0
    s: mut = 0
    loop:
        if i >= n:
            break
        s = s + i
        i = i + 1
    return s
fn main() -> int:
    return sum(5)
''', 10)

# ── If / Else ──
test('If/Else', '''
fn max(a: int, b: int) -> int:
    if a > b:
        return a
    else:
        return b
fn main() -> int:
    return max(3, 7)
''', 7)

# ── Struct ──
test('Struct Field Access', '''
struct Point:
    x: int, y: int
fn main() -> int:
    p := Point { x = 10, y = 20 }
    return p.x + p.y
''', 30)

test('Method Call', '''
struct Vec:
    x: int, y: int
impl Vec:
    fn norm(self) -> int:
        return self.x + self.y
fn main() -> int:
    v := Vec { x = 1, y = 2 }
    return v.norm()
''', 3)

test('Nested Structs', '''
struct Inner:
    a: int
struct Outer:
    inner: Inner, b: int
fn main() -> int:
    inner := Inner { a = 5 }
    outer := Outer { inner = inner, b = 10 }
    return outer.inner.a + outer.b
''', 15)

# ── Comparisons & Logic ──
test('Comparisons', '''
fn main() -> int:
    if 2 < 3 && 4 == 4:
        return 1
    return 0
''', 1)

# ── Enum & Match ──
test('Enum Match Unwrap', '''
enum Option:
    Some(int), none
fn main() -> int:
    x := Some(42)
    match x:
        Some(val) => val,
        none => 0,
''', 42)

test('Enum Multi Args', '''
enum Color:
    Red, Green(int), Blue(int, int)
fn main() -> int:
    c := Blue(1, 2)
    match c:
        Red => 0,
        Green(n) => n,
        Blue(a, b) => a + b,
''', 3)

# ── Dex ──
test('Dex Add', '''
fn main() -> dex:
    a := 3.14
    b := 2.86
    return a + b
''', 6.0)

test('Int Dex Mix', '''
fn main() -> dex:
    a := 2
    b := 3.5
    return a + b
''', 5.5)

# ── String ──
test_raw('String Concat', '''
fn main() -> string:
    a := "Hello, "
    b := "World!"
    return a + b
''', "Hello, World!")

# ── Array ──
test('Array Read', '''
fn main() -> int:
    arr := [10, 20, 30]
    return arr[0] + arr[1] + arr[2]
''', 60)

test('Array Mutate', '''
fn main() -> int:
    arr: mut = [10, 20, 30]
    arr[1] = 50
    return arr[0] + arr[1] + arr[2]
''', 90)

# ── For Loop ──
test('For Range Sum', '''
fn main() -> int:
    sum: mut = 0
    for i in 0..10:
        sum = sum + i
    return sum
''', 45)

test('For Array Iter', '''
fn main() -> int:
    arr := [10, 20, 30]
    s: mut = 0
    for val in arr:
        s = s + val
    return s
''', 60)

# ── References ──
test('Ref Deref', '''
fn main() -> int:
    x := 42
    r := &x
    return *r
''', 42)

test('Mut Ref Write', '''
fn main() -> int:
    x: mut = 10
    r := &mut x
    *r = 20
    return *r
''', 20)

# ── Enum Match (via desugar) ──
test('Enum Match Opt', '''
fn main() -> int:
    opt := Some(99)
    match opt:
        Some(val) => val,
        none => 0,
''', 99)

# ── V4 relational type expression ──
test('V4 typeof(expr)', '''
fn main() -> int:
    source := 40
    copy : typeof(source) = source
    return copy + 2
''', 42)

# ── If without else (regression: two-variable comparison) ──
test('If No Else (gt, true)', '''
fn main() -> int:
    a := 10
    b := 3
    if a > b:
        return 100
    return 200
''', 100)

test('If No Else (gt, false)', '''
fn main() -> int:
    a := 3
    b := 10
    if a > b:
        return 100
    return 200
''', 200)

test('If No Else (eq, true)', '''
fn main() -> int:
    a := 5
    b := 5
    if a == b:
        return 99
    return 88
''', 99)

test('If No Else (ne, false)', '''
fn main() -> int:
    a := 5
    b := 5
    if a != b:
        return 99
    return 88
''', 88)

# ── 整数除/模向零截断（BC2/F10：对照 ELF idiv 与 CompCert Z.quot/Z.rem）──
test('Div trunc toward zero (-7/3)', '''
fn main() -> int:
    return -7 / 3
''', -2)

test('Div trunc toward zero (7/-3)', '''
fn main() -> int:
    return 7 / -3
''', -2)

test('Mod sign follows dividend (-7%3)', '''
fn main() -> int:
    return -7 % 3
''', -1)

test('Mod sign follows dividend (7%-3)', '''
fn main() -> int:
    return 7 % -3
''', 1)

# ── Lexer integer literal forms and wide apx literals ──
from corec.syntax.tokens import TokenType

def check_integer_literals():
    tokens = Lexer('0x1f 0o17 0b1010').tokenize()
    values = [int(t.lexeme) for t in tokens if t.type == TokenType.INT_LIT]
    if values != [31, 15, 10]:
        print(f'[FAIL] integer literal forms: got {values}')
        return False
    for bad in ('1_000', '0x1_0', '10f32', '1_000.5'):
        try:
            Lexer(bad).tokenize()
        except SyntaxError:
            continue
        print(f'[FAIL] rejected form was accepted: {bad}')
        return False
    try:
        Lexer('0x').tokenize()
    except SyntaxError:
        pass
    else:
        print('[FAIL] empty prefixed integer was accepted')
        return False
    print('[PASS] integer literal forms: hex/octal/binary; separators/suffixes rejected')
    return True

if not check_integer_literals():
    failed += 1
else:
    passed += 1

test_v6("Optional Some(0) is not none", """
fn main() -> int:
    v: int? = 0
    return match v:
        | none => 1
        | x => x
""", 0)

test_v6("Optional match result keeps none", """
fn choose(flag: int) -> int?:
    if flag == 0:
        return none
    return 5
fn main() -> int:
    p := match choose(0):
        | none => choose(0)
        | found => found
    return match p:
        | none => 7
        | found => found
""", 7)

test_v6("Function tail match keeps the value of a non-returning arm", """
fn choose(x: int) -> int:
    match x:
        | 0 =>
            return 10
        | _ => 20
fn main() -> int:
    return choose(2)
""", 20)

test_v6("Optional none coalesces", """
fn main() -> int:
    v: int? = none
    return v ?? 7
""", 7)

test_v6("Optional Some(0) coalesces", """
fn main() -> int:
    v: int? = 0
    return v ?? 7
""", 0)

test_v6("Optional bool false is not none", """
fn main() -> int:
    v: bool? = false
    return match v:
        | none => 1
        | x => 0
""", 0)

test_v6("Safe index negative is none", """
fn main() -> int:
    a := [11, 22]
    r := a?[-1]
    return r ?? 0
""", 0)

test_v6("Destructuring let", """
fn main() -> int:
    (x, y) := (1, 2)
    return x + y
""", 3)

def expect_reject(name, src, needle):
    global passed, failed
    try:
        lex = Lexer(src, v6=True)
        ast = Parser(lex.tokenize(), v6=True).parse_compilation_unit()
        ast = lift_and_inline(ast)
        ast = lower_compilation_unit(ast)
        resolver = NameResolver()
        resolver.resolve(ast)
        MatchDesugarer(resolver.symtab).desugar(ast)
    except Exception as exc:
        if needle in str(exc):
            print(f"[PASS] {name}: rejected ({needle})")
            passed += 1
            return
        print(f"[FAIL] {name}: wrong rejection: {exc}")
        failed += 1
        return
    print(f"[FAIL] {name}: was accepted")
    failed += 1

test_v6("Lambda capture order", """
fn main() -> int:
    y := 2
    f := fn(x: int): x * 10 + y
    return f(3)
""", 32)

test_v6("Process match? no arm", """
fn main() -> int:
    x := 3
    r: mut = 0
    match? x:
        | 1:
            r = 7
        | 2:
            r = 8
    return r
""", 0)

test_v6("OR pattern binding", """
fn main() -> int:
    x := 3
    return match x:
        | 1 | 3 => 7
        | _ => 0
""", 7)

test_v6("Catch guard true", """
enum E:
    | A
fn f() -> int:
    return Err E::A
fn main() -> int:
    x := f()
    catch:
        | E::A if true => return 1
        | E::A => return 2
    return x
""", 1)

test_v6("Error enum identity", """
enum E1:
    | A
enum E2:
    | A
fn f() -> int:
    return Err E1::A
fn main() -> int:
    a := f()
    catch:
        | E2::A => return 11
        | E1::A => return 22
    return a
""", 22)

test_v6("User enum Err is not error completion", """
enum E:
    | Err(<code: int>)
fn main() -> int:
    e := E::Err(<code: 3>)
    match e:
        | E::Err(<code: c>) => return c
    return 0
""", 3)

expect_reject("Non-exhaustive enum match", """
enum E:
    | A
    | B
fn main() -> int:
    e := A
    return match e:
        | A => 1
""", "non-exhaustive match")

expect_reject("Non-exhaustive scalar match", """
fn main() -> int:
    x := 3
    return match x:
        | 1 => 1
""", "non-exhaustive match")

expect_reject("Cross-enum match patterns", """
enum E1:
    | A
enum E2:
    | A
fn main() -> int:
    e := E1::A
    return match e:
        | E2::A => 11
        | E1::A => 22
""", "match patterns span multiple enums")

test_v6("Enum owner scope is per declaration", """
enum Alpha:
    | A
    | B
enum Beta:
    | X
    | Y
fn consume(value: Beta) -> int:
    match value:
        | Beta::X => return 1
        | Beta::Y => return 0
fn main() -> int:
    value := Alpha::A
    return consume(Beta::X)
""", 1)

# ── Summary ──
print(f"\n{passed}/{passed + failed} passed", end="")
if failed > 0:
    print(f", {failed} failed")
    sys.exit(1)
else:
    print()
