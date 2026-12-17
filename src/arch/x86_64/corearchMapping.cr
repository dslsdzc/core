// === corearchMapping.cr ===
// Typed x86-64 mapping for the v13 corearch backend.
//
// This is the target-owned layout view over `CorearchProgram`. The front-end
// mapping remains in src/compiler/mapping.cr; the backend gets a pure value API
// and never reads process-wide type tables.

X86_MP_WORD_BYTES : int = 8
X86_MP_SLICE_BYTES : int = 16

fn corearchMpSize(state: &CorearchProgram, ti: int) -> int:
    if ti == TI_DEX_S:
        return X86_MP_WORD_BYTES
    if ti == TI_CHAR:
        return 4
    row := match corearchTypeRowAt(state, ti):
        | none => return X86_MP_WORD_BYTES
        | found => found
    if row.kind == TYP_BASE:
        if row.data == TY_INT || row.data == TY_DEX:
            return X86_MP_WORD_BYTES
        if row.data == TY_BOOL:
            return 1
        if row.data == TY_STRING:
            return X86_MP_WORD_BYTES
        if row.data == TY_UNIT:
            return 0
        if row.data == TY_CHAR:
            return 4
        return X86_MP_WORD_BYTES
    if row.kind == TYP_ARRAY:
        return corearchMpExtent(state, row.extra, row.data)
    if row.kind == TYP_PTR || row.kind == TYP_REF:
        return X86_MP_WORD_BYTES
    if row.kind == TYP_SLICE:
        return X86_MP_SLICE_BYTES
    if row.kind == TYP_NAMED:
        for entry in state.program.symbols.structs:
            if entry.name == row.data:
                return corearchMpExtent(state, sequenceCount(entry.fields), TI_INT)
        return X86_MP_WORD_BYTES
    return X86_MP_WORD_BYTES

fn corearchMpAlign(state: &CorearchProgram, ti: int) -> int:
    if ti == TI_DEX_S:
        return X86_MP_WORD_BYTES
    if ti == TI_CHAR:
        return 4
    row := match corearchTypeRowAt(state, ti):
        | none => return X86_MP_WORD_BYTES
        | found => found
    if row.kind == TYP_BASE:
        if row.data == TY_INT || row.data == TY_DEX:
            return X86_MP_WORD_BYTES
        if row.data == TY_BOOL:
            return 1
        if row.data == TY_STRING:
            return X86_MP_WORD_BYTES
        if row.data == TY_CHAR:
            return 4
        return X86_MP_WORD_BYTES
    if row.kind == TYP_ARRAY:
        return corearchMpAlign(state, row.data)
    if row.kind == TYP_PTR || row.kind == TYP_REF:
        return X86_MP_WORD_BYTES
    if row.kind == TYP_SLICE:
        return X86_MP_WORD_BYTES
    if row.kind == TYP_NAMED:
        return X86_MP_WORD_BYTES
    return X86_MP_WORD_BYTES

fn corearchMpStride(state: &CorearchProgram, ti: int) -> int:
    value := corearchMpSize(state, ti)
    if value <= 0:
        return X86_MP_WORD_BYTES
    return value

fn corearchMpExtent(state: &CorearchProgram, count: int, ti: int) -> int:
    return count * corearchMpStride(state, ti)
