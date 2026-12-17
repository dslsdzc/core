// === regalloc.cr ===
// x86-64 register allocation.
//
// Allocation data are live ranges and version entries. CAG allocates
// callee-saved registers, writes OPT_KEY_REG_ASSIGN pairs to g_opt_meta, and
// registers the same locations in the verification registry.
//
// 元数据写侧辅助。CAG 真实分配后，注入通过改写真实输出来制造目标状态。
// append 的语义是首匹配生效，因此注入必须原位改写或移除。

// The block/pair that carries var's register assignment. The same scan rule as
// instr.cr get_reg_for_var: first match in file order wins.
type MetaPair = <
    block: int
    pair: int
>

fn metaRegPairOf(backend: &X86Backend, varIdx: int) -> MetaPair?:
    for mi in 0..backend.optMetaCount:
        if optMetaKey(backend, mi) == OPT_KEY_REG_ASSIGN:
            cnt := optMetaCount(backend, mi)
            di: mut = 0
            while di < cnt:
                if optMetaPairVar(backend, mi, di) == varIdx:
                    return <block: mi, pair: di>
                di = di + 1
    return none

// Direct var -> register projection. Allocation writes one location per global
// var, so the first pair in file order is authoritative (the same rule as
// get_reg_for_var's scan). Rebuild after allocation or after an injection has
// changed g_opt_meta; emission then performs O(1) lookups per operand.
fn regMapReset(backend: &mut X86Backend):
    backend.varRegReady = false
    backend.varRegCount = 0

fn regMapBuild(backend: &mut X86Backend):
    need: mut = backendVarCount(&backend.program)
    if need < 0:
        need = 0
    if need > backend.varRegCap:
        if need > 0:
            nb := alloc(need * 8)
            backend.varReg = nb
            backend.varRegCap = need
    backend.varRegCount = need
    for zi in 0..need:
        encodeField(backend.varReg, zi * 8, -1, littleEndianField(8))
    for mi in 0..backend.optMetaCount:
        if optMetaKey(backend, mi) == OPT_KEY_REG_ASSIGN:
            dataLen: mut = optMetaDataLength(backend, mi)
            if dataLen > OPT_META_DATA_LIMIT:
                dataLen = OPT_META_DATA_LIMIT
            pair: mut = 0
            while 4 + pair * 8 < dataLen:
                vi := optMetaPairVar(backend, mi, pair)
                if vi >= 0 && vi < need:
                    if decodeField(backend.varReg, vi * 8, signedLittleEndianField(8)) < 0:
                        encodeField(backend.varReg, vi * 8, optMetaPairReg(backend, mi, pair), littleEndianField(8))
                pair = pair + 1
    backend.varRegReady = true

// Registry pairing.
// The verifier reads the location registry through kern_loc_assign,
// kern_loc_clear, and kern_loc_of (ent_kernel.cr). Every write to g_opt_meta
// must update the registry for the same var. The projection is equivalent to
// the verifier's meta_reg_for_var: any registered entry means the var is
// resident. Pairing points are meta_set_reg, meta_remove_var, and phase 5 of
// alloc_registers. Injection hooks change the meta only through the first two
// functions.
// Entry-to-function ownership is unknown because var_idx is a global var id, so
// these helpers scan the whole table. Injections run only in the cir debug
// channel on small tables; production allocation uses the phase 5 range scan.
fn regAssignVarEntries(backend: &mut X86Backend, varIdx: int, loc: int):
    for e in 0..corearchEntryTotal(&backend.program):
        if corearchEntryVariableAt(&backend.program, e) == varIdx:
            kernelLocationAssign(backend, e, loc)
fn regClearVarEntries(backend: &mut X86Backend, varIdx: int):
    for e in 0..corearchEntryTotal(&backend.program):
        if corearchEntryVariableAt(&backend.program, e) == varIdx:
            kernelLocationClear(backend, e)
// Force var -> reg. If a pair exists, rewrite it in place; otherwise append a
// pair. Append takes effect only when no earlier pair matches.
fn metaSetReg(backend: &mut X86Backend, varIdx: int, reg: int):
    backend.varRegReady = false
    pair := metaRegPairOf(backend, varIdx)
    match pair:
        | none => metaAppendRegAssign(backend, varIdx, reg)
        | found => optMetaSetPairReg(backend, found.block, found.pair, reg)
    regAssignVarEntries(backend, varIdx, reg)   // 登记表配对（判定逻辑同步）

