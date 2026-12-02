// m1: feature=B3.optional/refinement
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §5.6, §10.13: T? is T plus the `none` singleton.  The
// `none` arm removes the empty branch, so `x` is refined to int.
//
// Target: v == 5; the value arm yields 5 - 5 == 0.

fn main() -> int:
    v : int? = 5
    return match v:
        | none => 1
        | x => x - 5
