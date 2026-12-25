#!/usr/bin/env python3
"""V6 M0 syntax face of the self-hosted frontend.

Judgement source = `docs/developer/syntax.md` (the only normative V6 syntax
document, §1-§12). The reference implementation being ported is
`bootstrap/corec/frontend/parser_v6.py` (read-only).

M0 boundary: the V6 path only accepts syntax and builds the flat AST. Type
checking, relation semantics, exhaustiveness, error-set inference, HDFG and
execution mapping are M1+; nothing here is rejected because a semantic is
unimplemented. Two channels are exercised:

  * `corec parse-v6 FILE`  — accept the syntax and dump the flat AST (structure)
  * `corec check --v6 FILE` — accept/reject only (syntax gate)

Coverage groups:
  1. Λ0 build path coexistence: the default `check` build face reads V6 text
     through the legacy-parser V6 subset; the full V6 syntax face is
     `parse-v6` / `check --v6`. This group keeps the shared subset and the
     legacy-compatibility acceptance explicit instead of claiming the default
     path is a pure v4 parser.
  2. file header (fileid / mod / four import forms)
  3. top-level declarations (type/enum/interface/impl/fn groups, labels, params)
  4. bindings and destructuring
  5. data relations (tuple, `<>`, `{}`, `[]`, update, projection, spread)
  6. strings (interpolation, format spec, raw, triple-quoted, escaped hole)
  7. operators (`|>`, `>|`, `??`, `==>`, `?.`, `?[]`, `..=`)
  8. control flow (if/match/match?/guard/for/while/loop/next/break/catch/unsafe)
  9. patterns (all §10.8-§10.12 kinds)
 10. type expressions (§5.1)
 11. negative cases (rejected forms, with the diagnostic code)
"""

import os
import subprocess
import sys
import tempfile
import textwrap
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"

passed = 0
failed = 0


def run_corec(args, timeout=120, env=None):
    return subprocess.run(
        [str(COREC), *args], cwd=BASE, capture_output=True, text=True,
        timeout=timeout, env=env,
    )


def _with_file(source, args, filename=None, env=None):
    text = textwrap.dedent(source).lstrip("\n")
    if filename is None:
        with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as src:
            src.write(text)
            path = src.name
        try:
            return run_corec([*args, path], env=env)
        finally:
            os.unlink(path)
    with tempfile.TemporaryDirectory(prefix="core_v6_") as tmp:
        path = os.path.join(tmp, filename)
        with open(path, "w") as src:
            src.write(text)
        return run_corec([*args, path], env=env)


def dump(source, filename=None):
    """`parse-v6`: returns the flat AST dump text (also asserts the verdict)."""
    result = _with_file(source, ["parse-v6"], filename=filename)
    if result.returncode != 0:
        raise AssertionError(
            f"parse-v6 rejected the source: exit={result.returncode}\n"
            f"{result.stdout}\n{result.stderr}"
        )
    return result.stdout


def syntax_ok(source):
    result = _with_file(source, ["check", "--v6"])
    if result.returncode != 0:
        raise AssertionError(
            f"check --v6 rejected the source: exit={result.returncode}\n"
            f"{result.stdout}\n{result.stderr}"
        )
    if "ok" not in result.stdout:
        raise AssertionError(f"check --v6 did not print ok: {result.stdout!r}")
    return result.stdout


def check(name, fn):
    global passed, failed
    try:
        fn()
        print(f"[PASS] {name}")
        passed += 1
    except Exception as exc:  # noqa: BLE001 - test harness reports every failure
        print(f"[FAIL] {name}: {type(exc).__name__}: {exc}")
        failed += 1


def contains(haystack, needle, what="dump"):
    if needle not in haystack:
        raise AssertionError(f"{what}: expected {needle!r} in:\n{haystack}")


def expect_reject(name, source, code="error[P01]"):
    result = _with_file(source, ["parse-v6"])
    if result.returncode == 0:
        raise AssertionError(f"expected a syntax rejection, got exit=0:\n{result.stdout}")
    combined = result.stdout + result.stderr
    if code not in combined:
        raise AssertionError(f"expected diagnostic {code!r} in:\n{combined}")
    # A rejected unit must not dump an accepted tree.
    if result.stdout.strip().startswith("unit "):
        raise AssertionError(f"rejected source still dumped a tree:\n{result.stdout}")


