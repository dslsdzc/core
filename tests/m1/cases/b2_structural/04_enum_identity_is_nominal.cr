// m1: feature=B2.structural/enum-nominal
// m1: expect=reject
// m1: judge=check
// m1: code=TA02
//
// Spec: syntax.md §5.10, §7.1, §12.6: Enum declarations preserve declaration
// and variant identity; structural compatibility does not merge them.
//
// Target: `x : A = B::B0` is a type mismatch (TA02), not a structural match.

enum A:
    | A0

enum B:
    | B0

fn main() -> int:
    x : A = B::B0
    return 0
