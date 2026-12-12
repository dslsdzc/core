// m4: feature=generate.impl-inactive-hidden
// m4: expect=reject
// m4: code=TF01
// m4: judge=check
@comptime:
    type Point = <
        x: int
        y: int
    >
    if false:
        impl Point:
            fn sum(this) -> int:
                return this.x + this.y

fn main() -> int:
    p := <x: 40, y: 2>
    return p.sum()