def body(text):
    """Indent a statement sequence into a function body under `fn f():`."""
    return "fn f():\n" + textwrap.indent(textwrap.dedent(text).strip("\n") + "\n", "    ")


# ════════════════════════════════════════════════════════════════════════
# 1. Λ0 build path coexistence (no --v6: default build face)
# ════════════════════════════════════════════════════════════════════════
def v4_default_path_rejects_v4():
    source = """
        struct Point:
            x: int, y: int
        fn main() -> int:
            p := Point { x = 1, y = 2 }
            return p.x
        """
    strict_env = {k: v for k, v in os.environ.items() if k != "CORE_LEGACY"}
    strict = _with_file(source, ["check"], env=strict_env)
    assert strict.returncode != 0, strict.stdout + strict.stderr
    contains(strict.stdout + strict.stderr, "v4 syntax", "strict v4 rejection")
    legacy = _with_file(source, ["check"], env=dict(os.environ, CORE_LEGACY="1"))
    assert legacy.returncode == 0, legacy.stdout + legacy.stderr


def v4_and_v6_share_the_common_subset():
    # A function-only program is valid in both frontends.
    src = """
        fn main() -> int:
            x := 41
            return x + 1
        """
    assert _with_file(src, ["check"]).returncode == 0
    syntax_ok(src)


# ════════════════════════════════════════════════════════════════════════
# 2. File header (§2 / S12)
# ════════════════════════════════════════════════════════════════════════
FILE_HEADER = """
    fileid "helper"
    mod examples::pi
    import math
    import math : m
    import @acme math
    import @acme math : mm

    fn main() -> int: 0
"""


def file_header_forms():
    text = dump(FILE_HEADER)
    contains(text, "unit fileid=helper")
    contains(text, "string text=examples")
    contains(text, "string text=pi")
    contains(text, "import file=math alias=_ project=_")
    contains(text, "import file=math alias=m project=_")
    contains(text, "import file=math alias=mm project=acme")


def file_header_defaults_to_filename():
    # §2.1: without a `fileid` declaration the file id is the basename of the
    # source file with the `.cr` suffix removed.
    text = dump("fn main() -> int: 0\n", filename="foo.cr")
    contains(text, "unit fileid=foo")


def file_header_after_declaration_rejected():
    expect_reject("fileid after decl", "fn f(): 1\nfileid \"a\"\n")


# ════════════════════════════════════════════════════════════════════════
# 3. Top-level declarations (§1.7 / §6 / §7 / §8 / §12)
# ════════════════════════════════════════════════════════════════════════
def type_alias_group_with_and():
    text = dump(
        """
        type Source = <id: string, path: string>
        and Policy = <redaction: Redaction, include_debug: bool>
        """
    )
    contains(text, "type-alias name=Source")
    contains(text, "type-alias name=Policy")
    contains(text, "relation-type")
    contains(text, "member name=redaction")
    # `next` is a V6 global keyword but must be accepted as a member name (§1.7).
    text2 = dump(
        """
        type ExprNode = <cases: [ExprCase]>
        and ExprCase = <value: int, next: ExprNode?>
        """
    )
    contains(text2, "member name=next")
    contains(text2, "optional-type")


def enum_group_variants_and_payloads():
    text = dump(
        """
        enum Level:
            | Debug
            | Info(int)
            | Renamed(<old: string, new: string>)
        and Redaction:
            | None
            | Mask
        """
    )
    contains(text, "enum name=Level")
    contains(text, "variant name=Debug")
    contains(text, "variant name=Info")
    contains(text, "payload=1")
    contains(text, "variant name=Renamed")
    contains(text, "enum name=Redaction")


def enum_single_line_form():
    text = dump("enum E: | A | B(int)\n")
    contains(text, "variant name=A")
    contains(text, "variant name=B")


