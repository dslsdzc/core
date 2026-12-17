// === int_rep.cr ===
// Tagged mathematical-int helpers for the x86-64 backend.
//
// The backend's public int slot is a tagged value:
//   low bit 0: mathematical value times two (immediate)
//   low bit 1: pointer to a BigInt object plus one
//
// Only user programs run in this mode.  corearch itself, and the BigInt runtime
// blob generated from src/os/linux/runtime/bigint.cr, use raw machine integers.
// This file owns the encoding helpers and the cold-path jump/call emitters; the
// arithmetic policy lives in instr.cr next to the old 64-bit path.

BI_TAG_IMM_MAX : int = 4611686018427387903   // 2^62 - 1
BI_TAG_IMM_MIN : int = -4611686018427387904  // -2^62

// --big-int state lives in X86Backend so both entry points set it once.

fn e2BigCallName(backend: &mut X86Backend, buf: string, p: int, nameIdx: int) -> int:
    // E8 rel32 placeholder; resolved by the existing call-patch table in elf.cr.
    backend.callPatches = x86PatchAdd(backend.callPatches, p, nameIdx)
    byteStore(buf, p, 232)
    e2Imm32(buf, p + 1, 0)
    return 5

fn e2BigSubRsp(buf: string, p: int, n: int) -> int:
    byteStore(buf, p, 72)
    byteStore(buf, p + 1, 131)
    byteStore(buf, p + 2, 236)
    byteStore(buf, p + 3, n)
    return 4

fn e2BigAddRsp(buf: string, p: int, n: int) -> int:
    byteStore(buf, p, 72)
    byteStore(buf, p + 1, 131)
    byteStore(buf, p + 2, 196)
    byteStore(buf, p + 3, n)
    return 4

fn e2BigStoreRsp(buf: string, p: int, off: int, reg: int) -> int:
    // mov [rsp+off], reg — REX.WR, 0x89, ModRM(1,reg,4), SIB(0,4,4), disp8
    cp: mut = p
    cp = cp + emitRex(buf, cp, 1, reg / 8, 0, 0)
    byteStore(buf, cp, 137)
    cp = cp + 1
    cp = cp + emitModrm(buf, cp, 1, reg % 8, 4)
    byteStore(buf, cp, 36)
    cp = cp + 1
    byteStore(buf, cp, off)
    cp = cp + 1
    return cp - p

fn e2BigLoadRsp(backend: &mut X86Backend, buf: string, p: int, off: int, reg: int) -> int:
    // mov reg, [rsp+off] — REX.WR, 0x8B, ModRM(1,reg,4), SIB(0,4,4), disp8
    cp: mut = p
    cp = cp + emitRex(buf, cp, 1, reg / 8, 0, 0)
    byteStore(buf, cp, 139)
    cp = cp + 1
    cp = cp + emitModrm(buf, cp, 1, reg % 8, 4)
    byteStore(buf, cp, 36)
    cp = cp + 1
    byteStore(buf, cp, off)
    cp = cp + 1
    return cp - p

fn e2BigConvertStack(backend: &mut X86Backend, buf: string, p: int, off: int) -> int:
    cp: mut = 0
    cp = cp + e2BigLoadRsp(backend, buf, p + cp, off, 7)
    cp = cp + e2BigCallName(backend, buf, p + cp, backendStringIntern(backend, "bi_to_word_checked"))
    cp = cp + e2BigStoreRsp(buf, p + cp, off, 0)
    return cp

fn e2BigBoxRax(backend: &mut X86Backend, buf: string, p: int, unsigned: int) -> int:
    cp: mut = 0
    cp = cp + e2Mov(buf, p + cp, 7, 0)
    if unsigned != 0:
        cp = cp + e2BigCallName(backend, buf, p + cp, backendStringIntern(backend, "bi_from_uword"))
    else:
        cp = cp + e2BigCallName(backend, buf, p + cp, backendStringIntern(backend, "bi_from_word"))
    return cp

