// m4: feature=comptime.folded-ir
// m4: expect=accept
// m4: judge=ir
// m4: assert-const=144
// m4: assert-no-call=square
fn square(x: int) -> int:
    return x * x

fn main() -> int:
    return @comptime(square(12))
