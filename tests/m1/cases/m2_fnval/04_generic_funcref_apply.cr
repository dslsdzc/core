// m1: feature=M2.fnval/generic-fnref-apply
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// M2 generic function values: the generic scheme is not pinned when the
// reference is taken; the use site (apply's fn(int)->int parameter) selects a
// concrete adapter, and the adapter's body instantiates the generic call.

fn identity(x):
    return x

fn apply(f: fn(int) -> int, x: int) -> int:
    return f(x)

fn main() -> int:
    return apply(fn.identity, 7) - 7
