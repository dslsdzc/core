// m1: feature=B4.pattern/range
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.4, §10.13: `a..=b` is a closed range pattern; ranges
// are checked in arm order and `_` covers the remaining integers.
//
// Target: n == 15 takes the 10..=19 arm and returns 0.

fn main() -> int:
    n := 15
    return match n:
        | 0..=9 => 1
        | 10..=19 => 0
        | _ => 2
