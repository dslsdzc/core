// === targets/x86_64/linux/elf/frontend_target.cr ===
// Frontend-visible target description for the x86_64 / Linux / ELF instance.
//
// The three axes are explicit. The frontend asks this file for import roots,
// the backend command, and runtime source locations; it does not embed target
// directory names or backend flags itself. The layout-introspection functions
// below answer @sizeOf/@alignOf/@field; they are the only place where source
// code reaches a target layout value, and they never feed an IR width, stride,
// or byte extent.

fn targetName() -> string:
    return "x86_64/linux/elf"

fn targetArchName() -> string:
    return "x86_64"

fn targetSystemName() -> string:
    return "linux"

fn targetContainerName() -> string:
    return "elf"

fn targetImportRootCount() -> int:
    return 12

// Return a search root with its trailing slash. The source directory is
// handled separately by module.cr because it is project-relative.
fn targetImportRoot(i: int) -> string:
    if i == 0:
        // Platform stdlib first: a target that provides its own implementation of a module shadows the portable
        // one, which is how `src/os/linux/stdlib/storage.cr` is selected over any portable `storage.cr`.
        return "src/os/linux/stdlib/"
    if i == 1:
        // Portable OS contract vocabulary: the error domains, results and shapes every platform shares.
        return "src/stdlib/os/"
    if i == 2:
        return "src/stdlib/"
    if i == 3:
        return "src/kernel/"
    if i == 4:
        return "src/format/elf/"
    if i == 5:
        return "src/arch/x86_64/"
    if i == 6:
        return "src/os/linux/"
    if i == 7:
        return "src/os/linux/runtime/"
    if i == 8:
        return "src/compiler/"
    if i == 9:
        return "src/arch/hit/"
    if i == 10:
        return "src/lattice/"
    if i == 11:
        return "src/targets/x86_64/linux/elf/"
    return ""

fn targetSoIndexPath(home_dir: string, fs_path: string) -> string:
    return home_dir + "/.core/lib/" + fs_path + "/index"

fn targetStaticRuntimeSource() -> string:
    return "src/os/linux/runtime/rt.cr"

// -- Compile-time target introspection -------------------------------------
// @sizeOf / @alignOf / @field are source-level layout queries: the program asks
// the target for a value, and the frontend emits that value as a program
// constant. They are not frontend layout decisions — no IR opcode, access
// width, element stride, or allocation extent depends on them — so the answer
// lives with the target descriptor, not in the semantic frontend.
fn targetIntrospectSize(ti: int) -> int:
    sz := layoutTypeSize(ti, 0)
    if sz < 0:
        return 0
    return sz

fn targetIntrospectAlign(ti: int) -> int:
    return layoutTypeAlign(ti, 0)

fn targetIntrospectFieldOffset(ti: int, field_index: int) -> int:
    return layoutFieldOffset(ti, field_index)

fn targetIntrospectTupleFieldOffset(ti: int, field_index: int) -> int:
    return layoutTupleFieldOffset(ti, field_index)

fn targetIntrospectFieldWidth(ti: int, field_index: int) -> int:
    si := layoutStructOf(ti)
    if si < 0:
        return 0
    return layoutFieldWidth(ti, si, field_index)

fn targetIntrospectTupleFieldWidth(ti: int, field_index: int) -> int:
    if ti < 0 || ti >= g_type_count:
        return 0
    if get_type_kind(ti) != TYP_TUPLE:
        return 0
    cnt := get_type_data(ti)
    start := get_type_extra(ti)
    if field_index < 0 || field_index >= cnt:
        return 0
    et := decodeField(g_gen_apply_data, (start + field_index) * 8, signedLittleEndianField(8))
    sz := layoutTypeSize(et, 0)
    if sz <= 0:
        return 0
    k := get_type_kind(et)
    if k == TYP_NAMED || k == TYP_GENERIC_APPLY || k == TYP_TUPLE || k == TYP_SLICE || k == TYP_ARRAY || k == TYP_OPTIONAL || k == TYP_DYN:
        return X86_MP_WORD_BYTES
    if sz > X86_MP_WORD_BYTES:
        return X86_MP_WORD_BYTES
    return sz

fn targetIntrospectStorageSize(ti: int) -> int:
    return layoutStorageSize(ti)

