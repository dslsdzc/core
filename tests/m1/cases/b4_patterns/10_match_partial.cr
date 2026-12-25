// m1: feature=B4.pattern/match-question
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.14: `match?` leaves the match domain open and yields
// T? (none on no match).  v == 5 produces some(5), then the outer match
// removes none and returns 5 - 5 == 0.
//
// Target: accepted; branch result type is int, overall type int?.

fn main() -> int:
    v : int? = 5
    r := match? v:
        | none => -1
        | x => x
    return match r:
        | none => 2
        | y => y - 5
