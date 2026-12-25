// m4: feature=reflect.tagged-states
// m4: expect=accept
// m4: judge=run
// m4: exit=4
type Point = <
    x: int
    y: int
>

fn main() -> int:
    a := @comptime(@graphInfo(Point).state)
    b := @comptime(@existenceInfo(Point).recipe.state)
    c := @comptime(@annotationsOf(Point).state)
    d := @comptime(@obligationsOf(Point).state)
    return a + b + c + d
