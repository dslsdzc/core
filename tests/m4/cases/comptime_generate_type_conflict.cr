// m4: feature=generate.type-name-conflict
// m4: expect=reject
// m4: code=CT05
// m4: judge=check
type Point = <
    a: int
>

@comptime:
    type Point = <
        b: int
    >

fn main() -> int:
    return 0
