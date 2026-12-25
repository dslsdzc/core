// m1: feature=M2.conc/flow-yield
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Flow coroutine yields two stage values and returns a final value.

import sched
import chan

flow gen(x: int) -> int:
    yield x + 1
    yield x + 2
    return x + 3

fn main() -> int:
    sched_init()
    out := alloc(16 * 8)
    n := conc_flow_run(fn.gen, 10, out)
    if n != 2:
        return n
    if cell_load(out, 0) != 11:
        return 2
    if cell_load(out, 8) != 12:
        return 3
    return 0
