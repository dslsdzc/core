// m1: feature=M2.conc/go-single
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// go spawns one activation and returns a result channel; the caller receives it.

import sched

fn square(n: int) -> int:
    return n * n

fn main() -> int:
    sched_init()
    ch := go square(21)
    return chan_recv(ch) - 441
