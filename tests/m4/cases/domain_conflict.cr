// m4: feature=execution-domain.require-forbid-conflict
// m4: expect=reject
// m4: code=ED02
// m4: judge=check
// m4: case-env=CORE_EXECUTION_DOMAINS=gpu,fpgaA
@[!executionDomain(gpu), !-executionDomain(gpu)]
fn target() -> int:
    return 1

fn main() -> int:
    return target() - 1
