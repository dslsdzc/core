// m4: feature=domain.region-nested-conflict
// m4: expect=reject
// m4: code=ED02
// m4: judge=check
fn work() -> int:
    @!executionDomain(cpu)
    if true:
        @!executionDomain(gpu)
        return 0
    return 1

fn main() -> int:
    return work()
