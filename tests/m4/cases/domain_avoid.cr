// m4: feature=execution-domain.avoid
// m4: expect=accept
// m4: judge=check
@[-executionDomain(gpu)]
fn target() -> int:
    return 1

fn main() -> int:
    return target() - 1
