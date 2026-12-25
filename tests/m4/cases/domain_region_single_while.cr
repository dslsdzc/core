// m4: feature=domain.region-single-while
// m4: expect=reject
// m4: code=ED03
// m4: judge=check
fn work() -> int:
    @!-executionDomain(cpu)
    while false: 0
    return 0

fn main() -> int:
    return work()
