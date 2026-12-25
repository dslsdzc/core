// m4: feature=comptime.nested-and-global-init
// m4: expect=accept
// m4: judge=run
// m4: exit=13
fn double(n: int) -> int:
    return n * 2

g_value : int = @comptime(double(4))

fn main() -> int:
    a := @comptime(@comptime(2 + 3))
    return a + g_value
