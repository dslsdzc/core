// m1: feature=B2.structural/field-type
// m1: expect=reject
// m1: judge=check
// m1: code=TS03
//
// Spec: syntax.md §5.10: member types must be compatible.  `x` is declared
// int, the literal supplies a string.
//
// Target: TS03 (field x: expected int, got string).

type PointX = <
    x: int
>

fn get_x(p: PointX) -> int:
    return p.x

fn main() -> int:
    return get_x(<x: "three">)
