// m1: feature=B4.pattern/optional-exhaustive
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.13: Optional is covered by `none` plus a binding that
// covers the value branch.  v is none, so the first arm yields 0.
//
// Target: accepted without `_`.

fn main() -> int:
    v : int? = none
    return match v:
        | none => 0
        | x => x
