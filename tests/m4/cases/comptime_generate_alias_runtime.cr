// m4: feature=generate.alias-runtime
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@comptime:
    type MyInt = int
    fn bump(x: MyInt) -> int:
        return x + 1

fn main() -> int:
    return bump(41)
