// m1: feature=B4.pattern/enum-exhaustive
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.13: an Enum domain is its full declared variant set;
// all three variants are listed.
//
// Target: accepted; Green takes the second arm.

enum Color:
    | Red
    | Green
    | Blue

fn main() -> int:
    c := Green
    return match c:
        | Red => 1
        | Green => 0
        | Blue => 2
