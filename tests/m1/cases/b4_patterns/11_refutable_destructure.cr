// m1: feature=B4.pattern/infallible-position
// m1: expect=reject
// m1: judge=check
// m1: code=TM09
//
// Spec: syntax.md §10.8.1: `:=` destructuring requires an infallible
// pattern.  `(0, y)` can fail when the first component is not 0, so it is
// not a legal unconditional binding (`p` is (1, 2)).
//
// Target: TM09 (refutable/complex pattern not allowed in this position).

fn main() -> int:
    p := (1, 2)
    (0, y) := p
    return y
