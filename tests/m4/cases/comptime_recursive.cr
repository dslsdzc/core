// m4: feature=comptime.recursive
// m4: expect=accept
// m4: judge=run
// m4: exit=120
fn factorial(n: int) -> int:
    if n <= 1:
        return 1
    return n * factorial(n - 1)

fn main() -> int:
    return @comptime(factorial(5))
