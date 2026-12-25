// m1: feature=M2.fnval/dyncall-candidates
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// D: a let binding selects a function value through if/else; the candidate set
// is {square, cube}. Calls still go through the dynamic-call ABI.

fn square(x: int) -> int:
    return x * x

fn cube(x: int) -> int:
    return x * x * x

fn main() -> int:
    mode := 0
    f := if mode == 0: fn.square else: fn.cube
    return f(10) - 100
