// m1: feature=M2.conc/await-channel-unknown
// m1: expect=reject
// m1: judge=check
// m1: code=TF07
//
// `await` of a spawned channel variable has no value semantics yet; it must be
// an explicit UNKNOWN diagnostic instead of forwarding the channel handle.

import sched

fn square(n: int) -> int:
    return n * n

fn main() -> int:
    ch := go square(21)
    x := await ch
    return x
