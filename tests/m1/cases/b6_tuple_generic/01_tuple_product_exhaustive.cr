// m1: feature=B6.tuple/product-exhaustive
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.13 and S3: a tuple of finite domains is covered by the
// Cartesian product of its members.  All four (bool, bool) combinations are
// listed, so no wildcard is needed.  p is (true, false), arm 2 returns 0.
//
// Target: product coverage is accepted as exhaustive.

fn main() -> int:
    p := (true, false)
    return match p:
        | (true, true) => 1
        | (true, false) => 0
        | (false, true) => 2
        | (false, false) => 3
