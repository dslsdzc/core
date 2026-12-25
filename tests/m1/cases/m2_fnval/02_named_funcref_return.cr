// m1: feature=M2.fnval/named-fnref-return
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// M2 function values: a non-capturing named reference returned from a function
// and called indirectly by the caller.

fn square(x: int) -> int:
    return x * x

fn make():
    return fn.square

fn main() -> int:
    f := make()
    return f(10) - 100
