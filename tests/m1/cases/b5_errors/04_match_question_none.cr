// m1: feature=B5.control/match-question-none
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.14.  `match?` leaves the domain open: no arm matches
// `none`, so the result is `none`.  The outer match takes the none arm and
// returns 0.
//
// Target: unmatched `match?` yields none, not Some(match) or an unwrapped
// value.  Current implementation is expected to be red here.

fn main() -> int:
    v : int? = none
    r := match? v:
        | x => x
    return match r:
        | none => 0
        | y => 1
