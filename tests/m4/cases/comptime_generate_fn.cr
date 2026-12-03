// m4: feature=generate.function
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@comptime:
    fn add2(x):
        return x + 2

fn main() -> int:
    return add2(40)
