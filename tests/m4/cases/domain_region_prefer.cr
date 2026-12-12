// m4: feature=domain.region-prefer
// m4: expect=accept
// m4: judge=check
fn work() -> int:
    @executionDomain(gpu)
    loop:
        break
    return 0

fn main() -> int:
    return work()
