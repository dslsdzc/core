// m1: feature=B6.tuple/product-non-exhaustive
// m1: expect=reject
// m1: judge=check
// m1: code=TM03
//
// Spec: syntax.md §10.13 and S3.  The (false, false) combination is omitted;
// the match is not exhaustive even though the current value is (true, false).
//
// Target: TM03 names the uncovered product member.  The current checker
// accepts this file (reject-missing) and is expected to be red.

fn main() -> int:
    p := (true, false)
    return match p:
        | (true, true) => 0
        | (true, false) => 1
        | (false, true) => 2
