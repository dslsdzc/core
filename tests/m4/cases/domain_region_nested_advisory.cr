// m4: feature=domain.region-nested-advisory
// m4: expect=accept
// m4: judge=check
fn work() -> int:
    @executionDomain(gpu)
    if true:
        @!executionDomain(cpu)
        0
    return 0

fn main() -> int:
    return work()
