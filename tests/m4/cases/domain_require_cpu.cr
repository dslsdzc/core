// m4: feature=execution-domain.require-registered
// m4: expect=accept
// m4: judge=check
@[!executionDomain(cpu)]
fn target() -> int:
    return 1

fn main() -> int:
    return target() - 1
