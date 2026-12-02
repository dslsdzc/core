// m4: feature=depth.within-derived
// m4: expect=accept
// m4: judge=run
// m4: exit=0
fn down(n: int) -> int:
    if n <= 0:
        return 0
    return down(n - 1)

fn main() -> int:
    return @comptime(down(900))
