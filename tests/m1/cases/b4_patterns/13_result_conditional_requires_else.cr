// m1: feature=B4.control/result-conditional-else
// m1: expect=reject
// m1: judge=check
// m1: code=TC03
//
// Spec: syntax.md §10.1 and decision S5: a result-form conditional must have
// an else branch; `:= if cond: value` cannot yield a value on the false path.
//
// Target: TC03 (If without else cannot return value).

fn main() -> int:
    x := if true: 1
    return x - 1
