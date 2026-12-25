#!/usr/bin/env python3
"""V6 two-frontend parity: the full V6 syntax face vs the default build face.

Λ0 keeps two readers of V6 text:

  * the dedicated V6 parser (`corec parse-v6` / `corec check --v6`), the
    authoritative syntax face, and
  * the default build face (`corec check` / `corec build`), which reads the
    same text through the legacy parser plus the `g_v6_mode` V6 subset.

This suite is the minimal cross-check required before M0 can claim both fronts
agree. It is deliberately not a byte-for-byte AST comparison (the two
implementations store different shapes and the V6 face has no normalized AST
dump): the contract checked here is acceptance, primary diagnostic code, and
execution semantics on the small fixture matrix below.

Positive fixture: `parse-v6` rc=0, `check --v6` rc=0, build-face `check` rc=0,
then `build` + run returns the expected value.

Acceptance-only fixture (currently dynamic mapping): the same three faces must
accept, but no ELF is built. The M0-5 contract here is front-end acceptance;
the runtime representation for dynamic maps is a later milestone.

Negative fixture: both faces reject (rc=1) with the same primary diagnostic
code and the same first diagnostic position. A lexer-level rejection has no
`error[...]` code; both sides must then carry the same message prefix instead.

Known divergences are pinned explicitly: the V6-only construct is accepted by
`parse-v6`/`check --v6` but rejected by the legacy build face. The pin asserts
the current three-face verdict, code and position, so a silent change (or a
future fix) turns this case red instead of being ignored. A fix should move
the entry to POSITIVES or NEGATIVES in the same change.
"""

import re
import subprocess
import tempfile
import textwrap
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"

passed = 0
failed = 0


def run_corec(args, timeout=30):
    try:
        return subprocess.run(
            [str(COREC), *args], cwd=BASE, capture_output=True, text=True, timeout=timeout
        )
    except subprocess.TimeoutExpired:
        return None


def _write(source, suffix=".cr"):
    text = textwrap.dedent(source).lstrip("\n")
    fd, path = tempfile.mkstemp(suffix=suffix)
    with open(fd, "w", encoding="utf-8") as f:
        f.write(text)
    return Path(path)


def primary_code(text):
    m = re.search(r"error\[([A-Z0-9]+)\]", text)
    if m:
        return m.group(1)
    if "single line" in text:
        return "lex:single-line-paren"
    if "error:" in text:
        return "lex:error"
    return "none"


def primary_position(text):
    m = re.search(r"-->\s*(\d+):(\d+)", text)
    if m:
        return (int(m.group(1)), int(m.group(2)))
    return None


def ok(name, cond, detail=""):
    global passed, failed
    if cond:
        passed += 1
        print(f"[PASS] {name}")
    else:
        failed += 1
        print(f"[FAIL] {name}")
        if detail:
            print(detail)


def positive(name, source, want_rc):
    path = _write(source)
    try:
        pv = run_corec(["parse-v6", str(path)])
        v6 = run_corec(["check", "--v6", str(path)])
        bf = run_corec(["check", str(path)])
        if pv is None or v6 is None or bf is None:
            ok(name, False, "timeout on one of parse-v6/check --v6/check")
            return
        if pv.returncode != 0 or v6.returncode != 0 or bf.returncode != 0:
            ok(
                name,
                False,
                "faces disagree:\n"
                f"parse-v6 rc={pv.returncode} {pv.stdout}{pv.stderr}\n"
                f"check --v6 rc={v6.returncode} {v6.stdout}{v6.stderr}\n"
                f"check rc={bf.returncode} {bf.stdout}{bf.stderr}",
            )
            return
        elf = path.with_suffix(".elf")
        built = run_corec(["build", str(path), "-o", str(elf), "--static"], timeout=120)
        if built is None or built.returncode != 0:
            detail = "build failed" if built is None else built.stdout + built.stderr
            ok(name, False, detail)
            return
        try:
            got = subprocess.run([str(elf)], capture_output=True, timeout=10)
        except subprocess.TimeoutExpired:
            ok(name, False, "built binary timed out")
            return
        ok(name, got.returncode == want_rc, f"run rc={got.returncode} want={want_rc}")
    finally:
        path.unlink(missing_ok=True)


