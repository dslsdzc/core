// Low-level runtime globals — used by rt.s (assembly) and ELF backend.

g_rt_argc : int, mut
g_rt_argv_ptr : string, mut

// Bump allocator globals — must be Core globals so the ELF backend's
// rip_patch mechanism resolves their BSS addresses correctly.
g_heap_ptr : string, mut
g_heap_end : string, mut

// Hotpatch runtime state
g_hp_config  : string, mut
// In-flight counters, one per hotpatchable function version. The counters are
// integers, so they live in an integer sequence: a slot is an element, not a
// word at a hand-computed byte offset.
g_hp_inflight : [int], mut = []