// Remove the allocation pair for var. Pairs in the block shift left, and an empty
// block is removed. The var becomes stack resident: its entries have home = -1,
// so it does not participate in the rule 1 sweep.
fn metaRemoveVar(backend: &mut X86Backend, varIdx: int):
    backend.varRegReady = false
    for mi in 0..backend.optMetaCount:
        if optMetaKey(backend, mi) == OPT_KEY_REG_ASSIGN:
            cnt: mut = optMetaCount(backend, mi)
            di: mut = 0
            while di < cnt:
                if optMetaPairVar(backend, mi, di) == varIdx:
                    // Remove pair di: later pairs shift left by one pair.
                    sh: mut = di
                    while sh + 1 < cnt:
                        optMetaSetPairVar(backend, mi, sh, optMetaPairVar(backend, mi, sh + 1))
                        optMetaSetPairReg(backend, mi, sh, optMetaPairReg(backend, mi, sh + 1))
                        sh = sh + 1
                    cnt = cnt - 1
                    optMetaSetCount(backend, mi, cnt)
                    optMetaSetDataLength(backend, mi, 4 + cnt * 8)
                    if cnt == 0:
                        // Remove the empty block: later blocks shift left by one stride.
                        mj: mut = mi
                        while mj + 1 < backend.optMetaCount:
                            optMetaCopyBlock(backend, mj, mj + 1)
                            mj = mj + 1
                        backend.optMetaCount = backend.optMetaCount - 1
                    regClearVarEntries(backend, varIdx)   // 登记表配对（判定逻辑同步）
                    return
                di = di + 1
// REG_ASSIGN 对总数（--debug check-regalloc 看检查狗行；rc>0 = 寄存器真实分配实证）
fn metaRegAssignTotal(backend: &X86Backend) -> int:
    tot: mut = 0
    for mi in 0..backend.optMetaCount:
        if optMetaKey(backend, mi) == OPT_KEY_REG_ASSIGN:
            tot = tot + optMetaCount(backend, mi)
    return tot

// Append one OPT_KEY_REG_ASSIGN record using the same layout as
// alloc_registers. The first matching pair wins, so an injected target must be a
// var that real allocation did not cover. The backend get_reg_for_var uses the
// same rule.
fn metaAppendRegAssign(backend: &mut X86Backend, varIdx: int, reg: int):
    backend.varRegReady = false
    growOptMeta(backend, backend.optMetaCount + 1)
    block := backend.optMetaCount
    encodeField(backend.optMeta, optMetaBlockOffset(block), OPT_KEY_REG_ASSIGN, littleEndianField(4))
    optMetaSetDataLength(backend, block, 4 + 8)
    optMetaSetCount(backend, block, 1)
    optMetaSetPairVar(backend, block, 0, varIdx)
    optMetaSetPairReg(backend, block, 0, reg)
    backend.optMetaCount = backend.optMetaCount + 1