fn targetIntrospectStructAllocSize(ti: int) -> int:
    return layoutStructAllocSize(ti)

fn targetIntrospectTupleAllocSize(ti: int) -> int:
    return layoutTupleStorageSize(ti)

// Build the backend command for this target. The caller prefixes the sibling
// corearch directory; the target owns the backend name and ABI flags.
fn targetBackendCommand(ccr_path: string, out_path: string, is_static: int, opt_level: int) -> string:
    cmd: mut = "corearch " + ccr_path + " --elf"
    if opt_level > 0:
        cmd = cmd + " --opt-level " + intStr(opt_level)
    if is_static != 0:
        cmd = cmd + " --static"
    else:
        cmd = cmd + " --link auto"
    cmd = cmd + " -o " + out_path
    return cmd

// ── Layout semantics ───────────────────────────────────────────────────────
// size(T) is target-dependent but unique per target. Named structs are packed:
// offset(field0) = 0 and offset(fieldi) = sum of the sizes of the preceding
// fields. A declaration-level `layout(..., align(n))` rounds each field offset
// and the total size up to n. A generic-parameter field that is never read or
// written is a witness: its size is zero and construction omits it.
//
// These functions are the target descriptor's layout evaluator. IR generation
// bakes the resulting offsets, widths, and allocation extents into IR, so the
// backend does not need the checker's generic tables to recover them.

fn layoutStructOf(ti: int) -> int:
    if ti < 0 || ti >= g_type_count:
        return -1
    k := get_type_kind(ti)
    base: mut = ti
    if k == TYP_GENERIC_APPLY:
        base = get_type_data(ti)
        if base < 0 || base >= g_type_count:
            return -1
    if get_type_kind(base) != TYP_NAMED:
        return -1
    name_ni := get_type_data(base)
    for si in 0..g_struct_count:
        if si_name(si) == name_ni:
            return si
    return -1

fn layoutGenericIndex(si: int, name_ni: int) -> int:
    for gi in 0..si_generic_count(si):
        if si_generic_name(si, gi) == name_ni:
            return gi
    return -1

fn layoutApplyArg(ti: int, gi: int) -> int:
    if gi < 0:
        return -1
    if ti < 0 || ti >= g_type_count:
        return -1
    if get_type_kind(ti) != TYP_GENERIC_APPLY:
        return -1
    start := get_type_extra(ti)
    cnt := decodeField(g_gen_apply_data, start * 8, signedLittleEndianField(8))
    if gi >= cnt:
        return -1
    return decodeField(g_gen_apply_data, (start + 1 + gi) * 8, signedLittleEndianField(8))

// Substitute the declared type of a field in a concrete generic application.
// Unbound parameters return -1: they have no size and cannot participate in a
// layout.
fn layoutSubst(ti: int, origin: int, si: int, depth: int) -> int:
    if ti < 0 || depth > 32:
        return -1
    k := get_type_kind(ti)
    if k < 0:
        return ti
    if k == TYP_GENERIC_PARAM:
        gi := layoutGenericIndex(si, get_type_data(ti))
        arg := layoutApplyArg(origin, gi)
        if arg < 0:
            return -1
        return arg
    if k == TYP_ARRAY:
        inner := layoutSubst(get_type_data(ti), origin, si, depth + 1)
        if inner < 0:
            return -1
        return alloc_type(TYP_ARRAY, inner, get_type_extra(ti))
    if k == TYP_SLICE:
        inner := layoutSubst(get_type_data(ti), origin, si, depth + 1)
        if inner < 0:
            return -1
        return alloc_type(TYP_SLICE, inner, 0)
    if k == TYP_REF:
        inner := layoutSubst(get_type_data(ti), origin, si, depth + 1)
        if inner < 0:
            return -1
        return alloc_type(TYP_REF, inner, get_type_extra(ti))
    if k == TYP_PTR:
        inner := layoutSubst(get_type_data(ti), origin, si, depth + 1)
        if inner < 0:
            return -1
        return alloc_type(TYP_PTR, inner, get_type_extra(ti))
    if k == TYP_OPTIONAL:
        inner := layoutSubst(get_type_data(ti), origin, si, depth + 1)
        if inner < 0:
            return -1
        return alloc_type(TYP_OPTIONAL, inner, 0)
    if k == TYP_GENERIC_APPLY:
        start := get_type_extra(ti)
        cnt := decodeField(g_gen_apply_data, start * 8, signedLittleEndianField(8))
        subs : string, mut
        if cnt > 0:
            subs = alloc(cnt * 8)
        for i in 0..cnt:
            sub := layoutSubst(decodeField(g_gen_apply_data, (start + 1 + i) * 8, signedLittleEndianField(8)), origin, si, depth + 1)
            if sub < 0:
                return -1
            encodeField(subs, i * 8, sub, littleEndianField(8))
        ns := g_gen_apply_data_count
        grow_gen_apply_data(ns + 1 + cnt)
        encodeField(g_gen_apply_data, ns * 8, cnt, littleEndianField(8))
        for j in 0..cnt:
            encodeField(g_gen_apply_data, (ns + 1 + j) * 8, decodeField(subs, j * 8, signedLittleEndianField(8)), littleEndianField(8))
        g_gen_apply_data_count = ns + 1 + cnt
        return alloc_type(TYP_GENERIC_APPLY, get_type_data(ti), ns)
    return ti

