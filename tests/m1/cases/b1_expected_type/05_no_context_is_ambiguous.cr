// m1: feature=B1.expected-type/no-context
// m1: expect=reject
// m1: judge=check
// m1: code=TG03
//
// Spec: syntax.md §5.3 (annotation resolves ambiguity), §5.10, §5.14.  With
// no expected type, `<val: "world">` matches both Box and SBox; the compiler
// must diagnose ambiguity instead of choosing the first declared record.
//
// Target: the build/check semantic face rejects with TG03. `check --v6` is a
// syntax-only acceptance gate and does not perform relation resolution, so it
// must keep accepting this syntactically valid unit.

type Box = <
    val: int
>

type SBox = <
    val: string
>

fn main() -> int:
    x := <val: "world">
    return 0