def interface_group_with_this_receivers():
    text = dump(
        """
        interface Eq:
            @[!pub]
            fn eq(this, other: this) -> bool
        and Ord:
            fn compare(&this, other: this) -> int
        """
    )
    contains(text, "interface name=Eq")
    contains(text, "label name=pub force=1 negative=0")
    contains(text, "method name=eq")
    contains(text, "params=2")
    contains(text, "base-type name=this")
    contains(text, "ref-type mut=0")
    contains(text, "interface name=Ord")


def interface_empty_body():
    text = dump("interface Empty:\n")
    contains(text, "interface name=Empty")


def impl_interface_and_inherent():
    text = dump(
        """
        impl Eq for Point:
            fn eq(this, other: this) -> bool: this.x == other.x
        impl Point:
            fn sum(&this) -> int: this.x + this.y
            fn reset(&mut this): this.x = 0
        """
    )
    contains(text, "impl")
    contains(text, "string text=Eq")
    contains(text, "string text=Point")
    contains(text, "fn name=sum")
    contains(text, "ref-type mut=1")


def impl_empty_body():
    text = dump("impl Point:\n")
    contains(text, "impl")


def function_forms():
    text = dump(
        """
        fn single(x: int) -> int: x * x
        fn proc(x):
            y := x + 1
            return y
        fn empty():
        """
    )
    contains(text, "fn name=single")
    contains(text, "binary op=3")          # OP_MUL
    contains(text, "fn name=proc")
    contains(text, "let")
    contains(text, "return")
    contains(text, "fn name=empty")


def function_labels_and_flow():
    text = dump(
        """
        @[!pub]
        @[!flow, !comptime]
        fn f(x: int) -> int:
            return x
        """
    )
    contains(text, "labels flags=9")       # pub(1) + flow(8)
    contains(text, "label name=pub force=1")
    contains(text, "label name=flow force=1")
    contains(text, "label name=comptime force=1")


def extern_bodyless_function():
    text = dump(
        """
        @[!extern, !ffi("Python")]
        fn py_call(obj: int) -> int
        """
    )
    contains(text, "labels flags=6")       # extern(2) + forced(4)
    contains(text, "label name=ffi force=1")


def local_function_declaration():
    text = dump(body("fn g(x): x + 1\nreturn g(1)"))
    contains(text, "local-fn")
    contains(text, "fn name=g")


def function_parameters():
    text = dump(
        """
        fn connect(host: string, port: int = 8080, (x, y): Point, <a, b>) -> int: 1
        """
    )
    contains(text, "params=4")
    contains(text, "ident-pattern name=host")
    contains(text, "int value=8080")
    contains(text, "tuple-pattern")
    contains(text, "relation-pattern")


def function_directives():
    text = dump(
        """
        fn divide(a: int, b: int) -> int?:
            #check(b != 0)
            #ensure(match result: | Ok(value) => value != none)
            if b == 0:
                return none
            return a / b
        """
    )
    contains(text, "directive name=check")
    contains(text, "directive name=ensure")
    contains(text, "optional-type")
    contains(text, "none")


def top_level_comptime_region():
    text = dump(
        """
        @comptime:
            x := 1
        fn f(): 0
        """
    )
    contains(text, "comptime-decl")
    contains(text, "let")


# ════════════════════════════════════════════════════════════════════════
# 4. Bindings (§4) and destructuring (§3.6)
# ════════════════════════════════════════════════════════════════════════
def binding_forms():
    text = dump(
        """
        x := 42
        name: string = "Core"
        count: int, mut = 0
        shared: mut = 42
        a, b: int = 1, 2
        (p, q) := pair
        <name2, age> := user
        {"k": k} := record
        """
    )
    contains(text, "let")
    contains(text, "name name=x tags=0")
    contains(text, "name name=count tags=1")     # V6_TAG_MUT
    contains(text, "name name=shared tags=1")
    contains(text, "name name=a tags=0")
    contains(text, "name name=b tags=0")
    contains(text, "pattern:")
    contains(text, "tuple-pattern")
    contains(text, "relation-pattern")
    contains(text, "mapping-pattern")


def assignment_and_compound_assignment():
    text = dump(body("x = 1\nx += 2\ny = x"))
    contains(text, "assign")
    contains(text, "binary op=1")                # OP_ADD from the += lowering