// Resolve a field's declared type node in the context of its struct. The
// checker's res_type_node treats an unknown identifier as a named type; in a
// generic field list the identifier is a type variable instead.
fn layoutResolveFieldNode(node: int, si: int) -> int:
    if node < 0:
        return -1
    k := ast_kind(node)
    if k == 0:
        return ty_code_to_ti(ast_type_val(node))
    if k == EXPR_IDENT:
        ni := ast_int_val(node)
        if is_struct_generic(si, ni) != 0:
            return alloc_type(TYP_GENERIC_PARAM, ni, 0)
        return res_type_node(node)
    if k == EXPR_ARRAY:
        inner := layoutResolveFieldNode(ast_a(node), si)
        if inner < 0:
            return -1
        sz := ast_int_val(node)
        if sz == 0:
            return alloc_type(TYP_SLICE, inner, 0)
        return alloc_type(TYP_ARRAY, inner, sz)
    if k == EXPR_REFTYPE:
        inner := layoutResolveFieldNode(ast_a(node), si)
        if inner < 0:
            return -1
        return alloc_type(TYP_REF, inner, ast_int_val(node))
    if k == EXPR_PTRTYPE:
        inner := layoutResolveFieldNode(ast_a(node), si)
        if inner < 0:
            return -1
        return alloc_type(TYP_PTR, inner, 0)
    if k == EXPR_OPTIONAL:
        inner := layoutResolveFieldNode(ast_a(node), si)
        if inner < 0:
            return -1
        return alloc_type(TYP_OPTIONAL, inner, 0)
    return res_type_node(node)

fn layoutFieldTi(ti: int, si: int, fi: int) -> int:
    tn := si_field_type_node(si, fi)
    // A direct type-variable field can be resolved without allocating an
    // unbound TYP_GENERIC_PARAM row. Unbound rows must not reach the .ccr TYPE
    // segment, and an unbound field has no layout anyway.
    if tn >= 0 && ast_kind(tn) == EXPR_IDENT:
        ni := ast_int_val(tn)
        if is_struct_generic(si, ni) != 0:
            gi := layoutGenericIndex(si, ni)
            arg := layoutApplyArg(ti, gi)
            if arg >= 0:
                return arg
            if get_type_kind(ti) == TYP_GENERIC_APPLY:
                return -1
            // A bare struct name in a parameter position is a monomorphized
            // template. The value slot still holds one concrete value, so its
            // representation is one machine word when the instance's type
            // argument is not carried on this row.
            return TI_INT
    ft := layoutResolveFieldNode(tn, si)
    if ft < 0:
        return -1
    return layoutSubst(ft, ti, si, 0)

fn layoutRoundUp(v: int, n: int) -> int:
    if n <= 1:
        return v
    r := v % n
    if r == 0:
        return v
    return v + n - r

