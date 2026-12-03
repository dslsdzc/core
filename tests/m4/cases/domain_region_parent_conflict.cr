// m4: feature=domain.region-parent-conflict
// m4: expect=reject
// m4: code=ED02
// m4: judge=check
@[!executionDomain(cpu)]
fn work() -> int:
    @!executionDomain(gpu)
    loop:
        break
    return 0

fn main() -> int:
    return work()
