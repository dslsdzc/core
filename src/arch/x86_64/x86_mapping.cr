// === x86_mapping.cr ===
// Classic x86-64 mapping for value extents and slot strides.
// This file is target-owned. The backend consumes the target-neutral mp_*
// wrappers at the bottom of this file; the front-end MappingPlan lives in the
// corec-only src/compiler/mapping.cr. A non-classic target replaces this
// implementation without changing the IR passes.

X86_MP_WORD_BYTES : int = 8
X86_MP_SLICE_BYTES : int = 16

// Value size in bytes.
fn x86MpSize(ti: int) -> int:
    if ti == TI_DEX_S:
        return X86_MP_WORD_BYTES
    // TI_DEX_S uses an 8-byte slot and is not in the type table. Row 8 is a
    // placeholder; user types start at 9.
    if ti == TI_CHAR:
        return 4
    // not in type table
    if ti < 0 || ti >= g_type_count:
        return X86_MP_WORD_BYTES
    k := get_type_kind(ti)
    if k == TYP_BASE:
        d := get_type_data(ti)
        if d == TY_INT:
            return X86_MP_WORD_BYTES
        if d == TY_DEX:
            return X86_MP_WORD_BYTES
        if d == TY_BOOL:
            return 1
        if d == TY_STRING:
            return X86_MP_WORD_BYTES
        if d == TY_UNIT:
            return 0
        if d == TY_CHAR:
            return 4
        return X86_MP_WORD_BYTES
    if k == TYP_ARRAY:
        elem := get_type_data(ti)
        cnt := get_type_extra(ti)
        return x86MpSize(elem) * cnt
    if k == TYP_PTR || k == TYP_REF:
        return X86_MP_WORD_BYTES
    if k == TYP_SLICE:
        return X86_MP_SLICE_BYTES
    if k == TYP_NAMED:
        nameNi := get_type_data(ti)
        for si in 0..g_struct_count:
            if si_name(si) == nameNi:
                return x86MpExtent(si_field_count(si), TI_INT)
        return X86_MP_WORD_BYTES
    return X86_MP_WORD_BYTES

// Value alignment in bytes.
fn x86MpAlign(ti: int) -> int:
    if ti == TI_DEX_S:
        return X86_MP_WORD_BYTES
    // TI_DEX_S has 8-byte alignment and is not in the type table. Row 8 is a
    // placeholder.
    if ti == TI_CHAR:
        return 4
    if ti < 0 || ti >= g_type_count:
        return X86_MP_WORD_BYTES
    k := get_type_kind(ti)
    if k == TYP_BASE:
        d := get_type_data(ti)
        if d == TY_INT:
            return X86_MP_WORD_BYTES
        if d == TY_DEX:
            return X86_MP_WORD_BYTES
        if d == TY_BOOL:
            return 1
        if d == TY_STRING:
            return X86_MP_WORD_BYTES
        if d == TY_CHAR:
            return 4
        return X86_MP_WORD_BYTES
    if k == TYP_ARRAY:
        return x86MpAlign(get_type_data(ti))
    if k == TYP_PTR || k == TYP_REF:
        return X86_MP_WORD_BYTES
    if k == TYP_SLICE:
        return X86_MP_WORD_BYTES
    if k == TYP_NAMED:
        return X86_MP_WORD_BYTES
    return X86_MP_WORD_BYTES

// Slot stride for an array element or an indexed pointer. Scalar values use
// their semantic size; an empty value still occupies one machine word.
fn x86MpStride(ti: int) -> int:
    sz := x86MpSize(ti)
    if sz <= 0:
        return X86_MP_WORD_BYTES
    return sz

// Size of a block containing count slots.
fn x86MpExtent(count: int, ti: int) -> int:
    return count * x86MpStride(ti)

// Backend-facing target-neutral interface. The backend never names the x86
// implementation directly; mapping plan construction stays in the corec-only
// src/compiler/mapping.cr and does not pull these wrappers into the frontend.
fn mp_size(ti: int) -> int:
    return x86MpSize(ti)

fn mp_align(ti: int) -> int:
    return x86MpAlign(ti)

fn mp_stride(ti: int) -> int:
    return x86MpStride(ti)

fn mp_extent(count: int, ti: int) -> int:
    return x86MpExtent(count, ti)
