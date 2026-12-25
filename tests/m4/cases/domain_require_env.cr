// m4: feature=execution-domain.require-env
// m4: expect=accept
// m4: judge=check
// m4: case-env=CORE_EXECUTION_DOMAINS=gpu,fpgaA
@[!executionDomain(fpgaA)]
fn target() -> int:
    return 1

fn main() -> int:
    return target() - 1
