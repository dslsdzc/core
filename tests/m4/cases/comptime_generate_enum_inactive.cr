// m4: feature=generate.enum-inactive-hidden
// m4: expect=reject
// m4: code=N01
// m4: judge=check
@comptime:
    if false:
        enum Hidden:
            A, B

fn main() -> int:
    x := A()
    return 0
