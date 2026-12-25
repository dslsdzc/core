// m1: feature=B4.pattern/bool-exhaustive
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.13 and S3: the bool domain is exactly {true, false};
// listing both literal patterns is exhaustive.
//
// Target: accepted without a wildcard; b == true takes the first arm.

fn main() -> int:
    b := true
    return match b:
        | true => 0
        | false => 1
