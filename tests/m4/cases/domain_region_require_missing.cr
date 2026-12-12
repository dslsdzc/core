// m4: feature=domain.region-require-missing
// m4: expect=reject
// m4: code=ED01
// m4: judge=check
fn work() -> int:
    @!executionDomain(gpu)
    loop:
        break
    return 0

fn main() -> int:
    return work()
