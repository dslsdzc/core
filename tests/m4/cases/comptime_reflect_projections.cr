// m4: feature=reflect.projections
// m4: expect=accept
// m4: judge=run
// m4: exit=13
type Point = <
    x: int
    y: int
>

fn main() -> int:
    a := @comptime(@typeInfo(Point).field_count)
    b := @comptime(@fields(Point).count)
    c := @comptime(@field(Point, "y").offset)
    has_x := @comptime(@hasField(Point, "x").value)
    e := @comptime(@typeInfo(int).kind)
    f := @comptime(@decls(Point).count)
    if has_x:
        return a + b + c + e + f
    return 0
