// m4: feature=generate.top-level-only
// m4: expect=reject
// m4: code=CT05
// m4: judge=check
fn main() -> int:
    @comptime:
        fn inner() -> int:
            return 1
    return 0
