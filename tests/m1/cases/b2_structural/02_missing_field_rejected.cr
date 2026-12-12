// m1: feature=B2.structural/missing-field
// m1: expect=reject
// m1: judge=check
// m1: code=TS01
//
// Spec: syntax.md §5.10, §3.2, §3.8.  Point requires both x and y; the
// literal supplies only x, so the target type is not satisfied.
//
// Target: TS01 (missing field y).  The legacy build face currently reports
// P01 before expected-type propagation resolves the literal to Point.

type Point = <
    x: int
    y: int
>

fn get_x(p: Point) -> int:
    return p.x

fn main() -> int:
    return get_x(<x: 3>)
