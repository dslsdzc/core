// m1: feature=B3.generic/missing-impl
// m1: expect=reject
// m1: judge=check
// m1: code=TG02
//
// Spec: syntax.md §6.3, §6.5: `x.render()` forms an Interface constraint at
// the call site; int has no Render impl, so the constraint is unsatisfied.
//
// Target: TG02 (int does not satisfy Render), not a silent monomorphization.

interface Render:
    fn render(this) -> string

fn show(x):
    return x.render()

fn main() -> int:
    return str_len(show(42))
