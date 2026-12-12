// m4: feature=comptime.bool-literal
// m4: expect=accept
// m4: judge=run
// m4: exit=7
fn main() -> int:
    b := @comptime(3 < 4)
    if b:
        return 7
    return 0