def positive_acceptance(name, source):
    """Three-face acceptance without build/run (front-end-only construct)."""
    path = _write(source)
    try:
        pv = run_corec(["parse-v6", str(path)])
        v6 = run_corec(["check", "--v6", str(path)])
        bf = run_corec(["check", str(path)])
        if pv is None or v6 is None or bf is None:
            ok(name, False, "timeout on one of parse-v6/check --v6/check")
            return
        detail = (
            f"parse-v6 rc={pv.returncode}\n{v6.stdout}{v6.stderr}\n"
            f"check --v6 rc={v6.returncode}\n{v6.stdout}{v6.stderr}\n"
            f"check rc={bf.returncode}\n{bf.stdout}{bf.stderr}"
        )
        accepted = (
            pv.returncode == 0
            and v6.returncode == 0
            and "ok" in v6.stdout
            and bf.returncode == 0
            and "ok" in bf.stdout
        )
        ok(name, accepted, detail)
    finally:
        path.unlink(missing_ok=True)


def positive_build_acceptance(name, source):
    """Three-face acceptance plus `corec build` rc=0; no process execution."""
    path = _write(source)
    try:
        pv = run_corec(["parse-v6", str(path)])
        v6 = run_corec(["check", "--v6", str(path)])
        bf = run_corec(["check", str(path)])
        if pv is None or v6 is None or bf is None:
            ok(name, False, "timeout on one of parse-v6/check --v6/check")
            return
        elf = path.with_suffix(".elf")
        built = run_corec(["build", str(path), "-o", str(elf), "--static"], timeout=120)
        detail = (
            f"parse-v6 rc={pv.returncode}\n{v6.stdout}{v6.stderr}\n"
            f"check --v6 rc={v6.returncode}\n{v6.stdout}{v6.stderr}\n"
            f"check rc={bf.returncode}\n{bf.stdout}{bf.stderr}\n"
            f"build rc={None if built is None else built.returncode}\n"
            f"{'' if built is None else built.stdout + built.stderr}"
        )
        accepted = (
            pv.returncode == 0
            and v6.returncode == 0
            and "ok" in v6.stdout
            and bf.returncode == 0
            and "ok" in bf.stdout
            and built is not None
            and built.returncode == 0
        )
        ok(name, accepted, detail)
    finally:
        path.unlink(missing_ok=True)
        path.with_suffix(".elf").unlink(missing_ok=True)


def negative(name, source):
    path = _write(source)
    try:
        pv = run_corec(["parse-v6", str(path)])
        v6 = run_corec(["check", "--v6", str(path)])
        bf = run_corec(["check", str(path)])
        if pv is None or v6 is None or bf is None:
            ok(name, False, "timeout on one of parse-v6/check --v6/check")
            return
        texts = {
            "parse-v6": (pv.returncode, pv.stdout + pv.stderr),
            "check --v6": (v6.returncode, v6.stdout + v6.stderr),
            "check": (bf.returncode, bf.stdout + bf.stderr),
        }
        rejects = all(rc != 0 for rc, _ in texts.values())
        codes = {face: primary_code(text) for face, (_, text) in texts.items()}
        positions = {face: primary_position(text) for face, (_, text) in texts.items()}
        same_code = len(set(codes.values())) == 1
        same_pos = len(set(positions.values())) == 1
        detail = "\n".join(
            f"{face}: rc={rc} code={codes[face]} pos={positions[face]}\n{text}"
            for face, (rc, text) in texts.items()
        )
        ok(name, rejects and same_code and same_pos, detail)
    finally:
        path.unlink(missing_ok=True)


def known_divergence(name, source, expected):
    """Pin a known V6-face-vs-build-face divergence.

    `expected[face] = (rc, primary_code, primary_position)`. This is not a
    parity assertion: it records the gap so it cannot change silently. When
    the build face catches up, this case fails and the entry must move to
    POSITIVES.
    """
    path = _write(source)
    try:
        results = {
            "parse-v6": run_corec(["parse-v6", str(path)]),
            "check --v6": run_corec(["check", "--v6", str(path)]),
            "check": run_corec(["check", str(path)]),
        }
        if any(result is None for result in results.values()):
            ok(name, False, "timeout on one of parse-v6/check --v6/check")
            return
        actual = {}
        detail = []
        for face, result in results.items():
            text = result.stdout + result.stderr
            actual[face] = (result.returncode, primary_code(text), primary_position(text))
            detail.append(f"{face}: {actual[face]}\n{text}")
        ok(name, actual == expected, "\n".join(detail))
    finally:
        path.unlink(missing_ok=True)


