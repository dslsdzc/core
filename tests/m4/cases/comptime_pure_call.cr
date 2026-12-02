// m4: feature=comptime.pure-call
// m4: expect=accept
// m4: judge=run
// m4: exit=144
fn square(x: int) -> int:
    return x * x

fn main() -> int:
    return @comptime(square(12))
