// Channel surface backed by the CP-4 conc runtime.
//
// chan_make/send/recv/close keep the existing source-level signatures, but the
// storage and waiting protocol live in conc/conc_cpu: a conc channel payload
// (magic, buf, cap, len, head, esize, owner region, epoch) plus per-channel
// cooperative wait queues. send/recv block the current activation when the
// channel is full/empty; close wakes all waiters.
import conc_chan_api

@[!pub]
fn chan_make(elemsize: int, cap: int) -> string:
    return conc_chan_make(elemsize, cap)

@[!pub]
fn chan_send(ch: string, val: int):
    conc_sched_send_int(ch, val)
    return

@[!pub]
fn chan_recv(ch: string) -> int:
    return conc_sched_recv_int(ch)

@[!pub]
fn chan_close(ch: string):
    conc_sched_close(ch)
    return
