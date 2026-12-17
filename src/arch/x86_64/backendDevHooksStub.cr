// === backendDevHooksStub.cr ===
// Production build of the backend dev-hook interface. The real hooks live in
// backendDevHooks.cr and are linked only into corearch-test; here the interface
// is a constant false so no injection path is reachable.

fn backendDevHooksEnabled() -> bool:
    return false

fn backendDevRunInjections(backend: &mut X86Backend, home: bool, reg: bool, gap: bool) -> int:
    return 0

fn backendDevCoexistOob(state: &CorearchProgram) -> int:
    return 0
