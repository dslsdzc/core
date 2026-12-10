// === targets/x86_64/linux/elf/target_abi.cr ===
// Combination-root frontend ABI composition for x86_64/linux/elf.
//
// The root owns no target facts. It composes the architecture, OS, and runtime
// axes; the container axis (ELF) is provided by src/format/elf and is not part
// of this frontend ABI table.

fn targetBuiltinRegister():
    x86_frontend_builtin_register()
    linuxFrontendBuiltinRegister()
    runtime_frontend_builtin_register()

fn targetBuiltinReturnTi(name_ni: int) -> int?:
    return linuxFrontendBuiltinReturnTi(name_ni)
