# `corec vc-stats` — SMT stage 0 theory classification

`vc-stats` is a **read-only** reporting command. It runs the normal frontend
(parse / resolve / type check / spec VC extraction), then classifies the AST of
each existing spec VC into a first-order theory family. It does not change
checking, VC status, CSR1 output, IR, or code generation.

## Usage

```bash
./build/corec vc-stats FILE.cr
```

Exit code follows the normal frontend: `0` when the frontend is clean, `1` when
there are diagnostics. Diagnostics are still printed normally; stats are printed
after the frontend phase.

## Sample

Source:

```core
fn f(x: int, y: int, b: bool) -> int:
    #check(true && !false)
    #check(1 + 2 == 3)
    #check(x + 1 >= 0)
    #check(1.5 + 2.5 > 3.0)
    #check(forall(i: int): i >= 0 ==> i >= 0)
    #check(x == y)
    #check("a" == "a")
    #ensure(match result: | Ok(v) => v >= 0 | Err(e) => true)
    return x
```

Output (after the usual `[1/5]...` frontend lines):

```text
[vc-stats] vc 0 fn=f kind=check theory=Prop reason=propositional
[vc-stats] vc 1 fn=f kind=check theory=LIA reason=linear-int
[vc-stats] vc 2 fn=f kind=check theory=LIA reason=linear-int
[vc-stats] vc 3 fn=f kind=check theory=LRA reason=linear-real
[vc-stats] vc 4 fn=f kind=check theory=quantifier reason=quantified
[vc-stats] vc 5 fn=f kind=check theory=EUF reason=equality/uninterpreted
[vc-stats] vc 6 fn=f kind=check theory=unsupported reason=not-faithfully-expressible
[vc-stats] vc 7 fn=f kind=ensure theory=LIA reason=linear-int
[vc-stats] total=8 prop=1 euf=1 lia=3 lra=1 bv=0 array=0 quantifier=1 unsupported=1
```

## Classification

Each VC gets exactly **one** primary theory (highest family present):

| Theory | Meaning |
|---|---|
| `Prop` | propositional connectives / bool literals |
| `EUF` | equality over uninterpreted terms (e.g. two parameters) |
| `LIA` | linear integer arithmetic / integer comparisons |
| `LRA` | exact-decimal (`dex`) arithmetic / comparisons |
| `BV` | shifts / bit-vector-shaped operations |
| `array` | index / array-shaped expressions |
| `quantifier` | `forall` / `exists` with a faithfully expressible body |
| `unsupported` | anything not faithfully expressible in the above |

Family precedence for the single label is:

```text
unsupported > quantifier > array > BV > LRA > LIA > EUF > Prop
```

`unsupported` is deliberate and conservative. Current examples: function calls
inside a VC, struct field access, `old(...)`, unexpanded `match result`, string /
char / enum payload expressions, pointer/byte operations, and quantified bodies
that themselves contain unsupported nodes. These are never guessed into a
theory.

## Guarantees

- No VC is added, removed, reordered, or reclassified for the compiler's own
  purposes; the command only reads `g_spec_expr`.
- `assumes`, `status`, `proof`, CSR1 and generated artifacts are untouched.
- No temporary ELF / `.ccr` is produced next to the source.
- Output is deterministic for the same source and compiler.

## Limits

- One theory per VC; mixed VCs are bucketed by the highest family, not split.
- The classifier uses the AST shape, not a full type model; bare equality between
  two unknown identifiers is reported as `EUF`.
- It is a census, not a solver or a feasibility guarantee: `LIA` / `LRA` entries
  may still contain constructs a future encoder rejects.
- `vc-stats` is stage 0 only; it does not emit SMT-LIB or call an SMT solver.

## Test

`tests/selfhost/test_vc_stats.py` covers all families, total/per-theory counts,
no-VC input, diagnostics exit code, determinism, and the read-only guarantee.

Stage 1 export of the faithful subset is documented in
[vc-smt.md](vc-smt.md) (`corec vc-smt FILE.cr -o OUT.smt2`).
