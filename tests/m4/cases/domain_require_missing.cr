// m4: feature=execution-domain.require-missing
// m4: expect=reject
// m4: code=ED01
// m4: judge=check
@[!executionDomain(gpu)]
fn target() -> int:
    return 1

fn main() -> int:
    return target() - 1