POSITIVES = [
    (
        "relation type + literal + forced pub label",
        """
        type Pair = <
            a: int
            b: int
        >

        @[!pub]
        fn make(x: int) -> Pair:
            return <a: x, b: 2>

        fn main() -> int:
            p := make(40)
            return p.a + p.b
        """,
        42,
    ),
    (
        "enum declaration + enum match arms",
        """
        enum Color:
            Red
            Green

        fn main() -> int:
            c := Color::Red
            v := match c:
                | Red => 41
                | Green => 2
            return v
        """,
        41,
    ),
    (
        "interface + impl for record + this receiver",
        """
        interface IShown:
            fn show(this) -> int

        type Box = <
            v: int
        >

        impl IShown for Box:
            fn show(this) -> int:
                return this.v

        fn main() -> int:
            b := <v: 42>
            return b.show()
        """,
        42,
    ),
    (
        "loop with next and break",
        """
        fn main() -> int:
            total : ., mut = 0
            i : ., mut = 0
            loop:
                if i >= 5:
                    break
                i = i + 1
                if i == 3:
                    next
                total = total + i
            return total
        """,
        12,
    ),
    (
        "inherent impl method on record",
        """
        type Counter = <
            n: int
        >

        impl Counter:
            fn bump(this) -> int:
                return this.n + 1

        fn main() -> int:
            c := <n: 41>
            return c.bump()
        """,
        42,
    ),
    (
        "for range with next",
        """
        fn main() -> int:
            total : ., mut = 0
            for i in 0..5:
                if i == 2:
                    next
                total = total + i
            return total + 30
        """,
        38,
    ),
    (
        "multiline relation literal",
        """
        type R = <
            a: int
            b: int
        >

        fn main() -> int:
            r := <
                a: 40
                b: 2
            >
            return r.a + r.b
        """,
        42,
    ),
    (
        "fileid header",
        """
        fileid "parity_demo"

        fn main() -> int:
            return 42
        """,
        42,
    ),
    (
        "string interpolation",
        """
        fn main() -> int:
            x := 40
            s := "v=${x}"
            if s == "v=40":
                return 42
            return 1
        """,
        42,
    ),
    (
        "match? partial match keeps some",
        """
        fn main() -> int:
            v : int? = 5
            r := match? v:
                | x => x
            return match r:
                | none => 1
                | y => y - 5
        """,
        0,
    ),
    (
        "catch success path",
        """
        enum LoadError:
            | Bad

        fn load(ok: bool) -> int:
            if ok:
                return 7
            return Err LoadError::Bad

        fn main() -> int:
            x := load(true)
            catch:
                | LoadError::Bad => return 1
            return x - 7
        """,
        0,
    ),
    (
        "conditional binding",
        """
        fn main() -> int:
            v : int? = 5
            if x := v:
                return x - 5
            return 1
        """,
        0,
    ),
    (
        "range pattern",
        """
        fn main() -> int:
            n := 5
            return match n:
                | 0..=9 => 0
                | _ => 1
        """,
        0,
    ),
    (
        "OR pattern",
        """
        fn main() -> int:
            b := true
            return match b:
                | true | false => 0
        """,
        0,
    ),
    (
        "enum payload binding",
        """
        enum Msg:
            | Text(string)

        fn main() -> int:
            m := Text("core")
            return match m:
                | Text(s) => str_len(s) - 4
                | _ => 1
        """,
        0,
    ),
    (
        "type alias and-group",
        """
        type A = <
            x: int
        >
        and B = <
            y: int
        >

        fn main() -> int:
            a : A = <x: 1>
            b : B = <y: 2>
            return a.x + b.y - 3
        """,
        0,
    ),
    (
        "interface and-group",
        """
        interface A:
            fn a(this) -> int
        and B:
            fn b(this) -> int

        type T = <
            n: int
        >

        impl A for T:
            fn a(this) -> int:
                return this.n

        impl B for T:
            fn b(this) -> int:
                return this.n + 1

        fn main() -> int:
            t : T = <n: 41>
            return t.a() + t.b() - 83
        """,
        0,
    ),
    (
        "enum and-group",
        """
        enum A:
            | A0
        and B:
            | B0

        fn main() -> int:
            return 0
        """,
        0,
    ),
    (
        "tuple type and positional index",
        """
        type Pair = (int, string)

        fn main() -> int:
            p : Pair = (7, "core")
            if p[0] != 7:
                return 1
            return str_len(p[1]) - 4
        """,
        0,
    ),
    (
        "single-field relation projection",
        """
        type U = <
            name: string
            age: int
        >

        fn main() -> int:
            u : U = <name: "a", age: 1>
            p := u.{name}
            return str_len(p) - 1
        """,
        0,
    ),
    (
        "multi-field relation projection",
        """
        type U = <
            name: string
            age: int
        >

        fn main() -> int:
            u : U = <name: "aa", age: 7>
            p := u.{name, age}
            if str_len(p.name) != 2:
                return 1
            return p.age - 7
        """,
        0,
    ),
    (
        "relation update preserves unpatched fields",
        """
        type U = <
            name: string
            age: int
        >

        fn main() -> int:
            u : U = <name: "a", age: 7>
            v := u... { name: "bb" }
            if str_len(v.name) != 2:
                return 1
            if v.age != 7:
                return 2
            if str_len(u.name) != 1:
                return 3
            return 0
        """,
        0,
    ),
    (
        "relation update evaluates patches once and last wins",
        """
        g : int, mut = 0

        fn bump(v: int) -> int:
            g = g + 1
            return v

        type U = <
            n: int
            m: int
        >

        fn main() -> int:
            u : U = <n: 1, m: 2>
            v := u... { n: bump(7), n: bump(9) }
            if g != 2:
                return 1
            if v.n != 9:
                return 2
            if v.m != 2:
                return 3
            return 0
        """,
        0,
    ),
    (
        "sequence spread appends at runtime",
        """
        fn main() -> int:
            xs := [1, 2]
            ys := [...xs, 3]
            if ys[0] != 1:
                return 1
            if ys[1] != 2:
                return 2
            if ys[2] != 3:
                return 3
            total : int, mut = 0
            for x in ys:
                total = total + x
            return total - 6
        """,
        0,
    ),
    (
        "sequence spread of a fixed-length parameter",
        """
        fn f(xs: [int; 2]) -> int:
            ys := [...xs, 3]
            if ys[0] != 1:
                return 1
            if ys[2] != 3:
                return 2
            return 0

        fn main() -> int:
            return f([1, 2])
        """,
        0,
    ),
]

