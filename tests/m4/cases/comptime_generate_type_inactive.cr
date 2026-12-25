// m4: feature=generate.type-inactive-hidden
// m4: expect=reject
// m4: code=N01
// m4: judge=check
@comptime:
    if false:
        type Ghost = <
            a: int
        >

@comptime:
    inspect(@typeInfo(Ghost))

fn main() -> int:
    return 0
