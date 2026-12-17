#!/usr/bin/env python3
"""V6 retired representation builtins: the old string/word views are rejected.

V6 source semantics are mathematical: a string is text, not a machine word.
The runtime implementation uses the documented runtime ABI boundary
(`runtimeStringWord` / `runtimeWordString`) when it actually needs the word
representation; those are ordinary external functions, not `@` primitives.
"""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
BOOTSTRAP = BASE / "bootstrap"


def corec_check(src: str):
    with tempfile.NamedTemporaryFile("w", suffix=".cr", delete=False) as f:
        f.write(src)
        path = f.name
    try:
        subprocess.run([str(COREC), "clean-cache"], cwd=BASE,
                       capture_output=True, timeout=120)
        r = subprocess.run([str(COREC), "check", path], cwd=BASE,
                           capture_output=True, text=True, timeout=300)
        return r.returncode, r.stdout + r.stderr
    finally:
        os.unlink(path)


def bootstrap_pipeline(src: str):
    if str(BOOTSTRAP) not in sys.path:
        sys.path.insert(0, str(BOOTSTRAP))
    from corec.frontend.lexer import Lexer
    from corec.frontend.parser import Parser
    from corec.frontend.name_resolver import NameResolver
    from corec.frontend.desugar import MatchDesugarer
    from corec.frontend.type_checker import TypeChecker
    from corec.frontend.ir_gen import IRGen
    from corec.utils.module_loader import resolve_imports

    errors = []
    try:
        ast = Parser(Lexer(src).tokenize()).parse_compilation_unit()
        resolve_imports(ast)
        resolver = NameResolver()
        resolver.resolve(ast)
        ast = MatchDesugarer(resolver.symtab).desugar(ast)
        checker = TypeChecker(resolver.symtab)
        checker.check(ast)
        errors = list(resolver.errors) + list(checker.errors)
        if not errors:
            IRGen(resolver.symtab).gen_module(ast)
        return errors
    except Exception as exc:
        return list(errors) + [f"{type(exc).__name__}: {exc}"]


def main() -> int:
    failures = []

    def expect(label, condition, detail=""):
        print(("PASS  " if condition else "FAIL  ") + label +
              ("" if condition else f"  <- {detail}"))
        if not condition:
            failures.append(label)

    for name in ("ptr_of", "str_of"):
        src = (
            "fn main() -> int:\n"
            "    value: mut = 0\n"
            f"    @{name}(value)\n"
            "    return 0\n"
        )
        rc, out = corec_check(src)
        expect(f"retired_@{name}_selfhost_rejected",
               rc == 1 and "unknown @ builtin" in out, (rc, out[:300]))
        errors = bootstrap_pipeline(src)
        expect(f"retired_@{name}_bootstrap_rejected",
               any("unknown @ builtin" in str(e) for e in errors), errors[:3])

    runtime_src = (
        "fn main() -> int:\n"
        "    s := \"hi\"\n"
        "    p := runtimeStringWord(s)\n"
        "    t := runtimeWordString(p)\n"
        "    return strlen(t)\n"
    )
    rc, out = corec_check(runtime_src)
    expect("runtime_word_roundtrip_selfhost", rc == 0, (rc, out[:300]))
    errors = bootstrap_pipeline(runtime_src)
    expect("runtime_word_roundtrip_bootstrap", not errors, errors[:3])

    print(f"{'PASS' if not failures else 'FAIL'}: {len(failures)} failed")
    return 0 if not failures else 1


if __name__ == "__main__":
    raise SystemExit(main())
