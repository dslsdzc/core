// m1: feature=B5.control/match-question-some
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.14.  Positive control for the none case: v is some(5),
// the binding arm matches, and the result is some(5).  The outer match
// removes none and yields 5 - 5 == 0.
//
// Target: a matched `match?` keeps the T? result shape.

fn main() -> int:
    v : int? = 5
    r := match? v:
        | x => x
    return match r:
        | none => 1
        | y => y - 5
