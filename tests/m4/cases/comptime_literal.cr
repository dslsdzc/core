// m4: feature=comptime.literal
// m4: expect=accept
// m4: judge=run
// m4: exit=14
fn main() -> int:
    x := @comptime(2 + 3 * 4)
    return x
