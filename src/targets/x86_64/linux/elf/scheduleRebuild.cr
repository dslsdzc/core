// === scheduleRebuild.cr ===
// Rebuild the linear instruction stream from the semantic graph and reconstruct
// the x86-64 target facts the stream does not carry: access widths, array
// element strides and runtime allocation sizes. This is a fusion step (frontend
// graph + x86 layout), so it lives in the target layer, not in the architecture
// axis.
// ── v10 target-fact reconstruction ────────────────────────────────────────
// The .ccr carries semantic facts only. Access widths, array strides, and
// runtime allocation sizes are target facts; the instance rebuilds them from
// type ids/variable types and the x86-64 layout (mapping.cr/x86_mapping.cr).
// These helpers live here because both backend entries (the concat corearch
// entry and the project-mode target entry) import regalloc.cr.
fn corearchPtrPointee(var: int) -> int:
    if var < 0:
        return backendIntType()
    ti := backendVarType(var)
    if ti >= 0:
        k := get_type_kind(ti)
        if k == TYP_PTR || k == TYP_REF:
            return get_type_data(ti)
    return backendIntType()

// Access width for BackendOpKind::Deref/BackendOpKind::StorePtr. Mirrors the front-end derivation
// ptr_access_width: pointee value size, falling back to one target slot.
fn corearchNodAccessWidth(n: int) -> int:
    // Prefer the node's semantic type_id (the pointee domain). The variable row
    // remains a fallback for nodes whose domain was unavailable at save time.
    tid := nod_type_id(n)
    if tid >= 0 && tid < g_type_count:
        w := mp_size(tid)
        if w > 0:
            return w
    w2 := mp_size(corearchPtrPointee(nod_s1(n)))
    if w2 <= 0:
        return mp_stride(backendIntType())
    return w2

// Element stride for BackendOpKind::AllocArray, derived from the destination variable's
// semantic array element type. An uninitialised array declaration
// (`a : [T; N]`) stores a TYP_ARRAY row in the variable table, so the element
// row drives the stride. Compiler-internal buffers (the go-collect array, range
// result arrays) have a scalar/unit row and no element type to read; for those
// the explicit single-slot fallback applies. An unreadable type row also falls
// back explicitly instead of assuming every element is an int slot.
fn corearchNodAllocStride(n: int, dest: int) -> int:
    // The frontend bakes the element storage stride into s2 when the element
    // type is known. Keep the semantic fallbacks for compiler-internal arrays.
    baked := nod_s2(n)
    if baked > 0:
        return baked
    // v10 type_id for ALLOC_ARRAY is the element domain. Use it first; the
    // destination variable's array row is the fallback when the domain was not
    // derivable at save time.
    tid := nod_type_id(n)
    if tid >= 0 && tid < g_type_count:
        return mp_stride(tid)
    if dest < 0:
        return mp_stride(backendIntType())
    ti := backendVarType(dest)
    if ti < 0 || ti >= g_type_count:
        return mp_stride(backendIntType())
    if get_type_kind(ti) == TYP_ARRAY || get_type_kind(ti) == TYP_SLICE:
        elem := get_type_data(ti)
        if elem >= 0 && elem < g_type_count:
            return mp_stride(elem)
    // No semantic array element type: one IR value occupies one target slot.
    return mp_stride(backendIntType())

// Byte extent of the allocation a runtime pointer bound refers to. The base
// variable is the destination of an ALLOC_ARRAY/ALLOC_STRUCT node, and that
// node's semantic count/struct name plus the target layout determine the size.
fn corearchAllocSizeOfVar(v: int) -> int:
    if v < 0:
        return 0
    for ni in 0..g_v7_nod_count:
        if nod_dest(ni) == v:
            aop := nod_op(ni)
            if aop == BackendOpKind::AllocAt:
                return nod_s2(ni)
            if aop == BackendOpKind::AllocArray:
                cnt := nod_s1(ni)
                if cnt <= 0:
                    return 0
                // Element stride, not one int slot: bool/char/dex elements and
                // natively sized fields make mp_extent(n, backendIntType()) wrong.
                return cnt * corearchNodAllocStride(ni, v)
            if aop == BackendOpKind::AllocStruct:
                baked := nod_s2(ni)
                if baked > 0:
                    return baked
                nm := nod_s3(ni)
                si: mut = 0
                while si < g_struct_count:
                    if si_name(si) == nm:
                        fc := si_field_count(si)
                        total: mut = 0
                        fj: mut = 0
                        while fj < fc:
                            ft := si_field_type(si, fj)
                            st: mut = mp_stride(ft)
                            if st <= 0:
                                st = mp_stride(backendIntType())
                            total = total + st
                            fj = fj + 1
                        if total <= 0:
                            return mp_stride(backendIntType())
                        return total
                    si = si + 1
                return mp_stride(backendIntType())
    return 0

// Runtime pointer bound size for BackendOpKind::Deref/BackendOpKind::StorePtr. The semantic flag says
// a runtime bound exists; the byte size is derived from the allocation node.
// -1 means "flag set but base/size unresolvable" — fail closed, never fall back
// to a null-check-only emission.
fn corearchNodRuntimeBoundSize(n: int) -> int?:
    fl := nod_type_flags(n)
    if backendHasRuntimePtrBounds(fl) == false:
        return 0
    op := backendNodeOp(n)
    base: mut = -1
    if op == BackendOpKind::Deref:
        base = nod_s2(n)
    else if op == BackendOpKind::StorePtr:
        base = nod_dest(n)
    if base < 0:
        return none
    sz := corearchAllocSizeOfVar(base)
    if sz <= 0:
        return none
    return sz

// 语义对象模型：从 NOD 重建线性调度。
// ccr_io.cr load_ccr 从内核对象缓冲顺序生成 48 字节线性流 g_ir_instrs。
// nod_* 访问器读 g_v7_nod_sem 的 32 字节语义字段，nod_edge_first 和 nod_edge_count
// 读邻接域。REG 展开和函数边界回填（root span 到 g_ir_func_instr_start 和
// g_ir_func_instr_count）留在 loader。
// 调用方是组合根 src/targets/x86_64/linux/elf/backendEntry.cr；load_ccr 成功后、
// 分派和发射前调用一次。
fn buildLinearSchedule():
    grow_ir_instrs(g_v7_nod_count)
    for ni in 0..g_v7_nod_count:
        op := nod_op(ni)
        iri_set_op(ni, op)
        iri_set_dest(ni, nod_dest(ni))
        iri_set_s1(ni, nod_s1(ni))
        iri_set_s2(ni, nod_s2(ni))
        iri_set_s3(ni, nod_s3(ni))
        iri_set_tk(ni, nod_tk(ni))
        // v10: the .ccr does not carry target facts. Reconstruct the access
        // width for pointer dereferences and the element stride for allocations
        // from the semantic type plus the x86-64 layout. The runtime-bound size
        // for pointer stores/loads is derived from the allocation node; a set
        // flag with no resolvable allocation is a malformed file (fail closed).
        if op == BackendOpKind::AllocArray:
            iri_set_s2(ni, corearchNodAllocStride(ni, nod_dest(ni)))
        else if op == BackendOpKind::Deref || op == BackendOpKind::StorePtr:
            iri_set_tk(ni, corearchNodAccessWidth(ni))
            bsz := corearchNodRuntimeBoundSize(ni)
            if bsz == none:
                return Err X86Error::RuntimeBoundMissing(<node: ni>)
            iri_set_s3(ni, x86RequiredVar(bsz))
        backendSetIrInstrCount(ni + 1)