# ════════════════════════════════════════════════════════════════════════
# 5. Data relations (§3)
# ════════════════════════════════════════════════════════════════════════
def tuple_and_list_literals():
    text = dump(body('t := (1, 2)\nl := [1, 2, 3]\ne := []\nu := ()'))
    contains(text, "tuple")
    contains(text, "list-literal")
    contains(text, "unit-value")


def named_relation_forms():
    text = dump(
        body(
            """
            point := <x: 10, y: 20>
            empty := <>
            shorthand := <name>
            nested := <
                name: "Alice"
                age: 18
            >
            """
        )
    )
    contains(text, "relation")
    contains(text, "member name=x")
    contains(text, "member name=name")
    contains(text, "int value=18")
    contains(text, "ident name=name")            # shorthand member value


def nested_layout_relation_body():
    # §3.2's nested-body example; the nested body is the last member (the
    # reference implementation rejects a following sibling member).
    text = dump(
        body(
            """
            response := <
                status: 200
                body:
                    data: payload
                    cached: true
            >
            """
        )
    )
    contains(text, "member name=status")
    contains(text, "member name=body")
    contains(text, "member name=data")
    contains(text, "member name=cached")


def dynamic_relation_forms():
    text = dump(
        body(
            """
            cfg := {
                "theme": "dark"
                "debug": true
                name: 1
                [key]: 2
                ...extra
            }
            """
        )
    )
    contains(text, "mapping")
    contains(text, "mapping-entry-static")
    contains(text, "mapping-entry-named")
    contains(text, "mapping-entry-computed")
    contains(text, "mapping-spread")


def sequence_spread_and_relation_spread():
    text = dump(body('xs := [1, ...rest]\nr := <a: 1, ...base>'))
    contains(text, "spread")
    contains(text, "relation-spread")


def relation_update_and_projection():
    text = dump(body("p2 := point... { x: 1 }\nproj := point.{x, y}"))
    contains(text, "relation-update")
    contains(text, "projection")
    contains(text, "string text=x")


def multi_line_list_layout():
    text = dump(
        body(
            """
            values := [
                10
                20
                30
            ]
            """
        )
    )
    contains(text, "list-literal")
    contains(text, "int value=30")


# ════════════════════════════════════════════════════════════════════════
# 6. Strings (§1.4 / §9.9)
# ════════════════════════════════════════════════════════════════════════
def interpolation_and_format_spec():
    text = dump(
        body(
            """
            s := "Hello, ${name}!"
            f := "${x:.2f} ${y:d}"
            esc := "cost: \\${not_a_hole}"
            n := "nested ${call(other("inner"))}"
            """
        )
    )
    contains(text, "interpolated-string")
    contains(text, "hole format=_")
    contains(text, "hole format=.2f")
    contains(text, "hole format=d")
    contains(text, "cost: ${not_a_hole}")
    contains(text, "call")


def raw_and_triple_quoted_strings():
    text = dump(
        body(
            '''
            raw := r"C:\\Users\\Core"
            multi := """
            line one
            line two
            """
            '''
        )
    )
    contains(text, 'text=C:\\Users\\Core')
    contains(text, "line one")


def char_and_numeric_literals():
    text = dump(body("c := 'a'\ni := 42\nd := 3.14\ne := 1e-3\nbig := 1_000_000"))
    contains(text, "char")
    contains(text, "int value=1000000")
    # `1e-3` expands to 0.001, scaled by 10^6.
    contains(text, "dex scaled=1000")


# ════════════════════════════════════════════════════════════════════════
# 7. Operators (§1.5 / §8.14 / §9.4 / §9.6 / §10.4)
# ════════════════════════════════════════════════════════════════════════
def pipeline_and_compose():
    pipe = dump(body("r := a |> f |> g"))
    # `a |> f |> g` lowers to g(f(a)) — nested calls, left associative.
    contains(pipe, "call")
    compose = dump(body("r := f >| g"))
    contains(compose, "compose")


def null_coalescing_and_implication():
    text = dump(body("a := x ?? 0\nb := p ==> q"))
    contains(text, "binary op=24")               # OP_NULL_COALESCE
    contains(text, "binary op=23")               # OP_IMPLIES