ACCEPTANCE_POSITIVES = [
    (
        "dynamic mapping with static and computed keys",
        """
        fn main() -> int:
            k := "a"
            m := {"x": 1, [k]: 2}
            return 0
        """,
    ),
]

BUILD_ACCEPTANCE_POSITIVES = [
]

NEGATIVES = [
    ("label group before a non-function", '@[!pub]\nstruct S:\n    x: int\n'),
    ("parenthesized group across lines", "fn f() -> int:\n    t := (1,\n        2)\n    return 1\n"),
    ("unknown function label", "@[nonesuch]\nfn f() -> int:\n    return 1\n"),
    ("negative pub label", "@[-pub]\nfn f() -> int:\n    return 1\n"),
    ("bare unsafe label", "@[unsafe]\nfn f() -> int:\n    return 1\n"),
    ("missing relation member value", "fn f():\n    x := <a: >\n"),
    ("label group not adjacent to function", "@[!pub]\n\nfn f() -> int:\n    return 1\n"),
    ("missing relation member comma", "fn f():\n    x := <a: 1 b: 2>\n"),
    ("auto type marker", "fn f() -> auto: 0\n"),
]

KNOWN_DIVERGENCES = []


def main():
    for name, source, want in POSITIVES:
        positive("positive: " + name, source, want)
    for name, source in ACCEPTANCE_POSITIVES:
        positive_acceptance("positive (acceptance): " + name, source)
    for name, source in BUILD_ACCEPTANCE_POSITIVES:
        positive_build_acceptance("positive (build acceptance): " + name, source)
    for name, source in NEGATIVES:
        negative("negative: " + name, source)
    for name, source, expected in KNOWN_DIVERGENCES:
        known_divergence(name, source, expected)
    print(
        f"\n{passed}/{passed + failed} parity cases passed "
        f"({len(POSITIVES)} positive, {len(ACCEPTANCE_POSITIVES)} acceptance-only positive, "
        f"{len(BUILD_ACCEPTANCE_POSITIVES)} build-acceptance positive, "
        f"{len(NEGATIVES)} negative, "
        f"{len(KNOWN_DIVERGENCES)} pinned known divergences)"
    )
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
