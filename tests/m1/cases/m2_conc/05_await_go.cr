// m1: feature=M2.conc/await-go
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Direct `await go f(args)`: spawn, then receive the result value.

import sched

fn square(n: int) -> int:
    return n * n

fn main() -> int:
    return (await go square(21)) - 441