fn layoutTypeSize(ti: int, depth: int) -> int:
    if ti < 0 || depth > 32:
        return -1
    if ti == TI_DEX_S:
        return X86_MP_WORD_BYTES
    if ti == TI_CHAR:
        return 4
    if ti < 0 || ti >= g_type_count:
        return X86_MP_WORD_BYTES
    k := get_type_kind(ti)
    if k == TYP_BASE:
        return x86MpSize(ti)
    if k == TYP_ARRAY:
        elem := layoutTypeSize(get_type_data(ti), depth + 1)
        if elem < 0:
            return -1
        return elem * get_type_extra(ti)
    if k == TYP_SLICE:
        return X86_MP_SLICE_BYTES
    if k == TYP_PTR || k == TYP_REF:
        return X86_MP_WORD_BYTES
    if k == TYP_NAMED || k == TYP_GENERIC_APPLY:
        if layoutStructOf(ti) < 0:
            // A named type that is not a struct is an enum (or an opaque named
            // atom); its value representation is one machine word.
            return X86_MP_WORD_BYTES
        return layoutStructSize(ti, depth + 1)
    if k == TYP_TUPLE:
        cnt := get_type_data(ti)
        start := get_type_extra(ti)
        total: mut = 0
        for i in 0..cnt:
            es := layoutTypeSize(decodeField(g_gen_apply_data, (start + i) * 8, signedLittleEndianField(8)), depth + 1)
            if es < 0:
                return -1
            total = total + es
        return total
    if k == TYP_OPTIONAL:
        inner := layoutTypeSize(get_type_data(ti), depth + 1)
        if inner < 0:
            return -1
        return inner + X86_MP_WORD_BYTES
    if k == TYP_GENERIC_PARAM:
        return -1
    if k == TYP_NULL:
        return 0
    if k == TYP_DYN:
        return X86_MP_WORD_BYTES * 2
    return X86_MP_WORD_BYTES

// Storage stride for an array element or a field slot. Scalar values occupy
// their semantic size; aggregates are references today, so a slot never falls
// below one machine word.
fn layoutStorageSize(ti: int) -> int:
    sz := layoutTypeSize(ti, 0)
    if sz < 0:
        return X86_MP_WORD_BYTES
    k := get_type_kind(ti)
    if k == TYP_NAMED || k == TYP_GENERIC_APPLY || k == TYP_TUPLE || k == TYP_SLICE || k == TYP_ARRAY || k == TYP_OPTIONAL || k == TYP_DYN:
        if sz < X86_MP_WORD_BYTES:
            return X86_MP_WORD_BYTES
    if sz <= 0:
        return 0
    return sz

fn layoutFieldWidth(ti: int, si: int, fi: int) -> int:
    if si_field_witness(si, fi) != 0:
        return 0
    ft := layoutFieldTi(ti, si, fi)
    if ft < 0:
        return 0
    sz := layoutTypeSize(ft, 0)
    if sz <= 0:
        return 0
    k := get_type_kind(ft)
    if k == TYP_NAMED || k == TYP_GENERIC_APPLY || k == TYP_TUPLE || k == TYP_SLICE || k == TYP_ARRAY || k == TYP_OPTIONAL || k == TYP_DYN:
        return X86_MP_WORD_BYTES
    if sz > X86_MP_WORD_BYTES:
        return X86_MP_WORD_BYTES
    return sz

fn layoutStructSize(ti: int, depth: int) -> int:
    si := layoutStructOf(ti)
    if si < 0:
        return -1
    al := si_layout_align(si)
    running: mut = 0
    fc := si_field_count(si)
    for fi in 0..fc:
        fs: mut = 0
        if si_field_witness(si, fi) == 0:
            ft := layoutFieldTi(ti, si, fi)
            if ft < 0:
                fs = 0
            else:
                fs = layoutTypeSize(ft, depth + 1)
                if fs < 0:
                    fs = 0
        if al > 0:
            running = layoutRoundUp(running, al)
        running = running + fs
    if al > 0:
        running = layoutRoundUp(running, al)
    return running

