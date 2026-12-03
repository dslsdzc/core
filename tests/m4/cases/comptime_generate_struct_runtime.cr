// m4: feature=generate.struct-runtime
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@comptime:
    type Point = <
        x: int
        y: int
    >
    fn mk(a: int, b: int) -> Point:
        return Point { x = a, y = b }

fn main() -> int:
    p := mk(40, 2)
    return p.x + p.y
