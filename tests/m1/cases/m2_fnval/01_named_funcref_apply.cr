// m1: feature=M2.fnval/named-fnref-apply
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// M2 function values: a non-capturing named reference passed as a function
// value, called indirectly through the hidden-environment adapter ABI.

fn square(x: int) -> int:
    return x * x

fn apply(f: fn(int) -> int, x: int) -> int:
    return f(x)

fn main() -> int:
    return apply(fn.square, 10) - 100
