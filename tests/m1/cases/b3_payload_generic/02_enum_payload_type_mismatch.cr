// m1: feature=B3.enum/payload-type
// m1: expect=reject
// m1: judge=check
// m1: code=TM07
//
// Spec: syntax.md §7.2, §7.3.  Text carries string; constructing
// `Text(42)` is a payload type mismatch.
//
// Target: TM07 (argument 1: expected string, got int).

enum Msg:
    | Text(string)

fn main() -> int:
    m := Msg::Text(42)
    return 0
