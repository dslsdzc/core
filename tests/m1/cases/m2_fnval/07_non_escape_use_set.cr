// m1: feature=M2.fnval/non-escape-useset
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// C phase 1: the function-value parameter is only used as a direct call. The
// use-set marks it NONESC (environment kept in the function arena; no stack
// allocation yet).

fn square(x: int) -> int:
    return x * x

fn hof(f: fn(int) -> int) -> int:
    return f(10)

fn main() -> int:
    return hof(fn.square) - 100
