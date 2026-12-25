// m4: feature=domain.region-single-if
// m4: expect=reject
// m4: code=ED01
// m4: judge=check
fn work() -> int:
    @!executionDomain(gpu)
    if true: 0
    return 1

fn main() -> int:
    return work()
