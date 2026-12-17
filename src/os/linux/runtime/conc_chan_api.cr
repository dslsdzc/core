// Channel operations supplied by the target's concurrency runtime.
//
// This is the V6-facing boundary. The channel representation and scheduler
// state are not part of the language surface; they live in the runtime blob,
// and calls to these declarations cross the backend ABI boundary.

@[!extern]
@[!pub]
fn conc_chan_make(elemsize: int, cap: int) -> string

@[!extern]
@[!pub]
fn conc_sched_send_int(ch: string, val: int) -> int

@[!extern]
@[!pub]
fn conc_sched_recv_int(ch: string) -> int

@[!extern]
@[!pub]
fn conc_sched_close(ch: string)
