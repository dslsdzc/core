// m1: feature=B2.structural/extra-field-alias
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §5.10 and T0 §C.4 #4: named relations are compatible by
// field name/type; a source relation may carry fields the target does not
// require, and an alias does not create a nominal identity.
//
// Target: Vec2 is accepted where PointX is required (extra `y`), and
// PointAlias is interchangeable with PointX because both name `<x: int>`.

type Vec2 = <
    x: int
    y: int
>

type PointX = <
    x: int
>

type PointAlias = <
    x: int
>

fn get_x(p: PointX) -> int:
    return p.x

fn main() -> int:
    p : Vec2 = <x: 3, y: 4>
    q : PointAlias = <x: 9>
    if get_x(p) != 3:
        return 1
    if get_x(q) != 9:
        return 2
    return 0