def optional_access_and_safe_index():
    text = dump(body("a := x?.field\nb := xs?[0]"))
    contains(text, "safe-field field=field")
    contains(text, "safe-index")


def range_forms():
    text = dump(body("a := 0..4\nb := 0..=4"))
    contains(text, "range inclusive=0")
    contains(text, "range inclusive=1")


def precedence_shape():
    text = dump(body("r := a + b * c == d && e"))
    # && is the outermost node (op 12), then == (op 6), then + and *.
    contains(text, "binary op=12")
    contains(text, "binary op=6")
    contains(text, "binary op=1")
    contains(text, "binary op=3")


def builtin_and_function_reference():
    text = dump(body("n := @sizeOf(x)\nf := fn.name"))
    contains(text, "builtin name=sizeOf")
    contains(text, "fn-ref name=name")


def lambda_expression():
    text = dump(body("g := fn(x: int) -> int: x + 1"))
    contains(text, "lambda")
    # §8.12: a multi-line lambda uses ':' + Layout and an explicit `return`.
    text2 = dump(
        body(
            """
            g := fn(y: int) -> int:
                z := y * 2
                return z + 1
            """
        )
    )
    contains(text2, "lambda")
    contains(text2, "block")
    contains(text2, "return")


# ════════════════════════════════════════════════════════════════════════
# 8. Control flow (§8.6 / §10 / §11 / §14)
# ════════════════════════════════════════════════════════════════════════
def if_process_and_result_forms():
    process = dump(
        body(
            """
            if x == 0:
                x = 1
            else if x == 1:
                x = 2
            else:
                x = 3
            """
        )
    )
    contains(process, "if")
    result = dump(body("v := if x > 0 => 1 else => 2"))
    contains(result, "if-result")


def conditional_binding():
    text = dump(
        body(
            """
            if Some(x) := opt:
                return x
            """
        )
    )
    contains(text, "conditional-binding")
    contains(text, "enum-pattern")


def loop_forms():
    text = dump(
        body(
            """
            while count < 3:
                count = count + 1
            loop:
                break
            for item in items:
                next
            for (k, v) in pairs:
                next
            """
        )
    )
    contains(text, "while")
    contains(text, "loop")
    contains(text, "break")
    contains(text, "for var=item")
    contains(text, "loop-tail")
    contains(text, "for var=_")
    contains(text, "tuple-pattern")


def match_result_form():
    text = dump(
        body(
            """
            m := match count:
                | 0 => "zero"
                | n if n > 5 => "big"
                | _ as other => "other"
            """
        )
    )
    contains(text, "match partial=0 form=0")
    contains(text, "arm form=0")
    contains(text, "guard-pattern")
    contains(text, "alias-pattern as=other")


def match_partial_marker():
    text = dump(
        body(
            """
            m := match? count:
                | 0 => 0
            """
        )
    )
    contains(text, "match partial=1")


def match_process_form():
    text = dump(
        body(
            """
            match count:
                | 0:
                    count = 1
                | _:
                    count = 2
            """
        )
    )
    contains(text, "match partial=0 form=1")


def match_guard_group():
    text = dump(
        body(
            """
            m := match count:
                | n match:
                    | n > 5 => "big"
                    | _ => "small"
            """
        )
    )
    contains(text, "guard-group")
    contains(text, "guard-arm")


def catch_clause():
    # §11.2: `catch` follows the failing statement on the next line at the same
    # layout level; the single-line branch form is allowed.
    text = dump(
        body(
            """
            x := risky()
            catch: | Err(e) => 0
            """
        )
    )
    contains(text, "catch-expr")
    contains(text, "arm form=0")
    text2 = dump(
        body(
            """
            user := load_user(id)
            catch:
                | UserMissing => default_user()
                | e => return Err e
            """
        )
    )
    contains(text2, "catch-expr")
    contains(text2, "return-expr")
    contains(text2, "ctor")


def unsafe_region():
    text = dump(body("unsafe:\n    x := *p\n") )
    contains(text, "unsafe")
    text2 = dump(body("y := unsafe: *p"))
    contains(text2, "unsafe")


