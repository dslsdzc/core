// m4: feature=execution-domain.forbid-only-domain
// m4: expect=reject
// m4: code=ED03
// m4: judge=check
@[!-executionDomain(cpu)]
fn target() -> int:
    return 1

fn main() -> int:
    return target() - 1
