// m4: feature=fuel.override
// m4: expect=accept
// m4: judge=run
// m4: exit=17
// m4: case-args=--comptime-fuel
// m4: case-args=50000000
fn fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn main() -> int:
    return @comptime(fib(25))