// ------------------------------------------------------------------
// Register allocation: CAG (context-aware greedy)
// ------------------------------------------------------------------
// Registers form the cache layer and frame slots are home. Allocation is first
// fit over existence intervals with context fixes:
//   - coexisting vars cannot share a register;
//   - loop-carried values get a whole-function window;
//   - only callee-saved registers are used;
//   - type and emitter hazards exclude some vars.
// Results are OPT_KEY_REG_ASSIGN pairs in g_opt_meta. instr.cr get_reg_for_var
// reads the pairs at emission and maps the var to a physical register with the
// E2_REG_SLOT_BASE sentinel. Allocation runs in the corearch process, so there
// is no cross-process .ccr image.
//
// Allocation granularity is the var, not the version. compute_entries produces
// version entries, but the emit seam has one location per var and the backend
// queries by var without instruction context. A var window is the union of its
// version intervals, [first_ref, last_ref]. The verifier projects a var to its
// version entries. Raising allocation to version level would need per-instruction
// operand rewriting and context-aware slot resolution; the verifier is already
// entry-based and would not change.
//
// Gating: every read and write of a register-resident var must use BASE-aware
// loads and stores (e2_ld, e2_st, e2_load_var). Direct memory operands, slot
// addresses, and dual-slot offsets encode garbage on a register sentinel slot.
// Excluded vars:
//   - TI_DEX and TI_DEX_S use XMM memory paths e2_sd_* and e2_sd_cvt;
//   - TI_DYN uses a 16-byte value+tag pair and e2_ld(o +/- 8) would misalign;
//   - TI_UNIT is never allocated;
//   - BackendOpKind::Const dest uses e2_li without a register slot;
//   - BackendOpKind::Ref s1 uses e2_lb to take the home slot address and must stay in home;
//   - IR_I2F s1 is a memory source for e2_sd_cvt;
//   - vars referenced by TI_DEX or TI_DEX_S instructions are defensive exclusions.
// An excluded var stays in its frame slot for the whole window. If more than 5
// vars coexist, allocation fails statically and leaves the var unallocated.
// There is no dynamic eviction and no spill instruction. Since no var is placed
// without a home slot, the capability requirement "must have home" holds
// trivially; eviction rule 3 has no events, and the callee-saved call contract
// makes rule 4 trivially true.
//
// Loop-carried values: a plain lexical window [first_ref, last_ref] is unsafe in
// functions with backedges. A value read before its redefinition in the loop body
// (for example cond reads i before i = i + 1) stays live across the backedge. A
// window ending at the last lexical reference could give the register to a var
// whose lexical range does not overlap at the loop tail, causing def pollution.
// For each backedge span [label_pos, branch_pos], if the first reference to a var
// in the span is a read, the var is carried and its window expands to the whole
// function.
//
// Conditional definitions: a def-form first reference does not guarantee a
// refresh on every iteration. If the definition point d can be skipped by a
// branch inside the span while the loop continues, the old value survives the
// backedge. Such definitions are treated as carried. A self-read in the same
// instruction (s1 or s2 equals the destination, read before write) is also
// carried.
//
// Residual approximation: reads outside the first-reference position and complex
// paths across spans need real CFG liveness. The RegionCheck layer in
// docs/regalloc-cache-mapping.md is not wired yet; allocation and verification
// share the lexical interval model.

// Linear scan of the parallel (lab_id, lab_ps) arrays; returns the instruction
// position of label id, or -1 when the label is absent.
fn labelPosOf(id: int, labId: string, labPs: string, n: int) -> int?:
    for i in 0..n:
        if decodeField(labId, i * 8, signedLittleEndianField(8)) == id:
            return decodeField(labPs, i * 8, signedLittleEndianField(8))
    return none

