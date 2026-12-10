// === runtime/corec_sched_stub.cr ===
// corec is a single-threaded host tool. rt.s still carries the worker entry
// used by programs with a scheduler, so the symbol must exist at link time; a
// corec process never starts a worker and never calls this function.
fn sched_worker_run(m_idx: int):
    return
