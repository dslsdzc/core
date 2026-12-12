// m1: feature=B4.pattern/tuple-exhaustive
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.13, S3: finite tuple coverage is recursive; the two
// boolean states in position 0 cover the domain and `_` covers position 1.
//
// Target: accepted without a top-level wildcard.

fn main() -> int:
    p := (true, 3)
    return match p:
        | (true, _) => 0
        | (false, _) => 1