// Allocation extent: semantic size plus enough room for the reference-width
// storage of the last field when that field is an aggregate.
fn layoutStructAllocSize(ti: int) -> int:
    si := layoutStructOf(ti)
    if si < 0:
        return layoutStorageSize(ti)
    al := si_layout_align(si)
    running: mut = 0
    end: mut = 0
    fc := si_field_count(si)
    for fi in 0..fc:
        fs: mut = 0
        fw: mut = 0
        if si_field_witness(si, fi) == 0:
            ft := layoutFieldTi(ti, si, fi)
            if ft >= 0:
                fs = layoutTypeSize(ft, 0)
                if fs < 0:
                    fs = 0
                fw = layoutFieldWidth(ti, si, fi)
        if al > 0:
            running = layoutRoundUp(running, al)
        if running + fw > end:
            end = running + fw
        running = running + fs
    if al > 0:
        running = layoutRoundUp(running, al)
        end = layoutRoundUp(end, al)
    if end < running:
        end = running
    if end <= 0:
        return X86_MP_WORD_BYTES
    return end

fn layoutFieldOffset(ti: int, field_index: int) -> int:
    si := layoutStructOf(ti)
    if si < 0 || field_index < 0 || field_index >= si_field_count(si):
        return -1
    al := si_layout_align(si)
    running: mut = 0
    for fi in 0..field_index:
        fs: mut = 0
        if si_field_witness(si, fi) == 0:
            ft := layoutFieldTi(ti, si, fi)
            if ft >= 0:
                fs = layoutTypeSize(ft, 0)
                if fs < 0:
                    fs = 0
        if al > 0:
            running = layoutRoundUp(running, al)
        running = running + fs
    if al > 0:
        running = layoutRoundUp(running, al)
    return running

fn layoutTupleFieldOffset(ti: int, field_index: int) -> int:
    if ti < 0 || ti >= g_type_count:
        return -1
    if get_type_kind(ti) != TYP_TUPLE:
        return -1
    cnt := get_type_data(ti)
    start := get_type_extra(ti)
    if field_index < 0 || field_index >= cnt:
        return -1
    running: mut = 0
    for i in 0..field_index:
        sz := layoutTypeSize(decodeField(g_gen_apply_data, (start + i) * 8, signedLittleEndianField(8)), 0)
        if sz > 0:
            running = running + sz
    return running

fn layoutTupleStorageSize(ti: int) -> int:
    if ti < 0 || ti >= g_type_count:
        return X86_MP_WORD_BYTES
    if get_type_kind(ti) != TYP_TUPLE:
        return X86_MP_WORD_BYTES
    cnt := get_type_data(ti)
    start := get_type_extra(ti)
    total: mut = 0
    for i in 0..cnt:
        et := decodeField(g_gen_apply_data, (start + i) * 8, signedLittleEndianField(8))
        sz := layoutStorageSize(et)
        if sz > 0:
            total = total + sz
    if total <= 0:
        return X86_MP_WORD_BYTES
    return total

fn layoutTypeAlign(ti: int, depth: int) -> int:
    if ti < 0 || depth > 32:
        return 8
    if ti == TI_DEX_S || ti == TI_CHAR:
        return 4
    if ti < 0 || ti >= g_type_count:
        return 8
    k := get_type_kind(ti)
    if k == TYP_BASE:
        if ti == TI_UNIT:
            return 1
        return x86MpAlign(ti)
    if k == TYP_ARRAY:
        return layoutTypeAlign(get_type_data(ti), depth + 1)
    if k == TYP_TUPLE:
        cnt := get_type_data(ti)
        start := get_type_extra(ti)
        best: mut = 1
        for i in 0..cnt:
            a := layoutTypeAlign(decodeField(g_gen_apply_data, (start + i) * 8, signedLittleEndianField(8)), depth + 1)
            if a > best:
                best = a
        return best
    if k == TYP_NAMED || k == TYP_GENERIC_APPLY:
        si := layoutStructOf(ti)
        if si < 0:
            return X86_MP_WORD_BYTES
        declared := si_layout_align(si)
        best2: mut = 1
        fc := si_field_count(si)
        for fi in 0..fc:
            if si_field_witness(si, fi) == 0:
                ft := layoutFieldTi(ti, si, fi)
                if ft >= 0:
                    a2 := layoutTypeAlign(ft, depth + 1)
                    if a2 > best2:
                        best2 = a2
        if declared > best2:
            return declared
        return best2
    if k == TYP_GENERIC_PARAM:
        return 1
    if k == TYP_NULL:
        return 1
    return 8
