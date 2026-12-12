// m4: feature=fuel.within-default
// m4: expect=accept
// m4: judge=run
// m4: exit=55
fn fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn main() -> int:
    return @comptime(fib(10))
