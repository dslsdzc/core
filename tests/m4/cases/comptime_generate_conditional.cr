// m4: feature=generate.conditional
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@comptime:
    if true:
        fn chosen(x: int) -> int:
            return x * 2

fn main() -> int:
    return chosen(21)
