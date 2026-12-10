// === arch/x86_64/frontend_abi.cr ===
// Architecture-axis frontend ABI builtins.
//
// SYSTEM / RAW RUNTIME ABI BOUNDARY — NOT ORDINARY LANGUAGE API.
// The fixed-width raw memory and string-header view builtins below are part of
// the SYSTEM runtime ABI, not the public language surface. They remain registered
// because the stdlib scheduler/arena and the compiler runtime still use them.
// Programs that call them must be declared SYSTEM at the header level. The
// fixed-width raw aliases w64/r64 are retired; use the cell accessors instead.
// Replacing these with a public `Bytes` layer is a separate, stdlib-wide task.
//
// Fixed-width raw memory and string-header view names are x86-64 facts. The
// semantic checker does not own them; it consumes the target composition table
// through prelude_builtin_*.


fn x86_frontend_builtin_register():
    // The raw-width and raw-memory builtins are deleted from the compiler
    // surface. Definitions go first so every caller is forced into the open.
    return
