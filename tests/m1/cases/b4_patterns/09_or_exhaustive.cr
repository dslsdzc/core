// m1: feature=B4.pattern/or-exhaustive
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.12, §10.13: an OR pattern matches either alternative;
// `true | false` covers the complete bool domain in one arm.
//
// Target: accepted without a separate true arm or wildcard.

fn main() -> int:
    b := false
    return match b:
        | true | false => 0