def concurrency_forms():
    text = dump(body("go work()\nawait job\nyield 1"))
    contains(text, "go")
    contains(text, "await")
    contains(text, "yield")


def return_err_form():
    text = dump(body('if x == 0:\n    return Err "file not found"\nreturn 1'))
    contains(text, "return")
    contains(text, "ctor")
    contains(text, "string text=Err")


# ════════════════════════════════════════════════════════════════════════
# 9. Patterns (§10.8-§10.12)
# ════════════════════════════════════════════════════════════════════════
def pattern_kinds():
    text = dump(
        body(
            """
            m := match v:
                | _ => 0
                | none => 1
                | 1..=5 => 2
                | [a, b, ..rest] => 3
                | <x: 1, ..tail> => 4
                | {"k": p, ..rem} => 5
                | n: int => 6
                | A | B => 7
                | C(d) => 8
                | e as alias => 9
                | (f, g) => 10
            """
        )
    )
    contains(text, "wildcard")
    contains(text, "none-pattern")
    contains(text, "range-pattern")
    contains(text, "list-pattern")
    contains(text, "relation-pattern")
    contains(text, "mapping-pattern")
    contains(text, "type-pattern")
    contains(text, "or-pattern")
    contains(text, "enum-pattern")
    contains(text, "alias-pattern")
    contains(text, "tuple-pattern")


def pattern_rest_binding_names():
    text = dump(
        body(
            """
            m := match xs:
                | [a, ..rest] => 1
                | <x: 1, ..tail> => 2
                | {"k": p, ..rem} => 3
            """
        )
    )
    contains(text, "list-pattern rest=rest")
    contains(text, "relation-pattern rest=tail")
    contains(text, "mapping-pattern rest=rem")


# ════════════════════════════════════════════════════════════════════════
# 10. Type expressions (§5.1)
# ════════════════════════════════════════════════════════════════════════
def type_expressions():
    # §1.6: a parenthesized group (the parameter list included) must be written
    # on one source line.
    text = dump(
        """
        fn f(a: int, b: Box[int], c: int?, d: [int], e: [int; 4], g: (int, bool), h: &mut int, i: *mut int, j: fn(int) -> int, k: ., l: <x: int>, m: pkg::Thing):
        """
    )
    contains(text, "base-type name=int")
    contains(text, "generic-type")
    contains(text, "optional-type")
    contains(text, "slice-type")
    contains(text, "array-type size=4")
    contains(text, "tuple-type")
    contains(text, "ref-type mut=1")
    contains(text, "ptr-type mut=1")
    contains(text, "fn-type")
    contains(text, "inferred-type")
    contains(text, "relation-type")
    contains(text, "path-type")
    contains(text, "string text=Thing")


def type_definition_relation_and_optional():
    text = dump(
        """
        type ExprNode = <cases: [ExprCase]>
        and ExprCase = <value: int, next: ExprNode?>
        """
    )
    contains(text, "slice-type")
    contains(text, "optional-type")


# ════════════════════════════════════════════════════════════════════════
# 11. Negative cases (syntax is rejected, with a diagnostic)
# ════════════════════════════════════════════════════════════════════════
def negative_cases():
    expect_reject("v4 struct declaration", "struct S:\n    x: int\n")
    expect_reject("v4 pub function prefix", "pub fn f() -> int:\n    return 1\n")
    expect_reject("v4 &self receiver", "fn f(&self) -> int:\n    return 1\n")
    expect_reject("v4 &mut self receiver", "fn f(&mut self) -> int:\n    return 1\n")
    expect_reject("v4 function tail tag", "fn f() -> int, pub:\n    return 1\n")
    expect_reject("v4 single-line annotation", "@hotpatch(ver=1)\nfn f() -> int:\n    return 1\n")
    expect_reject("v4 braced body", "fn f() -> int { return 1 }\n")
    expect_reject("v4 struct literal", "fn f():\n    p := Point { x = 1 }\n")
    expect_reject("v4 let statement", "fn f():\n    let x = 1\n")
    expect_reject("explicit generic parameter list", "fn f[T]() -> int: 0\n")
    expect_reject("interface method with body",
                  "interface I:\n    fn f(this) -> int: 1\n")
    expect_reject("unknown function label", '@[nonesuch]\nfn f(): 1\n')
    expect_reject("negative pub label", '@[-pub]\nfn f(): 1\n')
    expect_reject("bare unsafe label", '@[unsafe]\nfn f(): 1\n')
    expect_reject("bodyless function needs extern", "fn f(x: int) -> int\n")
    expect_reject("unforced extern bodyless", '@[extern]\nfn f(x: int) -> int\n')
    expect_reject("mixed result/process match arms",
                  body("m := match v:\n    | 1 => 2\n    | _:\n        x := 1\n"))
    expect_reject("bad format specifier", body('s := "${x:zzz}"'))
    expect_reject("auto type marker", "fn f() -> auto: 0\n")
    # §1.6 is a lexical rule: the parenthesis message has no P-code prefix.
    expect_reject("parenthesized group across lines",
                  body("t := (1,\n    2)\n"), code="error:")
    expect_reject("interface method without result",
                  "interface I:\n    fn f(this)\n")


