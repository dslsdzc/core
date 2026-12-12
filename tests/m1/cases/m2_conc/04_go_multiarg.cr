// m1: feature=M2.conc/go-multiarg
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Multi-argument go: arguments are packed into one array and a hidden thunk
// unpacks them before calling the target; the spawn ABI itself stays unary.

import sched

fn add(a: int, b: int) -> int:
    return a + b

fn main() -> int:
    sched_init()
    ch := go add(20, 1)
    return chan_recv(ch) - 21
