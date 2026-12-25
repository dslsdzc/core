// m1: feature=B3.enum/payload-binding
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §7.2, §7.3, §10.9: a variant payload may be a named
// relation alias; the payload binds in the Match arm with its declared type.
//
// Target: p is XY inside the Pair arm; p.x + p.y == 3.

type XY = <
    x: int
    y: int
>

enum Msg:
    | Pair(XY)
    | Other

fn main() -> int:
    m := Pair(<x: 1, y: 2>)
    return match m:
        | Pair(p):
            return p.x + p.y - 3
        | Other:
            return 4
