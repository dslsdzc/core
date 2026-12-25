// m4: feature=comptime.block-bindings
// m4: expect=accept
// m4: judge=run
// m4: exit=1
fn classify(n: int) -> int:
    x := n * 2
    if x > 10:
        return 1
    return 0

fn main() -> int:
    return @comptime(classify(7))