NEGATIVE_GROUPS = [("syntax rejections", negative_cases)]


def main():
    if not COREC.exists():
        print(f"[FAIL] missing native compiler: {COREC}")
        return 1
    simple = [
        ("v4 default path rejects v4", v4_default_path_rejects_v4),
        ("v4 and v6 share the common subset", v4_and_v6_share_the_common_subset),
        ("file header forms", file_header_forms),
        ("file header defaults to filename", file_header_defaults_to_filename),
        ("file header after declaration rejected", file_header_after_declaration_rejected),
        ("type alias group with and", type_alias_group_with_and),
        ("enum group variants and payloads", enum_group_variants_and_payloads),
        ("enum single-line form", enum_single_line_form),
        ("interface group with this receivers", interface_group_with_this_receivers),
        ("interface empty body", interface_empty_body),
        ("impl interface and inherent", impl_interface_and_inherent),
        ("impl empty body", impl_empty_body),
        ("function forms", function_forms),
        ("function labels and flow", function_labels_and_flow),
        ("extern bodyless function", extern_bodyless_function),
        ("local function declaration", local_function_declaration),
        ("function parameters", function_parameters),
        ("function directives", function_directives),
        ("top-level comptime region", top_level_comptime_region),
        ("binding forms", binding_forms),
        ("assignment and compound assignment", assignment_and_compound_assignment),
        ("tuple and list literals", tuple_and_list_literals),
        ("named relation forms", named_relation_forms),
        ("nested layout relation body", nested_layout_relation_body),
        ("dynamic relation forms", dynamic_relation_forms),
        ("sequence and relation spread", sequence_spread_and_relation_spread),
        ("relation update and projection", relation_update_and_projection),
        ("multi-line list layout", multi_line_list_layout),
        ("interpolation and format spec", interpolation_and_format_spec),
        ("raw and triple-quoted strings", raw_and_triple_quoted_strings),
        ("char and numeric literals", char_and_numeric_literals),
        ("pipeline and compose", pipeline_and_compose),
        ("null coalescing and implication", null_coalescing_and_implication),
        ("optional access and safe index", optional_access_and_safe_index),
        ("range forms", range_forms),
        ("precedence shape", precedence_shape),
        ("builtin and function reference", builtin_and_function_reference),
        ("lambda expression", lambda_expression),
        ("if process and result forms", if_process_and_result_forms),
        ("conditional binding", conditional_binding),
        ("loop forms", loop_forms),
        ("match result form", match_result_form),
        ("match partial marker", match_partial_marker),
        ("match process form", match_process_form),
        ("match guard group", match_guard_group),
        ("catch clause", catch_clause),
        ("unsafe region", unsafe_region),
        ("concurrency forms", concurrency_forms),
        ("return err form", return_err_form),
        ("pattern kinds", pattern_kinds),
        ("pattern rest binding names", pattern_rest_binding_names),
        ("type expressions", type_expressions),
        ("type definition relation and optional", type_definition_relation_and_optional),
    ]
    for name, fn in simple:
        check(name, fn)
    for name, fn in NEGATIVE_GROUPS:
        check(name, fn)
    print(f"{passed}/{passed + failed} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
