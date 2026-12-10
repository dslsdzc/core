// === sizes.cr ===
// Single source for x86-64 instruction byte sizes.
//
// instr_size uses these helpers for Phase 2 layout, and frameOverhead uses
// them for prologue and epilogue accounting. emit_instr must return the same
// sizes through the e2_* helpers.
//
// Do not hardcode byte counts in elf.cr, instr.cr, resolve.cr, frame.cr, or
// src/targets/x86_64/linux/elf/entry.cr. sz_start_body and sz_start_argv_save must stay in sync
// with the _start body in entry.cr.

// ── Basic encoding sizes (one per e2_* helper in instr.cr) ──
fn szLr() -> int:
    return 7
fn szCall() -> int:
    return 5
fn szSyscall() -> int:
    return 2

// ── Prologue / epilogue sizes ──
fn szPushRbp() -> int:
    return 1
fn szMovRbpRsp() -> int:
    return 3
fn szSubRsp(ss: int) -> int:
    if ss <= 0:
        return 0
    if ss > 127:
        return 7
    return 4
fn szAddRsp(ss: int) -> int:
    return szSubRsp(ss)
fn szPopRbp() -> int:
    return 1
fn szRet() -> int:
    return 1
// Callee-saved save and restore with opt >= 1: push rbx (1) plus r12-r15 (4*2)
// is 9; pop in reverse order is also 9. frameOverhead accounting and
// framePrologue/frameEpilogue emission use these values.
fn szCalleeSavedPush() -> int:
    return 9
fn szCalleeSavedPop() -> int:
    return 9

// Each register param save uses func-relative offsets (always disp8)
fn szSaveParam() -> int:
    return 4
// Stack params need one load from the caller frame and one local store.
fn szSaveStackParam() -> int:
    return 8
// movsd [rbp+disp], xmm: four opcode/addressing bytes plus the displacement;
// the estimate uses the 32-bit form.
fn szSaveXmmParam() -> int:
    return 8

// ── _start size (simple case, no argc/argv globals) ──
fn szStartBody() -> int:
    return 4 + 5 + szCall() + 2 + 5 + szSyscall()
fn szStartArgvSave() -> int:
    return szLr() + 3

// ── per-opcode instruction size estimates (used by Phase 2 layout) ──
