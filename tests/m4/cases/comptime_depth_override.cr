// m4: feature=depth.override
// m4: expect=accept
// m4: judge=run
// m4: exit=0
// m4: case-args=--comptime-max-depth
// m4: case-args=2000
fn down(n: int) -> int:
    if n <= 0:
        return 0
    return down(n - 1)

fn main() -> int:
    return @comptime(down(1500))
