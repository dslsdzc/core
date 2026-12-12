// m4: feature=domain.region-require-ok
// m4: expect=accept
// m4: judge=check
fn work() -> int:
    @!executionDomain(cpu)
    loop:
        break
    return 0

fn main() -> int:
    return work()
