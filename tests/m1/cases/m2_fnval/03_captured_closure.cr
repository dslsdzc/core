// m1: feature=M2.fnval/captured-closure
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Captured closure: `factor` is snapshotted into the environment at closure
// creation (immutable by-value capture), and the closure is called through the
// indirect-call ABI.

fn main() -> int:
    factor := 3
    f := fn(x: int): x * factor
    return f(2) - 6
