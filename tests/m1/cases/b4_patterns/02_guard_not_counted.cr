// m1: feature=B4.pattern/guard-coverage
// m1: expect=reject
// m1: judge=check
// m1: code=TM03
//
// Spec: syntax.md §10.11, §10.13 and S3: a guard only contributes coverage
// when the compiler can statically prove the condition; a `flag` parameter
// cannot prove the true branch, so `true` remains uncovered.
//
// Target: TM03 non-exhaustive match (no implicit else for guards).

fn classify(b: bool, flag: bool) -> int:
    return match b:
        | true if flag => 0
        | false => 1

fn main() -> int:
    return classify(true, true) + classify(false, false) - 1
