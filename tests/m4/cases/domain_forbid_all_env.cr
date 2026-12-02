// m4: feature=execution-domain.forbid-all-registered
// m4: expect=reject
// m4: code=ED03
// m4: judge=check
// m4: case-env=CORE_EXECUTION_DOMAINS=gpu
@[!-executionDomain(cpu), !-executionDomain(gpu)]
fn target() -> int:
    return 1

fn main() -> int:
    return target() - 1
