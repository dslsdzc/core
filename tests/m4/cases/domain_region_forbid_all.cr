// m4: feature=domain.region-forbid-all
// m4: expect=reject
// m4: code=ED03
// m4: judge=check
fn work() -> int:
    @!-executionDomain(cpu)
    loop:
        break
    return 0

fn main() -> int:
    return work()