// Allocate callee-saved registers per function and write OPT_KEY_REG_ASSIGN
// pairs plus the verifier location registry. Allocation is skipped below opt
// level 1. Excluded vars and vars that cannot get a register stay in their
// frame slots.
fn allocRegisters(backend: &mut X86Backend):
    regMapReset(backend, )
    if backend.optLevel < 1:
        return
    // 先计算存在区间表，尾部重建版本条目表，判定消费同源数据。
    MAX_REGS : int = 5
    // callee-saved 物理寄存器（rbx, r12-r15；x86 枚举号，e2_mov/e2_ld REX 编码）
    regPhys : string, mut = alloc(5 * 8)
    encodeField(regPhys, 0, 3, littleEndianField(8))
    encodeField(regPhys, 8, 12, littleEndianField(8))
    encodeField(regPhys, 16, 13, littleEndianField(8))
    encodeField(regPhys, 24, 14, littleEndianField(8))
    encodeField(regPhys, 32, 15, littleEndianField(8))
    fi: mut = 0
    while fi < backendFunctionCount(&backend.program):
        ic := backendFunctionInstrCount(&backend.program, fi)
        ist := backendFunctionInstrStart(&backend.program, fi)
        vc := backendFunctionVarCount(&backend.program, fi)
        vs := backendFunctionVarStart(&backend.program, fi)
        pc := backendFunctionParamCount(&backend.program, fi)
        if vc <= 0 || ic <= 0:
            fi = fi + 1
            next

        // ── 阶段 1：检查控扫描（并行 hazard 标志）──
        hazConst : string, mut = alloc(vc * 8)   // BackendOpKind::Const dest（e2_li 写路径）
        hazRef   : string, mut = alloc(vc * 8)   // BackendOpKind::Ref s1（槽地址泄漏）
        hazI2f   : string, mut = alloc(vc * 8)   // IR_I2F s1（sd_cvt 内存源）
        hazDyn   : string, mut = alloc(vc * 8)   // BackendOpKind::Dyn*（16B 双槽布局）
        hazDex   : string, mut = alloc(vc * 8)   // ti==TI_DEX/S 指令引用
        varUses  : string, mut = alloc(vc * 8)   // CAG use count per function-local var
        iz: mut = 0
        while iz < vc:
            encodeField(hazConst, iz * 8, 0, littleEndianField(8))
            encodeField(hazRef, iz * 8, 0, littleEndianField(8))
            encodeField(hazI2f, iz * 8, 0, littleEndianField(8))
            encodeField(hazDyn, iz * 8, 0, littleEndianField(8))
            encodeField(hazDex, iz * 8, 0, littleEndianField(8))
            encodeField(varUses, iz * 8, 0, littleEndianField(8))
            iz = iz + 1
        ii: mut = 0
        while ii < ic:
            inst := ist + ii
            op := backendInstructionAt(&backend.program, inst).op
            d := backendInstructionAt(&backend.program, inst).destination
            s1 := backendInstructionAt(&backend.program, inst).first
            s2 := backendInstructionAt(&backend.program, inst).second
            dIsVar: mut = 1
            if op == BackendOpKind::StoreIndex || op == BackendOpKind::StoreField:
                dIsVar = 0
            if dIsVar != 0 && d >= vs && d < vs + vc:
                dl := d - vs
                encodeField(varUses, dl * 8, decodeField(varUses, dl * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
                if op == BackendOpKind::Const:
                    encodeField(hazConst, dl * 8, 1, littleEndianField(8))
                if op == BackendOpKind::DynPack || op == BackendOpKind::DynTag || op == BackendOpKind::DynVal || op == BackendOpKind::DynDispatch:
                    encodeField(hazDyn, dl * 8, 1, littleEndianField(8))
            if s1 >= vs && s1 < vs + vc:
                encodeField(varUses, (s1 - vs) * 8, decodeField(varUses, (s1 - vs) * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
            if s2 >= vs && s2 < vs + vc:
                encodeField(varUses, (s2 - vs) * 8, decodeField(varUses, (s2 - vs) * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
            if op == BackendOpKind::Ref && s1 >= vs && s1 < vs + vc:
                encodeField(hazRef, (s1 - vs) * 8, 1, littleEndianField(8))
            if op == IR_I2F && s1 >= vs && s1 < vs + vc:
                encodeField(hazI2f, (s1 - vs) * 8, 1, littleEndianField(8))
            if op == BackendOpKind::DynPack || op == BackendOpKind::DynTag || op == BackendOpKind::DynVal || op == BackendOpKind::DynDispatch:
                if s1 >= vs && s1 < vs + vc:
                    encodeField(hazDyn, (s1 - vs) * 8, 1, littleEndianField(8))
                if s2 >= vs && s2 < vs + vc:
                    encodeField(hazDyn, (s2 - vs) * 8, 1, littleEndianField(8))
            tk: mut = backendInstructionAt(&backend.program, inst).typeKind
            if backendTypeKind(tk) == BackendTypeKind::Dex || backendTypeKind(tk) == BackendTypeKind::DexS:
                if d >= vs && d < vs + vc:
                    encodeField(hazDex, (d - vs) * 8, 1, littleEndianField(8))
                if s1 >= vs && s1 < vs + vc:
                    encodeField(hazDex, (s1 - vs) * 8, 1, littleEndianField(8))
                if s2 >= vs && s2 < vs + vc:
                    encodeField(hazDex, (s2 - vs) * 8, 1, littleEndianField(8))
            ii = ii + 1
        // ── 阶段 2：回边探测 + 携带值标记（region 生命周期上下文）──
        ln: mut = 0
        ii = 0
        while ii < ic:
            if backendInstructionAt(&backend.program, ist + ii).op == BackendOpKind::Label:
                if backendInstructionAt(&backend.program, ist + ii).first >= 0:
                    ln = ln + 1
            ii = ii + 1
        labId : string, mut = alloc(ln * 8)
        labPs : string, mut = alloc(ln * 8)
        li: mut = 0
        ii = 0
        while ii < ic:
            if backendInstructionAt(&backend.program, ist + ii).op == BackendOpKind::Label && backendInstructionAt(&backend.program, ist + ii).first >= 0:
                encodeField(labId, li * 8, backendInstructionAt(&backend.program, ist + ii).first, littleEndianField(8))
                encodeField(labPs, li * 8, ii, littleEndianField(8))
                li = li + 1
            ii = ii + 1
        // 回边 span 收集（16B {label_pos, branch_pos}；上限 = 指令数）
        bt : string, mut = alloc(ic * 16)
        bn: mut = 0
        hasLoop: mut = 0
        ii = 0
        for ii in 0..ic:
            inst := ist + ii
            op := backendInstructionAt(&backend.program, inst).op
            if op == BackendOpKind::Jump:
                tp := labelPosOf(backendInstructionAt(&backend.program, inst).first, labId, labPs, ln)
                if tp != none:
                    targetPos := x86RequiredVar(tp)
                    if targetPos < ii:
                        encodeField(bt, bn * 16, targetPos, littleEndianField(8))
                        encodeField(bt, bn * 16 + 8, ii, littleEndianField(8))
                        bn = bn + 1
                        hasLoop = 1
        car : string, mut = alloc(vc * 8)
        iz = 0
        while iz < vc:
            encodeField(car, iz * 8, 0, littleEndianField(8))
            iz = iz + 1
        if hasLoop != 0:
            // 扫描 span 内的指令。var 的首个引用是读时，值跨回边存活，标记为携带。
            // 首引用是定值（dest 或 STORE s1）且每轮都执行时，不携带。
            // 状态：0 未见，1 首引用是定值，2 首引用是读。
            // 若定值点可被 span 内条件分支跳过，则未必每轮刷新，按携带处理；差分标记
            // 和前缀累计见下。
            st : string, mut = alloc(vc * 8)
            stDef : string, mut = alloc(vc * 8)      // state-1 var 的定值位置
            skp : string, mut = alloc((ic + 2) * 8)   // 可跳过位置差分（span 局部序）
            for bi in 0..bn:
                t0 := decodeField(bt, bi * 16, signedLittleEndianField(8))
                b0 := decodeField(bt, bi * 16 + 8, signedLittleEndianField(8))
                iz = 0
                while iz < vc:
                    encodeField(st, iz * 8, 0, littleEndianField(8))
                    encodeField(stDef, iz * 8, -1, littleEndianField(8))
                    iz = iz + 1
                pp: mut = t0
                while pp <= b0:
                    inst := ist + pp
                    op := backendInstructionAt(&backend.program, inst).op
                    d := backendInstructionAt(&backend.program, inst).destination
                    s1 := backendInstructionAt(&backend.program, inst).first
                    s2 := backendInstructionAt(&backend.program, inst).second
                    dIsVar2: mut = 1
                    if op == BackendOpKind::StoreIndex || op == BackendOpKind::StoreField:
                        dIsVar2 = 0
                    if dIsVar2 != 0 && d >= vs && d < vs + vc:
                        lvd := d - vs
                        if decodeField(st, lvd * 8, signedLittleEndianField(8)) == 0:
                            // dest 定值同指令自读（s1/s2 == d）：读先于写，该读
                            // 可能取上一轮值，按读首引用（携带）处理
                            // MATCH 的 s2 是 CASE 起始下标，不是变量。
                            if s1 == d || (op != BackendOpKind::Match && s2 == d):
                                encodeField(st, lvd * 8, 2, littleEndianField(8))
                                encodeField(car, lvd * 8, 1, littleEndianField(8))
                            else:
                                encodeField(st, lvd * 8, 1, littleEndianField(8))
                                encodeField(stDef, lvd * 8, pp, littleEndianField(8))
                    if op == BackendOpKind::Store && s1 >= vs && s1 < vs + vc:
                        lvs := s1 - vs
                        if decodeField(st, lvs * 8, signedLittleEndianField(8)) == 0:
                            if s2 == s1:
                                encodeField(st, lvs * 8, 2, littleEndianField(8))
                                encodeField(car, lvs * 8, 1, littleEndianField(8))
                            else:
                                encodeField(st, lvs * 8, 1, littleEndianField(8))
                                encodeField(stDef, lvs * 8, pp, littleEndianField(8))
                    if s1 >= vs && s1 < vs + vc && op != BackendOpKind::Store:
                        lv1 := s1 - vs
                        if decodeField(st, lv1 * 8, signedLittleEndianField(8)) == 0:
                            encodeField(st, lv1 * 8, 2, littleEndianField(8))
                            encodeField(car, lv1 * 8, 1, littleEndianField(8))
                    if s2 >= vs && s2 < vs + vc:
                        lv2 := s2 - vs
                        if decodeField(st, lv2 * 8, signedLittleEndianField(8)) == 0:
                            encodeField(st, lv2 * 8, 2, littleEndianField(8))
                            encodeField(car, lv2 * 8, 1, littleEndianField(8))
                    pp = pp + 1
                // 条件定值差分标记：MATCH 的前向目标 t 在 (pp, b0] 时，位置 (pp, t)
                // 可被跳过且循环仍继续。区间 [pp+1, t-1] 加 1，终点 t 减 1；前缀累计
                // 大于 0 表示该位置落在可跳过区域内。回跳和外跳目标不计，它们不构成
                // 跳过仍继续循环。
                //
                // if-else 布局中，else 体 B 会被 then 尾的无条件 JUMP 结构性跳过。
                // B 内的定值位于 MATCH 的 else 目标标号处，区间 [pp+1, t-1] 不含终点 t。
                // 只扫 BackendOpKind::Match 会漏掉 BackendOpKind::Jump，把 B 内定值误判为每轮必执行，造成同
                // 寄存器值被破坏。因此对 span 内前向 BackendOpKind::Jump 也生成 [pp+1, t-1] 差分。
                // continue 的前向形态同理；回跳的 continue 和 break 外跳目标不计。
                // over-mark 只降低利用率，方向安全。
                zz: mut = 0
                spn := b0 - t0 + 1
                while zz < spn:
                    encodeField(skp, zz * 8, 0, littleEndianField(8))
                    zz = zz + 1
                pp = t0
                while pp <= b0:
                    if backendInstructionAt(&backend.program, ist + pp).op == BackendOpKind::Match:
                        // Every CASE target is a conditional successor. Mark
                        // each forward arm entry as skippable, exactly like a
                        // BRANCH target. Over-marking only lowers register
                        // pressure, so duplicate targets are harmless.
                        mc := backendInstructionAt(&backend.program, ist + pp).third
                        ms := backendInstructionAt(&backend.program, ist + pp).second
                        mj: mut = 0
                        while mj < mc:
                            mtgt := backendCaseTargetAt(&backend.program, ms + mj)
                            mlab: int? = none
                            if mtgt >= 0 && mtgt < backendInstructionCount(&backend.program):
                                if backendInstructionAt(&backend.program, mtgt).op == BackendOpKind::Label:
                                    mlab = backendInstructionAt(&backend.program, mtgt).first
                            if mlab != none:
                                mtOpt := labelPosOf(x86RequiredVar(mlab), labId, labPs, ln)
                                if mtOpt != none:
                                    mt := x86RequiredVar(mtOpt)
                                    if mt > pp && mt <= b0:
                                        encodeField(skp, (pp + 1 - t0) * 8, decodeField(skp, (pp + 1 - t0) * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
                                        encodeField(skp, (mt - t0) * 8, decodeField(skp, (mt - t0) * 8, signedLittleEndianField(8)) - 1, littleEndianField(8))
                            mj = mj + 1
                    else if backendInstructionAt(&backend.program, ist + pp).op == BackendOpKind::Jump:
                        t1Opt := labelPosOf(backendInstructionAt(&backend.program, ist + pp).first, labId, labPs, ln)
                        if t1Opt != none:
                            t1 := x86RequiredVar(t1Opt)
                            if t1 > pp && t1 <= b0:
                                encodeField(skp, (pp + 1 - t0) * 8, decodeField(skp, (pp + 1 - t0) * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
                                encodeField(skp, (t1 - t0) * 8, decodeField(skp, (t1 - t0) * 8, signedLittleEndianField(8)) - 1, littleEndianField(8))
                    pp = pp + 1
                // 前缀累计：skp[p−t0] > 0 ⟺ 位置 p 可被某条件分支跳过
                acc: mut = 0
                pp = t0
                while pp <= b0:
                    acc = acc + decodeField(skp, (pp - t0) * 8, signedLittleEndianField(8))
                    if acc != 0:
                        encodeField(skp, (pp - t0) * 8, 1, littleEndianField(8))
                    else:
                        encodeField(skp, (pp - t0) * 8, 0, littleEndianField(8))
                    pp = pp + 1
                // state 1 表示首引用是定值。若定值点可被跳过，则是条件定值，每轮
                // 未必刷新，旧值跨回边存活，标记为携带，窗口扩至整函数。
                iz = 0
                while iz < vc:
                    if decodeField(st, iz * 8, signedLittleEndianField(8)) == 1:
                        dd := decodeField(stDef, iz * 8, signedLittleEndianField(8))
                        if dd >= t0 && decodeField(skp, (dd - t0) * 8, signedLittleEndianField(8)) != 0:
                            encodeField(car, iz * 8, 1, littleEndianField(8))
                    iz = iz + 1
        // ── 阶段 3：候选构建（窗口 = [first_ref,last_ref] + 上下文修正）──
        varAsg : string, mut = alloc(vc * 8)  // 终分配：函数内 var 到物理 reg
        candSt : string, mut = alloc(vc * 8)
        candEn : string, mut = alloc(vc * 8)
        candLv : string, mut = alloc(vc * 8)
        lv: mut = 0
        while lv < vc:
            encodeField(varAsg, lv * 8, -1, littleEndianField(8))
            lv = lv + 1
        cc: mut = 0
        lv = 0
        while lv < vc:
            gv := vs + lv
            f := corearchLiveFirst(&backend.program, fi, gv)
            l := corearchLiveLast(&backend.program, fi, gv)
            if f < 0 || l <= f:
                lv = lv + 1
                next
            // 未用 / 单指令引用
            ty := backendVarTypeKind(&backend.program, gv)
            if backendVarTypeKind(&backend.program, gv) == BackendTypeKind::Dex || backendVarTypeKind(&backend.program, gv) == BackendTypeKind::DexS || backendVarTypeKind(&backend.program, gv) == BackendTypeKind::Dyn || backendVarTypeKind(&backend.program, gv) == BackendTypeKind::Unit:
                lv = lv + 1
                next
            if decodeField(hazConst, lv * 8, signedLittleEndianField(8)) != 0 || decodeField(hazRef, lv * 8, signedLittleEndianField(8)) != 0 || decodeField(hazI2f, lv * 8, signedLittleEndianField(8)) != 0 || decodeField(hazDyn, lv * 8, signedLittleEndianField(8)) != 0 || decodeField(hazDex, lv * 8, signedLittleEndianField(8)) != 0:
                lv = lv + 1
                next
            st: mut = f
            en: mut = l
            if lv < pc:
                st = 0
            // 参数入口装载，窗口自函数头
            if decodeField(car, lv * 8, signedLittleEndianField(8)) != 0:
                st = 0
                en = ic - 1
            // 携带值，扩至整函数
            encodeField(candSt, cc * 8, st, littleEndianField(8))
            encodeField(candEn, cc * 8, en, littleEndianField(8))
            encodeField(candLv, cc * 8, lv, littleEndianField(8))
            cc = cc + 1
            lv = lv + 1
        // 候选按 (start, lv) 稳定升序（插入排序；起点 = 指令位置，C ≤ vc 小集）
        ci2: mut = 1
        for ci2 in 0..cc:
            ks := decodeField(candSt, ci2 * 8, signedLittleEndianField(8))
            kl := decodeField(candLv, ci2 * 8, signedLittleEndianField(8))
            ke := decodeField(candEn, ci2 * 8, signedLittleEndianField(8))
            jj: mut = ci2
            while jj > 0:
                pj := jj - 1
                ps := decodeField(candSt, pj * 8, signedLittleEndianField(8))
                pl := decodeField(candLv, pj * 8, signedLittleEndianField(8))
                if ps < ks || (ps == ks && pl < kl):
                    break
                encodeField(candSt, jj * 8, ps, littleEndianField(8))
                encodeField(candEn, jj * 8, decodeField(candEn, pj * 8, signedLittleEndianField(8)), littleEndianField(8))
                encodeField(candLv, jj * 8, pl, littleEndianField(8))
                jj = jj - 1
            encodeField(candSt, jj * 8, ks, littleEndianField(8))
            encodeField(candEn, jj * 8, ke, littleEndianField(8))
            encodeField(candLv, jj * 8, kl, littleEndianField(8))
        // ── 阶段 4：上下文贪心（共享 CAG 核心）──
        // 候选窗口已由阶段 3 的上下文修正确定；这里只做位置扫描。IR 分配器
        // 没有 pin，也不启用驱逐：超过 5 个共存条目留在栈上，与既有行为一致。
        // 区域深度和使用次数尚未接入，CAG 退化为区间序 First Fit
        // （regalloc-cache-mapping.md 第 5 节：CFG 退化情形等于 First Fit）。
        ca := cag_new(vc, MAX_REGS)
        for rk in 0..MAX_REGS:
            ca.reg(rk, decodeField(regPhys, rk * 8, signedLittleEndianField(8)), CAG_REG_CALLEE)
        for rci in 0..cc:
            lvv := decodeField(candLv, rci * 8, signedLittleEndianField(8))
            ca.cand(lvv, decodeField(candSt, rci * 8, signedLittleEndianField(8)), decodeField(candEn, rci * 8, signedLittleEndianField(8)))
            us: mut = decodeField(varUses, lvv * 8, signedLittleEndianField(8))
            if us < 1:
                us = 1
            // Unit region depth: the IR candidate window is already the
            // context-adjusted live interval. No remat method is available.
            ca.context(lvv, us, 1, -1, 1, 1)
        ca.allow_eviction(1)
        ca.run()
        lv = 0
        while lv < vc:
            ra := ca.assigned(lv)
            if ra >= 0:
                encodeField(varAsg, lv * 8, ra, littleEndianField(8))
            lv = lv + 1
        // ── 阶段 5：终分配写 g_opt_meta ──
        // 块格式见 backend_arrays.cr 的 OPT_META_* 常量与访问器。
        // 每块最多 5 对，data_len = 4 + n*8 <= 44；ccr 加载器校验
        // md_len <= STRIDE-8。分配对数超过 5 时按 5 切块。reader 和
        // get_reg_for_var 扫描所有块，首匹配生效；同一 var 恒在同一块内有一对。
        rc: mut = 0
        lv = 0
        while lv < vc:
            if decodeField(varAsg, lv * 8, signedLittleEndianField(8)) >= 0:
                rc = rc + 1
            lv = lv + 1
        if rc > 0:
            // 预收集已分配 var（函数内下标），切块时按序取
            asgLv : string, mut = alloc(rc * 8)
            ai: mut = 0
            lv = 0
            for lv in 0..vc:
                if decodeField(varAsg, lv * 8, signedLittleEndianField(8)) >= 0:
                    encodeField(asgLv, ai * 8, lv, littleEndianField(8))
                    ai = ai + 1
            pb: mut = 0
            while pb < rc:
                nIn: mut = rc - pb
                if nIn > 5:
                    nIn = 5
                ei: mut = backend.optMetaCount
                growOptMeta(backend, ei + 1)
                encodeField(backend.optMeta, optMetaBlockOffset(ei), OPT_KEY_REG_ASSIGN, littleEndianField(4))
                optMetaSetDataLength(backend, ei, 4 + nIn * 8)
                optMetaSetCount(backend, ei, nIn)
                for pi in 0..nIn:
                    lvp := decodeField(asgLv, (pb + pi) * 8, signedLittleEndianField(8))
                    optMetaSetPairVar(backend, ei, pi, vs + lvp)
                    optMetaSetPairReg(backend, ei, pi, decodeField(varAsg, lvp * 8, signedLittleEndianField(8)))
                backend.optMetaCount = ei + 1
                pb = pb + nIn
            // 阶段 5 尾：写位置登记表。g_opt_meta 是发射路径私有结构，由 instr.cr
            // get_reg_for_var 消费；判定逻辑读取 kern_loc_assign 写入的登记表。每个
            // g_opt_meta 写点都必须成对登记。分配粒度是 var 级单位置，因此同一 var
            // 的全部版本条目登记同一个 loc：对每个已分配 var vw，遍历
            // [entry_start(fi), entry_start + entry_count) 中 backendEntryVar(e) == vw 的条目，
            // 调用 kern_loc_assign。这与判定侧 meta_reg_for_var 的投影语义等价。
            // 分配器将来升到条目级时按条目登记，判定零改动。
            es := corearchEntryStart(&backend.program, fi)
            ec := corearchEntryCount(&backend.program, fi)
            ai = 0
            for ai in 0..rc:
                lvp := decodeField(asgLv, ai * 8, signedLittleEndianField(8))
                vw := vs + lvp
                rn := decodeField(varAsg, lvp * 8, signedLittleEndianField(8))
                ej: mut = 0
                while ej < ec:
                    e := es + ej
                    if corearchEntryVariableAt(&backend.program, e) == vw:
                        kernelLocationAssign(backend, e, rn)
                    ej = ej + 1
        fi = fi + 1
    regMapBuild(backend, )

