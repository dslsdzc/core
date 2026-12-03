// m4: feature=fuel.unbounded-opt-in
// m4: expect=accept
// m4: judge=run
// m4: exit=109
// m4: case-args=--comptime-fuel
// m4: case-args=unbounded
fn fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn main() -> int:
    return @comptime(fib(20))
