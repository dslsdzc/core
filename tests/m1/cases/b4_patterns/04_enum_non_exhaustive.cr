// m1: feature=B4.pattern/enum-non-exhaustive
// m1: expect=reject
// m1: judge=check
// m1: code=TM03
//
// Spec: syntax.md §10.13: a normal Match must cover every declared variant.
// Blue is omitted.
//
// Target: TM03 naming Blue as the missing variant.

enum Color:
    | Red
    | Green
    | Blue

fn main() -> int:
    c := Green
    return match c:
        | Red => 1
        | Green => 0
