// m4: feature=fuel.exhausted-default
// m4: expect=reject
// m4: code=CT02
// m4: judge=check
// m4: assert-stdout=fuel used
// m4: assert-stdout=of 1000000 steps
fn fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn main() -> int:
    return @comptime(fib(25))
