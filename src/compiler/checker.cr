// === checker.cr ===
// Two-pass name resolver and type checker for the flat AST.
// Pass 1 collects function, struct, global, and interface declarations.
// Pass 2 resolves names and checks function bodies.
//
// Type judgment has three results:
//   1: holds
//   0: does not hold
//   -1: cannot decide, because the budget is exhausted or a type rule is not
//       implemented. Callers must not treat -1 as 0 or 1.

// --- Type table ---
// 每条记录 3 个整数：kind、data、extra。每条记录 24 字节。布局常量 ESZ_TYPE_ROW 和
// OFF_TR_* 在 globals.cr 单源，与 TYPE 段序列化和 dump 共用。

fn alloc_type(kind: int, data: int, extra: int) -> int:
    idx: mut = g_type_count
    grow_types(idx + 1)
    encodeField(g_types, idx * ESZ_TYPE_ROW + OFF_TR_KIND, kind, littleEndianField(8))
    encodeField(g_types, idx * ESZ_TYPE_ROW + OFF_TR_DATA, data, littleEndianField(8))
    encodeField(g_types, idx * ESZ_TYPE_ROW + OFF_TR_EXTRA, extra, littleEndianField(8))
    g_type_count = idx + 1
    return idx

// ─── 同名 TYP_NAMED 建表去重 ───
// 每个命名类型在表中只有一行。所有生产分配点都走 alloc_named_type；alloc_type 仍是
// 裸分配器，只负责写一行。
//
// 侧表 g_named_dedup 使用 16 字节的 {name_idx, ti} 条目和开放寻址线性探测。键是 name_idx，
// extra 恒为 0，不进入键。读取方通过 get_type_data(ti) 取名字，因此按名字归一行不改变读取。
//
// 三条不变量缺一即可能挂死：
//  1. 装填因子检查在探测前检查：(count + 1) * 2 >= cap 时重建扩容。表满且键不存在时，
//   开放寻址不会遇到空槽。count 只增不减，恒等于占用槽数。
//  2. 重建时重放既有条目，count 随重放重算；重放走 named_dedup_probe，不经过检查，
//   避免重放再次触发扩容。
//  3. 回写前重新探测。探测与回写之间若有插入或扩容，先前槽位即失效。当前路径不可达，
//   保留为契约。
NAMED_DEDUP_INIT_CAP : int = 1024

fn named_dedup_init():
    if g_named_dedup_cap <= 0:
        nc: mut = NAMED_DEDUP_INIT_CAP
        nb := alloc(nc * 16)
        i: mut = 0
        loop:
            if i >= nc:
                break
            encodeField(nb, i * 16, -1, littleEndianField(8))
            i = i + 1
        g_named_dedup = nb
        g_named_dedup_cap = nc
        g_named_dedup_count = 0

// 类型表重置后，记录编号范围作废，侧表必须一起作废。cap 置 0 后下次使用时惰性重建。
//
// 这不是可选防御。reset_frontend_state 会清 g_type_count，但不碰本侧表；LSP 每个请求都走
// reset_frontend_state -> check_all，而 check_all 首行调用 init_types。字符串表不清，
// 名字下标跨请求稳定，陈旧的 name -> ti 必然命中，返回上一请求的行号。
fn named_dedup_reset():
    g_named_dedup_cap = 0
    g_named_dedup_count = 0

// 无检查探测（只可在扩容检查之后调用；重建重放借道这里，不经检查 = 防递归）：
// 命中 -> 该键所在槽；未命中 -> 空槽（不插入）。形态 = sh_map_find_nogrow（槽位变量
// `slot` + break + 尾 return；函数体不以无 break 的 loop 收尾，自托管 checker 对该形态
// 有 TF01 误报）。
fn named_dedup_probe(name_idx: int) -> int:
    cap := g_named_dedup_cap
    p: mut = tt_mod(name_idx, cap)
    slot: mut = -1
    loop:
        k := decodeField(g_named_dedup, p * 16, signedLittleEndianField(8))
        if k < 0:
            slot = p
            break
        if k == name_idx:
            slot = p
            break
        p = p + 1
        if p >= cap:
            p = 0
    return slot

// 扩容 = 重建 + 重放既有条目（sh_map_rehash / 引擎 grow_tt_index 同式）；计数随重放重算。
fn named_dedup_rehash():
    old := g_named_dedup
    old_cap := g_named_dedup_cap
    nc: mut = old_cap * 2
    if nc < NAMED_DEDUP_INIT_CAP:
        nc = NAMED_DEDUP_INIT_CAP
    nb := alloc(nc * 16)
    i: mut = 0
    loop:
        if i >= nc:
            break
        encodeField(nb, i * 16, -1, littleEndianField(8))
        i = i + 1
    g_named_dedup = nb
    g_named_dedup_cap = nc
    g_named_dedup_count = 0
    j: mut = 0
    loop:
        if j >= old_cap:
            break
        k := decodeField(old, j * 16, signedLittleEndianField(8))
        if k >= 0:
            s := named_dedup_probe(k)
            encodeField(g_named_dedup, s * 16, k, littleEndianField(8))
            encodeField(g_named_dedup, s * 16 + 8, decodeField(old, j * 16 + 8, signedLittleEndianField(8)), littleEndianField(8))
            g_named_dedup_count = g_named_dedup_count + 1
        j = j + 1

// 槽位（含装填因子检查 + 重建重放）：命中 -> 该键所在槽；未命中 -> 空槽（不插入）。
fn named_dedup_slot(name_idx: int) -> int:
    named_dedup_init()
    if (g_named_dedup_count + 1) * 2 >= g_named_dedup_cap:
        named_dedup_rehash()
    return named_dedup_probe(name_idx)

// 同名 TYP_NAMED 归一行。命中返回既有行，未命中时分配并登记。
// 键域契约：name_idx >= 0，-1 是空槽哨兵。负键不进侧表，退化为裸分配；否则负键与空槽
// 同形，会把空槽读成命中并返回未初始化 value 槽的任意 ti。alloc 是 bump 分配且不置零，
// 该值不是固定的，会导致类型错误且不报错。
// 当前生产调用点的实参都是名字下标（str_intern、si_name、ei_name、类型节点的 ast_int_val）
// 且大于等于 0，该分支是防御路径。
// `alloc_at` returns *mut int: declarative placement declares writable storage,
// and writes must not rely on the retired "read-only pointer is silently
// writable" behavior. The row is allocated lazily so programs that never use
// declarative placement keep the exact type/string table of the baseline.
fn alloc_at_ptr_ti() -> int:
    if g_alloc_at_ptr_ti < 0:
        g_alloc_at_ptr_ti = alloc_type(TYP_PTR, TI_INT, ptr_extra(0, 1))
    return g_alloc_at_ptr_ti

// `allocat(ID)` pointer rows. read_only -> *int, read_write -> *mut int.
// Both are tracked: allocat establishes a provenance root, so access does not
// need `unsafe` (unlike a free pointer built from an integer address).
fn allocat_ptr_ti(rw: int) -> int:
    if rw != 0:
        if g_allocat_ptr_rw_ti < 0:
            g_allocat_ptr_rw_ti = alloc_type(TYP_PTR, TI_INT, ptr_extra(0, 1))
        return g_allocat_ptr_rw_ti
    if g_allocat_ptr_ro_ti < 0:
        g_allocat_ptr_ro_ti = alloc_type(TYP_PTR, TI_INT, ptr_extra(0, 0))
    return g_allocat_ptr_ro_ti

// Resolve the single logical-region argument of `allocat(ID)`. The argument is
// an identifier (or string literal), not an expression: it must not be
// evaluated as a variable. Returns the region row, or -1 after a diagnostic.
fn allocat_region_of_call(node: int, first_arg: int, arg_count: int) -> int:
    if arg_count != 1 || first_arg < 0:
        check_error(EC_TK_SIZE_TYPE, "allocat requires exactly one logical region identifier", ast_line(node), ast_col(node))
        return -1
    a := ast_a(first_arg)
    ni: mut = -1
    if a >= 0 && ast_kind(a) == EXPR_IDENT:
        ni = ast_int_val(a)
    else if a >= 0 && ast_kind(a) == EXPR_STRING:
        ni = ast_int_val(a)
    if ni < 0:
        check_error(EC_TK_SIZE_TYPE, "allocat requires a logical region identifier", ast_line(node), ast_col(node))
        return -1
    ri := platform_region_find(ni)
    if ri < 0:
        if g_plat_config_found == 0:
            check_error(EC_N_UNDEFINED, "allocat requires an explicit platform configuration (Core.toml [regions.<ID>])", ast_line(node), ast_col(node))
        else:
            check_error(EC_N_UNDEFINED, "Undefined platform region '" + istr_get(ni) + "'", ast_line(node), ast_col(node))
        return -1
    if platform_region_access(ri) == 3:
        check_error(EC_TK_SIZE_TYPE, "Invalid platform region configuration for '" + istr_get(ni) + "' (base/capacity/access)", ast_line(node), ast_col(node))
        return -1
    return ri

fn alloc_named_type(name_idx: int) -> int:
    if name_idx < 0:
        return alloc_type(TYP_NAMED, name_idx, 0)
    slot := named_dedup_slot(name_idx)
    if decodeField(g_named_dedup, slot * 16, signedLittleEndianField(8)) == name_idx:
        return decodeField(g_named_dedup, slot * 16 + 8, signedLittleEndianField(8))
    ti: mut = alloc_type(TYP_NAMED, name_idx, 0)
    // 回写前重探（见文件头注3）
    slot2 := named_dedup_slot(name_idx)
    if decodeField(g_named_dedup, slot2 * 16, signedLittleEndianField(8)) == name_idx:
        // 防御（当前不可达）：既有登记优先 -> 本次刚分配的行成为未引用行（不写侧表、不计数）。
        // 反例写法（无条件写 slot2）会覆盖活跃条目 = 丢登记。
        return decodeField(g_named_dedup, slot2 * 16 + 8, signedLittleEndianField(8))
    encodeField(g_named_dedup, slot2 * 16, name_idx, littleEndianField(8))
    encodeField(g_named_dedup, slot2 * 16 + 8, ti, littleEndianField(8))
    g_named_dedup_count = g_named_dedup_count + 1
    return ti

// ─── Function/graph signatures ───
// Function types are TYP_NAMED rows whose name is a canonical signature key.
// This keeps `.ccr` serialization on the existing named-row path and avoids a
// new TYP_* kind. Signatures are checker-only; graph composition never becomes
// a runtime function value.
fn grow_fn_sigs(needed: int):
    if needed < g_fn_sig_cap:
        return
    nc: mut = g_fn_sig_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * G_FN_SIG_REC * 8)
    byteCopy(g_fn_sig_ti, 0, nb, 0, g_fn_sig_cap * G_FN_SIG_REC * 8)
    g_fn_sig_ti = nb
    g_fn_sig_cap = nc

fn fn_sig_hash_rebuild():
    ncap: mut = 64
    if g_fn_sig_count * 2 > ncap:
        ncap = g_fn_sig_count * 2
    heads := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(heads, i * 8, -1, littleEndianField(8))
        i = i + 1
    nexts := alloc((g_fn_sig_count + 1) * 8)
    i = g_fn_sig_count - 1
    loop:
        if i < 0:
            break
        ti := decodeField(g_fn_sig_ti, i * G_FN_SIG_REC, signedLittleEndianField(8))
        b := bitAnd(ti, ncap - 1)
        encodeField(nexts, i * 8, decodeField(heads, b * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(heads, b * 8, i, littleEndianField(8))
        i = i - 1
    g_fn_sig_hash = heads
    g_fn_sig_next = nexts
    g_fn_sig_hash_cap = ncap
    g_fn_sig_indexed = g_fn_sig_count

fn fn_sig_find(ti: int) -> int:
    if g_fn_sig_count == 0:
        return -1
    if g_fn_sig_hash_cap == 0 || g_fn_sig_indexed != g_fn_sig_count:
        fn_sig_hash_rebuild()
    b := bitAnd(ti, g_fn_sig_hash_cap - 1)
    i := decodeField(g_fn_sig_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if decodeField(g_fn_sig_ti, i * G_FN_SIG_REC, signedLittleEndianField(8)) == ti:
            return i
        i = decodeField(g_fn_sig_next, i * 8, signedLittleEndianField(8))
    return -1

fn is_fn_ti(ti: int) -> bool:
    return fn_sig_find(ti) >= 0

// Structural equality for graph signatures. Function rows are synthetic named
// rows, so they must not be sent through the named-type engine bridge.
fn graph_type_equal(a: int, b: int) -> bool:
    fa := is_fn_ti(a)
    fb := is_fn_ti(b)
    if fa || fb:
        if !(fa && fb):
            return false
        if fn_sig_param_count(a) != fn_sig_param_count(b):
            return false
        i: mut = 0
        loop:
            if i >= fn_sig_param_count(a):
                break
            if !graph_type_equal(fn_sig_param_ti(a, i), fn_sig_param_ti(b, i)):
                return false
            i = i + 1
        return graph_type_equal(fn_sig_ret_ti(a), fn_sig_ret_ti(b))
    return type_equal(a, b)

fn fn_sig_ret_ti(ti: int) -> int:
    row := fn_sig_find(ti)
    if row < 0:
        return TI_UNIT
    return decodeField(g_fn_sig_ti, row * G_FN_SIG_REC + 8, signedLittleEndianField(8))

fn fn_sig_param_count(ti: int) -> int:
    row := fn_sig_find(ti)
    if row < 0:
        return 0
    return decodeField(g_fn_sig_ti, row * G_FN_SIG_REC + 16, signedLittleEndianField(8))

fn fn_sig_param_ti(ti: int, i: int) -> int:
    row := fn_sig_find(ti)
    if row < 0:
        return TI_UNIT
    return decodeField(g_fn_sig_ti, row * G_FN_SIG_REC + 24 + i * 8, signedLittleEndianField(8))

fn fn_sig_key(params: string, pc: int, ret_ti: int) -> string:
    key: string, mut = "fn("
    i: mut = 0
    loop:
        if i >= pc:
            break
        if i > 0:
            key = key + ", "
        key = key + type_display(decodeField(params, i * 8, signedLittleEndianField(8)))
        i = i + 1
    key = key + ") -> " + type_display(ret_ti)
    return key

// Resolve the signature of a top-level function declaration. Returns -1 for
// extern/method/flow declarations and for generic functions (not supported as
// graph references in this version).
fn fn_sig_of_func(func_ni: int) -> int:
    if func_ni < 0 || func_ni >= g_func_count:
        return -1
    fn_node := fi_ast_node(func_ni)
    if ast_kind(fn_node) != EXPR_FN:
        return -1
    if fi_generic_count(func_ni) > 0:
        return -1
    pc := ast_c(fn_node)
    if pc > G_FN_SIG_MAX_PARAMS:
        return -1
    params := alloc((pc + 1) * 8)
    pi: mut = 0
    pn: mut = ast_b(fn_node)
    loop:
        if pi >= pc || pn < 0:
            break
        if ast_kind(pn) == EXPR_PARAM:
            if ast_int_val(pn) != 0:
                return -1
            tn := ast_data(pn)
            ti: mut = TI_UNIT
            if tn >= 0:
                ti = res_call_type(tn, func_ni)
            else:
                ti = ty_code_to_ti(ast_type_val(pn))
            encodeField(params, pi * 8, ti, littleEndianField(8))
            pi = pi + 1
        pn = pn + 1
    if pi != pc:
        return -1
    ret_ti: mut = TI_UNIT
    rt_node := ast_type_val(fn_node)
    if rt_node > 0 && ast_kind(rt_node) != 0:
        ret_ti = res_call_type(rt_node, func_ni)
    else:
        rr: mut = -2
        if func_ni < g_func_ret_count:
            rr = decodeField(g_func_ret_ti, func_ni * 8, signedLittleEndianField(8))
        if rr != -2 && rr >= 0:
            ret_ti = rr
        else:
            ret_ti = ty_code_to_ti(fi_return_type(func_ni))
    if get_type_kind(ret_ti) == TYP_GENERIC_PARAM:
        return -1
    return fn_type_ti(params, pc, ret_ti)

// Build (or reuse) the type row for a function signature.
fn fn_type_ti(params: string, pc: int, ret_ti: int) -> int:
    key := fn_sig_key(params, pc, ret_ti)
    ni := str_intern(key)
    ti := alloc_named_type(ni)
    row := fn_sig_find(ti)
    if row >= 0:
        return ti
    grow_fn_sigs(g_fn_sig_count + 1)
    base := g_fn_sig_count * G_FN_SIG_REC
    encodeField(g_fn_sig_ti, base, ti, littleEndianField(8))
    encodeField(g_fn_sig_ti, base + 8, ret_ti, littleEndianField(8))
    encodeField(g_fn_sig_ti, base + 16, pc, littleEndianField(8))
    i: mut = 0
    loop:
        if i >= pc || i >= G_FN_SIG_MAX_PARAMS:
            break
        encodeField(g_fn_sig_ti, base + 24 + i * 8, decodeField(params, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        i = i + 1
    if g_fn_sig_hash_cap == 0 || (g_fn_sig_count + 1) * 2 > g_fn_sig_hash_cap:
        g_fn_sig_count = g_fn_sig_count + 1
        fn_sig_hash_rebuild()
    else:
        idx := g_fn_sig_count
        b := bitAnd(ti, g_fn_sig_hash_cap - 1)
        encodeField(g_fn_sig_next, idx * 8, decodeField(g_fn_sig_hash, b * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(g_fn_sig_hash, b * 8, idx, littleEndianField(8))
        g_fn_sig_count = g_fn_sig_count + 1
        g_fn_sig_indexed = g_fn_sig_count
    return ti

// 自测用（type_selftest.cr）：该名字当前在类型表里占的记录数（恒 0/1；0 = 尚未分配）。
fn named_dedup_rows(name_idx: int) -> int:
    n: mut = 0
    i: mut = 0
    loop:
        if i >= g_type_count:
            break
        if get_type_kind(i) == TYP_NAMED && get_type_data(i) == name_idx:
            n = n + 1
        i = i + 1
    return n

// ─── 侧表与 res_type_node 的管线内断言（--verify-named-dedup）───
// 只读检查，不修改类型表、侧表或符号表。返回不一致条数，0 表示全部通过。
//  1. 类型表到侧表：每条 TYP_NAMED 记录按名字查侧表必须命中并回指本条记录。回指不一致说明
//   有生产点绕过侧表，另建了同名行。
//  2. 侧表到类型表：每条登记必须指向 kind=TYP_NAMED 且名字相符的合法行，并且该名字在
//   类型表中恰好一行。
//  3. 读取路径：AST 中每个解析为已注册命名类型的 EXPR_IDENT 节点，res_type_node 的返回值
//   必须等于侧表命中的 ti。该断言覆盖 SYM_TYPE 注册行和惰性 alloc_named_type 两条出口。
// 该函数只在 --verify-named-dedup 下调用，默认路径不执行。第 3 条的 find_gsym 是倒序
// 线性扫描，语料越大越慢。
fn named_dedup_verify() -> int:
    bad: mut = 0            // 不一致条数（返回）
    named_rows: mut = 0     // 断言 1 覆盖的 TYP_NAMED 记录数
    ident_checked: mut = 0  // 断言 3 覆盖的类型名引用节点数
    // 1. 类型表到侧表
    ti: mut = 0
    loop:
        if ti >= g_type_count:
            break
        if get_type_kind(ti) == TYP_NAMED:
            named_rows = named_rows + 1
            ni := get_type_data(ti)
            slot := named_dedup_slot(ni)
            if decodeField(g_named_dedup, slot * 16, signedLittleEndianField(8)) != ni:
                bad = bad + 1
            else if decodeField(g_named_dedup, slot * 16 + 8, signedLittleEndianField(8)) != ti:
                bad = bad + 1
        ti = ti + 1
    // 2. 侧表到类型表，并检查唯一性
    e: mut = 0
    loop:
        if e >= g_named_dedup_cap:
            break
        ni2: mut = decodeField(g_named_dedup, e * 16, signedLittleEndianField(8))
        if ni2 >= 0:
            ti2 := decodeField(g_named_dedup, e * 16 + 8, signedLittleEndianField(8))
            if get_type_kind(ti2) != TYP_NAMED:
                bad = bad + 1
            else if get_type_data(ti2) != ni2:
                bad = bad + 1
            if named_dedup_rows(ni2) != 1:
                bad = bad + 1
        e = e + 1
    // 3. 读取路径：EXPR_IDENT 类型名引用的 res_type_node 必须落回侧表同一行
    ai: mut = 0
    loop:
        if ai >= g_ast_count:
            break
        if ast_kind(ai) == EXPR_IDENT:
            ni3 := ast_int_val(ai)
            si := find_gsym_kind(ni3, SYM_TYPE)
            if si >= 0 && sym_kind(si) == SYM_TYPE:
                sti := sym_type(si)
                // 泛型形参也 def_sym 为 SYM_TYPE，但其行 kind = TYP_GENERIC_PARAM（不经侧表）
                if get_type_kind(sti) == TYP_NAMED:
                    ident_checked = ident_checked + 1
                    slot3 := named_dedup_slot(ni3)
                    if decodeField(g_named_dedup, slot3 * 16, signedLittleEndianField(8)) != ni3:
                        bad = bad + 1
                    else if decodeField(g_named_dedup, slot3 * 16 + 8, signedLittleEndianField(8)) != res_type_node(ai):
                        bad = bad + 1
        ai = ai + 1
    print("[named-dedup] named_rows=")
    print(intStr(named_rows))
    print(" ident_checks=")
    print(intStr(ident_checked))
    print(" mismatches=")
    println(intStr(bad))
    return bad

fn init_types():
    g_type_count = 0
    g_fn_sig_count = 0
    g_fn_graph_seq = 0
    g_lambda_capture_active = 0
    g_lambda_param_count = 0
    g_alloc_at_ptr_ti = -1
    g_allocat_ptr_ro_ti = -1
    g_allocat_ptr_rw_ti = -1
    named_dedup_reset()   // 类型表重置 -> 侧表随之作废（陈旧 name->ti 不得跨重置复用）
    // 约束诊断去重侧表同理作废（键含 AST 节点下标：跨编译期复用会漏报/误报）
    gen_constr_seen_reset()
    // 桥接缓存 ti->term 必须一起作废。判定路径无条件调用 sh_term_of_ti，长驻进程
    // （corelsp 每请求 init_types）复用记录编号时会命中陈旧的 ti->term，把两个不同类型判等，
    // 造成漏报且不报错。
    sh_map_reset()
    // 展开层缓存 ti->展开项同理作废。记录编号范围复用后，陈旧命中会把上一请求的类型结构安到
    // 当前记录上。
    sh_unf_map_reset()
    // 判定不可进行时报 ICE04 并终止编译。诊断在产生它的那次编译里出现，不跨请求累积。
    // 单槽化建项失败位与类型表记录编号范围同生命周期，只对当前编译期有意义。
    g_tk_face_fail = 0
    alloc_type(TYP_BASE, TY_INT, 0)     // TI_INT = 0
    alloc_type(TYP_BASE, TY_DEX, 0)   // TI_DEX = 1
    alloc_type(TYP_BASE, TY_BOOL, 0)    // TI_BOOL = 2
    alloc_type(TYP_BASE, TY_STRING, 0)  // TI_STR = 3
    alloc_type(TYP_BASE, TY_UNIT, 0)    // TI_UNIT = 4
    alloc_type(TYP_BASE, TY_NEVER, 0)   // TI_NEVER = 5
    alloc_type(TYP_BASE, TY_CHAR, 0)    // TI_CHAR = 6
    alloc_type(TYP_DYN, 0, 0)           // TI_DYN = 7
    // TI_DEX_S = 8 占位表项：TI_DEX_S 是 dex 定点精确形式（缩放整数）
    // 的 IR 变量类型哨兵，值恰为 8，曾与"首个动态分配类型下标"碰撞，@sizeOf/@alignOf/
    // is_ptr_var 的哨兵检查对首个真实类型误触发。占住下标 8 后用户类型从 9 起，
    // 检查永不再命中真实类型（TI_DEX_S 本身仍不查类型表，见 ir_gen.cr 注释）。
    alloc_type(TYP_BASE, TY_DEX_S, 0)   // TI_DEX_S = 8 占位
    // 本质条目表（iface_registry.cr），静态数据（AK_*/TI_* 常量 + -1/0 +
    // 起的注册名 ni），不 alloc 类型表记录、不缓存本函数刚分配的记录编号，因此重复调用
    // 无副作用（长驻进程每请求一次）。
    // 位置 = 9 行原生 alloc 之后（表内容不依赖类型表，此处仅为随类型表生命周期初始化）。
    iface_registry_init()
    // 六形状名字生产注册表（sequence/sequence_ro/
    // sequence_rw/indexable/iterable/product -> sh_shape_*() 构造点）。无条件调用（幂等：
    // iface_shape_register 同名覆盖；reset_frontend_state 清 count 后由该调用重建），
    // 段内容 = 表本体（生产编译下恰 6 条）。详细边界见 iface_shape_builtin_init 注。
    iface_shape_builtin_init()

// Runtime builtin declarations moved to the target prelude. The checker only
// consumes g_rt_builtin_* through prelude_builtin_init and the shared table.

// Type-row readers live in dyn_arr.cr (shared with corearch so target layout
// helpers can resolve rows without a checker layer).

// ─── 常量档数组长度约束 ───
// N 不参与类型身份，身份令牌序列只含元素项，因此数组长度在 type_equal 之外单独检查。
// 本函数沿两类型的结构对应位置下钻，在数组位置比较 extra：1 = 满足，0 = 违反。
// 下钻位置是数组元素、指针元素、引用元素、切片元素、元组字段和泛型应用实参。
// 异 kind、异元数或非数组构造子不约束长度，返回 1。
// 身份判定仍负责 REF 的 mut 标记、元组元数、泛型基型行号等非长度约束；本函数只比较
// TYP_ARRAY 的 extra，不重复这些检查。
//
// 符号档未实现。动态档由 F11 侧表和 IR_BOUNDS_CHECK 在运行期检查，编译期不放行视图到
// 固定数组的转换。TYP_NAMED、TYP_GENERIC_PARAM、TYP_BASE、TYP_DYN 不下钻，递归深度等于
// 类型嵌套深度。
//
// ─── 方向规则 ───
// [T;N] <: [T]；[T] 不能赋给 [T;N]，除非能证明 len == N。参数顺序为（源，目标）：
//  源 TYP_SLICE 且目标 TYP_ARRAY -> 0，运行期长度不可证；
//  源 TYP_ARRAY 且目标 TYP_SLICE -> 1；
//  其余跨 kind -> 1，长度约束无约束，由身份判定负责。
// 所有判定点的参数顺序统一为（源，目标）。hotpatch 站点两侧都是声明，使用
// type_compat_sym 的对称核。
fn array_len_walk(ti_a: int, ti_b: int, dir: int) -> int:
    ka := get_type_kind(ti_a)
    kb := get_type_kind(ti_b)
    if ka != kb:
        if dir == 1:
            if ka == TYP_SLICE && kb == TYP_ARRAY:
                return 0
        // 视图->固定：不给放行
        return 1
    if ka == TYP_ARRAY:
        if get_type_extra(ti_a) != get_type_extra(ti_b):
            return 0
        return array_len_walk(get_type_data(ti_a), get_type_data(ti_b), dir)
    if ka == TYP_PTR || ka == TYP_REF || ka == TYP_SLICE:
        return array_len_walk(get_type_data(ti_a), get_type_data(ti_b), dir)
    if ka == TYP_TUPLE:
        fc := get_type_data(ti_a)
        if fc != get_type_data(ti_b):
            return 1
        // 字段数不同：身份判定负责
        fs1 := get_type_extra(ti_a)
        fs2 := get_type_extra(ti_b)
        fi: mut = 0
        loop:
            if fi >= fc:
                break
            if array_len_walk(decodeField(g_gen_apply_data, (fs1 + fi) * 8, signedLittleEndianField(8)), decodeField(g_gen_apply_data, (fs2 + fi) * 8, signedLittleEndianField(8)), dir) == 0:
                return 0
            fi = fi + 1
        return 1
    if ka == TYP_GENERIC_APPLY:
        if get_type_data(ti_a) != get_type_data(ti_b):
            return 1
        // 基型不同：身份判定负责
        as1 := get_type_extra(ti_a)
        as2 := get_type_extra(ti_b)
        ac1 := decodeField(g_gen_apply_data, as1 * 8, signedLittleEndianField(8))
        ac2 := decodeField(g_gen_apply_data, as2 * 8, signedLittleEndianField(8))
        if ac1 != ac2:
            return 1
        // 实参数不同：身份判定负责
        ai: mut = 0
        loop:
            if ai >= ac1:
                break
            if array_len_walk(decodeField(g_gen_apply_data, (as1 + 1 + ai) * 8, signedLittleEndianField(8)), decodeField(g_gen_apply_data, (as2 + 1 + ai) * 8, signedLittleEndianField(8)), dir) == 0:
                return 0
            ai = ai + 1
        return 1
    return 1

// 方向规则（有源/目标语义的站点）：见上参序约定注记。
fn array_len_constraint_ok(ti_a: int, ti_b: int) -> int:
    return array_len_walk(ti_a, ti_b, 1)

// 对称核用于没有源/目标方向的站点，例如 hotpatch 一致性检查，两侧都是声明。
// 跨 kind 一律无长度约束。单独保留入口，因为无方向不是有方向的特例；用方向版会让判定
// 结果依赖参数顺序，同一声明换个声明顺序就会改判。
fn array_len_constraint_sym(ti_a: int, ti_b: int) -> int:
    return array_len_walk(ti_a, ti_b, 0)

// 判定点组合：身份判等 + 常量档长度约束 + 方向规则。
// N 不参与身份，因此必须在 type_equal 之外显式检查长度和固定性，否则不匹配会通过且不报错。
// 返回 1 表示兼容；0 表示身份不匹配，使用原诊断措辞；-1 表示长度或方向约束违反，使用专属
// 措辞，错误码不变。TF01、TA01、TC02 的拒绝集合不变，只分列成因。
// 判定点统一调用 type_equal，不就地内联等价比较，避免绕过判定入口。
// 参数顺序为（源，目标），说明见 array_len_walk 上方。
// 错误哨兵。负值文件级常量在自举二进制里会读成 0，因此用函数返回表达式。
fn ti_error() -> int:
    return 0 - 2

// Whether the function currently being checked is a generic template. The
// type-engine selftest calls infer_expr directly (g_func_count may be 0), so the
// raw g_checker_current_fi index must be bounds-checked before fi_generic_count.
fn cur_fn_is_generic() -> int:
    fi: mut = g_checker_current_fi
    if fi < 0 || fi >= g_func_count:
        return 0
    return fi_generic_count(fi)

fn type_compat_strict(ti_a: int, ti_b: int) -> int:
    // never 是发散类型，与任何类型相容。以 return、break、continue、fail 收尾的路径，
    // 其类型为 never。分支合一处的 unit 对 never、int 对 never 必须放行，否则
    // 一支赋值、一支 return这类正常语句会被误报 TC02。
    //
    // 错误哨兵 ti_error() 与 TI_NEVER 分开处理：
    //   源侧是 ti_error() 时放行，避免错误值级联出第二条诊断。例如 x : int = nosuchname
    //   只报 N01，不再叠加 TA02。
    //   目标侧是 ti_error() 时不放行，目标类型取不到就是真差异，例如 undef_x = 0 仍报 TA01。
    //   源侧是 TI_NEVER 时放行：never 是底部类型，发散路径可以流入任何槽。
    //   目标侧是 TI_NEVER 时不放行：没有任何值能流入 never。`-> never` 的
    //   `return 1` 必须报 TF01，`never` 形参也不能接收普通值。
    if ti_a == ti_error():
        return 1
    if ti_b == ti_error():
        return 0
    if ti_a == TI_NEVER:
        return 1
    // Pointer permission narrowing: `*mut T` flows into `*T`; `*T` never flows
    // into `*mut T`. The address space is not part of this relation (the type
    // term deliberately treats tracked and external pointers alike), so a cast
    // or the free-pointer declaration is still the only way to change it.
    if ti_a >= 0 && ti_a < g_type_count && ti_b >= 0 && ti_b < g_type_count:
        if get_type_kind(ti_a) == TYP_PTR && get_type_kind(ti_b) == TYP_PTR:
            if type_equal(get_type_data(ti_a), get_type_data(ti_b)):
                if ptr_mut(get_type_extra(ti_a)) >= ptr_mut(get_type_extra(ti_b)):
                    return 1
    if !type_equal(ti_a, ti_b):
        // 结构兼容（§5.10）：普通关系类型按成员名称/类型比较，类型别名不创建
        // 名义身份。源记录可以比目标记录多字段（宽度子类型），目标字段必须
        // 在源里存在且类型兼容。
        if relation_structurally_compatible(ti_a, ti_b) == 1:
            return 1
        // 可选目标注入：T? = T ∪ null。裸 T 值和 None 值可以流入 T? 的槽，覆盖返回位、
        // 赋值位、实参位和字段位。type_equal 判断身份等价，不包含 int ⊆ int ∪ null，
        // 因此需要额外的子类型检查，否则 fn g() -> int? { return 5; } 会被拒绝。
        //
        // 注入只在目标 kind 为 TYP_OPTIONAL 时触发。反方向不注入：T? 值进入 T 槽时，
        // ty_sub(union, T) 返回 0，仍然拒绝。引擎返回 0 或 -1 时一律不放行。
        if get_type_kind(ti_b) == TYP_OPTIONAL:
            if ti_subsumes(ti_a, ti_b) == 1:
                return 1
        return 0
    if array_len_constraint_ok(ti_a, ti_b) == 0:
        return -1
    return 1

// ti 级包含判定（源 ⊆ 目标）：桥接后用引擎 ty_sub 取判定结果。只有 1 放行。
// 0 表示确定不包含，-1 表示未知，二者都返回 0。本入口只用于放松可选目标，未知不得放宽。
// 预算前后各复位一次，避免引擎 memo 让结果依赖预算历史。
fn ti_subsumes(src_ti: int, tgt_ti: int) -> int:
    a := sh_term_of_ti(src_ti)
    b := sh_term_of_ti(tgt_ti)
    if a < 0 || b < 0:
        return 0
    ty_budget_reset(200000)
    s := ty_sub(a, b)
    ty_budget_reset(200000)
    if s == 1:
        return 1
    return 0

// 无方向站点的组合（与 type_compat_strict 同构，仅长度约束走对称核）：hotpatch 站（1）用。
fn type_compat_sym(ti_a: int, ti_b: int) -> int:
    if !type_equal(ti_a, ti_b):
        return 0
    if array_len_constraint_sym(ti_a, ti_b) == 0:
        return -1
    return 1

// Assignment positions keep declaration identity: two distinct record
// declarations with identical fields are not assignable (legacy named-identity
// contract). Structural width compatibility applies to call/annotation
// positions via type_compat_strict.
fn type_compat_nominal_assign(ti_a: int, ti_b: int) -> int:
    // Only a *plain named relation* target keeps declaration identity. Arrays,
    // slices, pointers, optionals, tuples, dyn, solver and generic rows use the
    // ordinary strict compatibility (which includes structural rules).
    if ti_a >= 0 && ti_a < g_type_count && ti_b >= 0 && ti_b < g_type_count:
        if get_type_kind(ti_a) == TYP_NAMED && get_type_kind(ti_b) == TYP_NAMED:
            if !type_equal(ti_a, ti_b):
                return 0
    return type_compat_strict(ti_a, ti_b)

// F2 判定点诊断：verdict ≠ 1 时发码，-1（长度约束违反）用专属措辞，0 用原措辞。
fn diag_type_incompatible(verdict: int, code: int, what: string, line: int, col: int):
    if verdict == -1:
        check_error(code, "Array length constraint not satisfied", line, col)
    else:
        check_error(code, what, line, col)

// ─── 声明位点的值/注解兼容判定 ───
// 检查 let 和全局初始化器的值类型与注解类型。判定调用 type_compat_strict，参数顺序为
// （源 = 初始化值，目标 = 注解行）。局部 let 的 infer_expr 分支和 check_global_let
// 共用本函数。
//
// 豁免：
//   1. 无注解、`: .`、`: auto`，或无初值。没有契约可核。
//   2. 注解是 dyn。dyn 槽按值追踪，值的类型就是该槽的合法类型集。
//   3. 值是 never。never 既是底部类型，也用于表达式错误路径，后者需要抑制诊断级联。
//   4. 注解 kind 是 TYP_GENERIC_PARAM。声明期不可验证。
//
// 不可判（引擎 -1 或桥接缺口）由 type_equal 内部发 ICE04，本函数不回落或近似。
fn check_let_annot_compat(node: int, val_node: int, val_ti: int, ti: int):
    type_node := ast_b(node)                          // EXPR_LET: b = 注解类型节点（-1 = 无）
    if type_node < 0 || val_node < 0:
        return
    if ti == TI_DYN:
        return
    if val_ti == TI_NEVER:
        return
    if get_type_kind(ti) == TYP_GENERIC_PARAM:
        return
    // Free pointer construction: `p: *T = address` / `p: *mut T = address`.
    // The explicit pointer annotation supplies the target type and permission;
    // the integer supplies only the address value. The result is an external
    // pointer, so the ordinary dereference rule still requires `unsafe`.
    if get_type_kind(ti) == TYP_PTR && val_ti == TI_INT:
        return
    compat := type_compat_strict(val_ti, ti)
    if compat != 1:
        diag_type_incompatible(compat, EC_TA_DECL, "Variable declared as " + type_display(ti) + ", got " + type_display(val_ti), ast_line(node), ast_col(node))

// The address space of a declared pointer follows the initializer: an integer
// initializer is a free pointer (external), a pointer initializer keeps its own
// address space (tracked allocation or external address). The mutability still
// comes from the annotation, so `p: *T = q` only narrows. The marker lives on
// the type node so the IR generator resolves the same row as the checker.
fn adjust_ptr_annotation(type_node: int, ti: int, val_ti: int) -> int:
    if type_node < 0 || get_type_kind(ti) != TYP_PTR:
        return ti
    asp: mut = 0
    if val_ti == TI_INT:
        asp = 1
    else if get_type_kind(val_ti) == TYP_PTR:
        asp = ptr_asp(get_type_extra(val_ti))
    else:
        return ti
    if ast_data(type_node) != asp:
        ast_set_data(type_node, asp)
        return res_type_node(type_node)
    return ti

// 判定不可进行时直接报错并终止编译：ICE04。判定约定要求未知不得当作 0 或 1，也不得回落或近似。
// 两个出口：
//  1. 桥接缺口：sh_term_of_ti 返回 -1，该条记录无法译成类型项，例如记录编号越界或桥接未覆盖。
//  2. 引擎返回 -1：预算耗尽或未覆盖情形。
// 判定函数没有 AST 位置，诊断的 line 和 col 为 0；定位由调用点的 TA01、TF01 等诊断承担。
fn ty_indeterminate_report(kind: int, t1: int, t2: int, a: int, b: int, unc: int, exh: int):
    msg: mut = ""
    if kind == 0:
        msg = "type judgment indeterminate: no type term for type row " + intStr(t1) + " / " + intStr(t2) + " (bridge gap)"
    else:
        cause: mut = "uncovered face"
        if unc == 0 && exh != 0:
            cause = "budget exhausted"
        msg = "type judgment indeterminate: " + tt_display(a) + " vs " + tt_display(b) + " (" + cause + ")"
    check_error(EC_ICE_TY_INDET, msg, 0, 0)

// ─── 判定入口：引擎唯一权威 ───
//  1. 同一条记录快路径：t1 == t2 返回 true。该路径只省一次桥接和引擎查询，不改变结果。
//  2. 桥接：任一侧 sh_term_of_ti 返回 -1 时报 ICE04 并终止编译，判定不可进行。
//  3. 引擎判定结果：1 返回 true；0 返回 false；-1 报 ICE04 并终止编译，同时给出成因和两侧类型项。
//  4. 预算隔离：判定前后各调用一次 ty_budget_reset(200000)。引擎 memo 跨查询命中会让
//   结果依赖预算历史，判定路径不得受前次查询影响。
// 返回 false 是 bool 类型上的保守出口，不因未知放宽；它不等价于确定不等价。确定不等价由
// 引擎的 0 表示，诊断只在未知时发出。
// 本函数不比较 N。桥接的 AK_SEQUENCE 参数列表只含元素项，长度拒绝由
// array_len_constraint_ok 在 type_compat_strict 调用点承担。本函数不得引入数组 extra 比较。
fn type_equal_engine(t1: int, t2: int) -> bool:
    if t1 == t2:
        return true
    // 错误哨兵不进引擎。ti_error() 返回 -2，没有类型表记录；若放它下去，
    // `sh_term_of_ti` 回 -1 会触发 `ty_indeterminate_report`（ICE04，终止编译，fail-closed）
    // 因此任何错误值参与等价判定都会变成新诊断。此处早退 = 等价判否（且不报）。
    if t1 == ti_error() || t2 == ti_error():
        return false
    // 快路径：同一行
    a := sh_term_of_ti(t1)
    b := sh_term_of_ti(t2)
    if a < 0 || b < 0:
        ty_indeterminate_report(0, t1, t2, a, b, 0, 0)
        return false
    ty_budget_reset(200000)
    e: mut = ty_equiv(a, b)
    // 成因位须在第二次 reset 之前读（ty_budget_reset 清 g_ty_uncovered/g_ty_exhausted）
    unc := ty_uncovered()
    exh := ty_exhausted()
    ty_budget_reset(200000)                           // 判定后即复位（不影响后续查询）
    if e == 1:
        return true
    if e == 0:
        return false
    // e == -1（未知）：处理方式为不忽略、不回落，直接报错并终止编译，同时附反例。
    ty_indeterminate_report(1, t1, t2, a, b, unc, exh)
    return false

// 判定入口。单独保留函数名，调用不直接依赖引擎实现。
fn type_equal(t1: int, t2: int) -> bool:
    return type_equal_engine(t1, t2)

fn scan_for_yield(node: int) -> int:
    if node < 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_YIELD:
        return 1
    if k == EXPR_STMT || k == EXPR_RETURN || k == EXPR_UNSAFE:
        return scan_for_yield(ast_a(node))
    if k == EXPR_BLOCK:
        ss := ast_a(node)
        sc := ast_b(node)
        i: mut = 0
        loop:
            if i >= sc:
                break
            sn := decodeField(g_block_stmts, (ss + i) * 8, signedLittleEndianField(8))
            if scan_for_yield(sn) != 0:
                return 1
            i = i + 1
        return 0
    if k == EXPR_LOOP || k == EXPR_WHILE:
        return scan_for_yield(ast_a(node))
    if k == EXPR_IF:
        if scan_for_yield(ast_a(node)) != 0:
            return 1
        if scan_for_yield(ast_b(node)) != 0:
            return 1
        if ast_c(node) >= 0 && scan_for_yield(ast_c(node)) != 0:
            return 1
        return 0
    if k == EXPR_FOR:
        return scan_for_yield(ast_c(node))
    return 0

// ─── 落空分析（TF01）───
// 返回检查把块类型当作末语句类型。以无 break 的 loop 收尾的函数体不会走到函数尾，
// 其 unit 不能作为缺返回值的证据。判定保守：只认确定不能落空的形态，其余返回 0，
// 仍按 TF01 处理。真落空体不能通过，否则会接受错误且不报错。

// 循环体内是否存在直属于本循环的 break（嵌套 loop/while/for 内的 break 归内层，因此
// 在循环节点处截断、不下钻）。返回 1 亦覆盖形态未知（默认后备），未知按可能有
// break处理 = fail-closed：宁可照旧报 TF01，也不误判无 break，因此永不落空。
fn loop_body_has_break(node: int) -> int:
    if node < 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_BREAK:
        return 1
    if k == EXPR_LOOP || k == EXPR_WHILE || k == EXPR_FOR:
        return 0
    if k == EXPR_BLOCK:
        ss := ast_a(node)
        sc := ast_b(node)
        i: mut = 0
        loop:
            if i >= sc:
                break
            if loop_body_has_break(decodeField(g_block_stmts, (ss + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    if k == EXPR_IF:
        if loop_body_has_break(ast_a(node)) != 0:
            return 1
        if loop_body_has_break(ast_b(node)) != 0:
            return 1
        return loop_body_has_break(ast_c(node))
    if k == EXPR_MATCH:
        // 臂 = EXPR_ARM 列表（parser 以 arm.c 串联，尾 -1），非连续槽，勿按段扫
        if loop_body_has_break(ast_a(node)) != 0:
            return 1
        an: mut = ast_b(node)
        loop:
            if an < 0:
                break
            if loop_body_has_break(ast_b(an)) != 0:
                return 1
            an = ast_c(an)
        return 0
    if k == EXPR_ARM || k == EXPR_BINARY || k == EXPR_ASSIGN || k == EXPR_INDEX || k == EXPR_RANGE || k == EXPR_AS || k == EXPR_ARG || k == EXPR_CALL:
        if loop_body_has_break(ast_a(node)) != 0:
            return 1
        return loop_body_has_break(ast_b(node))
    if k == EXPR_ENUM_CONSTRUCTOR || k == EXPR_AT:
        // a = 名 ni（不是节点）：只下钻实参列表（b）
        return loop_body_has_break(ast_b(node))
    if k == EXPR_GO:
        // a 恒 -1、体在 b（range 形态另有 c/data）；a/b 双下钻 = 保守（go 体内 break 不漏判）
        if loop_body_has_break(ast_a(node)) != 0:
            return 1
        return loop_body_has_break(ast_b(node))
    if k == EXPR_LET:
        // a = 名 ni（不是节点）：只下钻类型（b）与值（c）
        if loop_body_has_break(ast_b(node)) != 0:
            return 1
        return loop_body_has_break(ast_c(node))
    if k == EXPR_STRUCT || k == EXPR_STRUCTPAT || k == EXPR_ENUMPAT || k == EXPR_GENERIC_APPLY:
        // 连续子节点段：首 b、个数 c（wrapper.a = 值/子模式，经 EXPR_NONE 分支承接）
        return seg_has_break(ast_b(node), ast_c(node))
    if k == EXPR_ARRAY || k == EXPR_TUPLE || k == EXPR_TUPLEPAT:
        return seg_has_break(ast_a(node), ast_b(node))
    if k == EXPR_NONE:
        // wrapper（a = 值节点）或基类型节点（a = 0）：照 monomorph 的判断依据
        if ast_a(node) >= 0 && ast_a(node) != node:
            return loop_body_has_break(ast_a(node))
        return 0
    if k == EXPR_STMT || k == EXPR_UNSAFE || k == EXPR_RETURN || k == EXPR_YIELD || k == EXPR_AWAIT || k == EXPR_TRY || k == EXPR_UNARY || k == EXPR_FIELD || k == EXPR_OPTIONAL || k == EXPR_REFTYPE || k == EXPR_PTRTYPE:
        return loop_body_has_break(ast_a(node))
    if k == EXPR_INT || k == EXPR_DEX || k == EXPR_BOOL || k == EXPR_STRING || k == EXPR_IDENT || k == EXPR_CHAR || k == EXPR_WILDCARD || k == EXPR_CONTINUE:
        return 0
    // 后备分支（含 EXPR_FN/PARAM/FLOW/EXTERN 等未枚举形态）：按可能有 break保守处理
    return 1

fn seg_has_break(first: int, count: int) -> int:
    if first < 0:
        return 0
    i: mut = 0
    loop:
        if i >= count:
            break
        n := first + i
        if n >= 0 && n < g_ast_count:
            if loop_body_has_break(n) != 0:
                return 1
        i = i + 1
    return 0

// 语句是否不能落空（走到本语句之后的代码）：1 = 确定不能，0 = 可能落空（保守默认）。
// 注意 `return` 在此不判 divergence：它虽然不能走完，但带返回值，本分析只服务
// 块末语句类型是否代表函数返回值这一问，而 return 的值类型恰是该问的被检对象（豁免它
// = 洗白真正错误，lits_copy 型）。故只认不产出值的不可落空形态：无直系 break 的 loop、
// 双分支皆不可落空且无 else 的 if、包裹层（STMT/UNSAFE/嵌套 block）。
// 登记数据：非落空体内的 return 值类型本分析不核对（checker 现模型无逐 return 核对；
// 该范围 = 既有范围，本条只把以无 break 的 loop 收尾从 TF01 误报中解放，不新增核对）。
fn stmt_cannot_fall_through(node: int) -> int:
    if node < 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_BLOCK:
        ss := ast_a(node)
        sc := ast_b(node)
        i: mut = 0
        loop:
            if i >= sc:
                break
            if stmt_cannot_fall_through(decodeField(g_block_stmts, (ss + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    if k == EXPR_LOOP:
        // 无直系 break，因此只可能从体内 return 出（loop_body_has_break 的未知 = 1 保证
        // 此处判 1 只在确定无 break 时成立）
        if loop_body_has_break(ast_a(node)) == 0:
            return 1
        return 0
    if k == EXPR_IF:
        if ast_c(node) < 0:
            return 0
        // 无 else：条件不成立即落空
        if stmt_cannot_fall_through(ast_b(node)) == 0:
            return 0
        return stmt_cannot_fall_through(ast_c(node))
    if k == EXPR_STMT || k == EXPR_UNSAFE:
        return stmt_cannot_fall_through(ast_a(node))
    return 0

// 语句是否确定发散（本层不产出值、不落到后继），含 `return`。
// 仅服务 TC02 的else 支类型是幻影判定（消费点 = infer_expr 的 EXPR_IF 合并点检查）；
// 不得用于 TF01，那里豁免 return 体会洗白真正错误（lits_copy 型），见上一条的头注。
// 保守默认 0（不确定即 0）：只认 return 族 + 包裹层（STMT/UNSAFE）+ 块内任一句确定发散。
// 未覆盖情形：以 break 或 continue 收尾的分支需要循环上下文，当前不判。
fn stmt_diverges(node: int) -> int:
    if node < 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_RETURN:
        return 1
    if k == EXPR_STMT || k == EXPR_UNSAFE:
        return stmt_diverges(ast_a(node))
    if k == EXPR_BLOCK:
        ss := ast_a(node)
        sc := ast_b(node)
        i: mut = 0
        loop:
            if i >= sc:
                break
            if stmt_diverges(decodeField(g_block_stmts, (ss + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    return 0

// --- Symbol table ---
type SymEntry = <
    name_idx: int
    kind: int
    type_idx: int
    node_idx: int
>

fn push_scope():
    grow_scope_bounds(g_scope_depth + 1)
    encodeField(g_scope_bounds, g_scope_depth * 8, g_sym_count, littleEndianField(8))
    g_scope_depth = g_scope_depth + 1

fn pop_scope():
    if g_scope_depth > 0:
        g_scope_depth = g_scope_depth - 1
        nc := decodeField(g_scope_bounds, g_scope_depth * 8, signedLittleEndianField(8))
        // Remove the popped entries from the name chains before their slots can
        // be reused. Without this a second insert at the same index would link
        // the index to itself.
        sym_name_map_pop_to(nc)
        g_sym_count = nc

fn def_sym(name_idx: int, kind: int, type_idx: int, node_idx: int):
    grow_syms(g_sym_count + 1)
    sym_set_name(g_sym_count, name_idx)
    sym_set_kind(g_sym_count, kind)
    sym_set_type(g_sym_count, type_idx)
    sym_set_node(g_sym_count, node_idx)
    // Defaults: owner unknown (same-library/legacy), not exported. Top-level
    // declaration registrations overwrite both fields.
    sym_set_owner(g_sym_count, -1)
    sym_set_pub(g_sym_count, 0)
    // Parameters, match bindings, loop variables and legacy declarations stay
    // assignable by default. EXPR_LET and top-level globals overwrite this with
    // their declared mut tag.
    sym_set_mut(g_sym_count, 1)
    g_sym_count = g_sym_count + 1
    sym_name_map_insert(g_sym_count - 1)

fn def_decl_fn_sym(name_idx: int, ti: int, node: int):
    def_sym(name_idx, SYM_FN, ti, node)
    si := g_sym_count - 1
    sym_set_owner(si, lib_of_node(node))
    sym_set_pub(si, fn_node_is_pub(node))

fn def_decl_variant_sym(name_idx: int, ti: int, enum_name: int, enum_line: int):
    def_sym(name_idx, SYM_FN, ti, -1)
    si := g_sym_count - 1
    owner := lib_of_line(enum_line)
    sym_set_owner(si, owner)
    is_pub: mut = 0
    if owner >= 0 && lib_export_find_kind(owner, enum_name, SYM_TYPE) >= 0:
        is_pub = 1
    sym_set_pub(si, is_pub)

fn def_let_sym(name_idx: int, ti: int, is_mut: int):
    def_sym(name_idx, SYM_LOCAL, ti, -1)
    sym_set_mut(g_sym_count - 1, is_mut)

fn def_decl_global_sym(name_idx: int, ti: int, node: int):
    def_sym(name_idx, SYM_GLOBAL, ti, node)
    si: mut = g_sym_count - 1
    sym_set_mut(si, ast_data(node))
    owner := lib_of_node(node)
    sym_set_owner(si, owner)
    is_pub: mut = 0
    if owner >= 0 && lib_export_find_kind(owner, name_idx, SYM_GLOBAL) >= 0:
        is_pub = 1
    sym_set_pub(si, is_pub)

fn sym_owner(si: int) -> int:
    return sym_owner_field(si)

fn sym_visible(si: int) -> int:
    if g_cur_lib < 0:
        return 1
    k := sym_kind(si)
    if (k < SYM_FN || k > SYM_SO_FN) && k != SYM_FN_ALIAS:
        return 1
    owner := sym_owner_field(si)
    if owner < 0 || owner == g_cur_lib:
        return 1
    if lib_can_import(g_cur_lib, owner) == 0:
        return 0
    return sym_pub_field(si)

fn func_owner(fi: int) -> int:
    node := fi_ast_node(fi)
    if node < 0:
        return -1
    return lib_of_node(node)

fn func_visible(fi: int) -> int:
    if fi_hidden(fi) != 0:
        return 0
    if g_cur_lib < 0:
        return 1
    node: mut = fi_ast_node(fi)
    if node < 0:
        return 1
    owner := lib_of_node(node)
    if owner < 0 || owner == g_cur_lib:
        return 1
    if lib_can_import(g_cur_lib, owner) == 0:
        return 0
    return fn_node_is_pub(node)

fn mod_func_visible(target_fni: int, name_ni: int) -> int:
    if g_cur_lib < 0:
        return 1
    owner := lib_lookup_path(file_path_by_fni(target_fni))
    if owner < 0 || owner == g_cur_lib:
        return 1
    if lib_can_import(g_cur_lib, owner) == 0:
        return 0
    return lib_export_find_kind(owner, name_ni, SYM_FN) >= 0

fn register_pub_export(name_ni: int, node: int):
    if node < 0 || fn_node_is_pub(node) == 0:
        return
    lid := lib_of_node(node)
    if lid >= 0:
        lib_export_add(lid, name_ni, SYM_FN, node)

// ── symbol name index ──
// Identifiers are resolved through find_sym/find_gsym on every expression.
// The old implementation scanned g_syms from the end for every lookup. The
// chain below stores live symbol indices newest-first, so the common case only
// walks the handful of declarations sharing one name. Dead scope entries stay
// in the chain but are skipped by the `i < g_sym_count` + name check; a reused
// slot is filtered by the same name check.
g_sym_name_last : string, mut
g_sym_name_cap : int, mut
g_sym_next : string, mut
g_sym_next_cap : int, mut

fn sym_name_map_reset():
    g_sym_name_last = ""
    g_sym_name_cap = 0
    g_sym_next = ""
    g_sym_next_cap = 0

fn sym_name_map_ensure_name(need: int):
    cap: mut = g_sym_name_cap
    if cap >= need:
        return
    if cap < 64:
        cap = 64
    loop:
        if cap >= need:
            break
        cap = cap * 2
    a := alloc(cap * 8)
    i: mut = 0
    loop:
        if i >= cap:
            break
        encodeField(a, i * 8, -1, littleEndianField(8))
        i = i + 1
    if g_sym_name_cap > 0:
        byteCopy(g_sym_name_last, 0, a, 0, g_sym_name_cap * 8)
    g_sym_name_last = a
    g_sym_name_cap = cap

fn sym_name_map_ensure_next(need: int):
    cap: mut = g_sym_next_cap
    if cap >= need:
        return
    if cap < 64:
        cap = 64
    loop:
        if cap >= need:
            break
        cap = cap * 2
    a := alloc(cap * 8)
    if g_sym_next_cap > 0:
        byteCopy(g_sym_next, 0, a, 0, g_sym_next_cap * 8)
    g_sym_next = a
    g_sym_next_cap = cap

fn sym_name_map_insert(si: int):
    if si < 0 || si >= g_sym_count:
        return
    ni := sym_name(si)
    if ni < 0:
        return
    sym_name_map_ensure_name(ni + 1)
    sym_name_map_ensure_next(si + 1)
    encodeField(g_sym_next, si * 8, decodeField(g_sym_name_last, ni * 8, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(g_sym_name_last, ni * 8, si, littleEndianField(8))

fn sym_name_map_pop_to(new_count: int):
    i: mut = g_sym_count - 1
    loop:
        if i < new_count:
            break
        ni := sym_name(i)
        if ni >= 0 && ni < g_sym_name_cap:
            if decodeField(g_sym_name_last, ni * 8, signedLittleEndianField(8)) == i:
                encodeField(g_sym_name_last, ni * 8, decodeField(g_sym_next, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        i = i - 1

fn find_sym_linear(name_idx: int) -> int:
    // Lexical names always win. Top-level declarations then prefer the current
    // library's own declaration over an imported pub declaration of the same
    // name, independent of registration order.
    i: mut = g_sym_count - 1
    loop:
        if i < 0:
            break
        if sym_name(i) == name_idx && (sym_kind(i) == SYM_LOCAL || sym_kind(i) == SYM_PARAM) && sym_visible(i) != 0:
            return i
        i = i - 1
    if g_cur_lib >= 0:
        i = g_sym_count - 1
        loop:
            if i < 0:
                break
            if sym_name(i) == name_idx && sym_kind(i) != SYM_LOCAL && sym_kind(i) != SYM_PARAM && sym_owner_field(i) == g_cur_lib && sym_visible(i) != 0:
                return i
            i = i - 1
    i = g_sym_count - 1
    loop:
        if i < 0:
            return -1
        if sym_name(i) == name_idx && sym_visible(i) != 0:
            return i
        i = i - 1
    return -1

fn find_gsym_linear_kind(name_idx: int, want_kind: int) -> int:
    // The name->symbol hash map is grown on every symbol insertion. A name
    // index outside it therefore has no main-table declaration; only the .so
    // side table can still provide a symbol. This removes the old O(sym_count)
    // fallback scan.
    ssi := find_so_side(name_idx)
    if ssi < 0:
        return -1
    si := so_materialize(ssi)
    if want_kind >= 0 && si >= 0 && sym_kind(si) != want_kind:
        return -1
    return si

fn find_gsym(name_idx: int) -> int:
    return find_gsym_kind(name_idx, -1)

fn find_so_fn(name_idx: int) -> int:
    if name_idx >= 0 && name_idx < g_sym_name_cap:
        i := decodeField(g_sym_name_last, name_idx * 8, signedLittleEndianField(8))
        loop:
            if i < 0:
                break
            if sym_name(i) == name_idx:
                if sym_kind(i) == SYM_SO_FN:
                    return i
                // 同名 `.cr` 声明优先，不物化 SO_FN。
                return -1
            i = decodeField(g_sym_next, i * 8, signedLittleEndianField(8))
    ssi := find_so_side(name_idx)
    if ssi < 0:
        return -1
    return so_materialize(ssi)


// --- Error tracking ---
// Uses g_diags, g_diag_count from globals.cr (and ast.cr)
// Old g_check_errors is replaced by structured g_diags.

// ── nail3：逐 `return` 核对返回值 vs 当前函数的声明返回型──
// return 的类型是 never，见 infer_expr 的 EXPR_RETURN 格。
// 因此体类型恒为 never，与声明返回型恒相容，类型通道里不留任何可比信息。
// 故在 `EXPR_RETURN` 处额外取一次当前函数的声明返回型做比对（诊断，不参与节点类型）。
// 承载：save/restore 两个全局（与 `g_unsafe_depth` 同款的显式上下文约定；嵌套函数声明已被
// 已拒绝，因此无需真栈）。`g_cur_fn_ret_checked == 0`，因此不判（flow 函数 / 声明返回型是
// 泛型形参，与既有 TF01 体检查使用同一规则）。
g_cur_fn_ret_ti : int, mut
g_relation_compat_depth : int, mut
// Value-position marker for TC03 (if without else used as a value). Set while
// inferring a binding initializer / return value / call argument.
g_check_expect_value : int, mut
g_cur_fn_ret_checked : int, mut

// Store one diagnostic. file/lo/hi come from SourceManager; sm_file < 0 means
// the site has no attributable source file and rendering falls back to line/col.
fn check_error_span(code: int, msg: string, line: int, col: int, file: int, lo: int, hi: int):
    g_diags = [...g_diags, <
        code: code
        message: msg
        line: line
        column: col
        moduleFile: diag_fileid_for_line(line)
        sourceFile: file
        low: lo
        high: hi
        severity: 0
    >]
    g_diag_count = sequenceCount(g_diags)
    g_diag_hard_count = g_diag_hard_count + 1

// Warning diagnostics share the record shape but never block build/check.
fn check_warning_span(code: int, msg: string, line: int, col: int, file: int, lo: int, hi: int):
    g_diags = [...g_diags, <
        code: code
        message: msg
        line: line
        column: col
        moduleFile: diag_fileid_for_line(line)
        sourceFile: file
        low: lo
        high: hi
        severity: 1
    >]
    g_diag_count = sequenceCount(g_diags)

// Bridge for existing call sites: (line, col) indexes the source most recently
// handed to tokenize(), so its start offset is available through the line table.
// A later slice threads token spans directly into this function.
fn check_error(code: int, msg: string, line: int, col: int):
    file: mut = -1
    lo: mut = 0
    hi: mut = 0
    if line > 0:
        c: mut = col
        if c < 1:
            c = 1
        // The line is in the flat SourceManager line space. Resolve it to the
        // owning file instead of the most recently tokenized file: checker
        // diagnostics run after all files have been parsed.
        sm := file_sm_id(diag_fileid_for_line(line))
        if sm >= 0:
            local_line := line - sm_file_line_base(sm)
            file = sm
            lo = sm_line_start(sm, local_line) + c - 1
            hi = lo + 1
    check_error_span(code, msg, line, col, file, lo, hi)

fn check_warning(code: int, msg: string, line: int, col: int):
    file: mut = -1
    lo: mut = 0
    hi: mut = 0
    if line > 0:
        c: mut = col
        if c < 1:
            c = 1
        sm := file_sm_id(diag_fileid_for_line(line))
        if sm >= 0:
            local_line := line - sm_file_line_base(sm)
            file = sm
            lo = sm_line_start(sm, local_line) + c - 1
            hi = lo + 1
    check_warning_span(code, msg, line, col, file, lo, hi)

// --- Borrow checking ---


fn find_borrow_entry(var_ni: int) -> int:
    i: mut = 0
    loop:
        if i >= g_borrow_count:
            return -1
        if decodeField(g_borrow_vars, i * 8, signedLittleEndianField(8)) == var_ni:
            return i
        i = i + 1
    return -1

fn check_borrow(var_ni: int, is_mut: int) -> bool:
    bi := find_borrow_entry(var_ni)
    if bi >= 0:
        if is_mut != 0:
            // &mut x: fail if any borrow exists
            if decodeField(g_borrow_refs, bi * 8, signedLittleEndianField(8)) > 0 || decodeField(g_borrow_muts, bi * 8, signedLittleEndianField(8)) != 0:
                return false
            encodeField(g_borrow_muts, bi * 8, 1, littleEndianField(8))
            return true
        else:
            // &x: fail if mutable borrow exists
            if decodeField(g_borrow_muts, bi * 8, signedLittleEndianField(8)) != 0:
                return false
            encodeField(g_borrow_refs, bi * 8, decodeField(g_borrow_refs, bi * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
            return true
    // First borrow of this variable
    grow_borrow_vars(g_borrow_count + 1)
    encodeField(g_borrow_vars, g_borrow_count * 8, var_ni, littleEndianField(8))
    encodeField(g_borrow_refs, g_borrow_count * 8, 0, littleEndianField(8))
    encodeField(g_borrow_muts, g_borrow_count * 8, 0, littleEndianField(8))
    if is_mut != 0:
        encodeField(g_borrow_muts, g_borrow_count * 8, 1, littleEndianField(8))
    else:
        encodeField(g_borrow_refs, g_borrow_count * 8, 1, littleEndianField(8))
    g_borrow_count = g_borrow_count + 1
    return true

fn check_use(var_ni: int) -> bool:
    bi := find_borrow_entry(var_ni)
    if bi >= 0:
        if decodeField(g_borrow_refs, bi * 8, signedLittleEndianField(8)) > 0 || decodeField(g_borrow_muts, bi * 8, signedLittleEndianField(8)) != 0:
            return false
    return true

fn push_borrow_scope():
    grow_borrow_markers(g_borrow_scope_depth + 1)
    encodeField(g_borrow_scope_markers, g_borrow_scope_depth * 8, g_holder_count, littleEndianField(8))
    g_borrow_scope_depth = g_borrow_scope_depth + 1

fn pop_borrow_scope():
    if g_borrow_scope_depth > 0:
        g_borrow_scope_depth = g_borrow_scope_depth - 1
        marker := decodeField(g_borrow_scope_markers, g_borrow_scope_depth * 8, signedLittleEndianField(8))
        // Release all borrows held from marker to end
        loop:
            if g_holder_count <= marker:
                break
            g_holder_count = g_holder_count - 1
            borrowed_ni := decodeField(g_holder_borrowed, g_holder_count * 8, signedLittleEndianField(8))
            is_mut := decodeField(g_holder_is_mut, g_holder_count * 8, signedLittleEndianField(8))
            bi := find_borrow_entry(borrowed_ni)
            if bi >= 0:
                if is_mut != 0:
                    encodeField(g_borrow_muts, bi * 8, 0, littleEndianField(8))
                else:
                    if decodeField(g_borrow_refs, bi * 8, signedLittleEndianField(8)) > 0:
                        encodeField(g_borrow_refs, bi * 8, decodeField(g_borrow_refs, bi * 8, signedLittleEndianField(8)) - 1, littleEndianField(8))
                // Clean up entry if no more borrows
                if decodeField(g_borrow_refs, bi * 8, signedLittleEndianField(8)) == 0 && decodeField(g_borrow_muts, bi * 8, signedLittleEndianField(8)) == 0:
                    si: mut = bi
                    loop:
                        if si + 1 >= g_borrow_count:
                            break
                        encodeField(g_borrow_vars, si * 8, decodeField(g_borrow_vars, (si + 1) * 8, signedLittleEndianField(8)), littleEndianField(8))
                        encodeField(g_borrow_refs, si * 8, decodeField(g_borrow_refs, (si + 1) * 8, signedLittleEndianField(8)), littleEndianField(8))
                        encodeField(g_borrow_muts, si * 8, decodeField(g_borrow_muts, (si + 1) * 8, signedLittleEndianField(8)), littleEndianField(8))
                        si = si + 1
                    g_borrow_count = g_borrow_count - 1

fn push_unsafe_scope():
    g_unsafe_depth = g_unsafe_depth + 1
fn pop_unsafe_scope():
    if g_unsafe_depth > 0:
        g_unsafe_depth = g_unsafe_depth - 1

fn record_borrow_holder(borrower_ni: int, borrowed_ni: int, is_mut: int):
    grow_holder(g_holder_count + 1)
    encodeField(g_holder_borrowers, g_holder_count * 8, borrower_ni, littleEndianField(8))
    encodeField(g_holder_borrowed, g_holder_count * 8, borrowed_ni, littleEndianField(8))
    encodeField(g_holder_is_mut, g_holder_count * 8, is_mut, littleEndianField(8))
    g_holder_count = g_holder_count + 1

fn borrow_var_name(node: int) -> int:
    if node < 0:
        return -1
    if ast_kind(node) == EXPR_IDENT:
        return ast_int_val(node)
    return -1

// --- Type resolution utilities ---

// Resolve `Self` from the function currently being checked. A method's name is
// "Type.method", so the prefix names the impl type. Returns -1 outside a method.
fn self_type_of_current_fn() -> int:
    fi := g_checker_current_fi
    if fi < 0 || fi >= g_func_count:
        return -1
    fn_name := istr_get(fi_name(fi))
    fn_len := strlen(fn_name)
    dot_pos: mut = -1
    di: mut = 0
    loop:
        if di >= fn_len:
            break
        if byteLoad(fn_name, di) == 46:
            dot_pos = di
            break
        di = di + 1
    if dot_pos <= 0:
        return -1
    struct_ni := str_intern(substr(fn_name, 0, dot_pos))
    si := find_gsym_kind(struct_ni, SYM_TYPE)
    if si < 0 || sym_kind(si) != SYM_TYPE:
        return -1
    return sym_type(si)

// ─── Graph/lambda helpers (composition is compile-time; no runtime fn values) ───
fn grow_lambda_params(needed: int):
    if needed < g_lambda_param_cap:
        return
    nc: mut = g_lambda_param_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_lambda_param_names, 0, nb, 0, g_lambda_param_cap * 8)
    g_lambda_param_names = nb
    g_lambda_param_cap = nc

fn lambda_param_allowed(name_ni: int) -> bool:
    i: mut = 0
    loop:
        if i >= g_lambda_param_count:
            break
        if decodeField(g_lambda_param_names, i * 8, signedLittleEndianField(8)) == name_ni:
            return true
        i = i + 1
    return false

fn graph_block_one(stmt: int, src: int) -> int:
    si := g_block_stmt_count
    grow_block_stmts(si + 1)
    encodeField(g_block_stmts, si * 8, stmt, littleEndianField(8))
    g_block_stmt_count = si + 1
    return alloc_node(EXPR_BLOCK, si, 1, 0, 0, 0, 0, ast_lo(src), ast_hi(src))

fn graph_ident(name_ni: int, src: int) -> int:
    return alloc_node(EXPR_IDENT, 0, 0, 0, name_ni, 0, 0, ast_lo(src), ast_hi(src))

fn graph_call1(func_ni: int, arg: int, src: int) -> int:
    callee := graph_ident(fi_name(func_ni), src)
    wrap := alloc_node(EXPR_ARG, arg, -1, 0, 0, 0, 0, ast_lo(src), ast_hi(src))
    return alloc_node(EXPR_CALL, callee, wrap, 1, 0, 0, -1, ast_lo(src), ast_hi(src))

// Base/named type row -> a syntax type node. Graph signatures are intentionally
// limited to these two roots; aggregate callables are outside this version.
fn graph_type_node(ti: int, src: int) -> int:
    k := get_type_kind(ti)
    if k == TYP_BASE:
        return alloc_node(0, 0, 0, 0, 0, get_type_data(ti), 0, ast_lo(src), ast_hi(src))
    if k == TYP_NAMED:
        return alloc_node(EXPR_IDENT, 0, 0, 0, get_type_data(ti), 0, 0, ast_lo(src), ast_hi(src))
    check_error(EC_TF_ARG_TYPE, "Unsupported graph signature type '" + type_display(ti) + "'", ast_line(src), ast_col(src))
    return alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, ast_lo(src), ast_hi(src))

fn graph_ret_code(ti: int) -> int:
    if get_type_kind(ti) == TYP_BASE:
        return get_type_data(ti)
    return 0

// Compiler-generated graph functions are the only call targets allowed to
// resolve through the function-table fallback when their scope symbol is gone.
// User-visible names can never contain '$', so the prefix is unambiguous.
fn is_graph_hidden_name(name: string) -> bool:
    if strlen(name) < 8:
        return false
    return streq(substr(name, 0, 8), "__graph$") != 0

// A graph reference may resolve through the function table only when the name
// is a visible declaration or a compiler-generated hidden graph function.
// `find_func` has a link-name fallback that intentionally ignores source
// visibility; graph syntax must not use that fallback for user names.
fn graph_func_resolvable(name_ni: int) -> bool:
    si := find_gsym_kind(name_ni, SYM_FN)
    if si >= 0 && sym_kind(si) == SYM_FN:
        return true
    if is_graph_hidden_name(istr_get(name_ni)):
        return find_func(name_ni) >= 0
    return false

// Create a hidden top-level function for a lambda or a composition. It is a
// normal direct-call target; no runtime function value is produced.
// M2 multi-argument go: pack the arguments into an array and spawn one hidden
// thunk that unpacks them before calling the original function. The CP-4 spawn
// ABI itself keeps its single-argument shape.
fn make_go_thunk(orig_fi: int, arg_count: int, src: int) -> int:
    fnode := fi_ast_node(orig_fi)
    if fnode < 0:
        return -1
    packed_ni := str_intern("__go_packed")
    ptn := alloc_node(0, 0, 0, 0, 0, TY_INT, 0, ast_lo(src), ast_hi(src))
    pnode := alloc_node(EXPR_PARAM, packed_ni, 0, 0, 0, TY_INT, ptn, ast_lo(src), ast_hi(src))
    // The checker only needs a well-typed placeholder body; ir_gen emits the
    // real unpacking (per-parameter cell_load/load_str_ptr) for this thunk.
    dummy_ret := alloc_node(EXPR_RETURN, alloc_node(EXPR_INT, 0, 0, 0, 0, TY_INT, 0, ast_lo(src), ast_hi(src)), 0, 0, 0, 0, 0, ast_lo(src), ast_hi(src))
    raw_ret := fi_return_type(orig_fi)
    ret_node := alloc_node(0, 0, 0, 0, 0, raw_ret, 0, ast_lo(src), ast_hi(src))
    g_fn_graph_seq = g_fn_graph_seq + 1
    name := "__go$" + intStr(g_fn_graph_seq) + "$" + istr_get(fi_name(orig_fi))
    name_ni := str_intern(name)
    fn_node := alloc_node(EXPR_FN, name_ni, pnode, 1, raw_ret, ret_node, dummy_ret, ast_lo(src), ast_hi(src))
    fi := add_func(name, 1, raw_ret, fn_node)
    func_set_link(fi, name_ni)
    def_sym(name_ni, SYM_FN, raw_ret, fn_node)
    si_t := g_sym_count - 1
    sym_set_owner(si_t, lib_of_node(fn_node))
    sym_set_pub(si_t, 0)
    sym_set_mut(si_t, 0)
    fi_set_param_type(fi, 0, TY_INT)
    if fi >= g_func_ret_count:
        grow_func_ret(fi + 1)
        if fi + 1 > g_func_ret_count:
            g_func_ret_count = fi + 1
    encodeField(g_func_ret_ti, fi * 8, raw_ret, littleEndianField(8))
    if g_go_thunk_alloc == 0:
        g_go_thunk_fis = alloc(256 * 8)
        g_go_thunk_origs = alloc(256 * 8)
        g_go_thunk_argcs = alloc(256 * 8)
        g_go_thunk_alloc = 1
    if g_go_thunk_count < 256:
        encodeField(g_go_thunk_fis, g_go_thunk_count * 8, fi, littleEndianField(8))
        encodeField(g_go_thunk_origs, g_go_thunk_count * 8, orig_fi, littleEndianField(8))
        encodeField(g_go_thunk_argcs, g_go_thunk_count * 8, arg_count, littleEndianField(8))
        g_go_thunk_count = g_go_thunk_count + 1
    return fi

fn rewrite_multi_go(node: int, body: int, arg_count: int):
    if body < 0 || ast_kind(body) != EXPR_CALL:
        return
    callee0 := ast_a(body)
    if callee0 < 0 || ast_kind(callee0) != EXPR_IDENT:
        return
    orig_ni := ast_int_val(callee0)
    orig_fi := find_func(orig_ni)
    if orig_fi < 0 || fi_generic_count(orig_fi) > 0:
        return
    tfi := make_go_thunk(orig_fi, arg_count, node)
    if tfi < 0:
        return
    // ir_gen reads the thunk index from the GO node and packs the arguments into
    // raw 8-byte slots itself (no homogeneous array literal).
    ast_set_int_val(node, tfi + 1)

fn make_graph_func(prefix: string, param_names: string, param_tis: string, pc: int, ret_ti: int, body: int, src: int) -> int:
    g_fn_graph_seq = g_fn_graph_seq + 1
    name := "__graph$" + intStr(g_fn_graph_seq) + "$" + prefix
    name_ni := str_intern(name)
    first_param: mut = -1
    i: mut = 0
    loop:
        if i >= pc:
            break
        tn := graph_type_node(decodeField(param_tis, i * 8, signedLittleEndianField(8)), src)
        tv := unpack_type(tn)
        pn := alloc_node(EXPR_PARAM, decodeField(param_names, i * 8, signedLittleEndianField(8)), 0, 0, 0, tv, tn, ast_lo(src), ast_hi(src))
        if first_param < 0:
            first_param = pn
        i = i + 1
    ret_node := graph_type_node(ret_ti, src)
    raw_ret := graph_ret_code(ret_ti)
    fn_node := alloc_node(EXPR_FN, name_ni, first_param, pc, raw_ret, ret_node, body, ast_lo(src), ast_hi(src))
    fi := add_func(name, pc, raw_ret, fn_node)
    func_set_link(fi, name_ni)
    i = 0
    loop:
        if i >= pc:
            break
        fi_set_param_type(fi, i, graph_ret_code(decodeField(param_tis, i * 8, signedLittleEndianField(8))))
        i = i + 1
    if fi >= g_func_ret_count:
        grow_func_ret(fi + 1)
        if fi + 1 > g_func_ret_count:
            g_func_ret_count = fi + 1
    encodeField(g_func_ret_ti, fi * 8, ret_ti, littleEndianField(8))
    def_sym(name_ni, SYM_FN, ret_ti, fn_node)
    si := g_sym_count - 1
    sym_set_owner(si, lib_of_node(fn_node))
    sym_set_pub(si, 0)
    sym_set_mut(si, 0)
    return fi

fn lambda_cap_add(name_ni: int, ti: int, mflag: int):
    i: mut = 0
    loop:
        if i >= g_lambda_cap_count:
            encodeField(g_lambda_cap_names, g_lambda_cap_count * 8, name_ni, littleEndianField(8))
            encodeField(g_lambda_cap_tis, g_lambda_cap_count * 8, ti, littleEndianField(8))
            encodeField(g_lambda_cap_muts, g_lambda_cap_count * 8, mflag, littleEndianField(8))
            g_lambda_cap_count = g_lambda_cap_count + 1
            return
        if decodeField(g_lambda_cap_names, i * 8, signedLittleEndianField(8)) == name_ni:
            return
        i = i + 1

fn lambda_cap_reset():
    g_lambda_cap_count = 0
    if g_lambda_cap_alloc == 0:
        g_lambda_cap_names = alloc(64 * 8)
        g_lambda_cap_tis = alloc(64 * 8)
        g_lambda_cap_muts = alloc(64 * 8)
        g_lambda_cap_alloc = 1

fn closure_cap_add(fi: int, name_ni: int, ti: int, mflag: int):
    grow_closure_caps(g_closure_cap_count + 1)
    encodeField(g_closure_caps, g_closure_cap_count * 32, fi, littleEndianField(8))
    encodeField(g_closure_caps, g_closure_cap_count * 32 + 8, name_ni, littleEndianField(8))
    encodeField(g_closure_caps, g_closure_cap_count * 32 + 16, ti, littleEndianField(8))
    encodeField(g_closure_caps, g_closure_cap_count * 32 + 24, mflag, littleEndianField(8))
    g_closure_cap_count = g_closure_cap_count + 1

fn grow_closure_caps(needed: int):
    // The table is allocated once and reused across check passes; only the count
    // is reset (reading a never-allocated string as "" would dereference null).
    if g_closure_caps_alloc == 0:
        g_closure_caps = alloc(4096 * 32)
        g_closure_caps_alloc = 1

fn closure_cap_count_of(fi: int) -> int:
    n: mut = 0
    i: mut = 0
    loop:
        if i >= g_closure_cap_count:
            return n
        if decodeField(g_closure_caps, i * 32, signedLittleEndianField(8)) == fi:
            n = n + 1
        i = i + 1

fn closure_cap_name_at(fi: int, slot: int) -> int:
    k: mut = 0
    i: mut = 0
    loop:
        if i >= g_closure_cap_count:
            return -1
        if decodeField(g_closure_caps, i * 32, signedLittleEndianField(8)) == fi:
            if k == slot:
                return decodeField(g_closure_caps, i * 32 + 8, signedLittleEndianField(8))
            k = k + 1
        i = i + 1
    return -1

fn closure_cap_ti_at(fi: int, slot: int) -> int:
    k: mut = 0
    i: mut = 0
    loop:
        if i >= g_closure_cap_count:
            return TI_UNIT
        if decodeField(g_closure_caps, i * 32, signedLittleEndianField(8)) == fi:
            if k == slot:
                return decodeField(g_closure_caps, i * 32 + 16, signedLittleEndianField(8))
            k = k + 1
        i = i + 1
    return TI_UNIT

fn closure_cap_mut_at(fi: int, slot: int) -> int:
    k: mut = 0
    i: mut = 0
    loop:
        if i >= g_closure_cap_count:
            return 0
        if decodeField(g_closure_caps, i * 32, signedLittleEndianField(8)) == fi:
            if k == slot:
                return decodeField(g_closure_caps, i * 32 + 24, signedLittleEndianField(8))
            k = k + 1
        i = i + 1
    return 0

// ─── Closure environment materialization decisions ─────────────────────────
// Semantic layer only: capture relation + use-set escape/lifetime. It does not
// place environments on a machine stack and does not change the [code, env] ABI.
fn closure_mat_grow(needed: int):
    if g_closure_mat_cap == 0:
        g_closure_mat_cap = 64
        g_closure_mat_fi = alloc(g_closure_mat_cap * 8)
        g_closure_mat_bound = alloc(g_closure_mat_cap * 8)
        g_closure_mat_decision = alloc(g_closure_mat_cap * 8)
    if needed <= g_closure_mat_cap:
        return
    nc: mut = g_closure_mat_cap
    loop:
        if nc >= needed:
            break
        nc = nc * 2
    nfi := alloc(nc * 8)
    nbo := alloc(nc * 8)
    ndc := alloc(nc * 8)
    i: mut = 0
    loop:
        if i >= g_closure_mat_count:
            break
        encodeField(nfi, i * 8, decodeField(g_closure_mat_fi, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(nbo, i * 8, decodeField(g_closure_mat_bound, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(ndc, i * 8, decodeField(g_closure_mat_decision, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        i = i + 1
    g_closure_mat_fi = nfi
    g_closure_mat_bound = nbo
    g_closure_mat_decision = ndc
    g_closure_mat_cap = nc

fn closure_mat_add(fi: int) -> int:
    closure_mat_grow(g_closure_mat_count + 1)
    idx := g_closure_mat_count
    encodeField(g_closure_mat_fi, idx * 8, fi, littleEndianField(8))
    encodeField(g_closure_mat_bound, idx * 8, -1, littleEndianField(8))
    encodeField(g_closure_mat_decision, idx * 8, -1, littleEndianField(8))
    g_closure_mat_count = g_closure_mat_count + 1
    return idx

fn closure_mat_find(fi: int) -> int:
    i: mut = 0
    loop:
        if i >= g_closure_mat_count:
            return -1
        if decodeField(g_closure_mat_fi, i * 8, signedLittleEndianField(8)) == fi:
            return i
        i = i + 1
    return -1

fn closure_mat_bind(fi: int, var_ni: int):
    idx := closure_mat_find(fi)
    if idx >= 0:
        encodeField(g_closure_mat_bound, idx * 8, var_ni, littleEndianField(8))

fn closure_mat_decision_of(fi: int) -> int:
    idx := closure_mat_find(fi)
    if idx < 0:
        return -1
    return decodeField(g_closure_mat_decision, idx * 8, signedLittleEndianField(8))

fn fnuse_flags_of_name(name_ni: int) -> int:
    i: mut = 0
    loop:
        if i >= g_fnuse_count:
            return 0
        if decodeField(g_fnuse_names, i * 8, signedLittleEndianField(8)) == name_ni:
            return decodeField(g_fnuse_flags, i * 8, signedLittleEndianField(8))
        i = i + 1
    return 0

fn closure_mat_evidence(fi: int, bound: int, caps: int, decision: int) -> string:
    if caps == 0:
        return "zero-capture"
    if decision == 0:
        return "unused"
    if decision == 1:
        return "non-escaping"
    if bound < 0:
        return "unbound-escape"
    f := fnuse_flags_of_name(bound)
    if (f / 2) % 2 != 0:
        return "escape-passed"
    if (f / 4) % 2 != 0:
        return "escape-returned"
    if (f / 8) % 2 != 0:
        return "escape-other"
    return "escape-unknown"

fn closure_mat_caps_text(fi: int) -> string:
    cc := closure_cap_count_of(fi)
    s: mut = ""
    i: mut = 0
    loop:
        if i >= cc:
            break
        if i > 0:
            s = s + ","
        s = s + istr_get(closure_cap_name_at(fi, i))
        i = i + 1
    return intStr(cc) + ":" + s

// Whole-program analysis after every body is checked. Uses the existing
// call/pass/return/other use-set to decide:
//   eliminated: zero captures, or a capturing closure with no uses;
//   local: capturing closure whose sole use is a direct call (NONESC);
//   long: passed/returned/stored/unknown (escapes; arena lifetime is a blocker,
//         not a claim that stack placement exists).
fn closure_materialize_analyze():
    i: mut = 0
    loop:
        if i >= g_closure_mat_count:
            break
        fi := decodeField(g_closure_mat_fi, i * 8, signedLittleEndianField(8))
        bound := decodeField(g_closure_mat_bound, i * 8, signedLittleEndianField(8))
        caps := closure_cap_count_of(fi)
        dec: mut = 2
        if caps == 0:
            dec = 0
        else if bound >= 0:
            f := fnuse_flags_of_name(bound)
            if f == 0:
                dec = 0
            else if f == 1:
                dec = 1
        encodeField(g_closure_mat_decision, i * 8, dec, littleEndianField(8))
        i = i + 1
    if streq(getEnv("CORE_M2_ESCAPE"), "1") != 0:
        i = 0
        loop:
            if i >= g_closure_mat_count:
                break
            fi := decodeField(g_closure_mat_fi, i * 8, signedLittleEndianField(8))
            bound := decodeField(g_closure_mat_bound, i * 8, signedLittleEndianField(8))
            caps := closure_cap_count_of(fi)
            dec := decodeField(g_closure_mat_decision, i * 8, signedLittleEndianField(8))
            dtext: mut = "long"
            env: mut = "arena"
            blocker: mut = "arena-lifetime"
            if dec == 0:
                dtext = "eliminated"
                env = "none"
                blocker = "none"
            else if dec == 1:
                dtext = "local"
                blocker = "none"
            ev := closure_mat_evidence(fi, bound, caps, dec)
            println("[materialize] lambda=" + intStr(fi) + " caps=" + closure_mat_caps_text(fi) + " decision=" + dtext + " env=" + env + " evidence=" + ev + " blocker=" + blocker)
            i = i + 1

fn closure_caps_reset():
    g_closure_cap_count = 0
    g_closure_sig_count = 0
    g_chan_local_count = 0
    g_fnuse_count = 0
    g_fnval_cand_count = 0
    g_closure_mat_count = 0
    if g_fnuse_alloc == 0:
        g_fnuse_names = alloc(1024 * 8)
        g_fnuse_flags = alloc(1024 * 8)
        g_fnval_cand_names = alloc(1024 * 8)
        g_fnval_cand_targets = alloc(1024 * 8)
        g_fnuse_alloc = 1
        g_fnval_cand_alloc = 1

fn closure_sig_set(fi: int, sig: int):
    if g_closure_sigs_alloc == 0:
        g_closure_sigs = alloc(1024 * 16)
        g_closure_sigs_alloc = 1
    encodeField(g_closure_sigs, g_closure_sig_count * 16, fi, littleEndianField(8))
    encodeField(g_closure_sigs, g_closure_sig_count * 16 + 8, sig, littleEndianField(8))
    g_closure_sig_count = g_closure_sig_count + 1

fn closure_user_sig(fi: int) -> int:
    i: mut = 0
    loop:
        if i >= g_closure_sig_count:
            return -1
        if decodeField(g_closure_sigs, i * 16, signedLittleEndianField(8)) == fi:
            return decodeField(g_closure_sigs, i * 16 + 8, signedLittleEndianField(8))
        i = i + 1
    return -1

// Hidden lambda function with the environment as its first parameter. Captured
// names are read from the environment by IR gen; their types are recorded so the
// body check can resolve them.
fn make_closure_func(param_names: string, param_tis: string, pc: int, ret_ti: int, body: int, src: int) -> int:
    g_fn_graph_seq = g_fn_graph_seq + 1
    name := "__closure$" + intStr(g_fn_graph_seq) + "$lambda"
    name_ni := str_intern(name)
    env_tn := alloc_node(0, 0, 0, 0, 0, TY_INT, 0, ast_lo(src), ast_hi(src))
    env_pn := alloc_node(EXPR_PARAM, str_intern("__fnval_env"), 0, 0, 0, TY_INT, env_tn, ast_lo(src), ast_hi(src))
    i: mut = 0
    loop:
        if i >= pc:
            break
        tn := graph_type_node(decodeField(param_tis, i * 8, signedLittleEndianField(8)), src)
        alloc_node(EXPR_PARAM, decodeField(param_names, i * 8, signedLittleEndianField(8)), 0, 0, 0, unpack_type(tn), tn, ast_lo(src), ast_hi(src))
        i = i + 1
    ret_node := graph_type_node(ret_ti, src)
    fn_node := alloc_node(EXPR_FN, name_ni, env_pn, pc + 1, graph_ret_code(ret_ti), ret_node, body, ast_lo(src), ast_hi(src))
    fi := add_func(name, pc + 1, graph_ret_code(ret_ti), fn_node)
    func_set_link(fi, name_ni)
    closure_sig_set(fi, fn_type_ti(param_tis, pc, ret_ti))
    fi_set_param_type(fi, 0, TY_INT)
    i = 1
    loop:
        if i >= pc + 1:
            break
        fi_set_param_type(fi, i, graph_ret_code(decodeField(param_tis, (i - 1) * 8, signedLittleEndianField(8))))
        i = i + 1
    if fi >= g_func_ret_count:
        grow_func_ret(fi + 1)
        if fi + 1 > g_func_ret_count:
            g_func_ret_count = fi + 1
    encodeField(g_func_ret_ti, fi * 8, graph_ret_code(ret_ti), littleEndianField(8))
    def_sym(name_ni, SYM_FN, graph_ret_code(ret_ti), fn_node)
    si := g_sym_count - 1
    sym_set_owner(si, lib_of_node(fn_node))
    sym_set_pub(si, 0)
    sym_set_mut(si, 0)
    return fi

// Parameter node at position i (parser allocates EXPR_PARAM nodes in order but
// with unrelated nodes in between; scan forward like call_param_ti).
fn fnval_param_node(fi: int, i: int) -> int:
    fnode := fi_ast_node(fi)
    if fnode < 0:
        return -1
    pn: mut = ast_b(fnode)
    k: mut = 0
    loop:
        if k >= i:
            return pn
        pn = pn + 1
        loop:
            if pn >= g_ast_count:
                return -1
            if ast_kind(pn) == EXPR_PARAM:
                break
            pn = pn + 1
        k = k + 1
    return pn

// M2 function-value adapter: `__fnval$N$orig(env:int, p1..pn) -> ret` calling
// the original function with its own parameters. This fixes the indirect-call
// ABI (hidden environment before explicit parameters) without changing the
// direct-call ABI of ordinary functions.
fn make_fnval_adapter(orig_fi: int, src: int) -> int:
    fnode := fi_ast_node(orig_fi)
    if fnode < 0:
        return -1
    pc := fi_param_count(orig_fi)
    if pc > 0:
        p0 := fnval_param_node(orig_fi, 0)
        if p0 >= 0 && streq(istr_get(ast_int_val(p0)), "self") != 0:
            return -1
    env_tn := alloc_node(0, 0, 0, 0, 0, TY_INT, 0, ast_lo(fnode), ast_hi(fnode))
    env_pn := alloc_node(EXPR_PARAM, str_intern("__fnval_env"), 0, 0, 0, TY_INT, env_tn, ast_lo(fnode), ast_hi(fnode))
    pnames := alloc((pc + 1) * 8)
    encodeField(pnames, 0, str_intern("__fnval_env"), littleEndianField(8))
    i: mut = 0
    loop:
        if i >= pc:
            break
        // Adapter parameters are synthesized from the original function's
        // signature, never copied from the function-value reference's AST.
        pni := str_intern("__fnval_p" + intStr(i))
        tv := fi_param_type(orig_fi, i)
        tn := alloc_node(0, 0, 0, 0, 0, tv, 0, ast_lo(fnode), ast_hi(fnode))
        alloc_node(EXPR_PARAM, pni, 0, 0, 0, tv, tn, ast_lo(fnode), ast_hi(fnode))
        encodeField(pnames, (i + 1) * 8, pni, littleEndianField(8))
        i = i + 1
    // Call original with its own parameters.
    first_arg: mut = -1
    last_arg: mut = -1
    i = 0
    loop:
        if i >= pc:
            break
        an: mut = -1
        arg_expr := alloc_node(EXPR_IDENT, 0, 0, 0, decodeField(pnames, (i + 1) * 8, signedLittleEndianField(8)), 0, 0, ast_lo(fnode), ast_hi(fnode))
        an = alloc_node(EXPR_ARG, arg_expr, -1, 0, 0, 0, 0, ast_lo(fnode), ast_hi(fnode))
        if an >= 0:
            if first_arg < 0:
                first_arg = an
            if last_arg >= 0:
                ast_set_b(last_arg, an)
            last_arg = an
        i = i + 1
    callee := alloc_node(EXPR_IDENT, 0, 0, 0, fi_name(orig_fi), 0, 0, ast_lo(fnode), ast_hi(fnode))
    call_expr := alloc_node(EXPR_CALL, callee, first_arg, pc, 0, 0, -1, ast_lo(fnode), ast_hi(fnode))
    // The adapter must return the original result; a bare tail expression would
    // not be emitted as a value return by IR gen.
    body := alloc_node(EXPR_RETURN, call_expr, 0, 0, 0, 0, 0, ast_lo(fnode), ast_hi(fnode))
    g_fn_graph_seq = g_fn_graph_seq + 1
    name := "__fnval$" + intStr(g_fn_graph_seq) + "$" + istr_get(fi_name(orig_fi))
    raw_ret := fi_return_type(orig_fi)
    ret_node := alloc_node(0, 0, 0, 0, 0, raw_ret, 0, ast_lo(fnode), ast_hi(fnode))
    afn := alloc_node(EXPR_FN, str_intern(name), env_pn, pc + 1, raw_ret, ret_node, body, ast_lo(fnode), ast_hi(fnode))
    af := add_func(name, pc + 1, raw_ret, afn)
    // Adapters are created during body checking, after assign_unique_func_links
    // ran. They need a stable link name because IR_FNADDR/ELF patch resolves
    // through func_link(fi).
    func_set_link(af, str_intern(name))
    i = 0
    loop:
        if i >= pc + 1:
            break
        apn := fnval_param_node(af, i)
        if apn >= 0:
            fi_set_param_type(af, i, ast_type_val(apn))
        i = i + 1
    if af >= g_func_ret_count:
        grow_func_ret(af + 1)
        if af + 1 > g_func_ret_count:
            g_func_ret_count = af + 1
    encodeField(g_func_ret_ti, af * 8, raw_ret, littleEndianField(8))
    if streq(getEnv("CORE_DEBUG_FNVAL"), "1") != 0:
        println("[fnval] orig=" + istr_get(fi_name(orig_fi)) + " adapter=" + name + " link=" + istr_get(func_link(af)) + " explicit=" + intStr(pc) + " total=" + intStr(pc + 1) + " ret=" + intStr(raw_ret))
    return af

// Type a function-value expression. The node caches the adapter fi (+1) in the
// data slot so ir_gen emits the hidden environment wrapper address.
fn fnval_type_of_ref(ref_node: int) -> int:
    ni := ast_int_val(ref_node)
    fi := find_func(ni)
    if fi < 0:
        if prelude_builtin_return_ti(ni) == none && find_so_fn(ni) < 0:
            check_error(EC_N_FUNC, "Undefined function reference", ast_line(ref_node), ast_col(ref_node))
        return ti_error()
    if fi_generic_count(fi) > 0:
        check_error(EC_TF_ARG_TYPE, "Generic function values require an explicit concrete adapter (M2 batch 2)", ast_line(ref_node), ast_col(ref_node))
        return ti_error()
    sig := fn_sig_of_func(fi)
    if sig < 0:
        check_error(EC_TF_ARG_TYPE, "Function has no concrete signature", ast_line(ref_node), ast_col(ref_node))
        return ti_error()
    if ast_data(ref_node) == 0:
        ad := make_fnval_adapter(fi, ref_node)
        if ad >= 0:
            ast_set_data(ref_node, ad + 1)
    return sig

// Generic function value adapted to one concrete signature at the use site
// (`apply(fn.identity, ...)`). The adapter is a normal non-generic function; its
// body call instantiates the generic scheme through the existing monomorph
// path, so different use sites can pick different concrete adapters.
fn make_fnval_adapter_sig(orig_fi: int, sig: int, src: int) -> int:
    if !is_fn_ti(sig):
        return -1
    fnode := fi_ast_node(orig_fi)
    if fnode < 0:
        return -1
    pc := fn_sig_param_count(sig)
    env_tn := alloc_node(0, 0, 0, 0, 0, TY_INT, 0, ast_lo(src), ast_hi(src))
    env_pn := alloc_node(EXPR_PARAM, str_intern("__fnval_env"), 0, 0, 0, TY_INT, env_tn, ast_lo(src), ast_hi(src))
    pnames := alloc((pc + 1) * 8)
    encodeField(pnames, 0, str_intern("__fnval_env"), littleEndianField(8))
    i: mut = 0
    loop:
        if i >= pc:
            break
        pti := fn_sig_param_ti(sig, i)
        ptn := graph_type_node(pti, src)
        pni := str_intern("__fnval_p" + intStr(i))
        alloc_node(EXPR_PARAM, pni, 0, 0, 0, unpack_type(ptn), ptn, ast_lo(src), ast_hi(src))
        encodeField(pnames, (i + 1) * 8, pni, littleEndianField(8))
        i = i + 1
    first_arg: mut = -1
    last_arg: mut = -1
    i = 0
    loop:
        if i >= pc:
            break
        arg_expr := alloc_node(EXPR_IDENT, 0, 0, 0, decodeField(pnames, (i + 1) * 8, signedLittleEndianField(8)), 0, 0, ast_lo(src), ast_hi(src))
        an := alloc_node(EXPR_ARG, arg_expr, -1, 0, 0, 0, 0, ast_lo(src), ast_hi(src))
        if first_arg < 0:
            first_arg = an
        if last_arg >= 0:
            ast_set_b(last_arg, an)
        last_arg = an
        i = i + 1
    callee := alloc_node(EXPR_IDENT, 0, 0, 0, fi_name(orig_fi), 0, 0, ast_lo(src), ast_hi(src))
    call_expr := alloc_node(EXPR_CALL, callee, first_arg, pc, 0, 0, -1, ast_lo(src), ast_hi(src))
    body := alloc_node(EXPR_RETURN, call_expr, 0, 0, 0, 0, 0, ast_lo(src), ast_hi(src))
    ret_ti := fn_sig_ret_ti(sig)
    ret_node := graph_type_node(ret_ti, src)
    g_fn_graph_seq = g_fn_graph_seq + 1
    name := "__fnval$" + intStr(g_fn_graph_seq) + "$" + istr_get(fi_name(orig_fi)) + "$sig"
    afn := alloc_node(EXPR_FN, str_intern(name), env_pn, pc + 1, unpack_type(ret_node), ret_node, body, ast_lo(src), ast_hi(src))
    af := add_func(name, pc + 1, ret_ti, afn)
    func_set_link(af, str_intern(name))
    i = 0
    loop:
        if i >= pc + 1:
            break
        apn := fnval_param_node(af, i)
        if apn >= 0:
            fi_set_param_type(af, i, ast_type_val(apn))
        i = i + 1
    if af >= g_func_ret_count:
        grow_func_ret(af + 1)
        if af + 1 > g_func_ret_count:
            g_func_ret_count = af + 1
    encodeField(g_func_ret_ti, af * 8, ret_ti, littleEndianField(8))
    return af

// Resolve a graph expression to a direct-call function index. The expression is
// compile-time only: a named function reference, a lambda, a local graph alias,
// or a composition.
fn resolve_graph_func(node: int, expected_ti: int, src: int) -> int:
    if g_checker_current_fi >= 0 && g_checker_current_fi < g_func_count:
        if fi_generic_count(g_checker_current_fi) > 0:
            check_error(EC_TF_ARG_TYPE, "Graph composition/lambdas are not supported inside generic functions", ast_line(src), ast_col(src))
            return -1
    if node < 0:
        check_error(EC_TF_ARG_TYPE, "Expected a function or lambda", ast_line(src), ast_col(src))
        return -1
    k := ast_kind(node)
    if k == EXPR_FNREF:
        name_ni := ast_int_val(node)
        fi := find_func(name_ni)
        if fi < 0 || !graph_func_resolvable(name_ni):
            check_error(EC_N_FUNC, "Undefined function '" + istr_get(name_ni) + "'", ast_line(src), ast_col(src))
            return -1
        sig := fn_sig_of_func(fi)
        if sig < 0:
            check_error(EC_TF_ARG_TYPE, "Only non-generic top-level functions can be composed", ast_line(src), ast_col(src))
            return -1
        if expected_ti >= 0 && !graph_type_equal(sig, expected_ti):
            check_error(EC_TF_ARG_TYPE, "Function signature mismatch: expected '" + type_display(expected_ti) + "', got '" + type_display(sig) + "'", ast_line(src), ast_col(src))
            return -1
        return fi
    if k == EXPR_IDENT:
        name_ni := ast_int_val(node)
        si := find_sym(name_ni)
        if si >= 0 && sym_kind(si) == SYM_FN_ALIAS:
            fi := sym_node(si)
            if fi >= 0 && fi < g_func_count:
                sig := fn_sig_of_func(fi)
                if expected_ti >= 0 && sig >= 0 && !graph_type_equal(sig, expected_ti):
                    check_error(EC_TF_ARG_TYPE, "Function signature mismatch: expected '" + type_display(expected_ti) + "', got '" + type_display(sig) + "'", ast_line(src), ast_col(src))
                    return -1
                return fi
        if si >= 0 && sym_kind(si) == SYM_FN:
            fi := find_func(name_ni)
            if fi >= 0 && graph_func_resolvable(name_ni):
                sig := fn_sig_of_func(fi)
                if sig >= 0:
                    if expected_ti >= 0 && !graph_type_equal(sig, expected_ti):
                        check_error(EC_TF_ARG_TYPE, "Function signature mismatch: expected '" + type_display(expected_ti) + "', got '" + type_display(sig) + "'", ast_line(src), ast_col(src))
                        return -1
                    return fi
        check_error(EC_TF_ARG_TYPE, "'" + istr_get(name_ni) + "' is not a graph/function alias", ast_line(src), ast_col(src))
        return -1
    if k == EXPR_LAMBDA:
        fi := make_lambda_func(node, expected_ti, node)
        if fi >= 0:
            ast_set_int_val(node, fi + 1)
        return fi
    if k == EXPR_COMPOSE:
        left := resolve_graph_func(ast_a(node), -1, ast_a(node))
        if left < 0:
            return -1
        right := resolve_graph_func(ast_b(node), -1, ast_b(node))
        if right < 0:
            return -1
        fi := make_compose_func(left, right, node)
        if fi >= 0:
            ast_set_int_val(node, fi + 1)
        return fi
    check_error(EC_TF_ARG_TYPE, "Expected a function or lambda, got '" + type_display(infer_expr(node)) + "'", ast_line(src), ast_col(src))
    return -1

fn make_compose_func(left_fi: int, right_fi: int, src: int) -> int:
    lsig := fn_sig_of_func(left_fi)
    rsig := fn_sig_of_func(right_fi)
    if lsig < 0 || rsig < 0:
        check_error(EC_TF_ARG_TYPE, "Composition operands must be non-generic graph functions", ast_line(src), ast_col(src))
        return -1
    if fn_sig_param_count(lsig) != 1 || fn_sig_param_count(rsig) != 1:
        check_error(EC_TF_ARG_TYPE, "Function composition requires two unary functions", ast_line(src), ast_col(src))
        return -1
    a := fn_sig_param_ti(lsig, 0)
    b := fn_sig_ret_ti(lsig)
    c := fn_sig_param_ti(rsig, 0)
    d := fn_sig_ret_ti(rsig)
    if !graph_type_equal(b, c):
        check_error(EC_TF_ARG_TYPE, "Function composition type mismatch: '" + type_display(b) + "' does not match '" + type_display(c) + "'", ast_line(src), ast_col(src))
        return -1
    x_ni := str_intern("__graph$x")
    names := alloc(8)
    tis := alloc(8)
    encodeField(names, 0, x_ni, littleEndianField(8))
    encodeField(tis, 0, a, littleEndianField(8))
    x := graph_ident(x_ni, src)
    inner := graph_call1(left_fi, x, src)
    outer := graph_call1(right_fi, inner, src)
    ret := alloc_node(EXPR_RETURN, outer, 0, 0, 0, 0, 0, ast_lo(src), ast_hi(src))
    body := graph_block_one(ret, src)
    return make_graph_func("compose", names, tis, 1, d, body, src)

fn make_lambda_func_impl(node: int, expected_ti: int, src: int) -> int:
    pc := ast_b(node)
    first := ast_a(node)
    body := ast_c(node)
    ret_node := ast_data(node)
    if pc > G_FN_SIG_MAX_PARAMS:
        check_error(EC_TF_ARG_TYPE, "Too many lambda parameters", ast_line(src), ast_col(src))
        return -1
    names := alloc((pc + 1) * 8)
    tis := alloc((pc + 1) * 8)
    pi: mut = 0
    pn: mut = first
    exp_pc: mut = -1
    if expected_ti >= 0 && is_fn_ti(expected_ti):
        exp_pc = fn_sig_param_count(expected_ti)
    loop:
        if pi >= pc || pn < 0:
            break
        if ast_kind(pn) == EXPR_PARAM:
            pname := ast_a(pn)
            encodeField(names, pi * 8, pname, littleEndianField(8))
            tn := ast_data(pn)
            ti: mut = TI_UNIT
            if tn >= 0:
                ti = res_type_node(tn)
            else if exp_pc == pc:
                ti = fn_sig_param_ti(expected_ti, pi)
            else:
                check_error(EC_TF_ARG_TYPE, "Cannot infer lambda parameter type for '" + istr_get(pname) + "'", ast_line(src), ast_col(src))
                return -1
            if exp_pc == pc && !graph_type_equal(ti, fn_sig_param_ti(expected_ti, pi)):
                check_error(EC_TF_ARG_TYPE, "Lambda parameter type mismatch: expected '" + type_display(fn_sig_param_ti(expected_ti, pi)) + "', got '" + type_display(ti) + "'", ast_line(src), ast_col(src))
                return -1
            encodeField(tis, pi * 8, ti, littleEndianField(8))
            pi = pi + 1
        pn = pn + 1
    if pi != pc:
        check_error(EC_TF_ARG_TYPE, "Malformed lambda parameter list", ast_line(src), ast_col(src))
        return -1
    ret_ti: mut = TI_UNIT
    block_body: mut = -1
    if ret_node >= 0:
        ret_ti = res_type_node(ret_node)
        if ast_kind(body) == EXPR_BLOCK:
            block_body = body
            // Capture pre-scan for block lambdas: the body is type-checked again
            // inside the hidden closure (with capture symbols bound); this probe
            // only records which outer locals/params it references.
            push_scope()
            g_lambda_outer_sym_count = g_sym_count
            j: mut = 0
            loop:
                if j >= pc:
                    break
                def_sym(decodeField(names, j * 8, signedLittleEndianField(8)), SYM_PARAM, decodeField(tis, j * 8, signedLittleEndianField(8)), -1)
                j = j + 1
            lambda_cap_reset()
            saved_active0 := g_lambda_capture_active
            saved_count0 := g_lambda_param_count
            g_lambda_capture_active = 1
            g_capture_record = 1
            infer_expr(body)
            g_lambda_capture_active = saved_active0
            g_capture_record = 0
            g_lambda_param_count = saved_count0
            pop_scope()
        else:
            check_error(EC_TF_ARG_TYPE, "Block lambda requires an explicit return type", ast_line(src), ast_col(src))
            return -1
    else:
        if ast_kind(body) == EXPR_BLOCK:
            check_error(EC_TF_ARG_TYPE, "Block lambda requires an explicit return type", ast_line(src), ast_col(src))
            return -1
        // Infer the expression body in a temporary scope. Parameters are bound
        // so the body can use them; any other local/parameter is a capture.
        push_scope()
        g_lambda_outer_sym_count = g_sym_count
        j: mut = 0
        loop:
            if j >= pc:
                break
            def_sym(decodeField(names, j * 8, signedLittleEndianField(8)), SYM_PARAM, decodeField(tis, j * 8, signedLittleEndianField(8)), -1)
            j = j + 1
        saved_active := g_lambda_capture_active
        saved_count := g_lambda_param_count
        lambda_cap_reset()
        g_lambda_capture_active = 1
        g_capture_record = 1
        g_lambda_param_count = 0
        grow_lambda_params(pc)
        j = 0
        loop:
            if j >= pc:
                break
            encodeField(g_lambda_param_names, j * 8, decodeField(names, j * 8, signedLittleEndianField(8)), littleEndianField(8))
            j = j + 1
        g_lambda_param_count = pc
        bti := infer_expr(body)
        g_lambda_capture_active = saved_active
        g_capture_record = 0
        g_lambda_param_count = saved_count
        pop_scope()
        if bti == ti_error():
            return -1
        ret_ti = bti
        if expected_ti >= 0 && is_fn_ti(expected_ti) && !graph_type_equal(ret_ti, fn_sig_ret_ti(expected_ti)):
            check_error(EC_TF_ARG_TYPE, "Lambda return type mismatch: expected '" + type_display(fn_sig_ret_ti(expected_ti)) + "', got '" + type_display(ret_ti) + "'", ast_line(src), ast_col(src))
            return -1
        rn := alloc_node(EXPR_RETURN, body, 0, 0, 0, 0, 0, ast_lo(src), ast_hi(src))
        block_body = graph_block_one(rn, src)
    if g_lambda_cap_count > 0:
        cf := make_closure_func(names, tis, pc, ret_ti, block_body, src)
        cj: mut = 0
        loop:
            if cj >= g_lambda_cap_count:
                break
            closure_cap_add(cf, decodeField(g_lambda_cap_names, cj * 8, signedLittleEndianField(8)), decodeField(g_lambda_cap_tis, cj * 8, signedLittleEndianField(8)), decodeField(g_lambda_cap_muts, cj * 8, signedLittleEndianField(8)))
            cj = cj + 1
        return cf
    return make_graph_func("lambda", names, tis, pc, ret_ti, block_body, src)

// Create the hidden lambda function and record its materialization site. The
// decision itself is computed after all bodies are checked (closure_mat_analyze),
// because the escape status comes from the use-set of the receiving binding.
fn make_lambda_func(node: int, expected_ti: int, src: int) -> int:
    fi := make_lambda_func_impl(node, expected_ti, src)
    if fi >= 0:
        closure_mat_add(fi)
    return fi

// Resolve a function type node. The parameter wrappers are EXPR_ARG nodes
// (a=type node, b=next); the return type is in c.
fn res_fn_type_node(node: int, func_fi: int) -> int:
    pc := ast_b(node)
    ret_node := ast_c(node)
    params := alloc((pc + 1) * 8)
    i: mut = 0
    cur: mut = ast_a(node)
    loop:
        if i >= pc || cur < 0:
            break
        tn := ast_a(cur)
        ti: mut = TI_UNIT
        if func_fi >= 0:
            ti = res_call_type(tn, func_fi)
        else:
            ti = res_type_node(tn)
        encodeField(params, i * 8, ti, littleEndianField(8))
        cur = ast_b(cur)
        i = i + 1
    ret_ti: mut = TI_UNIT
    if func_fi >= 0:
        ret_ti = res_call_type(ret_node, func_fi)
    else:
        ret_ti = res_type_node(ret_node)
    return fn_type_ti(params, pc, ret_ti)

fn res_type_node(node: int) -> int:
    if node < 0:
        return TI_UNIT
    if ast_kind(node) == EXPR_FN_TYPE:
        return res_fn_type_node(node, -1)
    if ast_kind(node) == 0:
        // Base type node: type_val = TY_*
        // 8 条内联分支改为单表 `ty_code_to_ti`（尾部回落显式写出，不藏表里）；
        //  本站点域 = {INT,DEX,BOOL,STRING,UNIT,NEVER,CHAR} ∪ {7 = dyn 码}，与 res_call_type 的
        //  唯一语义差 = NEVER 格（该函数无此格，见其注）。域外（如 TY_DEX_S=8/未知码）落 TI_UNIT。
        tv := ast_type_val(node)
        mapped: mut = ty_code_to_ti(tv)
        if mapped < 0:
            mapped = TI_UNIT
        return mapped
    if ast_kind(node) == EXPR_IDENT:
        // Named type: int_val = name string index
        name_idx := ast_int_val(node)
        if streq(istr_get(name_idx), "Self") != 0:
            // `Self` is the enclosing impl type. It is derived from the current
            // method's mangled name "Type.method"; there is no separate table.
            self_ti := self_type_of_current_fn()
            if self_ti >= 0:
                return self_ti
            check_error(EC_N_UNDEFINED, "Self is only available inside an impl method", ast_line(node), ast_col(node))
            return ti_error()
        si := find_gsym_kind(name_idx, SYM_TYPE)
        if si >= 0 && sym_kind(si) == SYM_TYPE:
            return sym_type(si)
        // Declaration collection runs with g_cur_lib = -1: forward references
        // are allowed there. Inside a function body an unresolved name means the
        // type is absent or belongs to another library without `pub`.
        if g_cur_lib >= 0:
            check_error(EC_N_UNDEFINED, "Undefined type '" + istr_get(name_idx) + "'", ast_line(node), ast_col(node))
            return ti_error()
        return alloc_named_type(name_idx)
    if ast_kind(node) == EXPR_TUPLE:
        // Tuple type `(A, B)`: a = first wrapper (contiguous), b = member count,
        // wrapper.a = member type node. The TYP_TUPLE term stores member types in
        // g_gen_apply_data; infer elements first, then append in one pass so a
        // nested tuple/apply resolution cannot move the write cursor.
        w0 := ast_a(node)
        cnt := ast_b(node)
        tis : string, mut
        if cnt > 0:
            tis = alloc(cnt * 8)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            encodeField(tis, i * 8, res_type_node(ast_a(w0 + i)), littleEndianField(8))
            i = i + 1
        ns := g_gen_apply_data_count
        grow_gen_apply_data(ns + cnt)
        i2: mut = 0
        loop:
            if i2 >= cnt:
                break
            encodeField(g_gen_apply_data, (ns + i2) * 8, decodeField(tis, i2 * 8, signedLittleEndianField(8)), littleEndianField(8))
            i2 = i2 + 1
        g_gen_apply_data_count = ns + cnt
        return alloc_type(TYP_TUPLE, cnt, ns)
    if ast_kind(node) == EXPR_ARRAY:
        // Representation-layer concept: `[T; N]` has no constructor identity in the
        // type system. Its semantics belong to product (N-ary aggregate), the
        // sequence interface plus length constraints, or F11 length facts. The
        // syntax is kept as an inline-capacity representation hint, at the mapping
        // parameter layer. It takes effect or degrades with the instance selection
        // and can be ignored by non-classic mappings. See
        // See the language surface narrowing design under docs/superpowers/specs,
        // section 1.
        // Array type [T; N] or slice type [T] (size 0)
        elem := res_type_node(ast_a(node))
        sz := ast_int_val(node)
        if sz == 0:
            return alloc_type(TYP_SLICE, elem, 0)
        return alloc_type(TYP_ARRAY, elem, sz)
    if ast_kind(node) == EXPR_REFTYPE:
        // Reference type &T or &mut T
        inner := res_type_node(ast_a(node))
        mut_flag := ast_int_val(node)
        return alloc_type(TYP_REF, inner, mut_flag)
    if ast_kind(node) == EXPR_PTRTYPE:
        // Pointer type *T / *mut T. extra = address_space + 2*mut; the parser
        // writes the mut bit to int_val and the free-pointer marker (external
        // address space) to data when a declaration is initialized from an
        // integer address.
        inner := res_type_node(ast_a(node))
        return alloc_type(TYP_PTR, inner, ptr_extra(ast_data(node), ast_int_val(node)))
    if ast_kind(node) == EXPR_OPTIONAL:
        // `T?` = `T ∪ null`（spec 第 5.4 节），行 = TYP_OPTIONAL(data = 内层行)。
        // 语义分三层：1. 桥接把本条类型记录译作 union(内层项, null 原子项)（ty_shadow.cr）；
        // 2. 引擎按普通联合项判定，包含、等价、不相交和穷尽性都走既有 DNF 路径；
        // 3. 判定点（type_compat_strict 等）不变：int 可以进入 int ∪ null，反向不行。
        // 本条记录没有名字，不进入 named_dedup。内容相同的两条记录在引擎侧译成同一个项（DAG 去重），
        // 因此判定等价。
        inner := res_type_node(ast_a(node))
        return alloc_type(TYP_OPTIONAL, inner, 0)
    if ast_kind(node) == EXPR_GENERIC_APPLY:
        // Generic application: Box[int]
        name_idx := ast_a(node)
        first_arg_node := ast_b(node)
        arg_count := ast_c(node)
        si := find_gsym_kind(name_idx, SYM_TYPE)
        if si < 0 || sym_kind(si) != SYM_TYPE:
            check_error(EC_N_GENERIC_TYPE, "Undefined type in generic application", ast_line(node), ast_col(node))
            return TI_UNIT
        base_ti := sym_type(si)
        // 实参类型解析会向 g_gen_apply_data 追加数据，嵌套应用 Box[Box[int]] 的内层携带值
        // 也不例外。因此先解析进暂存，后一次性认领连续块。先认领再逐参解析会让内层 append
        // 冲掉外层的 count 槽和后续携带值槽，导致 Box[Box[int]] 的字段和返回位被误判。
        args : string, mut
        if arg_count > 0:
            args = alloc(arg_count * 8)
            ai: mut = 0
            an: mut = first_arg_node
            loop:
                if ai >= arg_count:
                    break
                encodeField(args, ai * 8, res_type_node(an), littleEndianField(8))
                ai = ai + 1
                an = an + 1
        // 实例化点的结构/枚举泛型约束检查（`Box[T: I]` 的 `Box[P]`）。
        // 判定 = ty_sub（本质轴）+ 反例诊断；用户接口约束 = -1 零动作。
        gen_inst_constr_check(node, find_struct(name_idx), find_enum(name_idx), args, arg_count)
        // Store args in g_gen_apply_data: [count, arg1, arg2, ...]
        data_start := g_gen_apply_data_count
        grow_gen_apply_data(data_start + 1 + arg_count)
        encodeField(g_gen_apply_data, data_start * 8, arg_count, littleEndianField(8))
        ai2: mut = 0
        loop:
            if ai2 >= arg_count:
                break
            encodeField(g_gen_apply_data, (data_start + 1 + ai2) * 8, decodeField(args, ai2 * 8, signedLittleEndianField(8)), littleEndianField(8))
            ai2 = ai2 + 1
        g_gen_apply_data_count = data_start + 1 + arg_count
        return alloc_type(TYP_GENERIC_APPLY, base_ti, data_start)
    return TI_UNIT

fn struct_hash_rebuild():
    ncap: mut = 64
    if g_struct_count * 2 > ncap:
        ncap = g_struct_count * 2
    heads := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(heads, i * 8, -1, littleEndianField(8))
        i = i + 1
    nexts := alloc((g_struct_count + 1) * 8)
    i = g_struct_count - 1
    loop:
        if i < 0:
            break
        ni := si_name(i)
        if ni >= 0:
            b := bitAnd(ni, ncap - 1)
            encodeField(nexts, i * 8, decodeField(heads, b * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(heads, b * 8, i, littleEndianField(8))
        else:
            encodeField(nexts, i * 8, -1, littleEndianField(8))
        i = i - 1
    g_struct_hash = heads
    g_struct_next = nexts
    g_struct_hash_cap = ncap
    g_struct_indexed_count = g_struct_count

fn find_struct(name_idx: int) -> int:
    if name_idx < 0:
        return -1
    if g_struct_hash_cap == 0 || g_struct_indexed_count != g_struct_count:
        struct_hash_rebuild()
    b := bitAnd(name_idx, g_struct_hash_cap - 1)
    i := decodeField(g_struct_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if si_hidden_gen(i) == 0 && si_name(i) == name_idx:
            return i
        i = decodeField(g_struct_next, i * 8, signedLittleEndianField(8))
    return -1

fn enum_hash_rebuild():
    ncap: mut = 64
    if g_enum_count * 2 > ncap:
        ncap = g_enum_count * 2
    heads := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(heads, i * 8, -1, littleEndianField(8))
        i = i + 1
    nexts := alloc((g_enum_count + 1) * 8)
    i = g_enum_count - 1
    loop:
        if i < 0:
            break
        ni := ei_name(i)
        if ni >= 0:
            b := bitAnd(ni, ncap - 1)
            encodeField(nexts, i * 8, decodeField(heads, b * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(heads, b * 8, i, littleEndianField(8))
        else:
            encodeField(nexts, i * 8, -1, littleEndianField(8))
        i = i - 1
    g_enum_hash = heads
    g_enum_next = nexts
    g_enum_hash_cap = ncap
    g_enum_indexed_count = g_enum_count

fn find_enum_by_ni(name_idx: int) -> int:
    if name_idx < 0:
        return -1
    if g_enum_hash_cap == 0 || g_enum_indexed_count != g_enum_count:
        enum_hash_rebuild()
    b := bitAnd(name_idx, g_enum_hash_cap - 1)
    i := decodeField(g_enum_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if ei_hidden_gen(i) == 0 && ei_name(i) == name_idx:
            return i
        i = decodeField(g_enum_next, i * 8, signedLittleEndianField(8))
    return -1

fn find_enum(name_idx: int) -> int:
    if g_cur_lib < 0:
        return find_enum_by_ni(name_idx)
    rec := decl_map_find_unique(name_idx)
    if rec >= 0:
        if decodeField(g_decl_map, rec * 40 + 8, signedLittleEndianField(8)) == DECL_ENUM && decodeField(g_decl_map, rec * 40, signedLittleEndianField(8)) != name_idx:
            return find_enum_by_ni(name_idx)
    si := find_gsym_kind(name_idx, SYM_TYPE)
    if si < 0 || sym_kind(si) != SYM_TYPE:
        if g_cur_lib < 0:
            return find_enum_by_ni(name_idx)
        return -1
    ti := sym_type(si)
    if ti >= 0 && ti < g_type_count && get_type_kind(ti) == TYP_NAMED:
        return find_enum_by_ni(get_type_data(ti))
    if g_cur_lib < 0:
        return find_enum_by_ni(name_idx)
    return -1

// Infer the interface constraint for an unconstrained generic parameter from a
// method call. Returns the interface name index when exactly one interface
// declares the method; -1 when none or multiple (ambiguous).
fn infer_iface_for_method(method_ni: int) -> int:
    found: mut = -1
    hits: mut = 0
    ii: mut = 0
    loop:
        if ii >= g_iface_count:
            break
        mc := decodeField(g_ifaces, ii * ESZ_IFACEINFO + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
        mi: mut = 0
        loop:
            if mi >= mc:
                break
            mb := ii * ESZ_IFACEINFO + OFF_IF_METHODS + mi * ESZ_IFMETHOD
            if decodeField(g_ifaces, mb + OFF_IFM_NAME, signedLittleEndianField(8)) == method_ni:
                found = decodeField(g_ifaces, ii * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8))
                hits = hits + 1
                break
            mi = mi + 1
        ii = ii + 1
    if hits == 1:
        return found
    return -1

// Number of interfaces that declare this method name. Used to distinguish
// "no constraint can be inferred" (0) from a genuinely ambiguous method set.
fn count_iface_for_method(method_ni: int) -> int:
    hits: mut = 0
    ii: mut = 0
    loop:
        if ii >= g_iface_count:
            break
        mc := decodeField(g_ifaces, ii * ESZ_IFACEINFO + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
        mi: mut = 0
        loop:
            if mi >= mc:
                break
            mb := ii * ESZ_IFACEINFO + OFF_IF_METHODS + mi * ESZ_IFMETHOD
            if decodeField(g_ifaces, mb + OFF_IFM_NAME, signedLittleEndianField(8)) == method_ni:
                hits = hits + 1
                break
            mi = mi + 1
        ii = ii + 1
    return hits

// Ambiguous method name: choose the unique interface whose method return type
// matches the enclosing function's declared/inferred return type. This is the
// V4 disambiguation rule when several interfaces declare the same method name.
fn infer_iface_for_method_ret(method_ni: int, want_ti: int) -> int:
    found: mut = -1
    hits: mut = 0
    ii: mut = 0
    loop:
        if ii >= g_iface_count:
            break
        mc := decodeField(g_ifaces, ii * ESZ_IFACEINFO + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
        mi: mut = 0
        loop:
            if mi >= mc:
                break
            mb := ii * ESZ_IFACEINFO + OFF_IF_METHODS + mi * ESZ_IFMETHOD
            if decodeField(g_ifaces, mb + OFF_IFM_NAME, signedLittleEndianField(8)) == method_ni:
                rti := ty_code_to_ti(decodeField(g_ifaces, mb + OFF_IFM_RET_TI, signedLittleEndianField(8)))
                if rti >= 0 && rti == want_ti:
                    found = decodeField(g_ifaces, ii * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8))
                    hits = hits + 1
                break
            mi = mi + 1
        ii = ii + 1
    if hits == 1:
        return found
    return -1

fn iface_hash_rebuild():
    ncap: mut = 64
    if g_iface_count * 2 > ncap:
        ncap = g_iface_count * 2
    heads := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(heads, i * 8, -1, littleEndianField(8))
        i = i + 1
    nexts := alloc((g_iface_count + 1) * 8)
    i = g_iface_count - 1
    loop:
        if i < 0:
            break
        ni := decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8))
        if ni >= 0:
            b := bitAnd(ni, ncap - 1)
            encodeField(nexts, i * 8, decodeField(heads, b * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(heads, b * 8, i, littleEndianField(8))
        else:
            encodeField(nexts, i * 8, -1, littleEndianField(8))
        i = i - 1
    g_iface_hash = heads
    g_iface_next = nexts
    g_iface_hash_cap = ncap
    g_iface_indexed_count = g_iface_count

fn find_iface_by_ni(name_ni: int) -> int:
    if name_ni < 0:
        return -1
    if g_iface_hash_cap == 0 || g_iface_indexed_count != g_iface_count:
        iface_hash_rebuild()
    b := bitAnd(name_ni, g_iface_hash_cap - 1)
    i := decodeField(g_iface_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if iface_hidden_gen(i) == 0 && decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8)) == name_ni:
            return i
        i = decodeField(g_iface_next, i * 8, signedLittleEndianField(8))
    return -1

fn find_iface(name_ni: int) -> int:
    if g_cur_lib < 0:
        return find_iface_by_ni(name_ni)
    rec := decl_map_find_unique(name_ni)
    if rec >= 0:
        if decodeField(g_decl_map, rec * 40 + 8, signedLittleEndianField(8)) == DECL_IFACE && decodeField(g_decl_map, rec * 40, signedLittleEndianField(8)) != name_ni:
            return find_iface_by_ni(name_ni)
    si := find_gsym_kind(name_ni, SYM_TYPE)
    if si < 0 || sym_kind(si) != SYM_TYPE:
        if g_cur_lib < 0:
            return find_iface_by_ni(name_ni)
        return -1
    ti := sym_type(si)
    if ti >= 0 && ti < g_type_count && get_type_kind(ti) == TYP_NAMED:
        return find_iface_by_ni(get_type_data(ti))
    if g_cur_lib < 0:
        return find_iface_by_ni(name_ni)
    return -1

// ─── 展开层的行 -> 声明入口（名字解析归 checker；展开层只读声明表）───
// ti 接受两种形态（与桥接 sh_term_of_ti 的 TYP_NAMED / TYP_GENERIC_APPLY 两分支同域）：
//  TYP_NAMED（data = 名字 ni）/ TYP_GENERIC_APPLY（data = 基型行；基型须为 TYP_NAMED）。
// -1 = 既非命名行也非泛型应用行 / 基型非命名行。只读（不改类型表、不报诊断、不分配）。
fn decl_name_of_ti(ti: int) -> int:
    if ti < 0:
        return -1
    k := get_type_kind(ti)
    if k == TYP_NAMED:
        return get_type_data(ti)
    if k == TYP_GENERIC_APPLY:
        base := get_type_data(ti)
        if get_type_kind(base) == TYP_NAMED:
            return get_type_data(base)
    return -1

// 命名/泛型应用行 -> struct 声明行（-1 = 非此二形态 / 该名字未声明为 struct）
fn find_struct_row_of(ti: int) -> int:
    ni := decl_name_of_ti(ti)
    if ni < 0:
        return -1
    return find_struct(ni)

// 同上 -> enum 声明行
fn find_enum_row_of(ti: int) -> int:
    ni := decl_name_of_ti(ti)
    if ni < 0:
        return -1
    return find_enum(ni)

fn get_type_name(ti: int) -> int:
    k := get_type_kind(ti)
    if k == TYP_NAMED:
        return get_type_data(ti)
    if k == TYP_BASE:
        d := get_type_data(ti)
        if d == TY_INT:
            return str_intern("int")
        if d == TY_DEX:
            return str_intern("dex")
        if d == TY_BOOL:
            return str_intern("bool")
        if d == TY_STRING:
            return str_intern("string")
        if d == TY_UNIT:
            return str_intern("unit")
        if d == TY_CHAR:
            return str_intern("char")
    if k == TYP_GENERIC_APPLY:
        base := get_type_data(ti)
        if get_type_kind(base) == TYP_NAMED:
            return get_type_data(base)
    return -1

// 方法解析从`Type.method` 字符串拼接 + `find_func`
// 改为表查询（`g_methods` 三元组 {type_ni, method_ni, func_name_ni}，parser 的 impl 分支
// 唯一写点；引擎侧同一入口 iface_find_method）。域等价（同一 impl 声明信息），
// This path does not call str_intern, so a missing method name does not grow the
// .ccr STR segment.
fn type_has_method(type_ni: int, method_ni: int) -> bool:
    if iface_find_method(type_ni, method_ni) < 0:
        return false
    return true

// 接口满足判定（bool 类型；语义 = 引擎轴 C 用户判断条件的同一实现 `iface_user_satisfies_ii`，
// 见 type_engine.cr：方法名表查询 + 接收者模式 + 签名项引擎判定）。保持 bool 返回值的理由 =
// 调用点（泛型约束的函数调用位点）的既有语义不能判定为满足，因此报 TG02逐字不变（措辞/去重/
// 本函数不改变 rc；判定结果由 iface_satisfies 和 iface_user_satisfies 承担。
fn check_iface(type_ni: int, iface_ii: int) -> bool:
    if iface_user_satisfies_ii(type_ni, iface_ii) == 1:
        return true
    return false

// ─── 泛型约束：保留、实例化判定、反例 ───
// fn f[T] 的约束为 ⊤；fn f[T: I] 的约束为类型项 I。结构泛型和枚举泛型同样保存约束。
// 实例化检查使用 ty_sub(实参, 约束)，失败时给出非空反例 tt_witness。
//
// 本质轴（约束项是原生或已声明类型名）由 gen_constr_satisfied 走引擎判定。
// 用户轴（I 是 interface 名）由 iface_satisfies 判定。两个站点的规则不同：
//  函数调用点 gen_constr_satisfied 只接受 1；0 和 -1 走既有 check_iface 名拼接路径，
//  诊断措辞、去重和返回码保持不变。
//  结构/枚举实例化点 gen_inst_constr_satisfied 直接取 iface_satisfies 的布尔结果，0 报 TG02。
//
// 判定约定：-1 一律不判，不得当作 0 或 1。预算隔离与 ti_subsumes 相同。
fn gen_constr_type_ti(c_ni: int) -> int:
    if c_ni < 0:
        return -1
    s := istr_get(c_ni)
    if streq(s, "int") != 0:
        return TI_INT
    if streq(s, "dex") != 0:
        return TI_DEX
    if streq(s, "bool") != 0:
        return TI_BOOL
    if streq(s, "string") != 0:
        return TI_STR
    if streq(s, "char") != 0:
        return TI_CHAR
    if streq(s, "unit") != 0:
        return TI_UNIT
    if streq(s, "never") != 0:
        return TI_NEVER
    if streq(s, "dyn") != 0:
        return TI_DYN
    si := find_gsym_kind(c_ni, SYM_TYPE)
    if si >= 0 && sym_kind(si) == SYM_TYPE:
        return sym_type(si)
    return -1

// 约束满足判定结果：1 = 满足，0 = 违反，-1 = 不判（名字不是类型或接口，或桥接失败）。
// 1/0/-1 原样返回，不把 -1 折成 0 或 1。
fn gen_constr_satisfied(c_ni: int, arg_ti: int) -> int:
    if c_ni < 0 || arg_ti < 0:
        return -1
    if find_iface(c_ni) >= 0:
        // 用户轴：iface_satisfies 返回 1 时提前返回，省一次名字拼接和查表。0 与 -1 走下方
        // 既有 check_iface 名拼接路径，保持诊断措辞、去重和返回码不变。iface_user_satisfies
        // 与 check_iface 判定同一点，因此两条路径不会给出不同结论。
        s := iface_satisfies(arg_ti, c_ni)
        if s == 1:
            return 1
        return -1
    cti := gen_constr_type_ti(c_ni)
    if cti < 0:
        return -1
    // 非类型名（未定义名等）：不判、不发明诊断
    a := sh_term_of_ti(arg_ti)
    b := sh_term_of_ti(cti)
    if a < 0 || b < 0:
        return -1
    // 桥接缺口，因此不判
    ty_budget_reset(200000)
    s := ty_sub(a, b)
    ty_budget_reset(200000)
    return s                                      // 1/0/-1 直传

// 结构/枚举实例化点的约束判定：用户轴直接取 iface_satisfies 的布尔结果，不回落。函数调用点
// 的消息和去重规则与本函数无关。1/0/-1 原样返回：1 满足，0 违反，-1 不判，调用方在 -1 时不动。
fn gen_inst_constr_satisfied(c_ni: int, arg_ti: int) -> int:
    if c_ni < 0 || arg_ti < 0:
        return -1
    if find_iface(c_ni) >= 0:
        return iface_satisfies(arg_ti, c_ni)
    return gen_constr_satisfied(c_ni, arg_ti)

// 反例文本（诊断用）：`实参 \ 约束` 的具体值。判定结果 -1 / 反例不可得 -> ""（不谎报反例）。
fn gen_constr_witness_str(arg_ti: int, c_ni: int) -> string:
    cti := gen_constr_type_ti(c_ni)
    if cti < 0:
        return ""
    a := sh_term_of_ti(arg_ti)
    b := sh_term_of_ti(cti)
    if a < 0 || b < 0:
        return ""
    ty_budget_reset(200000)
    w := tt_witness(a, b)
    ty_budget_reset(200000)
    if w < 0:
        return ""
    return tt_display(w)

// 诊断发射（措辞分派：既有接口路径的措辞/码不动；本路径 = 约束 + 反例）。码沿用
// EC_TG_BOUND（TG02，软诊断：check rc=1 / build rc=0，与既有约束检查同检查，不新增强制检查）。
fn gen_constr_raise(arg_ti: int, c_ni: int, line: int, col: int):
    // 措辞分派：接口名约束，因此与既有 check_iface 路径同措辞（"does not satisfy interface
    // 'X'"，两站点一致性；接口非类型表记录，因此反例项不可得 = 不附反例，不谎报）；类型名约束，因此
    // 既有措辞 + 反例（措措辞与反例保持不变）。
    if find_iface(c_ni) >= 0:
        msg_i := "Type '" + type_display(arg_ti) + "' does not satisfy interface '" + istr_get(c_ni) + "'"
        check_error(EC_TG_BOUND, msg_i, line, col)
        return
    msg: mut = "Type '" + type_display(arg_ti) + "' does not satisfy constraint '" + istr_get(c_ni) + "'"
    w := gen_constr_witness_str(arg_ti, c_ni)
    if strlen(w) > 0:
        msg = msg + " (counterexample: " + w + ")"
    check_error(EC_TG_BOUND, msg, line, col)

// ─── 诊断去重侧表（开放寻址，16B/条 {key, 1}；key = node * MAX_GENERICS + gi）───
// 为何需要：实例化点的判定函数（res_type_node / res_call_type）按语法出现点调用，同一
// AST 节点可被多次解析（字段访问、多次引用同一注解…），且 `check_error` 无去重，因此不去重即
// 同一条约束违反被打印多次。键 = (节点, 形参下标)，同节点不同形参各报一条（信息不丢）。
// 生命周期同 named_dedup（init_types 置 cap=0 -> 惰性重建）；键含 AST 节点下标，因此随编译期作废。
fn gen_constr_seen_init():
    if g_constr_seen_cap > 0:
        return
    nc := 1024
    nb := alloc(nc * 16)
    i: mut = 0
    loop:
        if i >= nc:
            break
        encodeField(nb, i * 16, -1, littleEndianField(8))
        i = i + 1
    g_constr_seen = nb
    g_constr_seen_cap = nc
    g_constr_seen_count = 0

fn gen_constr_seen_reset():
    g_constr_seen_cap = 0
    g_constr_seen_count = 0

fn gen_constr_seen_probe(k: int) -> int:
    cap := g_constr_seen_cap
    p: mut = tt_mod(k, cap)
    ret: mut = -1
    loop:
        kk := decodeField(g_constr_seen, p * 16, signedLittleEndianField(8))
        if kk < 0:
            ret = p
            break
        if kk == k:
            ret = p
            break
        p = p + 1
        if p >= cap:
            p = 0
    return ret

fn gen_constr_seen_rehash():
    old := g_constr_seen
    old_cap := g_constr_seen_cap
    nc: mut = old_cap * 2
    nb := alloc(nc * 16)
    i: mut = 0
    loop:
        if i >= nc:
            break
        encodeField(nb, i * 16, -1, littleEndianField(8))
        i = i + 1
    g_constr_seen = nb
    g_constr_seen_cap = nc
    g_constr_seen_count = 0
    j: mut = 0
    loop:
        if j >= old_cap:
            break
        kk := decodeField(old, j * 16, signedLittleEndianField(8))
        if kk >= 0:
            s := gen_constr_seen_probe(kk)
            encodeField(g_constr_seen, s * 16, kk, littleEndianField(8))
            encodeField(g_constr_seen, s * 16 + 8, 1, littleEndianField(8))
            g_constr_seen_count = g_constr_seen_count + 1
        j = j + 1

// 1 = 首次（调用方报诊断），0 = 已报过（丢弃）。装填因子检查在探测前（表满 + 键不存在
// 因此开放寻址永不退出，照 named_dedup / sh_map 同款同因）。
fn gen_constr_seen_add(k: int) -> int:
    gen_constr_seen_init()
    if (g_constr_seen_count + 1) * 2 >= g_constr_seen_cap:
        gen_constr_seen_rehash()
    s: mut = gen_constr_seen_probe(k)
    if decodeField(g_constr_seen, s * 16, signedLittleEndianField(8)) == k:
        return 0
    encodeField(g_constr_seen, s * 16, k, littleEndianField(8))
    encodeField(g_constr_seen, s * 16 + 8, 1, littleEndianField(8))
    g_constr_seen_count = g_constr_seen_count + 1
    return 1

// ─── 实例化点检查（结构/枚举泛型：`Box[T: I]` 的 `Box[P]`）───
// 消费点 = res_type_node / res_call_type 的 EXPR_GENERIC_APPLY 分支（实参已解析成 ti 处）。
// sa/ea = struct/enum 声明行（-1 = 该名字不是 struct/enum， 接口泛型/未知名，零动作）。
// 实参缺位不判（不越界读）；arg_ti < 0 不判（未解析）；用户接口约束经
// gen_constr_satisfied 回 -1，因此零动作。
fn gen_inst_constr_check(app_node: int, sa: int, ea: int, args: string, arg_count: int):
    gc: mut = 0
    if sa >= 0:
        gc = si_generic_count(sa)
    else if ea >= 0:
        gc = ei_generic_count(ea)
    else:
        return
    i: mut = 0
    loop:
        if i >= gc:
            break
        if i >= arg_count:
            break
        c_ni: mut = -1
        if sa >= 0:
            c_ni = si_gen_constr(sa, i)
        else:
            c_ni = ei_gen_constr(ea, i)
        if c_ni >= 0:
            arg_ti := decodeField(args, i * 8, signedLittleEndianField(8))
            if arg_ti >= 0:
                if gen_inst_constr_satisfied(c_ni, arg_ti) == 0:
                    if gen_constr_seen_add(app_node * MAX_GENERICS + i) != 0:
                        gen_constr_raise(arg_ti, c_ni, ast_line(app_node), ast_col(app_node))
        i = i + 1

// --- First pass: collect all declarations ---

// A named type symbol carries a synthetic declaration node so the symbol's
// owning library is derived from its real declaration line (types have no
// EXPR_* declaration node of their own).
fn def_type_sym(name_idx: int, ti: int, line: int):
    def_sym(name_idx, SYM_TYPE, ti, -1)
    si := g_sym_count - 1
    // Types have no declaration node of their own. The owner comes straight from
    // the declaration line; a synthetic node would have no span.
    owner: mut = -1
    if line > 0:
        owner = lib_of_line(line)
    sym_set_owner(si, owner)
    type_pub: mut = 0
    if owner >= 0 && lib_export_find_kind(owner, name_idx, SYM_TYPE) >= 0:
        type_pub = 1
    sym_set_pub(si, type_pub)

// V6 §2.6 public API closure (Λ0 minimal form). Export the named type and the
// types reachable from its struct fields. Depth-capped; declaration identity is
// the source name, owner must match the declaring library.
// A migrated `type S = <...>` lost its v4 `pub struct` marker. Λ0 restores the
// export only when the type carries an observable public member (public method
// or public field). A type that is merely reachable from a public signature but
// has no public member stays hidden: S11 requires that case to diagnose through
// check_public_api_exposure instead of silently exposing the declaration.
fn type_has_public_member(name_ni: int, owner: int) -> int:
    sti := find_struct_by_name(name_ni)
    if sti >= 0:
        j: mut = 0
        loop:
            if j >= si_field_count(sti):
                break
            if si_field_pub(sti, j) != 0:
                return 1
            j = j + 1
    mi: mut = 0
    loop:
        if mi >= state.methods.methodCount:
            return 0
        if methodRowType(state, mi) == name_ni:
            cand_ni := methodRowMangled(state, mi)
            fi := find_func(cand_ni)
            if fi >= 0 && fn_node_is_pub(fi_ast_node(fi)) != 0:
                return 1
        mi = mi + 1
    return 0

fn export_decl_type_closure(name_ni: int, owner: int, depth: int, force: int):
    if name_ni < 0 || owner < 0 || depth > 8:
        return
    si := find_gsym_kind(name_ni, SYM_TYPE)
    if si < 0 || sym_kind(si) != SYM_TYPE || sym_owner_field(si) != owner:
        return
    if force == 0 && type_has_public_member(name_ni, owner) == 0:
        return
    if lib_export_find_kind(owner, name_ni, SYM_TYPE) < 0:
        lib_export_add(owner, name_ni, SYM_TYPE, 0)
    sym_set_pub(si, 1)
    sti := find_struct_by_name(name_ni)
    if sti >= 0:
        j: mut = 0
        loop:
            if j >= si_field_count(sti):
                break
            export_type_node_closure(si_field_type_node(sti, j), owner, depth + 1, 1)
            j = j + 1

fn export_type_node_closure(node: int, owner: int, depth: int, force: int):
    if node < 0 || depth > 8:
        return
    k := ast_kind(node)
    if k == EXPR_IDENT:
        export_decl_type_closure(ast_int_val(node), owner, depth, force)
    else if k == EXPR_REFTYPE || k == EXPR_PTRTYPE || k == EXPR_ARRAY || k == EXPR_OPTIONAL:
        export_type_node_closure(ast_a(node), owner, depth + 1, force)

// `impl I for T` resolves the interface name through the symbol table but the
// parser has no visibility context. Validate each edge from its declaration
// line so a private interface cannot be implemented across libraries.
fn check_impl_visibility():
    i: mut = 0
    loop:
        if i >= g_impl_for_count:
            break
        line := decodeField(g_impl_for_line, i * 8, signedLittleEndianField(8))
        if line > 0:
            trait_ni := decodeField(g_impl_for, i * 16, signedLittleEndianField(8))
            ctx := lib_of_line(line)
            towner := decl_owner_for_unique(trait_ni)
            if towner >= 0 && towner != ctx:
                if lib_can_import(ctx, towner) == 0 || lib_export_find_kind(towner, decl_src_for_unique(trait_ni), SYM_TYPE) < 0:
                    check_error(EC_N_UNDEFINED, "Undefined type '" + istr_get(decl_src_for_unique(trait_ni)) + "'", line, 1)
        i = i + 1

// A bare generic struct type in a parameter position (`fn f(b: Box)` where
// `Box` has an inferred field) carries no type argument. Bind each such
// occurrence to fresh function-scoped type variables, then rewrite the node to
// `Box[__bindN, ...]`. The existing monomorph path then unifies the variables
// with the concrete argument at each call site.
fn bind_bare_generic_type(node: int, fi: int) -> int:
    if node < 0 || ast_kind(node) != EXPR_IDENT:
        return node
    name_ni := ast_int_val(node)
    si := find_struct_by_name(name_ni)
    if si < 0:
        return node
    need := si_generic_count(si)
    if need <= 0:
        return node
    gc := fi_generic_count(fi)
    if gc + need > MAX_GENERICS:
        // The language guardrail is four generic parameters per declaration.
        // Leave the node untouched; the field projection will fail closed.
        return node
    ga := alloc_node(EXPR_GENERIC_APPLY, name_ni, -1, need, 0, 0, 0, ast_lo(node), ast_hi(node))
    first_arg := g_ast_count
    gi: mut = 0
    loop:
        if gi >= need:
            break
        bname := str_intern("__bind" + intStr(g_infer_name_seq))
        g_infer_name_seq = g_infer_name_seq + 1
        alloc_node(EXPR_IDENT, 0, 0, 0, bname, 0, 0, ast_lo(node), ast_hi(node))
        fi_set_generic_name(fi, gc + gi, bname)
        gi = gi + 1
    fi_set_generic_count(fi, gc + need)
    ast_set_b(ga, first_arg)
    return ga

fn bind_bare_generic_params():
    saved_lib := g_cur_lib
    fi: mut = 0
    loop:
        if fi >= g_func_count:
            break
        fn_node := fi_ast_node(fi)
        if fn_node >= 0 && ast_kind(fn_node) == EXPR_FN:
            g_cur_lib = lib_of_node(fn_node)
            pc := ast_c(fn_node)
            pn: mut = ast_b(fn_node)
            pi: mut = 0
            loop:
                if pi >= pc || pn < 0 || pn >= g_ast_count:
                    break
                if ast_kind(pn) == EXPR_PARAM:
                    orig := ast_data(pn)
                    if orig >= 0 && ast_kind(orig) != 0:
                        new_node := bind_bare_generic_type(orig, fi)
                        if new_node != orig:
                            ast_set_data(pn, new_node)
                    pi = pi + 1
                pn = pn + 1
                loop:
                    if pn >= g_ast_count:
                        break
                    if ast_kind(pn) == EXPR_PARAM:
                        break
                    pn = pn + 1
        fi = fi + 1
    g_cur_lib = saved_lib


// Declaration kinds for the library declaration map.

fn decl_hash_rebuild():
    ncap: mut = 64
    if g_decl_map_count * 2 > ncap:
        ncap = g_decl_map_count * 2
    kh := alloc(ncap * 8)
    uh := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(kh, i * 8, -1, littleEndianField(8))
        encodeField(uh, i * 8, -1, littleEndianField(8))
        i = i + 1
    kn := alloc((g_decl_map_count + 1) * 8)
    un := alloc((g_decl_map_count + 1) * 8)
    i = g_decl_map_count - 1
    loop:
        if i < 0:
            break
        off := i * 40
        src := decodeField(g_decl_map, off, signedLittleEndianField(8))
        kind := decodeField(g_decl_map, off + 8, signedLittleEndianField(8))
        lib := decodeField(g_decl_map, off + 16, signedLittleEndianField(8))
        uniq := decodeField(g_decl_map, off + 24, signedLittleEndianField(8))
        kb := bitAnd(((src * 131 + kind) * 131 + lib), ncap - 1)
        encodeField(kn, i * 8, decodeField(kh, kb * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(kh, kb * 8, i, littleEndianField(8))
        ub := bitAnd(uniq, ncap - 1)
        encodeField(un, i * 8, decodeField(uh, ub * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(uh, ub * 8, i, littleEndianField(8))
        i = i - 1
    g_decl_key_hash = kh
    g_decl_key_next = kn
    g_decl_key_cap = ncap
    g_decl_key_indexed = g_decl_map_count
    g_decl_uniq_hash = uh
    g_decl_uniq_next = un
    g_decl_uniq_cap = ncap
    g_decl_uniq_indexed = g_decl_map_count

fn decl_hash_insert(idx: int):
    off := idx * 40
    src := decodeField(g_decl_map, off, signedLittleEndianField(8))
    kind := decodeField(g_decl_map, off + 8, signedLittleEndianField(8))
    lib := decodeField(g_decl_map, off + 16, signedLittleEndianField(8))
    uniq := decodeField(g_decl_map, off + 24, signedLittleEndianField(8))
    kb := bitAnd(((src * 131 + kind) * 131 + lib), g_decl_key_cap - 1)
    encodeField(g_decl_key_next, idx * 8, decodeField(g_decl_key_hash, kb * 8, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(g_decl_key_hash, kb * 8, idx, littleEndianField(8))
    ub := bitAnd(uniq, g_decl_uniq_cap - 1)
    encodeField(g_decl_uniq_next, idx * 8, decodeField(g_decl_uniq_hash, ub * 8, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(g_decl_uniq_hash, ub * 8, idx, littleEndianField(8))

fn decl_map_add(src: int, kind: int, lib: int, unique: int, ti: int):
    if g_decl_map_count == 0:
        g_decl_key_cap = 0
        g_decl_uniq_cap = 0
        g_decl_key_indexed = 0
        g_decl_uniq_indexed = 0
    grow_decl_map(g_decl_map_count + 1)
    off := g_decl_map_count * 40
    encodeField(g_decl_map, off, src, littleEndianField(8))
    encodeField(g_decl_map, off + 8, kind, littleEndianField(8))
    encodeField(g_decl_map, off + 16, lib, littleEndianField(8))
    encodeField(g_decl_map, off + 24, unique, littleEndianField(8))
    encodeField(g_decl_map, off + 32, ti, littleEndianField(8))
    g_decl_map_count = g_decl_map_count + 1
    if g_decl_key_cap == 0 || g_decl_map_count * 2 > g_decl_key_cap:
        decl_hash_rebuild()
    else:
        decl_hash_insert(g_decl_map_count - 1)
        g_decl_key_indexed = g_decl_map_count
        g_decl_uniq_indexed = g_decl_map_count

fn decl_map_find(src: int, kind: int, lib: int) -> int:
    if g_decl_map_count == 0:
        return -1
    if g_decl_key_indexed != g_decl_map_count:
        decl_hash_rebuild()
    b := bitAnd(((src * 131 + kind) * 131 + lib), g_decl_key_cap - 1)
    i := decodeField(g_decl_key_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        off := i * 40
        if decodeField(g_decl_map, off, signedLittleEndianField(8)) == src && decodeField(g_decl_map, off + 8, signedLittleEndianField(8)) == kind && decodeField(g_decl_map, off + 16, signedLittleEndianField(8)) == lib:
            return i
        i = decodeField(g_decl_key_next, i * 8, signedLittleEndianField(8))
    return -1

fn decl_map_find_unique(unique: int) -> int:
    if g_decl_map_count == 0:
        return -1
    if g_decl_uniq_indexed != g_decl_map_count:
        decl_hash_rebuild()
    b := bitAnd(unique, g_decl_uniq_cap - 1)
    i := decodeField(g_decl_uniq_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if decodeField(g_decl_map, i * 40 + 24, signedLittleEndianField(8)) == unique:
            return i
        i = decodeField(g_decl_uniq_next, i * 8, signedLittleEndianField(8))
    return -1

fn decl_src_for_unique(unique: int) -> int:
    rec := decl_map_find_unique(unique)
    if rec < 0:
        return unique
    return decodeField(g_decl_map, rec * 40, signedLittleEndianField(8))

fn decl_owner_for_unique(unique: int) -> int:
    rec := decl_map_find_unique(unique)
    if rec < 0:
        return -1
    return decodeField(g_decl_map, rec * 40 + 16, signedLittleEndianField(8))

fn decl_set_type_ti(src: int, kind: int, lib: int, ti: int):
    rec := decl_map_find(src, kind, lib)
    if rec >= 0:
        encodeField(g_decl_map, rec * 40 + 32, ti, littleEndianField(8))

// Resolve a source-level declaration name to its internal unique name for the
// given library. The exact (source, kind, lib) row wins; otherwise a single
// importable pub declaration is used. -1 = absent or ambiguous.
fn decl_unique_for(src: int, kind: int, lid: int) -> int:
    rec := decl_map_find(src, kind, lid)
    if rec >= 0:
        return decodeField(g_decl_map, rec * 40 + 24, signedLittleEndianField(8))
    if lid < 0:
        return -1
    cand: mut = -1
    i: mut = 0
    loop:
        if i >= g_decl_map_count:
            break
        off := i * 40
        if decodeField(g_decl_map, off, signedLittleEndianField(8)) == src && decodeField(g_decl_map, off + 8, signedLittleEndianField(8)) == kind:
            olib := decodeField(g_decl_map, off + 16, signedLittleEndianField(8))
            if olib != lid && lib_can_import(lid, olib) != 0 && lib_export_find_kind(olib, src, SYM_TYPE) >= 0:
                if cand >= 0:
                    return -1
                cand = decodeField(g_decl_map, off + 24, signedLittleEndianField(8))
        i = i + 1
    return cand

// Give same-named type declarations from different libraries distinct internal
// names. Source names stay on the symbols and in exports; the unique name is the
// type identity handed to TYP_NAMED, so library code and user code never share a
// layout or an interface row by accident. Collision detection runs on snapshots
// of the source names: renaming an earlier record must not hide a later
// collision.
DECL_STRUCT : int = 0
DECL_ENUM : int = 1
DECL_IFACE : int = 2
DECL_ALIAS : int = 3

fn decl_collides(srcs: string, libs: string, n: int, i: int) -> int:
    src := decodeField(srcs, i * 8, signedLittleEndianField(8))
    lib := decodeField(libs, i * 8, signedLittleEndianField(8))
    j: mut = 0
    loop:
        if j >= n:
            return 0
        if j != i && decodeField(srcs, j * 8, signedLittleEndianField(8)) == src && decodeField(libs, j * 8, signedLittleEndianField(8)) != lib:
            return 1
        j = j + 1
    return 0

fn unique_type_name(src: int, lib: int, suffix: string, i: int) -> int:
    return str_intern(istr_get(src) + "@" + lib_name(lib) + "#" + suffix + intStr(i))

fn assign_unique_struct_names():
    n := g_struct_count
    srcs := alloc(n * 8)
    libs := alloc(n * 8)
    i: mut = 0
    loop:
        if i >= n:
            break
        encodeField(srcs, i * 8, si_name(i), littleEndianField(8))
        encodeField(libs, i * 8, lib_of_line(si_decl_line(i)), littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= n:
            break
        src := decodeField(srcs, i * 8, signedLittleEndianField(8))
        lib := decodeField(libs, i * 8, signedLittleEndianField(8))
        unique: mut = src
        if decl_collides(srcs, libs, n, i) != 0:
            unique = unique_type_name(src, lib, "struct", i)
            encodeField(g_structs, i * ESZ_STRUCTINFO + OFF_SI_NAME, unique, littleEndianField(8))
        decl_map_add(src, DECL_STRUCT, lib, unique, -1)
        i = i + 1

fn assign_unique_enum_names():
    n := g_enum_count
    srcs := alloc(n * 8)
    libs := alloc(n * 8)
    i: mut = 0
    loop:
        if i >= n:
            break
        encodeField(srcs, i * 8, ei_name(i), littleEndianField(8))
        encodeField(libs, i * 8, lib_of_line(ei_decl_line(i)), littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= n:
            return
        src := decodeField(srcs, i * 8, signedLittleEndianField(8))
        lib := decodeField(libs, i * 8, signedLittleEndianField(8))
        unique: mut = src
        if decl_collides(srcs, libs, n, i) != 0:
            unique = unique_type_name(src, lib, "enum", i)
            encodeField(g_enums, i * ESZ_ENUMINFO + OFF_EI_NAME, unique, littleEndianField(8))
        decl_map_add(src, DECL_ENUM, lib, unique, -1)
        i = i + 1

fn assign_unique_iface_names():
    n := g_iface_count
    srcs := alloc(n * 8)
    libs := alloc(n * 8)
    i: mut = 0
    loop:
        if i >= n:
            break
        encodeField(srcs, i * 8, decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(libs, i * 8, lib_of_line(decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_DECL_LINE, signedLittleEndianField(8))), littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= n:
            return
        src := decodeField(srcs, i * 8, signedLittleEndianField(8))
        lib := decodeField(libs, i * 8, signedLittleEndianField(8))
        unique: mut = src
        if decl_collides(srcs, libs, n, i) != 0:
            unique = unique_type_name(src, lib, "iface", i)
            encodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_NAME, unique, littleEndianField(8))
        decl_map_add(src, DECL_IFACE, lib, unique, -1)
        i = i + 1

fn assign_unique_alias_names():
    n := g_type_alias_count
    srcs := alloc(n * 8)
    libs := alloc(n * 8)
    i: mut = 0
    loop:
        if i >= n:
            break
        encodeField(srcs, i * 8, decodeField(g_type_aliases, i * ESZ_TYPE_ALIAS + OFF_TA_NAME, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(libs, i * 8, lib_of_line(decodeField(g_type_aliases, i * ESZ_TYPE_ALIAS + OFF_TA_LINE, signedLittleEndianField(8))), littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= n:
            return
        src := decodeField(srcs, i * 8, signedLittleEndianField(8))
        lib := decodeField(libs, i * 8, signedLittleEndianField(8))
        unique: mut = src
        if decl_collides(srcs, libs, n, i) != 0:
            unique = unique_type_name(src, lib, "alias", i)
            encodeField(g_type_aliases, i * ESZ_TYPE_ALIAS + OFF_TA_NAME, unique, littleEndianField(8))
        decl_map_add(src, DECL_ALIAS, lib, unique, -1)
        i = i + 1

fn remap_method_type_keys():
    mi: mut = 0
    loop:
        if mi >= state.methods.methodCount:
            return
        type_ni := methodRowType(state, mi)
        owner := methodRowLibrary(state, mi)
        if owner >= 0:
            unique := decl_unique_for(type_ni, DECL_STRUCT, owner)
            if unique >= 0:
                methodRowSetType(state, mi, unique)
        mi = mi + 1

fn remap_impl_pairs():
    i: mut = 0
    loop:
        if i >= g_impl_for_count:
            return
        line := decodeField(g_impl_for_line, i * 8, signedLittleEndianField(8))
        if line > 0:
            lid := lib_of_line(line)
            tr := decodeField(g_impl_for, i * 16, signedLittleEndianField(8))
            ty := decodeField(g_impl_for, i * 16 + 8, signedLittleEndianField(8))
            utr: mut = decl_unique_for(tr, DECL_IFACE, lid)
            if utr < 0:
                utr = decl_unique_for(tr, DECL_STRUCT, lid)
            uty: mut = decl_unique_for(ty, DECL_STRUCT, lid)
            if uty < 0:
                uty = decl_unique_for(ty, DECL_ENUM, lid)
            if utr >= 0:
                encodeField(g_impl_for, i * 16, utr, littleEndianField(8))
            if uty >= 0:
                encodeField(g_impl_for, i * 16 + 8, uty, littleEndianField(8))
        i = i + 1

// Coherence: an impl may be foreign only when at least one side is declared in
// the implementing library, and a (interface, type) pair may be implemented
// only once.
fn type_exposes_hidden(ti: int, owner: int) -> int:
    k := get_type_kind(ti)
    if k == TYP_NAMED:
        unique := get_type_data(ti)
        if decl_owner_for_unique(unique) == owner:
            if lib_export_find_kind(owner, decl_src_for_unique(unique), SYM_TYPE) < 0:
                return 1
        return 0
    if k == TYP_GENERIC_APPLY:
        if type_exposes_hidden(get_type_data(ti), owner) != 0:
            return 1
        start := get_type_extra(ti)
        cnt := decodeField(g_gen_apply_data, start * 8, signedLittleEndianField(8))
        i: mut = 0
        loop:
            if i >= cnt:
                break
            if type_exposes_hidden(decodeField(g_gen_apply_data, (start + 1 + i) * 8, signedLittleEndianField(8)), owner) != 0:
                return 1
            i = i + 1
        return 0
    if k == TYP_ARRAY || k == TYP_SLICE || k == TYP_REF || k == TYP_PTR || k == TYP_OPTIONAL:
        return type_exposes_hidden(get_type_data(ti), owner)
    return 0

fn node_exposes_hidden(node: int, owner: int) -> int:
    if node < 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_IDENT:
        si := find_gsym_kind(ast_int_val(node), SYM_TYPE)
        if si >= 0 && sym_kind(si) == SYM_TYPE:
            return type_exposes_hidden(sym_type(si), owner)
        return 0
    if k == EXPR_GENERIC_APPLY:
        si := find_gsym_kind(ast_a(node), SYM_TYPE)
        if si >= 0 && sym_kind(si) == SYM_TYPE:
            if type_exposes_hidden(sym_type(si), owner) != 0:
                return 1
        cnt := ast_c(node)
        an: mut = ast_b(node)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            if node_exposes_hidden(an, owner) != 0:
                return 1
            an = an + 1
            i = i + 1
        return 0
    if k == EXPR_ARRAY || k == EXPR_REFTYPE || k == EXPR_PTRTYPE || k == EXPR_OPTIONAL:
        return node_exposes_hidden(ast_a(node), owner)
    return 0

fn check_public_api_exposure():
    saved_lib := g_cur_lib
    i: mut = 0
    loop:
        if i >= g_func_count:
            break
        if fi_hidden(i) != 0:
            i = i + 1
            next
        fn_node := fi_ast_node(i)
        if fn_node >= 0 && fn_node_is_pub(fn_node) != 0:
            owner := func_owner(i)
            if owner >= 0:
                g_cur_lib = owner
                rtn := ast_type_val(fn_node)
                if rtn > 0 && ast_kind(rtn) != 0 && node_exposes_hidden(rtn, owner) != 0:
                    print("warning: public function '")
                    print(istr_get(fi_name(i)))
                    println("' exposes a library-private type")
                pn: mut = ast_b(fn_node)
                pc := ast_c(fn_node)
                pi: mut = 0
                loop:
                    if pi >= pc || pn < 0:
                        break
                    if ast_kind(pn) == EXPR_PARAM:
                        tn := ast_data(pn)
                        if tn >= 0 && ast_kind(tn) != 0 && node_exposes_hidden(tn, owner) != 0:
                            print("warning: public function '")
                            print(istr_get(fi_name(i)))
                            println("' has a parameter exposing a library-private type")
                        pi = pi + 1
                    pn = pn + 1
                    loop:
                        if pn >= g_ast_count:
                            break
                        if ast_kind(pn) == EXPR_PARAM:
                            break
                        pn = pn + 1
        i = i + 1
    i = 0
    loop:
        if i >= g_global_let_count:
            break
        node := decodeField(g_global_lets, i * 8, signedLittleEndianField(8))
        owner := lib_of_node(node)
        if owner >= 0:
            g_cur_lib = owner
            si := find_gsym_kind(ast_a(node), SYM_GLOBAL)
            if si >= 0 && sym_kind(si) == SYM_GLOBAL && sym_pub_field(si) != 0:
                tn := ast_b(node)
                if tn >= 0 && node_exposes_hidden(tn, owner) != 0:
                    print("warning: public global '")
                    print(istr_get(ast_a(node)))
                    println("' exposes a library-private type")
        i = i + 1
    g_cur_lib = saved_lib

fn check_impl_coherence():
    i: mut = 0
    loop:
        if i >= g_impl_for_count:
            return
        line := decodeField(g_impl_for_line, i * 8, signedLittleEndianField(8))
        if line > 0:
            ctx := lib_of_line(line)
            trait_ni := decodeField(g_impl_for, i * 16, signedLittleEndianField(8))
            type_ni := decodeField(g_impl_for, i * 16 + 8, signedLittleEndianField(8))
            towner := decl_owner_for_unique(trait_ni)
            yowner := decl_owner_for_unique(type_ni)
            if towner >= 0 && towner != ctx:
                if yowner < 0 || yowner != ctx:
                    check_error(EC_N_UNDEFINED, "Orphan impl: interface '" + istr_get(decl_src_for_unique(trait_ni)) + "' and type '" + istr_get(decl_src_for_unique(type_ni)) + "' are both foreign", line, 1)
            j: mut = 0
            loop:
                if j >= i:
                    break
                if decodeField(g_impl_for, j * 16, signedLittleEndianField(8)) == trait_ni && decodeField(g_impl_for, j * 16 + 8, signedLittleEndianField(8)) == type_ni:
                    check_error(EC_N_DUPLICATE, "Conflicting impl for interface '" + istr_get(decl_src_for_unique(trait_ni)) + "' and type '" + istr_get(decl_src_for_unique(type_ni)) + "'", line, 1)
                    break
                j = j + 1
        i = i + 1

fn func_hash_rebuild():
    ncap: mut = 64
    if g_func_count * 2 > ncap:
        ncap = g_func_count * 2
    heads := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(heads, i * 8, -1, littleEndianField(8))
        i = i + 1
    nexts := alloc((g_func_count + 1) * 8)
    i = g_func_count - 1
    loop:
        if i < 0:
            break
        b := bitAnd((fi_name(i) * 131 + func_owner(i)), ncap - 1)
        encodeField(nexts, i * 8, decodeField(heads, b * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(heads, b * 8, i, littleEndianField(8))
        i = i - 1
    g_func_hash = heads
    g_func_next = nexts
    g_func_hash_cap = ncap
    g_func_indexed_count = g_func_count

fn find_func_owned(name_idx: int, owner: int) -> int:
    if g_func_hash_cap == 0 || g_func_indexed_count != g_func_count:
        func_hash_rebuild()
    b := bitAnd((name_idx * 131 + owner), g_func_hash_cap - 1)
    i := decodeField(g_func_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if fi_name(i) == name_idx && func_owner(i) == owner:
            return i
        i = decodeField(g_func_next, i * 8, signedLittleEndianField(8))
    return -1

fn assign_unique_func_links():
    if g_func_count == 0:
        return
    cap: mut = 64
    loop:
        if cap >= g_func_count * 2:
            break
        cap = cap * 2
    names := alloc(cap * 8)
    owners := alloc(cap * 8)
    multi := alloc(cap * 8)
    i: mut = 0
    loop:
        if i >= cap:
            break
        encodeField(names, i * 8, -1, littleEndianField(8))
        encodeField(owners, i * 8, -1, littleEndianField(8))
        encodeField(multi, i * 8, 0, littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= g_func_count:
            break
        ni := fi_name(i)
        ow := func_owner(i)
        b := bitAnd(ni, cap - 1)
        loop:
            seen := decodeField(names, b * 8, signedLittleEndianField(8))
            if seen < 0:
                encodeField(names, b * 8, ni, littleEndianField(8))
                encodeField(owners, b * 8, ow, littleEndianField(8))
                break
            if seen == ni:
                if decodeField(owners, b * 8, signedLittleEndianField(8)) != ow:
                    encodeField(multi, b * 8, 1, littleEndianField(8))
                break
            b = bitAnd(b + 1, cap - 1)
        i = i + 1
    i = 0
    loop:
        if i >= g_func_count:
            break
        ni := fi_name(i)
        b := bitAnd(ni, cap - 1)
        loop:
            seen := decodeField(names, b * 8, signedLittleEndianField(8))
            if seen == ni:
                if decodeField(multi, b * 8, signedLittleEndianField(8)) != 0:
                    owner := func_owner(i)
                    func_set_link(i, str_intern(istr_get(ni) + "@" + lib_name(owner) + "#fn" + intStr(i)))
                break
            b = bitAnd(b + 1, cap - 1)
        i = i + 1

fn find_decl_fn_sym(name_idx: int, owner: int) -> int:
    if name_idx < 0 || name_idx >= g_sym_name_cap:
        return -1
    i := decodeField(g_sym_name_last, name_idx * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if sym_kind(i) == SYM_FN && sym_owner_field(i) == owner:
            return i
        i = decodeField(g_sym_next, i * 8, signedLittleEndianField(8))
    return -1

fn collect_decls():
    saved_lib := g_cur_lib
    i: mut = 0
    assign_unique_struct_names()
    assign_unique_enum_names()
    assign_unique_iface_names()
    assign_unique_alias_names()
    remap_method_type_keys()
    // First: register all struct types
    loop:
        if i >= g_struct_count:
            break
        if si_hidden_gen(i) != 0:
            i = i + 1
            next
        unique_name := si_name(i)
        src_name := decl_src_for_unique(unique_name)
        type_idx := alloc_named_type(unique_name)
        def_type_sym(src_name, type_idx, si_decl_line(i))
        decl_set_type_ti(src_name, DECL_STRUCT, lib_of_line(si_decl_line(i)), type_idx)
        i = i + 1
    // Resolve struct field types now that all struct names are registered
    i = 0
    loop:
        if i >= g_struct_count:
            break
        j: mut = 0
        loop:
            if j >= si_field_count(i):
                break
            // Field types were stored by parser as unpack_type() results (TY_* or 0)
            // We need to resolve them — but they're stored as ints, not nodes.
            // For now, leave as-is; fields are resolved during type inference.
            j = j + 1
        i = i + 1
    // Register struct generic params for type resolution
    i = 0
    loop:
        if i >= g_struct_count:
            break
        gc := si_generic_count(i)
        if gc > 0:
            gj: mut = 0
            loop:
                if gj >= gc:
                    break
                gname_ni := si_generic_name(i, gj)
                g_ti := alloc_type(TYP_GENERIC_PARAM, gname_ni, 0)
                grow_gen_params(g_gen_param_count + 2)
                encodeField(g_gen_params, g_gen_param_count * 8, gname_ni, littleEndianField(8))
                encodeField(g_gen_params, (g_gen_param_count + 1) * 8, g_ti, littleEndianField(8))
                g_gen_param_count = g_gen_param_count + 2
                def_sym(gname_ni, SYM_TYPE, g_ti, -1)
                gj = gj + 1
        i = i + 1
    // Register all interface types
    i = 0
    loop:
        if i >= g_iface_count:
            break
        if iface_hidden_gen(i) != 0:
            i = i + 1
            next
        unique_name := decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8))
        src_name := decl_src_for_unique(unique_name)
        type_idx := alloc_named_type(unique_name)
        iface_line := decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_DECL_LINE, signedLittleEndianField(8))
        def_type_sym(src_name, type_idx, iface_line)
        decl_set_type_ti(src_name, DECL_IFACE, lib_of_line(iface_line), type_idx)
        i = i + 1
    // Built-in Option registration is not present. No named type called Option is
    // registered automatically. T? is parsed as EXPR_OPTIONAL, which maps to
    // TYP_OPTIONAL and directly represents T union null.
    // 名字路径会把可选绑在一个用户可重名的标识符上；用户声明 enum Option 时，T? 的含义
    // 会随之改变。退役后 Option 不是语言内建名，用户声明 enum Option 按普通枚举解析。
    // Some 和 None 由 EXPR_ENUM_CONSTRUCTOR 按关键字给 TYP_OPTIONAL 或 TYP_NULL 行，
    // 不依赖该注册。EXPR_TRY 也改为按类型项结构解包，不再比较 Option 或 Result 名字。

    // Register all enum types and their variant constructors
    i = 0
    loop:
        if i >= g_enum_count:
            break
        if ei_hidden_gen(i) != 0:
            i = i + 1
            next
        unique_name := ei_name(i)
        src_name := decl_src_for_unique(unique_name)
        type_idx := alloc_named_type(unique_name)
        def_type_sym(src_name, type_idx, ei_decl_line(i))
        decl_set_type_ti(src_name, DECL_ENUM, lib_of_line(ei_decl_line(i)), type_idx)
        // Register each variant as a function returning the enum type
        vi: mut = 0
        loop:
            if vi >= ei_variant_count(i):
                break
            vname_idx := ei_variant_name(i, vi)
            def_decl_variant_sym(vname_idx, type_idx, src_name, ei_decl_line(i))
            vi = vi + 1
        i = i + 1

    // Register enum generic params for type resolution
    i = 0
    loop:
        if i >= g_enum_count:
            break
        gc := ei_generic_count(i)
        if gc > 0:
            gj: mut = 0
            loop:
                if gj >= gc:
                    break
                gname_ni := ei_generic_name(i, gj)
                g_ti := alloc_type(TYP_GENERIC_PARAM, gname_ni, 0)
                grow_gen_params(g_gen_param_count + 2)
                encodeField(g_gen_params, g_gen_param_count * 8, gname_ni, littleEndianField(8))
                encodeField(g_gen_params, (g_gen_param_count + 1) * 8, g_ti, littleEndianField(8))
                g_gen_param_count = g_gen_param_count + 2
                def_sym(gname_ni, SYM_TYPE, g_ti, -1)
                gj = gj + 1
        i = i + 1

    // Register type aliases
    i = 0
    loop:
        if i >= g_type_alias_count:
            break
        unique_name := decodeField(g_type_aliases, i * ESZ_TYPE_ALIAS, signedLittleEndianField(8))
        src_name := decl_src_for_unique(unique_name)
        type_node := decodeField(g_type_aliases, i * ESZ_TYPE_ALIAS + OFF_TA_TYPE, signedLittleEndianField(8))
        if ai_hidden_gen(i) != 0:
            i = i + 1
            next
        alias_line := decodeField(g_type_aliases, i * ESZ_TYPE_ALIAS + OFF_TA_LINE, signedLittleEndianField(8))
        g_cur_lib = lib_of_line(alias_line)
        ti := res_type_node(type_node)
        def_type_sym(src_name, ti, alias_line)
        decl_set_type_ti(src_name, DECL_ALIAS, g_cur_lib, ti)
        i = i + 1

    bind_bare_generic_params()

    // Register all functions. Library visibility is always enforced: same
    // library declarations are visible, cross-library ones require `pub`.
    i = 0
    loop:
        if i >= g_func_count:
            break
        if fi_hidden(i) != 0:
            i = i + 1
            next
        name_idx := fi_name(i)
        fn_node := fi_ast_node(i)
        g_cur_lib = lib_of_node(fn_node)
        hotpatch_ver := (ast_int_val(fn_node) % 65536) / 256
        rt := fi_return_type(i)
        rt_ti: mut = TI_UNIT
        // For generic functions, skip return type resolution (depends on call site)
        if fi_generic_count(i) > 0:
            rt_ti = TI_UNIT
            // Register function generic params for type resolution
            gj: mut = 0
            loop:
                if gj >= fi_generic_count(i):
                    break
                gname_ni := fi_generic_name(i, gj)
                g_ti := alloc_type(TYP_GENERIC_PARAM, gname_ni, 0)
                grow_gen_params(g_gen_param_count + 2)
                encodeField(g_gen_params, g_gen_param_count * 8, gname_ni, littleEndianField(8))
                encodeField(g_gen_params, (g_gen_param_count + 1) * 8, g_ti, littleEndianField(8))
                g_gen_param_count = g_gen_param_count + 2
                def_sym(gname_ni, SYM_TYPE, g_ti, -1)
                gj = gj + 1
        else:
            type_node := ast_type_val(fn_node)
            if type_node > 0 && ast_kind(type_node) != 0:
                rt_ti = res_type_node(type_node)
            else:
                // 值经单表 `ty_code_to_ti`；本站点域 = 现有映射表 {INT,DEX,BOOL,STRING,UNIT}
                //  （无 CHAR/NEVER/7，因此三者与域外码一律保留 `rt_ti` 初值 TI_UNIT，域差异逐站保留，
                //  不得按表 + 尾回落一刀切：站点域差异是携带值的。例如 fn f() -> char 的
                //  非泛型符号类型是 unit，extern 站点同形是 char。
                // CHAR is a first-class scalar row: keep it so the symbol type
                // agrees with check_func's return row and with `-> char` bodies.
                // NEVER stays clamped here; the direct-call path re-reads the raw
                // code for `fn` declarations (E-11) and extern never remains unit
                // by design (pinned by test_iface_ops t6_S3).
                rt_mapped := ty_code_to_ti(rt)
                if rt_mapped >= 0 && rt_mapped != TI_NEVER && rt_mapped != TI_DYN:
                    rt_ti = rt_mapped
        if hotpatch_ver > 0:
            // @hotpatch function: register with mangled name fn_name.vN
            fn_name_str := istr_get(name_idx)
            mangled_name := fn_name_str + ".v" + intStr(hotpatch_ver)
            mangled_ni := str_intern(mangled_name)
            def_decl_fn_sym(mangled_ni, rt_ti, fn_node)
            register_pub_export(mangled_ni, fn_node)

            // Verify signature matches the first version
            fj: mut = 0
            loop:
                if fj >= i:
                    break
                if fi_name(fj) == name_idx:
                    first_fn := fi_ast_node(fj)
                    first_rt := fi_return_type(fj)
                    first_rt_ti: mut = TI_UNIT
                    type_node2 := ast_type_val(first_fn)
                    if type_node2 > 0 && ast_kind(type_node2) != 0:
                        first_rt_ti = res_type_node(type_node2)
                    else:
                        // 同上一处（本站点 = hotpatch 首版返回，域与上一处逐字相同）
                        first_mapped := ty_code_to_ti(first_rt)
                        if first_mapped >= 0 && first_mapped != TI_NEVER && first_mapped != TI_DYN:
                            first_rt_ti = first_mapped

                    // 本站两侧皆声明（无源/目标之分），因此长度约束走对称核（= 现状语义）
                    compat := type_compat_sym(rt_ti, first_rt_ti)
                    if compat != 1:
                        diag_type_incompatible(compat, EC_TF_RETURN, "Hotpatch return type mismatch for '" + fn_name_str + "'", ast_line(fn_node), ast_col(fn_node))
                    first_pc := fi_param_count(fj)
                    cur_pc := fi_param_count(i)
                    if first_pc != cur_pc:
                        check_error(EC_N_DUPLICATE, "Hotpatch parameter count mismatch for '" + fn_name_str + "'", ast_line(fn_node), ast_col(fn_node))
                    break
                fj = fj + 1

            // Also register original name for call resolution (latest version wins)
            def_decl_fn_sym(name_idx, rt_ti, fn_node)
            register_pub_export(name_idx, fn_node)
        else:
            // Normal function: duplicates are a same-library error. Cross-library
            // same-name declarations are distinguished by their link names.
            existing_si := find_decl_fn_sym(name_idx, lib_of_node(fn_node))
            if existing_si >= 0 && sym_kind(existing_si) == SYM_FN:
                existing_node := sym_node(existing_si)
                existing_is_hotpatch: mut = 0
                if existing_node >= 0 && ast_kind(existing_node) == EXPR_FN:
                    existing_is_hotpatch = (ast_int_val(existing_node) % 65536) / 256
                if existing_is_hotpatch == 0:
                    fn_name_str := istr_get(name_idx)
                    check_error(EC_N_DUPLICATE, "Duplicate function definition '" + fn_name_str + "'", ast_line(fn_node), ast_col(fn_node))
            def_decl_fn_sym(name_idx, rt_ti, fn_node)
            register_pub_export(name_idx, fn_node)
        fi_set_ispure(i, 1)  // optimistic: all functions are pure
        i = i + 1
    // V6 §2.6 public API closure (M0 minimal form): a public function's
    // signature carries its named types into the library's visible contract.
    // The v4 sources marked these types `pub struct`; V6 has no such marker, so
    // the closure must recreate it or importing libraries cannot name the type.
    i = 0
    loop:
        if i >= g_func_count:
            break
        if fi_hidden(i) != 0:
            i = i + 1
            next
        fn_node := fi_ast_node(i)
        if fn_node >= 0 && fn_node_is_pub(fn_node) != 0:
            owner := lib_of_node(fn_node)
            if owner >= 0:
                pf := ast_b(fn_node)
                pc := ast_c(fn_node)
                found: mut = 0
                pn: mut = pf
                loop:
                    if found >= pc || pn < 0 || pn >= g_ast_count:
                        break
                    if ast_kind(pn) == EXPR_PARAM:
                        export_type_node_closure(ast_data(pn), owner, 0, 0)
                        found = found + 1
                    pn = pn + 1
                export_type_node_closure(ast_type_val(fn_node), owner, 0, 0)
        i = i + 1
    // Register extern function declarations (EXPR_EXTERN nodes not yet in g_funcs)
    ei: mut = 0
    loop:
        if ei >= g_ast_count:
            break
        if ast_kind(ei) == EXPR_EXTERN:
            g_cur_lib = lib_of_node(ei)
            name_ni := ast_a(ei)
            first_param := ast_b(ei)
            param_count := ast_c(ei)
            ret_type := ast_type_val(ei)

            // Resolve return type to type index
            // 值经单表 `ty_code_to_ti`；本站点域 = {INT,DEX,BOOL,STRING,UNIT,CHAR}
            //  （含 CHAR，缺 NEVER 和 7；与上方 hotpatch 注册站点的域不同且携带值：
            //  extern fn f() -> char 的符号类型是 char，而非 extern 同形是 unit）
            rt_ti: mut = TI_UNIT
            ext_mapped := ty_code_to_ti(ret_type)
            if ext_mapped >= 0 && ext_mapped != TI_NEVER && ext_mapped != TI_DYN:
                rt_ti = ext_mapped

            // Register in symbol table (skip if duplicate)
            if find_gsym(name_ni) < 0:
                def_decl_fn_sym(name_ni, rt_ti, ei)
                register_pub_export(name_ni, ei)

            // Register in g_funcs for backend codegen and linking
            func_idx := g_func_count
            grow_funcs(func_idx + 1)
            fi_set_name(func_idx, name_ni)
            func_set_link(func_idx, name_ni)
            fi_set_param_count(func_idx, param_count)
            fi_set_return_type(func_idx, ret_type)
            fi_set_ast_node(func_idx, ei)
            fi_set_generic_count(func_idx, 0)
            fi_set_ispure(func_idx, 1)  // optimistic: extern functions are pure
            g_func_count = func_idx + 1
        ei = ei + 1
    // Register all global variables
    i = 0
    loop:
        if i >= g_global_let_count:
            break
        node := decodeField(g_global_lets, i * 8, signedLittleEndianField(8))
        g_cur_lib = lib_of_node(node)
        name_idx := ast_a(node)  // EXPR_LET: a = name idx
        type_node := ast_b(node)  // EXPR_LET: b = type node (-1 if none)
        ti: mut = TI_UNIT
        if type_node >= 0:
            ti = res_type_node(type_node)
        def_decl_global_sym(name_idx, ti, node)
        i = i + 1
    // Register module aliases (from imports)
    mi: mut = 0
    loop:
        if mi >= state.mods.moduleCount:
            break
        alias_ni := modRowAlias(state, mi)
        fileid_ni := modRowFile(state, mi)
        def_sym(alias_ni, SYM_MODULE, fileid_ni, -1)
        mi = mi + 1
    // Register mod path declarations (mod foo::bar;)
    pi: mut = 0
    loop:
        if pi >= g_mod_path_count:
            break
        mpn := decodeField(g_mod_path_names, pi * 8, signedLittleEndianField(8))
        def_sym(mpn, SYM_MODULE, mpn, -1)
        pi = pi + 1
    // Build module function lookup table for qualified access (e.g., mymath.add)
    main_fni: mut = 0
    if state.files.fileCount > 0:
        main_fni = fileRowName(state, 0)
    g_mod_func_count = 0
    g_mod_func_cap = 0
    fi: mut = 0
    loop:
        if fi >= g_func_count:
            break
        fn_node := fi_ast_node(fi)
        fn_line := ast_line(fn_node)
        if fn_line > 0 && fn_line <= g_line_count:
            fileid_ni := fileid_of_line(fn_line)
            if fileid_ni >= 0 && fileid_ni != main_fni && fileid_ni != 0 && g_line_count > 0:
                grow_mod_funcs(g_mod_func_count + 1)
                encodeField(g_mod_func_fileids, g_mod_func_count * 8, fileid_ni, littleEndianField(8))
                encodeField(g_mod_func_names, g_mod_func_count * 8, fi_name(fi), littleEndianField(8))
                fn_si := find_sym(fi_name(fi))
                if fn_si >= 0:
                    encodeField(g_mod_func_tis, g_mod_func_count * 8, sym_type(fn_si), littleEndianField(8))
                g_mod_func_count = g_mod_func_count + 1
        fi = fi + 1
    g_cur_lib = saved_lib

// --- Generic type inference helpers ---

fn is_func_generic(fi: int, name_idx: int) -> bool:
    if fi < 0 || fi >= g_func_count:
        return false
    gi: mut = 0
    loop:
        if gi >= fi_generic_count(fi):
            return false
        if decodeField(g_funcs, fi * ESZ_FUNCINFO + OFF_FI_GENERIC_NAMES + gi * 8, signedLittleEndianField(8)) == name_idx:
            return true
        gi = gi + 1
    return false

// ── function name index ──
// find_func is called once per call site and once per IR_CALL during purity
// and state-chain replay. The old implementation scanned the whole g_funcs
// table on every lookup (O(calls * functions)). These three direct-index maps
// keep the common case O(1): name -> first function, link name -> first
// function, and (library, name) -> first function. The maps are filled in
// ascending function order, so the stored index is the same first match the
// linear scan would return. Collisions and visibility changes fall back to the
// linear scan, preserving the old semantics exactly.
g_func_name_first : string, mut
g_func_link_first : string, mut
g_func_lib_first : string, mut
g_func_name_cap : int, mut
g_func_lib_rows : int, mut
g_func_name_indexed : int, mut

fn func_name_map_reset():
    g_func_name_first = ""
    g_func_link_first = ""
    g_func_lib_first = ""
    g_func_name_cap = 0
    g_func_lib_rows = 0
    g_func_name_indexed = 0

fn func_name_map_alloc(need_cap: int, need_rows: int):
    cap: mut = g_func_name_cap
    if cap < 64:
        cap = 64
    loop:
        if cap >= need_cap:
            break
        cap = cap * 2
    rows: mut = g_func_lib_rows
    if rows < need_rows:
        rows = need_rows
    if rows < 1:
        rows = 1
    if cap == g_func_name_cap && rows == g_func_lib_rows && g_func_name_cap > 0:
        return
    a := alloc(cap * 8)
    b := alloc(cap * 8)
    c := alloc(cap * rows * 8)
    i: mut = 0
    loop:
        if i >= cap:
            break
        encodeField(a, i * 8, -1, littleEndianField(8))
        encodeField(b, i * 8, -1, littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= cap * rows:
            break
        encodeField(c, i * 8, -1, littleEndianField(8))
        i = i + 1
    g_func_name_first = a
    g_func_link_first = b
    g_func_lib_first = c
    g_func_name_cap = cap
    g_func_lib_rows = rows
    g_func_name_indexed = 0

fn func_name_map_insert(fi: int):
    if fi < 0 || fi >= g_func_count:
        return
    ni := fi_name(fi)
    if ni >= 0 && ni < g_func_name_cap:
        if decodeField(g_func_name_first, ni * 8, signedLittleEndianField(8)) < 0:
            encodeField(g_func_name_first, ni * 8, fi, littleEndianField(8))
    ln := func_link(fi)
    if ln >= 0 && ln < g_func_name_cap:
        if decodeField(g_func_link_first, ln * 8, signedLittleEndianField(8)) < 0:
            encodeField(g_func_link_first, ln * 8, fi, littleEndianField(8))
    ow := func_owner(fi)
    if ow >= 0 && ow < g_func_lib_rows && ni >= 0 && ni < g_func_name_cap:
        slot := ow * g_func_name_cap + ni
        if decodeField(g_func_lib_first, slot * 8, signedLittleEndianField(8)) < 0:
            encodeField(g_func_lib_first, slot * 8, fi, littleEndianField(8))

fn func_name_map_sync():
    if g_func_count <= 0:
        return
    if g_func_name_cap == 0:
        func_name_map_alloc(g_str_count, g_lib_count + 1)
    if g_str_count > g_func_name_cap || g_lib_count + 1 > g_func_lib_rows:
        func_name_map_alloc(g_str_count, g_lib_count + 1)
    i: mut = g_func_name_indexed
    loop:
        if i >= g_func_count:
            break
        ni := fi_name(i)
        ln := func_link(i)
        need: mut = ni
        if ln > need:
            need = ln
        if need >= g_func_name_cap:
            func_name_map_alloc(need + 1, g_lib_count + 1)
            i = 0
            next
        func_name_map_insert(i)
        i = i + 1
    g_func_name_indexed = g_func_count

fn find_func_linear(name_idx: int) -> int:
    if g_cur_lib >= 0:
        i: mut = 0
        loop:
            if i >= g_func_count:
                break
            if fi_name(i) == name_idx && func_visible(i) != 0 && func_owner(i) == g_cur_lib:
                return i
            i = i + 1
    i: mut = 0
    loop:
        if i >= g_func_count:
            break
        if fi_name(i) == name_idx && func_visible(i) != 0:
            return i
        i = i + 1
    i = 0
    loop:
        if i >= g_func_count:
            return -1
        if func_link(i) == name_idx:
            return i
        i = i + 1
    return -1

fn find_func(name_idx: int) -> int:
    if name_idx < 0:
        return -1
    func_name_map_sync()
    if name_idx < g_func_name_cap:
        if g_cur_lib >= 0 && g_cur_lib < g_func_lib_rows:
            cand := decodeField(g_func_lib_first, (g_cur_lib * g_func_name_cap + name_idx) * 8, signedLittleEndianField(8))
            if cand >= 0:
                if fi_name(cand) == name_idx && func_visible(cand) != 0 && func_owner(cand) == g_cur_lib:
                    return cand
        cand2 := decodeField(g_func_name_first, name_idx * 8, signedLittleEndianField(8))
        if cand2 >= 0:
            if fi_name(cand2) == name_idx && func_visible(cand2) != 0:
                return cand2
        lcand := decodeField(g_func_link_first, name_idx * 8, signedLittleEndianField(8))
        if lcand >= 0:
            if func_link(lcand) == name_idx:
                return lcand
    return find_func_linear(name_idx)

// Unfiltered lookup for diagnostics: a method-table hit must be able to ask
// "does this method exist but belong to another library without pub?".
fn find_func_raw(name_idx: int) -> int:
    i: mut = 0
    loop:
        if i >= g_func_count:
            return -1
        if fi_name(i) == name_idx:
            return i
        i = i + 1
    return -1

// ─── 未完成项 12：struct 字面量的名字绑定 / 类型比对 辅助 ───

// 字段名 idx -> 声明下标（-1 = 该名字不在声明中）。名字 idx 来自 parser 写入的 wrapper.b
// （EXPR_STRUCT 契约，见 ast.cr / parser.cr struct 字面量分支）。
fn struct_field_index_by_name(si: int, name_ni: int) -> int:
    if si < 0 || name_ni < 0:
        return -1
    j: mut = 0
    loop:
        if j >= si_field_count(si):
            return -1
        if si_field_name(si, j) == name_ni:
            return j
        j = j + 1
    return -1

// Recursively replace struct generic-parameter rows with the concrete arguments
// supplied by a TYP_GENERIC_APPLY scrutinee. Unknown/absent arguments stay as
// TYP_GENERIC_PARAM so the caller can reject/fail closed.
fn structpat_subst_ti(si: int, ti: int, scrut_ti: int) -> int:
    k := get_type_kind(ti)
    if k < 0:
        return ti
    if k == TYP_GENERIC_PARAM:
        pni := get_type_data(ti)
        if get_type_kind(scrut_ti) == TYP_GENERIC_APPLY:
            ga_start := get_type_extra(scrut_ti)
            ga_count := decodeField(g_gen_apply_data, ga_start * 8, signedLittleEndianField(8))
            gpi: mut = 0
            loop:
                if gpi >= si_generic_count(si):
                    break
                if si_generic_name(si, gpi) == pni:
                    if gpi < ga_count:
                        return decodeField(g_gen_apply_data, (ga_start + 1 + gpi) * 8, signedLittleEndianField(8))
                    break
                gpi = gpi + 1
        return ti
    if k == TYP_ARRAY:
        return alloc_type(TYP_ARRAY, structpat_subst_ti(si, get_type_data(ti), scrut_ti), get_type_extra(ti))
    if k == TYP_SLICE:
        return alloc_type(TYP_SLICE, structpat_subst_ti(si, get_type_data(ti), scrut_ti), 0)
    if k == TYP_PTR:
        return alloc_type(TYP_PTR, structpat_subst_ti(si, get_type_data(ti), scrut_ti), get_type_extra(ti))
    if k == TYP_REF:
        return alloc_type(TYP_REF, structpat_subst_ti(si, get_type_data(ti), scrut_ti), get_type_extra(ti))
    if k == TYP_OPTIONAL:
        return alloc_type(TYP_OPTIONAL, structpat_subst_ti(si, get_type_data(ti), scrut_ti), 0)
    if k == TYP_TUPLE:
        cnt := get_type_data(ti)
        st := get_type_extra(ti)
        subs : string, mut
        if cnt > 0:
            subs = alloc(cnt * 8)
            i: mut = 0
            loop:
                if i >= cnt:
                    break
                encodeField(subs, i * 8, structpat_subst_ti(si, decodeField(g_gen_apply_data, (st + i) * 8, signedLittleEndianField(8)), scrut_ti), littleEndianField(8))
                i = i + 1
        ns := g_gen_apply_data_count
        grow_gen_apply_data(ns + cnt)
        i2: mut = 0
        loop:
            if i2 >= cnt:
                break
            encodeField(g_gen_apply_data, (ns + i2) * 8, decodeField(subs, i2 * 8, signedLittleEndianField(8)), littleEndianField(8))
            i2 = i2 + 1
        g_gen_apply_data_count = ns + cnt
        return alloc_type(TYP_TUPLE, cnt, ns)
    if k == TYP_GENERIC_APPLY:
        st2 := get_type_extra(ti)
        cnt2 := decodeField(g_gen_apply_data, st2 * 8, signedLittleEndianField(8))
        subs2 : string, mut
        if cnt2 > 0:
            subs2 = alloc(cnt2 * 8)
            i3: mut = 0
            loop:
                if i3 >= cnt2:
                    break
                encodeField(subs2, i3 * 8, structpat_subst_ti(si, decodeField(g_gen_apply_data, (st2 + 1 + i3) * 8, signedLittleEndianField(8)), scrut_ti), littleEndianField(8))
                i3 = i3 + 1
        ns2 := g_gen_apply_data_count
        grow_gen_apply_data(ns2 + 1 + cnt2)
        encodeField(g_gen_apply_data, ns2 * 8, cnt2, littleEndianField(8))
        i4: mut = 0
        loop:
            if i4 >= cnt2:
                break
            encodeField(g_gen_apply_data, (ns2 + 1 + i4) * 8, decodeField(subs2, i4 * 8, signedLittleEndianField(8)), littleEndianField(8))
            i4 = i4 + 1
        g_gen_apply_data_count = ns2 + 1 + cnt2
        return alloc_type(TYP_GENERIC_APPLY, get_type_data(ti), ns2)
    return ti

// Resolve a struct field type for a pattern scrutinee. Concrete fields are
// returned unchanged; generic fields are substituted structurally (including
// optional, array, tuple, and nested generic applications). The caller rejects
// any remaining generic row for non-`_` subpatterns.
fn structpat_field_ti(si: int, jdi: int, scrut_ti: int) -> int:
    if si < 0 || jdi < 0:
        return -1
    ft: mut = res_type_node(si_field_type_node(si, jdi))
    if ft < 0:
        return -1
    if ti_has_generic_param(ft) == 0:
        return ft
    return structpat_subst_ti(si, ft, scrut_ti)

// ─── Enum payload sub-patterns ───
// Validate literal/composite sub-patterns of an enum variant pattern against the
// variant's declared payload types. Nested enum patterns recurse; struct/tuple
// patterns are fully validated by their own checkers. Unsupported/unknown shapes
// are rejected with TM09 (fail closed) instead of matching only the outer tag.
// Malformed/foreign variant names are left to the coverage logic (which reports
// the variant mismatch); this function returns 0 for them.
fn check_enum_payload_patterns(match_ti: int, pat: int) -> int:
    if pat < 0 || ast_kind(pat) != EXPR_ENUMPAT:
        return 0
    c := ast_c(pat)
    if c <= 0:
        return 0
    ea := find_enum_row_of(match_ti)
    vi: mut = -1
    if ea >= 0:
        vi = sh_match_pat_variant(match_ti, pat)
    opt_inner: mut = -1
    if vi < 0 && get_type_kind(match_ti) == TYP_OPTIONAL:
        if sh_match_opt_pat(match_ti, pat) == 0:
            opt_inner = get_type_data(match_ti)
    if vi < 0 && opt_inner < 0:
        return 0
    vcount: mut = 0
    if vi >= 0:
        vcount = ei_variant_type_count(ea, vi)
    else:
        vcount = 1
    bad: mut = 0
    i: mut = 0
    loop:
        if i >= c:
            return bad
        sub: mut = sh_match_payload_root(pat, i)
        if sub < 0:
            check_error(EC_TM_NESTED, "Nested match patterns are not supported yet", ast_line(pat), ast_col(pat))
            return 1
        k := ast_kind(sub)
        if k == EXPR_IDENT || k == EXPR_WILDCARD:
            i = i + 1
            next
        ft: mut = -1
        if i < vcount:
            if vi >= 0:
                tn := ei_variant_type_node(ea, vi, i)
                if tn >= 0:
                    ft = res_type_node(tn)
            else:
                ft = opt_inner
        if ft < 0:
            check_error(EC_TS_FIELD_TYPE, "Match pattern has more payload sub-patterns than the variant declares", ast_line(sub), ast_col(sub))
            bad = 1
            i = i + 1
            next
        if ti_has_generic_param(ft) != 0:
            check_error(EC_TS_FIELD_TYPE, "Enum payload has an unresolved generic type; use a wildcard or binding arm", ast_line(sub), ast_col(sub))
            bad = 1
            i = i + 1
            next
        if opt_inner >= 0 && (k == EXPR_STRUCTPAT || k == EXPR_TUPLEPAT || k == EXPR_ENUMPAT):
            // Nested optional payloads still need representation-aware lowering;
            // keep composite sub-patterns rejected until that path exists.
            check_error(EC_TM_NESTED, "Nested match patterns are not supported yet", ast_line(sub), ast_col(sub))
            bad = 1
        else if k == EXPR_STRUCTPAT:
            if check_struct_pattern(sub, ft) != 0:
                bad = 1
        else if k == EXPR_TUPLEPAT:
            if check_tuple_pattern(sub, ft) != 0:
                bad = 1
        else if k == EXPR_ENUMPAT:
            if find_enum_row_of(ft) < 0:
                check_error(EC_TS_FIELD_TYPE, "Nested enum pattern requires an enum payload, got " + type_display(ft), ast_line(sub), ast_col(sub))
                bad = 1
            else if check_enum_payload_patterns(ft, sub) != 0:
                bad = 1
        else if k == EXPR_INT || k == EXPR_BOOL || k == EXPR_CHAR || k == EXPR_STRING:
            if get_type_kind(ft) == TYP_OPTIONAL:
                check_error(EC_TS_FIELD_TYPE, "Enum payload has an optional type; use a wildcard or binding arm", ast_line(sub), ast_col(sub))
                bad = 1
            else:
                st := infer_expr(sub)
                verdict := type_compat_strict(st, ft)
                if verdict != 1:
                    diag_type_incompatible(verdict, EC_TS_FIELD_TYPE, "Enum payload pattern: expected " + type_display(ft) + ", got " + type_display(st), ast_line(sub), ast_col(sub))
                    bad = 1
        else:
            check_error(EC_TM_NESTED, "Nested match patterns are not supported yet", ast_line(sub), ast_col(sub))
            bad = 1
        i = i + 1
    return bad

// ─── Struct match pattern（Task 5b1）───
// EXPR_STRUCTPAT layout: a = struct name ni, b = first wrapper, c = field count.
// wrapper.a = subpattern, wrapper.b = field name ni. Validate the pattern against
// the struct row: unknown type/field, duplicate field, and literal field type
// mismatches are hard diagnostics. Nested struct/enum/tuple subpatterns are
// rejected with TM09 rather than silently treated as irrefutable. Returns
// 0 when the pattern is usable, 1 when a diagnostic was reported.
fn check_struct_pattern(pat: int, scrut_ti: int) -> int:
    if pat < 0:
        return 1
    name_ni: mut = ast_a(pat)
    if name_ni == v6_rel_pending_ni():
        // V6 named relation pattern `<field: pat>`: the record is the scrutinee
        // shape, so resolve the name from the matched type.
        if scrut_ti >= 0 && scrut_ti < g_type_count:
            sk0 := get_type_kind(scrut_ti)
            if sk0 == TYP_NAMED || sk0 == TYP_GENERIC_APPLY:
                resolved_ni := decl_name_of_ti(scrut_ti)
                if resolved_ni >= 0:
                    name_ni = resolved_ni
                    ast_set_a(pat, name_ni)
        if name_ni == v6_rel_pending_ni():
            check_error(EC_TS_FIELD_TYPE, "Named relation pattern requires a record scrutinee", ast_line(pat), ast_col(pat))
            return 1
    si := find_struct_by_name(name_ni)
    if si < 0:
        check_error(EC_N_UNDEFINED, "Unknown struct type '" + istr_get(name_ni) + "' in struct pattern", ast_line(pat), ast_col(pat))
        return 1
    // A struct pattern needs a concrete scrutinee shape. An unresolved generic
    // parameter could later instantiate to a different struct (or a non-struct),
    // and monomorphization would then emit field loads against the wrong object.
    // Reject it here; callers must use a concrete struct type or `_`/binding.
    if ti_has_generic_param(scrut_ti) != 0:
        check_error(EC_TS_FIELD_TYPE, "Struct pattern '" + istr_get(name_ni) + "' requires a concrete struct type; use a wildcard or binding arm", ast_line(pat), ast_col(pat))
        return 1
    // Generic field types cannot be validated/bound soundly unless the scrutinee
    // supplies concrete generic arguments. The per-field loop below substitutes
    // direct generic parameters from the scrutinee and rejects remaining generic
    // forms (except `_`, which performs no comparison or binding).
    // The scrutinee must be this struct whenever its shape is statically known.
    sk := get_type_kind(scrut_ti)
    if sk == TYP_NAMED || sk == TYP_GENERIC_APPLY:
        sni := decl_name_of_ti(scrut_ti)
        if sni >= 0 && sni != name_ni:
            check_error(EC_TS_FIELD_TYPE, "Struct pattern '" + istr_get(name_ni) + "' does not match scrutinee type '" + istr_get(sni) + "'", ast_line(pat), ast_col(pat))
            return 1
    else if sk != TYP_GENERIC_PARAM:
        check_error(EC_TS_FIELD_TYPE, "Struct pattern '" + istr_get(name_ni) + "' requires a struct scrutinee", ast_line(pat), ast_col(pat))
        return 1
    c := ast_c(pat)
    w0 := ast_b(pat)
    if c > 0 && w0 < 0:
        return 1
    fc := si_field_count(si)
    used : string, mut = alloc((fc + 1) * 8)
    j: mut = 0
    loop:
        if j >= fc:
            break
        encodeField(used, j * 8, 0, littleEndianField(8))
        j = j + 1
    bad: mut = 0
    i: mut = 0
    loop:
        if i >= c:
            return bad
        w := w0 + i
        sub: mut = -1
        fni: mut = -1
        if w >= 0:
            sub = ast_a(w)
            fni = ast_b(w)
        jdi := struct_field_index_by_name(si, fni)
        if jdi < 0:
            check_error(EC_TS_UNKNOWN_FIELD, "Unknown field '" + istr_get(fni) + "' in struct pattern " + istr_get(name_ni), ast_line(w), ast_col(w))
            bad = 1
            i = i + 1
            next
        if decodeField(used, jdi * 8, signedLittleEndianField(8)) != 0:
            check_error(EC_TS_FIELD_DUP, "Field '" + istr_get(fni) + "' matched more than once in struct pattern " + istr_get(name_ni), ast_line(w), ast_col(w))
            bad = 1
        encodeField(used, jdi * 8, 1, littleEndianField(8))
        if sub >= 0:
            k := ast_kind(sub)
            if k == EXPR_IDENT || k == EXPR_WILDCARD || k == EXPR_INT || k == EXPR_BOOL || k == EXPR_CHAR || k == EXPR_STRING:
                ft := structpat_field_ti(si, jdi, scrut_ti)
                if ft >= 0:
                    // Cache the checker-resolved (already substituted) field type
                    // on the wrapper for IR gen and monomorph clones. +1 keeps 0
                    // as the "absent" sentinel because TI_INT itself is 0.
                    ast_set_data(w, ft + 1)
                if ti_has_generic_param(ft) != 0:
                    if k == EXPR_IDENT:
                        check_error(EC_TS_FIELD_TYPE, "Field '" + istr_get(fni) + "' in struct pattern " + istr_get(name_ni) + " has an unresolved generic type; use a wildcard", ast_line(sub), ast_col(sub))
                        bad = 1
                    else if k != EXPR_WILDCARD:
                        check_error(EC_TS_FIELD_TYPE, "Field '" + istr_get(fni) + "' in struct pattern " + istr_get(name_ni) + " has an unresolved generic type; literal patterns are not supported", ast_line(sub), ast_col(sub))
                        bad = 1
                else if k != EXPR_IDENT && k != EXPR_WILDCARD:
                    if get_type_kind(ft) == TYP_OPTIONAL:
                        check_error(EC_TS_FIELD_TYPE, "Field '" + istr_get(fni) + "' in struct pattern " + istr_get(name_ni) + " has an optional type; use a wildcard or binding arm", ast_line(sub), ast_col(sub))
                        bad = 1
                    else:
                        st := infer_expr(sub)
                        verdict := type_compat_strict(st, ft)
                        if verdict != 1:
                            diag_type_incompatible(verdict, EC_TS_FIELD_TYPE, "Field '" + istr_get(fni) + "' in struct pattern " + istr_get(name_ni) + ": expected " + type_display(ft) + ", got " + type_display(st), ast_line(sub), ast_col(sub))
                            bad = 1
            else:
                ft: mut = structpat_field_ti(si, jdi, scrut_ti)
                if ft >= 0:
                    ast_set_data(w, ft + 1)
                if k == EXPR_STRUCTPAT:
                    if check_struct_pattern(sub, ft) != 0:
                        bad = 1
                else if k == EXPR_TUPLEPAT:
                    if check_tuple_pattern(sub, ft) != 0:
                        bad = 1
                else if k == EXPR_ENUMPAT:
                    if find_enum_row_of(ft) < 0:
                        check_error(EC_TS_FIELD_TYPE, "Field '" + istr_get(fni) + "' in struct pattern " + istr_get(name_ni) + " is not an enum; nested enum pattern is not valid", ast_line(sub), ast_col(sub))
                        bad = 1
                    else if check_enum_payload_patterns(ft, sub) != 0:
                        bad = 1
                else:
                    check_error(EC_TM_NESTED, "Nested match patterns are not supported yet", ast_line(sub), ast_col(sub))
                    bad = 1
        i = i + 1
    return bad

// Bind ident subpatterns inside an enum payload. Each binding gets the declared
// payload type; composite sub-patterns recurse. Foreign variants are ignored
// (coverage already diagnosed them).
fn bind_enum_pattern_idents(pat: int, scrut_ti: int):
    if pat < 0:
        return
    c := ast_c(pat)
    if c <= 0:
        return
    ea := find_enum_row_of(scrut_ti)
    vi: mut = -1
    if ea >= 0:
        vi = sh_match_pat_variant(scrut_ti, pat)
    opt_inner: mut = -1
    if vi < 0 && get_type_kind(scrut_ti) == TYP_OPTIONAL:
        if sh_match_opt_pat(scrut_ti, pat) == 0:
            opt_inner = get_type_data(scrut_ti)
    // 无法解析枚举/可选行时仍绑定顶层 ident（旧行为）：scrutinee 类型可能因
    // 别的错误（如切片下标 TK01）不可用，但绑定臂体不应额外制造 N01。
    resolved: mut = 1
    if vi < 0 && opt_inner < 0:
        resolved = 0
    i: mut = 0
    loop:
        if i >= c:
            break
        sub := sh_match_payload_root(pat, i)
        if sub < 0:
            break
        ft: mut = -1
        if resolved == 0:
            ft = TI_INT
        else if vi >= 0:
            tn := ei_variant_type_node(ea, vi, i)
            if tn >= 0:
                ft = res_type_node(tn)
        else:
            ft = opt_inner
        k := ast_kind(sub)
        if k == EXPR_IDENT:
            nn := ast_int_val(sub)
            if streq(istr_get(nn), "_") == 0:
                def_sym(nn, SYM_LOCAL, ft, -1)
        else if k == EXPR_STRUCTPAT:
            bind_struct_pattern_idents(sub, ft)
        else if k == EXPR_TUPLEPAT:
            bind_tuple_pattern_idents(sub, ft)
        else if k == EXPR_ENUMPAT:
            bind_enum_pattern_idents(sub, ft)
        i = i + 1

// Bind the ident subpatterns of a validated struct pattern. Each binding gets
// the declared type of its field. `_` and literal subpatterns bind nothing.
fn bind_struct_pattern_idents(pat: int, scrut_ti: int):
    if pat < 0:
        return
    name_ni: mut = ast_a(pat)
    si := find_struct_by_name(name_ni)
    c := ast_c(pat)
    w0 := ast_b(pat)
    if si < 0 || (c > 0 && w0 < 0):
        return
    i: mut = 0
    loop:
        if i >= c:
            break
        w := w0 + i
        if w >= 0:
            sub: mut = ast_a(w)
            if sub >= 0:
                jdi := struct_field_index_by_name(si, ast_b(w))
                ft: mut = TI_INT
                if jdi >= 0:
                    ft = structpat_field_ti(si, jdi, scrut_ti)
                k := ast_kind(sub)
                if k == EXPR_IDENT:
                    nn := ast_int_val(sub)
                    if streq(istr_get(nn), "_") == 0:
                        def_sym(nn, SYM_LOCAL, ft, -1)
                else if k == EXPR_STRUCTPAT:
                    bind_struct_pattern_idents(sub, ft)
                else if k == EXPR_TUPLEPAT:
                    bind_tuple_pattern_idents(sub, ft)
                else if k == EXPR_ENUMPAT:
                    bind_enum_pattern_idents(sub, ft)
        i = i + 1

// ─── Tuple match pattern（Task 5b2）───
// EXPR_TUPLEPAT layout: a = first wrapper, b = element count. wrapper.a =
// subpattern, wrapper.b = element index (0-based). The scrutinee must be a
// concrete TYP_TUPLE with the same arity. Each element is validated against the
// actual tuple element type (g_gen_apply_data at extra+i): scalar literals are
// compared strictly, ident/wildcard bind, and nested composite patterns are
// rejected with TM09 rather than silently treated as irrefutable. Returns 0 when
// the pattern is usable, 1 when a diagnostic was reported.
fn check_tuple_pattern(pat: int, scrut_ti: int) -> int:
    if pat < 0:
        return 1
    c := ast_b(pat)
    w0 := ast_a(pat)
    if c <= 0 || w0 < 0:
        check_error(EC_P_PATTERN, "Malformed tuple pattern", ast_line(pat), ast_col(pat))
        return 1
    if get_type_kind(scrut_ti) != TYP_TUPLE:
        check_error(EC_TS_FIELD_TYPE, "Tuple pattern requires a tuple scrutinee", ast_line(pat), ast_col(pat))
        return 1
    arity := get_type_data(scrut_ti)
    if c != arity:
        check_error(EC_TA_TUPLE_ARITY, "Tuple pattern has " + intStr(c) + " elements, but the scrutinee has " + intStr(arity), ast_line(pat), ast_col(pat))
        return 1
    // A generic element has no concrete load form at codegen time. Keep the same
    // conservative rule as struct patterns: require a fully concrete tuple.
    if ti_has_generic_param(scrut_ti) != 0:
        check_error(EC_TS_FIELD_TYPE, "Tuple pattern requires a concrete tuple type; use a wildcard or binding arm", ast_line(pat), ast_col(pat))
        return 1
    start := get_type_extra(scrut_ti)
    bad: mut = 0
    i: mut = 0
    loop:
        if i >= c:
            return bad
        w := w0 + i
        sub: mut = -1
        idx: mut = -1
        if w >= 0:
            sub = ast_a(w)
            idx = ast_b(w)
        if w < 0 || idx != i:
            check_error(EC_P_PATTERN, "Malformed tuple pattern element index", ast_line(pat), ast_col(pat))
            bad = 1
            i = i + 1
            next
        ft: mut = -1
        if start >= 0:
            ft = decodeField(g_gen_apply_data, (start + i) * 8, signedLittleEndianField(8))
        if ft >= 0:
            // Cache the element type on the wrapper for IR lowering and monomorph
            // clones. +1 keeps 0 as the "absent" sentinel because TI_INT is 0.
            ast_set_data(w, ft + 1)
        if sub < 0:
            bad = 1
            i = i + 1
            next
        k := ast_kind(sub)
        if k == EXPR_IDENT || k == EXPR_WILDCARD:
            i = i + 1
            next
        if k == EXPR_INT || k == EXPR_BOOL || k == EXPR_CHAR || k == EXPR_STRING:
            if ft < 0:
                check_error(EC_TS_FIELD_TYPE, "Tuple pattern element " + intStr(i) + " has no resolvable type", ast_line(sub), ast_col(sub))
                bad = 1
            else if ti_has_generic_param(ft) != 0:
                check_error(EC_TS_FIELD_TYPE, "Tuple pattern element " + intStr(i) + " has an unresolved generic type; literal patterns are not supported", ast_line(sub), ast_col(sub))
                bad = 1
            else if get_type_kind(ft) == TYP_OPTIONAL:
                check_error(EC_TS_FIELD_TYPE, "Tuple pattern element " + intStr(i) + " has an optional type; use a wildcard or binding arm", ast_line(sub), ast_col(sub))
                bad = 1
            else:
                st := infer_expr(sub)
                verdict := type_compat_strict(st, ft)
                if verdict != 1:
                    diag_type_incompatible(verdict, EC_TS_FIELD_TYPE, "Tuple pattern element " + intStr(i) + ": expected " + type_display(ft) + ", got " + type_display(st), ast_line(sub), ast_col(sub))
                    bad = 1
        else:
            if k == EXPR_STRUCTPAT:
                if check_struct_pattern(sub, ft) != 0:
                    bad = 1
            else if k == EXPR_TUPLEPAT:
                if check_tuple_pattern(sub, ft) != 0:
                    bad = 1
            else if k == EXPR_ENUMPAT:
                if find_enum_row_of(ft) < 0:
                    check_error(EC_TS_FIELD_TYPE, "Tuple pattern element " + intStr(i) + " is not an enum; nested enum pattern is not valid", ast_line(sub), ast_col(sub))
                    bad = 1
                else if check_enum_payload_patterns(ft, sub) != 0:
                    bad = 1
            else:
                check_error(EC_TM_NESTED, "Nested match patterns are not supported yet", ast_line(sub), ast_col(sub))
                bad = 1
        i = i + 1
    return bad

// Bind the ident subpatterns of a validated tuple pattern. Each binding gets the
// actual tuple element type. `_` and literal subpatterns bind nothing.
fn bind_tuple_pattern_idents(pat: int, scrut_ti: int):
    if pat < 0 || get_type_kind(scrut_ti) != TYP_TUPLE:
        return
    c := ast_b(pat)
    w0 := ast_a(pat)
    arity := get_type_data(scrut_ti)
    start := get_type_extra(scrut_ti)
    if w0 < 0:
        return
    i: mut = 0
    loop:
        if i >= c:
            break
        w := w0 + i
        if w >= 0:
            sub := ast_a(w)
            if sub >= 0:
                et: mut = TI_INT
                if start >= 0 && i < arity:
                    et = decodeField(g_gen_apply_data, (start + i) * 8, signedLittleEndianField(8))
                k := ast_kind(sub)
                if k == EXPR_IDENT:
                    nn := ast_int_val(sub)
                    if streq(istr_get(nn), "_") == 0:
                        def_sym(nn, SYM_LOCAL, et, -1)
                else if k == EXPR_STRUCTPAT:
                    bind_struct_pattern_idents(sub, et)
                else if k == EXPR_TUPLEPAT:
                    bind_tuple_pattern_idents(sub, et)
                else if k == EXPR_ENUMPAT:
                    bind_enum_pattern_idents(sub, et)
        i = i + 1

// 类型里是否仍含未实例化的泛型参数（TYP_GENERIC_PARAM，可嵌套在数组 / 指针 / 引用 /
// 切片 / 元组 / 泛型应用内）。字面量的字段类型 vs 声明元素同质性判定在任一侧
// 含未实例化参数时跳过，参数未实例化时比较不成立，强行比较会假拒（泛型函数体
// `fn f[T](x: T) { p := P{a: 1, b: x}; }`：x 的类型是 T，与声明的 int 比较必假）。参数实例化
// 由 monomorph 负责，此判定不越权。
fn ti_has_generic_param(ti: int) -> int:
    k := get_type_kind(ti)
    if k < 0:
        return 0
    if k == TYP_GENERIC_PARAM:
        return 1
    if k == TYP_ARRAY || k == TYP_PTR || k == TYP_REF || k == TYP_SLICE:
        return ti_has_generic_param(get_type_data(ti))
    if k == TYP_OPTIONAL:
        return ti_has_generic_param(get_type_data(ti))
    if k == TYP_TUPLE:
        cnt := get_type_data(ti)
        st := get_type_extra(ti)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            if ti_has_generic_param(decodeField(g_gen_apply_data, (st + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    if k == TYP_GENERIC_APPLY:
        st := get_type_extra(ti)
        cnt := decodeField(g_gen_apply_data, st * 8, signedLittleEndianField(8))
        i: mut = 0
        loop:
            if i >= cnt:
                break
            if ti_has_generic_param(decodeField(g_gen_apply_data, (st + 1 + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    return 0

// 字段声明类型节点是否提及本结构体的泛型参数（`T` / `[T; 3]` / `Box[T]` …）。提及 =
// 该字段的声明类型在字面量处无法静态解析：结构体泛型参数在字面量作用域不在名字表里，
// res_type_node 会把 `T` 误解析成名为 "T" 的具名类型 -> 与实参比较必假（假拒）。故这些字段
// 的类型比对跳过；参数本身走绑定路径（is_struct_generic 判定，见 EXPR_STRUCT 分支）。
fn type_node_mentions_struct_param(si: int, tn: int) -> int:
    if tn < 0 || si < 0:
        return 0
    k := ast_kind(tn)
    if k == EXPR_IDENT:
        if is_struct_generic(si, ast_int_val(tn)):
            return 1
        return 0
    if k == EXPR_ARRAY || k == EXPR_REFTYPE || k == EXPR_PTRTYPE || k == EXPR_OPTIONAL:
        // EXPR_OPTIONAL：内层提及形参（`T?` 字段），因此同上跳过字面量处的静态比对。
        return type_node_mentions_struct_param(si, ast_a(tn))
    if k == EXPR_GENERIC_APPLY:
        if is_struct_generic(si, ast_a(tn)):
            return 1
        cnt := ast_c(tn)
        an: mut = ast_b(tn)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            if an >= 0:
                if type_node_mentions_struct_param(si, an) != 0:
                    return 1
            an = an + 1
            i = i + 1
        return 0
    return 0

// 类型展示名（诊断措辞用）：具名/基型/泛型应用基名走 get_type_name，其余构造子递归拼装。
// 未识别 -> "?"（不伪造名字）。
fn type_display(ti: int) -> string:
    if is_fn_ti(ti):
        s: mut = "fn("
        pc := fn_sig_param_count(ti)
        i: mut = 0
        loop:
            if i >= pc:
                break
            if i > 0:
                s = s + ", "
            s = s + type_display(fn_sig_param_ti(ti, i))
            i = i + 1
        s = s + ") -> " + type_display(fn_sig_ret_ti(ti))
        return s
    k := get_type_kind(ti)
    // 泛型应用先于 get_type_name 捷径处理：后者对
    // TYP_GENERIC_APPLY 只返回基名，因此实参全丢（expected Box, got Box，
    // 真正不匹配的那个类型实参恰是读者最需要的），且使本函数下方的实参分支
    // 成死码。此处展开成 `Box[int]` / `Pair[Box[int], string]` 形式。
    if k == TYP_GENERIC_APPLY:
        base := get_type_data(ti)
        s : string, mut
        s = type_display(base)
        s = s + "["
        start := get_type_extra(ti)
        cnt: mut = decodeField(g_gen_apply_data, start * 8, signedLittleEndianField(8))
        i: mut = 0
        loop:
            if i >= cnt:
                break
            if i > 0:
                s = s + ", "
            s = s + type_display(decodeField(g_gen_apply_data, (start + 1 + i) * 8, signedLittleEndianField(8)))
            i = i + 1
        s = s + "]"
        return s
    ni := get_type_name(ti)
    if ni >= 0:
        return istr_get(ni)
    if k == TYP_ARRAY:
        return "[" + type_display(get_type_data(ti)) + "; " + intStr(get_type_extra(ti)) + "]"
    if k == TYP_SLICE:
        return "[" + type_display(get_type_data(ti)) + "]"
    if k == TYP_PTR:
        if ptr_mut(get_type_extra(ti)) != 0:
            return "*mut " + type_display(get_type_data(ti))
        return "*" + type_display(get_type_data(ti))
    if k == TYP_REF:
        return "&" + type_display(get_type_data(ti))
    if k == TYP_GENERIC_PARAM:
        return istr_get(decl_src_for_unique(get_type_data(ti)))
    if k == TYP_DYN:
        return "dyn"
    // `T?` 显示为 `T?`、null 单点类型显示为 "null"（诊断措辞；未识别仍 "?"）
    if k == TYP_OPTIONAL:
        return type_display(get_type_data(ti)) + "?"
    if k == TYP_NULL:
        return "null"
    return "?"

fn is_struct_generic(si: int, name_idx: int) -> bool:
    if si < 0 || si >= g_struct_count:
        return false
    gi: mut = 0
    loop:
        if gi >= si_generic_count(si):
            return false
        if si_generic_name(si, gi) == name_idx:
            return true
        gi = gi + 1
    return false

fn find_struct_by_name(name_idx: int) -> int:
    if g_cur_lib < 0:
        return find_struct(name_idx)
    // The parser stores the source name, not the library-qualified unique name.
    // Resolve source + current library first, otherwise a user declaration that
    // shadows a library type falls through to the library's entry.
    own := decl_map_find(name_idx, DECL_STRUCT, g_cur_lib)
    if own >= 0:
        uniq_own := decodeField(g_decl_map, own * 40 + 24, signedLittleEndianField(8))
        so := find_struct(uniq_own)
        if so >= 0:
            return so
    rec := decl_map_find_unique(name_idx)
    if rec >= 0:
        if decodeField(g_decl_map, rec * 40 + 8, signedLittleEndianField(8)) == DECL_STRUCT && decodeField(g_decl_map, rec * 40, signedLittleEndianField(8)) != name_idx:
            return find_struct(name_idx)
    si := find_gsym_kind(name_idx, SYM_TYPE)
    if si < 0 || sym_kind(si) != SYM_TYPE:
        if g_cur_lib < 0:
            return find_struct(name_idx)
        return -1
    ti := sym_type(si)
    if ti >= 0 && ti < g_type_count && get_type_kind(ti) == TYP_NAMED:
        return find_struct(get_type_data(ti))
    if g_cur_lib < 0:
        return find_struct(name_idx)
    return -1

// M1-B1: expected-type propagation for named relation literals.
//
// The parser resolves a literal by its field-name set. When two records share
// that set it leaves an unambiguous sentinel (`$v6.pending_named_relation`) and
// records no struct index. The checker resolves it from the target type that the
// surrounding construct already knows (annotated binding / declared return).
fn resolve_pending_relation_literal(node: int, expected_ti: int) -> int:
    if node < 0 || ast_kind(node) != EXPR_STRUCT:
        return 0
    if ast_int_val(node) >= 0:
        return 0
    if ast_a(node) != v6_rel_pending_ni():
        return 0
    if expected_ti < 0 || expected_ti >= g_type_count:
        return 0
    if get_type_kind(expected_ti) != TYP_NAMED:
        return 0
    unique := get_type_data(expected_ti)
    si := find_struct(unique)
    if si < 0:
        return 0
    // The expected type decides the record; membership/missing-field checks are
    // reported by the normal EXPR_STRUCT path (TS01/TS02/TS04), not here.
    ast_set_a(node, si_name(si))
    ast_set_int_val(node, si)
    return 1

// M1-B1（序列元素）：注解/返回/实参位给出 `[T]` / `[T; N]` 时，把元素类型传给
// 每个歧义关系字面量元素。列表字面量 AST：a = 首 wrapper，b = 元素个数，
// wrapper.a = 元素值节点。
fn resolve_container_elements(node: int, expected_ti: int) -> int:
    if node < 0 || expected_ti < 0 || expected_ti >= g_type_count:
        return 0
    if ast_kind(node) != EXPR_ARRAY:
        return 0
    ek := get_type_kind(expected_ti)
    if ek != TYP_ARRAY && ek != TYP_SLICE:
        return 0
    elem_ti := get_type_data(expected_ti)
    w0 := ast_a(node)
    cnt := ast_b(node)
    if w0 < 0 || cnt <= 0:
        return 0
    i: mut = 0
    loop:
        if i >= cnt:
            break
        resolve_pending_relation_literal(ast_a(w0 + i), elem_ti)
        i = i + 1
    return 1

// §5.10 普通关系类型的结构兼容：成员名称集合按目标字段逐一匹配，源可以更宽。
// 递归深度上限防止递归记录类型无限展开；Enum/Interface 仍按名义身份处理
//（只对 TYP_NAMED 且能落到记录声明的类型生效）。
fn relation_structurally_compatible(src_ti: int, tgt_ti: int) -> int:
    if src_ti < 0 || tgt_ti < 0:
        return 0
    if src_ti >= g_type_count || tgt_ti >= g_type_count:
        return 0
    if get_type_kind(src_ti) != TYP_NAMED || get_type_kind(tgt_ti) != TYP_NAMED:
        return 0
    ssi := find_struct(get_type_data(src_ti))
    tsi := find_struct(get_type_data(tgt_ti))
    if ssi < 0 || tsi < 0:
        return 0
    if si_generic_count(ssi) > 0 || si_generic_count(tsi) > 0:
        return 0
    if g_relation_compat_depth >= 8:
        return 0
    g_relation_compat_depth = g_relation_compat_depth + 1
    res: mut = 1
    fi: mut = 0
    loop:
        if fi >= si_field_count(tsi):
            break
        tname := si_field_name(tsi, fi)
        sj := struct_field_index_by_name(ssi, tname)
        if sj < 0:
            res = 0
            break
        sv := res_type_node(si_field_type_node(ssi, sj))
        tv := res_type_node(si_field_type_node(tsi, fi))
        if type_compat_strict(sv, tv) != 1:
            res = 0
            break
        fi = fi + 1
    g_relation_compat_depth = g_relation_compat_depth - 1
    return res

fn res_call_type(node: int, func_fi: int) -> int:
    // Resolve a type node for call inference, treating generic params as TYP_GENERIC_PARAM
    if node < 0:
        return TI_UNIT
    if ast_kind(node) == EXPR_FN_TYPE:
        return res_fn_type_node(node, func_fi)
    if ast_kind(node) == 0:
        // 单表 ty_code_to_ti。本站点与 res_type_node 的唯一差别是 NEVER：ty_code_to_ti 没有
        // TY_NEVER 分支时落到 TI_UNIT。该差异显式保留：never 在调用位点按 unit 处理。
        tv := ast_type_val(node)
        mapped: mut = ty_code_to_ti(tv)
        if mapped < 0 || tv == TY_NEVER:
            mapped = TI_UNIT
        return mapped
    if ast_kind(node) == EXPR_IDENT:
        name_idx := ast_int_val(node)
        if is_func_generic(func_fi, name_idx):
            return alloc_type(TYP_GENERIC_PARAM, name_idx, 0)
        // Regular named type
        si := find_gsym_kind(name_idx, SYM_TYPE)
        if si >= 0 && sym_kind(si) == SYM_TYPE:
            return sym_type(si)
        return alloc_named_type(name_idx)
    if ast_kind(node) == EXPR_GENERIC_APPLY:
        name_idx := ast_a(node)
        first_an := ast_b(node)
        ac := ast_c(node)
        si := find_gsym_kind(name_idx, SYM_TYPE)
        if si < 0 || sym_kind(si) != SYM_TYPE:
            return TI_UNIT
        base_ti := sym_type(si)
        // 两趟（同 res_type_node 的泛型应用分支：实参解析会追加嵌套应用携带值）
        args : string, mut
        if ac > 0:
            args = alloc(ac * 8)
            ai: mut = 0
            an: mut = first_an
            loop:
                if ai >= ac:
                    break
                encodeField(args, ai * 8, res_call_type(an, func_fi), littleEndianField(8))
                ai = ai + 1
                an = an + 1
        // 调用位点的实例化检查（与 res_type_node 同源；本节的存在理由
        // = 调用位点的类型语法（形参/返回/字段）两侧都要覆盖，见 res_call_type 头注的域差）。
        gen_inst_constr_check(node, find_struct(name_idx), find_enum(name_idx), args, ac)
        ds := g_gen_apply_data_count
        grow_gen_apply_data(ds + 1 + ac)
        encodeField(g_gen_apply_data, ds * 8, ac, littleEndianField(8))
        ai2: mut = 0
        loop:
            if ai2 >= ac:
                break
            encodeField(g_gen_apply_data, (ds + 1 + ai2) * 8, decodeField(args, ai2 * 8, signedLittleEndianField(8)), littleEndianField(8))
            ai2 = ai2 + 1
        g_gen_apply_data_count = ds + 1 + ac
        return alloc_type(TYP_GENERIC_APPLY, base_ti, ds)
    if ast_kind(node) == EXPR_ARRAY:
        // `[T]` / `[T; N]` in a call parameter position. Without this branch
        // every array parameter resolved to TI_UNIT and argument checking saw
        // a bogus unit target.
        elem := res_call_type(ast_a(node), func_fi)
        sz := ast_int_val(node)
        if sz == 0:
            return alloc_type(TYP_SLICE, elem, 0)
        return alloc_type(TYP_ARRAY, elem, sz)
    if ast_kind(node) == EXPR_REFTYPE:
        inner := res_call_type(ast_a(node), func_fi)
        mf := ast_int_val(node)
        return alloc_type(TYP_REF, inner, mf)
    if ast_kind(node) == EXPR_PTRTYPE:
        inner := res_call_type(ast_a(node), func_fi)
        return alloc_type(TYP_PTR, inner, ptr_extra(ast_data(node), ast_int_val(node)))
    if ast_kind(node) == EXPR_OPTIONAL:
        // `T?` 在调用位点的解析（与 res_type_node 同语义；本函数只多一条
        // 泛型形参分支的差异，见函数头注，optional 分支两侧一致）。
        inner := res_call_type(ast_a(node), func_fi)
        return alloc_type(TYP_OPTIONAL, inner, 0)
    return TI_UNIT

// ─── Deferred type-variable solver ───────────────────────────────────────
// A missing generic struct field is represented by a fresh TYP_GENERIC_PARAM
// row whose name starts with `__solve`. The apply-data slot that holds the row
// is registered here. Binding writes the concrete row into every registered
// slot, so every alias of the same value sees the same solution.
fn solve_grow(needed: int):
    if needed <= g_solve_cap:
        return
    nc: mut = g_solve_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    rb := alloc(nc * 8)
    byteCopy(g_solve_rows, 0, rb, 0, g_solve_cap * 8)
    g_solve_rows = rb
    sb := alloc(nc * 8)
    byteCopy(g_solve_slots, 0, sb, 0, g_solve_cap * 8)
    g_solve_slots = sb
    ub := alloc(nc * 8)
    byteCopy(g_solve_used, 0, ub, 0, g_solve_cap * 8)
    g_solve_used = ub
    lb := alloc(nc * 8)
    byteCopy(g_solve_lines, 0, lb, 0, g_solve_cap * 8)
    g_solve_lines = lb
    cb := alloc(nc * 8)
    byteCopy(g_solve_cols, 0, cb, 0, g_solve_cap * 8)
    g_solve_cols = cb
    g_solve_cap = nc

fn solve_is_var(ti: int) -> int:
    if ti < 0:
        return 0
    if get_type_kind(ti) != TYP_GENERIC_PARAM:
        return 0
    ni := get_type_data(ti)
    if ni < 0:
        return 0
    name := istr_get(ni)
    if strlen(name) < 7:
        return 0
    if substr(name, 0, 7) == "__solve":
        return 1
    return 0

fn solve_new(line: int, col: int) -> int:
    g_solve_seq = g_solve_seq + 1
    ni := str_intern("__solve" + intStr(g_solve_seq))
    ti := alloc_type(TYP_GENERIC_PARAM, ni, 0)
    // The row is registered by solve_register_slot once the apply-data block
    // exists. Creation without a slot is a compiler bug; keep it out of the
    // live table.
    return ti

fn solve_register_slot(row: int, slot: int, line: int, col: int):
    solve_grow(g_solve_count + 1)
    n := g_solve_count
    encodeField(g_solve_rows, n * 8, row, littleEndianField(8))
    encodeField(g_solve_slots, n * 8, slot, littleEndianField(8))
    encodeField(g_solve_used, n * 8, 0, littleEndianField(8))
    encodeField(g_solve_lines, n * 8, line, littleEndianField(8))
    encodeField(g_solve_cols, n * 8, col, littleEndianField(8))
    g_solve_count = n + 1

fn solve_mark_used(ti: int):
    if ti < 0:
        return
    k := get_type_kind(ti)
    if k == TYP_GENERIC_PARAM:
        if solve_is_var(ti) == 0:
            return
        i: mut = 0
        loop:
            if i >= g_solve_count:
                break
            if decodeField(g_solve_rows, i * 8, signedLittleEndianField(8)) == ti:
                encodeField(g_solve_used, i * 8, 1, littleEndianField(8))
            i = i + 1
        return
    if k == TYP_ARRAY || k == TYP_SLICE || k == TYP_REF || k == TYP_PTR || k == TYP_OPTIONAL:
        solve_mark_used(get_type_data(ti))
        return
    if k == TYP_GENERIC_APPLY:
        st := get_type_extra(ti)
        cnt := decodeField(g_gen_apply_data, st * 8, signedLittleEndianField(8))
        i2: mut = 0
        loop:
            if i2 >= cnt:
                break
            solve_mark_used(decodeField(g_gen_apply_data, (st + 1 + i2) * 8, signedLittleEndianField(8)))
            i2 = i2 + 1
        return
    if k == TYP_TUPLE:
        st2 := get_type_extra(ti)
        cnt2 := get_type_data(ti)
        i3: mut = 0
        loop:
            if i3 >= cnt2:
                break
            solve_mark_used(decodeField(g_gen_apply_data, (st2 + i3) * 8, signedLittleEndianField(8)))
            i3 = i3 + 1

fn solve_resolve(ti: int) -> int:
    if solve_is_var(ti) == 0:
        return ti
    i: mut = 0
    loop:
        if i >= g_solve_count:
            return ti
        if decodeField(g_solve_rows, i * 8, signedLittleEndianField(8)) == ti:
            cur := decodeField(g_gen_apply_data, decodeField(g_solve_slots, i * 8, signedLittleEndianField(8)), signedLittleEndianField(8))
            if solve_is_var(cur) == 0:
                return cur
        i = i + 1
    return ti

fn ti_has_solver(ti: int) -> int:
    if ti < 0:
        return 0
    k := get_type_kind(ti)
    if k == TYP_GENERIC_PARAM:
        return solve_is_var(ti)
    if k == TYP_ARRAY || k == TYP_SLICE || k == TYP_REF || k == TYP_PTR || k == TYP_OPTIONAL:
        return ti_has_solver(get_type_data(ti))
    if k == TYP_GENERIC_APPLY:
        st := get_type_extra(ti)
        cnt := decodeField(g_gen_apply_data, st * 8, signedLittleEndianField(8))
        i: mut = 0
        loop:
            if i >= cnt:
                break
            if ti_has_solver(decodeField(g_gen_apply_data, (st + 1 + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
    if k == TYP_TUPLE:
        st2 := get_type_extra(ti)
        cnt2 := get_type_data(ti)
        i2: mut = 0
        loop:
            if i2 >= cnt2:
                break
            if ti_has_solver(decodeField(g_gen_apply_data, (st2 + i2) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i2 = i2 + 1
    return 0

fn solve_bind(row: int, concrete: int) -> bool:
    if solve_is_var(row) == 0:
        return false
    if concrete < 0:
        return false
    if solve_is_var(concrete) != 0:
        // Two unbound variables stay independent (the language rule); accepting
        // them is not a binding.
        return true
    found: mut = 0
    conflict: mut = 0
    i: mut = 0
    loop:
        if i >= g_solve_count:
            break
        if decodeField(g_solve_rows, i * 8, signedLittleEndianField(8)) == row:
            slot := decodeField(g_solve_slots, i * 8, signedLittleEndianField(8))
            cur := decodeField(g_gen_apply_data, slot, signedLittleEndianField(8))
            if cur == row || solve_is_var(cur) != 0:
                encodeField(g_gen_apply_data, slot, concrete, littleEndianField(8))
                encodeField(g_solve_used, i * 8, 1, littleEndianField(8))
                found = 1
            else:
                if type_compat_strict(concrete, cur) != 1:
                    conflict = 1
                found = 1
        i = i + 1
    if conflict != 0:
        return false
    return found != 0

fn solve_finalize():
    i: mut = 0
    loop:
        if i >= g_solve_count:
            return
        row := decodeField(g_solve_rows, i * 8, signedLittleEndianField(8))
        slot := decodeField(g_solve_slots, i * 8, signedLittleEndianField(8))
        cur := decodeField(g_gen_apply_data, slot, signedLittleEndianField(8))
        if solve_is_var(cur) != 0:
            if decodeField(g_solve_used, i * 8, signedLittleEndianField(8)) != 0:
                check_error(EC_TG_BOUND, "type variable of an omitted generic field is still unbound at scope end", decodeField(g_solve_lines, i * 8, signedLittleEndianField(8)), decodeField(g_solve_cols, i * 8, signedLittleEndianField(8)))
            else:
                // An unused type-variable field is a witness. A concrete unit
                // binding keeps unbound rows out of the .ccr TYPE segment.
                encodeField(g_gen_apply_data, slot, TI_UNIT, littleEndianField(8))
        i = i + 1

fn rel_grow(needed: int):
    if needed <= g_rel_cap:
        return
    nc: mut = g_rel_cap * 2
    if nc < 32:
        nc = 32
    if nc < needed:
        nc = needed + 32
    a := alloc(nc * 8)
    byteCopy(g_rel_fi, 0, a, 0, g_rel_cap * 8)
    g_rel_fi = a
    b := alloc(nc * 8)
    byteCopy(g_rel_struct, 0, b, 0, g_rel_cap * 8)
    g_rel_struct = b
    c := alloc(nc * 8)
    byteCopy(g_rel_field, 0, c, 0, g_rel_cap * 8)
    g_rel_field = c
    d := alloc(nc * 8)
    byteCopy(g_rel_val, 0, d, 0, g_rel_cap * 8)
    g_rel_val = d
    g_rel_cap = nc

fn rel_add(fi: int, struct_ni: int, field_idx: int, val_ti: int):
    if fi < 0 || struct_ni < 0 || field_idx < 0 || val_ti < 0:
        return
    rel_grow(g_rel_count + 1)
    n := g_rel_count
    encodeField(g_rel_fi, n * 8, fi, littleEndianField(8))
    encodeField(g_rel_struct, n * 8, struct_ni, littleEndianField(8))
    encodeField(g_rel_field, n * 8, field_idx, littleEndianField(8))
    encodeField(g_rel_val, n * 8, val_ti, littleEndianField(8))
    g_rel_count = n + 1

fn call_recv_grow(needed: int):
    if needed <= g_call_recv_cap:
        return
    nc: mut = g_call_recv_cap * 2
    if nc < 32:
        nc = 32
    if nc < needed:
        nc = needed + 32
    nb := alloc(nc * 8)
    i: mut = 0
    loop:
        if i >= nc:
            break
        encodeField(nb, i * 8, -1, littleEndianField(8))
        i = i + 1
    byteCopy(g_call_recv, 0, nb, 0, g_call_recv_cap * 8)
    g_call_recv = nb
    g_call_recv_cap = nc

fn call_recv_set(node: int, ti: int):
    if node < 0:
        return
    call_recv_grow(node + 1)
    encodeField(g_call_recv, node * 8, ti, littleEndianField(8))

fn call_recv_get(node: int) -> int:
    if node < 0 || node >= g_call_recv_cap:
        return -1
    return decodeField(g_call_recv, node * 8, signedLittleEndianField(8))

// Apply the template's `self.field = param` relations to a concrete receiver
// application. `g_gen_map` already holds the method's argument bindings.
fn rel_apply(fi: int, recv_ti: int, line: int, col: int):
    if fi < 0 || recv_ti < 0:
        return
    if get_type_kind(recv_ti) != TYP_GENERIC_APPLY:
        return
    base := get_type_data(recv_ti)
    if get_type_kind(base) != TYP_NAMED:
        return
    struct_ni := get_type_data(base)
    si := find_struct(struct_ni)
    if si < 0:
        return
    start := get_type_extra(recv_ti)
    cnt := decodeField(g_gen_apply_data, start * 8, signedLittleEndianField(8))
    i: mut = 0
    loop:
        if i >= g_rel_count:
            return
        if decodeField(g_rel_fi, i * 8, signedLittleEndianField(8)) == fi && decodeField(g_rel_struct, i * 8, signedLittleEndianField(8)) == struct_ni:
            fld := decodeField(g_rel_field, i * 8, signedLittleEndianField(8))
            v: mut = decodeField(g_rel_val, i * 8, signedLittleEndianField(8))
            if get_type_kind(v) == TYP_GENERIC_PARAM:
                vn := get_type_data(v)
                found: mut = -1
                mi: mut = 0
                loop:
                    if mi >= g_gen_map_count:
                        break
                    if decodeField(g_gen_map_names, mi * 8, signedLittleEndianField(8)) == vn:
                        found = decodeField(g_gen_map_types, mi * 8, signedLittleEndianField(8))
                        break
                    mi = mi + 1
                v = found
            if v >= 0 && fld < si_field_count(si):
                tn := si_field_type_node(si, fld)
                gi: mut = -1
                if tn >= 0 && ast_kind(tn) == EXPR_IDENT:
                    gname := ast_int_val(tn)
                    g: mut = 0
                    loop:
                        if g >= si_generic_count(si):
                            break
                        if si_generic_name(si, g) == gname:
                            gi = g
                            break
                        g = g + 1
                if gi >= 0 && gi < cnt:
                    slot := (start + 1 + gi) * 8
                    cur := decodeField(g_gen_apply_data, slot, signedLittleEndianField(8))
                    if solve_is_var(cur) != 0:
                        if !solve_bind(cur, v):
                            check_error(EC_TG_BOUND, "generic field solution conflicts with an earlier solution", line, col)
                    else:
                        if type_compat_strict(v, cur) != 1:
                            check_error(EC_TG_BOUND, "generic field solution conflicts with an earlier solution", line, col)
        i = i + 1

fn unify_types(pattern: int, concrete: int) -> bool:
    if pattern == concrete:
        return true
    if solve_is_var(pattern) != 0:
        return solve_bind(pattern, concrete)
    pk := get_type_kind(pattern)
    ck := get_type_kind(concrete)
    if pk < 0 || ck < 0:
        return false
    // ─── T? 模式（TYP_OPTIONAL）分支 ───
    // T? 模式不能走通用后备路径，否则内层泛型参数不替换、不绑定，判定恒假。泛型调用中的 T?
    // 形参必须在这里绑定或校验；否则实例键会由其他实参决定，合法调用也会被判失败。
    // 可选目标的统一规则与 type_compat_strict 的可选目标分支一致：裸值可以进入 T?。
    //  1. concrete 也是 optional 时，内层对内层递归；
    //  2. 否则内层 pattern 对 concrete 递归。
    // 内层是泛型参数时，由下方 TYP_GENERIC_PARAM 分支绑定（未绑定）或比对（已绑定）。
    if pk == TYP_OPTIONAL:
        inner_p := get_type_data(pattern)
        if inner_p < 0:
            return false
        if ck == TYP_OPTIONAL:
            inner_c := get_type_data(concrete)
            if inner_c < 0:
                return false
            return unify_types(inner_p, inner_c)
        return unify_types(inner_p, concrete)
    if pk == TYP_GENERIC_PARAM:
        name_idx := get_type_data(pattern)
        mi: mut = 0
        loop:
            if mi >= g_gen_map_count:
                break
            if decodeField(g_gen_map_names, mi * 8, signedLittleEndianField(8)) == name_idx:
                // 参序归一：源 = concrete（实参），目标 = 已绑定项
                return type_compat_strict(concrete, decodeField(g_gen_map_types, mi * 8, signedLittleEndianField(8))) == 1
            mi = mi + 1
        grow_gen_map(g_gen_map_count + 1)
        encodeField(g_gen_map_names, g_gen_map_count * 8, name_idx, littleEndianField(8))
        encodeField(g_gen_map_types, g_gen_map_count * 8, concrete, littleEndianField(8))
        g_gen_map_count = g_gen_map_count + 1
        return true
        return false
    if pk == TYP_GENERIC_APPLY && ck == TYP_GENERIC_APPLY:
        // 参序归一：源 = concrete 基型，目标 = pattern 基型（两侧恒 TYP_NAMED，因此方向规则不可达）
        if type_compat_strict(get_type_data(concrete), get_type_data(pattern)) != 1:
            return false
        ps := get_type_extra(pattern)
        cs := get_type_extra(concrete)
        pc := decodeField(g_gen_apply_data, ps * 8, signedLittleEndianField(8))
        cc := decodeField(g_gen_apply_data, cs * 8, signedLittleEndianField(8))
        if pc != cc:
            return false
        ai: mut = 0
        loop:
            if ai >= pc:
                break
            if !unify_types(decodeField(g_gen_apply_data, (ps + 1 + ai) * 8, signedLittleEndianField(8)), decodeField(g_gen_apply_data, (cs + 1 + ai) * 8, signedLittleEndianField(8))):
                return false
            ai = ai + 1
        return true
    // 参序归一：源 = concrete（实参），目标 = pattern（声明）
    return type_compat_strict(concrete, pattern) == 1

fn substitute_return_type(ti: int) -> int:
    // Substitute generic params using g_gen_map
    if g_gen_map_count == 0:
        return ti
    k: mut = get_type_kind(ti)
    if k == TYP_GENERIC_PARAM:
        name_idx := get_type_data(ti)
        mi: mut = 0
        loop:
            if mi >= g_gen_map_count:
                break
            if decodeField(g_gen_map_names, mi * 8, signedLittleEndianField(8)) == name_idx:
                return decodeField(g_gen_map_types, mi * 8, signedLittleEndianField(8))
            mi = mi + 1
        return ti
    if k == TYP_GENERIC_APPLY:
        base := get_type_data(ti)
        start: mut = get_type_extra(ti)
        count := decodeField(g_gen_apply_data, start * 8, signedLittleEndianField(8))
        // 两趟（同 res_type_node：递归代换会追加嵌套应用携带值，因此先算进暂存再认领块）
        subs : string, mut
        if count > 0:
            subs = alloc(count * 8)
            ai: mut = 0
            loop:
                if ai >= count:
                    break
                encodeField(subs, ai * 8, substitute_return_type(decodeField(g_gen_apply_data, (start + 1 + ai) * 8, signedLittleEndianField(8))), littleEndianField(8))
                ai = ai + 1
        new_start := g_gen_apply_data_count
        grow_gen_apply_data(new_start + 1 + count)
        encodeField(g_gen_apply_data, new_start * 8, count, littleEndianField(8))
        ai2: mut = 0
        loop:
            if ai2 >= count:
                break
            encodeField(g_gen_apply_data, (new_start + 1 + ai2) * 8, decodeField(subs, ai2 * 8, signedLittleEndianField(8)), littleEndianField(8))
            ai2 = ai2 + 1
        g_gen_apply_data_count = new_start + 1 + count
        return alloc_type(TYP_GENERIC_APPLY, base, new_start)
    return ti

fn infer_gen_call(fi: int, call_node: int, first_arg: int, arg_count: int) -> int:
    return infer_gen_call_recv(fi, call_node, first_arg, arg_count, -1)

// `recv_ti >= 0` means this is a method call: the receiver is bound against the
// first parameter and the argument list starts at the second one. Direct calls
// pass -1 and keep the 1:1 mapping. Before this, a method on a generic struct
// had no binding at all (its argument list excludes the receiver), so the
// instance fell back to unit.
fn infer_gen_call_recv(fi: int, call_node: int, first_arg: int, arg_count: int, recv_ti: int) -> int:
    // Infer concrete types for a generic function call
    fn_node := fi_ast_node(fi)
    first_param := ast_b(fn_node)
    param_count := ast_c(fn_node)
    ret_type_node := ast_type_val(fn_node)

    g_gen_map_count = 0
    g_gen_map_cap = 0

    // First pass: infer arg types and build mapping
    pi: mut = 0
    pn: mut = first_param
    an: mut = first_arg
    if recv_ti >= 0 && pn >= 0:
        orig_recv_node := ast_data(pn)
        if orig_recv_node >= 0:
            recv_pattern := res_call_type(orig_recv_node, fi)
            if !unify_types(recv_pattern, recv_ti):
                println("[S1-RECV] line=" + intStr(ast_line(call_node)) + " p=" + type_display(recv_pattern) + " r=" + type_display(recv_ti))
        pn = pn + 1
        loop:
            if pn >= g_ast_count:
                pn = -1
                break
            if ast_kind(pn) == EXPR_PARAM:
                break
            pn = pn + 1
        pi = 1
    loop:
        ai_guard: mut = pi
        if recv_ti >= 0:
            ai_guard = pi - 1
        if pi >= param_count || ai_guard >= arg_count:
            break
        if pn < 0 || an < 0:
            break

        orig_type_node := ast_data(pn)  // original param type node

        if orig_type_node >= 0:
            pattern_ti := res_call_type(orig_type_node, fi)
            concrete_ti: mut = infer_expr(ast_a(an))
            // This path records the discarded result but does not block. It skips
            // two false-positive shapes: an integer literal passed to a numeric
            // parameter (literal polymorphism, where unify_types rejects int to dex
            // or int?), and an unresolved TI_UNIT form. Generic T to T and None to
            // T? are handled by unify_types. Method receiver offsets and variadic
            // arguments are out of scope. All decisions go through unify_types.
            s1_skip: mut = 0
            if ast_kind(ast_a(an)) == EXPR_INT:
                s1_skip = 1
            if concrete_ti == TI_UNIT:
                s1_skip = 1
            if !unify_types(pattern_ti, concrete_ti):
                if s1_skip == 0:
                    println("[S1-ARG] line=" + intStr(ast_line(ast_a(an))) + " col=" + intStr(ast_col(ast_a(an))) + " pi=" + intStr(pi) + " p=" + type_display(pattern_ti) + " a=" + type_display(concrete_ti))
        else:
            infer_expr(ast_a(an))

        pi = pi + 1
        // ─── 参数列表导航 ───
        // parser 先分配形参的类型节点，再分配形参节点，每个类型都占一个节点，因此
        // EXPR_PARAM 在 AST 中不连续，pn + 1 不一定是下一个形参。游标必须扫到下一个
        // EXPR_PARAM；否则会落到类型节点上，读出错误的声明类型。
        // 非泛型形参的声明类型约束在调用推断中会被绕过，gparam(T) 分支会给未绑定的形参
        // 绑定 T，例如 fn take[T](n: int, a: T)。因此前扫到下一个 EXPR_PARAM；扫到表尾时
        // 置 -1 并退出外循环。
        pn = pn + 1
        loop:
            if pn >= g_ast_count:
                pn = -1
                break
            if ast_kind(pn) == EXPR_PARAM:
                break
            pn = pn + 1
        an = ast_b(an)  // next EXPR_ARG

    if recv_ti >= 0:
        recv_base: mut = recv_ti
        if get_type_kind(recv_base) == TYP_REF:
            recv_base = get_type_data(recv_base)
        call_recv_set(call_node, recv_base)
        rel_apply(fi, recv_base, ast_line(call_node), ast_col(call_node))

    // Check generic constraints (if any)
    gc := fi_generic_count(fi)
    if gc > 0:
        gci: mut = 0
        loop:
            if gci >= gc:
                break
            constr_idx := fi * MAX_GENERICS + gci
            if constr_idx < g_generic_constr_count:
                iface_ni := decodeField(g_generic_constr, constr_idx * 8, signedLittleEndianField(8))
                if iface_ni >= 0:
                    pname_ni := fi_generic_name(fi, gci)
                    concrete_ti: mut = -1
                    hmi: mut = 0
                    loop:
                        if hmi >= g_gen_map_count:
                            break
                        if decodeField(g_gen_map_names, hmi * 8, signedLittleEndianField(8)) == pname_ni:
                            concrete_ti = decodeField(g_gen_map_types, hmi * 8, signedLittleEndianField(8))
                            break
                        hmi = hmi + 1
                    if concrete_ti >= 0:
                        // 先走本质轴引擎判定（约束名 = 原生/已声明
                        // 类型名时 `ty_sub(实参项, 约束项)` + 反例）；用户接口名，因此0 不在此直取
                        // (1 returns early; 0/-1 falls through to the existing
                        // check_iface path, keeping its wording and deduplication.
                        // New diagnostic wording is handled in gen_constr_satisfied.)
                        if gen_constr_satisfied(iface_ni, concrete_ti) == 0:
                            if gen_constr_seen_add(call_node * MAX_GENERICS + gci) != 0:
                                gen_constr_raise(concrete_ti, iface_ni, ast_line(call_node), ast_col(call_node))
                        else:
                            type_ni := get_type_name(concrete_ti)
                            if type_ni >= 0:
                                ii := find_iface(iface_ni)
                                if ii >= 0:
                                    if !check_iface(type_ni, ii):
                                        check_error(EC_TG_BOUND, "Type '" + istr_get(type_ni) + "' does not satisfy interface '" + istr_get(iface_ni) + "'", ast_line(call_node), ast_col(call_node))
            gci = gci + 1

    // ─── 调用点泛型绑定登记（monomorph 实例键类型项化）───
    // 按被调方泛型形参声明序登记 ti 段，块格式为 [count, ti...]。节点 int_val 是块起始 + 1，
    // 0 表示没有绑定；parser 创建 EXPR_CALL 时 int_val 初值为 0。ir_gen 据此生成规范实例键
    // inst_key_of_ti，并用 ti 型替换具体类型（monomorph.cr）。
    // 绑定全缺（g_gen_map_count == 0，如 T 只出现在返回型），因此不写（0 = 回落旧名字路径）。
    if g_gen_map_count > 0:
        gc_b := fi_generic_count(fi)
        if gc_b > 0:
            bstart := g_gen_binds_count
            grow_gen_binds(bstart + 1 + gc_b)
            encodeField(g_gen_binds, bstart * 8, gc_b, littleEndianField(8))
            gi_b: mut = 0
            loop:
                if gi_b >= gc_b:
                    break
                pname_b := fi_generic_name(fi, gi_b)
                tv_b: mut = -1
                hmi_b: mut = 0
                loop:
                    if hmi_b >= g_gen_map_count:
                        break
                    if decodeField(g_gen_map_names, hmi_b * 8, signedLittleEndianField(8)) == pname_b:
                        tv_b = decodeField(g_gen_map_types, hmi_b * 8, signedLittleEndianField(8))
                        break
                    hmi_b = hmi_b + 1
                // `__ret` is a synthesized output parameter, not an argument.
                // Fill it from the inferred return row (substituted with the
                // current argument bindings) so the bind block stays concrete;
                // otherwise IR generics fall back to `int`.
                if tv_b < 0:
                    pname_str := istr_get(pname_b)
                    if strlen(pname_str) >= 5:
                        if substr(pname_str, 0, 5) == "__ret":
                            rr: mut = -2
                            if fi >= 0 && fi < g_func_ret_count:
                                rr = decodeField(g_func_ret_ti, fi * 8, signedLittleEndianField(8))
                            if rr == -2:
                                rr = ty_code_to_ti(fi_return_type(fi))
                            if rr >= 0:
                                tv_b = substitute_return_type(rr)
                if tv_b >= 0:
                    tv_b = solve_resolve(tv_b)
                encodeField(g_gen_binds, (bstart + 1 + gi_b) * 8, tv_b, littleEndianField(8))
                gi_b = gi_b + 1
            g_gen_binds_count = bstart + 1 + gc_b
            ast_set_int_val(call_node, bstart + 1)

    // Inferred return: the checker stored the body-derived row. Substitute the
    // current call's generic bindings before the explicit return-node path.
    if fi >= 0 && fi < g_func_ret_count:
        rt_row := decodeField(g_func_ret_ti, fi * 8, signedLittleEndianField(8))
        if rt_row != -2:
            return substitute_return_type(rt_row)

    // Substitute return type
    if g_gen_map_count > 0 && ret_type_node >= 0:
        resolved_ret := res_call_type(ret_type_node, fi)
        return substitute_return_type(resolved_ret)

    // Fallback: look up from symbol table
    func_ni: mut = ast_a(fn_node)
    si := find_gsym_kind(func_ni, SYM_FN)
    if si >= 0 && sym_kind(si) == SYM_FN:
        return sym_type(si)
    return TI_UNIT

// --- check_func with generic param scope ---

fn check_func(fi: int):
    g_checker_current_fi = fi
    // Reset per-function borrow state
    g_borrow_count = 0
    g_borrow_cap = 0
    g_holder_count = 0
    g_holder_cap = 0
    g_borrow_scope_depth = 0
    g_borrow_scope_markers_cap = 0
    fn_node := fi_ast_node(fi)
    saved_lib := g_cur_lib
    g_cur_lib = lib_of_node(fn_node)
    // Extern functions have no body to check — skip
    if ast_kind(fn_node) == EXPR_EXTERN:
        return
    name_idx := ast_a(fn_node)  // EXPR_FN: a = name idx
    first_param := ast_b(fn_node)  // EXPR_FN: b = first param node
    param_count := ast_c(fn_node)  // EXPR_FN: c = param count
    return_type := fi_return_type(fi)  // EXPR_FN: raw return TY_*, safe from hotpatch encoding
    body := ast_data(fn_node)  // EXPR_FN: data = body node

    push_scope()
    // Register generic params if any
    if fi_generic_count(fi) > 0:
        gi: mut = 0
        loop:
            if gi >= fi_generic_count(fi):
                break
            gname_idx := decodeField(g_funcs, fi * ESZ_FUNCINFO + OFF_FI_GENERIC_NAMES + gi * 8, signedLittleEndianField(8))
            g_ti := alloc_type(TYP_GENERIC_PARAM, gname_idx, 0)
            def_sym(gname_idx, SYM_TYPE, g_ti, -1)
            gi = gi + 1
    // Add params to scope
    pi: mut = 0
    pn: mut = first_param
    loop:
        if pi >= param_count:
            break
        if pn < 0:
            break
        pname_idx := ast_a(pn)  // EXPR_PARAM: a = name idx
        self_mode := ast_int_val(pn)  // EXPR_PARAM: int_val = self mode (0=normal, 1=self, 2=&self, 3=&mut self, -1=variadic)
        if self_mode == -1:
            pi = pi + 1
            pn = pn + 1
            next
        ti: mut = TI_UNIT
        if self_mode == 0:
            // Regular param: resolve using original type node if it's non-base (named/generic)
            orig_type_node := ast_data(pn)
            if orig_type_node >= 0 && ast_kind(orig_type_node) != 0:
                ti = res_type_node(orig_type_node)
            else:
                // Base type: switch on type_val (TY_*)
                // 值经单表 `ty_code_to_ti`；本站点域 = {INT,DEX,BOOL,STRING,CHAR}
                //  （缺 UNIT/NEVER/7，UNIT 缺不等于行为差：映射值 = 初值 TI_UNIT；NEVER 差异携带值，
                //  fn f(b: never) 的形参符号类型是 unit，@raw_int 会报 TF07。
                ptype := ast_type_val(pn)
                ptype_mapped := ty_code_to_ti(ptype)
                if ptype_mapped >= 0 && ptype_mapped != TI_NEVER && ptype_mapped != TI_DYN:
                    ti = ptype_mapped
        else:
            fn_name := istr_get(fi_name(fi))
            fn_len := strlen(fn_name)
            dot_pos: mut = -1
            di: mut = 0
            loop:
                if di >= fn_len:
                    break
                if byteLoad(fn_name, di) == 46:
                    dot_pos = di
                    break
                // '.' = 46
                di = di + 1
            if dot_pos > 0:
                struct_name := substr(fn_name, 0, dot_pos)
                // Primitive impl receivers are keyed by the same names used in
                // the method table; there is no named-type symbol to resolve.
                if streq(struct_name, "int") != 0:
                    ti = TI_INT
                else if streq(struct_name, "string") != 0:
                    ti = TI_STR
                else if streq(struct_name, "bool") != 0:
                    ti = TI_BOOL
                else if streq(struct_name, "char") != 0:
                    ti = TI_CHAR
                else if streq(struct_name, "dex") != 0:
                    ti = TI_DEX
                struct_ni := str_intern(struct_name)
                si := find_gsym_kind(struct_ni, SYM_TYPE)
                if si >= 0 && sym_kind(si) == SYM_TYPE:
                    // Resolve through a type node, not sym_type: a generic struct
                    // written as a bare name becomes a generic apply there, which
                    // is what lets `self.field` substitute an inferred field type.
                    tnode := alloc_node(EXPR_IDENT, 0, 0, 0, struct_ni, 0, 0, 0, 0)
                    struct_ti := res_type_node(tnode)
                    if self_mode == 1:
                        // self by value
                        ti = struct_ti
                    else:
                        // &self (mode 2) or &mut self (mode 3)
                        mut_flag: mut = 0
                        if self_mode == 3:
                            mut_flag = 1
                        ti = alloc_type(TYP_REF, struct_ti, mut_flag)
            // A receiver may carry an explicit annotation (`self: Box`). It wins
            // over the mangled name: a free function has no "Struct.method" name
            // to derive from, and a method on a generic struct needs the same
            // generic-apply path a normal parameter takes.
            ann_node := ast_data(pn)
            if ann_node >= 0 && ast_kind(ann_node) != 0:
                base_ti := res_type_node(ann_node)
                if self_mode == 1:
                    ti = base_ti
                else:
                    ann_mut: mut = 0
                    if self_mode == 3:
                        ann_mut = 1
                    ti = alloc_type(TYP_REF, base_ti, ann_mut)
        def_sym(pname_idx, SYM_PARAM, ti, -1)
        pi = pi + 1
        // Params are not contiguous — type nodes are allocated between them
        pn = pn + 1
        loop:
            if pn >= g_ast_count:
                break
            if ast_kind(pn) == EXPR_PARAM:
                break
            pn = pn + 1
    // Check body
    if body >= 0:
        // Closure environment bindings: captured names are readable in the
        // hidden lambda body (IR gen loads them from the environment slot).
        cc := closure_cap_count_of(fi)
        ci: mut = 0
        loop:
            if ci >= cc:
                break
            def_sym(closure_cap_name_at(fi, ci), SYM_LOCAL, closure_cap_ti_at(fi, ci), -1)
            if closure_cap_mut_at(fi, ci) != 0:
                sym_set_mut(g_sym_count - 1, 1)
            ci = ci + 1
        ret_ti: mut = TI_UNIT
        // First check for named type via the stored type node (kind != 0)
        type_node := ast_type_val(fn_node)
        if type_node > 0 && ast_kind(type_node) != 0:
            ret_ti = res_type_node(type_node)
        else:
            // 值经单表 `ty_code_to_ti`；本站点域 = {INT..CHAR}（含 NEVER；缺 7，
            //  fn f() -> dyn 的体检查用 unit 作为后备，与 never 格互不干扰。
            ret_ti_mapped := ty_code_to_ti(return_type)
            if ret_ti_mapped >= 0 && ret_ti_mapped != TI_DYN:
                ret_ti = ret_ti_mapped
        // The parser synthesizes `__ret` when `->` is omitted. Record that this
        // function needs body-derived return inference.
        ret_inferred: mut = 0
        if get_type_kind(ret_ti) == TYP_GENERIC_PARAM:
            rn := istr_get(get_type_data(ret_ti))
            if strlen(rn) >= 5:
                if substr(rn, 0, 5) == "__ret":
                    ret_inferred = 1
        // nail3：先算 ret_ti / flow 检查，再推体， 逐 `return` 核对需要这两个值在手。
        //  次序改动是安全的：`res_type_node`/`ty_code_to_ti`/`scan_for_yield` 都只看
        //  声明与 AST，不依赖 `infer_expr(body)` 的结果。
        is_flow_fn: mut = 0
        if scan_for_yield(body) != 0:
            is_flow_fn = 1
        saved_ret_ti := g_cur_fn_ret_ti
        saved_ret_ok := g_cur_fn_ret_checked
        g_cur_fn_ret_ti = ret_ti
        g_cur_fn_ret_checked = 0
        if is_flow_fn == 0 && get_type_kind(ret_ti) != TYP_GENERIC_PARAM && fi_generic_count(fi) == 0:
            g_cur_fn_ret_checked = 1
        g_infer_ret_active = ret_inferred
        g_infer_ret_ti = -2
        saved_callsite_enabled := g_callsite_enabled
        g_callsite_enabled = 1
        body_ti := infer_expr(body)
        g_callsite_enabled = saved_callsite_enabled
        if ret_inferred != 0:
            iti: mut = g_infer_ret_ti
            if iti == -2:
                iti = body_ti
            encodeField(g_func_ret_ti, fi * 8, iti, littleEndianField(8))
        g_infer_ret_active = 0
        g_cur_fn_ret_ti = saved_ret_ti
        g_cur_fn_ret_checked = saved_ret_ok
        compat := type_compat_strict(body_ti, ret_ti)
        // 落空分析（TF01 统一处理，见 stmt_cannot_fall_through 头注）：体确定不能落空（如以
        // 无 break 的 loop 收尾），因此块类型 = 末语句类型推出的 unit 不是缺返回值的证据，
        // 等价于 never 格（与下行既有 TI_NEVER 豁免同路）。
        if compat != 1 && body_ti != TI_NEVER && stmt_cannot_fall_through(body) == 0:
            // Generic templates defer body/return compatibility to the
            // monomorphized instance, where parameter types are concrete. The
            // instance is revalidated by check_func in gen_create_instance.
            // Skip check for flow functions (yield instead of return).
            if !is_flow_fn && get_type_kind(ret_ti) != TYP_GENERIC_PARAM && fi_generic_count(fi) == 0:
                diag_type_incompatible(compat, EC_TF_RETURN, "Function return type mismatch", ast_line(fn_node), ast_col(fn_node))
    // 逐路径后置条件：把 #ensure(match result: ...) 展开为每个显式 return 一条 VC。
    proof_cases_expand(fn_node, fi)
    proof_simp_expand(fn_node, fi)
    spec_paths_expand(fn_node)
    proof_check_func(fn_node, fi)
    // 规约标注，在 pop_scope 之前（形参仍在作用域内，`#check(a > 0)` 才能定型）
    spec_check_func(fn_node, return_type)
    pop_scope()
    g_cur_lib = saved_lib

// 每函数标注检查， bool 型 + `#ensure` 的 `result` 域 + C1 子集（禁调用）。
// 时点 = `check_func` 尾部（形参已入作用域）；`result` 用嵌套作用域绑定，因此不泄进函数体。
// 判定约定：`infer_expr` 给不出 bool（含未覆盖情形），因此一律报 V05 并终止编译（不得未知当通过）。
// 域检查的第二重来源 = `infer_expr` 对未定义名的既有诊断（N06/N01，build 路径非豁免，因此阻断）。
// Is this function labelled `@[spec]`? Scans the label side table; the label
// name is a context name, not a keyword.
fn fn_has_spec_label(fi: int) -> int:
    if fi < 0:
        return 0
    row: mut = -1
    i: mut = 0
    loop:
        if i >= g_fn_label_count:
            break
        if decodeField(g_fn_labels, i * 16, signedLittleEndianField(8)) == fi:
            row = i
            break
        i = i + 1
    if row < 0:
        return 0
    lbls := decodeField(g_fn_labels, row * 16 + 8, signedLittleEndianField(8))
    lst := ast_a(lbls)
    n := v6_list_count(lst)
    j: mut = 0
    loop:
        if j >= n:
            return 0
        lbl := v6_list_at(lst, j)
        if streq(istr_get(ast_int_val(lbl)), "spec") != 0:
            return 1
        j = j + 1
    return 0

// `spec.name(...)` resolves only to an @[spec] function. The parser sees the
// namespace as an ordinary field selection, so the checker recognizes it here.
fn spec_ns_callee_fi(fn_node: int) -> int:
    if fn_node < 0 || ast_kind(fn_node) != EXPR_FIELD:
        return -1
    obj := ast_a(fn_node)
    if obj < 0 || ast_kind(obj) != EXPR_IDENT:
        return -1
    if streq(istr_get(ast_int_val(obj)), "spec") == 0:
        return -1
    fi := find_func(ast_int_val(fn_node))
    if fi >= 0 && fn_has_spec_label(fi) != 0:
        return fi
    return -1

// Validate proof-body tactics. Supported #induct/#cases bind an identifier that
// must resolve in the current function scope; #simp has no binding. Unsupported
// tactics are diagnosed as V12 and remain unproved (no proof search is run).
fn proof_mark_unsupported(fnode: int):
    if fnode < 0:
        return
    if g_tac_bad_cap == 0:
        g_tac_bad_cap = 16
        g_tac_bad_fnode = alloc(16 * 8)
    if g_tac_bad_count >= g_tac_bad_cap:
        nc := g_tac_bad_cap * 2
        nn := alloc(nc * 8)
        byteCopy(g_tac_bad_fnode, 0, nn, 0, g_tac_bad_cap * 8)
        g_tac_bad_fnode = nn
        g_tac_bad_cap = nc
    encodeField(g_tac_bad_fnode, g_tac_bad_count * 8, fnode, littleEndianField(8))
    g_tac_bad_count = g_tac_bad_count + 1

fn proof_fn_unsupported(fnode: int) -> int:
    i: mut = 0
    loop:
        if i >= g_tac_bad_count:
            return 0
        if decodeField(g_tac_bad_fnode, i * 8, signedLittleEndianField(8)) == fnode:
            return 1
        i = i + 1
    return 0

fn proof_check_func(fn_node: int, fi: int):
    if g_tac_count == 0:
        return
    is_spec := fn_has_spec_label(fi)
    i: mut = 0
    loop:
        if i >= g_tac_count:
            break
        if tac_fnode(i) == fn_node:
            nm := istr_get(tac_name(i))
            if is_spec == 0:
                check_error(EC_V_TACTIC_CTX, "proof tactic '#" + nm + "' is only valid in an @[spec] function", tac_line(i), tac_col(i))
            else if tac_kind(i) == 4:
                check_error(EC_V_TACTIC_UNSUP, "proof tactic '#" + nm + "' is not supported", tac_line(i), tac_col(i))
                proof_mark_unsupported(fn_node)
            else:
                a := tac_arg(i)
                if a >= 0:
                    if find_sym(a) < 0:
                        check_error(EC_N_UNDEFINED, "Undefined tactic variable '" + istr_get(a) + "'", tac_line(i), tac_col(i))
        i = i + 1

// `#cases(b)` execution (minimal): require an @[spec] function, exactly one
// #cases(b), exactly one #ensure(P), and b a bool parameter. Expand P into
// P[b=false] and P[b=true]; both must fold true before the tactic counts as
// complete. No proof search, no cross-branch merging.
fn proof_param_is_bool(fi: int, name_ni: int) -> int:
    pc := fi_param_count(fi)
    i: mut = 0
    loop:
        if i >= pc:
            break
        pn := fnval_param_node(fi, i)
        if pn >= 0 && ast_a(pn) == name_ni:
            if ast_type_val(pn) == TY_BOOL:
                return 1
            tn := ast_data(pn)
            if tn >= 0 && ast_kind(tn) == 0 && ast_type_val(tn) == TY_BOOL:
                return 1
            return 0
        i = i + 1
    return 0

// Enum parameter for #cases(enum): returns the enum index only when every
// variant is payload-free. -2 = enum found but some variant has payload;
// -1 = not an enum parameter.
fn proof_param_enum_ni(fi: int, name_ni: int) -> int:
    pc := fi_param_count(fi)
    i: mut = 0
    loop:
        if i >= pc:
            break
        pn := fnval_param_node(fi, i)
        if pn >= 0 && ast_a(pn) == name_ni:
            tn := ast_data(pn)
            if tn < 0 || ast_kind(tn) != EXPR_IDENT:
                return -1
            eni := find_enum(ast_int_val(tn))
            if eni < 0:
                return -1
            vi: mut = 0
            loop:
                if vi >= ei_variant_count(eni):
                    return eni
                if ei_variant_type_count(eni, vi) != 0:
                    return -2
                vi = vi + 1
        i = i + 1
    return -1

fn proof_cases_expand(fn_node: int, fi: int):
    if fn_has_spec_label(fi) == 0:
        return
    // Exactly one #cases tactic.
    cases_row: mut = -1
    ncases: mut = 0
    i: mut = 0
    loop:
        if i >= g_tac_count:
            break
        if tac_fnode(i) == fn_node && tac_kind(i) == 2:
            cases_row = i
            ncases = ncases + 1
        i = i + 1
    if ncases != 1:
        return
    arg := tac_arg(cases_row)
    if arg < 0:
        return
    is_bool := proof_param_is_bool(fi, arg)
    eni: mut = -1
    if is_bool == 0:
        eni = proof_param_enum_ni(fi, arg)
        if eni == -2:
            check_error(EC_V_TACTIC_UNSUP, "'#cases' enum parameter has payload variants", tac_line(cases_row), tac_col(cases_row))
            return
        if eni < 0:
            check_error(EC_V_TACTIC_UNSUP, "'#cases' argument must be a bool or payload-free enum parameter", tac_line(cases_row), tac_col(cases_row))
            return
    // Exactly one applicable #ensure row.
    ens: mut = -1
    nens: mut = 0
    i = 0
    loop:
        if i >= g_spec_count:
            break
        if spec_fnode(i) == fn_node && spec_kind(i) == 1 && spec_callsite(i) == 0 && spec_path(i) == 0 && spec_cases(i) == 0:
            ens = i
            nens = nens + 1
        i = i + 1
    if nens != 1 || ens < 0:
        return
    ex := spec_expr(ens)
    if ast_kind(ex) == EXPR_SPEC_MATCH:
        // Path expansion owns match-result VCs; leave #cases open.
        return
    line := spec_line(ens)
    col := spec_col(ens)
    fnode := spec_fnode(ens)
    names := alloc(8)
    encodeField(names, 0, arg, littleEndianField(8))
    if is_bool != 0:
        fargs := alloc(8)
        targs := alloc(8)
        litf := alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, line, col)
        litt := alloc_node(EXPR_BOOL, 0, 0, 0, 1, TY_BOOL, 0, line, col)
        encodeField(fargs, 0, litf, littleEndianField(8))
        encodeField(targs, 0, litt, littleEndianField(8))
        subf := spec_subst_args(ex, names, fargs, 1, -1)
        subt := spec_subst_args(ex, names, targs, 1, -1)
        spec_set_expr(ens, subf)
        spec_set_cases(ens, 1)
        spec_add(spec_fn(ens), 1, subt, line, col, 0, 0)
        ni := g_spec_count - 1
        spec_set_fnode(ni, fnode)
        spec_set_cases(ni, 1)
    else:
        nv := ei_variant_count(eni)
        if nv <= 0:
            return
        first: mut = 1
        vi2: mut = 0
        loop:
            if vi2 >= nv:
                break
            vni := ei_variant_name(eni, vi2)
            vnode := alloc_node(EXPR_ENUM_CONSTRUCTOR, vni, -1, 0, 0, 0, 0, line, col)
            vargs := alloc(8)
            encodeField(vargs, 0, vnode, littleEndianField(8))
            sub := spec_subst_args(ex, names, vargs, 1, -1)
            if first != 0:
                spec_set_expr(ens, sub)
                spec_set_cases(ens, 1)
                first = 0
            else:
                spec_add(spec_fn(ens), 1, sub, line, col, 0, 0)
                ni2 := g_spec_count - 1
                spec_set_fnode(ni2, fnode)
                spec_set_cases(ni2, 1)
            vi2 = vi2 + 1

// Finalize #cases groups after normal folding: only all-true becomes green.
// A false/unknown branch leaves the whole group open (never V01/red).
fn proof_cases_finalize():
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        if spec_cases(i) == 1 && spec_kind(i) == 1:
            fnode := spec_fnode(i)
            allok: mut = 1
            cnt: mut = 0
            j: mut = i
            loop:
                if j >= g_spec_count:
                    break
                if spec_cases(j) == 1 && spec_kind(j) == 1 && spec_fnode(j) == fnode:
                    cnt = cnt + 1
                    v := spec_fold_val(spec_expr(j))
                    if g_spec_fold_ok == 0 || v == 0:
                        allok = 0
                j = j + 1
            if cnt > 0 && allok != 0:
                j = i
                loop:
                    if j >= g_spec_count:
                        break
                    if spec_cases(j) == 1 && spec_kind(j) == 1 && spec_fnode(j) == fnode:
                        spec_set_status(j, SPEC_ST_GREEN)
                    j = j + 1
            j = i
            loop:
                if j >= g_spec_count:
                    break
                if spec_cases(j) == 1 && spec_kind(j) == 1 && spec_fnode(j) == fnode:
                    spec_set_cases(j, 2)
                j = j + 1
        i = i + 1

// `#simp` minimal closed simplification. It performs no rewriting: it only
// gates the existing closed-bool folding for a single #ensure(P) in a single
// @[spec] function. Closed true -> green (kernel certificate path); closed
// false or non-closed -> stays open (no V01), so "simp failed" is never faked.
fn proof_simp_expand(fn_node: int, fi: int):
    if fn_has_spec_label(fi) == 0:
        return
    nsimp: mut = 0
    i: mut = 0
    loop:
        if i >= g_tac_count:
            break
        if tac_fnode(i) == fn_node && tac_kind(i) == 3:
            nsimp = nsimp + 1
        i = i + 1
    if nsimp != 1:
        return
    ens: mut = -1
    nens: mut = 0
    i = 0
    loop:
        if i >= g_spec_count:
            break
        if spec_fnode(i) == fn_node && spec_kind(i) == 1 && spec_callsite(i) == 0 && spec_path(i) == 0 && spec_cases(i) == 0 && spec_simp(i) == 0:
            ens = i
            nens = nens + 1
        i = i + 1
    if nens != 1 || ens < 0:
        return
    if ast_kind(spec_expr(ens)) == EXPR_SPEC_MATCH:
        return
    spec_set_simp(ens, 1)

fn proof_simp_finalize():
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        if spec_simp(i) == 1 && spec_kind(i) == 1:
            v := spec_fold_val(spec_expr(i))
            if g_spec_fold_ok != 0 && v != 0:
                spec_set_status(i, SPEC_ST_GREEN)
            spec_set_simp(i, 2)
        i = i + 1

fn spec_check_func(fn_node: int, return_type: int):
    if g_spec_count == 0:
        return
    hit: mut = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        if spec_fnode(i) == fn_node:
            hit = 1
            break
        i = i + 1
    if hit == 0:
        return
    push_scope()
    // #ensure 的 result 绑定：与既有作用域名冲突时报错并终止编译，不任选一个，也不遮蔽。
    // result 只在确需绑定时调用 str_intern；无条件调用会让 STR 段凭空增加 10 字节。
    ri: mut = -1
    j: mut = 0
    loop:
        if j >= g_spec_count:
            break
        if spec_fnode(j) == fn_node && spec_kind(j) == 1:
            ri = j
            break
        j = j + 1
    if ri >= 0:
        res_ni := str_intern("result")
        if find_sym(res_ni) >= 0:
            spec_set_status(ri, SPEC_ST_RED)
            check_error(EC_V_RESULT_SHADOW, "'result' is already bound in this scope (#ensure binding would shadow it)", spec_line(ri), spec_col(ri))
        else:
            def_sym(res_ni, SYM_LOCAL, ty_code_to_ti(return_type), -1)
    // 逐条检查：1. 表达式不得包含调用，按 C1 子集处理；纯度时序问题尚未解决，当前只绕开。
    // 2. 表达式必须恰为 bool。
    saved_result_active := g_spec_result_active
    k: mut = 0
    loop:
        if k >= g_spec_count:
            break
        if spec_fnode(k) == fn_node:
            // Call-site obligations are already type-correct by construction
            // (callee #check was checked against parameter types and the call
            // arguments were checked at the call). Their argument expressions
            // may contain calls, which the C1 annotation ban must not reject.
            if spec_callsite(k) != 0:
                k = k + 1
                next
            g_spec_result_active = 0
            if spec_kind(k) == 1:
                g_spec_result_active = 1
            if spec_path(k) == 0 && spec_kind(k) != 1 && spec_has_old(spec_expr(k)) != 0:
                spec_set_status(k, SPEC_ST_RED)
                check_error(EC_V_OLD_CONTEXT, "'old(expr)' is only valid in '#ensure'", spec_line(k), spec_col(k))
            else if spec_path(k) == 0 && spec_has_call(spec_expr(k)) != 0 && fn_has_spec_label(g_checker_current_fi) == 0:
                spec_set_status(k, SPEC_ST_RED)
                check_error(EC_V_CALL_BANNED, "annotation expression must not contain calls (C1 subset)", spec_line(k), spec_col(k))
            else:
                // for-loop invariant/variant may name the loop binding, which
                // is out of scope at function end. Bind it as dyn in a temporary
                // scope so the VC is checked in the loop-local context instead
                // of reporting N01. (Precise element type is later work.)
                lv := spec_loop_var(k)
                t: mut = -1
                if lv >= 0:
                    push_scope()
                    def_sym(lv, SYM_LOCAL, TI_DYN, -1)
                    t = infer_expr(spec_expr(k))
                    pop_scope()
                else:
                    t = infer_expr(spec_expr(k))
                kk := spec_kind(k)
                if kk >= SPEC_KIND_VARIANT_WELLFOUNDED:
                    // #variant is the decreasing measure (§13.2), so it is an int
                    // expression. The ordering/termination proof itself is later
                    // M3 work; this check only rejects the wrong sort.
                    if t != TI_INT:
                        spec_set_status(k, SPEC_ST_RED)
                        check_error(EC_V_VARIANT_INT, "#variant expression must be int", spec_line(k), spec_col(k))
                else:
                    if t != TI_BOOL:
                        spec_set_status(k, SPEC_ST_RED)
                        msg: mut = "annotation expression must be bool"
                        if kk >= SPEC_KIND_INVARIANT_INIT && kk <= SPEC_KIND_INVARIANT_EXIT:
                            msg = "#invariant expression must be bool"
                        check_error(EC_V_NOT_BOOL, msg, spec_line(k), spec_col(k))
        k = k + 1
    g_spec_result_active = saved_result_active
    pop_scope()

// 标注表达式的调用扫描（C1 子集：禁调用）。只走 C1 允许的节点形（字面量/标识符/一元/二元），
// 遇到调用即返回 1；未知节点形 = 不判定（返回 0，由 bool 型那一关兜住）。
fn spec_has_call(e: int) -> int:
    if e < 0:
        return 0
    k: mut = ast_kind(e)
    if k == EXPR_CALL:
        return 1
    if k == EXPR_BINARY:
        if spec_has_call(ast_a(e)) != 0:
            return 1
        return spec_has_call(ast_b(e))
    if k == EXPR_QUANT:
        return spec_has_call(ast_c(e))
    if k == EXPR_SPEC_MATCH:
        if spec_has_call(ast_a(e)) != 0:
            return 1
        return spec_has_call(ast_b(e))
    if k == EXPR_UNARY:
        return spec_has_call(ast_a(e))
    return 0

// `old(expr)` context scan. The node is only legal in #ensure; the checker
// rejects it in #check/#invariant/#variant with V08 instead of silently
// treating the inner expression as a current-state value.
fn spec_has_old(e: int) -> int:
    if e < 0:
        return 0
    k: mut = ast_kind(e)
    if k == EXPR_OLD:
        return 1
    if k == EXPR_BINARY:
        if spec_has_old(ast_a(e)) != 0:
            return 1
        return spec_has_old(ast_b(e))
    if k == EXPR_QUANT:
        return spec_has_old(ast_c(e))
    if k == EXPR_SPEC_MATCH:
        if spec_has_old(ast_a(e)) != 0:
            return 1
        return spec_has_old(ast_b(e))
    if k == EXPR_UNARY:
        return spec_has_old(ast_a(e))
    return 0

// ─── M3 call-site preconditions ──────────────────────────────────────────
// A direct call to a function with #check rows creates a check obligation at
// the call site: substitute callee parameter identifiers with the actual
// argument expressions, record it as kind=0 (CSR1 OBLG check) owned by the
// caller, and keep source/graph/assumes. Nested calls are not substituted into
// the obligation text (argument expressions stay as written).
fn callsite_note_node(node: int) -> int:
    i: mut = 0
    loop:
        if i >= g_callsite_seen_count:
            break
        if decodeField(g_callsite_seen, i * 8, signedLittleEndianField(8)) == node:
            return 1
        i = i + 1
    if g_callsite_seen_cap == 0:
        g_callsite_seen_cap = 128
        g_callsite_seen = alloc(128 * 8)
    if g_callsite_seen_count >= g_callsite_seen_cap:
        nc := g_callsite_seen_cap * 2
        nn := alloc(nc * 8)
        byteCopy(g_callsite_seen, 0, nn, 0, g_callsite_seen_cap * 8)
        g_callsite_seen = nn
        g_callsite_seen_cap = nc
    encodeField(g_callsite_seen, g_callsite_seen_count * 8, node, littleEndianField(8))
    g_callsite_seen_count = g_callsite_seen_count + 1
    return 0

// Substitute callee parameter names with caller argument nodes. `shadow` is the
// innermost quantifier binder that must not be replaced (it shadows a parameter).
fn spec_subst_args(e: int, names: string, args: string, n: int, shadow: int) -> int:
    if e < 0:
        return e
    k := ast_kind(e)
    if k == EXPR_IDENT:
        name := ast_int_val(e)
        if name != shadow:
            i: mut = 0
            loop:
                if i >= n:
                    break
                if decodeField(names, i * 8, signedLittleEndianField(8)) == name && decodeField(args, i * 8, signedLittleEndianField(8)) >= 0:
                    return decodeField(args, i * 8, signedLittleEndianField(8))
                i = i + 1
        return e
    if k == EXPR_BINARY:
        na := spec_subst_args(ast_a(e), names, args, n, shadow)
        nb := spec_subst_args(ast_b(e), names, args, n, shadow)
        return alloc_node(EXPR_BINARY, na, nb, ast_c(e), 0, 0, 0, ast_lo(e), ast_hi(e))
    if k == EXPR_UNARY:
        na2 := spec_subst_args(ast_a(e), names, args, n, shadow)
        return alloc_node(EXPR_UNARY, na2, 0, ast_c(e), ast_int_val(e), 0, 0, ast_lo(e), ast_hi(e))
    if k == EXPR_QUANT:
        bound := ast_a(e)
        nb2 := spec_subst_args(ast_c(e), names, args, n, bound)
        return alloc_node(EXPR_QUANT, bound, ast_b(e), nb2, ast_int_val(e), 0, 0, ast_lo(e), ast_hi(e))
    return e

// Create one kind=0 obligation per callee #check row at this direct call site.
fn callsite_specs_add(callee_fi: int, call_node: int, first_arg: int, arg_count: int):
    if g_callsite_enabled == 0:
        return
    if callee_fi < 0 || call_node < 0:
        return
    cfi := g_checker_current_fi
    if cfi < 0 || cfi >= g_func_count:
        return
    caller_fnode := fi_ast_node(cfi)
    callee_fnode := fi_ast_node(callee_fi)
    if caller_fnode < 0 || callee_fnode < 0:
        return
    pc := fi_param_count(callee_fi)
    cap: mut = pc
    if cap < 1:
        cap = 1
    names := alloc(cap * 8)
    args := alloc(cap * 8)
    i: mut = 0
    loop:
        if i >= cap:
            break
        encodeField(names, i * 8, -1, littleEndianField(8))
        encodeField(args, i * 8, -1, littleEndianField(8))
        i = i + 1
    ai: mut = 0
    an: mut = first_arg
    loop:
        if an < 0 || ai >= pc || ai >= arg_count:
            break
        encodeField(args, ai * 8, ast_a(an), littleEndianField(8))
        ai = ai + 1
        an = ast_b(an)
    i = 0
    loop:
        if i >= pc:
            break
        pn := fnval_param_node(callee_fi, i)
        if pn >= 0:
            encodeField(names, i * 8, ast_a(pn), littleEndianField(8))
        i = i + 1
    total := g_spec_count
    j: mut = 0
    loop:
        if j >= total:
            break
        if spec_fnode(j) == callee_fnode && spec_kind(j) == 0 && spec_callsite(j) == 0:
            sub := spec_subst_args(spec_expr(j), names, args, pc, -1)
            spec_add(fi_name(cfi), 0, sub, ast_line(call_node), ast_col(call_node), 0, 0)
            ni := g_spec_count - 1
            spec_set_fnode(ni, caller_fnode)
            spec_set_callsite(ni, 1)
        j = j + 1

// ─── M3 per-return-path postconditions ────────────────────────────────────
fn spec_cond_and(a: int, b: int) -> int:
    if a < 0:
        return b
    if b < 0:
        return a
    return alloc_node(EXPR_BINARY, a, b, OP_AND, 0, 0, 0, ast_line(a), ast_col(a))

fn spec_cond_not(a: int) -> int:
    if a < 0:
        return -1
    return alloc_node(EXPR_UNARY, a, 0, UOP_NOT, 0, 0, 0, ast_line(a), ast_col(a))

fn check_path_push(n: int, cond: int, loopvar: int):
    if g_check_return_path_cap == 0:
        g_check_return_path_cap = 16
        g_check_return_paths = alloc(16 * 8)
        g_check_return_conds = alloc(16 * 8)
        g_check_return_loopvars = alloc(16 * 8)
    if g_check_return_path_count >= g_check_return_path_cap:
        nc := g_check_return_path_cap * 2
        nn := alloc(nc * 8)
        byteCopy(g_check_return_paths, 0, nn, 0, g_check_return_path_cap * 8)
        g_check_return_paths = nn
        cn := alloc(nc * 8)
        byteCopy(g_check_return_conds, 0, cn, 0, g_check_return_path_cap * 8)
        g_check_return_conds = cn
        ln := alloc(nc * 8)
        byteCopy(g_check_return_loopvars, 0, ln, 0, g_check_return_path_cap * 8)
        g_check_return_loopvars = ln
        g_check_return_path_cap = nc
    encodeField(g_check_return_paths, g_check_return_path_count * 8, n, littleEndianField(8))
    encodeField(g_check_return_conds, g_check_return_path_count * 8, cond, littleEndianField(8))
    encodeField(g_check_return_loopvars, g_check_return_path_count * 8, loopvar, littleEndianField(8))
    g_check_return_path_count = g_check_return_path_count + 1

// Precise predicate for a literal match pattern: `scrutinee == literal`.
// Binding/wildcard/enum/tuple/range patterns return -1 (no predicate); the path
// stays open rather than inventing a condition.
fn spec_pattern_pred(sc: int, pat: int) -> int:
    if sc < 0 || pat < 0:
        return -1
    k := ast_kind(pat)
    if k == EXPR_INT || k == EXPR_BOOL || k == EXPR_CHAR || k == EXPR_STRING:
        return alloc_node(EXPR_BINARY, sc, pat, OP_EQ, 0, 0, 0, ast_line(pat), ast_col(pat))
    return -1

// Collect explicit return statements in source order. `cond` is the exact
// branch predicate accumulated so far; `loopvar` is the innermost for binding
// (used for the for-range bound predicate and loop-local VC context). Nested
// lambdas/functions are not traversed.
fn collect_return_paths(n: int, cond: int, loopvar: int):
    if n < 0:
        return
    k := ast_kind(n)
    if k == EXPR_RETURN || k == V6_RETURN_EXPR:
        check_path_push(n, cond, loopvar)
        return
    if k == EXPR_BLOCK:
        start := ast_a(n)
        cnt := ast_b(n)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            collect_return_paths(decodeField(g_block_stmts, (start + i) * 8, signedLittleEndianField(8)), cond, loopvar)
            i = i + 1
        return
    if k == EXPR_IF || k == V6_IF_EXPR:
        cond_t := ast_a(n)
        collect_return_paths(ast_b(n), spec_cond_and(cond, cond_t), loopvar)
        collect_return_paths(ast_c(n), spec_cond_and(cond, spec_cond_not(cond_t)), loopvar)
        return
    if k == EXPR_LOOP || k == EXPR_UNSAFE:
        collect_return_paths(ast_a(n), cond, loopvar)
        return
    if k == EXPR_WHILE:
        collect_return_paths(ast_b(n), spec_cond_and(cond, ast_a(n)), loopvar)
        return
    if k == EXPR_FOR:
        vn := ast_a(n)
        iter := ast_b(n)
        fcond: mut = cond
        if iter >= 0 && ast_kind(iter) == EXPR_RANGE:
            start := ast_a(iter)
            end := ast_b(iter)
            xexpr := alloc_node(EXPR_IDENT, 0, 0, 0, vn, 0, 0, ast_line(iter), ast_col(iter))
            lower := alloc_node(EXPR_BINARY, start, xexpr, OP_LE, 0, 0, 0, ast_line(iter), ast_col(iter))
            upper := alloc_node(EXPR_BINARY, xexpr, end, OP_LT, 0, 0, 0, ast_line(iter), ast_col(iter))
            fcond = spec_cond_and(cond, spec_cond_and(lower, upper))
        collect_return_paths(ast_c(n), fcond, vn)
        return
    if k == EXPR_MATCH:
        sc := ast_a(n)
        arm: mut = ast_b(n)
        loop:
            if arm < 0:
                break
            pat := ast_a(arm)
            pred := spec_pattern_pred(sc, pat)
            ac: mut = spec_cond_and(cond, pred)
            grd := ast_int_val(arm)
            // Guards on binding patterns can reference pattern-bound names; only
            // combine a guard when the pattern itself has a precise predicate.
            if grd >= 0 && pred >= 0:
                ac = spec_cond_and(ac, grd)
            collect_return_paths(ast_b(arm), ac, loopvar)
            arm = ast_c(arm)
        return
    if k == V6_CATCH_STMT:
        collect_return_paths(ast_a(n), cond, loopvar)
        arm2: mut = ast_b(n)
        loop:
            if arm2 < 0:
                break
            collect_return_paths(ast_b(arm2), cond, loopvar)
            arm2 = ast_c(arm2)
        return
    if k == EXPR_STMT:
        collect_return_paths(ast_a(n), cond, loopvar)

// A propagated callee error payload is only usable in the caller when it does
// not reference callee locals. Type names (E), literals, closed enum
// constructions and closed calls are accepted; a bare callee parameter is not.
fn spec_expr_closed(e: int) -> int:
    if e < 0:
        return 0
    k := ast_kind(e)
    if k == EXPR_INT || k == EXPR_BOOL || k == EXPR_STRING || k == EXPR_CHAR || k == EXPR_NONE:
        return 1
    if k == EXPR_IDENT:
        si := find_gsym_kind(ast_int_val(e), SYM_TYPE)
        if si >= 0 && sym_kind(si) == SYM_TYPE:
            return 1
        return 0
    if k == EXPR_FIELD:
        return spec_expr_closed(ast_a(e))
    if k == EXPR_UNARY:
        return spec_expr_closed(ast_a(e))
    if k == EXPR_BINARY:
        if spec_expr_closed(ast_a(e)) == 0:
            return 0
        return spec_expr_closed(ast_b(e))
    if k == EXPR_CALL:
        if spec_expr_closed(ast_a(e)) == 0:
            return 0
        arg: mut = ast_b(e)
        loop:
            if arg < 0:
                return 1
            if spec_expr_closed(ast_a(arg)) == 0:
                return 0
            arg = ast_b(arg)
        return 1
    if k == EXPR_ENUM_CONSTRUCTOR:
        arg2: mut = ast_b(e)
        loop:
            if arg2 < 0:
                return 1
            if spec_expr_closed(ast_a(arg2)) == 0:
                return 0
            arg2 = ast_b(arg2)
        return 1
    return 0

fn spec_err_push(e: int):
    if g_callee_err_cap == 0:
        g_callee_err_cap = 8
        g_callee_err_payloads = alloc(8 * 8)
    if g_callee_err_count >= g_callee_err_cap:
        nc := g_callee_err_cap * 2
        nn := alloc(nc * 8)
        byteCopy(g_callee_err_payloads, 0, nn, 0, g_callee_err_cap * 8)
        g_callee_err_payloads = nn
        g_callee_err_cap = nc
    encodeField(g_callee_err_payloads, g_callee_err_count * 8, e, littleEndianField(8))
    g_callee_err_count = g_callee_err_count + 1

fn direct_callee_fi(call_node: int) -> int:
    fn_node := ast_a(call_node)
    if fn_node >= 0 && ast_kind(fn_node) == EXPR_IDENT:
        return find_func(ast_int_val(fn_node))
    return -1

// Walk a callee body for errors that leave it: `return Err payload` and errors
// propagated by `return g()`. Depth-limited; recursion cycles stop at the limit.
fn collect_callee_errs(fi: int, depth: int):
    if fi < 0 || depth > 6:
        return
    fnode := fi_ast_node(fi)
    if fnode < 0:
        return
    collect_callee_errs_node(ast_data(fnode), depth)

fn collect_callee_errs_node(n: int, depth: int):
    if n < 0 || depth > 6:
        return
    k := ast_kind(n)
    if k == EXPR_RETURN || k == V6_RETURN_EXPR:
        rv := ast_a(n)
        if rv >= 0 && ast_kind(rv) == EXPR_ENUM_CONSTRUCTOR:
            if streq(istr_get(ast_a(rv)), "Err") != 0:
                arg := ast_b(rv)
                payload := ast_a(arg)
                if spec_expr_closed(payload) != 0:
                    spec_err_push(payload)
            return
        if rv >= 0 && ast_kind(rv) == EXPR_CALL:
            gfi := direct_callee_fi(rv)
            if gfi >= 0:
                collect_callee_errs(gfi, depth + 1)
        return
    if k == EXPR_BLOCK:
        start := ast_a(n)
        cnt := ast_b(n)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            collect_callee_errs_node(decodeField(g_block_stmts, (start + i) * 8, signedLittleEndianField(8)), depth)
            i = i + 1
        return
    if k == EXPR_IF || k == V6_IF_EXPR:
        collect_callee_errs_node(ast_b(n), depth)
        collect_callee_errs_node(ast_c(n), depth)
        return
    if k == EXPR_LOOP || k == EXPR_UNSAFE:
        collect_callee_errs_node(ast_a(n), depth)
        return
    if k == EXPR_WHILE:
        collect_callee_errs_node(ast_b(n), depth)
        return
    if k == EXPR_FOR:
        collect_callee_errs_node(ast_c(n), depth)
        return
    if k == EXPR_MATCH:
        arm: mut = ast_b(n)
        loop:
            if arm < 0:
                break
            collect_callee_errs_node(ast_b(arm), depth)
            arm = ast_c(arm)
        return
    if k == EXPR_STMT:
        collect_callee_errs_node(ast_a(n), depth)

// Path-termination analysis for implicit fall-through. Unlike
// stmt_cannot_fall_through (which deliberately ignores `return` for TF01), this
// returns 1 when every path leaves via return/Err/loop divergence.
fn spec_path_no_fallthrough(n: int) -> int:
    if n < 0:
        return 0
    k := ast_kind(n)
    if k == EXPR_RETURN || k == V6_RETURN_EXPR:
        return 1
    if k == EXPR_STMT || k == EXPR_UNSAFE:
        return spec_path_no_fallthrough(ast_a(n))
    if k == EXPR_BLOCK:
        start := ast_a(n)
        cnt := ast_b(n)
        i: mut = 0
        loop:
            if i >= cnt:
                return 0
            if spec_path_no_fallthrough(decodeField(g_block_stmts, (start + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    if k == EXPR_IF || k == V6_IF_EXPR:
        if ast_c(n) < 0:
            return 0
        if spec_path_no_fallthrough(ast_b(n)) == 0:
            return 0
        return spec_path_no_fallthrough(ast_c(n))
    if k == EXPR_MATCH:
        arm: mut = ast_b(n)
        any: mut = 0
        loop:
            if arm < 0:
                break
            any = 1
            if spec_path_no_fallthrough(ast_b(arm)) == 0:
                return 0
            arm = ast_c(arm)
        return any
    if k == EXPR_LOOP:
        return stmt_cannot_fall_through(n)
    return 0

// Synthetic normal-completion path for a function that can fall through its
// body without an explicit return. The completion value is unit (statement
// position); non-unit fall-through is already rejected by the return checker.
fn spec_implicit_path(fn_node: int) -> int:
    body := ast_data(fn_node)
    if body < 0 || ast_kind(body) != EXPR_BLOCK:
        return -1
    if spec_path_no_fallthrough(body) != 0:
        return -1
    last: mut = -1
    cnt := ast_b(body)
    if cnt > 0:
        last = decodeField(g_block_stmts, (ast_a(body) + cnt - 1) * 8, signedLittleEndianField(8))
        if ast_kind(last) == EXPR_RETURN || ast_kind(last) == V6_RETURN_EXPR:
            return -1
        if ast_kind(last) == EXPR_STMT && ast_a(last) >= 0:
            last = ast_a(last)
    uline: mut = ast_hi(body)
    ucol: mut = 1
    if last >= 0:
        uline = ast_line(last)
        ucol = ast_col(last)
    uval := alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, uline, ucol)
    return alloc_node(EXPR_RETURN, uval, 0, 0, 0, 0, 0, uline, ucol)

// Emit one path VC into `j` (first path rewrites the original ensure row) or as
// a new appended row. Caller updates `first` after each call.
fn spec_emit_path(j: int, fn_node: int, arm: int, bind: int, payload: int, rn: int, cond: int, loopvar: int, first: int):
    pv: mut = payload
    if pv < 0:
        pv = alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, ast_line(rn), ast_col(rn))
    names := alloc(8)
    args := alloc(8)
    encodeField(names, 0, bind, littleEndianField(8))
    encodeField(args, 0, pv, littleEndianField(8))
    sub: mut = spec_subst_args(arm, names, args, 1, -1)
    // Path condition is recorded as an implication in the VC proposition:
    //   pathcond ==> postcondition-arm
    // For exact if/while branches this is the branch predicate; where no exact
    // predicate exists (match patterns, for iteration) cond stays -1 and the VC
    // remains open.
    if cond >= 0:
        sub = alloc_node(EXPR_BINARY, cond, sub, OP_IMPLIES, 0, 0, 0, ast_line(sub), ast_col(sub))
    if first != 0:
        spec_set_expr(j, sub)
        spec_set_line(j, ast_line(rn))
        spec_set_col(j, ast_col(rn))
        spec_set_path(j, 1)
        spec_set_loop_var(j, loopvar)
    else:
        spec_add(spec_fn(j), 1, sub, ast_line(rn), ast_col(rn), 0, 0)
        ni := g_spec_count - 1
        spec_set_fnode(ni, fn_node)
        spec_set_path(ni, 1)
        spec_set_loop_var(ni, loopvar)

// Expand each `#ensure(match result: ...)` row into one VC per explicit return
// path. The matching arm is selected by completion state (Ok for a normal
// return, Err for `return Err ...`) and the arm's binding is substituted with
// the returned value. The original row becomes the first path (source moves to
// the return site); further paths are appended. Functions with no explicit
// return keep the original combined VC.
fn spec_paths_expand(fn_node: int):
    g_check_return_path_count = 0
    collect_return_paths(ast_data(fn_node), -1, -1)
    ip := spec_implicit_path(fn_node)
    if ip >= 0:
        check_path_push(ip, -1, -1)
    if g_check_return_path_count == 0:
        return
    total := g_spec_count
    j: mut = 0
    loop:
        if j >= total:
            break
        if spec_fnode(j) == fn_node && spec_kind(j) == 1 && spec_callsite(j) == 0 && spec_path(j) == 0:
            ex := spec_expr(j)
            if ast_kind(ex) == EXPR_SPEC_MATCH:
                ok_expr := ast_a(ex)
                err_expr := ast_b(ex)
                ok_bind := ast_c(ex)
                err_bind := ast_int_val(ex)
                first: mut = 1
                p: mut = 0
                loop:
                    if p >= g_check_return_path_count:
                        break
                    rn := decodeField(g_check_return_paths, p * 8, signedLittleEndianField(8))
                    cond := decodeField(g_check_return_conds, p * 8, signedLittleEndianField(8))
                    lv := decodeField(g_check_return_loopvars, p * 8, signedLittleEndianField(8))
                    rv := ast_a(rn)
                    is_err: mut = 0
                    payload: mut = rv
                    if rv >= 0 && ast_kind(rv) == EXPR_ENUM_CONSTRUCTOR:
                        if streq(istr_get(ast_a(rv)), "Err") != 0:
                            is_err = 1
                            arg := ast_b(rv)
                            payload = ast_a(arg)
                    if is_err != 0:
                        spec_emit_path(j, fn_node, err_expr, err_bind, payload, rn, cond, lv, first)
                        first = 0
                    else:
                        spec_emit_path(j, fn_node, ok_expr, ok_bind, rv, rn, cond, lv, first)
                        first = 0
                        // `return f()` also propagates f's errors. Expand one
                        // Err path per closed error payload found in f.
                        if rv >= 0 && ast_kind(rv) == EXPR_CALL:
                            cfi := direct_callee_fi(rv)
                            if cfi >= 0:
                                g_callee_err_count = 0
                                collect_callee_errs(cfi, 0)
                                q: mut = 0
                                loop:
                                    if q >= g_callee_err_count:
                                        break
                                    ep := decodeField(g_callee_err_payloads, q * 8, signedLittleEndianField(8))
                                    spec_emit_path(j, fn_node, err_expr, err_bind, ep, rn, cond, lv, first)
                                    first = 0
                                    q = q + 1
                    p = p + 1
        j = j + 1

fn check_impl_for():
    pi: mut = 0
    loop:
        if pi >= g_impl_for_count:
            break
        iface_ni := decodeField(g_impl_for, pi * 16, signedLittleEndianField(8))
        type_ni := decodeField(g_impl_for, pi * 16 + 8, signedLittleEndianField(8))
        // Find interface by name
        ii := find_iface(iface_ni)
        if ii < 0:
            iface_name := istr_get(iface_ni)
            check_error(EC_N_UNDEFINED, "Undefined interface '" + iface_name + "'", 0, 0)
            pi = pi + 1
            next
        method_count := decodeField(g_ifaces, ii * ESZ_IFACEINFO + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
        mi: mut = 0
        loop:
            if mi >= method_count:
                break
            mbase := ii * ESZ_IFACEINFO + OFF_IF_METHODS + mi * ESZ_IFMETHOD
            method_ni := decodeField(g_ifaces, mbase + OFF_IFM_NAME, signedLittleEndianField(8))
            method_pc := decodeField(g_ifaces, mbase + OFF_IFM_PARAM_COUNT, signedLittleEndianField(8))
            method_name := istr_get(method_ni)
            iface_name2 := istr_get(iface_ni)

            // 方法解析 = 表查询
            // （`g_methods` 三元组 -> 函数名 ni -> 函数行），不再拼 "Type.method" 串。
            func_ni: mut = iface_find_method(type_ni, method_ni)
            fi: mut = -1
            if func_ni >= 0:
                fi = find_func(func_ni)
            if fi < 0:
                check_error(EC_TF_METHOD_NOT_FOUND, "Impl missing method '" + method_name + "' for interface '" + iface_name2 + "'", 0, 0)
                mi = mi + 1
                next
            // 接收者模式属于调用约定维度。两侧都是码 0 时不可比，因此显式比较 self mode。
            if sh_iface_self_mode(ii, mi) != sh_func_self_mode(fi):
                check_error(EC_TF_METHOD_ARG_TYP, "Param 1 type mismatch for method '" + method_name + "' in interface '" + iface_name2 + "'", 0, 0)
            // 参数计数
            actual_pc := fi_param_count(fi)
            if actual_pc != method_pc:
                check_error(EC_TF_METHOD_ARG_CNT, "Param count mismatch for method '" + method_name + "': expected " + intStr(method_pc) + " got " + intStr(actual_pc), 0, 0)
            // 逐参类型（签名项比较：N 不入项 / 泛型应用展开 / 命名行按名， 取代旧裸码相等）
            pti: mut = 0
            loop:
                if pti >= method_pc || pti >= MAX_IFACE_METHOD_PARAMS:
                    break
                apt := sh_func_sig_param_term(fi, pti)
                ept := sh_iface_sig_param_term(ii, mi, pti)
                if apt >= 0 && ept >= 0:
                    // 判定 = 引擎的不变槽结构比较原语（0/1 全域；理由见 type_engine.cr 的
                    // iface_user_satisfies_ii 注，ty_sub 会把确定不同上抛为 -1 = 未覆盖情形）
                    if tt_list_same(apt, ept) != 1:
                        pnum_str := intStr(pti + 1)
                        check_error(EC_TF_METHOD_ARG_TYP, "Param " + pnum_str + " type mismatch for method '" + method_name + "' in interface '" + iface_name2 + "'", 0, 0)
                pti = pti + 1
            // 返回类型（签名项比较；同上）
            art := sh_func_sig_ret_term(fi)
            ert := sh_iface_sig_ret_term(ii, mi)
            if art >= 0 && ert >= 0:
                if tt_list_same(art, ert) != 1:
                    check_error(EC_TF_RETURN, "Return type mismatch for method '" + method_name + "' in interface '" + iface_name2 + "'", 0, 0)
            mi = mi + 1
        pi = pi + 1

fn check_global_let(node: int):
    saved_lib := g_cur_lib
    g_cur_lib = lib_of_node(node)
    val_node := ast_c(node)  // EXPR_LET: c = value
    type_node := ast_b(node) // EXPR_LET: b = 注解类型节点（-1 = 无）
    val_ti: mut = TI_UNIT
    if val_node >= 0:
        val_ti = infer_expr(val_node)
    // 全局初始化器的值/注解兼容检查，与局部站点共用本函数。全局符号类型在注册趟
    // check_global_lets 就取注解行，不检查同样会产生错误产物。
    ti: mut = val_ti
    if type_node >= 0:
        ti = res_type_node(type_node)
    ti = adjust_ptr_annotation(type_node, ti, val_ti)
    check_let_annot_compat(node, val_node, val_ti, ti)
    if type_node >= 0 && get_type_kind(ti) == TYP_PTR:
        // Global symbols were registered from the annotation row before the
        // initializer was inferred; carry the address-space/mutability row back
        // so later uses and the IR generator agree.
        gsi := find_gsym_kind(ast_a(node), SYM_GLOBAL)
        if gsi >= 0:
            sym_set_type(gsi, ti)
    g_cur_lib = saved_lib

// --- Dynamic type set tracking ---

fn grow_dyn_type_sets(needed: int):
    if needed < g_dyn_type_set_cap:
        return
    nc: mut = g_dyn_type_set_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_dyn_type_sets, 0, nb, 0, g_dyn_type_set_cap * 8)
    g_dyn_type_sets = nb
    g_dyn_type_set_cap = nc

fn dyn_set_type(var_idx: int, ti: int):
    grow_dyn_type_sets(var_idx + 1)
    old_bits := decodeField(g_dyn_type_sets, var_idx * 8, signedLittleEndianField(8))
    bit: mut = 1
    if ti >= 0 && ti < 64:
        bit = 1
        shl: mut = ti
        loop:
            if shl <= 0:
                break
            bit = bit * 2
            shl = shl - 1
    encodeField(g_dyn_type_sets, var_idx * 8, old_bits + bit, littleEndianField(8))
    if var_idx >= g_dyn_type_set_count:
        g_dyn_type_set_count = var_idx + 1

fn dyn_has_type(var_idx: int, ti: int) -> int:
    if var_idx < 0 || var_idx >= g_dyn_type_set_count:
        return 0
    set := decodeField(g_dyn_type_sets, var_idx * 8, signedLittleEndianField(8))
    bit: mut = 1
    if ti >= 0 && ti < 64:
        bit = 1
        shl: mut = ti
        loop:
            if shl <= 0:
                break
            bit = bit * 2
            shl = shl - 1
    if (set / bit) % 2 != 0:
        return 1
    return 0

fn union_bitmaps(a: int, b: int) -> int:
    r: mut = 0
    pos: mut = 0
    loop:
        if pos >= 64:
            break
        bit: mut = 1
        shl: mut = pos
        loop:
            if shl <= 0:
                break
            bit = bit * 2
            shl = shl - 1
        if (a / bit) % 2 != 0 || (b / bit) % 2 != 0:
            r = r + bit
        pos = pos + 1
    return r

fn validate_dyn_method(si: int, method_ni: int, line: int, col: int):
    if si < 0 || si >= g_dyn_type_set_count:
        return
    set := decodeField(g_dyn_type_sets, si * 8, signedLittleEndianField(8))
    if set == 0:
        return
    ti: mut = 0
    loop:
        if ti >= g_type_count:
            break
        if ti >= 64:
            break
        bit: mut = 1
        shl: mut = ti
        loop:
            if shl <= 0:
                break
            bit = bit * 2
            shl = shl - 1
        if (set / bit) % 2 != 0:
            type_ni := get_type_name(ti)
            if type_ni >= 0:
                if !type_has_method(type_ni, method_ni):
                    tname := istr_get(type_ni)
                    mname := istr_get(method_ni)
                    check_error(EC_N_METHOD, "dyn: method '" + mname + "' not found on type '" + tname + "'", line, col)
        ti = ti + 1

// --- Type inference ---

// 推实参：EXPR_CALL 的所有已解析
// 所有 return 路径在返回前必须调用本函数，否则实参表达式完全不被类型检查。后果有两重：
//   1. 方法或模块限定的调用，ast_data 只能由 infer_expr 的对应分支回填。未回填时 ir_gen
//      会读出错误函数名，后端查不到并崩溃。
//   2. 实参里的未定义函数、变量和常量越界会通过且不报错。
// 调用点共 4 处；函数尾的 func_ni < 0 路径也调用本函数。泛型直调由 infer_gen_call 内部
// 推断实参，不在这里重复。
// M2 function-value use-set: bit 1 direct call · 2 passed as value ·
// 4 returned · 8 other value use. NONESC is claimed only when the sole use is a
// direct call, and the environment stays in the function arena.
fn fnuse_mark(si: int, flag: int):
    if si < 0 || g_checker_current_fi < 0:
        return
    name_ni := sym_name(si)
    i: mut = 0
    loop:
        if i >= g_fnuse_count:
            encodeField(g_fnuse_names, g_fnuse_count * 8, name_ni, littleEndianField(8))
            encodeField(g_fnuse_flags, g_fnuse_count * 8, flag, littleEndianField(8))
            g_fnuse_count = g_fnuse_count + 1
            return
        if decodeField(g_fnuse_names, i * 8, signedLittleEndianField(8)) == name_ni:
            encodeField(g_fnuse_flags, i * 8, decodeField(g_fnuse_flags, i * 8, signedLittleEndianField(8)) + flag, littleEndianField(8))
            return
        i = i + 1

fn fnuse_dump():
    if streq(getEnv("CORE_M2_ESCAPE"), "1") != 0:
        i: mut = 0
        loop:
            if i >= g_fnuse_count:
                break
            f := decodeField(g_fnuse_flags, i * 8, signedLittleEndianField(8))
            status: mut = "UNKNOWN"
            if f == 1:
                status = "NONESC"
            println("[escape] value=" + istr_get(decodeField(g_fnuse_names, i * 8, signedLittleEndianField(8))) + " env=ARENA status=" + status)
            i = i + 1

fn fnval_cand_add(name_ni: int, target_ni: int):
    if g_fnval_cand_count >= 1024:
        return
    encodeField(g_fnval_cand_names, g_fnval_cand_count * 8, name_ni, littleEndianField(8))
    encodeField(g_fnval_cand_targets, g_fnval_cand_count * 8, target_ni, littleEndianField(8))
    g_fnval_cand_count = g_fnval_cand_count + 1

fn fnval_collect_cand(name_ni: int, node: int):
    if node < 0:
        return
    k := ast_kind(node)
    if k == EXPR_FNREF:
        fnval_cand_add(name_ni, ast_int_val(node))
        return
    if k == EXPR_IF:
        fnval_collect_cand(name_ni, ast_b(node))
        fnval_collect_cand(name_ni, ast_c(node))
        return
    if k == EXPR_STMT || k == EXPR_RETURN:
        fnval_collect_cand(name_ni, ast_a(node))
        return
    if k == EXPR_BLOCK:
        st := ast_a(node)
        cnt := ast_b(node)
        i: mut = 0
        loop:
            if i >= cnt:
                return
            fnval_collect_cand(name_ni, decodeField(g_block_stmts, (st + i) * 8, signedLittleEndianField(8)))
            i = i + 1

fn fnval_let_record(var_ni: int, val_node: int):
    if val_node < 0:
        return
    fnval_collect_cand(var_ni, val_node)

fn fnval_cand_display(name_ni: int) -> string:
    out: mut = ""
    i: mut = 0
    loop:
        if i >= g_fnval_cand_count:
            break
        if decodeField(g_fnval_cand_names, i * 8, signedLittleEndianField(8)) == name_ni:
            if strlen(out) > 0:
                out = out + ","
            out = out + istr_get(decodeField(g_fnval_cand_targets, i * 8, signedLittleEndianField(8)))
        i = i + 1
    if strlen(out) == 0:
        return "UNKNOWN"
    return "SET(" + out + ")"

fn infer_one_call_arg(anode: int) -> int:
    // A subgraph reference is the value form of `fn.name`. It is allowed
    // in call-argument position so runtime/FFI boundaries can receive the
    // reference; ir_gen lowers it to IR_FNADDR. Other value positions are
    // still rejected by infer_expr.
    if ast_kind(anode) == EXPR_FNREF:
        fni := ast_int_val(anode)
        fi := find_func(fni)
        if fi < 0:
            if prelude_builtin_return_ti(fni) == none && find_so_fn(fni) < 0:
                check_error(EC_N_FUNC, "Undefined function reference", ast_line(anode), ast_col(anode))
            return TI_UNIT
        if fn_sig_of_func(fi) < 0:
            check_error(EC_TF_ARG_TYPE, "Only non-generic functions can be passed as subgraph references", ast_line(anode), ast_col(anode))
            return TI_UNIT
        return fn_sig_of_func(fi)
    if anode >= 0 && ast_kind(anode) == EXPR_IDENT:
        asi := find_sym(ast_int_val(anode))
        if asi >= 0 && (sym_kind(asi) == SYM_LOCAL || sym_kind(asi) == SYM_PARAM) && is_fn_ti(sym_type(asi)):
            fnuse_mark(asi, 2)
    ati := infer_expr(anode)
    // fail-closed 护栏：实参位的调用若是 EXPR_FIELD，且 ast_data 仍为 0，说明被调名
    // 从未回填。ir_gen 会读出错误函数名，后端按名解析失败后触发外部位重定向并崩溃。
    // 此处报错并终止编译，由 check_all 之后的 fail-closed 检查阻断，不产生错误产物。
    // 正常路径不会触发：已解析路径都会推实参，dyn 方法调用的名字由 dyn 分支回填。
    // 该护栏用于防止同类回归。
    if anode >= 0:
        if ast_kind(anode) == EXPR_CALL:
            fnode := ast_a(anode)
            if fnode >= 0:
                if ast_kind(fnode) == EXPR_FIELD:
                    if ast_data(anode) <= 0:
                        check_error(EC_N_FUNC, "Unresolved module/method call in argument position", ast_line(anode), ast_col(anode))
    return ati

// Indirect call through a function value (`f(args)` where f is a local/parameter
// of function type). Marks the call node for ir_gen and checks arguments against
// the recorded signature.
fn infer_fnval_call(node: int, fsi: int, first_arg: int, arg_count: int) -> int:
    fnuse_mark(fsi, 1)
    sig := sym_type(fsi)
    pc := fn_sig_param_count(sig)
    if arg_count != pc:
        check_error(EC_TF_ARG_COUNT, "Function value expects " + intStr(pc) + " arguments, got " + intStr(arg_count), ast_line(node), ast_col(node))
    an: mut = first_arg
    i: mut = 0
    loop:
        if an < 0:
            break
        ati := infer_one_call_arg(ast_a(an))
        if i < pc:
            pti := fn_sig_param_ti(sig, i)
            if pti >= 0:
                if call_arg_skip_check(ast_a(an), ati, pti) == 0:
                    if type_compat_strict(ati, pti) != 1:
                        check_error(EC_TF_ARG_TYPE, "Argument " + intStr(i + 1) + " type mismatch for function value call", ast_line(ast_a(an)), ast_col(ast_a(an)))
        i = i + 1
        an = ast_b(an)
    ast_set_type_val(node, CALL_FLAG_FNVAL)
    ast_set_data(node, sig)
    return fn_sig_ret_ti(sig)

fn infer_call_args(first_arg: int):
    an: mut = first_arg
    loop:
        if an < 0:
            break
        infer_one_call_arg(ast_a(an))
        an = ast_b(an)

// 调用实参类型兼容（M1-B5）。默认仅对非泛型 `fn` 直调生效，且只在实参数与
// 形参数相等时检查（默认参数/变参不在本批范围）。形参列表可能含接收者（方法
// 调用由调用点传 param_skip=1）；形参节点在扁平 AST 中不连续，游标需扫描。
fn call_arg_skip_check(argn: int, ati: int, pti: int) -> int:
    if pti < 0:
        return 1
    if ati == ti_error() || ati == TI_NEVER:
        return 1
    // dyn = ⊤ on either side: an unknown/dynamic actual is not a proven mismatch.
    if ati == TI_DYN || pti == TI_DYN:
        return 1
    // 既有 int/bool 惯用法（与 return 位同一豁免）：bool 表达式的 0/1 语义流入
    // int 形参，以及反向写法，不视为类型族不匹配。
    if (ati == TI_BOOL && pti == TI_INT) || (ati == TI_INT && pti == TI_BOOL):
        return 1
    // A char literal is a Unicode scalar value; accepting it at an int
    // parameter matches the established `f42('}')` corpus.
    if ati == TI_CHAR && pti == TI_INT:
        return 1
    // Implicit dereference at argument positions: a `&T` / `&mut T` value is
    // accepted where `T` is expected (e.g. `intMapGrow(&mut this)` against
    // `m: IntMap`), and symmetrically the reference parameter accepts the inner
    // value. Keep this to exactly one reference layer; unrelated types are not
    // widened.
    if ati >= 0 && ati < g_type_count && pti >= 0 && pti < g_type_count:
        if get_type_kind(ati) == TYP_REF && get_type_data(ati) == pti:
            return 1
        if get_type_kind(pti) == TYP_REF && get_type_data(pti) == ati:
            return 1
        // Nested references: `&&T` vs `&&T` can differ only in the outer
        // mutability flag; compare the pointee types structurally.
        if get_type_kind(ati) == TYP_REF && get_type_kind(pti) == TYP_REF:
            if type_equal(get_type_data(ati), get_type_data(pti)):
                return 1
        // `&T` may be passed where `*T` is expected: a reference is a
        // non-null raw pointer with the same pointee. The reverse direction is
        // not implied because `*T` carries no liveness/non-null guarantee.
        if get_type_kind(ati) == TYP_REF && get_type_kind(pti) == TYP_PTR:
            if get_type_data(ati) == get_type_data(pti):
                return 1
    pk := get_type_kind(pti)
    if pk == TYP_GENERIC_PARAM || pk == TYP_GENERIC_APPLY:
        return 1
    // 数组与切片在参数位互为可接受形式（定长形参由长度事实约束；
    // `f(a[0..4])` 传切片给 `[T;4]` 是既有语义），不按名义 kind 拒绝。
    ak_ti := get_type_kind(ati)
    if (pk == TYP_ARRAY && ak_ti == TYP_SLICE) || (pk == TYP_SLICE && ak_ti == TYP_ARRAY):
        return 1
    ak := ast_kind(argn)
    if ak == EXPR_FNREF:
        return 1
    if ak == EXPR_ENUM_CONSTRUCTOR:
        if streq(istr_get(ast_a(argn)), "None") != 0:
            return 1
        if enum_variant_owner_count(ast_a(argn)) > 1:
            return 1
    // 数值字面量按多态处理：整型/小数字面量可流入数值形参。
    if ak == EXPR_INT || ak == EXPR_BIGINT || ak == EXPR_DEX:
        if pk == TYP_BASE:
            bn := istr_get(get_type_name(pti))
            if bn == "int" || bn == "dex":
                return 1
    return 0

// 取第 slot 个实参位对应的形参类型（接收者由 param_skip 跳过）。形参节点在扁平
// AST 中不连续（类型子树先分配），因此逐次扫描 EXPR_PARAM。
fn call_param_ti(fi: int, slot: int, param_skip: int) -> int:
    if fi < 0:
        return -1
    pi := slot + param_skip
    if pi < 0 || pi >= fi_param_count(fi):
        return -1
    fnode := fi_ast_node(fi)
    if fnode < 0:
        return -1
    pn: mut = ast_b(fnode)
    k: mut = 0
    loop:
        if k >= pi:
            break
        if pn < 0:
            return -1
        pn = pn + 1
        loop:
            if pn >= g_ast_count:
                return -1
            if ast_kind(pn) == EXPR_PARAM:
                break
            pn = pn + 1
        k = k + 1
    if pn < 0:
        return -1
    ptn := ast_data(pn)
    if ptn < 0:
        return -1
    return res_call_type(ptn, fi)

// 推断并核对单个实参。返回实参类型（调用方可能丢弃）。
fn check_one_call_arg(fi: int, argn: int, slot: int, param_skip: int, counts_ok: int) -> int:
    pti: mut = -1
    if counts_ok != 0:
        pti = call_param_ti(fi, slot, param_skip)
    // 实参位置的期望类型传播（M1-B1）：歧义关系字面量/序列元素按形参类型解析。
    if pti >= 0:
        resolve_container_elements(argn, pti)
        resolve_pending_relation_literal(argn, pti)
        // Function-value argument: the callee expects a signature, so the
        // reference needs the hidden-environment adapter ABI.
        if is_fn_ti(pti) && argn >= 0 && ast_kind(argn) == EXPR_FNREF && ast_data(argn) == 0:
            ofi := find_func(ast_int_val(argn))
            if ofi >= 0:
                ad: mut = -1
                if fi_generic_count(ofi) > 0:
                    ad = make_fnval_adapter_sig(ofi, pti, argn)
                else:
                    ad = make_fnval_adapter(ofi, argn)
                if ad >= 0:
                    ast_set_data(argn, ad + 1)
    ati: mut = -1
    if is_fn_ti(pti) && argn >= 0 && ast_kind(argn) == EXPR_FNREF && ast_data(argn) > 0:
        // A generic reference was adapted to this concrete signature.
        ati = pti
    else:
        ati = infer_one_call_arg(argn)
    if pti >= 0 && counts_ok != 0:
        if call_arg_skip_check(argn, ati, pti) == 0:
            if type_compat_strict(ati, pti) != 1:
                check_error(EC_TF_ARG_TYPE, "Argument " + intStr(slot + 1) + " type mismatch for '" + istr_get(fi_name(fi)) + "'", ast_line(argn), ast_col(argn))
    return ati

fn infer_call_args_checked(fi: int, first_arg: int, arg_count: int, param_skip: int):
    if fi < 0:
        infer_call_args(first_arg)
        return
    m2_note_call(g_checker_current_fi, fi)
    fnode := fi_ast_node(fi)
    counts_ok: mut = 0
    if fnode >= 0 && ast_kind(fnode) == EXPR_FN:
        if arg_count + param_skip == fi_param_count(fi):
            counts_ok = 1
    an: mut = first_arg
    slot: mut = 0
    loop:
        if an < 0:
            break
        check_one_call_arg(fi, ast_a(an), slot, param_skip, counts_ok)
        slot = slot + 1
        an = ast_b(an)

// bool 洞的转换节点：改写为 `boolStr(x)` 调用（`fmt.cr`）。抽成函数是为了让 `infer_expr` 的
// 分支保持单行、便于审计（转换表：string 恒等 · int->intStr · bool->boolStr · 其它 P028）。
fn interp_bool_node(node: int, inner: int) -> int:
    callee := alloc_node(EXPR_IDENT, 0, 0, 0, str_intern("boolStr"), 0, 0, ast_lo(node), ast_hi(node))
    wrapper := alloc_node(EXPR_NONE, inner, -1, 0, 0, 0, 0, ast_lo(node), ast_hi(node))
    ast_set_kind(node, EXPR_CALL)
    ast_set_a(node, callee)
    ast_set_b(node, wrapper)
    ast_set_c(node, 1)
    ast_set_data(node, -1)
    ast_set_type_val(node, TY_STRING)
    return TI_STR

// S1P 测量辅助（只在 CORE_S1P=1 路径被调用）：取全局行 line 所属文件的前 48 字符。
// 目的 = 把 S1P 的流行号映射回真实源文本。只用于测量：默认位不被调用，因此产物
// 零足迹不受影响；`sm_line_text` 走 alloc（不 intern），不向 STR 段写入额外数据。
fn s1p_src_frag(line: int) -> string:
    sm: mut = file_sm_id(diag_fileid_for_line(line))
    if sm < 0:
        sm = sm_for_line(line)
    if sm < 0:
        return ""
    local := line - sm_file_line_base(sm)
    txt := sm_line_text(sm, local)
    if strlen(txt) > 48:
        return substr(txt, 0, 48)
    return txt

// ─── S1P 台账三件：检查、单实参判定、枚举环，与 s1p_arg_ring 同一契约 ───
// 检查：进程启动时由 prelude_init 读取 `CORE_S1P`。所有类型引擎调用都必须在
// 检查后（默认位一步不执行 = 零足迹）。
fn s1p_gate() -> int:
    if g_s1p_seen == 0:
        prelude_init()
    return g_s1p_on

// 单实参：跳过规则（2`None`->`T?` / 3字面量多态 / 形参型不可得 / 未推断出形），因此否则 `unify_types`
//  判定，因此失配则只打数值台账一行（格式见 `s1p_arg_ring`；`call_ni` = 被调名 intern 下标）。
fn s1p_arg_one(arg_n: int, pi2: int, pti: int, ati: int, is_ext: int, call_ni: int):
    skip: mut = 0
    if pti < 0:
        skip = 1
    // 形参型不可得
    if ati == TI_UNIT:
        skip = 1
    // 未推断出形
    if ast_kind(arg_n) == EXPR_INT || ast_kind(arg_n) == EXPR_DEX:
        skip = 1
    // 3. 字面量多态
    // ─── 哨兵/不可判定值族：未知 ≠ 异型 ───────────────────────
    // 三条同族但分属两个空间的判定， 不得互换（见下）：
    //  · `ati == TI_NEVER`， 判实参类型项下标：类型不可得（未解析名等），因此不是不匹配；
    //  · `ati == TI_DYN`， 判下标：`dyn` = ⊤，与一切相容；
    //  · `get_type_kind(ati) == TYP_GENERIC_PARAM`， 判kind：泛型形参声明期不可验证，因此不判。
    //  索引空间 vs kind 空间：`TI_DYN`(下标常量 = 7) 与 `TYP_GENERIC_PARAM`(kind 码 = 7)
    //   数值相同、空间不同，因此把 `ati == TI_DYN` 写成 `ati == TYP_GENERIC_PARAM`（或把 kind 判定
    //   写成 `get_type_kind(ati) == TI_DYN`）能编过、且可能蒙对一部分用例（两条 skip 在同一屏、
    //   都让同一组输入不再报），因此判断依据必须能区分空间写错与规则缺一条：见
    //   `tests/selfhost/test_s1p_sentinel_skips.py` 的逐条突变自证（本刀强制要求）。
    if ati == TI_NEVER:
        skip = 1
    // 错误哨兵（未定义名、上游类型错误）：未知 ≠ 异型。不跳过会让一条
    // N01/N06 再叠一条 9917 台账行，且该行不携带任何可判定的类型信息。
    if ati == ti_error():
        skip = 1
    // 类型不可得，因此未知 ≠ 异型
    if ati == TI_DYN:
        skip = 1
    // dyn = ⊤
    // 前缀条 `ati > TI_DEX_S` 必需：类型表下标 0..8 = 标量/占位，因此直接查表会读到占位行的 kind
    //  （假阳性来源；同 `@raw_int` 分支 `:4217-4218` 同款护栏）。泛型形参行下标 ≥ 10。
    if ati > TI_DEX_S && get_type_kind(ati) == TYP_GENERIC_PARAM:
        skip = 1
    // 泛型形参：声明期不可验证
    if ast_kind(arg_n) == EXPR_ENUM_CONSTRUCTOR:
        nm2 := istr_get(ast_a(arg_n))
        if streq(nm2, "None") != 0:
            // 2. None->T?（不用 `ti_is_optional`：该符号不在 corelsp 单元，因此本文件为
            //  corec+corelsp 共享单元，只能用两侧皆有的符号）
            if pti >= 0 && get_type_kind(pti) == TYP_OPTIONAL:
                skip = 1
    if skip == 0:
        if !unify_types(pti, ati):
            println(intStr(9917 + is_ext) + " " + intStr(ast_line(arg_n)) + " " + intStr(ast_col(arg_n)) + " " + intStr(pi2) + " " + intStr(pti) + " " + intStr(ati) + " " + istr_get(call_ni) + " @@ " + s1p_src_frag(ast_line(arg_n)))

// 枚举构造器环：形参型来自枚举声明的变体携带值（变体不注册 FuncInfo，因此不能用 `s1p_arg_ring`）。
//  携带值类型节点 = `ei_variant_type_node(enum_i, vi, k)`，因此`res_type_node` 取类型项（检查通过后执行）。
fn s1p_enum_ring(name_idx: int, first_arg: int, arg_count: int):
    if name_idx < 0:
        return
    if s1p_gate() == 0:
        return
    i: mut = 0
    loop:
        if i >= g_enum_count:
            break
        vi: mut = 0
        loop:
            if vi >= ei_variant_count(i):
                break
            if ei_variant_name(i, vi) == name_idx:
                tc := ei_variant_type_count(i, vi)
                if arg_count == tc:
                    an2: mut = first_arg
                    k2: mut = 0
                    loop:
                        if an2 < 0:
                            break
                        if k2 >= tc:
                            break
                        arg_n := ast_a(an2)
                        ati := infer_expr(arg_n)
                        tn := ei_variant_type_node(i, vi, k2)
                        pti: mut = -1
                        if tn >= 0:
                            pti = res_type_node(tn)
                        s1p_arg_one(arg_n, k2, pti, ati, 0, name_idx)
                        k2 = k2 + 1
                        an2 = ast_b(an2)
                return
            vi = vi + 1
        i = i + 1

// M1-B3：枚举构造器 payload 实参类型核对（TM06 元数 / TM07 类型）。
// 返回 1 表示 name 命中了某个枚举变体（调用方不再走普通函数的实参推断）。
fn check_enum_ctor_args(node: int, name_idx: int, first_arg: int, arg_count: int) -> int:
    // A variant name such as `A` may belong to several enums (common in the
    // v4 fixtures: Outer.A / Deep.A). Without the expected enum type the parser
    // cannot know which payload contract applies, so this check stays silent
    // and the existing inference path decides the value type.
    if enum_variant_owner_count(name_idx) > 1:
        return 0
    i: mut = 0
    loop:
        if i >= g_enum_count:
            return 0
        vi: mut = 0
        loop:
            if vi >= ei_variant_count(i):
                break
            if ei_variant_name(i, vi) == name_idx:
                tc := ei_variant_type_count(i, vi)
                if arg_count != tc:
                    check_error(EC_TM_ARG_CNT, "Constructor argument count mismatch for variant '" + istr_get(name_idx) + "'", ast_line(node), ast_col(node))
                    return 1
                an: mut = first_arg
                k: mut = 0
                loop:
                    if an < 0 || k >= tc:
                        break
                    argn := ast_a(an)
                    tn := ei_variant_type_node(i, vi, k)
                    pti: mut = -1
                    if tn >= 0:
                        pti = res_type_node(tn)
                    if pti >= 0:
                        resolve_container_elements(argn, pti)
                        resolve_pending_relation_literal(argn, pti)
                    ati := infer_one_call_arg(argn)
                    if pti >= 0:
                        if call_arg_skip_check(argn, ati, pti) == 0:
                            if type_compat_strict(ati, pti) != 1:
                                check_error(EC_TM_ARG_TYPE, "Constructor argument " + intStr(k + 1) + " type mismatch for variant '" + istr_get(name_idx) + "'", ast_line(argn), ast_col(argn))
                    k = k + 1
                    an = ast_b(an)
                return 1
            vi = vi + 1
        i = i + 1
    return 0

fn enum_variant_owner_count(name_ni: int) -> int:
    count: mut = 0
    i: mut = 0
    loop:
        if i >= g_enum_count:
            return count
        vi: mut = 0
        loop:
            if vi >= ei_variant_count(i):
                break
            if ei_variant_name(i, vi) == name_ni:
                count = count + 1
                break
            vi = vi + 1
        i = i + 1

// M1-B6: generic-receiver method calls resolve through an Interface contract at
// template time. The Interface method signature is concrete, so its argument
// types can be checked here (receiver is param index 0, skipped).
fn check_iface_method_checked_args(ii: int, mi: int, first_arg: int, arg_count: int):
    mbase := ii * ESZ_IFACEINFO + OFF_IF_METHODS + mi * ESZ_IFMETHOD
    pc := decodeField(g_ifaces, mbase + OFF_IFM_PARAM_COUNT, signedLittleEndianField(8))
    if arg_count + 1 != pc:
        return
    an: mut = first_arg
    k: mut = 0
    loop:
        if an < 0 || k >= arg_count:
            break
        argn := ast_a(an)
        tn := decodeField(g_ifaces, mbase + OFF_IFM_PARAM_NODES + (k + 1) * 8, signedLittleEndianField(8))
        pti: mut = -1
        if tn >= 0:
            pti = res_type_node(tn)
        if pti >= 0:
            resolve_container_elements(argn, pti)
            resolve_pending_relation_literal(argn, pti)
        ati := infer_one_call_arg(argn)
        if pti >= 0:
            if call_arg_skip_check(argn, ati, pti) == 0:
                if type_compat_strict(ati, pti) != 1:
                    check_error(EC_TF_METHOD_ARG_TYP, "Method argument " + intStr(k + 2) + " type mismatch", ast_line(argn), ast_col(argn))
        k = k + 1
        an = ast_b(an)

// ─── S1P 台账环，四调用形态共用一份，结构参照 dex_align_call_args ───
// 契约：
// · 只在 `CORE_S1P=1` 路径被调用：检查 `g_s1p_on != 0` 在环内，因此默认位一步不执行（零足迹，
//  判断依据见 `tests/selfhost/test_s1p_liveness.py` 的对偶用例 + 本刀的逐字节对拍）；
// · 不改产物：只 println 数值、不新增 intern（`istr_get(fi_name(fi))` 只读既有串，
//  台账注释见调用点：字符串与 `type_display` 会把新串写进 `.ccr` 的 STR 段）；
// · 格式继承：`9917|9918 <line> <col> <param_idx> <param_ti> <arg_ti> <call> @@ <片段>`
//  字段序/数量/前缀一律照旧（参考套件 = `tests/selfhost/test_s1p_liveness.py`；扩字段须同阶段重锁该套件）。
// 参数：
// · `fi` = 被调 FuncInfo（参数列表来源）；`is_ext` = extern/C ABI，因此单列前缀 `9918`；
// · `first_arg`/`arg_count` = EXPR_ARG 列表首项/列表长度，列表中不含接收者（parser 实证：接收者属
//  `EXPR_FIELD` 的被调对象位），因此`param_skip` 指明参数列表首需跳过的接收者位数：
//  直调/extern/模块限定 = 0（参数列表无 self）· 方法 = 1（参数列表含 self，与实参列表对应时跳过）。
// 元数规则：arg_count + param_skip 不等于 fi_param_count(fi) 时跳过且不报错，不打点，
// 也不据此判定。
fn s1p_arg_ring(fi: int, first_arg: int, arg_count: int, param_skip: int, is_ext: int):
    if fi < 0:
        return
    fnode := fi_ast_node(fi)
    if fnode < 0:
        return
    fn_kind: mut = 0
    if ast_kind(fnode) == EXPR_FN:
        fn_kind = 1
    if fn_kind == 0 && is_ext == 0:
        return
    pc := fi_param_count(fi)
    if arg_count + param_skip != pc:
        return
    pn2: mut = ast_b(fnode)
    // 跳过参数列表首的接收者位。parser 先分配形参的类型子树，再分配形参节点，因此形参在
    // AST 中不连续；游标要扫到下一个 EXPR_PARAM。
    k: mut = 0
    loop:
        if k >= param_skip:
            break
        if pn2 < 0:
            return
        pn2 = pn2 + 1
        loop:
            if pn2 >= g_ast_count:
                pn2 = -1
                break
            if ast_kind(pn2) == EXPR_PARAM:
                break
            pn2 = pn2 + 1
        k = k + 1
    pi2: mut = param_skip
    an2: mut = first_arg
    loop:
        if an2 < 0:
            break
        if pn2 < 0:
            break
        if pi2 >= pc:
            break
        if g_s1p_seen == 0:
            prelude_init()
        //  整块纳入检查：仅把 print 纳入检查不够，本块里的类型引擎调用
        //  （`infer_expr`/`res_call_type`/`unify_types`）会向 TYPE(7) 段的项表里留项（memo）
        // 因此输出 `.ccr` 的段 7 变长（例如检查只覆盖 print 时 `opt_dex_test.cr` 的 `.ccr`
        //  187029->187053 +24B、ELF 同；其余 36/37 档零差）。故默认位下本块一步都不执行。
        if g_s1p_on != 0:
            arg_n := ast_a(an2)
            ati := infer_expr(arg_n)
            ptn := ast_data(pn2)
            pti: mut = -1
            if ptn >= 0:
                pti = res_call_type(ptn, fi)
            // 单实参判定与打点（跳过规则 23 + `unify_types` + 只打数值台账），三件共用
            s1p_arg_one(arg_n, pi2, pti, ati, is_ext, fi_name(fi))
        pi2 = pi2 + 1
        an2 = ast_b(an2)
        pn2 = pn2 + 1
        loop:
            if pn2 >= g_ast_count:
                pn2 = -1
                break
            if ast_kind(pn2) == EXPR_PARAM:
                break
            pn2 = pn2 + 1

// M1 catch: handler patterns bind values from the (unmodelled) error domain;
// bind their identifiers dynamically. Error-set typing is M2.
fn bind_catch_pattern_idents(pat: int):
    if pat < 0:
        return
    k := ast_kind(pat)
    if k == EXPR_IDENT:
        nn := ast_int_val(pat)
        if streq(istr_get(nn), "_") == 0:
            def_sym(nn, SYM_LOCAL, TI_DYN, -1)
        return
    if k == EXPR_ENUMPAT:
        c := ast_c(pat)
        i: mut = 0
        loop:
            if i >= c:
                return
            bind_catch_pattern_idents(sh_match_payload_root(pat, i))
            i = i + 1
    if k == EXPR_TUPLEPAT:
        w0 := ast_a(pat)
        c := ast_b(pat)
        i: mut = 0
        loop:
            if i >= c:
                return
            bind_catch_pattern_idents(ast_a(w0 + i))
            i = i + 1
    if k == EXPR_STRUCTPAT:
        w0 := ast_b(pat)
        c := ast_c(pat)
        i: mut = 0
        loop:
            if i >= c:
                return
            bind_catch_pattern_idents(ast_a(w0 + i))
            i = i + 1

// Tuple product coverage: only finite bool products are enumerated for M1
// exhaustiveness. Returns the tuple arity when every member is bool, else -1.
fn tuple_bool_arity(ti: int) -> int:
    if ti < 0 || ti >= g_type_count:
        return -1
    if get_type_kind(ti) != TYP_TUPLE:
        return -1
    cnt := get_type_data(ti)
    st := get_type_extra(ti)
    if cnt <= 0 || cnt > 8:
        return -1
    i: mut = 0
    loop:
        if i >= cnt:
            return cnt
        if decodeField(g_gen_apply_data, (st + i) * 8, signedLittleEndianField(8)) != TI_BOOL:
            return -1
        i = i + 1

fn pow2i_mask(n: int) -> int:
    r: mut = 1
    i: mut = 0
    loop:
        if i >= n:
            return r
        r = r * 2
        i = i + 1

// Bitmask of covered bool combinations (bit index = little-endian bits of the
// tuple members, true = 1). -1 when the pattern is not a plain bool product.
fn tuplepat_bool_mask(pat: int, arity: int) -> int:
    w0 := ast_a(pat)
    c := ast_b(pat)
    if c != arity || w0 < 0:
        return -1
    mask: mut = 0
    comb: mut = 0
    total := pow2i_mask(arity)
    loop:
        if comb >= total:
            return mask
        ok: mut = 1
        j: mut = 0
        pj: mut = 1
        loop:
            if j >= arity:
                break
            sub := ast_a(w0 + j)
            bit := (comb / pj) % 2
            sk: mut = -1
            if sub >= 0:
                sk = ast_kind(sub)
            if sk == EXPR_BOOL:
                if ast_int_val(sub) != bit:
                    ok = 0
                    break
            else if sk == EXPR_IDENT || sk == EXPR_WILDCARD:
                // wildcard / binding covers both values of this member
            else:
                ok = 0
                break
            pj = pj * 2
            j = j + 1
        if ok != 0:
            mask = mask + pow2i_mask(comb)
        comb = comb + 1

// Recursive tuple product coverage (S3): bool positions form a finite domain;
// positions of other types must be covered by a wildcard/binding in every arm.
fn tuple_pos_is_bool(ti: int, j: int) -> int:
    if ti < 0 || ti >= g_type_count || get_type_kind(ti) != TYP_TUPLE:
        return 0
    cnt := get_type_data(ti)
    if j < 0 || j >= cnt:
        return 0
    st := get_type_extra(ti)
    return decodeField(g_gen_apply_data, (st + j) * 8, signedLittleEndianField(8)) == TI_BOOL

fn tuple_bool_pos_count(ti: int) -> int:
    if ti < 0 || ti >= g_type_count || get_type_kind(ti) != TYP_TUPLE:
        return -1
    cnt := get_type_data(ti)
    if cnt <= 0 || cnt > 8:
        return -1
    k: mut = 0
    j: mut = 0
    loop:
        if j >= cnt:
            return k
        if tuple_pos_is_bool(ti, j) != 0:
            k = k + 1
        j = j + 1

fn tuple_nonbool_all_wild(pat: int, ti: int) -> int:
    w0 := ast_a(pat)
    c := ast_b(pat)
    cnt := get_type_data(ti)
    if w0 < 0 || c != cnt:
        return 0
    j: mut = 0
    loop:
        if j >= cnt:
            return 1
        if tuple_pos_is_bool(ti, j) == 0:
            sub := ast_a(w0 + j)
            sk: mut = -1
            if sub >= 0:
                sk = ast_kind(sub)
            if sk != EXPR_IDENT && sk != EXPR_WILDCARD:
                return 0
        j = j + 1

fn tuple_bool_pos_mask(pat: int, ti: int, k: int) -> int:
    w0 := ast_a(pat)
    c := ast_b(pat)
    cnt := get_type_data(ti)
    if w0 < 0 || c != cnt:
        return -1
    mask: mut = 0
    comb: mut = 0
    total := pow2i_mask(k)
    loop:
        if comb >= total:
            return mask
        ok: mut = 1
        j: mut = 0
        bi: mut = 0
        pj: mut = 1
        loop:
            if j >= cnt:
                break
            if tuple_pos_is_bool(ti, j) != 0:
                sub := ast_a(w0 + j)
                sk: mut = -1
                if sub >= 0:
                    sk = ast_kind(sub)
                bit := (comb / pj) % 2
                if sk == EXPR_BOOL:
                    if ast_int_val(sub) != bit:
                        ok = 0
                        break
                else if sk != EXPR_IDENT && sk != EXPR_WILDCARD:
                    ok = 0
                    break
                pj = pj * 2
                bi = bi + 1
            j = j + 1
        if ok != 0:
            mask = mask + pow2i_mask(comb)
        comb = comb + 1

// ─── M4 first batch: deterministic `@comptime` evaluator ──────────────────
// Judgement source = docs/developer/syntax.md §17.1, §17.8.2 / §17.8.3 and the
// T0 decisions I7, S21, V6-139 / V6-149.
//
// Contract:
//  1. `@comptime(expr)` is evaluated at compile time or the build fails with a
//     CT0x diagnostic. There is no runtime fallback: success rewrites the call
//     node in place to a literal so IR generation can never emit the expression
//     as runtime code.
//  2. The evaluated subset is deterministic: int/bool literals, unary `-`/`!`,
//     int/bool binary operators, `if`, blocks with immutable `let` bindings,
//     `return`, and calls to ordinary Core functions whose bodies stay inside
//     that subset. Recursion is allowed; it consumes a step budget and a depth
//     budget and fails closed when either is exhausted.
//  3. Reads of runtime state are rejected instead of sampled: globals, extern
//     declarations, compiler/runtime builtins without a Core body, mutation,
//     `unsafe`, concurrency and address operations all fail with CT03. Time,
//     randomness and network access can only enter through those boundaries,
//     so they are excluded by construction, not by a blacklist of names.
//  4. Cache identity: the only input is the parsed source, and the evaluated
//     literal is written into the function body AST before `func_fingerprint`
//     runs (main.cr IR loop). `func_fingerprint` mixes the source text of every
//     graph file (`g_ir_source_hash`), so a changed `@comptime` expression
//     changes the cache key and a cache hit cannot replay a stale constant.
//     This first batch accepts no external build inputs; if one is added it
//     must be mixed into `g_ir_source_hash` / the function cache key explicitly.

// Evaluator failure codes. Distinct codes and a detail slot avoid a sentinel
// value (every int value is a legal result).
CT_EVAL_UNSUPPORTED : int = 1  // detail = AST kind
CT_EVAL_FUEL : int = 2         // detail = callee name ni (0 = no name)
CT_EVAL_EXTERN : int = 3       // detail = callee name ni
CT_EVAL_STATE : int = 4        // detail = name ni of the runtime binding
CT_EVAL_MUTATION : int = 5     // detail = AST kind
CT_EVAL_IO : int = 6           // detail = AST kind
CT_EVAL_DIVZERO : int = 7      // no detail
CT_EVAL_NO_VALUE : int = 8     // no detail
CT_EVAL_DEPTH : int = 9        // detail = callee name ni
CT_EVAL_REFLECT : int = 10     // invalid reflection scope/argument

// Resource policy (§17.8.2). Fuel is deterministic: it scales with the size of
// the `@comptime` expression plus the AST of the function bodies reachable from
// it. No wall clock, memory, or randomness participates. Depth is derived from
// fuel (with its own floor/ceiling); both can be overridden explicitly.
CT_FUEL_MIN : int = 1000000
CT_FUEL_MAX : int = 100000000
CT_FUEL_PER_NODE : int = 1000
CT_DEPTH_MIN : int = 256
CT_DEPTH_MAX : int = 8192
// Override encoding: 0 = derive from the expression, -1 = unbounded (explicit
// opt-in), >0 = explicit value. Depth uses 0 = derive.

// Evaluator state block. The scalar part is allocated per `@comptime` site and
// threaded through the recursion; only the two environment buffers are module
// globals (string handles cannot be stored in an int cell).
// The slot constants below are the flat-cell form of this named relation (the
// same convention as `type ASTNode` + accessors in ast.cr):
type CTState = <
    budget: int        // remaining evaluation steps
    env_count: int     // active bindings in the compile-time environment
    env_cap: int       // capacity of g_ct_env_* buffers
    depth: int         // active compile-time call frames
    fail: int          // CT_EVAL_* failure code, 0 = none
    value: int         // last evaluated value (int; bool is 0/1)
    returned: int      // 1 = a `return` is propagating through the block
    detail: int        // failure detail (interned name or AST/operator code)
    fuel_init: int     // initial fuel (-1 = unbounded)
    depth_init: int    // initial call-depth limit
>
CT_ST_BUDGET : int = 0
CT_ST_ENV_COUNT : int = 1
CT_ST_ENV_CAP : int = 2
CT_ST_DEPTH : int = 3
CT_ST_FAIL : int = 4
CT_ST_VALUE : int = 5
CT_ST_RETURNED : int = 6
CT_ST_DETAIL : int = 7
CT_ST_FUEL_INIT : int = 8
CT_ST_DEPTH_INIT : int = 9
CT_ST_CELLS : int = 10

// The environment buffers are `string` handles (alloc returns a byte buffer),
// so they live in module globals rather than in a cell: cell_store stores ints.
// The scalar evaluator state stays in one per-site cell block.
fn ct_state_new() -> string:
    g_ct_trace = 0
    if streq(getEnv("CORE_COMPTIME_TRACE"), "1") != 0:
        g_ct_trace = 1
    ct_arena_reset()
    g_ct_env_names = alloc(64 * 8)
    g_ct_env_values = alloc(64 * 8)
    st := alloc(CT_ST_CELLS * 8)
    encodeField(st, CT_ST_BUDGET * 8, CT_FUEL_MIN, littleEndianField(8))
    encodeField(st, CT_ST_ENV_COUNT * 8, 0, littleEndianField(8))
    encodeField(st, CT_ST_ENV_CAP * 8, 64, littleEndianField(8))
    encodeField(st, CT_ST_DEPTH * 8, 0, littleEndianField(8))
    encodeField(st, CT_ST_FAIL * 8, 0, littleEndianField(8))
    encodeField(st, CT_ST_VALUE * 8, -1, littleEndianField(8))
    encodeField(st, CT_ST_RETURNED * 8, 0, littleEndianField(8))
    encodeField(st, CT_ST_DETAIL * 8, 0, littleEndianField(8))
    encodeField(st, CT_ST_FUEL_INIT * 8, CT_FUEL_MIN, littleEndianField(8))
    encodeField(st, CT_ST_DEPTH_INIT * 8, CT_DEPTH_MIN, littleEndianField(8))
    return st

// Materialize explicit overrides from the environment once. CLI values take
// precedence because main.cr sets the globals before the frontend runs.
fn ct_budget_apply_env():
    if g_ct_fuel_override == 0:
        s := getEnv("CORE_COMPTIME_FUEL")
        if strlen(s) > 0:
            if streq(s, "unbounded") != 0:
                g_ct_fuel_override = -1
            else:
                v := atoi(s)
                if v > 0:
                    g_ct_fuel_override = v
    if g_ct_depth_override <= 0:
        s2 := getEnv("CORE_COMPTIME_MAX_DEPTH")
        if strlen(s2) > 0:
            g_ct_depth_override = atoi(s2)

// Deterministic size measure: the `@comptime` expression plus the AST of the
// ordinary function bodies reachable from it. Visited functions are counted
// once, so recursive and mutually recursive programs terminate.
fn ct_meas_mark_fi(fi: int) -> int:
    i: mut = 0
    loop:
        if i >= g_ct_meas_vcount:
            encodeField(g_ct_meas_visited, g_ct_meas_vcount * 8, fi, littleEndianField(8))
            g_ct_meas_vcount = g_ct_meas_vcount + 1
            return 1
        if decodeField(g_ct_meas_visited, i * 8, signedLittleEndianField(8)) == fi:
            return 0
        i = i + 1
    return 0

fn ct_measure(node: int) -> int:
    if node < 0:
        return 0
    if g_ct_meas_stop != 0:
        return 0
    g_ct_meas_nodes = g_ct_meas_nodes + 1
    if g_ct_meas_nodes > 50000:
        g_ct_meas_stop = 1
        return 1
    k := ast_kind(node)
    count: mut = 1
    if k == EXPR_UNARY:
        count = count + ct_measure(ast_a(node))
    else if k == EXPR_BINARY:
        count = count + ct_measure(ast_a(node)) + ct_measure(ast_b(node))
    else if k == EXPR_IF:
        count = count + ct_measure(ast_a(node)) + ct_measure(ast_b(node))
        if ast_c(node) >= 0:
            count = count + ct_measure(ast_c(node))
    else if k == EXPR_BLOCK:
        start := ast_a(node)
        n := ast_b(node)
        i: mut = 0
        loop:
            if i >= n:
                break
            count = count + ct_measure(decodeField(g_block_stmts, (start + i) * 8, signedLittleEndianField(8)))
            i = i + 1
    else if k == EXPR_COMPTIME_BLOCK:
        count = count + ct_measure(ast_a(node))
    else if k == EXPR_STMT:
        count = count + ct_measure(ast_a(node))
    else if k == EXPR_LET:
        if ast_b(node) >= 0:
            count = count + ct_measure(ast_b(node))
        count = count + ct_measure(ast_c(node))
    else if k == EXPR_RETURN:
        count = count + ct_measure(ast_a(node))
    else if k == EXPR_FIELD:
        count = count + ct_measure(ast_a(node))
    else if k == EXPR_AT:
        args: mut = ast_b(node)
        loop:
            if args < 0:
                break
            count = count + ct_measure(ast_a(args))
            args = ast_b(args)
    else if k == EXPR_CALL:
        func_node := ast_a(node)
        if func_node >= 0:
            if ast_kind(func_node) == EXPR_IDENT:
                fi := find_func(ast_int_val(func_node))
                if fi >= 0:
                    if ct_meas_mark_fi(fi) != 0:
                        body := ast_data(fi_ast_node(fi))
                        count = count + ct_measure(body)
            else if ast_kind(func_node) == EXPR_AT:
                a: mut = ast_b(func_node)
                if a < 0:
                    a = ast_b(node)
                if a >= 0:
                    count = count + ct_measure(ast_a(a))
        args2: mut = ast_b(node)
        loop:
            if args2 < 0:
                break
            count = count + ct_measure(ast_a(args2))
            args2 = ast_b(args2)
    else if k == EXPR_NONE:
        if ast_a(node) >= 0 && ast_a(node) != node:
            count = count + ct_measure(ast_a(node))
    return count

fn ct_clamp(v: int, lo: int, hi: int) -> int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v

// Derive and store the resource limits for one `@comptime` site.
fn ct_plan_budget(st: string, expr: int):
    ct_budget_apply_env()
    if g_ct_meas_alloc == 0:
        g_ct_meas_visited = alloc(1024 * 8)
        g_ct_meas_alloc = 1
    g_ct_meas_vcount = 0
    g_ct_meas_nodes = 0
    g_ct_meas_stop = 0
    nodes := ct_measure(expr)
    fuel: mut = nodes * CT_FUEL_PER_NODE
    fuel = ct_clamp(fuel, CT_FUEL_MIN, CT_FUEL_MAX)
    depth: mut = fuel / CT_FUEL_PER_NODE
    depth = ct_clamp(depth, CT_DEPTH_MIN, CT_DEPTH_MAX)
    if g_ct_fuel_override != 0:
        fuel = g_ct_fuel_override
    if g_ct_depth_override > 0:
        depth = g_ct_depth_override
    if fuel < 0:
        depth = CT_DEPTH_MAX
        if g_ct_depth_override > 0:
            depth = g_ct_depth_override
    encodeField(st, CT_ST_FUEL_INIT * 8, fuel, littleEndianField(8))
    encodeField(st, CT_ST_BUDGET * 8, fuel, littleEndianField(8))
    encodeField(st, CT_ST_DEPTH_INIT * 8, depth, littleEndianField(8))

// Cache identity suffix for explicit budget overrides. Default derivation is
// deterministic from the source AST and is already covered by the source hash;
// only CLI/env overrides need to invalidate cached function bodies.
fn ct_budget_cache_suffix() -> string:
    ct_budget_apply_env()
    f := g_ct_fuel_override
    d := g_ct_depth_override
    if f == 0 && d <= 0:
        return ""
    return "_ctf" + intStr(f) + "_ctd" + intStr(d)

fn ct_get(st: string, slot: int) -> int:
    return decodeField(st, slot * 8, signedLittleEndianField(8))

fn ct_set(st: string, slot: int, v: int):
    encodeField(st, slot * 8, v, littleEndianField(8))

fn ct_fail(st: string, code: int, detail: int) -> int:
    ct_set(st, CT_ST_FAIL, code)
    ct_set(st, CT_ST_DETAIL, detail)
    return 0

fn ct_tick(st: string) -> int:
    left := ct_get(st, CT_ST_BUDGET)
    if left < 0:
        return 1   // explicit unbounded opt-in
    if left <= 0:
        return ct_fail(st, CT_EVAL_FUEL, 0)
    ct_set(st, CT_ST_BUDGET, left - 1)
    return 1

// The environment is a pair of parallel cell arrays (name ni, value). Lookup
// walks backwards so a block-local binding shadows an outer one; a call frame
// truncates the count back to its saved value on exit.
fn ct_env_grow(st: string):
    cap := ct_get(st, CT_ST_ENV_CAP)
    nc := cap * 2
    oldn := g_ct_env_names
    oldv := g_ct_env_values
    nn := alloc(nc * 8)
    nv := alloc(nc * 8)
    i: mut = 0
    loop:
        if i >= cap:
            break
        encodeField(nn, i * 8, decodeField(oldn, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(nv, i * 8, decodeField(oldv, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        i = i + 1
    g_ct_env_names = nn
    g_ct_env_values = nv
    ct_set(st, CT_ST_ENV_CAP, nc)

fn ct_env_push(st: string, name_ni: int, val: int):
    c := ct_get(st, CT_ST_ENV_COUNT)
    if c >= ct_get(st, CT_ST_ENV_CAP):
        ct_env_grow(st)
    encodeField(g_ct_env_names, c * 8, name_ni, littleEndianField(8))
    encodeField(g_ct_env_values, c * 8, val, littleEndianField(8))
    ct_set(st, CT_ST_ENV_COUNT, c + 1)

fn ct_env_lookup(st: string, name_ni: int) -> int:
    i: mut = ct_get(st, CT_ST_ENV_COUNT) - 1
    loop:
        if i < 0:
            // A name that survives type checking but is not a compile-time
            // binding is a global / external value. Reading it would make the
            // result depend on runtime state.
            return ct_fail(st, CT_EVAL_STATE, name_ni)
        if decodeField(g_ct_env_names, i * 8, signedLittleEndianField(8)) == name_ni:
            g_ct_value = decodeField(g_ct_env_values, i * 8, signedLittleEndianField(8))
            ct_set(st, CT_ST_FAIL, 0)
            return 1
        i = i - 1
    return 0

// ── M4 batch 2: compile-time value arena ────────────────────────────────────
// A compile-time value handle is an index into the parallel cell arrays
// g_ct_val_*. Scalars keep their payload in `a`; records point at a row range in
// g_ct_fields (name ni, value handle); lists point at a range in g_ct_elems.
// Reflection results are ordinary records with a stability tag in `c` and a
// leading `schema` version field, so they can be projected like any value.
CTV_INT : int = 0
CTV_BOOL : int = 1
CTV_STR : int = 2
CTV_REC : int = 3
CTV_LIST : int = 4
CTV_UNIT : int = 5

// Versioned reflection schema (S17). Bump only with a format change.
CT_REFLECT_SCHEMA_VERSION : int = 1
// Record tags. `CT_RT_STATE` is the generic tagged state used for nested facts.
CT_RT_TYPE_INFO : int = 1
CT_RT_FIELD_LIST : int = 2
CT_RT_FIELD_INFO : int = 3
CT_RT_HAS_FIELD : int = 4
CT_RT_DECL_LIST : int = 5
CT_RT_DECL_INFO : int = 6
CT_RT_GRAPH_INFO : int = 7
CT_RT_EXISTENCE_INFO : int = 8
CT_RT_ANNOTATION_LIST : int = 9
CT_RT_OBLIGATION_LIST : int = 10
CT_RT_STATE : int = 11
// Tagged-state tags (S17): Known(value), Unknown(reason), NotApplicable.
CT_KNOWN : int = 0
CT_UNKNOWN : int = 1
CT_NOT_APPLICABLE : int = 2
// Reason codes. Unknown always carries a reason; 0 means "no reason".
CT_RSN_NONE : int = 0
CT_RSN_TYPE_UNKNOWN : int = 1
CT_RSN_NOT_A_STRUCT : int = 2
CT_RSN_NO_SUCH_FIELD : int = 3
CT_RSN_GRAPH_NOT_ESTABLISHED : int = 4
CT_RSN_ENTRY_NOT_ESTABLISHED : int = 5
CT_RSN_ANNOTATIONS_NOT_ESTABLISHED : int = 6
CT_RSN_OBLIGATIONS_NOT_ESTABLISHED : int = 7
CT_RSN_SCOPE_UNSUPPORTED : int = 8
// TypeInfo kind codes.
CT_TK_BASE : int = 0
CT_TK_STRUCT : int = 1
CT_TK_ENUM : int = 2
CT_TK_INTERFACE : int = 3
CT_TK_OTHER : int = 4

fn ct_arena_reset():
    if g_ct_val_cap <= 0:
        g_ct_val_kind = alloc(64 * 8)
        g_ct_val_a = alloc(64 * 8)
        g_ct_val_b = alloc(64 * 8)
        g_ct_val_c = alloc(64 * 8)
        g_ct_val_cap = 64
    if g_ct_field_cap <= 0:
        g_ct_fields = alloc(128 * 16)
        g_ct_field_cap = 128
    if g_ct_elem_cap <= 0:
        g_ct_elems = alloc(128 * 8)
        g_ct_elem_cap = 128
    g_ct_val_count = 0
    g_ct_field_count = 0
    g_ct_elem_count = 0

fn ct_val_grow(needed: int):
    if needed <= g_ct_val_cap:
        return
    nc: mut = g_ct_val_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nk := alloc(nc * 8)
    na := alloc(nc * 8)
    nb := alloc(nc * 8)
    ncc := alloc(nc * 8)
    byteCopy(g_ct_val_kind, 0, nk, 0, g_ct_val_cap * 8)
    byteCopy(g_ct_val_a, 0, na, 0, g_ct_val_cap * 8)
    byteCopy(g_ct_val_b, 0, nb, 0, g_ct_val_cap * 8)
    byteCopy(g_ct_val_c, 0, ncc, 0, g_ct_val_cap * 8)
    g_ct_val_kind = nk
    g_ct_val_a = na
    g_ct_val_b = nb
    g_ct_val_c = ncc
    g_ct_val_cap = nc

fn ct_field_grow(needed: int):
    if needed <= g_ct_field_cap:
        return
    nc: mut = g_ct_field_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nf := alloc(nc * 16)
    byteCopy(g_ct_fields, 0, nf, 0, g_ct_field_cap * 16)
    g_ct_fields = nf
    g_ct_field_cap = nc

fn ct_elem_grow(needed: int):
    if needed <= g_ct_elem_cap:
        return
    nc: mut = g_ct_elem_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    ne := alloc(nc * 8)
    byteCopy(g_ct_elems, 0, ne, 0, g_ct_elem_cap * 8)
    g_ct_elems = ne
    g_ct_elem_cap = nc

fn ct_val_alloc(kind: int, a: int, b: int, c: int) -> int:
    if g_ct_val_count >= g_ct_val_cap:
        ct_val_grow(g_ct_val_count + 1)
    h := g_ct_val_count
    encodeField(g_ct_val_kind, h * 8, kind, littleEndianField(8))
    encodeField(g_ct_val_a, h * 8, a, littleEndianField(8))
    encodeField(g_ct_val_b, h * 8, b, littleEndianField(8))
    encodeField(g_ct_val_c, h * 8, c, littleEndianField(8))
    g_ct_val_count = h + 1
    return h

fn ct_int(v: int) -> int:
    return ct_val_alloc(CTV_INT, v, 0, 0)

fn ct_bool(v: int) -> int:
    return ct_val_alloc(CTV_BOOL, v, 0, 0)

fn ct_str(ni: int) -> int:
    return ct_val_alloc(CTV_STR, ni, 0, 0)

fn ct_unit() -> int:
    return ct_val_alloc(CTV_UNIT, 0, 0, 0)

fn ct_rec_new(tag: int) -> int:
    return ct_val_alloc(CTV_REC, g_ct_field_count, 0, tag)

fn ct_rec_put(rec: int, name_ni: int, val: int):
    if rec < 0 || ct_vkind(rec) != CTV_REC:
        return
    base: mut = decodeField(g_ct_val_a, rec * 8, signedLittleEndianField(8))
    cnt := decodeField(g_ct_val_b, rec * 8, signedLittleEndianField(8))
    // Records are a contiguous field run. A nested value (for example a list of
    // FieldInfo records) may append its own fields between two puts of the
    // parent, so relocate the parent's run when the next row is not adjacent.
    if g_ct_field_count != base + cnt:
        newbase := g_ct_field_count
        if newbase + cnt >= g_ct_field_cap:
            ct_field_grow(newbase + cnt + 1)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            encodeField(g_ct_fields, (newbase + i) * 16, decodeField(g_ct_fields, (base + i) * 16, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(g_ct_fields, (newbase + i) * 16 + 8, decodeField(g_ct_fields, (base + i) * 16 + 8, signedLittleEndianField(8)), littleEndianField(8))
            i = i + 1
        base = newbase
        encodeField(g_ct_val_a, rec * 8, base, littleEndianField(8))
    row := base + cnt
    if row >= g_ct_field_cap:
        ct_field_grow(row + 1)
    encodeField(g_ct_fields, row * 16, name_ni, littleEndianField(8))
    encodeField(g_ct_fields, row * 16 + 8, val, littleEndianField(8))
    g_ct_field_count = row + 1
    encodeField(g_ct_val_b, rec * 8, cnt + 1, littleEndianField(8))

fn ct_rec_count(rec: int) -> int:
    if rec < 0 || ct_vkind(rec) != CTV_REC:
        return 0
    return decodeField(g_ct_val_b, rec * 8, signedLittleEndianField(8))

fn ct_rec_name(rec: int, i: int) -> int:
    base := decodeField(g_ct_val_a, rec * 8, signedLittleEndianField(8))
    return decodeField(g_ct_fields, (base + i) * 16, signedLittleEndianField(8))

fn ct_rec_val(rec: int, i: int) -> int:
    base := decodeField(g_ct_val_a, rec * 8, signedLittleEndianField(8))
    return decodeField(g_ct_fields, (base + i) * 16 + 8, signedLittleEndianField(8))

fn ct_rec_get(rec: int, name_ni: int) -> int:
    if rec < 0 || ct_vkind(rec) != CTV_REC:
        return -1
    n := ct_rec_count(rec)
    i: mut = 0
    loop:
        if i >= n:
            return -1
        if ct_rec_name(rec, i) == name_ni:
            return ct_rec_val(rec, i)
        i = i + 1
    return -1

fn ct_list_new(elem_kind: int) -> int:
    return ct_val_alloc(CTV_LIST, g_ct_elem_count, 0, elem_kind)

fn ct_list_add(list: int, val: int):
    if list < 0 || ct_vkind(list) != CTV_LIST:
        return
    row := g_ct_elem_count
    if row >= g_ct_elem_cap:
        ct_elem_grow(row + 1)
    encodeField(g_ct_elems, row * 8, val, littleEndianField(8))
    g_ct_elem_count = row + 1
    cnt := decodeField(g_ct_val_b, list * 8, signedLittleEndianField(8))
    encodeField(g_ct_val_b, list * 8, cnt + 1, littleEndianField(8))

fn ct_list_count(list: int) -> int:
    if list < 0 || ct_vkind(list) != CTV_LIST:
        return 0
    return decodeField(g_ct_val_b, list * 8, signedLittleEndianField(8))

fn ct_list_get(list: int, i: int) -> int:
    base := decodeField(g_ct_val_a, list * 8, signedLittleEndianField(8))
    return decodeField(g_ct_elems, (base + i) * 8, signedLittleEndianField(8))

fn ct_vkind(h: int) -> int:
    if h < 0 || h >= g_ct_val_count:
        return -1
    return decodeField(g_ct_val_kind, h * 8, signedLittleEndianField(8))

fn ct_need_int(st: string, h: int, node: int) -> int:
    k := ct_vkind(h)
    if k == CTV_INT || k == CTV_BOOL:
        return 1
    ct_fail(st, CT_EVAL_UNSUPPORTED, 0 - (100000000 + node + 1))
    return 0

fn ct_num(h: int) -> int:
    return decodeField(g_ct_val_a, h * 8, signedLittleEndianField(8))

fn ct_render_value(h: int, depth: int) -> string:
    if h < 0:
        return "<none>"
    if depth > 8:
        return "..."
    k := ct_vkind(h)
    if k == CTV_INT || k == CTV_BOOL:
        return intStr(decodeField(g_ct_val_a, h * 8, signedLittleEndianField(8)))
    if k == CTV_STR:
        return "\"" + istr_get(decodeField(g_ct_val_a, h * 8, signedLittleEndianField(8))) + "\""
    if k == CTV_UNIT:
        return "unit"
    if k == CTV_REC:
        tag := decodeField(g_ct_val_c, h * 8, signedLittleEndianField(8))
        n := ct_rec_count(h)
        out: mut = "rec(" + intStr(tag)
        i: mut = 0
        loop:
            if i >= n:
                break
            out = out + " " + istr_get(ct_rec_name(h, i)) + "=" + ct_render_value(ct_rec_val(h, i), depth + 1)
            i = i + 1
        return out + ")"
    if k == CTV_LIST:
        n2 := ct_list_count(h)
        out2: mut = "list(" + intStr(n2) + " ["
        j: mut = 0
        loop:
            if j >= n2:
                break
            if j > 0:
                out2 = out2 + ", "
            out2 = out2 + ct_render_value(ct_list_get(h, j), depth + 1)
            j = j + 1
        return out2 + "])"
    return "<unknown-value>"

fn ct_state_value(state: int, reason: int) -> int:
    s := ct_rec_new(CT_RT_STATE)
    ct_rec_put(s, str_intern("state"), ct_int(state))
    ct_rec_put(s, str_intern("reason"), ct_int(reason))
    return s

fn ct_schema_new(tag: int, query: string) -> int:
    r := ct_rec_new(tag)
    ct_rec_put(r, str_intern("schema"), ct_int(CT_REFLECT_SCHEMA_VERSION))
    ct_rec_put(r, str_intern("query"), ct_str(str_intern(query)))
    return r

fn ct_schema_state(r: int, state: int, reason: int, partial: int):
    ct_rec_put(r, str_intern("state"), ct_int(state))
    ct_rec_put(r, str_intern("reason"), ct_int(reason))
    ct_rec_put(r, str_intern("partial"), ct_int(partial))

// Resolve a TypeOrExpr argument to a type row. Type names resolve without
// evaluation; value expressions only contribute their derived type (§17.3.1).
fn ct_reflect_ti(st: string, node: int) -> int:
    if node < 0:
        ct_fail(st, CT_EVAL_UNSUPPORTED, 0)
        return -1
    if ast_kind(node) == 0:
        mapped := ty_code_to_ti(ast_type_val(node))
        if mapped >= 0:
            return mapped
    if ast_kind(node) == EXPR_IDENT:
        ni := ast_int_val(node)
        nm := istr_get(ni)
        if streq(nm, "int") != 0:
            return TI_INT
        if streq(nm, "bool") != 0:
            return TI_BOOL
        if streq(nm, "dex") != 0:
            return TI_DEX
        if streq(nm, "string") != 0:
            return TI_STR
        if streq(nm, "char") != 0:
            return TI_CHAR
        if streq(nm, "unit") != 0:
            return TI_UNIT
        if streq(nm, "never") != 0:
            return TI_NEVER
        if streq(nm, "dyn") != 0:
            return TI_DYN
        si := find_gsym_kind(ni, SYM_TYPE)
        if si >= 0 && sym_kind(si) == SYM_TYPE:
            return sym_type(si)
        if find_struct(ni) >= 0 || find_enum(ni) >= 0 || find_iface(ni) >= 0:
            return alloc_named_type(ni)
    ti := infer_expr(node)
    return ti

fn ct_ti_name(ti: int) -> string:
    if ti == TI_INT:
        return "int"
    if ti == TI_BOOL:
        return "bool"
    if ti == TI_DEX || ti == TI_DEX_S:
        return "dex"
    if ti == TI_STR:
        return "string"
    if ti == TI_CHAR:
        return "char"
    if ti == TI_UNIT:
        return "unit"
    if ti == TI_NEVER:
        return "never"
    if ti == TI_DYN:
        return "dyn"
    k := get_type_kind(ti)
    if k == TYP_NAMED:
        return istr_get(get_type_data(ti))
    return "type"

fn ct_struct_of_ti(ti: int) -> int:
    if ti < 0:
        return -1
    k := get_type_kind(ti)
    if k == TYP_NAMED:
        return find_struct(get_type_data(ti))
    return -1

fn ct_enum_of_ti(ti: int) -> int:
    if ti < 0:
        return -1
    k := get_type_kind(ti)
    if k == TYP_NAMED:
        return find_enum(get_type_data(ti))
    return -1

fn ct_iface_of_ti(ti: int) -> int:
    if ti < 0:
        return -1
    k := get_type_kind(ti)
    if k == TYP_NAMED:
        return find_iface(get_type_data(ti))
    return -1

fn ct_reflect_type_info(st: string, node: int) -> int:
    r := ct_schema_new(CT_RT_TYPE_INFO, "typeInfo")
    ti := ct_reflect_ti(st, node)
    if ti < 0:
        ct_schema_state(r, CT_UNKNOWN, CT_RSN_TYPE_UNKNOWN, 0)
        return r
    ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    kind: mut = CT_TK_OTHER
    fc: mut = 0
    mc: mut = 0
    vc: mut = 0
    si := ct_struct_of_ti(ti)
    ei := ct_enum_of_ti(ti)
    ii := ct_iface_of_ti(ti)
    if ti == TI_INT || ti == TI_BOOL || ti == TI_DEX || ti == TI_DEX_S || ti == TI_STR || ti == TI_CHAR || ti == TI_UNIT || ti == TI_NEVER || ti == TI_DYN:
        kind = CT_TK_BASE
    else if si >= 0:
        kind = CT_TK_STRUCT
        fc = si_field_count(si)
    else if ei >= 0:
        kind = CT_TK_ENUM
        vc = ei_variant_count(ei)
    else if ii >= 0:
        kind = CT_TK_INTERFACE
        mc = decodeField(g_ifaces, ii * ESZ_IFACEINFO + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
    nm := ct_ti_name(ti)
    ct_rec_put(r, str_intern("kind"), ct_int(kind))
    ct_rec_put(r, str_intern("name"), ct_str(str_intern(nm)))
    ct_rec_put(r, str_intern("name_len"), ct_int(strlen(nm)))
    ct_rec_put(r, str_intern("field_count"), ct_int(fc))
    ct_rec_put(r, str_intern("method_count"), ct_int(mc))
    ct_rec_put(r, str_intern("variant_count"), ct_int(vc))
    ct_rec_put(r, str_intern("size"), ct_int(targetIntrospectSize(ti)))
    ct_rec_put(r, str_intern("align"), ct_int(targetIntrospectAlign(ti)))
    return r

fn ct_field_info(state: int, reason: int, name_ni: int, has: int, off: int, width: int, idx: int) -> int:
    r := ct_rec_new(CT_RT_FIELD_INFO)
    ct_rec_put(r, str_intern("schema"), ct_int(CT_REFLECT_SCHEMA_VERSION))
    ct_rec_put(r, str_intern("state"), ct_int(state))
    ct_rec_put(r, str_intern("reason"), ct_int(reason))
    ct_rec_put(r, str_intern("name"), ct_str(name_ni))
    ct_rec_put(r, str_intern("name_len"), ct_int(strlen(istr_get(name_ni))))
    ct_rec_put(r, str_intern("has"), ct_int(has))
    ct_rec_put(r, str_intern("offset"), ct_int(off))
    ct_rec_put(r, str_intern("width"), ct_int(width))
    ct_rec_put(r, str_intern("index"), ct_int(idx))
    return r

fn ct_reflect_fields(st: string, node: int) -> int:
    r := ct_schema_new(CT_RT_FIELD_LIST, "fields")
    ti := ct_reflect_ti(st, node)
    if ti < 0:
        ct_schema_state(r, CT_UNKNOWN, CT_RSN_TYPE_UNKNOWN, 0)
        return r
    si := ct_struct_of_ti(ti)
    if si < 0:
        ct_schema_state(r, CT_NOT_APPLICABLE, CT_RSN_NOT_A_STRUCT, 0)
        ct_rec_put(r, str_intern("count"), ct_int(0))
        return r
    ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    items := ct_list_new(CT_RT_FIELD_INFO)
    n := si_field_count(si)
    i: mut = 0
    loop:
        if i >= n:
            break
        fni := si_field_name(si, i)
        off := targetIntrospectFieldOffset(ti, i)
        width := targetIntrospectFieldWidth(ti, i)
        ct_list_add(items, ct_field_info(CT_KNOWN, CT_RSN_NONE, fni, 1, off, width, i))
        i = i + 1
    ct_rec_put(r, str_intern("count"), ct_int(n))
    ct_rec_put(r, str_intern("items"), items)
    return r

fn ct_reflect_field(st: string, node: int, name_ni: int) -> int:
    r := ct_schema_new(CT_RT_FIELD_INFO, "field")
    ti := ct_reflect_ti(st, node)
    if ti < 0:
        ct_schema_state(r, CT_UNKNOWN, CT_RSN_TYPE_UNKNOWN, 0)
        return r
    si := ct_struct_of_ti(ti)
    if si < 0:
        ct_schema_state(r, CT_NOT_APPLICABLE, CT_RSN_NOT_A_STRUCT, 0)
        return r
    fi: mut = -1
    i: mut = 0
    loop:
        if i >= si_field_count(si):
            break
        if si_field_name(si, i) == name_ni:
            fi = i
            break
        i = i + 1
    if fi < 0:
        ct_schema_state(r, CT_KNOWN, CT_RSN_NO_SUCH_FIELD, 0)
        ct_rec_put(r, str_intern("name"), ct_str(name_ni))
        ct_rec_put(r, str_intern("has"), ct_int(0))
        return r
    ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    ct_rec_put(r, str_intern("name"), ct_str(name_ni))
    ct_rec_put(r, str_intern("name_len"), ct_int(strlen(istr_get(name_ni))))
    ct_rec_put(r, str_intern("has"), ct_int(1))
    ct_rec_put(r, str_intern("offset"), ct_int(targetIntrospectFieldOffset(ti, fi)))
    ct_rec_put(r, str_intern("width"), ct_int(targetIntrospectFieldWidth(ti, fi)))
    ct_rec_put(r, str_intern("index"), ct_int(fi))
    return r

fn ct_reflect_has_field(st: string, node: int, name_ni: int) -> int:
    r := ct_schema_new(CT_RT_HAS_FIELD, "hasField")
    ti := ct_reflect_ti(st, node)
    if ti < 0:
        ct_schema_state(r, CT_UNKNOWN, CT_RSN_TYPE_UNKNOWN, 0)
        return r
    si := ct_struct_of_ti(ti)
    if si < 0:
        ct_schema_state(r, CT_NOT_APPLICABLE, CT_RSN_NOT_A_STRUCT, 0)
        return r
    exists: mut = 0
    i: mut = 0
    loop:
        if i >= si_field_count(si):
            break
        if si_field_name(si, i) == name_ni:
            exists = 1
            break
        i = i + 1
    ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    ct_rec_put(r, str_intern("value"), ct_bool(exists))
    return r

fn ct_decl_info(name_ni: int, kind: int) -> int:
    r := ct_rec_new(CT_RT_DECL_INFO)
    ct_rec_put(r, str_intern("schema"), ct_int(CT_REFLECT_SCHEMA_VERSION))
    ct_rec_put(r, str_intern("state"), ct_int(CT_KNOWN))
    ct_rec_put(r, str_intern("reason"), ct_int(CT_RSN_NONE))
    ct_rec_put(r, str_intern("name"), ct_str(name_ni))
    ct_rec_put(r, str_intern("name_len"), ct_int(strlen(istr_get(name_ni))))
    ct_rec_put(r, str_intern("kind"), ct_int(kind))
    return r

fn ct_decl_scan_file(items: int, fid: int):
    i: mut = 0
    loop:
        if i >= g_func_count:
            break
        fnnode := fi_ast_node(i)
        if fnnode >= 0 && fileid_of_line(ast_line(fnnode)) == fid:
            ct_list_add(items, ct_decl_info(fi_name(i), SYM_FN))
        i = i + 1
    i = 0
    loop:
        if i >= g_struct_count:
            break
        if fileid_of_line(si_decl_line(i)) == fid:
            ct_list_add(items, ct_decl_info(si_name(i), SYM_TYPE))
        i = i + 1
    i = 0
    loop:
        if i >= g_enum_count:
            break
        if fileid_of_line(ei_decl_line(i)) == fid:
            ct_list_add(items, ct_decl_info(ei_name(i), SYM_TYPE))
        i = i + 1
    i = 0
    loop:
        if i >= g_iface_count:
            break
        if fileid_of_line(decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_DECL_LINE, signedLittleEndianField(8))) == fid:
            ct_list_add(items, ct_decl_info(decodeField(g_ifaces, i * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8)), SYM_TYPE))
        i = i + 1
    i = 0
    loop:
        if i >= g_type_alias_count:
            break
        if fileid_of_line(decodeField(g_type_aliases, i * ESZ_TYPE_ALIAS + OFF_TA_LINE, signedLittleEndianField(8))) == fid:
            ct_list_add(items, ct_decl_info(decodeField(g_type_aliases, i * ESZ_TYPE_ALIAS + OFF_TA_NAME, signedLittleEndianField(8)), SYM_TYPE))
        i = i + 1

fn ct_decl_scan_lib(items: int, lid: int):
    i: mut = 0
    loop:
        if i >= lib_export_count(lid):
            break
        ct_list_add(items, ct_decl_info(lib_export_name(lid, i), lib_export_kind(lid, i)))
        i = i + 1

fn ct_reflect_decls(st: string, node: int, site: int) -> int:
    r := ct_schema_new(CT_RT_DECL_LIST, "decls")
    is_scope_ident: mut = 0
    if node >= 0:
        if ast_kind(node) == EXPR_IDENT:
            is_scope_ident = 1
    if is_scope_ident == 0:
        // S17: ScopeExpr is only the current module, an explicit module path, or
        // a declaration reference. Executable filter expressions are rejected.
        return ct_fail(st, CT_EVAL_REFLECT, 0)
    name_ni := ast_int_val(node)
    fid := fileid_of_line(ast_line(site))
    lid := lib_find(istr_get(name_ni))
    items := ct_list_new(CT_RT_DECL_INFO)
    if fid >= 0 && name_ni == fid:
        ct_decl_scan_file(items, fid)
        ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    else if lid >= 0:
        ct_decl_scan_lib(items, lid)
        ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    else:
        gsi := find_gsym_kind(name_ni, SYM_TYPE)
        found: mut = 0
        if gsi >= 0 && sym_kind(gsi) == SYM_TYPE:
            ct_list_add(items, ct_decl_info(name_ni, SYM_TYPE))
            found = 1
        fi := find_func(name_ni)
        if fi >= 0:
            ct_list_add(items, ct_decl_info(name_ni, SYM_FN))
            found = 1
        if found == 0:
            return ct_fail(st, CT_EVAL_REFLECT, 0)
        else:
            ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    ct_rec_put(r, str_intern("count"), ct_int(ct_list_count(items)))
    ct_rec_put(r, str_intern("items"), items)
    return r

fn ct_reflect_graph_info() -> int:
    r := ct_schema_new(CT_RT_GRAPH_INFO, "graphInfo")
    if g_df_node_count <= 0:
        // Check phase: HDFG is not built yet. Keep UNKNOWN, never fabricate.
        ct_schema_state(r, CT_UNKNOWN, CT_RSN_GRAPH_NOT_ESTABLISHED, 1)
        ct_rec_put(r, str_intern("nodes"), ct_state_value(CT_UNKNOWN, CT_RSN_GRAPH_NOT_ESTABLISHED))
        ct_rec_put(r, str_intern("edges"), ct_state_value(CT_UNKNOWN, CT_RSN_GRAPH_NOT_ESTABLISHED))
        ct_rec_put(r, str_intern("classification"), ct_state_value(CT_UNKNOWN, CT_RSN_GRAPH_NOT_ESTABLISHED))
        return r
    // Build phase: the graph tables exist. Node/edge/region counts are Known;
    // four-dimensional classification is only Known once the classifier ran, so
    // it stays a nested Unknown and the top-level result is Partial.
    ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 1)
    ct_rec_put(r, str_intern("nodes"), ct_int(g_df_node_count))
    ct_rec_put(r, str_intern("edges"), ct_int(g_df_edge_count))
    ct_rec_put(r, str_intern("regions"), ct_int(g_sg_count))
    ct_rec_put(r, str_intern("classification"), ct_state_value(CT_UNKNOWN, CT_RSN_GRAPH_NOT_ESTABLISHED))
    return r

fn ct_reflect_existence_info() -> int:
    r := ct_schema_new(CT_RT_EXISTENCE_INFO, "existenceInfo")
    ct_schema_state(r, CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED, 1)
    ct_rec_put(r, str_intern("recipe"), ct_state_value(CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED))
    ct_rec_put(r, str_intern("identity"), ct_state_value(CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED))
    ct_rec_put(r, str_intern("version"), ct_state_value(CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED))
    ct_rec_put(r, str_intern("authority"), ct_state_value(CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED))
    ct_rec_put(r, str_intern("location"), ct_state_value(CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED))
    ct_rec_put(r, str_intern("persistence"), ct_state_value(CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED))
    ct_rec_put(r, str_intern("replicability"), ct_state_value(CT_UNKNOWN, CT_RSN_ENTRY_NOT_ESTABLISHED))
    return r

fn ct_annotation_rec(name_ni: int, force: int, neg: int, scope: int, domain_ni: int) -> int:
    r := ct_rec_new(CT_RT_ANNOTATION_LIST + 100)
    ct_rec_put(r, str_intern("schema"), ct_int(CT_REFLECT_SCHEMA_VERSION))
    ct_rec_put(r, str_intern("state"), ct_int(CT_KNOWN))
    ct_rec_put(r, str_intern("reason"), ct_int(CT_RSN_NONE))
    ct_rec_put(r, str_intern("name"), ct_str(name_ni))
    // direction/strength: 0 PREFER, 1 AVOID, 2 REQUIRE, 3 FORBID.
    tag: mut = 0
    if force != 0:
        tag = 2
        if neg != 0:
            tag = 3
    else if neg != 0:
        tag = 1
    ct_rec_put(r, str_intern("strength"), ct_int(tag))
    ct_rec_put(r, str_intern("scope"), ct_int(scope))
    if domain_ni >= 0:
        ct_rec_put(r, str_intern("domain"), ct_str(domain_ni))
    return r

fn ct_label_domain_ni2(lbl: int) -> int:
    args := ast_c(lbl)
    if args < 0:
        return -1
    if v6_list_count(args) == 0:
        return -1
    raw := v6_list_at(args, 0)
    if raw < 0:
        return -1
    return ast_int_val(raw)

fn ct_reflect_annotations_of(st: string, node: int) -> int:
    r := ct_schema_new(CT_RT_ANNOTATION_LIST, "annotationsOf")
    fi: mut = -1
    ref_ni: mut = -1
    if node >= 0:
        if ast_kind(node) == EXPR_FNREF:
            ref_ni = ast_int_val(node)
        else if ast_kind(node) == EXPR_IDENT:
            ref_ni = ast_int_val(node)
    if ref_ni >= 0:
        fi = find_func(ref_ni)
    if fi < 0:
        ct_schema_state(r, CT_UNKNOWN, CT_RSN_ANNOTATIONS_NOT_ESTABLISHED, 1)
        ct_rec_put(r, str_intern("count"), ct_int(0))
        return r
    items := ct_list_new(CT_RT_ANNOTATION_LIST + 100)
    row: mut = -1
    i: mut = 0
    loop:
        if i >= g_fn_label_count:
            break
        if decodeField(g_fn_labels, i * 16, signedLittleEndianField(8)) == fi:
            row = i
            break
        i = i + 1
    if row >= 0:
        lbls := decodeField(g_fn_labels, i * 16 + 8, signedLittleEndianField(8))
        lst := ast_a(lbls)
        n := v6_list_count(lst)
        j: mut = 0
        loop:
            if j >= n:
                break
            lbl := v6_list_at(lst, j)
            lnm := ast_int_val(lbl)
            dom := ct_label_domain_ni2(lbl)
            ct_list_add(items, ct_annotation_rec(lnm, ast_a(lbl), ast_b(lbl), 0, dom))
            j = j + 1
    // A resolvable function with no labels is a Known empty annotation set.
    ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    ct_rec_put(r, str_intern("count"), ct_int(ct_list_count(items)))
    ct_rec_put(r, str_intern("items"), items)
    return r

fn ct_obligation_rec(kind: int, line: int, status: int) -> int:
    r := ct_rec_new(CT_RT_OBLIGATION_LIST + 100)
    ct_rec_put(r, str_intern("schema"), ct_int(CT_REFLECT_SCHEMA_VERSION))
    ct_rec_put(r, str_intern("state"), ct_int(CT_KNOWN))
    ct_rec_put(r, str_intern("reason"), ct_int(CT_RSN_NONE))
    ct_rec_put(r, str_intern("kind"), ct_int(kind))
    ct_rec_put(r, str_intern("line"), ct_int(line))
    ct_rec_put(r, str_intern("status"), ct_int(status))
    return r

fn ct_reflect_obligations_of(st: string, node: int) -> int:
    r := ct_schema_new(CT_RT_OBLIGATION_LIST, "obligationsOf")
    fi: mut = -1
    ref_ni: mut = -1
    if node >= 0:
        if ast_kind(node) == EXPR_FNREF:
            ref_ni = ast_int_val(node)
        else if ast_kind(node) == EXPR_IDENT:
            ref_ni = ast_int_val(node)
    if ref_ni >= 0:
        fi = find_func(ref_ni)
    if fi < 0:
        ct_schema_state(r, CT_UNKNOWN, CT_RSN_OBLIGATIONS_NOT_ESTABLISHED, 1)
        ct_rec_put(r, str_intern("count"), ct_int(0))
        return r
    fnode := fi_ast_node(fi)
    items := ct_list_new(CT_RT_OBLIGATION_LIST + 100)
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        if spec_fnode(i) == fnode:
            // kind: 0 #check, 1 #ensure, 2 #invariant, 3 #variant.
            ct_list_add(items, ct_obligation_rec(spec_kind(i), spec_line(i), spec_status(i)))
        i = i + 1
    ct_schema_state(r, CT_KNOWN, CT_RSN_NONE, 0)
    ct_rec_put(r, str_intern("count"), ct_int(ct_list_count(items)))
    ct_rec_put(r, str_intern("items"), items)
    return r

// `@field` / `@hasField` name argument: a string literal or a compile-time
// string value. The name is not executed against runtime state.
fn ct_reflect_name_arg(st: string, args: int) -> int:
    n2 := ct_arg_node(args, 1)
    if n2 < 0:
        ct_fail(st, CT_EVAL_UNSUPPORTED, 0)
        return -1
    if ct_eval(st, n2) == 0:
        return -1
    if ct_vkind(g_ct_value) != CTV_STR:
        ct_fail(st, CT_EVAL_UNSUPPORTED, 0)
        return -1
    return decodeField(g_ct_val_a, g_ct_value * 8, signedLittleEndianField(8))

fn ct_arg_node(first: int, idx: int) -> int:
    n: mut = first
    i: mut = 0
    loop:
        if n < 0 || i >= idx:
            break
        n = ast_b(n)
        i = i + 1
    if n < 0:
        return -1
    return ast_a(n)

fn ct_reflect_query(st: string, name: string, args: int, site: int) -> int:
    if streq(name, "typeInfo") != 0:
        g_ct_value = ct_reflect_type_info(st, ct_arg_node(args, 0))
    else if streq(name, "fields") != 0:
        g_ct_value = ct_reflect_fields(st, ct_arg_node(args, 0))
    else if streq(name, "field") != 0:
        if args < 0:
            return ct_fail(st, CT_EVAL_UNSUPPORTED, 0)
        name_ni := ct_reflect_name_arg(st, args)
        if name_ni < 0:
            return 0
        g_ct_value = ct_reflect_field(st, ct_arg_node(args, 0), name_ni)
    else if streq(name, "hasField") != 0:
        if args < 0:
            return ct_fail(st, CT_EVAL_UNSUPPORTED, 0)
        name_ni2 := ct_reflect_name_arg(st, args)
        if name_ni2 < 0:
            return 0
        g_ct_value = ct_reflect_has_field(st, ct_arg_node(args, 0), name_ni2)
    else if streq(name, "decls") != 0:
        rc_d := ct_reflect_decls(st, ct_arg_node(args, 0), site)
        if rc_d == 0:
            // The builder returns 0 on a forbidden scope (fail already set).
            if ct_get(st, CT_ST_FAIL) != 0:
                return 0
        g_ct_value = rc_d
    else if streq(name, "graphInfo") != 0:
        g_ct_value = ct_reflect_graph_info()
    else if streq(name, "existenceInfo") != 0:
        g_ct_value = ct_reflect_existence_info()
    else if streq(name, "annotationsOf") != 0:
        g_ct_value = ct_reflect_annotations_of(st, ct_arg_node(args, 0))
    else if streq(name, "obligationsOf") != 0:
        g_ct_value = ct_reflect_obligations_of(st, ct_arg_node(args, 0))
    else if streq(name, "sizeOf") != 0:
        ti := ct_reflect_ti(st, ct_arg_node(args, 0))
        if ti < 0:
            return 0
        g_ct_value = ct_int(targetIntrospectSize(ti))
    else if streq(name, "alignOf") != 0:
        ti2 := ct_reflect_ti(st, ct_arg_node(args, 0))
        if ti2 < 0:
            return 0
        g_ct_value = ct_int(targetIntrospectAlign(ti2))
    else:
        return -1
    if ct_get(st, CT_ST_FAIL) != 0:
        return 0
    return 1

// ── scalar evaluation over value handles ───────────────────────────────────
fn ct_eval_unary(st: string, node: int) -> int:
    op := ast_c(node)
    if ct_eval(st, ast_a(node)) == 0:
        return 0
    h := g_ct_value
    if ct_need_int(st, h, node) == 0:
        return 0
    v := ct_num(h)
    if op == UOP_NEG:
        g_ct_value = ct_int(0 - v)
        return 1
    if op == UOP_NOT:
        g_ct_value = ct_bool(0)
        if v == 0:
            g_ct_value = ct_bool(1)
        return 1
    return ct_fail(st, CT_EVAL_UNSUPPORTED, op)

fn ct_eval_binary(st: string, node: int) -> int:
    op := ast_c(node)
    if ct_eval(st, ast_a(node)) == 0:
        return 0
    lh := g_ct_value
    if ct_need_int(st, lh, node) == 0:
        return 0
    l := ct_num(lh)
    if ct_eval(st, ast_b(node)) == 0:
        return 0
    rh := g_ct_value
    if ct_need_int(st, rh, node) == 0:
        return 0
    r := ct_num(rh)
    res: mut = 0
    if op == OP_ADD:
        res = l + r
    else if op == OP_SUB:
        res = l - r
    else if op == OP_MUL:
        res = l * r
    else if op == OP_DIV:
        if r == 0:
            return ct_fail(st, CT_EVAL_DIVZERO, 0)
        res = l / r
    else if op == OP_MOD:
        if r == 0:
            return ct_fail(st, CT_EVAL_DIVZERO, 0)
        res = l % r
    else if op == OP_EQ:
        if l == r:
            res = 1
    else if op == OP_NE:
        if l != r:
            res = 1
    else if op == OP_LT:
        if l < r:
            res = 1
    else if op == OP_GT:
        if l > r:
            res = 1
    else if op == OP_LE:
        if l <= r:
            res = 1
    else if op == OP_GE:
        if l >= r:
            res = 1
    else if op == OP_AND:
        if l != 0:
            if r != 0:
                res = 1
    else if op == OP_OR:
        if l != 0:
            res = 1
        else if r != 0:
            res = 1
    else:
        return ct_fail(st, CT_EVAL_UNSUPPORTED, op)
    if op == OP_EQ || op == OP_NE || op == OP_LT || op == OP_GT || op == OP_LE || op == OP_GE || op == OP_AND || op == OP_OR:
        g_ct_value = ct_bool(res)
    else:
        g_ct_value = ct_int(res)
    return 1

fn ct_eval_if(st: string, node: int) -> int:
    if ct_eval(st, ast_a(node)) == 0:
        return 0
    if ct_need_int(st, g_ct_value, node) == 0:
        return 0
    cond := ct_num(g_ct_value)
    branch: mut = ast_c(node)
    if cond != 0:
        branch = ast_b(node)
    if branch < 0:
        g_ct_value = ct_unit()
        return 1
    return ct_eval(st, branch)

fn ct_eval_function_body(st: string, body: int) -> int:
    if body < 0:
        return ct_fail(st, CT_EVAL_NO_VALUE, 0)
    if ast_kind(body) == EXPR_BLOCK:
        if ct_eval_block(st, body) == 0:
            return 0
        if ct_get(st, CT_ST_RETURNED) == 0:
            return ct_fail(st, CT_EVAL_NO_VALUE, 0)
        return 1
    return ct_eval(st, body)

fn ct_eval_block(st: string, blk: int) -> int:
    saved := ct_get(st, CT_ST_ENV_COUNT)
    start := ast_a(blk)
    count := ast_b(blk)
    i: mut = 0
    loop:
        if i >= count:
            break
        sn := decodeField(g_block_stmts, (start + i) * 8, signedLittleEndianField(8))
        k := ast_kind(sn)
        if k == EXPR_LET:
            if ast_c(sn) < 0:
                ct_set(st, CT_ST_ENV_COUNT, saved)
                return ct_fail(st, CT_EVAL_UNSUPPORTED, k)
            if ct_eval(st, ast_c(sn)) == 0:
                ct_set(st, CT_ST_ENV_COUNT, saved)
                return 0
            ct_env_push(st, ast_a(sn), g_ct_value)
        else if k == EXPR_RETURN:
            if ast_a(sn) >= 0:
                if ct_eval(st, ast_a(sn)) == 0:
                    ct_set(st, CT_ST_ENV_COUNT, saved)
                    return 0
            else:
                g_ct_value = ct_unit()
            ct_set(st, CT_ST_RETURNED, 1)
            ct_set(st, CT_ST_ENV_COUNT, saved)
            return 1
        else:
            if ct_eval(st, sn) == 0:
                ct_set(st, CT_ST_ENV_COUNT, saved)
                return 0
            if ct_get(st, CT_ST_RETURNED) != 0:
                ct_set(st, CT_ST_ENV_COUNT, saved)
                return 1
        i = i + 1
    ct_set(st, CT_ST_ENV_COUNT, saved)
    return 1

fn ct_find_callee(node: int, name_ni: int) -> int:
    link := ast_data(node)
    if link >= 0:
        i: mut = 0
        loop:
            if i >= g_func_count:
                break
            // `ast_data` is 0 until the checker records the resolved link; 0 can
            // also be a valid interned-name index, so require the declaration
            // name to agree before trusting the link. Without this guard an
            // un-inferred recursive call could resolve to the first interned
            // function instead of its lexical target.
            if func_link(i) == link:
                if fi_name(i) == name_ni:
                    return i
            i = i + 1
    found: mut = -1
    count: mut = 0
    j: mut = 0
    loop:
        if j >= g_func_count:
            break
        if fi_name(j) == name_ni && func_visible(j) != 0:
            found = j
            count = count + 1
        j = j + 1
    if count == 1:
        return found
    if count > 1:
        return -2
    return -1

fn ct_eval_call(st: string, node: int) -> int:
    if ast_type_val(node) == CALL_FLAG_FNVAL:
        return ct_fail(st, CT_EVAL_UNSUPPORTED, EXPR_CALL)
    func_node := ast_a(node)
    if func_node < 0:
        return ct_fail(st, CT_EVAL_UNSUPPORTED, EXPR_CALL)
    fk := ast_kind(func_node)
    if fk == EXPR_AT:
        nm := istr_get(ast_a(func_node))
        // The argument list lives on the call node. The checker also copies it
        // to the callee during ordinary inference, but the evaluator can run
        // before that copy (for example in a top-level `@comptime:` declaration).
        rc := ct_reflect_query(st, nm, ast_b(node), node)
        if rc >= 0:
            return rc
        if streq(nm, "comptime") != 0:
            a := ast_b(node)
            if a < 0:
                return ct_fail(st, CT_EVAL_UNSUPPORTED, fk)
            return ct_eval(st, ast_a(a))
        return ct_fail(st, CT_EVAL_IO, fk)
    if fk != EXPR_IDENT:
        return ct_fail(st, CT_EVAL_UNSUPPORTED, fk)
    name_ni := ast_int_val(func_node)
    fi := ct_find_callee(node, name_ni)
    if fi < 0:
        // `inspect(value)` is the compile-time inspection action used by the
        // §17 examples. It prints the canonical schema text and has no runtime
        // effect; a user-defined `inspect` takes priority (found above).
        if fi == -1 && streq(istr_get(name_ni), "inspect") != 0:
            if ast_c(node) != 1:
                return ct_fail(st, CT_EVAL_UNSUPPORTED, name_ni)
            an := ast_b(node)
            if an < 0:
                return ct_fail(st, CT_EVAL_UNSUPPORTED, name_ni)
            if ct_eval(st, ast_a(an)) == 0:
                return 0
            println("[comptime] inspect " + ct_render_value(g_ct_value, 0))
            g_ct_value = ct_unit()
            return 1
        if fi == -2:
            return ct_fail(st, CT_EVAL_UNSUPPORTED, name_ni)
        return ct_fail(st, CT_EVAL_EXTERN, name_ni)
    fnnode := fi_ast_node(fi)
    if fnnode < 0:
        return ct_fail(st, CT_EVAL_UNSUPPORTED, EXPR_CALL)
    if ast_kind(fnnode) != EXPR_FN:
        return ct_fail(st, CT_EVAL_EXTERN, name_ni)
    if fi_generic_count(fi) > 0:
        return ct_fail(st, CT_EVAL_UNSUPPORTED, name_ni)
    pc := ast_c(fnnode)
    if pc != ast_c(node):
        return ct_fail(st, CT_EVAL_UNSUPPORTED, name_ni)
    if g_ct_trace != 0:
        println("[ct] call " + istr_get(name_ni) + " fi=" + intStr(fi) + " pc=" + intStr(pc) + " line=" + intStr(ast_line(node)))
    d := ct_get(st, CT_ST_DEPTH)
    depth_limit := ct_get(st, CT_ST_DEPTH_INIT)
    if depth_limit > 0:
        if d >= depth_limit:
            return ct_fail(st, CT_EVAL_DEPTH, name_ni)
    ct_set(st, CT_ST_DEPTH, d + 1)
    saved := ct_get(st, CT_ST_ENV_COUNT)
    pn: mut = ast_b(fnnode)
    an: mut = ast_b(node)
    pi: mut = 0
    loop:
        if pi >= pc:
            break
        if an < 0:
            ct_set(st, CT_ST_ENV_COUNT, saved)
            ct_set(st, CT_ST_DEPTH, d)
            return ct_fail(st, CT_EVAL_UNSUPPORTED, name_ni)
        if ct_eval(st, ast_a(an)) == 0:
            ct_set(st, CT_ST_ENV_COUNT, saved)
            ct_set(st, CT_ST_DEPTH, d)
            return 0
        ct_env_push(st, ast_a(pn), g_ct_value)
        pn = pn + 1
        an = ast_b(an)
        pi = pi + 1
    body := ast_data(fnnode)
    ct_set(st, CT_ST_RETURNED, 0)
    ok := ct_eval_function_body(st, body)
    if ok == 0:
        if g_ct_trace != 0:
            println("[ct] fail in " + istr_get(name_ni))
        ct_set(st, CT_ST_ENV_COUNT, saved)
        ct_set(st, CT_ST_DEPTH, d)
        return 0
    val := g_ct_value
    ct_set(st, CT_ST_RETURNED, 0)
    ct_set(st, CT_ST_ENV_COUNT, saved)
    ct_set(st, CT_ST_DEPTH, d)
    g_ct_value = val
    return 1

fn ct_eval(st: string, node: int) -> int:
    if node < 0:
        g_ct_value = ct_unit()
        return 1
    if ct_tick(st) == 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_INT:
        g_ct_value = ct_int(ast_int_val(node))
        return 1
    if k == EXPR_BOOL:
        g_ct_value = ct_bool(ast_int_val(node))
        return 1
    if k == EXPR_STRING:
        g_ct_value = ct_str(ast_int_val(node))
        return 1
    if k == EXPR_NONE:
        if ast_a(node) >= 0 && ast_a(node) != node:
            return ct_eval(st, ast_a(node))
        g_ct_value = ct_unit()
        return 1
    if k == EXPR_UNARY:
        return ct_eval_unary(st, node)
    if k == EXPR_BINARY:
        return ct_eval_binary(st, node)
    if k == EXPR_IDENT:
        return ct_env_lookup(st, ast_int_val(node))
    if k == EXPR_CALL:
        return ct_eval_call(st, node)
    if k == EXPR_IF:
        return ct_eval_if(st, node)
    if k == EXPR_BLOCK:
        return ct_eval_block(st, node)
    if k == EXPR_COMPTIME_BLOCK:
        return ct_eval(st, ast_a(node))
    if k == EXPR_STMT:
        return ct_eval(st, ast_a(node))
    if k == EXPR_LET:
        if ast_c(node) < 0:
            return ct_fail(st, CT_EVAL_UNSUPPORTED, k)
        if ct_eval(st, ast_c(node)) == 0:
            return 0
        ct_env_push(st, ast_a(node), g_ct_value)
        return 1
    if k == EXPR_RETURN:
        if ast_a(node) >= 0:
            if ct_eval(st, ast_a(node)) == 0:
                return 0
        else:
            g_ct_value = ct_unit()
        ct_set(st, CT_ST_RETURNED, 1)
        return 1
    if k == EXPR_AT:
        nm := istr_get(ast_a(node))
        rc := ct_reflect_query(st, nm, ast_b(node), node)
        if rc >= 0:
            return rc
        if streq(nm, "comptime") != 0:
            args := ast_b(node)
            if args < 0:
                return ct_fail(st, CT_EVAL_UNSUPPORTED, k)
            return ct_eval(st, ast_a(args))
        return ct_fail(st, CT_EVAL_UNSUPPORTED, k)
    if k == EXPR_FIELD:
        if ct_eval(st, ast_a(node)) == 0:
            return 0
        obj := g_ct_value
        if ct_vkind(obj) != CTV_REC:
            return ct_fail(st, CT_EVAL_UNSUPPORTED, k)
        child := ct_rec_get(obj, ast_int_val(node))
        if child < 0:
            return ct_fail(st, CT_EVAL_UNSUPPORTED, ast_int_val(node))
        g_ct_value = child
        return 1
    if k == EXPR_COMPTIME_FN:
        gen_activate(ast_a(node))
        g_ct_value = ct_unit()
        return 1
    if k == EXPR_COMPTIME_ENUM:
        gen_activate_enum(ast_a(node))
        g_ct_value = ct_unit()
        return 1
    if k == EXPR_COMPTIME_TYPE:
        gen_activate_type(ast_data(node), ast_a(node))
        g_ct_value = ct_unit()
        return 1
    if k == EXPR_COMPTIME_IFACE:
        gen_activate_type(2, ast_a(node))
        g_ct_value = ct_unit()
        return 1
    if k == EXPR_COMPTIME_IMPL:
        start_i := ast_a(node)
        cnt_i := ast_b(node)
        grow_gen_impl_bits(1)
        jj: mut = 0
        loop:
            if jj >= cnt_i:
                break
            gen_activate(start_i + jj)
            if start_i + jj >= 0 && start_i + jj < g_func_count + 64:
                encodeField(g_gen_impl_bits, (start_i + jj) * 8, 1, littleEndianField(8))
            jj = jj + 1
        g_ct_value = ct_unit()
        return 1
    if k == EXPR_ASSIGN:
        return ct_fail(st, CT_EVAL_MUTATION, k)
    if k == EXPR_UNSAFE || k == EXPR_GO || k == EXPR_AWAIT || k == EXPR_YIELD || k == EXPR_TRY || k == EXPR_FLOW:
        return ct_fail(st, CT_EVAL_IO, k)
    // Encode the AST node into the detail slot so the CT01 message can point at
    // the source position of the unsupported construct (negative = encoded).
    return ct_fail(st, CT_EVAL_UNSUPPORTED, 0 - (k * 100000000 + node + 1))

fn ct_reason_text(code: int, detail: int) -> string:
    if code == CT_EVAL_FUEL:
        return "compile-time fuel exhausted"
    if code == CT_EVAL_DEPTH:
        return "compile-time call depth exceeded"
    if code == CT_EVAL_EXTERN:
        return "'" + istr_get(detail) + "' is an external/FFI boundary; it is not a compile-time input"
    if code == CT_EVAL_STATE:
        return "'" + istr_get(detail) + "' is runtime state, not a compile-time binding"
    if code == CT_EVAL_MUTATION:
        return "mutation is not allowed in the deterministic compile-time subset"
    if code == CT_EVAL_IO:
        return "I/O, unsafe, concurrency and address operations are not allowed in the deterministic compile-time subset"
    if code == CT_EVAL_DIVZERO:
        return "division by zero during compile-time evaluation"
    if code == CT_EVAL_NO_VALUE:
        return "the function body produced no value (a statement-position body must use `return`)"
    if code == CT_EVAL_UNSUPPORTED:
        if detail < 0:
            enc := 0 - detail - 1
            kind := enc / 100000000
            node := enc % 100000000
            ln := ast_line(node)
            fid := fileid_of_line(ln)
            where: mut = ""
            if fid >= 0:
                where = " file=" + istr_get(fid)
            return "unsupported construct in the deterministic compile-time subset (node kind " + intStr(kind) + " at " + intStr(ln) + ":" + intStr(ast_col(node)) + where + ")"
    return "unsupported construct in the deterministic compile-time subset (node kind " + intStr(detail) + ")"

fn ct_report_failure(st: string, site: int, what: string):
    code := ct_get(st, CT_ST_FAIL)
    detail := ct_get(st, CT_ST_DETAIL)
    if code == CT_EVAL_FUEL:
        init := ct_get(st, CT_ST_FUEL_INIT)
        left := ct_get(st, CT_ST_BUDGET)
        used: mut = init - left
        if used < 0:
            used = init
        via: mut = ""
        if detail > 0:
            via = " while evaluating '" + istr_get(detail) + "'"
        check_error(EC_CT_BUDGET, what + ": compile-time fuel used " + intStr(used) + " of " + intStr(init) + " steps" + via + " (limit is a resource policy; use --comptime-fuel=N or --comptime-fuel=unbounded to change it)", ast_line(site), ast_col(site))
        return
    if code == CT_EVAL_REFLECT:
        check_error(EC_CT_REFLECT, what + ": invalid reflection query (scope must be the current module, an explicit module path, or a declaration reference)", ast_line(site), ast_col(site))
        return
    if code == CT_EVAL_DEPTH:
        init2 := ct_get(st, CT_ST_DEPTH_INIT)
        via2: mut = ""
        if detail > 0:
            via2 = " while calling '" + istr_get(detail) + "'"
        check_error(EC_CT_BUDGET, what + ": compile-time call depth exceeded " + intStr(init2) + " frames" + via2 + " (raise with --comptime-max-depth=N)", ast_line(site), ast_col(site))
        return
    ec: mut = EC_CT_NOT_EVALUABLE
    if code == CT_EVAL_EXTERN || code == CT_EVAL_STATE || code == CT_EVAL_MUTATION || code == CT_EVAL_IO:
        ec = EC_CT_FORBIDDEN
    check_error(ec, what + ": " + ct_reason_text(code, detail), ast_line(site), ast_col(site))

// `@comptime(expr)`: evaluate first (reflection queries and projections on
// schema values are not expressible through the ordinary type checker), then
// fall back to normal checking only for diagnostics. Failure is still a CT0x
// diagnostic, never runtime execution.
fn infer_comptime_call(node: int, first_arg: int, arg_count: int) -> int:
    if first_arg < 0 || arg_count != 1:
        check_error(EC_CT_NOT_EVALUABLE, "@comptime requires exactly one expression", ast_line(node), ast_col(node))
        return ti_error()
    inner := ast_a(first_arg)
    st := ct_state_new()
    ct_plan_budget(st, inner)
    rc0 := ct_eval(st, inner)
    if rc0 != 0:
        h := g_ct_value
        k := ct_vkind(h)
        if k == CTV_INT || k == CTV_BOOL:
            ast_set_kind(node, EXPR_INT)
            if k == CTV_BOOL:
                ast_set_kind(node, EXPR_BOOL)
            ast_set_a(node, 0)
            ast_set_b(node, 0)
            ast_set_c(node, 0)
            ast_set_int_val(node, ct_num(h))
            ast_set_data(node, 0)
            ast_set_type_val(node, TI_INT)
            if k == CTV_BOOL:
                ast_set_type_val(node, TI_BOOL)
                return TI_BOOL
            return TI_INT
        if k == CTV_UNIT:
            ast_set_kind(node, EXPR_NONE)
            ast_set_a(node, -1)
            ast_set_b(node, 0)
            ast_set_c(node, 0)
            ast_set_int_val(node, 0)
            ast_set_data(node, 0)
            ast_set_type_val(node, TI_UNIT)
            return TI_UNIT
        check_error(EC_CT_REFLECT, "@comptime produced a reflection value; project a scalar field or call inspect()", ast_line(node), ast_col(node))
        return ti_error()
    fail0 := ct_get(st, CT_ST_FAIL)
    // Resource, boundary and reflection-scope failures are hard CT diagnostics;
    // report them without running the ordinary checker (that would add a second,
    // misleading diagnostic for a construct the evaluator owns).
    if fail0 != 0 && fail0 != CT_EVAL_UNSUPPORTED:
        ct_report_failure(st, node, "@comptime cannot be evaluated at compile time")
        return ti_error()
    ti := infer_expr(inner)
    if ti == ti_error():
        return ti
    // UNSUPPORTED is retried once after type information, because the ordinary
    // checker may resolve a construct (for example a value expression's type).
    if fail0 != CT_EVAL_UNSUPPORTED:
        ct_report_failure(st, node, "@comptime cannot be evaluated at compile time")
        return ti_error()
    if ti != TI_INT && ti != TI_BOOL && ti != TI_UNIT:
        check_error(EC_CT_NOT_EVALUABLE, "@comptime expression must produce int, bool or unit in the deterministic compile-time subset", ast_line(node), ast_col(node))
        return ti_error()
    st2 := ct_state_new()
    ct_plan_budget(st2, inner)
    if ct_eval(st2, inner) == 0:
        ct_report_failure(st2, node, "@comptime cannot be evaluated at compile time")
        return ti_error()
    h2 := g_ct_value
    k2 := ct_vkind(h2)
    if k2 == CTV_INT || k2 == CTV_BOOL:
        ast_set_kind(node, EXPR_INT)
        if k2 == CTV_BOOL:
            ast_set_kind(node, EXPR_BOOL)
        ast_set_a(node, 0)
        ast_set_b(node, 0)
        ast_set_c(node, 0)
        ast_set_int_val(node, ct_num(h2))
        ast_set_data(node, 0)
        ast_set_type_val(node, TI_INT)
        if k2 == CTV_BOOL:
            ast_set_type_val(node, TI_BOOL)
            return TI_BOOL
        return TI_INT
    ast_set_kind(node, EXPR_NONE)
    ast_set_a(node, -1)
    ast_set_b(node, 0)
    ast_set_c(node, 0)
    ast_set_int_val(node, 0)
    ast_set_data(node, 0)
    ast_set_type_val(node, TI_UNIT)
    return TI_UNIT

fn infer_comptime_block(node: int) -> int:
    body := ast_a(node)
    if ct_has_gen_marker(body) != 0:
        check_error(EC_CT_GENERATED, "declaration generation is only allowed in a top-level `@comptime:` region", ast_line(node), ast_col(node))
        return ti_error()
    st := ct_state_new()
    ct_plan_budget(st, body)
    g_ct_value = ct_unit()
    if ct_eval(st, body) == 0:
        ct_report_failure(st, node, "@comptime block cannot be evaluated at compile time")
        return ti_error()
    h := g_ct_value
    k := ct_vkind(h)
    if ct_get(st, CT_ST_RETURNED) != 0 || k == CTV_UNIT:
        ast_set_kind(node, EXPR_NONE)
        ast_set_a(node, -1)
        ast_set_b(node, 0)
        ast_set_c(node, 0)
        ast_set_int_val(node, 0)
        ast_set_data(node, 0)
        ast_set_type_val(node, TI_UNIT)
        return TI_UNIT
    if k == CTV_INT || k == CTV_BOOL:
        ast_set_kind(node, EXPR_INT)
        if k == CTV_BOOL:
            ast_set_kind(node, EXPR_BOOL)
        ast_set_a(node, 0)
        ast_set_b(node, 0)
        ast_set_c(node, 0)
        ast_set_int_val(node, ct_num(h))
        ast_set_data(node, 0)
        ast_set_type_val(node, TI_INT)
        if k == CTV_BOOL:
            ast_set_type_val(node, TI_BOOL)
            return TI_BOOL
        return TI_INT
    check_error(EC_CT_REFLECT, "@comptime block produced a reflection value; project a scalar field or call inspect()", ast_line(node), ast_col(node))
    return ti_error()

fn ct_exec_comptime_decl(node: int):
    st := ct_state_new()
    ct_plan_budget(st, ast_a(node))
    g_ct_value = ct_unit()
    if ct_eval(st, ast_a(node)) == 0:
        ct_report_failure(st, node, "@comptime declaration cannot be evaluated at compile time")

fn chan_local_mark(name_ni: int):
    if g_chan_local_alloc == 0:
        g_chan_local_names = alloc(512 * 8)
        g_chan_local_alloc = 1
    if g_chan_local_count < 512:
        encodeField(g_chan_local_names, g_chan_local_count * 8, name_ni, littleEndianField(8))
        g_chan_local_count = g_chan_local_count + 1

fn chan_local_is(name_ni: int) -> int:
    i: mut = 0
    loop:
        if i >= g_chan_local_count:
            return 0
        if decodeField(g_chan_local_names, i * 8, signedLittleEndianField(8)) == name_ni:
            return 1
        i = i + 1
    return 0

fn infer_expr(node: int) -> int:
    if node < 0:
        return TI_UNIT

    // M4 batch 2: `@comptime:` block in statement/expression position. The
    // checker executes it and rewrites the node to a literal or a unit no-op;
    // IR generation never sees the block body.
    if ast_kind(node) == EXPR_COMPTIME_BLOCK:
        return infer_comptime_block(node)

    // 字面量定型 -> 本质条目表查表（唯一真源 = iface_registry.cr 的 lit_code 列）。
    // 改动前 = 本处 5 条内联 if（`return TI_INT/TI_DEX/TI_STR/TI_BOOL/TI_CHAR`，计划时点
    // checker.cr:1892-1897 -> 现址 :1896-1901，偏移 +4）逐格转录进表；5 个 kind 的判断
    // 顺序与短路行为逐字保持，EXPR_NONE 转发行仍夹在 EXPR_INT 与 EXPR_DEX 之间，
    // 不得重排、不得合并成先取 kind 再查的循环（那会改短路路径）。
    if ast_kind(node) == EXPR_INT:
        return iface_lit_ti(EXPR_INT)
    if ast_kind(node) == EXPR_BIGINT:
        return TI_INT
    if ast_kind(node) == EXPR_NONE && ast_a(node) >= 0 && ast_a(node) != node:
        return infer_expr(ast_a(node))
    if ast_kind(node) == EXPR_DEX:
        return iface_lit_ti(EXPR_DEX)
    if ast_kind(node) == EXPR_STRING:
        return iface_lit_ti(EXPR_STRING)
    if ast_kind(node) == EXPR_BOOL:
        return iface_lit_ti(EXPR_BOOL)
    if ast_kind(node) == EXPR_CHAR:
        return iface_lit_ti(EXPR_CHAR)

    if ast_kind(node) == EXPR_FNREF:
        return fnval_type_of_ref(node)
    if ast_kind(node) == EXPR_LAMBDA:
        if ast_int_val(node) == 0:
            fi := make_lambda_func(node, -1, node)
            if fi < 0:
                return ti_error()
            ast_set_int_val(node, fi + 1)
        fi := ast_int_val(node) - 1
        if closure_cap_count_of(fi) > 0:
            sig := closure_user_sig(fi)
            if sig < 0:
                return ti_error()
            return sig
        return fn_sig_of_func(fi)
    if ast_kind(node) == EXPR_COMPOSE:
        check_error(EC_TF_ARG_TYPE, "Function composition must be bound to a function alias before use", ast_line(node), ast_col(node))
        return ti_error()

    if ast_kind(node) == EXPR_QUANT:
        // forall(i: T): P / exists(i: T): P. The bound variable is a scoped
        // local while the body is checked. Instantiation/witness search is not
        // implemented yet; the proposition stays yellow.
        push_scope()
        bty := res_type_node(ast_b(node))
        def_sym(ast_a(node), SYM_LOCAL, bty, -1)
        bt := infer_expr(ast_c(node))
        pop_scope()
        if bt != TI_BOOL:
            check_error(EC_V_NOT_BOOL, "quantifier body must be bool", ast_line(node), ast_col(node))
            return ti_error()
        return TI_BOOL

    if ast_kind(node) == EXPR_OLD:
        // Entry-value semantics are not evaluated yet; the VC keeps the inner
        // expression text and the type of the current-state expression.
        return infer_expr(ast_a(node))

    if ast_kind(node) == EXPR_SPEC_MATCH:
        // `match result:` completion-state split (§13.1). Only #ensure binds
        // `result`; the Ok arm's payload has the declared return type and the
        // Err payload is dyn until error-payload types are tracked. The current
        // obligation is the conjunction of both arms; path-sensitive VC splitting
        // is later M3 work.
        if g_spec_result_active == 0:
            check_error(EC_V_RESULT_CTX, "'match result' is only valid in '#ensure'", ast_line(node), ast_col(node))
            return ti_error()
        ri := find_sym(str_intern("result"))
        if ri < 0:
            check_error(EC_V_RESULT_CTX, "'result' is not bound in this postcondition", ast_line(node), ast_col(node))
            return ti_error()
        ok_ti := sym_type(ri)
        push_scope()
        def_sym(ast_c(node), SYM_LOCAL, ok_ti, -1)
        def_sym(ast_int_val(node), SYM_LOCAL, TI_DYN, -1)
        ot := infer_expr(ast_a(node))
        et := infer_expr(ast_b(node))
        pop_scope()
        if ot != TI_BOOL || et != TI_BOOL:
            check_error(EC_V_NOT_BOOL, "result match arms must be bool", ast_line(node), ast_col(node))
            return ti_error()
        return TI_BOOL

    if ast_kind(node) == EXPR_IDENT:
        name_idx := ast_int_val(node)
        // Borrow check: can't use variable while it's borrowed
        if !check_use(name_idx):
            name := istr_get(name_idx)
            check_error(EC_B_USE_WHILE_BORROWED, "Cannot use '" + name + "' while it is borrowed", ast_line(node), ast_col(node))
        si := find_sym(name_idx)
        if si >= 0:
            if (sym_kind(si) == SYM_LOCAL || sym_kind(si) == SYM_PARAM) && is_fn_ti(sym_type(si)):
                fnuse_mark(si, 8)
            if sym_kind(si) == SYM_FN_ALIAS:
                check_error(EC_TF_ARG_TYPE, "Function alias '" + istr_get(name_idx) + "' cannot be used as a value; call it or compose it with '>|'", ast_line(node), ast_col(node))
                return ti_error()
            if g_lambda_capture_active != 0 && (sym_kind(si) == SYM_LOCAL || sym_kind(si) == SYM_PARAM) && !lambda_param_allowed(name_idx):
                if g_capture_record != 0:
                    // Symbols introduced inside the lambda probe scope (body
                    // locals) are not captures; only bindings that existed
                    // before the lambda scope are.
                    if si < g_lambda_outer_sym_count:
                        lambda_cap_add(name_idx, sym_type(si), sym_mut_field(si))
                    return sym_type(si)
                check_error(EC_TF_ARG_TYPE, "Lambda/graph composition cannot capture local '" + istr_get(name_idx) + "'", ast_line(node), ast_col(node))
                return ti_error()
            return sym_type(si)
        name := istr_get(name_idx)
        check_error(EC_N_UNDEFINED, "Undefined name '" + name + "'", ast_line(node), ast_col(node))
        return ti_error()
    if ast_kind(node) == EXPR_INTERP_HOLE:
        // 字符串插值洞：就地改写本节点为带类型转换的表达式，父节点只存索引
        // 因此无需父指针（扁平 AST 的天然便利）。转换表（维护者签字）：string 恒等 · int->`intStr` ·
        // char->chr，bool->if b {"true"} else {"false"}，不经过 int，保持 bool 不隐式转 int；
        // 其它类型（含 dex 两形态）报 P028 并终止编译（fail-closed；dex 见下方说明）。洞表达式由 parser
        // 末尾统一解析到 a 槽；解析失败（a<0），因此退化为空串（错误已由 parser 报过，不级联）。
        inner: mut = ast_a(node)
        if inner < 0 || inner == node:
            ast_set_kind(node, EXPR_STRING)
            ast_set_a(node, 0)
            ast_set_b(node, 0)
            ast_set_c(node, 0)
            ast_set_data(node, str_intern(""))
            ast_set_type_val(node, TY_STRING)
            return TI_STR
        hti := infer_expr(inner)
        // 两条约束：
        //  1. bool 洞不合成 if 表达式：分支需要 EXPR_BLOCK，且 rc=139，因此改走 stdlib
        //   boolStr(b)（fmt.cr），不经过 int，返回 "true" 或 "false"。
        //  2. char 暂不放开（见下方 P028 注）：签名表原写 char->chr，但 char 的运行期值是
        //   字符串（`ir_gen` EXPR_CHAR 发串常量），`chr(char)` 把串指针当码点，因此输出空；改走恒等则
        //   触发预存缺口 `string + char` = rc=139（`"c=" + ch` 独立复现），因此须先修那条，属另案。
        if hti == TI_STR:
            // 恒等：把本节点改写成内层表达式的字段副本（父只存索引，因此副本即等价）
            ast_set_kind(node, ast_kind(inner))
            ast_set_a(node, ast_a(inner))
            ast_set_b(node, ast_b(inner))
            ast_set_c(node, ast_c(inner))
            ast_set_int_val(node, ast_int_val(inner))
            ast_set_type_val(node, ast_type_val(inner))
            ast_set_data(node, ast_data(inner))
            return infer_expr(node)
        if hti == TI_BOOL:
            return interp_bool_node(node, inner)
        if hti == TI_INT:
            cname := "intStr"
            callee := alloc_node(EXPR_IDENT, 0, 0, 0, str_intern(cname), 0, 0, ast_lo(node), ast_hi(node))
            wrapper := alloc_node(EXPR_NONE, inner, -1, 0, 0, 0, 0, ast_lo(node), ast_hi(node))
            ast_set_kind(node, EXPR_CALL)
            ast_set_a(node, callee)
            ast_set_b(node, wrapper)
            ast_set_c(node, 1)
            ast_set_data(node, -1)
            ast_set_type_val(node, TY_STRING)
            return TI_STR
        // 不可插值类型（当前 fail-closed）：
        //  · `dex`（TI_DEX / TI_DEX_S）：本仓 dex 有 bits 与 scaled 两表示，`dex_str` 只按其一工作，因此不猜；
        //  · char：运行期值虽然是字符串，但 string + char 会 rc=139（"c=" + ch 可独立复现），
        //   洞路径会踩同一个问题，因此暂不放开；
        //  · 其它（struct/enum/optional/array/函数…）本就不该插值。
        check_error(EC_P_INTERP_TYPE, "string interpolation supports string/int/bool here; for dex/char or other types convert explicitly (dex: intStr(@raw_int(d)); char: pre-existing 'string + char' defect, separately registered)", ast_line(node), ast_col(node))
        ast_set_kind(node, EXPR_STRING)
        ast_set_a(node, 0)
        ast_set_b(node, 0)
        ast_set_c(node, 0)
        ast_set_data(node, str_intern(""))
        ast_set_type_val(node, TY_STRING)
        return TI_STR

    if ast_kind(node) == EXPR_NONE:
        // Wrapper node in struct literal: forward to inner expression
        if ast_a(node) >= 0 && ast_a(node) != node:
            return infer_expr(ast_a(node))
        return TI_UNIT

    if ast_kind(node) == EXPR_BINARY:
        left := ast_a(node)
        right := ast_b(node)
        op := ast_c(node)
        // `EXPR_BINARY + OP_ASSIGN` 分支已删（站点 6 随之退役，
        // 其挂点在本分支内）。不可达三种情形证明：1 `tok2op`（parser.cr）不产 OP_ASSIGN；
        // 2 `T_EQ` -> `EXPR_ASSIGN`（parser.cr）；3 `+=` 族显式构造 `EXPR_ASSIGN` 包裹的
        // `EXPR_BINARY` 且 op ∈ {ADD,SUB,MUL,DIV}，因此全仓无生产者（含 opt/pass 路径）。
        // 实证：全语料 shadow 站点直方图 `assign-binary=0`（32988 次判定）。赋值判定点
        // = 站点 8（EXPR_ASSIGN，见 infer_expr 的 EXPR_ASSIGN 分支），逐字保留。
        lt := infer_expr(left)
        rt := infer_expr(right)
        if op == OP_ADD || op == OP_SUB || op == OP_MUL || op == OP_DIV || op == OP_MOD:
            // String concatenation for OP_ADD
            if op == OP_ADD && (lt == TI_STR || rt == TI_STR):
                return TI_STR
            // 指针算术接受 TYP_REF，结果保持操作数 kind：REF 进 REF 出。如果把结果降级成
            // PTR，引用性会在算术后丢失且不报错。
            // Pointer arithmetic: *T + n or n + *T -> *T（PTR/REF 皆可，结果随左/右操作数）
            if (op == OP_ADD || op == OP_SUB) && ((get_type_kind(lt) == TYP_PTR || get_type_kind(lt) == TYP_REF) && rt == TI_INT):
                return lt  // return the address type unchanged（PTR 进 PTR 出 · REF 进 REF 出）
            if (op == OP_ADD || op == OP_SUB) && (lt == TI_INT && (get_type_kind(rt) == TYP_PTR || get_type_kind(rt) == TYP_REF)):
                return rt
            // Pointer difference: *T - *T -> int（PTR/REF 皆可；两侧不必同 kind，与既有宽松范围一致）
            if op == OP_SUB && (get_type_kind(lt) == TYP_PTR || get_type_kind(lt) == TYP_REF) && (get_type_kind(rt) == TYP_PTR || get_type_kind(rt) == TYP_REF):
                return TI_INT
            // 算术运算检查使用 ANY 检查：至少一侧许可即通过，与改动前的 && 形状等价。
            // 表的 ADD..MOD 格只含 int 和 dex；PTR、STRING 由早退分支的结果规则处理，不进本检查。
            // 负控：*T + *T 和 "a" - "b" 仍报 TB01。
            if iface_permits(iface_kind_of(lt), op) == 0 && iface_permits(iface_kind_of(rt), op) == 0:
                check_error(EC_TB_ADD, "Arithmetic operation requires int or dex", ast_line(node), ast_col(node))
            if lt == TI_DEX || rt == TI_DEX:
                return TI_DEX
            return TI_INT
        if op == OP_EQ || op == OP_NE || op == OP_LT || op == OP_GT || op == OP_LE || op == OP_GE:
            return TI_BOOL
        if op == OP_AND || op == OP_OR:
            // 查表（检查条件 = ALL每侧都须许可）。转录依据 = 本处改动前的
            // `lt != TI_BOOL && lt != TI_INT || rt != TI_BOOL && rt != TI_INT`（= 某侧非 bool 且
            // 非 int即报错）；判断条件写 OP_AND（不另设 IP_LOGIC，OP_AND/OP_OR 在表中同步置位，
            // 且现状 :1969 对两个 op 一字不分）。表的 AND/OR 格恰 {int, bool}，dex 不在内
            // 例如 1.5 && true 报 TC01。
            if iface_permits(iface_kind_of(lt), OP_AND) == 0 || iface_permits(iface_kind_of(rt), OP_AND) == 0:
                check_error(EC_TC_IF_COND, "Logical operator requires bool or int operands", ast_line(node), ast_col(node))
            return TI_BOOL
        if op == OP_IMPLIES:
            // Spec-layer implication: both sides are propositions.
            if lt != TI_BOOL || rt != TI_BOOL:
                check_error(EC_V_NOT_BOOL, "implication requires bool operands", ast_line(node), ast_col(node))
                return ti_error()
            return TI_BOOL
        return TI_INT

    if ast_kind(node) == EXPR_UNARY:
        op := ast_c(node)
        if op == UOP_NEG:
            return infer_expr(ast_a(node))
        if op == UOP_NOT:
            infer_expr(ast_a(node))
            return TI_BOOL
        if op == UOP_REF:
            operand := ast_a(node)
            is_mut := ast_int_val(node)
            inner: mut = TI_UNIT
            if ast_kind(operand) == EXPR_IDENT:
                vi := ast_int_val(operand)
                if !check_borrow(vi, is_mut):
                    name := istr_get(vi)
                    if is_mut != 0:
                        check_error(EC_B_BORROW_MUT, "Cannot borrow '" + name + "' as mutable, already borrowed", ast_line(node), ast_col(node))
                    else:
                        check_error(EC_B_BORROW_IMMUT, "Cannot borrow '" + name + "' as immutable, already mutably borrowed", ast_line(node), ast_col(node))
                si := find_sym(vi)
                if si >= 0:
                    inner = sym_type(si)
            else:
                inner = infer_expr(operand)
            // UOP_REF produces TYP_REF with extra = is_mut. The kind and extra
            // must be set together: TYP_REF with extra 0 would disagree with the
            // engine's AK_REF slot 0 (mut, part of identity).
            return alloc_type(TYP_REF, inner, is_mut)
        if op == UOP_DEREF:
            inner := infer_expr(ast_a(node))
            if get_type_kind(inner) == TYP_REF:
                return get_type_data(inner)
            if get_type_kind(inner) == TYP_PTR:
                return get_type_data(inner)
            if get_type_kind(inner) == TYP_GENERIC_PARAM:
                return inner
            return inner
        return infer_expr(ast_a(node))

    if ast_kind(node) == EXPR_CALL:
        func_node: mut = ast_a(node)
        first_arg := ast_b(node)
        arg_count := ast_c(node)
        func_ni: mut = -1
        // Proof namespace `spec.name(...)`: only a proof function may call it.
        sfi := spec_ns_callee_fi(func_node)
        if sfi >= 0:
            if fn_has_spec_label(g_checker_current_fi) == 0:
                check_error(EC_V_SPEC_CALL, "proof function '" + istr_get(fi_name(sfi)) + "' cannot be called from runtime code", ast_line(node), ast_col(node))
                infer_call_args(first_arg)
                return ti_error()
            infer_call_args_checked(sfi, first_arg, arg_count, 0)
            return ty_code_to_ti(fi_return_type(sfi))
        // M4: `@comptime(expr)` is handled on the call node, not on the callee
        // EXPR_AT node. Evaluation must either fold the whole call into a
        // literal or fail; it must never leave the call for IR generation.
        if func_node >= 0 && ast_kind(func_node) == EXPR_AT:
            if streq(istr_get(ast_a(func_node)), "comptime") != 0:
                return infer_comptime_call(node, first_arg, arg_count)
        // A callable graph expression is resolved to a direct function before
        // the normal call paths. Runtime function values do not exist in this
        // version: aliases/lambdas/compositions are compile-time call targets.
        if func_node >= 0:
            fk := ast_kind(func_node)
            graph_callee: mut = 0
            if fk == EXPR_FNREF || fk == EXPR_LAMBDA || fk == EXPR_COMPOSE:
                graph_callee = 1
            else if fk == EXPR_IDENT:
                fsi := find_sym(ast_int_val(func_node))
                if fsi >= 0 && sym_kind(fsi) == SYM_FN_ALIAS:
                    graph_callee = 1
                else if fsi >= 0 && (sym_kind(fsi) == SYM_LOCAL || sym_kind(fsi) == SYM_PARAM):
                    if is_fn_ti(sym_type(fsi)):
                        return infer_fnval_call(node, fsi, first_arg, arg_count)
            if graph_callee != 0:
                target := resolve_graph_func(func_node, -1, func_node)
                if target < 0:
                    return ti_error()
                new_callee := graph_ident(fi_name(target), ast_line(node), ast_col(node))
                ast_set_a(node, new_callee)
                func_node = new_callee

        // Method call: obj.method(args) or module.func(args)
        if ast_kind(func_node) == EXPR_FIELD:
            obj := ast_a(func_node)
            method_ni := ast_int_val(func_node)

            // Module-qualified call: module.func(args)
            mod_call_done: mut = 0
            mod_found_mfi: mut = -1
            mod_found_hidden: mut = 0
            if ast_kind(obj) == EXPR_IDENT:
                mod_name_ni := ast_int_val(obj)
                si := find_sym(mod_name_ni)
                if si >= 0 && sym_kind(si) == SYM_MODULE:
                    fileid_ni := sym_type(si)
                    // Look up (fileid, method) in module function table
                    mfi: mut = 0
                    loop:
                        if mfi >= g_mod_func_count:
                            break
                        if decodeField(g_mod_func_fileids, mfi * 8, signedLittleEndianField(8)) == fileid_ni && decodeField(g_mod_func_names, mfi * 8, signedLittleEndianField(8)) == method_ni:
                            if mod_func_visible(fileid_ni, method_ni) == 0:
                                mod_found_hidden = 1
                                break
                            func_ni = decodeField(g_mod_func_names, mfi * 8, signedLittleEndianField(8))
                            ast_set_data(node, func_ni)
                            call_flags := ast_type_val(node)
                            if call_flags == CALL_FLAG_INLINE:
                                ast_set_type_val(node, CALL_FLAG_MODULE + CALL_FLAG_INLINE)
                            else:
                                ast_set_type_val(node, CALL_FLAG_MODULE)
                            mod_call_done = 1
                            mod_found_mfi = mfi
                            break
                        mfi = mfi + 1
            if mod_found_hidden != 0:
                check_error(EC_N_UNDEFINED, "Undefined function '" + istr_get(method_ni) + "'", ast_line(node), ast_col(node))
                return ti_error()
            if mod_call_done == 1:
                // Infer arg types
                an: mut = first_arg
                loop:
                    if an < 0:
                        break
                    infer_expr(ast_a(an))
                    an = ast_b(an)
                // 模块限定调用接入 S1P 台账。本分支同样会早退，需要在这里记录。
                //  `param_skip = 0`：参数列表无 self（模块函数是普通 fn）。
                fi_mod := find_func(func_ni)
                s1p_arg_ring(fi_mod, first_arg, arg_count, 0, 0)
                if fi_mod >= 0 && fi_generic_count(fi_mod) > 0:
                    return infer_gen_call(fi_mod, node, first_arg, arg_count)
                if mod_found_mfi >= 0:
                    return decodeField(g_mod_func_tis, mod_found_mfi * 8, signedLittleEndianField(8))
                return TI_UNIT

            obj_ti := infer_expr(obj)
            // --- Dyn method validation ---
            if obj_ti == TI_DYN:
                // Dynamic dispatch carries the method name, not a resolved
                // function link; the receiver type is only known at run time.
                ast_set_data(node, method_ni)
                if ast_kind(obj) == EXPR_IDENT:
                    obj_ni := ast_int_val(obj)
                    obj_si := find_sym(obj_ni)
                    if obj_si >= 0:
                        validate_dyn_method(obj_si, method_ni, ast_line(node), ast_col(node))
                // Infer arg types (for side effects)
                an_dyn: mut = first_arg
                loop:
                    if an_dyn < 0:
                        break
                    infer_expr(ast_a(an_dyn))
                    an_dyn = ast_b(an_dyn)
                return TI_UNIT
            lookup_ti: mut = obj_ti
            // A `&self` / `&mut self` receiver has type TYP_REF(struct); the
            // method table is keyed by the named struct, so dereference first.
            if lookup_ti >= 0 && lookup_ti < g_type_count && get_type_kind(lookup_ti) == TYP_REF:
                lookup_ti = get_type_data(lookup_ti)
            // Unwrap generic apply to base type
            if lookup_ti >= 0 && lookup_ti < g_type_count && get_type_kind(lookup_ti) == TYP_GENERIC_APPLY:
                lookup_ti = get_type_data(lookup_ti)
            if lookup_ti >= 0 && lookup_ti < g_type_count && get_type_kind(lookup_ti) == TYP_BASE:
                base_ni := get_type_name(lookup_ti)
                mi: mut = 0
                loop:
                    if mi >= state.methods.methodCount:
                        break
                    if methodRowType(state, mi) == base_ni && methodRowName(state, mi) == method_ni:
                        cand_ni := methodRowMangled(state, mi)
                        cand_fi := find_func(cand_ni)
                        if cand_fi >= 0:
                            cand_node := fi_ast_node(cand_fi)
                            cand_owner := lib_of_node(cand_node)
                            if cand_owner >= 0 && cand_owner != g_cur_lib && (lib_can_import(g_cur_lib, cand_owner) == 0 || lib_export_find_kind(cand_owner, cand_ni, SYM_FN) < 0):
                                check_error(EC_N_METHOD, "Undefined method '" + istr_get(method_ni) + "'", ast_line(node), ast_col(node))
                                break
                        func_ni = cand_ni
                        if cand_fi >= 0:
                            ast_set_data(node, func_link(cand_fi))
                        else:
                            ast_set_data(node, func_ni)
                        break
                    mi = mi + 1
            if lookup_ti >= 0 && lookup_ti < g_type_count && get_type_kind(lookup_ti) == TYP_NAMED:
                struct_ni := get_type_data(lookup_ti)
                // Look up method in method table
                mi: mut = 0
                loop:
                    if mi >= state.methods.methodCount:
                        break
                    if methodRowType(state, mi) == struct_ni && methodRowName(state, mi) == method_ni:
                        cand_ni := methodRowMangled(state, mi)
                        cand_fi := find_func_owned(cand_ni, decl_owner_for_unique(struct_ni))
                        if cand_fi >= 0:
                            cand_node := fi_ast_node(cand_fi)
                            cand_owner := lib_of_node(cand_node)
                            if cand_owner >= 0 && cand_owner != g_cur_lib && (lib_can_import(g_cur_lib, cand_owner) == 0 || lib_export_find_kind(cand_owner, cand_ni, SYM_FN) < 0):
                                check_error(EC_N_METHOD, "Undefined method '" + istr_get(method_ni) + "'", ast_line(node), ast_col(node))
                                break
                        func_ni = cand_ni
                        if cand_fi >= 0:
                            ast_set_data(node, func_link(cand_fi))
                        else:
                            ast_set_data(node, func_ni)
                        break
                    mi = mi + 1
            // Generic param method call resolution
            if func_ni < 0 && get_type_kind(lookup_ti) == TYP_GENERIC_PARAM:
                // Auto-constraint inference is sound only when the receiver is
                // the generic parameter itself (`a.show()`). A field projection
                // (`e.payload.show()`) has a different type that is unknown at
                // template time; defer it to the monomorphized instance check.
                direct_recv: mut = 0
                if ast_kind(node) == EXPR_CALL:
                    callee := ast_a(node)
                    if ast_kind(callee) == EXPR_FIELD:
                        recv := ast_a(callee)
                        if ast_kind(recv) == EXPR_IDENT:
                            direct_recv = 1
                if direct_recv == 0:
                    return TI_UNIT
                gen_ni := get_type_data(lookup_ti)
                gc2 := cur_fn_is_generic()
                gci2: mut = 0
                loop:
                    if gci2 >= gc2:
                        break
                    gname_idx2 := decodeField(g_funcs, g_checker_current_fi * ESZ_FUNCINFO + OFF_FI_GENERIC_NAMES + gci2 * 8, signedLittleEndianField(8))
                    if gname_idx2 == gen_ni:
                        constr_idx2 := g_checker_current_fi * MAX_GENERICS + gci2
                        iface_ni2: mut = -1
                        if constr_idx2 < g_generic_constr_count:
                            iface_ni2 = decodeField(g_generic_constr, constr_idx2 * 8, signedLittleEndianField(8))
                        // V4 automatic constraint inference: an unconstrained
                        // parameter calling `a.m()` adopts the unique interface
                        // that declares `m`. Ambiguous matches stay unresolved
                        // and fail through the normal return-type check.
                        if iface_ni2 < 0:
                            iface_ni2 = infer_iface_for_method(method_ni)
                            if iface_ni2 < 0 && g_cur_fn_ret_ti >= 0:
                                iface_ni2 = infer_iface_for_method_ret(method_ni, g_cur_fn_ret_ti)
                            if iface_ni2 >= 0:
                                grow_gen_constr(constr_idx2 + 1)
                                encodeField(g_generic_constr, constr_idx2 * 8, iface_ni2, littleEndianField(8))
                                if constr_idx2 + 1 > g_generic_constr_count:
                                    g_generic_constr_count = constr_idx2 + 1
                            else if count_iface_for_method(method_ni) > 1:
                                // Never silently choose between interfaces that
                                // declare the same method name. The return-type
                                // rule above is the only accepted tie-breaker.
                                check_error(EC_TG_AMBIG, "Ambiguous generic method '" + istr_get(method_ni) + "': more than one interface declares it", ast_line(node), ast_col(node))
                                return TI_UNIT
                        if iface_ni2 >= 0:
                                ii2 := find_iface(iface_ni2)
                                if ii2 >= 0:
                                    imc2 := decodeField(g_ifaces, ii2 * ESZ_IFACEINFO + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
                                    imi2: mut = 0
                                    loop:
                                        if imi2 >= imc2:
                                            break
                                        imbase2 := ii2 * ESZ_IFACEINFO + OFF_IF_METHODS + imi2 * ESZ_IFMETHOD
                                        if decodeField(g_ifaces, imbase2 + OFF_IFM_NAME, signedLittleEndianField(8)) == method_ni:
                                            // Generic-receiver method: check the
                                            // concrete Interface signature's
                                            // argument types (TF10 on mismatch).
                                            check_iface_method_checked_args(ii2, imi2, first_arg, arg_count)
                                            // 调用点记录泛型形参名 ni 和标记位，实例化时由
                                            // monomorph 按具体类型查方法表，解析为真实函数名。
                                            // 不再合成 "T.m" 字符串；名字拼接和克隆期文本替换会让
                                            // 实例体内的调用目标悬空。
                                            ast_set_data(node, gen_ni)
                                            ast_set_type_val(node, CALL_FLAG_IFACE_METHOD)
                                            iface_ret2 := decodeField(g_ifaces, imbase2 + OFF_IFM_RET_TI, signedLittleEndianField(8))
                                            // 值经单表 `ty_code_to_ti`；本站点值域 = parser 写入的
                                            //  `unpack_type(返回型节点)`（parser.cr:1701，即 TY_* 码）；域 = {INT..CHAR}
                                            //  （缺 NEVER/7，因此落尾 TI_UNIT）。显式化：现状 6 行用的是 `iface_ret2 == TY_*`
                                            //  而值域是 TI_*，靠TY_INT==TI_INT==0 … TY_CHAR==TI_CHAR==6的数值撞车成立，
                                            //  合一后按语义查表。例如 -> never 的 iface 方法在调用点
                                            //  是 unit，-> char 是 char。
                                            iface_ret_ti := ty_code_to_ti(iface_ret2)
                                            if iface_ret_ti >= 0 && iface_ret_ti != TI_NEVER && iface_ret_ti != TI_DYN:
                                                func_ni = gen_ni
                                                return iface_ret_ti
                                            func_ni = gen_ni
                                            return TI_UNIT
                                        imi2 = imi2 + 1
                        break
                    gci2 = gci2 + 1
            // Infer arg types (walk EXPR_ARG chain)
            // M1-B5：非泛型方法同样核对实参类型（接收者占形参第 0 位，skip=1）。
            fi_pre: mut = -1
            if func_ni >= 0:
                fi_pre = find_func(func_ni)
            m_counts_ok: mut = 0
            if fi_pre >= 0 && fi_generic_count(fi_pre) == 0:
                if arg_count + 1 == fi_param_count(fi_pre):
                    m_counts_ok = 1
            an: mut = first_arg
            mslot: mut = 0
            loop:
                if an < 0:
                    break
                if fi_pre >= 0 && fi_generic_count(fi_pre) == 0:
                    check_one_call_arg(fi_pre, ast_a(an), mslot, 1, m_counts_ok)
                else:
                    infer_expr(ast_a(an))
                mslot = mslot + 1
                an = ast_b(an)
            if func_ni >= 0:
                si := find_gsym_kind(func_ni, SYM_FN)
                if si >= 0 && sym_kind(si) == SYM_FN:
                    // a（E-11，姊妹站点）：与直调站点检查同形，
                    //  `func_ni` = parser impl 分支写入的 mangled ni（"S.m"，
                    //  parser.cr:1887-1894），因此与直调同一张 g_funcs/符号表，
                    //  `fi_return_type`/`sym_type` 语义逐位同。差异一处（显式对应）：
                    //  本尾无泛型早退（直调走 `infer_gen_call`），因此补
                    //  `fi_generic_count == 0` 检查，使泛型两站点一致不动
                    //  （参数化方法的返回型依实例化）。本范围恒无 extern（impl 分支
                    //  只认 `fn`，parser.cr:1864-1899），因此不需 EXPR_FN 限定
                    //  （行为等价，非逐字镜像）。嵌套 if 同直调站点（`&&` 不短路 +
                    //  表读无护栏）。
                    fi_m := find_func(func_ni)
                    // 方法调用接入 S1P 台账。本分支在 S1P 块之前早退，方法实参位原本是盲区。
                    // param_skip = 1：实参列表不含接收者，参数列表含 self；跳过 self 后形参与实参
                    // 一一对应，元数规则为 arg_count + 1 == pc。
                    s1p_arg_ring(fi_m, first_arg, arg_count, 1, 0)
                    if fi_m >= 0:
                        if fi_generic_count(fi_m) > 0:
                            return infer_gen_call_recv(fi_m, node, first_arg, arg_count, obj_ti)
                        if fi_generic_count(fi_m) == 0:
                            if sym_type(si) == TI_UNIT:
                                if fi_return_type(fi_m) == TY_NEVER:
                                    return ti_error()
                    return sym_type(si)
            return TI_UNIT

        // Determine function name and return type
        if ast_kind(func_node) == EXPR_IDENT:
            func_ni = ast_int_val(func_node)
            fi_direct := find_func(func_ni)
            if fi_direct >= 0:
                ast_set_data(node, func_link(fi_direct))
        // @builtin(args) — transfer args from EXPR_CALL to EXPR_AT, then delegate
        if ast_kind(func_node) == EXPR_AT:
            ast_set_b(func_node, first_arg)
            return infer_expr(func_node)
        // Declaration-time builtins are recognized by name and only interned
        // when the source actually uses them. Registering them in the prelude
        // would grow the string table of every program.
        if func_ni >= 0:
            dname := istr_get(func_ni)
            if dname == "alloc_at":
                infer_call_args(first_arg)
                return alloc_at_ptr_ti()
            if dname == "allocat":
                ri := allocat_region_of_call(node, first_arg, arg_count)
                if ri < 0:
                    return ti_error()
                // Region row travels in the call node's integer slot; `data`
                // is the linked-function slot used by ordinary direct calls.
                ast_set_int_val(node, ri + 1)
                rw: mut = 0
                if platform_region_access(ri) == 2:
                    rw = 1
                return allocat_ptr_ti(rw)
            if dname == "align":
                infer_call_args(first_arg)
                return TI_INT
        // Check prelude builtins (syscall3/syscall4 public OS ABI, raw memory
        // ABI restricted to @std/@core — no .cr body). Arguments are inferred
        // here as well: the symbol-table path is gone for internal builtins.
        prelude_ti := prelude_builtin_return_ti(func_ni)
        if prelude_ti != none:
            resolved_ti := match prelude_ti:
                | none => TI_UNIT
                | found => found
            infer_call_args(first_arg)
            return resolved_ti
        // Check for SYM_SO_FN (.so extension registered)
        so_fn_fi: mut = -1
        if func_ni >= 0:
            si := find_gsym_kind(func_ni, SYM_SO_FN)
            if si >= 0 && sym_kind(si) == SYM_SO_FN:
                so_fn_fi = si
                type_enc2 := sym_node(si)   // stores type encoding

                // Infer arg types (walk EXPR_ARG chain)
                an: mut = first_arg
                loop:
                    if an < 0:
                        break
                    infer_expr(ast_a(an))
                    an = ast_b(an)

                // Decode return type (type_enc2 % 100)
                ret_code2: mut = type_enc2 - (type_enc2 / 100) * 100
                // Map back to TI_*
                if ret_code2 == 0:
                    return TI_INT
                if ret_code2 == 1:
                    return TI_STR
                if ret_code2 == 2:
                    return TI_UNIT
                if ret_code2 == 3:
                    return TI_DEX
                if ret_code2 == 4:
                    return TI_BOOL
                return TI_UNIT
        // Look up function
        if func_ni >= 0 && so_fn_fi < 0:
            si := find_gsym_kind(func_ni, SYM_FN)
            if si >= 0 && sym_kind(si) == SYM_FN:
                // Check if generic function
                fi: mut = find_func(func_ni)
                if fi >= 0 && fn_has_spec_label(fi) != 0 && fn_has_spec_label(g_checker_current_fi) == 0:
                    check_error(EC_V_SPEC_CALL, "proof function '" + istr_get(func_ni) + "' cannot be called from runtime code", ast_line(node), ast_col(node))
                    infer_call_args(first_arg)
                    return ti_error()
                if fi >= 0 && fi_generic_count(fi) > 0:
                    return infer_gen_call(fi, node, first_arg, arg_count)
                // a（E-11）：被调非泛型 `fn` 声明的返回行 = `never`
                // 因此调用推断 `never`。声明注册趟把 NEVER 钳成 unit（collect_decls 的
                //  域检查 :1491：`rt_mapped != TI_NEVER`），因此此处按裸码 `fi_return_type`
                //  复读一次；两处下游检查随之生效：声明位 `check_let_annot_compat` 豁免3
                //  （:526）/ 返回位（:2234）。只改推断结果：`sym_type(si)` 值不动
                // 因此发射路径零耦合（ir_gen 的调用结果型经 sym_type，见 ir_gen.cr:1662）。
                //  检查四条：1 泛型已由上方早退排除；2 仍是被钳的 unit 格；3 裸码 =
                //  TY_NEVER；4 = `fn` 声明（extern 路径按裁4 不动）。
                //  嵌套 if：bootstrap 构建的 corec 对 `&&` 两侧无条件求值
                //  （bootstrap/corec/frontend/ir_gen.py:226-235），且 `fi_return_type`
                //  （dyn_arr.cr:459）与 `ast_kind`（dyn_arr.cr:370）均无护栏，因此不得写
                //  `guard && 表读`。
                if fi >= 0:
                    if sym_type(si) == TI_UNIT:
                        if fi_return_type(fi) == TY_NEVER:
                            fnd := fi_ast_node(fi)
                            if fnd >= 0:
                                if ast_kind(fnd) == EXPR_FN:
                                    infer_call_args(first_arg)   // 未完成项：实参必须被推断（本 return 路径原先跳过）
                                    return ti_error()
                // M1-B5：非泛型直调在这里推断实参并核对类型（含记录结构兼容）。
                infer_call_args_checked(fi, first_arg, arg_count, 0)
                // V6 M3 call-site preconditions: one kind=0 obligation per
                // callee #check row, owned by the caller, at this call site.
                if fi >= 0:
                    if callsite_note_node(node) == 0:
                        callsite_specs_add(fi, node, first_arg, arg_count)
                // ── S1P 实参类型打点（report-only）──
                // 目的：测量非泛型直调和方法调用的实参类型不校验。打点不写入 g_diags 或
                // parse diagnostics handle，rc 和产物不变。判定统一经类型引擎 unify_types。
                // 六类跳过规则：
                //   1. 泛型 T↔T：本点 callee 非泛型，泛型已由上方早退排除。
                //   2. None->T?：实参是 None 构造子且形参可选。
                //   3. 整型或小数字面量到数值形参，按字面量多态处理。
                //   4. 方法接收者：EXPR_ARG 列表不含接收者，参数列表含 self（第 0 位），因此形参
                //      游标偏移 +1，不是实参偏移 +1。
                //   5. extern/C ABI：callee 是 EXPR_EXTERN，单列台账前缀 9918，不进主桶 9917。
                //   6. 元数不齐（含变参）：有效实参数不等于形参数时跳过，不打点，不据此判定。
                // 台账格式只认行首：`9917|9918 <line> <col> <param_idx> <param_ti> <arg_ti> <call>`。
                // 不要只 grep 9917 裸串，会命中源码回显。
                if fi >= 0:
                    fnode := fi_ast_node(fi)
                    is_ext2: mut = 0
                    if fnode >= 0 && ast_kind(fnode) == EXPR_EXTERN:
                        is_ext2 = 1
                    s1p_arg_ring(fi, first_arg, arg_count, 0, is_ext2)
                return sym_type(si)  // return type
            // Hidden graph functions are registered in g_funcs but their
            // symbols live in the enclosing function's scope, which may have
            // been popped by the time another hidden body is checked. Fall back
            // to the function table before reporting an undefined function.
            hfi := find_func(func_ni)
            if hfi >= 0 && fi_generic_count(hfi) == 0 && is_graph_hidden_name(istr_get(func_ni)):
                infer_call_args(first_arg)
                hret: mut = -2
                if hfi < g_func_ret_count:
                    hret = decodeField(g_func_ret_ti, hfi * 8, signedLittleEndianField(8))
                if hret >= 0:
                    return hret
                return ty_code_to_ti(fi_return_type(hfi))
            // Builtins were already resolved by prelude_builtin_return_ti
            // above, with the visibility filter applied. Reaching this point
            // means neither a symbol nor a visible ABI name matched.
            // Not found in symbol table or builtins — report error
            name := istr_get(func_ni)
            check_error(EC_N_FUNC, "Undefined function '" + name + "'", ast_line(node), ast_col(node))
            infer_call_args(first_arg)   // 未完成项：实参必须被推断（本 return 路径原先跳过）
            return ti_error()
        infer_call_args(first_arg)   // 单一真源（与上述 4 处同一函数）
        return TI_INT  // external/unknown functions

    if ast_kind(node) == EXPR_BLOCK:
        stmt_start := ast_a(node)
        stmt_count := ast_b(node)
        res: mut = TI_UNIT
        push_borrow_scope()
        i: mut = 0
        loop:
            if i >= stmt_count:
                break
            sn := decodeField(g_block_stmts, (stmt_start + i) * 8, signedLittleEndianField(8))
            res = infer_expr(sn)
            i = i + 1
        // Track the last-statement type for debugging
        // (no operation needed — res is already the last type)
        pop_borrow_scope()
        return res

    if ast_kind(node) == EXPR_IF:
        cond := ast_a(node)
        then_node := ast_b(node)
        else_node := ast_c(node)
        cond_ti := infer_expr(cond)
        // if and while share the same bool-only condition gate.
        // 查表使用 ONE 检查，单操作数。IP_COND 格只含 bool；int/dex 等被拒，例如 if 1 报 TC01。
        if cur_fn_is_generic() == 0:
            if iface_permits(iface_kind_of(cond_ti), IP_COND) == 0:
                check_error(EC_TC_IF_COND, "If condition must be bool", ast_line(node), ast_col(node))
        // --- Dyn type set merge: save pre-if state ---
        pre_dyn_count: mut = g_dyn_type_set_count
        pre_dyn_save : string, mut = ""
        if pre_dyn_count > 0:
            pre_dyn_save = alloc(pre_dyn_count * 8)
            byteCopy(g_dyn_type_sets, 0, pre_dyn_save, 0, pre_dyn_count * 8)
        // --- Process then branch ---
        push_borrow_scope()
        then_ti := infer_expr(then_node)
        pop_borrow_scope()
        // --- Save then-branch dyn state ---
        then_dyn_count: mut = g_dyn_type_set_count
        then_dyn_save : string, mut = ""
        if then_dyn_count > 0:
            then_dyn_save = alloc(then_dyn_count * 8)
            byteCopy(g_dyn_type_sets, 0, then_dyn_save, 0, then_dyn_count * 8)
        // --- Restore pre-if state (zero stale entries beyond pre_dyn_count) ---
        g_dyn_type_set_count = pre_dyn_count
        if pre_dyn_count > 0:
            byteCopy(pre_dyn_save, 0, g_dyn_type_sets, 0, pre_dyn_count * 8)
        iz: mut = pre_dyn_count
        loop:
            if iz >= then_dyn_count:
                break
            encodeField(g_dyn_type_sets, iz * 8, 0, littleEndianField(8))
            iz = iz + 1
        // --- Process else branch (if any) ---
        if else_node >= 0:
            push_borrow_scope()
            else_ti := infer_expr(else_node)
            pop_borrow_scope()
            // --- Merge dyn type sets from both branches ---
            merge_count: mut = then_dyn_count
            if g_dyn_type_set_count > merge_count:
                merge_count = g_dyn_type_set_count
            grow_dyn_type_sets(merge_count)
            g_dyn_type_set_count = merge_count
            mi: mut = 0
            loop:
                if mi >= merge_count:
                    break
                then_bits: mut = 0
                if mi < then_dyn_count:
                    then_bits = decodeField(then_dyn_save, mi * 8, signedLittleEndianField(8))
                else_bits: mut = 0
                if mi < g_dyn_type_set_count:
                    else_bits = decodeField(g_dyn_type_sets, mi * 8, signedLittleEndianField(8))
                merged := union_bitmaps(then_bits, else_bits)
                encodeField(g_dyn_type_sets, mi * 8, merged, littleEndianField(8))
                mi = mi + 1
            g_dyn_type_set_count = merge_count
            // 参序归一：合并结果类型 = then_ti（下方 return then_ti），因此源 = else 侧，
            // 目标 = then 侧（长度约束更弱者放前面会被这里拦住 = 与结果类型一致；反之亦然）
            compat := type_compat_strict(else_ti, then_ti)
            // TC02 统一处理：if 的值类型定义为 then_ti（下方 return then_ti），因此当 else 支
            // 确定发散（`return` 族收尾、不产出值）时，else 侧的类型是幻影（EXPR_RETURN 推断
            // = 所返回值类型），因此相容判定无对象，因此不报。
            // 不对称是有意的：then 支发散时 then_ti 本身即幻影（模型，另案），因此该形态继续报
            // TC02（保留真信号）。判断条件 = stmt_diverges（头注：只服务本判定点）。
            // 错误哨兵单独用 ti_error() 表示。then 支有错时也要豁免，否则会叠加一条 TC02。
            if compat != 1 && then_ti != TI_NEVER && else_ti != TI_NEVER && then_ti != ti_error() && else_ti != ti_error():
                if stmt_diverges(else_node) == 0:
                    diag_type_incompatible(compat, EC_TC_IF_BRANCH, "If branches have different types", ast_line(node), ast_col(node))
            else if then_ti == TI_NEVER && ast_kind(else_node) == EXPR_BLOCK && ast_b(else_node) == 0:
                // ── nail1 判别式──────────────────────────
                // then 支发散（`never`）+ else 支是零项 region，因此报 TC02（保留真信号）。
                // 为什么必须用非类型维度：本形与 `src/compiler/main.cr` 的 if#2
                // （`else if c2b == 58:` 那层）在位置规则和 never 规则下类型逐格相同
                // （then_ti, else_ti）都是（never, unit），类型通道没有可分之处。
                // 唯一可分者是 else 的节点形态：本形的 else 是 `EXPR_BLOCK` 且 items 数 `b == 0`
                // （5region 可为空新引入的合法形）；if#2 的 else 是 `EXPR_IF`，判断条件恒假
                // 因此 构造性地不改变它的诊断集（强制检查可直接验证）。
                // 语义依据：零项 region 是能执行到终点、产出 unit 的路径（只是没有语句），
                // `return` 支是执行不到终点的路径，因此两者值语义不同，因此保留真信号。
                // 非对称是刻意的：不加镜像（then 零项、else 发散时也报错），否则正常用例
                // 会被误报。现有检查保持同一方向。
                diag_type_incompatible(compat, EC_TC_IF_BRANCH, "If branches have different types", ast_line(node), ast_col(node))
            return then_ti
        // V6: an `if` without `else` is a statement (unit). Using it where a
        // value is required is TC03 instead of silently typing it unit.
        if g_check_expect_value != 0 && then_ti != TI_UNIT && then_ti != TI_NEVER && then_ti != ti_error():
            check_error(EC_TC_IF_NO_ELSE, "If without `else` cannot return value", ast_line(node), ast_col(node))
        return TI_UNIT

    if ast_kind(node) == EXPR_GO:
        // a=-1, b=body; c=iter_ni (>=0 for range mode)
        body: mut = ast_b(node)
        // range-go 迭代变量绑定：go i a..b body 绑定 int 局部 i，ir_gen 侧按 EXPR_GO.c
        // 使用该名。作用域严格限制在 body 内，进入前绑定，退出后恢复。绑定语义与 for 同源，
        // 与 ir_gen 的 iter_var_ni 用法一致。ast_c(node) <= 0 的单发形 go f(x) 不绑定。
        iter_ni := ast_c(node)
        scoped: mut = 0
        push_borrow_scope()
        if iter_ni > 0:
            push_scope()
            def_sym(iter_ni, SYM_LOCAL, TI_INT, -1)
            scoped = 1
        if iter_ni <= 0 && ast_data(node) <= 0 && body >= 0 && ast_kind(body) == EXPR_CALL && ast_c(body) > 1:
            rewrite_multi_go(node, body, ast_c(body))
            body = ast_b(node)
        body_ti := infer_expr(body)
        if scoped != 0:
            pop_scope()
        pop_borrow_scope()
        rn := ast_data(node)
        if rn <= 0:
            // A single `go` yields a channel handle; the runtime ABI spells
            // handles as `string` (raw word), matching chan_recv/sched/conc.
            return TI_STR
        // Range go: returns array of body type (size from data=range_node)
        range_node := ast_data(node)
        rng_count := ast_b(range_node) - ast_a(range_node)
        // `[T; N]` is an inline storage representation hint, not a type
        // constructor. Its semantics belong to product types, sequence types with
        // length constraints, or F11 length facts. See the full note at
        // res_type_node's EXPR_ARRAY branch.
        return alloc_type(TYP_ARRAY, body_ti, rng_count)

    if ast_kind(node) == EXPR_YIELD:
        val := ast_a(node)
        val_ti: mut = TI_UNIT
        if val >= 0:
            val_ti = infer_expr(val)
        // In a flow, the yield type is the flow's result type; return the value type
        return val_ti  // yield's type is the yielded value's type

    if ast_kind(node) == EXPR_AWAIT:
        val := ast_a(node)
        if val >= 0 && ast_kind(val) == EXPR_IDENT && chan_local_is(ast_int_val(val)) != 0:
            check_error(EC_TF_ARG_TYPE, "await of a spawned channel variable is UNKNOWN; use `await go f(...)` or chan_recv", ast_line(node), ast_col(node))
            return ti_error()
        val_ti := infer_expr(val)
        // If awaiting an array of T, return array element type T
        // If awaiting a single future, return the type directly
        if get_type_kind(val_ti) == TYP_ARRAY:
            return get_type_data(val_ti)  // await [Future<T>] -> T
        return val_ti

    if ast_kind(node) == EXPR_LOOP:
        push_borrow_scope()
        infer_expr(ast_a(node))
        pop_borrow_scope()
        return TI_UNIT

    if ast_kind(node) == EXPR_WHILE:
        cond := ast_a(node)
        body: mut = ast_b(node)
        cond_ti := infer_expr(cond)
        // 查表（检查条件 = ONE）。IP_COND 格只含 bool，例如 while 1 报 TC04。
        if iface_permits(iface_kind_of(cond_ti), IP_COND) == 0:
            check_error(EC_TC_WHILE_COND, "While condition must be bool", ast_line(node), ast_col(node))
        push_borrow_scope()
        infer_expr(body)
        pop_borrow_scope()
        return TI_UNIT

    if ast_kind(node) == EXPR_FOR:
        var_ni := ast_a(node)
        iter := ast_b(node)
        body := ast_c(node)
        iter_ti := infer_expr(iter)
        elem_ti: mut = TI_INT
        k_iter := get_type_kind(iter_ti)
        if k_iter == TYP_ARRAY || k_iter == TYP_SLICE:
            elem_ti = get_type_data(iter_ti)
        push_scope()
        push_borrow_scope()
        def_sym(var_ni, SYM_LOCAL, elem_ti, -1)
        infer_expr(body)
        pop_borrow_scope()
        pop_scope()
        return TI_UNIT

    if ast_kind(node) == EXPR_RANGE:
        st := infer_expr(ast_a(node))
        et := infer_expr(ast_b(node))
        // Generic templates defer range operand typing to the instance.
        if cur_fn_is_generic() == 0:
            if st != TI_INT:
                check_error(EC_TB_ADD, "Range start must be int", ast_line(node), ast_col(node))
            if et != TI_INT:
                check_error(EC_TB_ADD, "Range end must be int", ast_line(node), ast_col(node))
        return TI_INT

    // V6 catch post-clause: successful value flows through unchanged. Handler
    // arms are scope-checked and their result type must fit the caught value
    // type (unless they diverge / the caught statement is unit). Unmatched
    // errors continue to propagate; the runtime error channel and error sets
    // are M2.
    if ast_kind(node) == V6_CATCH_STMT || ast_kind(node) == V6_CATCH_EXPR:
        inner := ast_a(node)
        cti: mut = infer_expr(inner)
        // `x := call()` is a statement whose produced value is the binding's
        // type, not the statement's unit type; the recovery result must fit the
        // bound value.
        if ast_kind(inner) == EXPR_LET:
            si_bind := find_sym(ast_a(inner))
            if si_bind >= 0:
                cti = sym_type(si_bind)
        arms: mut = ast_b(node)
        loop:
            if arms < 0:
                break
            pat := ast_a(arms)
            body := ast_b(arms)
            if pat >= 0 && ast_kind(pat) == EXPR_ENUMPAT:
                m2_note_handled(g_checker_current_fi, m2_err_name_of_node(pat))
            push_scope()
            bind_catch_pattern_idents(pat)
            bti := infer_expr(body)
            pop_scope()
            if cti != TI_UNIT && cti != ti_error() && bti != TI_NEVER && bti != ti_error():
                if type_compat_strict(bti, cti) != 1:
                    check_error(EC_TM_ARM_TYPE, "Catch handler result type mismatch", ast_line(body), ast_col(body))
            arms = ast_c(arms)
        return cti

    if ast_kind(node) == EXPR_MATCH:
        match_expr := ast_a(node)
        first_arm := ast_b(node)
        match_ti := infer_expr(match_expr)
        res: mut = TI_UNIT
        ai: mut = 0
        an: mut = first_arm
        // 穷穷尽性判定（补集空性 + 具体变体反例）。收集与臂体推断同趟：
        // 模式类别/归属 -> 模式项 CONS 列表（m_pats）+ 覆盖位（m_cover）+ 不可映射标记
        // （m_unmappable）；臂体推断后统一判（判断逻辑本体与消费点封装见 ty_shadow.cr 末段）。
        m_pats: mut = tt_nil()
        mc_save := mc_begin()     // 覆盖位图入栈，容量无界
        m_unmappable: mut = 0
        m_wild: mut = 0      // 通配/绑定已见（冗余臂判断用；非穷尽性判断本体）
        m_literal: mut = 0   // 任一 int/bool/string/char 字面量臂已见（无限域 -> 需 irrefutable 臂）
        m_order_rep: mut = 0 // 通配/绑定后仍有臂（TM05 只报一次）
        m_dup: mut = -1      // 首个冗余臂模式节点（-1 = 无）
        m_seen_none: mut = 0 // `none` 臂已见：后续绑定臂可精化到 T
        m_bool_mask: mut = 0 // bool 有限域覆盖：1=true, 2=false
        m_tuple_mask: mut = 0 // bool 元组 product 覆盖位图
        loop:
            if an < 0:
                break
            arm_pat := ast_a(an)  // EXPR_ARM: a = pattern
            arm_body := ast_b(an)  // EXPR_ARM: b = body
            if arm_pat >= 0:
                pk := sh_match_pat_kind(arm_pat)
                // Guarded arms (`Pattern if cond`) are refutable even when the
                // pattern is irrefutable: they do not cover their pattern for
                // exhaustiveness. Bindings still exist inside the arm body.
                guarded: mut = 0
                if ast_int_val(an) >= 0:
                    guarded = 1
                if ast_kind(arm_pat) == EXPR_ENUMPAT:
                    if streq(istr_get(ast_a(arm_pat)), "None") != 0:
                        m_seen_none = 1
                // 通配/绑定模式吞掉后续所有臂：后续臂不可达，报 TM05。
                if m_wild != 0 && m_order_rep == 0:
                    check_error(EC_TM_WILDCARD_ORDER, "Wildcard or binding pattern must be the last arm", ast_line(arm_pat), ast_col(arm_pat))
                    m_order_rep = 1
                if pk == 1:
                    if guarded == 0:
                        if m_wild != 0:
                            if m_dup < 0:
                                m_dup = arm_pat
                        m_wild = 1
                        m_pats = tt_cons(tt_top(), m_pats)
                else if pk == 2:
                    // 嵌套子模式按载荷声明类型递归校验。子模式根不能靠 ast_b+i
                    // 取得（parser 只存首个子模式，复合子模式的后代又先分配），
                    // 用 ty_shadow 的 payload 根恢复；不可恢复/不支持的形态 fail closed。
                    if check_enum_payload_patterns(match_ti, arm_pat) != 0:
                        m_unmappable = 1
                    vi := sh_match_pat_variant(match_ti, arm_pat)
                    vt: mut = -1
                    if vi >= 0:
                        vt = sh_match_variant_term(match_ti, vi)
                    // 可选域（`T?`），枚举归属不成立时试 `Some`/`None` 两分支
                    // （sh_match_opt_pat 对非可选 scrutinee 恒 -1，因此既有枚举/非枚举零变化）。
                    oi: mut = -1
                    if vi < 0:
                        oi = sh_match_opt_pat(match_ti, arm_pat)
                        if oi >= 0:
                            vt = sh_match_opt_term(match_ti, oi)
                    if vt < 0:
                        m_unmappable = 1      // 非本枚举/非本域/未声明变体名，因此不判（不得当 ∅/⊤）
                    else:
                        ci: mut = vi
                        if vi < 0:
                            ci = oi
                        if guarded == 0:
                            // 可选域：覆盖位 0 = 有值 / 1 = null
                            if m_wild != 0:
                                if m_dup < 0:
                                    m_dup = arm_pat
                            if mc_has(ci) != 0:
                                if m_dup < 0:
                                    m_dup = arm_pat
                            mc_add(ci)
                            m_pats = tt_cons(vt, m_pats)
                else if ast_kind(arm_pat) == EXPR_STRUCTPAT:
                    // Struct patterns are refutable: like literals, they need an
                    // irrefutable arm. Field syntax/type errors are diagnosed by
                    // check_struct_pattern; TM09 covers nested subpatterns.
                    if guarded == 0:
                        m_literal = 1
                    if check_struct_pattern(arm_pat, match_ti) != 0:
                        m_unmappable = 1
                else if ast_kind(arm_pat) == EXPR_TUPLEPAT:
                    // Tuple patterns are refutable as well: arity/scrutinee/type
                    // errors are diagnosed by check_tuple_pattern, nested composites
                    // as TM09. An irrefutable arm is still required.
                    if guarded == 0:
                        tbk := tuple_bool_pos_count(match_ti)
                        if tbk <= 0:
                            // No finite bool position: keep the literal-domain
                            // rule (an irrefutable arm/wildcard is required).
                            m_literal = 1
                        else:
                            if tuple_nonbool_all_wild(arm_pat, match_ti) == 0:
                                m_unmappable = 1
                            else:
                                tm := tuple_bool_pos_mask(arm_pat, match_ti, tbk)
                                if tm < 0:
                                    m_unmappable = 1
                                else:
                                    m_tuple_mask = m_tuple_mask + tm
                    if check_tuple_pattern(arm_pat, match_ti) != 0:
                        m_unmappable = 1
                else:
                    lit_k := sh_match_lit_kind(arm_pat)
                    if lit_k >= 0:
                        if guarded == 0:
                            if lit_k == EXPR_BOOL:
                                bit: mut = 2
                                if ast_int_val(arm_pat) != 0:
                                    bit = 1
                                if m_bool_mask / bit % 2 == 0:
                                    m_bool_mask = m_bool_mask + bit
                            else:
                                m_literal = 1
                            if sh_match_lit_seen(first_arm, an, lit_k, ast_int_val(arm_pat)) != 0:
                                if m_dup < 0:
                                    m_dup = arm_pat
                    else:
                        // 插值字符串 pattern 不是字面量：parser 产出 EXPR_BINARY/
                        // EXPR_INTERP_HOLE。它既不能按值比较，也不得当成“任意串匹配”。
                        ak0 := ast_kind(arm_pat)
                        if ak0 == EXPR_BINARY || ak0 == EXPR_INTERP_HOLE:
                            check_error(EC_TM_NESTED, "String interpolation is not supported in a match pattern; use a literal", ast_line(arm_pat), ast_col(arm_pat))
                        m_unmappable = 1      // struct / 插值 / EXPR_BIGINT 等，不判穷尽
            // Bind pattern variables in new scope
            push_scope()
            if arm_pat >= 0:
                if ast_kind(arm_pat) == EXPR_ENUMPAT:
                    // Enum variant payload bindings, including nested enum/struct/
                    // tuple sub-patterns. Each binding gets its declared payload type.
                    bind_enum_pattern_idents(arm_pat, match_ti)
                if ast_kind(arm_pat) == EXPR_STRUCTPAT:
                    // Struct pattern field bindings: each ident subpattern gets the
                    // declared field type (Task 5b1).
                    bind_struct_pattern_idents(arm_pat, match_ti)
                if ast_kind(arm_pat) == EXPR_TUPLEPAT:
                    // Tuple pattern element bindings: each ident subpattern gets the
                    // actual tuple element type (Task 5b2).
                    bind_tuple_pattern_idents(arm_pat, match_ti)
                if ast_kind(arm_pat) == EXPR_IDENT:
                    // 绑定臂的值就是 scrutinee：类型取 scrutinee 类型（旧实现
                    // 一律 TI_INT，字符串/char/bool  scrutinee 会错型）。
                    // `T?` 匹配在 none 臂之后，绑定臂拿到的是值分支并已精化为 T
                    //（§10.13）；IR 侧同步做表示位解包。
                    bind_ti: mut = match_ti
                    if match_ti >= 0 && match_ti < g_type_count:
                        if get_type_kind(match_ti) == TYP_OPTIONAL:
                            if m_seen_none != 0:
                                bind_ti = get_type_data(match_ti)
                                // IR lowering marker: this binding arm unboxes the
                                // optional slot (rep bit dispatch) before binding.
                                ast_set_data(arm_pat, 1)
                    def_sym(ast_int_val(arm_pat), SYM_LOCAL, bind_ti, -1)
            push_borrow_scope()
            arm_ti := infer_expr(arm_body)
            pop_borrow_scope()
            if ai == 0:
                res = arm_ti
            else:
                // `match?` lowering starts with an injected `none => None` arm;
                // the match value must keep the optional value-arm type, not the
                // null-only type of that synthetic first arm.
                if res >= 0 && res < g_type_count && arm_ti >= 0 && arm_ti < g_type_count:
                    if get_type_kind(res) == TYP_NULL && get_type_kind(arm_ti) != TYP_NULL:
                        res = arm_ti
            pop_scope()
            an = ast_c(an)  // next arm via linked list
            ai = ai + 1
        // 穷尽性判定：引擎补集空性（预算前后隔离照 type_equal_engine 的窗口规则）。
        // 判定结果：0 = 不穷尽（诊断 + 具体反例变体名）；1 = 穷尽；-1 = 不判（非枚举域/不可映射
        // 模式/引擎未知），零诊断（判定约定：未知不得当不穷尽，也不得当穷尽）。
        ty_budget_reset(200000)
        m_verdict: mut = -1
        if m_unmappable == 0 && m_literal != 0:
            // 字面量域（int/string/char）无限；bool 也按设计要求显式列出 `_`/绑定臂。
            // 没有 irrefutable 臂 -> 不穷尽，不再静默放行。
            if m_wild != 0:
                m_verdict = 1
            else:
                m_verdict = 0
        else:
            m_verdict = sh_match_exhaustive(match_ti, m_pats, m_unmappable)
        ty_budget_reset(200000)
        // bool is a finite two-value domain: `true` + `false` arms cover it
        // without a wildcard. Guarded arms never enter the mask.
        if match_ti == TI_BOOL && m_bool_mask != 0:
            if m_bool_mask >= 3:
                m_verdict = 1
            else:
                m_verdict = 0
        // Tuple of bools: complete Cartesian product coverage is exhaustive.
        tb_arity := tuple_bool_pos_count(match_ti)
        if tb_arity > 0 && m_unmappable == 0:
            // k bool positions have 2^k combinations; the coverage mask has one
            // bit per combination, so "complete" is 2^(2^k) - 1.
            if m_tuple_mask == pow2i_mask(pow2i_mask(tb_arity)) - 1:
                m_verdict = 1
            else:
                m_verdict = 0
        if m_verdict == 0:
            mi: mut = -1
            msg: mut = "Non-exhaustive match"
            if m_literal != 0:
                // 字面量域没有具体变体可命名；保持与枚举反例同一诊断码。
                msg = msg + ": add a wildcard or binding arm"
            else if get_type_kind(match_ti) == TYP_OPTIONAL:
                // `T?` 两分支反例命名：0 = 有值（Some）/ 1 = null（None）
                mi = mc_first_missing(2)
                if mi == 0:
                    msg = msg + ": missing variant 'Some'"
                if mi == 1:
                    msg = msg + ": missing variant 'None'"
            else:
                ea := find_enum_row_of(match_ti)
                if ea >= 0:
                    mi = mc_first_missing(ei_variant_count(ea))
                if mi >= 0:
                    msg = msg + ": missing variant '" + istr_get(ei_variant_name(ea, mi)) + "'"
            check_error(EC_TM_EXHAUST, msg, ast_line(node), ast_col(node))
        if m_dup >= 0:
            check_warning(EC_TM_REDUNDANT, "Redundant match arm", ast_line(m_dup), ast_col(m_dup))
        mc_end(mc_save)   // 容量阶段 T3：覆盖位图出栈（清零本层位 + 回退长度）
        // Cache the inferred scrutinee type on the MATCH node for IR lowering.
        // +1 keeps 0 as the "absent" sentinel because TI_INT itself is 0.
        ast_set_data(node, match_ti + 1)
        return res

    if ast_kind(node) == EXPR_LET:
        var_ni := ast_a(node)
        type_node := ast_b(node)
        val_node := ast_c(node)
        fnval_let_record(var_ni, val_node)
        if val_node >= 0 && ast_kind(val_node) == EXPR_GO:
            chan_local_mark(var_ni)
        // Graph/function aliases are compile-time call targets, not runtime
        // values. Recognize them before the normal let inference path.
        ann_ti: mut = -1
        annot_fn: mut = 0
        if type_node >= 0:
            ann_ti = res_type_node(type_node)
            if is_fn_ti(ann_ti):
                annot_fn = 1
        val_k: mut = -1
        if val_node >= 0:
            val_k = ast_kind(val_node)
        graph_expr: mut = 0
        if val_k == EXPR_FNREF || val_k == EXPR_LAMBDA || val_k == EXPR_COMPOSE:
            graph_expr = 1
        else if val_k == EXPR_IDENT:
            vsi := find_sym(ast_int_val(val_node))
            if vsi >= 0 && sym_kind(vsi) == SYM_FN_ALIAS:
                graph_expr = 1
        if annot_fn != 0 || graph_expr != 0:
            if graph_expr == 0:
                check_error(EC_TF_ARG_TYPE, "Function type annotation requires a function, lambda, or composition", ast_line(node), ast_col(node))
                return TI_UNIT
            if type_node >= 0 && annot_fn == 0:
                check_error(EC_TF_ARG_TYPE, "Function alias cannot be annotated with a non-function type", ast_line(node), ast_col(node))
                return TI_UNIT
            if ast_data(node) != 0:
                check_error(EC_TF_ARG_TYPE, "Function alias cannot be mutable", ast_line(node), ast_col(node))
                return TI_UNIT
            expected: mut = -1
            if annot_fn != 0:
                expected = ann_ti
            fi := resolve_graph_func(val_node, expected, val_node)
            if fi < 0:
                return TI_UNIT
            // A capturing lambda is a runtime closure value, not a compile-time
            // aliasing target: bind it as an ordinary function-typed local so
            // calls go through the indirect-call ABI.
            if closure_cap_count_of(fi) > 0:
                csig := closure_user_sig(fi)
                if csig < 0:
                    check_error(EC_TF_ARG_TYPE, "Captured closure has no concrete signature", ast_line(node), ast_col(node))
                    return TI_UNIT
                if istr_get(var_ni) != "_":
                    def_let_sym(var_ni, csig, ast_data(node))
                    closure_mat_bind(fi, var_ni)
                return TI_UNIT
            sig := fn_sig_of_func(fi)
            if sig < 0:
                check_error(EC_TF_ARG_TYPE, "Function alias has no concrete signature", ast_line(node), ast_col(node))
                return TI_UNIT
            if annot_fn != 0 && !graph_type_equal(sig, ann_ti):
                check_error(EC_TF_ARG_TYPE, "Function alias signature mismatch", ast_line(node), ast_col(node))
                return TI_UNIT
            ast_set_type_val(node, LET_FLAG_FN_ALIAS)
            if istr_get(var_ni) != "_":
                def_sym(var_ni, SYM_FN_ALIAS, sig, fi)
                si := g_sym_count - 1
                sym_set_owner(si, g_cur_lib)
                sym_set_pub(si, 0)
                sym_set_mut(si, 0)
            return TI_UNIT
        // Resolve an ambiguous named relation literal from the binding's
        // explicit annotation before inferring the value (M1-B1).
        ti: mut = TI_UNIT
        if type_node >= 0:
            ti = res_type_node(type_node)
        if val_node >= 0:
            resolve_container_elements(val_node, ti)
            resolve_pending_relation_literal(val_node, ti)
        val_ti: mut = TI_UNIT
        if val_node >= 0:
            saved_expect := g_check_expect_value
            g_check_expect_value = 1
            val_ti = infer_expr(val_node)
            g_check_expect_value = saved_expect
            // Check if value is a borrow (&x or &mut x), record the holder
            if ast_kind(val_node) == EXPR_UNARY && ast_c(val_node) == UOP_REF:
                borrowed_ni := borrow_var_name(ast_a(val_node))
                if borrowed_ni >= 0:
                    mut_flag := ast_int_val(val_node)
                    record_borrow_holder(var_ni, borrowed_ni, mut_flag)
        if type_node < 0:
            ti = val_ti
        ti = adjust_ptr_annotation(type_node, ti, val_ti)
        // 值/注解兼容检查（豁免范围见 check_let_annot_compat 头注）
        check_let_annot_compat(node, val_node, val_ti, ti)
        if istr_get(var_ni) != "_":
            def_let_sym(var_ni, ti, ast_data(node))
            if ti == TI_DYN && val_node >= 0:
                grow_dyn_type_sets(g_sym_count)
                encodeField(g_dyn_type_sets, (g_sym_count - 1) * 8, 0, littleEndianField(8))
                dyn_set_type(g_sym_count - 1, val_ti)
        return TI_UNIT

    if ast_kind(node) == EXPR_RETURN:
        // 以发散语句收尾的路径，其类型是 never，不再是所返回值的类型。值仍必须推断，
        // 否则 return foo() 里的未定义名和类型错误诊断会消失；推断结果不参与本节点类型。
        if ast_a(node) >= 0:
            // M1-B1: a literal returned from a function with a declared result
            // type resolves against that type.
            resolve_container_elements(ast_a(node), g_cur_fn_ret_ti)
            resolve_pending_relation_literal(ast_a(node), g_cur_fn_ret_ti)
            saved_expect2 := g_check_expect_value
            g_check_expect_value = 1
            vt := infer_expr(ast_a(node))
            if ast_a(node) >= 0 && ast_kind(ast_a(node)) == EXPR_IDENT:
                rsi := find_sym(ast_int_val(ast_a(node)))
                if rsi >= 0 && (sym_kind(rsi) == SYM_LOCAL || sym_kind(rsi) == SYM_PARAM) && is_fn_ti(sym_type(rsi)):
                    fnuse_mark(rsi, 4)
            g_check_expect_value = saved_expect2
            // M2 error-set summary: `return Err e` contributes type(e).
            rvn := ast_a(node)
            if rvn >= 0 && ast_kind(rvn) == EXPR_ENUM_CONSTRUCTOR:
                if streq(istr_get(ast_a(rvn)), "Err") != 0:
                    earg := ast_b(rvn)
                    if earg >= 0:
                        m2_note_err(g_checker_current_fi, m2_err_name_of_node(ast_a(earg)))
            if g_infer_ret_active != 0 && g_infer_ret_ti == -2:
                g_infer_ret_ti = vt
            // nail3：逐 `return` 核对返回值 vs 当前函数的声明返回型（新通道，见全局注释）。
            // 码 = TF01（`EC_TF_RETURN`，与体检查同码，措辞区分成因）。
            // 三个假红风险：
            // 1. 泛型返回：g_cur_fn_ret_checked == 0 时不判，声明返回型是泛型形参。
            // 2. 错误传播：值侧是 ti_error() 时 type_compat_strict 源侧放行，不叠加第二条诊断。
            // 3. never 值侧，例如 return boom()：never 作源，放行。
            // 4. 既存语料的 bool 和 int 惯用法：比较表达式的类型是 bool，而声明返回型写 int。
            //    自源中存在这类代码。本检查的目标是类型族不匹配，例如 string 对 int，不覆盖
            //    0/1 惯用法，因此显式豁免 bool 和 int 互判。豁免只限这一对，不放宽其它组合。
            bool_int_idiom: mut = 0
            if (vt == TI_BOOL && g_cur_fn_ret_ti == TI_INT) || (vt == TI_INT && g_cur_fn_ret_ti == TI_BOOL):
                bool_int_idiom = 1
            if g_cur_fn_ret_checked != 0 && bool_int_idiom == 0:
                c := type_compat_strict(vt, g_cur_fn_ret_ti)
                if c != 1:
                    // A struct with an inferred (`.`) field is a family, not a
                    // single type: the body fixes the instantiation. Naming the
                    // bare struct in `-> T` cannot match it, so point at the
                    // form that does work.
                    family_hint: mut = 0
                    if get_type_kind(vt) == TYP_GENERIC_APPLY:
                        // TYP_GENERIC_APPLY stores the base type row in `data`,
                        // and the base row is TYP_NAMED, whose `data` is the name.
                        base_ti := get_type_data(vt)
                        if get_type_kind(base_ti) == TYP_NAMED && get_type_kind(g_cur_fn_ret_ti) == TYP_NAMED:
                            if get_type_data(base_ti) == get_type_data(g_cur_fn_ret_ti):
                                family_hint = 1
                    else if get_type_kind(vt) == TYP_NAMED && get_type_kind(g_cur_fn_ret_ti) == TYP_NAMED:
                        if get_type_data(vt) == get_type_data(g_cur_fn_ret_ti):
                            sfi := find_struct(get_type_data(vt))
                            if sfi >= 0 && si_generic_count(sfi) > 0:
                                family_hint = 1
                    if family_hint != 0:
                        check_error(EC_TF_RETURN, "Returned an instantiation of this struct, but the declared return type names the family; omit the return type to infer it from the body", ast_line(node), ast_col(node))
                    else:
                        diag_type_incompatible(c, EC_TF_RETURN, "Returned value type does not match the function's declared return type (" + type_display(vt) + " vs " + type_display(g_cur_fn_ret_ti) + ")", ast_line(node), ast_col(node))
        return TI_NEVER

    if ast_kind(node) == EXPR_ENUM_CONSTRUCTOR:
        name_idx := ast_a(node)
        first_arg := ast_b(node)
        arg_count := ast_c(node)
        // A qualified spelling `Enum::Variant` records the enum name in int_val
        // (+1, so 0 = unqualified). It selects that enum even when the bare
        // variant name is also declared by another enum; unqualified
        // constructors keep the historical newest-symbol behaviour.
        qual_ni := ast_int_val(node) - 1
        ctor_name := istr_get(name_idx)
        if streq(ctor_name, "Err") != 0:
            // V6 error-exit value: infer the error payload for diagnostics, but
            // the value is bottom (`never`) so any return slot accepts it. The
            // error-set/effect machinery is M2.
            an_e: mut = first_arg
            loop:
                if an_e < 0:
                    break
                infer_one_call_arg(ast_a(an_e))
                an_e = ast_b(an_e)
            return TI_NEVER
        si := find_gsym_kind(name_idx, SYM_FN)
        if si >= 0 && sym_kind(si) == SYM_FN:
            // M1-B3: enum variant payload args are checked against the declared
            // payload types (TM06/TM07). A same-named user function keeps the
            // plain inference path.
            if check_enum_ctor_args(node, name_idx, first_arg, arg_count) == 0:
                // Infer arg types (walk EXPR_ARG chain)
                an: mut = first_arg
                loop:
                    if an < 0:
                        break
                    infer_expr(ast_a(an))
                    an = ast_b(an)
            // 枚举构造器接入 S1P 台账。本分支同样会早退，需要在这里记录。
            //  变体不注册 FuncInfo，因此形参型取自枚举声明的变体携带值（`s1p_enum_ring`）。
            s1p_enum_ring(name_idx, first_arg, arg_count)
            if qual_ni >= 0:
                qsi := find_gsym_kind(qual_ni, SYM_TYPE)
                if qsi >= 0:
                    return sym_type(qsi)
            return sym_type(si) // enum type
        name := istr_get(name_idx)
        // ─── 内建可选构造器（退役内建 Option 注册后的解析路径）───
        // `Some`/`None` 是关键字（lexer.cr 的 T_SOME/T_NONE 仅由这两个词产出），因此本分派是
        // 关键字名分派，不是类型名分派：用户声明同名变体时上面的 SYM_FN 命中优先
        // （p20 语义保持：用户 `enum Option[T] { None, Some(T) }` 时 Some/None 仍是它的变体）。
        // 类型信息：`None` = TYP_NULL（null 单点类型，`T ∪ null` 里的 null）；`Some(x)` =
        // TYP_OPTIONAL(携带值行)，因此`Some(1)` 的类型 = `int?`（计划用例Some(1) 满足 int?）。
        // 表示方式：运行时形态沿用 EXPR_ENUM_CONSTRUCTOR 路径，ir_gen 生成 IR_MAKE_ENUM 和
        // 字段存；EXPR_TRY 的 IR 是内层表达式。本层只落实类型层的联合和可选语义，运行期
        // 表示统一（Some 值对裸值）尚未覆盖。
        if streq(name, "Some") != 0:
            at: mut = TI_UNIT
            if arg_count == 1 && first_arg >= 0:
                at = infer_expr(ast_a(first_arg))
            else if arg_count > 1:
                // 多携带值（`Some(a, b)`）：携带值行 = TYP_TUPLE（两趟落盘，照 EXPR_TUPLE 契约，
                // 元素推断自身可向 g_gen_apply_data 追加数据，不得边推边写；见该分支注记）。
                tis : string, mut = alloc(arg_count * 8)
                ai: mut = 0
                an2: mut = first_arg
                loop:
                    if ai >= arg_count:
                        break
                    ev: mut = TI_UNIT
                    if an2 >= 0:
                        ev = infer_expr(ast_a(an2))
                        an2 = ast_b(an2)
                    encodeField(tis, ai * 8, ev, littleEndianField(8))
                    ai = ai + 1
                ds := g_gen_apply_data_count
                grow_gen_apply_data(ds + arg_count)
                ai = 0
                loop:
                    if ai >= arg_count:
                        break
                    encodeField(g_gen_apply_data, (ds + ai) * 8, decodeField(tis, ai * 8, signedLittleEndianField(8)), littleEndianField(8))
                    ai = ai + 1
                g_gen_apply_data_count = ds + arg_count
                at = alloc_type(TYP_TUPLE, arg_count, ds)
            return alloc_type(TYP_OPTIONAL, at, 0)
        if streq(name, "None") != 0:
            return alloc_type(TYP_NULL, 0, 0)
        check_error(EC_N_UNDEFINED, "Undefined enum constructor '" + name + "'", ast_line(node), ast_col(node))
        return TI_UNIT

    if ast_kind(node) == EXPR_FIELD:
        obj := ast_a(node)
        field_ni := ast_int_val(node)
        obj_ti := infer_expr(obj)
        // Auto-deref: if obj is a reference type, unwrap to inner type
        actual_ti: mut = obj_ti
        if actual_ti >= 0 && actual_ti < g_type_count && get_type_kind(actual_ti) == TYP_REF:
            actual_ti = get_type_data(actual_ti)
        // `.len` on ordered sequences. Named structs with a real `len` field
        // fall through to the normal field lookup; the builtin claims only
        // array, slice and unresolved generic receivers. Strings deliberately
        // have no `.len`: their length is `strlen` from the standard library,
        // whose contract is a byte count and is not a character count.
        fnm := istr_get(field_ni)
        if streq(fnm, "len") != 0:
            klen := get_type_kind(actual_ti)
            if klen == TYP_ARRAY || klen == TYP_SLICE || klen == TYP_GENERIC_PARAM:
                ast_set_data(node, -1)
                ast_set_type_val(node, 0)
                ast_set_c(node, -1)
                return TI_INT
        // Handle generic apply: unwrap to base named type for struct lookup.
        // `apply_ti` keeps the generic apply row: field substitution needs the
        // arguments, and a `&self` receiver only becomes an apply after the
        // auto-deref above.
        apply_ti: mut = actual_ti
        if actual_ti >= 0 && actual_ti < g_type_count && get_type_kind(actual_ti) == TYP_GENERIC_APPLY:
            actual_ti = get_type_data(actual_ti)
        if actual_ti >= 0 && actual_ti < g_type_count && get_type_kind(actual_ti) == TYP_NAMED:
            struct_ni := get_type_data(actual_ti)
            si := find_struct(struct_ni)
            if si >= 0:
                // A hidden struct type can still flow across libraries through a
                // pub function's return value. Field access must not expose its
                // layout in that case.
                if g_cur_lib >= 0:
                    towner := decl_owner_for_unique(struct_ni)
                    if towner >= 0 && towner != g_cur_lib:
                        if lib_can_import(g_cur_lib, towner) == 0 || lib_export_find_kind(towner, decl_src_for_unique(struct_ni), SYM_TYPE) < 0:
                            check_error(EC_N_FIELD, "Undefined field '" + istr_get(field_ni) + "'", ast_line(node), ast_col(node))
                            return ti_error()
                fi: mut = 0
                loop:
                    if fi >= si_field_count(si):
                        break
                    if si_field_name(si, fi) == field_ni:
                        if g_cur_lib >= 0:
                            fowner := decl_owner_for_unique(struct_ni)
                            if fowner >= 0 && fowner != g_cur_lib && si_field_pub(si, fi) == 0:
                                check_error(EC_N_FIELD, "Undefined field '" + istr_get(field_ni) + "'", ast_line(node), ast_col(node))
                                return ti_error()
                        ast_set_data(node, fi)  // store field index for ir_gen
                        ast_set_c(node, struct_ni)  // store struct name for ELF backend
                        // Resolve field type, substituting generic params if needed
                        ft_node := si_field_type_node(si, fi)
                        if ft_node >= 0:
                            if ast_kind(ft_node) == EXPR_IDENT:
                                ft_name_idx := ast_int_val(ft_node)
                                // Check if this field type is a generic param (substitute if we have a generic apply)
                                if is_struct_generic(si, ft_name_idx) && get_type_kind(apply_ti) == TYP_GENERIC_APPLY:
                                    base_ti := get_type_data(apply_ti)
                                    ga_start := get_type_extra(apply_ti)
                                    ga_count := decodeField(g_gen_apply_data, ga_start * 8, signedLittleEndianField(8))
                                        // Find which generic param index
                                    gpi: mut = 0
                                    loop:
                                        if gpi >= si_generic_count(si):
                                            break
                                        if si_generic_name(si, gpi) == ft_name_idx:
                                                // Use the corresponding arg from the generic apply
                                            if gpi < ga_count:
                                                fti := decodeField(g_gen_apply_data, (ga_start + 1 + gpi) * 8, signedLittleEndianField(8))
                                                solve_mark_used(fti)
                                                return solve_resolve(fti)
                                            break
                                        gpi = gpi + 1
                            return res_type_node(ft_node)
                        return si_field_type(si, fi)
                    fi = fi + 1
        // Tuple field access: t.0, t.1
        if actual_ti >= 0 && actual_ti < g_type_count && get_type_kind(actual_ti) == TYP_TUPLE:
            field_name := istr_get(field_ni)
            idx := atoi(field_name)
            tc := get_type_data(actual_ti)
            if idx >= 0 && idx < tc:
                data_start := get_type_extra(actual_ti)
                if ast_data(node) != idx:
                    ast_set_data(node, idx)
                elem_ti := decodeField(g_gen_apply_data, (data_start + idx) * 8, signedLittleEndianField(8))
                // Numeric tuple indices reuse ast_c to carry the element type
                // row to ir_gen. Tuple elements are stored in exact form, so a
                // dex element must be read as TI_DEX_S: reading it as TI_INT
                // would make the tagged-int path untag a raw scaled word.
                ast_set_c(node, elem_ti)
                return elem_ti
        return TI_UNIT

    if ast_kind(node) == EXPR_INDEX:
        arr_ti := infer_expr(ast_a(node))
        idx_ti := infer_expr(ast_b(node))
        arr_kind := get_type_kind(arr_ti)
        // Tuple element access: p[0], p[1]. Tuple indices are positional and
        // compile-time, matching the `p.0` numeric-field form. The checker
        // stores the element index in data and the element type row in c so
        // ir_gen can emit the same aggregate load as a numeric field.
        if arr_kind == TYP_TUPLE:
            idx_node := ast_b(node)
            if ast_kind(idx_node) != EXPR_INT:
                check_error(EC_TK_INDEX, "tuple index must be an integer literal", ast_line(node), ast_col(node))
                return TI_UNIT
            idx := ast_int_val(idx_node)
            tc := get_type_data(arr_ti)
            if idx < 0 || idx >= tc:
                check_error(EC_R_OOB, "tuple index " + intStr(idx) + " out of bounds (arity " + intStr(tc) + ")", ast_line(node), ast_col(node))
                return TI_UNIT
            data_start := get_type_extra(arr_ti)
            elem_ti := decodeField(g_gen_apply_data, (data_start + idx) * 8, signedLittleEndianField(8))
            ast_set_data(node, idx)
            ast_set_c(node, elem_ti)
            return elem_ti
        // Range index: arr[low..high] -> slice type
        if ast_kind(ast_b(node)) == EXPR_RANGE:
            // 类别判定换位到序列形状（数组/切片同属 AK_SEQUENCE；
            // sh_shape_seq = ⊤ₖ(AK_SEQUENCE)，见 iface_registry.cr 的横切形状段）。
            // 固定性维度（N vs 视图）取自序列项的 b 槽（sh_seq_fixed_len_of_ti，表示层提示，
            // 语义判定不看 N：spec 第 5.1 节 + T1 的固定性位登记）。行为保持：仅固定长序列
            // （数组）在 range 下产视图；切片/非序列现状 = TI_UNIT（IP_INDEX_RANGE 未接线，
            // 登记数据 A.2 #15）。判定约定：形状 -1（不可译行）不折算，回落旧 kind 直比
            // （该处改动前由 `arr_kind == TYP_ARRAY` 独判，因此回落后逐条记录结论相同）。
            seq_ok: mut = iface_satisfies_term(arr_ti, sh_shape_seq())
            if seq_ok == -1 && arr_kind == TYP_ARRAY:
                seq_ok = 1
            if seq_ok == 1 && sh_seq_fixed_len_of_ti(arr_ti) >= 0:
                // F11：字面量切片界编译期验证（TK05/06 既有错误码）
                arr_len: mut = get_type_extra(arr_ti)
                rn := ast_b(node)
                if arr_len > 0 && ast_kind(ast_a(rn)) == EXPR_INT && ast_kind(ast_b(rn)) == EXPR_INT:
                    lo := ast_int_val(ast_a(rn))
                    hi := ast_int_val(ast_b(rn))
                    if lo < 0 || hi > arr_len:
                        check_error(EC_TK_SLICE_BOUNDS, "slice out of bounds: [" + intStr(lo) + ".." + intStr(hi) + "] (array length " + intStr(arr_len) + ")", ast_line(node), ast_col(node))
                    else if lo > hi:
                        check_error(EC_TK_SLICE_LEN, "slice length negative: [" + intStr(lo) + ".." + intStr(hi) + "]", ast_line(node), ast_col(node))
                return alloc_type(TYP_SLICE, get_type_data(arr_ti), 0)
            return TI_UNIT
        // Regular index: arr[i] or slice[i] -> element type
        if arr_kind == TYP_ARRAY:
            // F2：字面量索引编译期越界检查（数组长度编译期可知时）
            if ast_kind(ast_b(node)) == EXPR_INT:
                idx_val := ast_int_val(ast_b(node))
                arr_len: mut = get_type_extra(arr_ti)
                if arr_len > 0 && (idx_val < 0 || idx_val >= arr_len):
                    check_error(EC_R_OOB, "index out of bounds: " + intStr(idx_val) + " (array length " + intStr(arr_len) + ")", ast_line(node), ast_col(node))
            return get_type_data(arr_ti)
        if arr_kind == TYP_SLICE:
            return get_type_data(arr_ti)  // slice[i] -> element type
        if arr_ti == TI_STR:
            // A string is a byte sequence. Reject a statically known invalid
            // index instead of allowing a silent read past its terminator.
            if ast_kind(ast_a(node)) == EXPR_STRING && ast_kind(ast_b(node)) == EXPR_INT:
                string_len := istr_len(ast_int_val(ast_a(node)))
                string_idx := ast_int_val(ast_b(node))
                if string_idx < 0 || string_idx >= string_len:
                    check_error(EC_R_OOB, "string index out of bounds: " + intStr(string_idx) + " (length " + intStr(string_len) + ")", ast_line(node), ast_col(node))
            return TI_INT  // string[i] -> byte value
        // 后备检查使用横切形状满足判定：可索引形状为 ⊤ₖ(SEQUENCE) ∪ ⊤ₖ(STRING)，
        // 定义在 iface_registry.cr 的横切形状段。可达集是上方三个结果分支
        // （arr->elem+F2、slice->elem、str->int）之后的落空集；形状的拒绝集与该可达集逐条记录
        // 相等，由 selftest x2.indexable_matches_ops 和 idx.gate_deny_covers_fallback 检查。
        // 形状返回 -1 表示不可判，例如不可译行；此时不折算成 0 或 1，而是回落既有许可表，
        // 结论与改动前逐条记录相同。
        // A generic parameter's sequence shape is only known after
        // instantiation. The template body must not emit TK01 here: the
        // monomorphized instance carries the real array/slice type. Keep the
        // existing int fallback so int-element templates type-check; non-int
        // element bodies are resolved on the specialized AST.
        if get_type_kind(arr_ti) == TYP_GENERIC_PARAM:
            return TI_INT
        idx_ok: mut = iface_satisfies_term(arr_ti, sh_shape_indexable())
        if idx_ok == -1:
            idx_ok = iface_permits(iface_kind_of(arr_ti), IP_INDEX)
        if idx_ok != 1:
            check_error(EC_TK_INDEX, "Cannot index non-array type", ast_line(node), ast_col(node))
        return TI_INT

    if ast_kind(node) == EXPR_ASSIGN:
        target := ast_a(node)
        val := ast_b(node)
        // Immutable bindings: `:=` and un-tagged `: T =` are not assignable.
        // Parameters, match bindings and loop variables carry the compatible
        // default (mutable); only EXPR_LET/global declarations set mut = 0.
        if ast_kind(target) == EXPR_IDENT:
            tsi := find_sym(ast_int_val(target))
            if tsi >= 0 && sym_mut_field(tsi) == 0:
                check_error(EC_TA_IMMUTABLE, "Cannot assign to immutable variable '" + istr_get(ast_int_val(target)) + "'", ast_line(node), ast_col(node))
        // Writes through a dereference require the writable pointer/reference
        // permission. `unsafe` only relaxes the address-source check; it does
        // not turn a read-only `*T` / `&T` into a writable view.
        tt: mut = TI_UNIT
        if ast_kind(target) == EXPR_UNARY && ast_c(target) == UOP_DEREF:
            pt := infer_expr(ast_a(target))
            pk := get_type_kind(pt)
            if pk == TYP_PTR:
                if ptr_mut(get_type_extra(pt)) == 0:
                    check_error(EC_TU_DEREF, "Cannot write through read-only pointer type " + type_display(pt), ast_line(target), ast_col(target))
                tt = get_type_data(pt)
            else if pk == TYP_REF:
                // Reference write permission is the existing M0/M1 behavior in
                // this batch; only the raw-pointer permission is new here.
                tt = get_type_data(pt)
            else:
                tt = infer_expr(target)
        else:
            tt = infer_expr(target)
        vt := infer_expr(val)
        // A generic method body often relates a receiver field to a parameter:
        // `self.values = v`. The template defers the assignment, but the
        // relation is recorded so a call site can solve the receiver's type
        // variables from the bound argument type.
        if ast_kind(target) == EXPR_FIELD:
            objn := ast_a(target)
            if objn >= 0 && ast_kind(objn) == EXPR_IDENT:
                if streq(istr_get(ast_int_val(objn)), "self") != 0:
                    if cur_fn_is_generic() != 0:
                        rel_add(g_checker_current_fi, ast_c(target), ast_data(target), vt)
        if tt == TI_DYN:
            // dyn assignment: track the RHS type, skip strict type check
            if ast_kind(target) == EXPR_IDENT:
                target_ni := ast_int_val(target)
                target_si := find_sym(target_ni)
                if target_si >= 0:
                    dyn_set_type(target_si, vt)
        else:
            // Generic templates defer assignment compatibility to the
            // monomorphized instance, where element/field types are concrete.
            if cur_fn_is_generic() == 0:
                if ti_has_solver(tt) != 0:
                    // The target still contains a solver variable: this write is
                    // a constraint, not a strict compatibility check.
                    if !unify_types(tt, vt):
                        check_error(EC_TA_ASSIGN, "Assignment type mismatch", ast_line(node), ast_col(node))
                else:
                    // 参序归一：赋值 = 目标(tt) ← 值(vt)，因此源 = vt，目标 = tt
                    // Assignment keeps declaration identity (legacy named face);
                    // structural width compatibility is for call/annotation
                    // positions, not assignment.
                    compat := type_compat_nominal_assign(vt, tt)
                    if compat != 1:
                        diag_type_incompatible(compat, EC_TA_ASSIGN, "Assignment type mismatch", ast_line(node), ast_col(node))
        return vt

    if ast_kind(node) == EXPR_STRUCT:
        // Struct literal: a = name idx, b = first field wrapper, c = field count.
        // wrapper 在 g_ast 中连续，wrapper.a 是字段值节点。不能按偏移取下一个节点当字段值：
        // 复合字段值（调用或字面量）占多个槽，会整体错位并产生值错误且不报错。
        // wrapper.b 是字段名 idx，parser 写入，-1 表示没有名字信息。名字齐备时校验未知字段
        // TS02、重复字段 TS04、缺字段 TS01，并用 type_compat_strict 比对字段类型 TS03。
        // 值按名字绑定到声明下标，ir_gen 也按名字取字段位。名字缺失时回落位序，不做名字类校验。
        name_ni := ast_a(node)
        pre_si := ast_int_val(node)
        si: mut = -1
        if pre_si >= 0:
            // Expected-type propagation already resolved this literal (M1-B1).
            si = pre_si
        else:
            si = find_struct_by_name(name_ni)
        ast_set_data(node, si)
        if si < 0:
            if name_ni == v6_rel_pending_ni():
                check_error(EC_TG_AMBIG, "Ambiguous named relation literal: annotate the target type or use a type-unique field set", ast_line(node), ast_col(node))
            else:
                check_error(EC_N_UNDEFINED, "Undefined type '" + istr_get(name_ni) + "'", ast_line(node), ast_col(node))
        c := ast_c(node)
        w0 := ast_b(node)
        // 名字信息齐备？（parser 恒写；克隆体丢名字 -> 回落位序、不做名字类校验）
        named: mut = 0
        if w0 >= 0 && c > 0:
            named = 1
            ni2: mut = 0
            loop:
                if ni2 >= c:
                    break
                if ast_b(w0 + ni2) < 0:
                    named = 0
                    break
                ni2 = ni2 + 1
        // didx[i] = 字面量第 i 个字段 -> 声明字段下标（默认位序 = 无名字信息时的既有语义）
        didx : string, mut = alloc((c + 1) * 8)
        i: mut = 0
        loop:
            if i >= c:
                break
            encodeField(didx, i * 8, i, littleEndianField(8))
            i = i + 1
        if si >= 0 && (named != 0 || c == 0):
            // ── 名字 -> 声明下标：未知字段 / 重复字段 / 缺字段 ──
            fc := si_field_count(si)
            used : string, mut = alloc((fc + 1) * 8)
            j: mut = 0
            loop:
                if j >= fc:
                    break
                encodeField(used, j * 8, 0, littleEndianField(8))
                j = j + 1
            if named != 0:
                i = 0
                loop:
                    if i >= c:
                        break
                    nn := ast_b(w0 + i)
                    jdi: mut = struct_field_index_by_name(si, nn)
                    if jdi >= 0 && g_cur_lib >= 0:
                        sowner := decl_owner_for_unique(si_name(si))
                        if sowner >= 0 && sowner != g_cur_lib && si_field_pub(si, jdi) == 0:
                            check_error(EC_TS_UNKNOWN_FIELD, "Unknown field '" + istr_get(nn) + "' in struct literal " + istr_get(name_ni), ast_line(w0 + i), ast_col(w0 + i))
                            encodeField(used, jdi * 8, 1, littleEndianField(8))
                            jdi = -1
                    if jdi < 0:
                        check_error(EC_TS_UNKNOWN_FIELD, "Unknown field '" + istr_get(nn) + "' in struct literal " + istr_get(name_ni), ast_line(w0 + i), ast_col(w0 + i))
                    else:
                        if decodeField(used, jdi * 8, signedLittleEndianField(8)) != 0:
                            check_error(EC_TS_FIELD_DUP, "Field '" + istr_get(nn) + "' initialized more than once", ast_line(w0 + i), ast_col(w0 + i))
                        encodeField(used, jdi * 8, 1, littleEndianField(8))
                        encodeField(didx, i * 8, jdi, littleEndianField(8))
                    i = i + 1
            j = 0
            loop:
                if j >= fc:
                    break
                if decodeField(used, j * 8, signedLittleEndianField(8)) == 0:
                    // A generic-parameter field may be a witness: its value is
                    // omitted at construction and its size is zero when it is
                    // never read. Whether it really is a witness is decided by
                    // the whole-program field-use pass after checking, so the
                    // missing-field diagnostic waits for that pass.
                    skip_missing: mut = 0
                    dtn0 := si_field_type_node(si, j)
                    if dtn0 >= 0 && ast_kind(dtn0) == EXPR_IDENT:
                        if is_struct_generic(si, ast_int_val(dtn0)) != 0:
                            skip_missing = 1
                    if skip_missing == 0:
                        // 只报第一个缺字段（同一程序员错误不刷屏）
                        check_error(EC_TS_MISSING_FIELD, "Missing field '" + istr_get(si_field_name(si, j)) + "' in struct literal " + istr_get(name_ni), ast_line(node), ast_col(node))
                        break
                j = j + 1
        // ── 值类型逐个推断（一次/字段：infer_expr 有副作用，勿重复推断；结构体名未找到时
        //  也要推断，嵌套诊断和 dyn 记录等副作用在此，不能丢弃）──
        vts : string, mut = alloc((c + 1) * 8)
        i = 0
        loop:
            if i >= c:
                break
            if w0 >= 0:
                encodeField(vts, i * 8, infer_expr(w0 + i), littleEndianField(8))
            i = i + 1
        if si >= 0:
            gc := si_generic_count(si)
            if gc > 0:
                // ── 泛型结构体：字段类型 = 泛型参数 -> 绑定（重复绑定走 unify 已绑定路径比对）──
                g_gen_map_count = 0
                g_gen_map_cap = 0
                i = 0
                loop:
                    if i >= c:
                        break
                    jdi := decodeField(didx, i * 8, signedLittleEndianField(8))
                    if jdi >= 0 && jdi < si_field_count(si):
                        dtn := si_field_type_node(si, jdi)
                        if dtn >= 0 && ast_kind(dtn) == EXPR_IDENT && is_struct_generic(si, ast_int_val(dtn)):
                            pt := alloc_type(TYP_GENERIC_PARAM, ast_int_val(dtn), 0)
                            if !unify_types(pt, decodeField(vts, i * 8, signedLittleEndianField(8))):
                                check_error(EC_TS_FIELD_TYPE, "Field '" + istr_get(si_field_name(si, jdi)) + "': expected " + istr_get(ast_int_val(dtn)) + ", got " + type_display(decodeField(vts, i * 8, signedLittleEndianField(8))), ast_line(w0 + i), ast_col(w0 + i))
                    i = i + 1
            // ── 非参数声明类型：值类型 vs 声明类型比对（两侧任一含未实例化泛型参数 -> 跳过）──
            i = 0
            loop:
                if i >= c:
                    break
                jdi := decodeField(didx, i * 8, signedLittleEndianField(8))
                if jdi >= 0 && jdi < si_field_count(si):
                    dtn := si_field_type_node(si, jdi)
                    is_param: mut = 0
                    if dtn >= 0 && ast_kind(dtn) == EXPR_IDENT && is_struct_generic(si, ast_int_val(dtn)):
                        is_param = 1
                    if is_param == 0 && type_node_mentions_struct_param(si, dtn) == 0:
                        vt := decodeField(vts, i * 8, signedLittleEndianField(8))
                        if ti_has_generic_param(vt) == 0:
                            dt := res_type_node(dtn)
                            if ti_has_generic_param(dt) == 0:
                                // 参序归一：源 = 值类型(vt)，目标 = 声明类型(dt)
                                verdict := type_compat_strict(vt, dt)
                                if verdict != 1:
                                    diag_type_incompatible(verdict, EC_TS_FIELD_TYPE, "Field '" + istr_get(si_field_name(si, jdi)) + "': expected " + type_display(dt) + ", got " + type_display(vt), ast_line(w0 + i), ast_col(w0 + i))
                i = i + 1
            if gc > 0:
                // 结果类型 TYP_GENERIC_APPLY：实参按参数声明序取映射。按字面量字段序写映射
                // 会在参数序和字段序不同时造成实参错位。
                base_ti := alloc_named_type(si_name(si))
                ds := g_gen_apply_data_count
                grow_gen_apply_data(ds + 1 + gc)
                g_gen_apply_data_count = ds + 1
                found: mut = 0
                g: mut = 0
                loop:
                    if g >= gc:
                        break
                    pni := si_generic_name(si, g)
                    bind: mut = -1
                    mi: mut = 0
                    loop:
                        if mi >= g_gen_map_count:
                            break
                        if decodeField(g_gen_map_names, mi * 8, signedLittleEndianField(8)) == pni:
                            bind = decodeField(g_gen_map_types, mi * 8, signedLittleEndianField(8))
                            break
                        mi = mi + 1
                    // A missing binding becomes a deferred solver variable.
                    // Later use points (field projection/assignment, method
                    // calls) bind it; aliases share the same apply-data slot.
                    if bind < 0:
                        bind = solve_new(ast_line(node), ast_col(node))
                    slot := (ds + 1 + found) * 8
                    encodeField(g_gen_apply_data, slot, bind, littleEndianField(8))
                    if solve_is_var(bind) != 0:
                        solve_register_slot(bind, slot, ast_line(node), ast_col(node))
                    found = found + 1
                    g = g + 1
                encodeField(g_gen_apply_data, ds * 8, found, littleEndianField(8))
                g_gen_apply_data_count = ds + 1 + found
                sti0 := alloc_type(TYP_GENERIC_APPLY, base_ti, ds)
                ast_ti_set(node, sti0)
                return sti0
            sti1 := alloc_named_type(si_name(si))
            ast_ti_set(node, sti1)
            return sti1
        // 结构体名未找到：既有行为（不在此报错，返回具名类型）
        return alloc_named_type(name_ni)

    if ast_kind(node) == V6_SPREAD:
        // `...expr` inside a sequence literal. The element relation is the
        // spread source's element type; unsupported sources stay unit so the
        // acceptance-only M0-5 batch does not invent a sequence.
        inner_ti := infer_expr(ast_a(node))
        ik := get_type_kind(inner_ti)
        if ik == TYP_ARRAY || ik == TYP_SLICE:
            return get_type_data(inner_ti)
        return TI_UNIT

    if ast_kind(node) == V6_PROJECTION:
        // V6 `base.{a, b}`. Single-field projection lowers to the selected
        // field read; multi-field projection builds a hidden structural
        // relation carrying exactly the selected members. Both lower to
        // existing IR shapes (EXPR_FIELD / EXPR_STRUCT), so build/run uses the
        // same aggregate paths as `base.a` and `Type { ... }`.
        obj := ast_a(node)
        base_ti := infer_expr(obj)
        if get_type_kind(base_ti) != TYP_NAMED:
            check_error(EC_TA_TUPLE_ARITY, "relation projection requires a named relation base", ast_line(node), ast_col(node))
            return TI_UNIT
        base_ni := get_type_data(base_ti)
        si := find_struct(base_ni)
        if si < 0:
            check_error(EC_N_UNDEFINED, "Undefined type '" + istr_get(base_ni) + "'", ast_line(node), ast_col(node))
            return TI_UNIT
        fields := ast_b(node)
        n := v6_list_count(fields)
        if n == 0:
            check_error(EC_N_FIELD, "projection requires at least one member", ast_line(node), ast_col(node))
            return TI_UNIT
        idxs : string, mut = alloc(n * 8)
        fnis : string, mut = alloc(n * 8)
        i: mut = 0
        loop:
            if i >= n:
                break
            fni := ast_int_val(v6_list_at(fields, i))
            fi: mut = -1
            j: mut = 0
            loop:
                if j >= si_field_count(si):
                    break
                if si_field_name(si, j) == fni:
                    fi = j
                    break
                j = j + 1
            if fi < 0:
                check_error(EC_N_FIELD, "Undefined field '" + istr_get(fni) + "' in projection", ast_line(node), ast_col(node))
                return TI_UNIT
            encodeField(idxs, i * 8, fi, littleEndianField(8))
            encodeField(fnis, i * 8, fni, littleEndianField(8))
            i = i + 1
        if n == 1:
            fi0 := decodeField(idxs, 0, signedLittleEndianField(8))
            ftn0 := si_field_type_node(si, fi0)
            fti0: mut = si_field_type(si, fi0)
            if ftn0 >= 0:
                fti0 = res_type_node(ftn0)
            ast_set_kind(node, EXPR_FIELD)
            ast_set_a(node, obj)
            ast_set_b(node, 0)
            ast_set_c(node, base_ni)
            ast_set_int_val(node, decodeField(fnis, 0, signedLittleEndianField(8)))
            ast_set_type_val(node, 0)
            ast_set_data(node, fi0)
            ast_ti_set(node, fti0)
            return fti0
        // Multi-field: deterministic hidden struct name and field rows.
        sname: mut = "$proj$" + istr_get(base_ni)
        i = 0
        loop:
            if i >= n:
                break
            sname = sname + "$" + istr_get(decodeField(fnis, i * 8, signedLittleEndianField(8)))
            i = i + 1
        synth_ni := str_intern(sname)
        ssi: mut = find_struct(synth_ni)
        if ssi < 0:
            ssi = add_struct(sname, ast_line(node))
            i = 0
            loop:
                if i >= n:
                    break
                fi2 := decodeField(idxs, i * 8, signedLittleEndianField(8))
                fni2 := decodeField(fnis, i * 8, signedLittleEndianField(8))
                ftn2 := si_field_type_node(si, fi2)
                fti2: mut = si_field_type(si, fi2)
                if ftn2 >= 0:
                    fti2 = res_type_node(ftn2)
                si_set_field_name(ssi, i, fni2)
                si_set_field_type(ssi, i, fti2)
                si_set_field_type_node(ssi, i, ftn2)
                i = i + 1
            encodeField(g_structs, ssi * ESZ_STRUCTINFO + OFF_SI_FIELD_COUNT, n, littleEndianField(8))
            si_commit_fields(ssi, n)
        // Field reads first, then contiguous EXPR_NONE wrappers (EXPR_STRUCT
        // contract: wrappers are a contiguous run).
        vals : string, mut = alloc(n * 8)
        i = 0
        loop:
            if i >= n:
                break
            fi3 := decodeField(idxs, i * 8, signedLittleEndianField(8))
            ftn3 := si_field_type_node(si, fi3)
            fti3: mut = si_field_type(si, fi3)
            if ftn3 >= 0:
                fti3 = res_type_node(ftn3)
            fn3 := alloc_node(EXPR_FIELD, obj, 0, 0, decodeField(fnis, i * 8, signedLittleEndianField(8)), 0, 0, ast_line(node), ast_col(node))
            ast_set_c(fn3, base_ni)
            ast_set_data(fn3, fi3)
            ast_ti_set(fn3, fti3)
            encodeField(vals, i * 8, fn3, littleEndianField(8))
            i = i + 1
        first_wrapper: mut = -1
        i = 0
        loop:
            if i >= n:
                break
            w := alloc_node(EXPR_NONE, decodeField(vals, i * 8, signedLittleEndianField(8)), 0, 0, 0, 0, 0, ast_line(node), ast_col(node))
            if i == 0:
                first_wrapper = w
            i = i + 1
        ast_set_kind(node, EXPR_STRUCT)
        ast_set_a(node, synth_ni)
        ast_set_b(node, first_wrapper)
        ast_set_c(node, n)
        ast_set_int_val(node, -1)
        ast_set_type_val(node, 0)
        ast_set_data(node, ssi)
        synth_ti := alloc_named_type(synth_ni)
        ast_ti_set(node, synth_ti)
        return synth_ti

    if ast_kind(node) == V6_RELATION_UPDATE:
        // V6 `base... { ... }`. Validate the base and every patch entry, then
        // keep the base relation type. The value is a new relation; runtime
        // copy/update construction is a later milestone.
        base_ti := infer_expr(ast_a(node))
        entries := ast_b(node)
        n := v6_list_count(entries)
        i: mut = 0
        loop:
            if i >= n:
                break
            e := v6_list_at(entries, i)
            ek := ast_kind(e)
            if ek == V6_DYN_NAMED:
                vt := infer_expr(ast_a(e))
                if get_type_kind(base_ti) == TYP_NAMED:
                    si := find_struct(get_type_data(base_ti))
                    fni := ast_int_val(e)
                    fi: mut = -1
                    if si >= 0:
                        j: mut = 0
                        loop:
                            if j >= si_field_count(si):
                                break
                            if si_field_name(si, j) == fni:
                                fi = j
                                break
                            j = j + 1
                    if fi < 0:
                        check_error(EC_N_FIELD, "Undefined field '" + istr_get(fni) + "' in relation update", ast_line(e), ast_col(e))
                    else:
                        ftn := si_field_type_node(si, fi)
                        if ftn >= 0:
                            dt := res_type_node(ftn)
                            if ti_has_generic_param(vt) == 0 && ti_has_generic_param(dt) == 0:
                                verdict := type_compat_strict(vt, dt)
                                if verdict != 1:
                                    diag_type_incompatible(verdict, EC_TS_FIELD_TYPE, "Field '" + istr_get(fni) + "': expected " + type_display(dt) + ", got " + type_display(vt), ast_line(e), ast_col(e))
            else if ek == V6_DYN_STATIC || ek == V6_DYN_COMPUTED:
                infer_expr(ast_a(e))
                infer_expr(ast_b(e))
            else if ek == V6_DYN_SPREAD:
                infer_expr(ast_a(e))
            i = i + 1
        ast_ti_set(node, base_ti)
        return base_ti

    if ast_kind(node) == V6_DYN_RELATION:
        // V6 `{...}` dynamic mapping. M0-5 fixes the front-end acceptance;
        // the runtime map representation is a later milestone. Infer every
        // key/value so undefined names and type errors inside entries are
        // still diagnosed, then give the literal the unit placeholder.
        entries := ast_a(node)
        n := v6_list_count(entries)
        i: mut = 0
        loop:
            if i >= n:
                break
            e := v6_list_at(entries, i)
            ek := ast_kind(e)
            if ek == V6_DYN_STATIC || ek == V6_DYN_COMPUTED:
                infer_expr(ast_a(e))
                infer_expr(ast_b(e))
            else if ek == V6_DYN_NAMED || ek == V6_DYN_SPREAD:
                infer_expr(ast_a(e))
            i = i + 1
        return TI_UNIT

    if ast_kind(node) == EXPR_ARRAY:
        // Array literal: a = first wrapper（连续）, b = elem count. wrapper.a 是元素值节点。
        // 不能按偏移取相邻节点当元素：复合元素子树占多个槽，会整体错位并产生类型或值错误。
        // 首元素类型作为元素类型（空字面量沿用 int），后续元素逐个与首元素比对，错误码 TK02。
        // 这样异质字面量不会通过，也不会让元素类型随最后一个元素漂移。
        elem_ti: mut = TI_INT   // 空字面量 []：沿用旧默认
        has_spread: mut = 0
        ei: mut = 0
        en: mut = ast_a(node)
        loop:
            if ei >= ast_b(node):
                break
            if en >= 0:
                if ast_kind(ast_a(en)) == V6_SPREAD:
                    has_spread = 1
                eti := infer_expr(en)
                if ei == 0:
                    elem_ti = eti
                else:
                    // 两侧任一含未实例化泛型参数 -> 跳过（不假拒，见 ti_has_generic_param）
                    if ti_has_generic_param(elem_ti) == 0 && ti_has_generic_param(eti) == 0:
                        // 参序归一：源 = 本元素(eti)，目标 = 首元素定下的元素类型(elem_ti)
                        verdict := type_compat_strict(eti, elem_ti)
                        if verdict != 1:
                            diag_type_incompatible(verdict, EC_TK_ELEM_TYPE, "Expected array element type " + type_display(elem_ti) + ", got " + type_display(eti), ast_line(en), ast_col(en))
                en = en + 1
            ei = ei + 1
        // `[T; N]` is an inline storage representation hint, not a type
        // constructor. Its semantics belong to product types, sequence types with
        // length constraints, or F11 length facts. See the full note at
        // res_type_node's EXPR_ARRAY branch.
        if has_spread != 0:
            // A spread makes the literal dynamic-length. The static `b` count
            // counts spread entries as one element and must not become the
            // array length.
            ati0 := alloc_type(TYP_SLICE, elem_ti, 0)
            ast_ti_set(node, ati0)
            return ati0
        ati0 := alloc_type(TYP_ARRAY, elem_ti, ast_b(node))
        ast_ti_set(node, ati0)
        return ati0

    if ast_kind(node) == EXPR_BREAK:
        return TI_NEVER   // 发散出口，类型为 never
    if ast_kind(node) == EXPR_CONTINUE:
        return TI_NEVER   // 同上
    if ast_kind(node) == EXPR_WILDCARD:
        return TI_UNIT
    if ast_kind(node) == EXPR_UNSAFE:
        push_unsafe_scope()
        ret := infer_expr(ast_a(node))
        pop_unsafe_scope()
        return ret
    if ast_kind(node) == EXPR_TRY:
        // ? 解包按类型项结构处理，不按基名字符串判断。语义：T? = T ∪ null，
        // 解包取非 null 的析取支。记录数据有两种承载：
        //   TYP_OPTIONAL（data = 内层行）-> 返回内层 T；
        //   TYP_NULL（null 单点类型，无值可取）-> 不解包，返回原行。解包 null 的结果是空类型，
        //   但本层的 never 和 ⊥ 行在引擎侧不是真 ⊥（AK_NEVER 仍按原子类判包含），判 never
        //   会引入新的拒绝路径，因此保守不动。None? 的类型仍是 null 自身。
        // 其余命名行、泛型应用行和原生行一律不解包。用户枚举不按名字猜语义。
        inner_ti := infer_expr(ast_a(node))
        if get_type_kind(inner_ti) == TYP_OPTIONAL:
            return get_type_data(inner_ti)
        return inner_ti
    if ast_kind(node) == EXPR_STRUCTPAT:
        // Patterns are not value expressions. Match-arm validation/binding lives
        // in the EXPR_MATCH branch (check_struct_pattern / bind_struct_pattern_idents).
        return TI_UNIT
    if ast_kind(node) == EXPR_TUPLEPAT:
        // Tuple patterns are not value expressions either. Match-arm
        // validation/binding lives in EXPR_MATCH (check_tuple_pattern /
        // bind_tuple_pattern_idents).
        return TI_UNIT
    if ast_kind(node) == EXPR_AS:
        // `expr cast Type`: whitelist only. The old behavior accepted every
        // type pair and copied the bits, which is silent reinterpretation
        // (`1.5 as int` returned 96), not a conversion.
        inner_ti := infer_expr(ast_a(node))
        type_node := ast_b(node)
        target_ti := res_type_node(type_node)
        if inner_ti < 0 || target_ti < 0:
            return ti_error()
        if inner_ti == TI_NEVER:
            return target_ti
        if inner_ti == target_ti:
            return target_ti
        inner_kind := get_type_kind(inner_ti)
        target_kind := get_type_kind(target_ti)
        // int <-> dex. The conversion is exact by construction; the generator
        // emits I2F/F2I.
        if inner_ti == TI_INT && target_ti == TI_DEX:
            return TI_DEX
        if inner_ti == TI_DEX && target_ti == TI_INT:
            return TI_INT
        // int <-> char. Temporary: the runtime value of char is the intern
        // index, not a code point. Kept because match compares character
        // literals through this conversion; see the 2026-10-27 cast plan.
        if inner_ti == TI_INT && target_ti == TI_CHAR:
            return TI_CHAR
        if inner_ti == TI_CHAR && target_ti == TI_INT:
            return TI_INT
        // Pointer family. The cast itself is not the safety boundary: an
        // external address may be formed anywhere, and the dereference check
        // (TU03) requires `unsafe`. Permission, however, only narrows:
        // `*mut T` may be viewed as `*T`, while `*T` / `&T` cannot be cast to
        // `*mut T`. Integer sources form a free pointer, so the explicit target
        // annotation chooses the write permission (and the address space is
        // external, which keeps the dereference under `unsafe`).
        if target_kind == TYP_PTR:
            tgt_mut := ptr_mut(get_type_extra(target_ti))
            asp: mut = 1
            src_mut: mut = tgt_mut
            if inner_kind == TYP_PTR:
                asp = ptr_asp(get_type_extra(inner_ti))
                src_mut = ptr_mut(get_type_extra(inner_ti))
            else if inner_kind == TYP_REF:
                asp = 0
                src_mut = get_type_extra(inner_ti)
            else if inner_ti == TI_STR:
                // alloc() returns a string buffer; viewing it as a pointer is
                // the tracked-pointer path, not an external address. A buffer
                // is writable storage, so a *mut view is a narrowing cast.
                asp = 0
                src_mut = 1
            else if inner_ti != TI_INT:
                check_error(EC_TA_CAST, "cast from " + type_display(inner_ti) + " to " + type_display(target_ti) + " is not allowed", ast_line(node), ast_col(node))
                return ti_error()
            if src_mut < tgt_mut:
                check_error(EC_TA_CAST, "cast to " + type_display(target_ti) + " would add write permission", ast_line(node), ast_col(node))
                // Keep the IR well typed for the diagnostics pass; the compile
                // already fails, so no artifact is produced.
            // The target annotation decides the result permission; the source
            // side only gates whether the cast is legal (narrowing or equal).
            src_mut = tgt_mut
            return alloc_type(TYP_PTR, get_type_data(target_ti), ptr_extra(asp, src_mut))
        check_error(EC_TA_CAST, "cast from " + type_display(inner_ti) + " to " + type_display(target_ti) + " is not allowed", ast_line(node), ast_col(node))
        return ti_error()
    if ast_kind(node) == EXPR_STMT:
        infer_expr(ast_a(node))
        return TI_UNIT
    if ast_kind(node) == EXPR_TUPLE:
        // Tuple: create a TYP_TUPLE type with element types
        // F5 契约：a=首 wrapper（g_ast 中连续）、b=元素个数；wrapper.a = 元素值节点。
        // 复合元素（如 [1,2,3]）的值节点自身不连续，必须经 wrapper 解引用，
        // 直读 `elem_idx + e` 会把元素子节点当元素（类型错录 -> 假拒 + soundness 漏放）。
        elem_idx := ast_a(node)
        ec: mut = ast_b(node)
        // 元素类型分两趟记录。先逐个推断；元素推断可能向 g_gen_apply_data 追加数据，
        // 例如嵌套元组、泛型应用和泛型结构字面量的 g_gen_map 段。推断完再一次性连续落盘。
        // 在循环前取 data_start 边推边写会让前面的元素追加的数据顶开后续元素的位置，
        // extra 和实际位置错位。例如 ((2,3),1) 的元素表会被读成内层元组的字段。
        tis : string, mut = alloc(ec * 8)
        e: mut = 0
        loop:
            if e >= ec:
                break
            wn: mut = -1
            if elem_idx >= 0:
                wn = ast_a(elem_idx + e)
            encodeField(tis, e * 8, infer_expr(wn), littleEndianField(8))
            e = e + 1
        data_start := g_gen_apply_data_count
        grow_gen_apply_data(data_start + ec)
        e = 0
        loop:
            if e >= ec:
                break
            encodeField(g_gen_apply_data, (data_start + e) * 8, decodeField(tis, e * 8, signedLittleEndianField(8)), littleEndianField(8))
            e = e + 1
        g_gen_apply_data_count = data_start + ec
        tti0 := alloc_type(TYP_TUPLE, ec, data_start)
        ast_ti_set(node, tti0)
        return tti0

    if ast_kind(node) == EXPR_AT:
        name_ni := ast_a(node)
        name := istr_get(name_ni)
        args := ast_b(node)

        // @sizeOf(T) — 1 type argument
        if streq(name, "sizeOf") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@sizeOf requires a type argument", ast_line(node), ast_col(node))
                return ti_error()
            ti := res_type_node(args)
            if ti < 0:
                check_error(EC_N_UNDEFINED, "@sizeOf: unknown type", ast_line(node), ast_col(node))
                return ti_error()
            return TI_INT

        // @alignOf(T) — 1 type argument
        if streq(name, "alignOf") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@alignOf requires a type argument", ast_line(node), ast_col(node))
                return ti_error()
            ti := res_type_node(args)
            if ti < 0:
                check_error(EC_N_UNDEFINED, "@alignOf: unknown type", ast_line(node), ast_col(node))
                return ti_error()
            return TI_INT

        // @fields(T) — 1 type argument, returns []string
        if streq(name, "fields") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@fields requires a type argument", ast_line(node), ast_col(node))
                return ti_error()
            ti := res_type_node(args)
            return TI_STR

        // @hasField(T, name) — type + string
        if streq(name, "hasField") != 0:
            if args < 0 || ast_b(args) < 0:
                check_error(EC_N_UNDEFINED, "@hasField requires 2 args", ast_line(node), ast_col(node))
                return ti_error()
            ti := res_type_node(ast_a(args))
            return TI_BOOL

        // @field(T, name) — type + string, returns FieldInfo
        if streq(name, "field") != 0:
            if args < 0 || ast_b(args) < 0:
                check_error(EC_N_UNDEFINED, "@field requires 2 args", ast_line(node), ast_col(node))
                return ti_error()
            ti := res_type_node(ast_a(args))
            return TI_INT

        // @typeInfo(T) — returns TypeInfo
        if streq(name, "typeInfo") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@typeInfo requires a type argument", ast_line(node), ast_col(node))
                return ti_error()
            ti := res_type_node(args)
            // 返回类型是类型名串，与 ir_gen 的发射路径一致：该分支构造 "int"、"bool" 等，
            // 或返回命名行的名字。消费点例如 strlen(@typeInfo(X)) 和 println(@typeInfo(X))
            // 按 string 使用该结果。
            return TI_STR

        // @raw_int(expr), dex 表达式 -> 缩放整数原值（显式转换）
        if streq(name, "raw_int") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@raw_int requires an expression", ast_line(node), ast_col(node))
                return ti_error()
            av := infer_expr(ast_a(args))
            // 参数校验：具有原值语义的类型才可以取原值。
            //   dex：缩放位原值。
            //   int：原值即缩放值。
            //   地址型：TYP_PTR 和 TYP_REF 都接受。二者都是地址字，@raw_int 的语义相同。
            // TYP_SLICE、TYP_ARRAY 等聚合类型仍拒绝，它们没有统一的原值概念。
            // 类型表下标 0..8 是标量和占位行（TI_INT..TI_DEX_S），只有 av > TI_DEX_S 时才查表，
            // 避免用标量下标读到占位行的 kind。
            if av != TI_DEX && av != TI_INT && av != TI_NEVER:
                if !(av > TI_DEX_S && (get_type_kind(av) == TYP_PTR || get_type_kind(av) == TYP_REF)):
                    check_error(EC_TF_ARG_TYPE, "@raw_int requires a dex (or int) or address (pointer/reference) expression", ast_line(node), ast_col(node))
                    return ti_error()
            return TI_INT

        // @comptime(expr) — force compile-time eval
        if streq(name, "comptime") != 0:
            // The ordinary form `@comptime(expr)` is an EXPR_CALL whose callee is
            // this EXPR_AT node; that path is intercepted in `infer_expr` before
            // the general call dispatch. Reaching this branch means the request
            // has no expression argument, so there is nothing to evaluate. Never
            // fall back to compiling the expression for runtime.
            check_error(EC_CT_NOT_EVALUABLE, "@comptime requires exactly one expression in `@comptime(expr)` form", ast_line(node), ast_col(node))
            return ti_error()

        // @inline(fn) — inline hint
        if streq(name, "inline") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@inline requires a function argument", ast_line(node), ast_col(node))
                return ti_error()
            v := infer_expr(ast_a(args))
            ast_set_type_val(node, v)
            return v

        // @NoBoundsCheck — no args, unit
        if streq(name, "NoBoundsCheck") != 0:
            return TI_UNIT

        // @fast — no args, unit
        if streq(name, "fast") != 0:
            return TI_UNIT

        // @unroll(n) — requires integer argument
        if streq(name, "unroll") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@unroll requires an integer argument", ast_line(node), ast_col(node))
                return TI_UNIT
            return TI_UNIT

        // @section(name) — requires string argument
        if streq(name, "section") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@section requires a string argument", ast_line(node), ast_col(node))
                return TI_UNIT
            return TI_UNIT

        // @hotpatch — function annotation, not an expression
        if streq(name, "hotpatch") != 0:
            return TI_UNIT

        // SYSTEM raw pointer add: both args are mathematical ints; the result is
        // a raw address word. Used by the scheduler to advance G pointers that
        // are stored in int slots.
        if streq(name, "ptr_add") != 0:
            if args < 0:
                check_error(EC_N_UNDEFINED, "@ptr_add requires 2 arguments", ast_line(node), ast_col(node))
                return ti_error()
            a2 := ast_b(args)
            if a2 < 0:
                check_error(EC_N_UNDEFINED, "@ptr_add requires 2 arguments", ast_line(node), ast_col(node))
                return ti_error()
            infer_expr(ast_a(args))
            infer_expr(ast_a(a2))
            return TI_INT

        // ── 2(a) 视图内建：同一个 64 位字的两种看法（零转换、零拷贝、零运行期动作）──
        //  `@ptr_of(s: string) -> int` · `@str_of(p: int) -> string`
        //  语义：不改那个字，只改它在本语言里的看法（原生 ELF 路径下 string 值 = 指针；
        //  解释器路径下 string 值 = intern 索引，因此视图对两条路径都是恒等， 见 2(a) 计划 第 2.2 节bis/第 2.2 节ter）。
        //  安全（team-lead 裁 (ii)）：必须出现在 `unsafe` 块内；块外，因此报错并终止编译（不做软约束，
        //  没有自动检查的约定会失效）。`g_unsafe_depth` 由 EXPR_UNSAFE 分支压栈维护。
        //  未知名仍走文件末尾的 fail-closed（EC_N_UNDEFINED），不得忽略。
        if streq(name, "ptr_of") != 0 || streq(name, "str_of") != 0:
            if g_unsafe_depth == 0:
                check_error(EC_N_UNDEFINED, "@" + name + " must appear inside an `unsafe` block", ast_line(node), ast_col(node))
                return ti_error()
            if args < 0:
                check_error(EC_N_UNDEFINED, "@" + name + " requires exactly 1 argument", ast_line(node), ast_col(node))
                return ti_error()
            av := infer_expr(ast_a(args))
            if streq(name, "ptr_of") != 0:
                if av != TI_STR && av != TI_NEVER:
                    check_error(EC_TF_ARG_TYPE, "@ptr_of requires a string expression", ast_line(node), ast_col(node))
                    return ti_error()
                return TI_INT
            if av != TI_INT && av != TI_NEVER:
                check_error(EC_TF_ARG_TYPE, "@str_of requires an int expression", ast_line(node), ast_col(node))
                return ti_error()
            return TI_STR

        check_error(EC_N_UNDEFINED, "unknown @ builtin: " + name, ast_line(node), ast_col(node))
        return TI_UNIT

    return TI_UNIT

// ─── Witness fields ────────────────────────────────────────────────────────
// A field is a witness when its declared type is a struct type variable and no
// position reads or writes it. Construction with a value counts as a write, so
// such a field is not a witness. The pass marks every occurrence of a field in
// a projection, a struct literal, or a struct pattern; fields left unmarked are
// zero-sized and omitted from construction.
fn witness_mark_field(used: string, si: int, fi: int):
    if si < 0 || fi < 0:
        return
    if fi >= si_field_count(si):
        return
    b := si_field_base(si)
    if b < 0:
        return
    encodeField(used, (b + fi) * 8, 1, littleEndianField(8))

fn mark_witness_fields():
    if g_si_f_used <= 0:
        return
    used : string, mut = alloc(g_si_f_used * 8)
    i: mut = 0
    loop:
        if i >= g_si_f_used:
            break
        encodeField(used, i * 8, 0, littleEndianField(8))
        i = i + 1
    g: mut = 0
    n: mut = 0
    loop:
        if n >= g_ast_count:
            break
        k := ast_kind(n)
        if k == EXPR_FIELD:
            // Numeric tuple projections carry the element type row in c, not a
            // struct name; only named struct projections have type_val == 0.
            if ast_type_val(n) == 0:
                sni := ast_c(n)
                fi0 := ast_data(n)
                if sni >= 0 && fi0 >= 0:
                    si0 := find_struct(sni)
                    if si0 >= 0:
                        witness_mark_field(used, si0, fi0)
        else if k == EXPR_STRUCT:
            si1 := ast_data(n)
            if si1 >= 0:
                w0 := ast_b(n)
                c0 := ast_c(n)
                wi: mut = 0
                loop:
                    if wi >= c0:
                        break
                    if w0 >= 0:
                        nn := ast_b(w0 + wi)
                        if nn >= 0:
                            jdi := struct_field_index_by_name(si1, nn)
                            witness_mark_field(used, si1, jdi)
                    wi = wi + 1
        else if k == EXPR_STRUCTPAT:
            si2 := find_struct(ast_a(n))
            if si2 >= 0:
                w2 := ast_b(n)
                c2 := ast_c(n)
                wj: mut = 0
                loop:
                    if wj >= c2:
                        break
                    if w2 >= 0:
                        nn2 := ast_b(w2 + wj)
                        if nn2 >= 0:
                            jdi2 := struct_field_index_by_name(si2, nn2)
                            witness_mark_field(used, si2, jdi2)
                    wj = wj + 1
        n = n + 1
    si: mut = 0
    loop:
        if si >= g_struct_count:
            break
        fc := si_field_count(si)
        fi: mut = 0
        loop:
            if fi >= fc:
                break
            witness: mut = 0
            tn := si_field_type_node(si, fi)
            if tn >= 0 && ast_kind(tn) == EXPR_IDENT:
                if is_struct_generic(si, ast_int_val(tn)) != 0:
                    b2 := si_field_base(si)
                    if b2 >= 0:
                        if decodeField(used, (b2 + fi) * 8, signedLittleEndianField(8)) == 0:
                            witness = 1
            si_set_field_witness(si, fi, witness)
            fi = fi + 1
        si = si + 1

// --- Main entry ---

// ─── M4 batch 3: execution-domain labels (§16.7, S21) ──────────────────────
// Function-level directives map to AUTO/PREFER/AVOID/REQUIRE/FORBID. The
// deployment provides the available logical domains; "cpu" is always present.
// Advisory forms (PREFER/AVOID) never fail. Forced forms fail closed when the
// deployment cannot satisfy them; conflicting directives on one function are a
// diagnostic. Region-level `@executionDomain` annotations remain a later batch.
fn ed_registry_add(name: string):
    if strlen(name) == 0:
        return
    ni := str_intern(name)
    i: mut = 0
    loop:
        if i >= g_exec_domain_count:
            break
        if decodeField(g_exec_domains, i * 8, signedLittleEndianField(8)) == ni:
            return
        i = i + 1
    encodeField(g_exec_domains, g_exec_domain_count * 8, ni, littleEndianField(8))
    g_exec_domain_count = g_exec_domain_count + 1

fn ed_registry_init():
    if g_exec_domains_ready != 0:
        return
    g_exec_domains = alloc(256 * 8)
    g_exec_domain_count = 0
    ed_registry_add("cpu")
    s := getEnv("CORE_EXECUTION_DOMAINS")
    if g_exec_cfg_found != 0:
        ci: mut = 0
        loop:
            if ci >= sequenceCount(g_exec_domains):
                break
            if g_exec_domains[ci].available:
                ed_registry_add(istr_get(g_exec_domains[ci].name))
            ci = ci + 1
    if strlen(s) > 0:
        start: mut = 0
        i: mut = 0
        loop:
            if i >= strlen(s):
                break
            if byteLoad(s, i) == 44:
                ed_registry_add(substr(s, start, i - start))
                start = i + 1
            i = i + 1
        ed_registry_add(substr(s, start, strlen(s) - start))
    g_exec_domains_ready = 1

fn ed_has(ni: int) -> int:
    if ni < 0:
        return 0
    i: mut = 0
    loop:
        if i >= g_exec_domain_count:
            return 0
        if decodeField(g_exec_domains, i * 8, signedLittleEndianField(8)) == ni:
            return 1
        i = i + 1
    return 0

fn ed_label_domain_ni(lbl: int) -> int:
    args := ast_c(lbl)
    if args < 0:
        return -1
    if v6_list_count(args) == 0:
        return -1
    raw := v6_list_at(args, 0)
    if raw < 0:
        return -1
    return ast_int_val(raw)

fn ed_resolve_domain(ni: int) -> int:
    if ni < 0:
        return -1
    if g_exec_cfg_found == 0:
        return ni
    // Alias first; otherwise the canonical configured domain.
    ai: mut = 0
    loop:
        if ai >= sequenceCount(g_exec_domains):
            break
        if strlen(g_exec_domains[ai].alias) > 0 && streq(g_exec_domains[ai].alias, istr_get(ni)) != 0:
            return g_exec_domains[ai].name
        ai = ai + 1
    if streq(istr_get(ni), "cpu") != 0:
        return ni
    di: mut = 0
    loop:
        if di >= sequenceCount(g_exec_domains):
            return -1
        if g_exec_domains[di].name == ni:
            return ni
        di = di + 1
    return -1

fn ed_domain_backend_ni(ni: int) -> string:
    if ni < 0 || g_exec_cfg_found == 0:
        return ""
    canon := ed_resolve_domain(ni)
    if canon < 0:
        return ""
    i: mut = 0
    loop:
        if i >= sequenceCount(g_exec_domains):
            return ""
        if g_exec_domains[i].name == canon:
            return g_exec_domains[i].backend
        i = i + 1
    return 

fn ed_check_domain_backend(d: int, line: int, col: int):
    if d < 0 || g_exec_cfg_found == 0:
        return
    b := ed_domain_backend_ni(d)
    if strlen(b) > 0 && streq(b, "cpu") == 0:
        check_error(EC_ED_BACKEND, "execution domain '" + istr_get(d) + "' backend '" + b + "' cannot execute on target backend 'cpu'", line, col)

fn ed_validate_fn_labels():
    if g_exec_cfg_error != 0:
        check_error(EC_ED_CONFIG, "invalid execution-domain configuration in Core.toml", 1, 1)
    ed_registry_init()
    r: mut = 0
    loop:
        if r >= g_fn_label_count:
            break
        fi := decodeField(g_fn_labels, r * 16, signedLittleEndianField(8))
        lbls := decodeField(g_fn_labels, r * 16 + 8, signedLittleEndianField(8))
        if fi >= 0 && lbls >= 0:
            fnnode := fi_ast_node(fi)
            line := ast_line(fnnode)
            col := ast_col(fnnode)
            lst := ast_a(lbls)
            n := v6_list_count(lst)
            req := alloc((n + 1) * 8)
            frb := alloc((n + 1) * 8)
            req_n: mut = 0
            frb_n: mut = 0
            j: mut = 0
            loop:
                if j >= n:
                    break
                lbl := v6_list_at(lst, j)
                nm := istr_get(ast_int_val(lbl))
                is_dom: mut = 0
                if streq(nm, "executionDomain") != 0:
                    is_dom = 1
                if streq(nm, "preferredDomain") != 0:
                    is_dom = 1
                if is_dom != 0:
                    force := ast_a(lbl)
                    neg := ast_b(lbl)
                    raw_d := ed_label_domain_ni(lbl)
                    d_ni := ed_resolve_domain(raw_d)
                    if raw_d >= 0 && d_ni < 0 && g_exec_cfg_found != 0:
                        check_error(EC_ED_UNKNOWN_ALIAS, "unknown execution-domain alias '" + istr_get(raw_d) + "'", line, col)
                    if d_ni < 0:
                        check_error(EC_ED_UNKNOWN, "execution-domain label requires a domain name", line, col)
                    else:
                        ed_check_domain_backend(d_ni, line, col)
                    if d_ni >= 0 && force != 0:
                        if neg != 0:
                            encodeField(frb, frb_n * 8, d_ni, littleEndianField(8))
                            frb_n = frb_n + 1
                        else:
                            encodeField(req, req_n * 8, d_ni, littleEndianField(8))
                            req_n = req_n + 1
                            if ed_has(d_ni) == 0:
                                check_error(EC_ED_UNKNOWN, "required execution domain '" + istr_get(d_ni) + "' is not provided by the deployment", line, col)
                    // PREFER / AVOID are advisory: missing targets fall back.
                j = j + 1
            // Distinct REQUIRE targets conflict.
            k: mut = 0
            if req_n > 1:
                k = 1
                loop:
                    if k >= req_n:
                        break
                    if decodeField(req, k * 8, signedLittleEndianField(8)) != decodeField(req, 0, signedLittleEndianField(8)):
                        check_error(EC_ED_CONFLICT, "conflicting required execution domains '" + istr_get(decodeField(req, 0, signedLittleEndianField(8))) + "' and '" + istr_get(decodeField(req, k * 8, signedLittleEndianField(8))) + "'", line, col)
                        break
                    k = k + 1
            // REQUIRE and FORBID of the same target conflict.
            k = 0
            loop:
                if k >= req_n:
                    break
                m: mut = 0
                loop:
                    if m >= frb_n:
                        break
                    if decodeField(req, k * 8, signedLittleEndianField(8)) == decodeField(frb, m * 8, signedLittleEndianField(8)):
                        check_error(EC_ED_CONFLICT, "execution domain '" + istr_get(decodeField(req, k * 8, signedLittleEndianField(8))) + "' is both required and forbidden", line, col)
                        break
                    m = m + 1
                k = k + 1
            // A forbid set that covers every available domain leaves no legal target.
            legal: mut = 0
            a: mut = 0
            loop:
                if a >= g_exec_domain_count:
                    break
                d_ni2 := decodeField(g_exec_domains, a * 8, signedLittleEndianField(8))
                forbidden: mut = 0
                b: mut = 0
                loop:
                    if b >= frb_n:
                        break
                    if decodeField(frb, b * 8, signedLittleEndianField(8)) == d_ni2:
                        forbidden = 1
                        break
                    b = b + 1
                if forbidden == 0:
                    legal = legal + 1
                a = a + 1
            if frb_n > 0 && legal == 0:
                check_error(EC_ED_UNSATISFIABLE, "forbidden execution-domain set leaves no legal domain for this function", line, col)
        r = r + 1

// Region/statement-level directives (§16.7): parsed before a region/statement and
// stored in g_region_labels. They are validated against the deployment registry
// and composed with the owning function's REQUIRE/FORBID set. Advisory forms do
// not fail; only hard forms produce ED diagnostics.
fn ed_region_parent_sets(fi: int, parent_req: string, parent_frb: string) -> int:
    prn: mut = 0
    pfn: mut = 0
    i: mut = 0
    loop:
        if i >= g_fn_label_count:
            break
        if decodeField(g_fn_labels, i * 16, signedLittleEndianField(8)) == fi:
            lbls := decodeField(g_fn_labels, i * 16 + 8, signedLittleEndianField(8))
            if lbls >= 0:
                lst := ast_a(lbls)
                n := v6_list_count(lst)
                j: mut = 0
                loop:
                    if j >= n:
                        break
                    lbl := v6_list_at(lst, j)
                    nm := istr_get(ast_int_val(lbl))
                    if streq(nm, "executionDomain") != 0 || streq(nm, "preferredDomain") != 0:
                        if ast_a(lbl) != 0:
                            d := ed_label_domain_ni(lbl)
                            if d >= 0:
                                if ast_b(lbl) != 0:
                                    encodeField(parent_frb, pfn * 8, d, littleEndianField(8))
                                    pfn = pfn + 1
                                else:
                                    encodeField(parent_req, prn * 8, d, littleEndianField(8))
                                    prn = prn + 1
                    j = j + 1
            break
        i = i + 1
    return prn * 10000 + pfn

fn ed_region_row_fi(row: int) -> int:
    f: mut = regionLabelFunction(state, row)
    if f >= 0:
        f = find_func(f)
    return f

// Nearest enclosing annotated region (smallest span containing node). Returns
// the row index in g_region_labels or -1.
fn ed_region_ancestor_row(node: int, fi: int) -> int:
    r: mut = 0
    loop:
        if r >= state.regionLabels.regionLabelCount:
            return -1
        if regionLabelNode(state, r) == node:
            return regionLabelParent(state, r)
        r = r + 1
    return -1

fn ed_sets_from_labels(lbls: int, req: string, frb: string) -> int:
    rn: mut = 0
    fn_: mut = 0
    if lbls < 0:
        return 0
    lst := ast_a(lbls)
    n := v6_list_count(lst)
    j: mut = 0
    loop:
        if j >= n:
            break
        lbl := v6_list_at(lst, j)
        nm := istr_get(ast_int_val(lbl))
        if streq(nm, "executionDomain") != 0 || streq(nm, "preferredDomain") != 0:
            if ast_a(lbl) != 0:
                d := ed_label_domain_ni(lbl)
                if d >= 0:
                    if ast_b(lbl) != 0:
                        encodeField(frb, fn_ * 8, d, littleEndianField(8))
                        fn_ = fn_ + 1
                    else:
                        encodeField(req, rn * 8, d, littleEndianField(8))
                        rn = rn + 1
        j = j + 1
    return rn * 10000 + fn_

fn ed_compose_region_sets(req: string, req_n: int, frb: string, frb_n: int, preq: string, prn: int, pfrb: string, pfn: int, line: int, col: int):
    k: mut = 0
    m: mut = 0
    loop:
        if k >= req_n:
            break
        rd := decodeField(req, k * 8, signedLittleEndianField(8))
        if prn > 0 && rd != decodeField(preq, 0, signedLittleEndianField(8)):
            check_error(EC_ED_CONFLICT, "region requirement '" + istr_get(rd) + "' conflicts with the parent region's required domain '" + istr_get(decodeField(preq, 0, signedLittleEndianField(8))) + "'", line, col)
        m = 0
        loop:
            if m >= pfn:
                break
            if decodeField(pfrb, m * 8, signedLittleEndianField(8)) == rd:
                check_error(EC_ED_CONFLICT, "region requirement '" + istr_get(rd) + "' conflicts with the parent region's forbidden domain", line, col)
                break
            m = m + 1
        k = k + 1
    k = 0
    loop:
        if k >= frb_n:
            break
        fd := decodeField(frb, k * 8, signedLittleEndianField(8))
        m = 0
        loop:
            if m >= prn:
                break
            if decodeField(preq, m * 8, signedLittleEndianField(8)) == fd:
                check_error(EC_ED_CONFLICT, "region forbidden domain '" + istr_get(fd) + "' conflicts with the parent region's required domain", line, col)
                break
            m = m + 1
        k = k + 1

fn ed_validate_region_labels():
    ed_registry_init()
    r: mut = 0
    loop:
        if r >= state.regionLabels.regionLabelCount:
            break
        node := regionLabelNode(state, r)
        lbls := regionLabelLabels(state, r)
        fi: mut = regionLabelFunction(state, r)
        // The parser records the owning function's name; resolve to FuncInfo.
        if fi >= 0:
            fi = find_func(fi)
        if node >= 0 && lbls >= 0:
            line := ast_line(node)
            col := ast_col(node)
            lst := ast_a(lbls)
            n := v6_list_count(lst)
            req := alloc((n + 1) * 8)
            frb := alloc((n + 1) * 8)
            req_n: mut = 0
            frb_n: mut = 0
            j: mut = 0
            loop:
                if j >= n:
                    break
                lbl := v6_list_at(lst, j)
                nm := istr_get(ast_int_val(lbl))
                if streq(nm, "executionDomain") != 0 || streq(nm, "preferredDomain") != 0:
                    force := ast_a(lbl)
                    neg := ast_b(lbl)
                    raw_d := ed_label_domain_ni(lbl)
                    d := ed_resolve_domain(raw_d)
                    if raw_d >= 0 && d < 0 && g_exec_cfg_found != 0:
                        check_error(EC_ED_UNKNOWN_ALIAS, "unknown execution-domain alias '" + istr_get(raw_d) + "'", line, col)
                    if d < 0:
                        check_error(EC_ED_UNKNOWN, "region execution-domain annotation requires a domain name", line, col)
                    else:
                        ed_check_domain_backend(d, line, col)
                    if d >= 0 && force != 0:
                        if neg != 0:
                            encodeField(frb, frb_n * 8, d, littleEndianField(8))
                            frb_n = frb_n + 1
                        else:
                            encodeField(req, req_n * 8, d, littleEndianField(8))
                            req_n = req_n + 1
                            if ed_has(d) == 0:
                                check_error(EC_ED_UNKNOWN, "required execution domain '" + istr_get(d) + "' is not provided by the deployment", line, col)
                j = j + 1
            // Region-level conflicts.
            k: mut = 0
            m: mut = 0
            if req_n > 1:
                k = 1
                loop:
                    if k >= req_n:
                        break
                    if decodeField(req, k * 8, signedLittleEndianField(8)) != decodeField(req, 0, signedLittleEndianField(8)):
                        check_error(EC_ED_CONFLICT, "conflicting required execution domains '" + istr_get(decodeField(req, 0, signedLittleEndianField(8))) + "' and '" + istr_get(decodeField(req, k * 8, signedLittleEndianField(8))) + "' on region", line, col)
                        break
                    k = k + 1
            k = 0
            loop:
                if k >= req_n:
                    break
                m: mut = 0
                loop:
                    if m >= frb_n:
                        break
                    if decodeField(req, k * 8, signedLittleEndianField(8)) == decodeField(frb, m * 8, signedLittleEndianField(8)):
                        check_error(EC_ED_CONFLICT, "execution domain '" + istr_get(decodeField(req, k * 8, signedLittleEndianField(8))) + "' is both required and forbidden on region", line, col)
                        break
                    m = m + 1
                k = k + 1
            legal: mut = 0
            a: mut = 0
            loop:
                if a >= g_exec_domain_count:
                    break
                d2 := decodeField(g_exec_domains, a * 8, signedLittleEndianField(8))
                forbidden: mut = 0
                b: mut = 0
                loop:
                    if b >= frb_n:
                        break
                    if decodeField(frb, b * 8, signedLittleEndianField(8)) == d2:
                        forbidden = 1
                        break
                    b = b + 1
                if forbidden == 0:
                    legal = legal + 1
                a = a + 1
            if frb_n > 0 && legal == 0:
                check_error(EC_ED_UNSATISFIABLE, "forbidden execution-domain set leaves no legal domain for this region", line, col)
            // Nearest ancestor wins for composed hard constraints. An
            // unimplemented cross-domain migration is reported as ED02 when the
            // child's hard set contradicts the nearest annotated ancestor; when
            // no annotated ancestor exists, compose with the owning function.
            anc := ed_region_ancestor_row(node, fi)
            if anc >= 0:
                albls := regionLabelLabels(state, anc)
                preq := alloc((n + 1) * 8)
                pfrb := alloc((n + 1) * 8)
                packed := ed_sets_from_labels(albls, preq, pfrb)
                prn := packed / 10000
                pfn := packed % 10000
                ed_compose_region_sets(req, req_n, frb, frb_n, preq, prn, pfrb, pfn, line, col)
            else if fi >= 0:
                preq := alloc((n + 1) * 8)
                pfrb := alloc((n + 1) * 8)
                packed := ed_region_parent_sets(fi, preq, pfrb)
                prn := packed / 10000
                pfn := packed % 10000
                ed_compose_region_sets(req, req_n, frb, frb_n, preq, prn, pfrb, pfn, line, col)
        r = r + 1

// ─── M4 batch 4: `@comptime:` declaration generation (§17.4) ────────────────
// Minimal subset: top-level `@comptime:` regions may contain function
// declarations. A generated function is active only when compile-time execution
// reaches its declaration node (so `if` branches decide generation). Inactive
// entries are hidden before collect_decls/check/IR; name/type conflicts and
// activation failures are hard diagnostics. The block text is part of the source
// hash, so cache identity covers the generated declarations.
fn gen_ensure_hidden():
    if g_hidden_alloc == 0:
        g_hidden_fis = alloc((g_func_count + 64) * 8)
        i: mut = 0
        loop:
            if i >= g_func_count + 64:
                break
            encodeField(g_hidden_fis, i * 8, 0, littleEndianField(8))
            i = i + 1
        g_hidden_alloc = 1

fn fi_hidden(fi: int) -> int:
    if fi < 0 || g_hidden_alloc == 0:
        return 0
    if fi >= g_func_count + 64:
        return 0
    return decodeField(g_hidden_fis, fi * 8, signedLittleEndianField(8))

fn gen_hide(fi: int):
    gen_ensure_hidden()
    if fi >= 0 && fi < g_func_count + 64:
        encodeField(g_hidden_fis, fi * 8, 1, littleEndianField(8))

fn gen_activate(fi: int):
    if fi < 0:
        return
    gen_ensure_hidden()
    if fi < g_func_count + 64:
        encodeField(g_hidden_fis, fi * 8, 0, littleEndianField(8))
    i: mut = 0
    loop:
        if i >= g_gen_fn_active_count:
            grow_gen_active(g_gen_fn_active_count + 1)
            encodeField(g_gen_fn_active, g_gen_fn_active_count * 8, fi, littleEndianField(8))
            g_gen_fn_active_count = g_gen_fn_active_count + 1
            return
        if decodeField(g_gen_fn_active, i * 8, signedLittleEndianField(8)) == fi:
            return
        i = i + 1

fn gen_ensure_enum_hidden():
    if g_hidden_enum_alloc == 0:
        g_hidden_enums = alloc((g_enum_count + 64) * 8)
        i: mut = 0
        loop:
            if i >= g_enum_count + 64:
                break
            encodeField(g_hidden_enums, i * 8, 0, littleEndianField(8))
            i = i + 1
        g_hidden_enum_alloc = 1

fn ei_hidden_gen(ei: int) -> int:
    if ei < 0 || g_hidden_enum_alloc == 0:
        return 0
    if ei >= g_enum_count + 64:
        return 0
    return decodeField(g_hidden_enums, ei * 8, signedLittleEndianField(8))

fn gen_hide_enum(ei: int):
    gen_ensure_enum_hidden()
    if ei >= 0 && ei < g_enum_count + 64:
        encodeField(g_hidden_enums, ei * 8, 1, littleEndianField(8))

fn gen_activate_enum(ei: int):
    gen_ensure_enum_hidden()
    if ei >= 0 && ei < g_enum_count + 64:
        encodeField(g_hidden_enums, ei * 8, 0, littleEndianField(8))

fn gen_ensure_type_hidden():
    if g_hidden_type_alloc == 0:
        n := g_struct_count + g_enum_count + g_iface_count + g_type_alias_count + 64
        g_hidden_structs = alloc(n * 8)
        g_hidden_aliases = alloc(n * 8)
        g_hidden_ifaces = alloc(n * 8)
        i: mut = 0
        loop:
            if i >= n:
                break
            encodeField(g_hidden_structs, i * 8, 0, littleEndianField(8))
            encodeField(g_hidden_aliases, i * 8, 0, littleEndianField(8))
            encodeField(g_hidden_ifaces, i * 8, 0, littleEndianField(8))
            i = i + 1
        g_hidden_type_alloc = 1

fn si_hidden_gen(si: int) -> int:
    if si < 0 || g_hidden_type_alloc == 0:
        return 0
    if si >= g_struct_count + 64:
        return 0
    return decodeField(g_hidden_structs, si * 8, signedLittleEndianField(8))

fn ai_hidden_gen(ai: int) -> int:
    if ai < 0 || g_hidden_type_alloc == 0:
        return 0
    if ai >= g_type_alias_count + 64:
        return 0
    return decodeField(g_hidden_aliases, ai * 8, signedLittleEndianField(8))

fn iface_hidden_gen(ii: int) -> int:
    if ii < 0 || g_hidden_type_alloc == 0:
        return 0
    if ii >= g_iface_count + 64:
        return 0
    return decodeField(g_hidden_ifaces, ii * 8, signedLittleEndianField(8))

fn gen_activate_type(kind: int, idx: int):
    gen_ensure_type_hidden()
    if kind == 0 && idx >= 0 && idx < g_struct_count + 64:
        encodeField(g_hidden_structs, idx * 8, 0, littleEndianField(8))
    else if kind == 1 && idx >= 0 && idx < g_type_alias_count + 64:
        encodeField(g_hidden_aliases, idx * 8, 0, littleEndianField(8))
    else if kind == 2 && idx >= 0 && idx < g_iface_count + 64:
        encodeField(g_hidden_ifaces, idx * 8, 0, littleEndianField(8))

fn gen_is_active(fi: int) -> int:
    i: mut = 0
    loop:
        if i >= g_gen_fn_active_count:
            return 0
        if decodeField(g_gen_fn_active, i * 8, signedLittleEndianField(8)) == fi:
            return 1
        i = i + 1
    return 0

// Does a comptime block contain a generated-declaration marker anywhere?
fn ct_has_gen_marker(node: int) -> int:
    if node < 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_COMPTIME_FN || k == EXPR_COMPTIME_ENUM || k == EXPR_COMPTIME_TYPE || k == EXPR_COMPTIME_IFACE || k == EXPR_COMPTIME_IMPL:
        return 1
    if k == EXPR_IF:
        if ct_has_gen_marker(ast_a(node)) != 0:
            return 1
        if ct_has_gen_marker(ast_b(node)) != 0:
            return 1
        if ast_c(node) >= 0:
            if ct_has_gen_marker(ast_c(node)) != 0:
                return 1
        return 0
    if k == EXPR_COMPTIME_BLOCK:
        return ct_has_gen_marker(ast_a(node))
    if k == EXPR_BLOCK:
        start := ast_a(node)
        n := ast_b(node)
        i: mut = 0
        loop:
            if i >= n:
                break
            if ct_has_gen_marker(decodeField(g_block_stmts, (start + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    if k == EXPR_STMT || k == EXPR_RETURN || k == EXPR_UNARY:
        return ct_has_gen_marker(ast_a(node))
    return 0

fn gen_prepass():
    gen_ensure_hidden()
    // Everything generated is hidden until its declaration node executes.
    i: mut = 0
    loop:
        if i >= g_gen_fn_count:
            break
        gen_hide(decodeField(g_gen_fn_fis, i * 8, signedLittleEndianField(8)))
        i = i + 1
    i = 0
    loop:
        if i >= g_gen_enum_count:
            break
        gen_hide_enum(decodeField(g_gen_enum_is, i * 8, signedLittleEndianField(8)))
        i = i + 1
    gen_ensure_type_hidden()
    i = 0
    loop:
        if i >= g_gen_type_count:
            break
        tk := decodeField(g_gen_type_rows, i * 16, signedLittleEndianField(8))
        ti2 := decodeField(g_gen_type_rows, i * 16 + 8, signedLittleEndianField(8))
        if tk == 0:
            encodeField(g_hidden_structs, ti2 * 8, 1, littleEndianField(8))
        else if tk == 1:
            encodeField(g_hidden_aliases, ti2 * 8, 1, littleEndianField(8))
        else if tk == 2:
            encodeField(g_hidden_ifaces, ti2 * 8, 1, littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= g_comptime_decl_count:
            break
        dn := decodeField(g_comptime_decls, i * 8, signedLittleEndianField(8))
        body := ast_a(dn)
        if ct_has_gen_marker(body) != 0:
            st := ct_state_new()
            ct_plan_budget(st, body)
            if ct_eval(st, body) == 0:
                ct_report_failure(st, dn, "@comptime declaration generation failed")
        i = i + 1
    // Active generated declarations must not collide with visible declarations.
    i = 0
    loop:
        if i >= g_gen_fn_count:
            break
        fi := decodeField(g_gen_fn_fis, i * 8, signedLittleEndianField(8))
        if gen_is_active(fi) != 0:
            nm := fi_name(fi)
            j: mut = 0
            loop:
                if j >= g_func_count:
                    break
                if j != fi && fi_hidden(j) == 0 && fi_name(j) == nm:
                    check_error(EC_CT_GENERATED, "generated declaration '" + istr_get(nm) + "' conflicts with an existing function", ast_line(fi_ast_node(fi)), ast_col(fi_ast_node(fi)))
                    break
                j = j + 1
            gsi := find_gsym(nm)
            if gsi >= 0 && sym_kind(gsi) == SYM_TYPE:
                check_error(EC_CT_GENERATED, "generated declaration '" + istr_get(nm) + "' conflicts with a type declaration", ast_line(fi_ast_node(fi)), ast_col(fi_ast_node(fi)))
        i = i + 1
    // Active generated types/interfaces must not collide with visible names.
    i = 0
    loop:
        if i >= g_gen_type_count:
            break
        tk := decodeField(g_gen_type_rows, i * 16, signedLittleEndianField(8))
        ti2 := decodeField(g_gen_type_rows, i * 16 + 8, signedLittleEndianField(8))
        active: mut = 0
        nm: mut = -1
        if tk == 0:
            if si_hidden_gen(ti2) == 0:
                active = 1
                nm = si_name(ti2)
        else if tk == 1:
            if ai_hidden_gen(ti2) == 0:
                active = 1
                nm = decodeField(g_type_aliases, ti2 * ESZ_TYPE_ALIAS + OFF_TA_NAME, signedLittleEndianField(8))
        else if tk == 2:
            if iface_hidden_gen(ti2) == 0:
                active = 1
                nm = decodeField(g_ifaces, ti2 * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8))
        if active != 0:
            clash2: mut = 0
            j3: mut = 0
            loop:
                if j3 >= g_struct_count:
                    break
                if si_hidden_gen(j3) == 0 && si_name(j3) == nm:
                    if tk != 0 || j3 != ti2:
                        clash2 = 1
                        break
                j3 = j3 + 1
            j3 = 0
            loop:
                if j3 >= g_enum_count:
                    break
                if ei_hidden_gen(j3) == 0 && ei_name(j3) == nm:
                    clash2 = 1
                    break
                j3 = j3 + 1
            j3 = 0
            loop:
                if j3 >= g_iface_count:
                    break
                if iface_hidden_gen(j3) == 0 && decodeField(g_ifaces, j3 * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8)) == nm:
                    if tk != 2 || j3 != ti2:
                        clash2 = 1
                        break
                j3 = j3 + 1
            j3 = 0
            loop:
                if j3 >= g_type_alias_count:
                    break
                if ai_hidden_gen(j3) == 0 && decodeField(g_type_aliases, j3 * ESZ_TYPE_ALIAS + OFF_TA_NAME, signedLittleEndianField(8)) == nm:
                    if tk != 1 || j3 != ti2:
                        clash2 = 1
                        break
                j3 = j3 + 1
            if clash2 == 0:
                j3 = 0
                loop:
                    if j3 >= g_func_count:
                        break
                    if fi_hidden(j3) == 0 && fi_name(j3) == nm:
                        clash2 = 1
                        break
                    j3 = j3 + 1
            if clash2 != 0:
                check_error(EC_CT_GENERATED, "generated type '" + istr_get(nm) + "' conflicts with an existing declaration", 1, 1)
        i = i + 1
    // Active generated enums must not collide with visible declarations.
    i = 0
    loop:
        if i >= g_gen_enum_count:
            break
        ei := decodeField(g_gen_enum_is, i * 8, signedLittleEndianField(8))
        if ei_hidden_gen(ei) == 0:
            enm := decodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_NAME, signedLittleEndianField(8))
            clash: mut = 0
            j2: mut = 0
            loop:
                if j2 >= g_enum_count:
                    break
                if j2 != ei && ei_hidden_gen(j2) == 0 && ei_name(j2) == enm:
                    clash = 1
                    break
                j2 = j2 + 1
            if clash == 0:
                if find_struct(enm) >= 0 || find_iface(enm) >= 0:
                    clash = 1
            if clash == 0:
                if find_func_raw(enm) >= 0:
                    clash = 1
            if clash != 0:
                check_error(EC_CT_GENERATED, "generated enum '" + istr_get(enm) + "' conflicts with an existing declaration", ast_line(ei_decl_line(ei)), ast_col(ei_decl_line(ei)))
        i = i + 1

// Does a comptime block query @graphInfo? Those blocks are re-executed on the
// build face after the HDFG exists (check face keeps Unknown).
fn ct_has_graph_info(node: int) -> int:
    if node < 0:
        return 0
    k := ast_kind(node)
    if k == EXPR_CALL || k == EXPR_AT:
        cfn: mut = node
        if k == EXPR_CALL:
            cfn = ast_a(node)
        if cfn >= 0 && ast_kind(cfn) == EXPR_AT:
            if streq(istr_get(ast_a(cfn)), "graphInfo") != 0:
                return 1
        if k == EXPR_CALL:
            an: mut = ast_b(node)
            loop:
                if an < 0:
                    break
                if ct_has_graph_info(ast_a(an)) != 0:
                    return 1
                an = ast_b(an)
    if k == EXPR_COMPTIME_BLOCK:
        return ct_has_graph_info(ast_a(node))
    if k == EXPR_BLOCK:
        start := ast_a(node)
        n := ast_b(node)
        i: mut = 0
        loop:
            if i >= n:
                break
            if ct_has_graph_info(decodeField(g_block_stmts, (start + i) * 8, signedLittleEndianField(8))) != 0:
                return 1
            i = i + 1
        return 0
    if k == EXPR_IF:
        if ct_has_graph_info(ast_a(node)) != 0:
            return 1
        if ct_has_graph_info(ast_b(node)) != 0:
            return 1
        if ast_c(node) >= 0:
            if ct_has_graph_info(ast_c(node)) != 0:
                return 1
        return 0
    if k == EXPR_STMT || k == EXPR_RETURN || k == EXPR_UNARY:
        return ct_has_graph_info(ast_a(node))
    return 0

fn ct_run_graph_decls():
    i: mut = 0
    loop:
        if i >= g_comptime_decl_count:
            break
        dn := decodeField(g_comptime_decls, i * 8, signedLittleEndianField(8))
        body := ast_a(dn)
        if ct_has_graph_info(body) != 0:
            st := ct_state_new()
            ct_plan_budget(st, body)
            if ct_eval(st, body) == 0:
                ct_report_failure(st, dn, "@comptime graphInfo query failed on the build face")
        i = i + 1

fn gen_mark_references():
    if g_gen_fn_count == 0:
        return
    if g_gen_keep_alloc == 0:
        g_gen_fn_keep = alloc((g_func_count + 64) * 8)
        i: mut = 0
        loop:
            if i >= g_func_count + 64:
                break
            encodeField(g_gen_fn_keep, i * 8, 0, littleEndianField(8))
            i = i + 1
        g_gen_keep_alloc = 1
    g: mut = 0
    n: mut = 0
    loop:
        if n >= g_ast_count:
            break
        k := ast_kind(n)
        ref_ni: mut = -1
        if k == EXPR_FNREF:
            ref_ni = ast_int_val(n)
        else if k == EXPR_CALL:
            cfn := ast_a(n)
            if cfn >= 0:
                if ast_kind(cfn) == EXPR_IDENT:
                    ref_ni = ast_int_val(cfn)
        if ref_ni >= 0:
            g = 0
            loop:
                if g >= g_gen_fn_count:
                    break
                fi := decodeField(g_gen_fn_fis, g * 8, signedLittleEndianField(8))
                if gen_is_active(fi) != 0:
                    if fi_name(fi) == ref_ni || func_link(fi) == ref_ni:
                        encodeField(g_gen_fn_keep, fi * 8, 1, littleEndianField(8))
                g = g + 1
        n = n + 1
    // Exported generated declarations are always materialized.
    g = 0
    loop:
        if g >= g_gen_fn_count:
            break
        fi := decodeField(g_gen_fn_fis, g * 8, signedLittleEndianField(8))
        if gen_is_active(fi) != 0:
            if fn_node_is_pub(fi_ast_node(fi)) != 0:
                encodeField(g_gen_fn_keep, fi * 8, 1, littleEndianField(8))
        g = g + 1

fn gen_impl_materialized(fi: int) -> int:
    if g_gen_impl_alloc == 0:
        return 0
    if fi < 0 || fi >= g_func_count + 64:
        return 0
    return decodeField(g_gen_impl_bits, fi * 8, signedLittleEndianField(8))

fn gen_is_generated(fi: int) -> int:
    g: mut = 0
    loop:
        if g >= g_gen_fn_count:
            return 0
        if decodeField(g_gen_fn_fis, g * 8, signedLittleEndianField(8)) == fi:
            return 1
        g = g + 1
    return 0

fn gen_keep(fi: int) -> int:
    if g_gen_keep_alloc == 0:
        return 1
    if fi < 0 || fi >= g_func_count + 64:
        return 1
    return decodeField(g_gen_fn_keep, fi * 8, signedLittleEndianField(8))

fn check_all():
    init_types()
    // SYM_SO_FN entries are not moved before the reset. Materialization happens
    // after g_sym_count is reset, on the first lookup during checking. There is no
    // fixed-size preserve buffer, so a large symbol table cannot overflow a fixed
    // alloc(128 * 8).
    sym_name_map_reset()
    g_sym_count = 0
    // Unknown requester during declaration collection: visibility filtering
    // starts when a function body is checked and g_cur_lib is resolved.
    g_cur_lib = -1
    g_relation_compat_depth = 0
    g_check_expect_value = 0
    g_scope_depth = 0
    g_scope_bounds_cap = 0
    g_diag_count = 0
    g_diag_hard_count = 0
    g_diag_cap = 0
    g_gen_map_count = 0
    g_gen_map_cap = 0
    g_gen_apply_data_count = 0
    g_gen_apply_data_cap = 0
    g_gen_param_count = 0
    g_gen_param_cap = 0
    g_closure_cap_count = 0
    g_closure_sig_count = 0
    g_chan_local_count = 0
    g_fnuse_count = 0
    g_fnval_cand_count = 0
    g_closure_mat_count = 0
    if g_fnuse_alloc == 0:
        g_fnuse_names = alloc(1024 * 8)
        g_fnuse_flags = alloc(1024 * 8)
        g_fnval_cand_names = alloc(1024 * 8)
        g_fnval_cand_targets = alloc(1024 * 8)
        g_fnuse_alloc = 1
        g_fnval_cand_alloc = 1
    // Solver and method-relation state is per check. LSP re-runs check_all on
    // every request; stale rows would point into the old apply-data table.
    g_solve_rows = ""
    g_solve_slots = ""
    g_solve_used = ""
    g_solve_lines = ""
    g_solve_cols = ""
    g_solve_count = 0
    g_solve_cap = 0
    g_solve_seq = 0
    g_rel_fi = ""
    g_rel_struct = ""
    g_rel_field = ""
    g_rel_val = ""
    g_rel_count = 0
    g_rel_cap = 0
    g_call_recv = ""
    g_call_recv_cap = 0
    g_dyn_type_set_count = 0
    g_dyn_type_set_cap = 0
    g_dyn_type_sets = ""

    // M4 batch 4: execute declaration-generating `@comptime:` blocks and hide
    // the generated functions whose declaration path did not execute.
    gen_prepass()

    // First pass: collect declarations
    func_name_map_reset()
    collect_decls()
    assign_unique_func_links()
    gen_mark_references()
    // assign_unique_func_links rewrites link names; drop the maps so the next
    // lookup rebuilds them from the final links.
    func_name_map_reset()
    remap_impl_pairs()
    check_impl_visibility()
    check_impl_coherence()
    check_public_api_exposure()
    // M4 batch 3: validate execution-domain function labels against the
    // deployment registry and reject conflicting forced directives.
    ed_validate_fn_labels()
    ed_validate_region_labels()
    prelude_builtin_init()
    m2_errsum_begin()

    // SYM_SO_FN is materialized by the side-table fallback in find_gsym and
    // find_so_fn on first reference, which naturally happens after the reset.

    // Register public ABI builtins as proper SYM_FN (no .cr body, implemented
    // in rt.s). Raw/system builtins stay out of the symbol table: user code
    // cannot name them, and @std/@core reach them through the prelude query.
    // These must come after collect_decls so user-defined funcs take priority.
    ri2: mut = 0
    loop:
        if ri2 >= g_rt_builtin_count:
            break
        ni2 := decodeField(g_rt_builtin_names, ri2 * 8, signedLittleEndianField(8))
        ti2 := decodeField(g_rt_builtin_ret_types, ri2 * 8, signedLittleEndianField(8))
        vis2 := decodeField(g_rt_builtin_vis, ri2 * 8, signedLittleEndianField(8))
        if vis2 == BUILTIN_VIS_PUBLIC && find_gsym(ni2) < 0:
            // skip if already defined by user
            si2 := g_sym_count
            grow_syms(si2 + 1)
            sym_set_name(si2, ni2)
            sym_set_kind(si2, SYM_FN)
            sym_set_type(si2, ti2)
            sym_set_node(si2, -1)
            g_sym_count = si2 + 1
            sym_name_map_insert(si2)
        ri2 = ri2 + 1

    // Second pass: check function bodies. Generic templates go first so call
    // sites see their inferred constraints and inferred return rows even when
    // the caller is declared or parsed earlier. This is also the module-order
    // case: the main unit is parsed before imported library functions.
    i: mut = 0
    loop:
        if i >= g_func_count:
            break
        if fi_hidden(i) == 0 && fi_generic_count(i) > 0:
            check_func(i)
        i = i + 1
    i = 0
    loop:
        if i >= g_func_count:
            break
        if fi_hidden(i) == 0 && fi_generic_count(i) == 0:
            check_func(i)
        i = i + 1

    // Check global let initializers
    i = 0
    loop:
        if i >= g_global_let_count:
            break
        check_global_let(decodeField(g_global_lets, i * 8, signedLittleEndianField(8)))
        i = i + 1

    // Check impl-for relationships
    check_impl_for()

    // 规约标注检查（形态 + 常量折叠的唯一判定点）。见 spec_check_all 头注。
    spec_check_all()
    proof_cases_finalize()
    proof_simp_finalize()

    // M4 batch 2: execute top-level `@comptime:` declarations once, after type,
    // declaration and spec facts are established. This batch is a deterministic
    // validation/inspection region; declaration generation is not part of it.
    if g_comptime_decl_count > 0:
        saved_lib := g_cur_lib
        ci: mut = 0
        loop:
            if ci >= g_comptime_decl_count:
                break
            dn := decodeField(g_comptime_decls, ci * 8, signedLittleEndianField(8))
            if ct_has_gen_marker(ast_a(dn)) != 0:
                ci = ci + 1
                next
            g_cur_lib = lib_of_line(ast_line(dn))
            ct_exec_comptime_decl(dn)
            ci = ci + 1
        g_cur_lib = saved_lib

    // Whole-program field-use analysis decides which type-variable fields are
    // witnesses. It must run after every function body and impl method has been
    // checked, because a single read or write makes the field a data field.
    mark_witness_fields()

    // Every live solver variable must have a solution by the end of checking.
    // Unused ones belong to witness fields and are normalized to unit so they
    // never enter the .ccr TYPE segment.
    solve_finalize()
    m2_errsum_dump()
    closure_materialize_analyze()
    fnuse_dump()

// ─── M2 编译期错误集合摘要（仅内存；不进入 .ccr）────────────────────────
// CORE_M2_ERRSETS=1 时在 check 结束打印每个函数的错误集合，供 M2 审计：
// 直接 `return Err e` 的 payload 类型 ∪ 被调函数摘要，减去本函数 catch 已处理的
// 错误类型。摘要只用于诊断/审计，不改变类型检查结果，不写 .ccr。
fn m2_errsum_begin():
    g_m2_errsum_on = 0
    if streq(getEnv("CORE_M2_ERRSETS"), "1") != 0:
        g_m2_errsum_on = 1
    g_m2_err_count = 0
    g_m2_handled_count = 0
    g_m2_call_edge_count = 0
    if g_m2_errsum_on == 0:
        return
    // (fi, name) pairs; capacity large enough for the compiler itself too.
    g_m2_err_names = alloc(8192 * 16)
    g_m2_handled = alloc(8192 * 16)
    g_m2_call_edges = alloc(8192 * 16)

fn m2_note_err(fi: int, name_ni: int):
    if g_m2_errsum_on == 0 || fi < 0 || name_ni < 0:
        return
    if g_m2_err_count >= 8192:
        return
    encodeField(g_m2_err_names, g_m2_err_count * 16, fi, littleEndianField(8))
    encodeField(g_m2_err_names, g_m2_err_count * 16 + 8, name_ni, littleEndianField(8))
    g_m2_err_count = g_m2_err_count + 1

fn m2_note_handled(fi: int, name_ni: int):
    if g_m2_errsum_on == 0 || fi < 0 || name_ni < 0:
        return
    if g_m2_handled_count >= 8192:
        return
    encodeField(g_m2_handled, g_m2_handled_count * 16, fi, littleEndianField(8))
    encodeField(g_m2_handled, g_m2_handled_count * 16 + 8, name_ni, littleEndianField(8))
    g_m2_handled_count = g_m2_handled_count + 1
    if streq(getEnv("CORE_M2_ERRSETS_DEBUG"), "1") != 0:
        println("[m2-handled] fi=" + intStr(fi) + " name=" + istr_get(name_ni))

fn m2_note_call(caller_fi: int, callee_fi: int):
    if g_m2_errsum_on == 0 || caller_fi < 0 || callee_fi < 0:
        return
    if g_m2_call_edge_count >= 8192:
        return
    encodeField(g_m2_call_edges, g_m2_call_edge_count * 16, caller_fi, littleEndianField(8))
    encodeField(g_m2_call_edges, g_m2_call_edge_count * 16 + 8, callee_fi, littleEndianField(8))
    g_m2_call_edge_count = g_m2_call_edge_count + 1

// Enum owning a (possibly dotted) variant name, or -1.
fn m2_enum_owner_of_variant(name_ni: int) -> int:
    i: mut = 0
    loop:
        if i >= g_enum_count:
            return -1
        vi: mut = 0
        loop:
            if vi >= ei_variant_count(i):
                break
            if ei_variant_name(i, vi) == name_ni:
                return ei_name(i)
            if m2_qual_name_ends_with(name_ni, ei_variant_name(i, vi)) != 0:
                return ei_name(i)
            vi = vi + 1
        i = i + 1
    return -1

fn m2_qual_name_ends_with(qual_ni: int, short_ni: int) -> int:
    q := istr_get(qual_ni)
    s := istr_get(short_ni)
    ql := strlen(q)
    sl := strlen(s)
    if ql <= sl:
        return 0
    if streq(substr(q, ql - sl, sl), s) != 0:
        return 1
    return 0

fn m2_err_name_of_node(pn: int) -> int:
    if pn < 0:
        return -1
    k := ast_kind(pn)
    if k == EXPR_ENUM_CONSTRUCTOR || k == EXPR_ENUMPAT:
        owner := m2_enum_owner_of_variant(ast_a(pn))
        if owner < 0:
            return -1
        short := m2_variant_short_str(ast_a(pn))
        return str_intern(istr_get(owner) + "." + short)
    if k == EXPR_STRING:
        return str_intern("string")
    if k == EXPR_IDENT:
        // The error value comes from a variable/parameter: the owner enum cannot
        // be recovered syntactically; keep the summary conservative (unknown).
        return -1
    return -1

fn m2_variant_short_str(name_ni: int) -> string:
    s := istr_get(name_ni)
    last: mut = -1
    i: mut = 0
    n := strlen(s)
    loop:
        if i >= n:
            break
        if streq(substr(s, i, 1), ".") != 0:
            last = i
        i = i + 1
    if last < 0:
        return s
    return substr(s, last + 1, n - last - 1)

fn m2_scratch_add(name_ni: int):
    if name_ni < 0:
        return
    i: mut = 0
    loop:
        if i >= g_m2_scratch_count:
            encodeField(g_m2_scratch, g_m2_scratch_count * 8, name_ni, littleEndianField(8))
            g_m2_scratch_count = g_m2_scratch_count + 1
            return
        if decodeField(g_m2_scratch, i * 8, signedLittleEndianField(8)) == name_ni:
            return
        i = i + 1

fn m2_scratch_remove(name_ni: int):
    i: mut = 0
    loop:
        if i >= g_m2_scratch_count:
            return
        if decodeField(g_m2_scratch, i * 8, signedLittleEndianField(8)) == name_ni:
            j: mut = i
            loop:
                if j + 1 >= g_m2_scratch_count:
                    g_m2_scratch_count = g_m2_scratch_count - 1
                    return
                encodeField(g_m2_scratch, j * 8, decodeField(g_m2_scratch, (j + 1) * 8, signedLittleEndianField(8)), littleEndianField(8))
                j = j + 1
        i = i + 1

fn m2_err_closure(fi: int):
    if fi < 0 || fi >= g_func_count:
        return
    if decodeField(g_m2_visited, fi * 8, signedLittleEndianField(8)) != 0:
        return
    encodeField(g_m2_visited, fi * 8, 1, littleEndianField(8))
    i: mut = 0
    loop:
        if i >= g_m2_err_count:
            break
        if decodeField(g_m2_err_names, i * 16, signedLittleEndianField(8)) == fi:
            m2_scratch_add(decodeField(g_m2_err_names, i * 16 + 8, signedLittleEndianField(8)))
        i = i + 1
    i = 0
    loop:
        if i >= g_m2_call_edge_count:
            break
        if decodeField(g_m2_call_edges, i * 16, signedLittleEndianField(8)) == fi:
            m2_err_closure(decodeField(g_m2_call_edges, i * 16 + 8, signedLittleEndianField(8)))
        i = i + 1
    // Catch processing removes errors from the union, including those
    // introduced by callees, so removal runs after the call closure.
    i = 0
    loop:
        if i >= g_m2_handled_count:
            break
        if decodeField(g_m2_handled, i * 16, signedLittleEndianField(8)) == fi:
            m2_scratch_remove(decodeField(g_m2_handled, i * 16 + 8, signedLittleEndianField(8)))
        i = i + 1

fn m2_errsum_dump():
    if g_m2_errsum_on == 0:
        return
    g_m2_scratch = alloc(512 * 8)
    g_m2_visited = alloc((g_func_count + 1) * 8)
    i: mut = 0
    loop:
        if i >= g_func_count:
            break
        j: mut = 0
        loop:
            if j >= g_func_count + 1:
                break
            encodeField(g_m2_visited, j * 8, 0, littleEndianField(8))
            j = j + 1
        g_m2_scratch_count = 0
        m2_err_closure(i)
        line: mut = "errset " + istr_get(fi_name(i)) + ":"
        if g_m2_scratch_count == 0:
            line = line + " -"
        else:
            j = 0
            loop:
                if j >= g_m2_scratch_count:
                    break
                line = line + " " + istr_get(decodeField(g_m2_scratch, j * 8, signedLittleEndianField(8)))
                j = j + 1
        println(line)
        i = i + 1

// ─── 规约标注（`#check` / `#ensure`）────────────────────────────────────
// 约束检查边界：
//   1. 判定逻辑只做常量折叠。唯一的红是 #check(常量假)，其余情况记为未证，不报错。
//   2. 未证不走诊断通道，只进入 --dump-vcs；否则 fail-closed 检查会把未证变成 rc=1。
//   3. 表达式子集不允许调用，纯度项为无效果。纯度时序问题尚未解决，当前只绕开：
//      生成期 fi_ispure 是乐观默认值。
//   4. 折叠器不改 AST、不建 IR、不写图和表，零足迹。量词实例化只用
//      g_spec_bind_* 的作用域栈传绑定值，仍不产生 AST/IR 节点。

// 折叠结果侧信道：`g_spec_fold_ok` = 0 表示本次折叠不可用（含子表达式不可折叠）。
// 显式侧信道而非哨兵值（int 全域都是合法值，因此哨兵必然歧义）。
g_spec_fold_ok : int, mut

// Quantifier instantiation binding stack. A bound name (ni) maps to one int
// value; the fold evaluator consults this stack for identifiers. Nested
// quantifiers push/pop, and shadowing is handled by "newest row wins".
fn spec_bind_push(ni: int, val: int):
    if g_spec_bind_cap == 0:
        g_spec_bind_cap = 16
        g_spec_bind_names = alloc(16 * 8)
        g_spec_bind_vals = alloc(16 * 8)
    if g_spec_bind_count >= g_spec_bind_cap:
        nc := g_spec_bind_cap * 2
        nn := alloc(nc * 8)
        byteCopy(g_spec_bind_names, 0, nn, 0, g_spec_bind_cap * 8)
        g_spec_bind_names = nn
        nv := alloc(nc * 8)
        byteCopy(g_spec_bind_vals, 0, nv, 0, g_spec_bind_cap * 8)
        g_spec_bind_vals = nv
        g_spec_bind_cap = nc
    encodeField(g_spec_bind_names, g_spec_bind_count * 8, ni, littleEndianField(8))
    encodeField(g_spec_bind_vals, g_spec_bind_count * 8, val, littleEndianField(8))
    g_spec_bind_count = g_spec_bind_count + 1

fn spec_bind_pop():
    if g_spec_bind_count > 0:
        g_spec_bind_count = g_spec_bind_count - 1

// Fold a quantifier by finite instantiation. This is deliberately incomplete:
//   * bool is a finite domain: forall/exists are decided exhaustively;
//   * int is infinite: sample 0..32 and -1..-32. An int exists is discharged
//     only on a concrete witness; an int forall is refuted only by a concrete
//     counterexample. Otherwise the result stays open (g_spec_fold_ok = 0).
// No finite sample ever proves an int forall.
fn spec_fold_quant(e: int) -> int:
    g_spec_fold_ok = 0
    ti := res_type_node(ast_b(e))
    ni := ast_a(e)
    body := ast_c(e)
    kind := ast_int_val(e)   // 0 = forall, 1 = exists
    if ti == TI_BOOL:
        spec_bind_push(ni, 0)
        vf := spec_fold_val(body)
        okf := g_spec_fold_ok
        spec_bind_pop()
        spec_bind_push(ni, 1)
        vt := spec_fold_val(body)
        okt := g_spec_fold_ok
        spec_bind_pop()
        if kind == 0:
            if (okf != 0 && vf == 0) || (okt != 0 && vt == 0):
                g_spec_fold_ok = 1
                return 0
            if okf != 0 && okt != 0 && vf != 0 && vt != 0:
                g_spec_fold_ok = 1
                return 1
            g_spec_fold_ok = 0
            return 0
        if (okf != 0 && vf != 0) || (okt != 0 && vt != 0):
            g_spec_fold_ok = 1
            return 1
        if okf != 0 && okt != 0 && vf == 0 && vt == 0:
            g_spec_fold_ok = 1
            return 0
        g_spec_fold_ok = 0
        return 0
    if ti == TI_INT:
        k: mut = 0
        loop:
            if k > 32:
                break
            spec_bind_push(ni, k)
            v := spec_fold_val(body)
            ok := g_spec_fold_ok
            spec_bind_pop()
            if ok != 0:
                if kind == 0 && v == 0:
                    g_spec_fold_ok = 1
                    return 0
                if kind == 1 && v != 0:
                    g_spec_fold_ok = 1
                    return 1
            k = k + 1
        k = 1
        loop:
            if k > 32:
                break
            spec_bind_push(ni, 0 - k)
            v2 := spec_fold_val(body)
            ok2 := g_spec_fold_ok
            spec_bind_pop()
            if ok2 != 0:
                if kind == 0 && v2 == 0:
                    g_spec_fold_ok = 1
                    return 0
                if kind == 1 && v2 != 0:
                    g_spec_fold_ok = 1
                    return 1
            k = k + 1
        g_spec_fold_ok = 0
        return 0
    g_spec_fold_ok = 0
    return 0

// Nullary enum variant expression -> its variant name ni, else -1. Used for
// closed enum equality folding in #cases(enum) obligations.
fn spec_variant_id(e: int) -> int:
    if e < 0:
        return -1
    k := ast_kind(e)
    if k == EXPR_IDENT:
        ni := ast_int_val(e)
        if enum_variant_owner_count(ni) > 0:
            return ni
        return -1
    if k == EXPR_ENUM_CONSTRUCTOR:
        if ast_b(e) >= 0:
            return -1
        ni2 := ast_a(e)
        if enum_variant_owner_count(ni2) > 0:
            return ni2
    return -1

// 常量折叠（int/bool 域；不可折叠，因此g_spec_fold_ok = 0）。
// 覆盖 = C1 子集里字面量闭合的形态：int/bool 字面量 · 一元 `-`/`!` · 二元 算术/比较/逻辑。
// 不做代数化简（如 `x*0`），只折字面量，避免把未证误升为已证。
fn spec_fold_val(e: int) -> int:
    g_spec_fold_ok = 0
    if e < 0:
        return 0
    k := ast_kind(e)
    if k == EXPR_INT:
        g_spec_fold_ok = 1
        return ast_int_val(e)
    if k == EXPR_BOOL:
        g_spec_fold_ok = 1
        return ast_int_val(e)
    if k == EXPR_UNARY:
        op := ast_c(e)
        v := spec_fold_val(ast_a(e))
        if g_spec_fold_ok == 0:
            return 0
        if op == UOP_NEG:
            g_spec_fold_ok = 1
            return 0 - v
        if op == UOP_NOT:
            g_spec_fold_ok = 1
            if v == 0:
                return 1
            return 0
        g_spec_fold_ok = 0
        return 0
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_EQ || op == OP_NE:
            va := spec_variant_id(ast_a(e))
            vb := spec_variant_id(ast_b(e))
            if va >= 0 && vb >= 0:
                g_spec_fold_ok = 1
                same := va == vb
                if op == OP_EQ:
                    if same:
                        return 1
                    return 0
                if same:
                    return 0
                return 1
        l := spec_fold_val(ast_a(e))
        if g_spec_fold_ok == 0:
            return 0
        r := spec_fold_val(ast_b(e))
        if g_spec_fold_ok == 0:
            return 0
        if op == OP_ADD:
            g_spec_fold_ok = 1
            return l + r
        if op == OP_SUB:
            g_spec_fold_ok = 1
            return l - r
        if op == OP_MUL:
            g_spec_fold_ok = 1
            return l * r
        if op == OP_DIV:
            if r == 0:
                g_spec_fold_ok = 0
                return 0
            g_spec_fold_ok = 1
            return l / r
        if op == OP_MOD:
            if r == 0:
                g_spec_fold_ok = 0
                return 0
            g_spec_fold_ok = 1
            return l % r
        if op == OP_EQ:
            g_spec_fold_ok = 1
            if l == r:
                return 1
            return 0
        if op == OP_NE:
            g_spec_fold_ok = 1
            if l != r:
                return 1
            return 0
        if op == OP_LT:
            g_spec_fold_ok = 1
            if l < r:
                return 1
            return 0
        if op == OP_GT:
            g_spec_fold_ok = 1
            if l > r:
                return 1
            return 0
        if op == OP_LE:
            g_spec_fold_ok = 1
            if l <= r:
                return 1
            return 0
        if op == OP_GE:
            g_spec_fold_ok = 1
            if l >= r:
                return 1
            return 0
        if op == OP_AND:
            g_spec_fold_ok = 1
            if l != 0 && r != 0:
                return 1
            return 0
        if op == OP_OR:
            g_spec_fold_ok = 1
            if l != 0 || r != 0:
                return 1
            return 0
        if op == OP_IMPLIES:
            // A ==> B is (not A) or B; both operands already folded.
            g_spec_fold_ok = 1
            if l == 0 || r != 0:
                return 1
            return 0
        g_spec_fold_ok = 0
        return 0
    if k == EXPR_SPEC_MATCH:
        // The completion-state postcondition must hold on every completion
        // path, so the two arms combine as a conjunction. A statically false
        // arm is therefore a hard V01; if either arm is not closed, the whole
        // proposition stays unproved.
        l := spec_fold_val(ast_a(e))
        if g_spec_fold_ok == 0:
            return 0
        r := spec_fold_val(ast_b(e))
        if g_spec_fold_ok == 0:
            return 0
        g_spec_fold_ok = 1
        if l != 0 && r != 0:
            return 1
        return 0
    if k == EXPR_IDENT:
        // Bound variable from a quantifier instantiation? Newest binding wins.
        b: mut = g_spec_bind_count - 1
        loop:
            if b < 0:
                break
            if decodeField(g_spec_bind_names, b * 8, signedLittleEndianField(8)) == ast_int_val(e):
                g_spec_fold_ok = 1
                return decodeField(g_spec_bind_vals, b * 8, signedLittleEndianField(8))
            b = b - 1
        return 0
    if k == EXPR_QUANT:
        return spec_fold_quant(e)
    return 0   // 变量 / 调用 / 字段 / 下标 / 字面量外一切，因此未证

// 规约标注检查：逐条走侧表。唯一的编译失败条件是 #check(常量假)，错误码 V01。
// #ensure 的常量假同样可以判定且必然错误，与 #check 同判。
fn spec_check_all():
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        // #cases rows are finalized as pairs; never fold them individually
        // (a false branch means the tactic is incomplete, not a V01 program bug).
        if spec_cases(i) != 0:
            i = i + 1
            next
        if spec_simp(i) != 0:
            i = i + 1
            next
        // T3：`#ensure` 的常量假同样可判定且必错，因此与 `#check` 同判。
        // #invariant 同理（循环入口断言为假必错）；#variant 是 int 度量，不参与
        // 布尔折叠，保持黄色直到终止性证明落地。
        if spec_kind(i) >= SPEC_KIND_VARIANT_WELLFOUNDED:
            i = i + 1
            next
        // A proof body with an unsupported tactic must not have its VCs
        // discharged by constant folding; keep them open.
        if proof_fn_unsupported(spec_fnode(i)) != 0:
            i = i + 1
            next
        ex := spec_expr(i)
        v := spec_fold_val(ex)
        if g_spec_fold_ok != 0:
            if v == 0:
                spec_set_status(i, SPEC_ST_RED)
                nm: mut = "#check(...)"
                if spec_callsite(i) != 0:
                    nm = "call-site precondition"
                if spec_kind(i) == SPEC_KIND_ENSURE:
                    nm = "#ensure(...)"
                else if spec_kind(i) >= SPEC_KIND_INVARIANT_INIT && spec_kind(i) <= SPEC_KIND_INVARIANT_EXIT:
                    nm = "#invariant(...)"
                // The split invariant rows share one proposition; report the
                // diagnostic once (init) and keep the other phases red.
                if spec_kind(i) != SPEC_KIND_INVARIANT_PRESERVE && spec_kind(i) != SPEC_KIND_INVARIANT_EXIT:
                    check_error(EC_V_CHECK_FALSE, nm + " is statically false", spec_line(i), spec_col(i))
            else:
                spec_set_status(i, SPEC_ST_GREEN)
        i = i + 1

// True purity computation.
// An impure call adds a state dependency. External functions that cannot be
// resolved are conservatively treated as impure.
//
// Pure (1) means all of the following hold. All judgments use IR and DF data and
// are conservative:
//  1. 体无 store 族：IR_STORE / IR_STORE_FIELD / IR_STORE_INDEX /
//   IR_STORE_INDEX_VAR / IR_STORE_PTR（裸指针写同为效应）；无 unsafe 区
//   （IR 无 unsafe 专用 opcode，按 SG_UNSAFE 区的归属函数判定）。
//  2. 体无 IO/FFI/并发效应 opcode：IR_CALL_EXTERN / IR_HOTPATCH_ROUTE /
//   IR_DYN_DISPATCH / IR_YIELD / IR_AWAIT / IR_INLINE 见 3。
//  3. 传递闭包内被调者全纯：IR_CALL 的 s3 = 名 ni 经 find_func 解析（不可解析 =
//   runtime builtin，因此不纯）；IR_INLINE 亦按 s1 经 find_func 解析，但 s1 的
//   含义依发射点分两形：调用旗标形（ir_gen.cr:1523）s1 = 函数名 ni；
//   @inline(expr) 形（ir_gen.cr:1373）s1 = 变量索引，该形必然解析失败，被保守判不纯。
//   误差方向是安全的。
//  4. 递归/SCC，因此保守不纯：不动点从全不纯起点升纯，自环/互环永远等不到
//   被调者已纯，因此自动留在不纯，无需显式 SCC 检测。
// 泛型源函数（无 IR 体、永不被调用，调用点解析到实例）：纯度 = 实例的合取
// （无实例 = 0），故实例与源同值恒成立。
//
// 时点：IR 生成结束之后（唯一入口 = df_state_finalize，见 dataflow.cr）。
// IR 体是纯度的唯一权威来源，而 IR 体逐函数生成（调用者先于被调者、含递归与
// 前向引用），因此check_all 尾部（声明就绪但 IR 体尚未生成）与 collect_decls 期
// （调用图未闭合）都不可用；状态依赖关系的消费者（df_connect_state）相应后移到同一时点
// （df_replay_state_chain），否则状态依赖关系只能读到生成期的乐观默认值。
//
// 默认值冻结注记：checker.cr 注册函数时 fi_set_ispure(..., 1) 是乐观默认值，有意保留。
// IR 生成期它的唯一消费者是 ir_gen.cr 的 lazy 判定；删除默认值会让 lazy 全部不发射，
// 发射路径逐字节改变。真纯度在 IR 生成后由本函数覆盖写回。

fn purity_is_global_var(var: int) -> int:
    if var < 0:
        return 0
    i: mut = 0
    loop:
        if i >= g_ir_global_count:
            return 0
        if backendGlobalVarAt(i) == var:
            return 1
        i = i + 1
    return 0

fn purity_op_effect(op: int) -> int:
    if op == IR_STORE:
        return 1
    if op == IR_STORE_FIELD:
        return 1
    if op == IR_STORE_INDEX:
        return 1
    if op == IR_STORE_INDEX_VAR:
        return 1
    if op == IR_STORE_PTR:
        return 1
    if op == IR_CALL_EXTERN:
        return 1
    if op == IR_HOTPATCH_ROUTE:
        return 1
    if op == IR_DYN_DISPATCH:
        return 1
    if op == IR_YIELD:
        return 1
    if op == IR_AWAIT:
        return 1
    if op == IR_ARENA_CLEAR:
        return 1
    return 0

// IR 函数序号（g_ir_func_* 表下标）-> 源 FuncInfo 下标；-1 = 越界（不可达防御）。
// 依据：IR 生成循环按源序跳过泛型函数发 IR；monomorph 实例只追加到 g_funcs
// 末尾（唯一创建点 = ir_gen.cr 的调用点），因此IR 序 = 源序非泛型子序列 ++ 实例创建序，
// 与本函数按源序跳过泛型的重放一致。调用方另按 g_ir_func_name_idx 复核名字，
// 复核失败即保守判不纯，防止映射漂移导致错误标记。
fn src_func_of_ir(irf: int) -> int:
    cnt: mut = 0
    i: mut = 0
    loop:
        if i >= g_func_count:
            return -1
        if fi_generic_count(i) == 0:
            if cnt == irf:
                return i
            cnt = cnt + 1
        i = i + 1
    return -1

// DF 节点序号 -> 所属 IR 函数序号（-1 = 无）。g_df_func_node_start 单调，因此线性
// 取下界即上界；unsafe 区稀少，不值得为它引二分。
fn df_func_of_node(pos: int) -> int:
    best: mut = -1
    irf: mut = 0
    loop:
        if irf >= g_ir_func_count:
            break
        if decodeField(g_df_func_node_start, irf * 8, signedLittleEndianField(8)) <= pos:
            best = irf
        irf = irf + 1
    return best

fn compute_all_purity():
    fcount := g_func_count
    if fcount <= 0:
        return
    if g_ir_func_count <= 0:
        return
    // 无 IR 体（check-only 路径），因此不覆盖默认值

    // 侧表（本函数自持）：local = 局部效应/硬不纯位；pure = 当前纯度工作值；
    // callee = 每条 IR 指令的可解析被调 fi（-1 = 非调用；不可解析记在 local 位）。
    // alloc 不保证清零（rt.s bump 分配器），因此三表全部显式初始化。
    local := alloc(fcount * 8)
    pure := alloc(fcount * 8)
    callee := alloc(g_ir_instr_count * 8)
    z: mut = 0
    loop:
        if z >= fcount:
            break
        encodeField(local, z * 8, 0, littleEndianField(8))
        encodeField(pure, z * 8, 0, littleEndianField(8))
        z = z + 1
    z = 0
    loop:
        if z >= g_ir_instr_count:
            break
        encodeField(callee, z * 8, -1, littleEndianField(8))
        z = z + 1

    // IR index -> source FuncInfo index. The fixed-point and unsafe-region
    // passes used to call src_func_of_ir per item, which rescanned g_funcs from
    // zero (O(functions^2)). Fill the reverse map once in source order.
    src_of_ir := alloc(g_ir_func_count * 8)
    z = 0
    loop:
        if z >= g_ir_func_count:
            break
        encodeField(src_of_ir, z * 8, -1, littleEndianField(8))
        z = z + 1
    sfi_n: mut = 0
    gfi: mut = 0
    loop:
        if gfi >= g_func_count:
            break
        if fi_generic_count(gfi) == 0:
            if sfi_n < g_ir_func_count:
                encodeField(src_of_ir, sfi_n * 8, gfi, littleEndianField(8))
            sfi_n = sfi_n + 1
        gfi = gfi + 1
    // Global-var membership set: the store-target check used to scan every
    // global for every IR_STORE (O(stores * globals)).
    is_gvar := alloc(g_ir_var_count * 8)
    z = 0
    loop:
        if z >= g_ir_var_count:
            break
        encodeField(is_gvar, z * 8, 0, littleEndianField(8))
        z = z + 1
    z = 0
    loop:
        if z >= g_ir_global_count:
            break
        gvv := backendGlobalVarAt(z)
        if gvv >= 0 && gvv < g_ir_var_count:
            encodeField(is_gvar, gvv * 8, 1, littleEndianField(8))
        z = z + 1

    // ── 1) 逐 IR 函数扫体：局部效应位 + 调用边解析 ──
    irf: mut = 0
    loop:
        if irf >= g_ir_func_count:
            break
        sfi := decodeField(src_of_ir, irf * 8, signedLittleEndianField(8))
        map_ok: mut = 1
        if sfi < 0:
            map_ok = 0
        else if decodeField(g_ir_func_name_idx, irf * 8, signedLittleEndianField(8)) != fi_name(sfi):
            map_ok = 0
        else if ast_kind(fi_ast_node(sfi)) == EXPR_EXTERN:
            map_ok = 0
        if map_ok == 0:
            // 映射漂移/extern 声明体（无可生成的体）：保守判不纯
            if sfi >= 0:
                encodeField(local, sfi * 8, 1, littleEndianField(8))
            irf = irf + 1
            next
        istart := decodeField(g_ir_func_instr_start, irf * 8, signedLittleEndianField(8))
        icnt := decodeField(g_ir_func_instr_count, irf * 8, signedLittleEndianField(8))
        ii: mut = istart
        loop:
            if ii >= istart + icnt:
                break
            op := iri_op(ii)
            if op == IR_STORE:
                // A store to a local slot is not an external effect. Global
                // stores remain impure; array/field/pointer stores stay in
                // purity_op_effect because they may alias external memory.
                dst := iri_s1(ii)
                if dst >= 0 && dst < g_ir_var_count && decodeField(is_gvar, dst * 8, signedLittleEndianField(8)) != 0:
                    encodeField(local, sfi * 8, 1, littleEndianField(8))
            else if purity_op_effect(op) != 0:
                encodeField(local, sfi * 8, 1, littleEndianField(8))
            if op == IR_CALL:
                cf := find_func(iri_s3(ii))
                if cf < 0:
                    encodeField(local, sfi * 8, 1, littleEndianField(8))
                // 不可解析（runtime builtin），因此不纯
                else:
                    encodeField(callee, ii * 8, cf, littleEndianField(8))
            if op == IR_INLINE:
                cf2 := find_func(iri_s1(ii))
                if cf2 < 0:
                    encodeField(local, sfi * 8, 1, littleEndianField(8))
                else:
                    encodeField(callee, ii * 8, cf2, littleEndianField(8))
            ii = ii + 1
        irf = irf + 1

    // ── 2) unsafe 区，因此归属函数不纯（IR 无 unsafe opcode：效应藏在块内裸操作里；
    //   归属 = 区起始节点落在哪个函数的节点区间）──
    si: mut = 0
    loop:
        if si >= g_sg_count:
            break
        if decodeField(g_sgs, si * ESZ_SG + OFF_SG_KIND, signedLittleEndianField(8)) == SG_UNSAFE:
            uf := df_func_of_node(decodeField(g_sgs, si * ESZ_SG + OFF_SG_NSTART, signedLittleEndianField(8)))
            if uf >= 0:
                usf := decodeField(src_of_ir, uf * 8, signedLittleEndianField(8))
                if usf >= 0:
                    encodeField(local, usf * 8, 1, littleEndianField(8))
        si = si + 1

    // ── 3) 不动点：全不纯起点升纯（保守单调，语义见头注 4）──
    changed: mut = 1
    loop:
        if changed == 0:
            break
        changed = 0
        irf = 0
        loop:
            if irf >= g_ir_func_count:
                break
            sf := decodeField(src_of_ir, irf * 8, signedLittleEndianField(8))
            if sf >= 0:
                if decodeField(local, sf * 8, signedLittleEndianField(8)) == 0:
                    if decodeField(pure, sf * 8, signedLittleEndianField(8)) == 0:
                        ist2 := decodeField(g_ir_func_instr_start, irf * 8, signedLittleEndianField(8))
                        ic2 := decodeField(g_ir_func_instr_count, irf * 8, signedLittleEndianField(8))
                        allpure: mut = 1
                        ii2: mut = ist2
                        loop:
                            if ii2 >= ist2 + ic2:
                                break
                            c := decodeField(callee, ii2 * 8, signedLittleEndianField(8))
                            if c >= 0:
                                if decodeField(pure, c * 8, signedLittleEndianField(8)) == 0:
                                    allpure = 0
                                    break
                            ii2 = ii2 + 1
                        if allpure != 0:
                            encodeField(pure, sf * 8, 1, littleEndianField(8))
                            changed = 1
            irf = irf + 1

    // ── 4) 泛型源（无 IR 体）回填：源纯度 = 实例合取（无实例 = 0）──
    fi: mut = 0
    loop:
        if fi >= fcount:
            break
        if fi_generic_count(fi) > 0:
            ninst: mut = 0
            allp: mut = 1
            gi: mut = 0
            loop:
                if gi >= state.purityInstances.purityInstCount:
                    break
                if purityInstSource(state, gi) == fi:
                    ninst = ninst + 1
                    nf := purityInstInstance(state, gi)
                    if nf >= 0 && nf < fcount:
                        if decodeField(pure, nf * 8, signedLittleEndianField(8)) == 0:
                            allp = 0
                    else:
                        allp = 0
                gi = gi + 1
            if ninst > 0 && allp != 0:
                encodeField(pure, fi * 8, 1, littleEndianField(8))
        fi = fi + 1

    // Scheduling ticks are observationally transparent: they only yield the
    // current activation. Mark them pure so user loops keep their purity.
    fi = 0
    loop:
        if fi >= fcount:
            break
        if streq(istr_get(fi_name(fi)), "conc_preempt_tick") != 0:
            encodeField(pure, fi * 8, 1, littleEndianField(8))
        if streq(istr_get(fi_name(fi)), "conc_plan_mark_range") != 0:
            encodeField(pure, fi * 8, 1, littleEndianField(8))
        if streq(istr_get(fi_name(fi)), "_conc_futex_wait") != 0:
            encodeField(pure, fi * 8, 1, littleEndianField(8))
        if streq(istr_get(fi_name(fi)), "_conc_futex_wake") != 0:
            encodeField(pure, fi * 8, 1, littleEndianField(8))
        fi = fi + 1

    // ── 5) 写回 ──
    fi = 0
    loop:
        if fi >= fcount:
            break
        fi_set_ispure(fi, decodeField(pure, fi * 8, signedLittleEndianField(8)))
        fi = fi + 1

// 自测辅助：按名查纯度（-1 = 无此函数，与 0/1 区分，防查不到被当不纯）。
fn fi_ispure_of(name_ni: int) -> int:
    fi := find_func(name_ni)
    if fi < 0:
        return -1
    return fi_ispure(fi)
