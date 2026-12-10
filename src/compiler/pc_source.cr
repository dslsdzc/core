// === pc_source.cr ===
// M4-PC source producer: recognise the finite bool fixed-point loop pattern in
// ordinary Core V6 source and turn it into the same ten CSR1 obligations.
//
// This does NOT change the language, the checker, or normal classification.
// `corec pc-verify-source FILE.cr` is an explicit producer command; `check` and
// `build` still leave the region UNKNOWN. The recognition is intentionally
// narrow:
//
//   FIXPT:
//     x : bool, mut = <bool literal/expr>
//     loop:
//         y := f(x)                 # f uses only x, bool literals, !, &&, ||
//         if y == x:
//             break
//         x = y
//
//   MUTUAL:
//     a : bool, mut = ...
//     b : bool, mut = ...
//     loop:
//         na := f(a, b)
//         nb := g(a, b)
//         if na == a && nb == b:
//             break
//         a = na
//         b = nb
//
// The operator/joint tables are extracted by evaluating the expression over the
// finite carrier {0,1}; expressions outside the allowed grammar are rejected.
// The resulting obligations are the same ten rows as `pc-selftest`/`pc-verify`.

g_pcsrc_found : int, mut
g_pcsrc_kind : int, mut
g_pcsrc_line : int, mut
g_pcsrc_graph : string, mut
g_pcsrc_msg : string, mut
g_pcsrc_fn_name : string, mut
g_pcsrc_col : int, mut
g_pcsrc_digest : string, mut
g_pcsrc_nvars : int, mut
g_pcsrc_v1 : string, mut
g_pcsrc_v2 : string, mut
g_pcsrc_x1 : int, mut
g_pcsrc_x2 : int, mut

fn pcsrc_reset():
    g_pcsrc_found = 0
    g_pcsrc_kind = 0
    g_pcsrc_line = 0
    g_pcsrc_graph = ""
    g_pcsrc_msg = ""
    g_pcsrc_fn_name = ""
    g_pcsrc_col = 0
    g_pcsrc_digest = ""
    g_pcsrc_nvars = 0
    g_pcsrc_v1 = ""
    g_pcsrc_v2 = ""
    g_pcsrc_x1 = 0
    g_pcsrc_x2 = 0

fn pcsrc_unwrap(n: int) -> int:
    x: mut = n
    while x >= 0 && ast_kind(x) == EXPR_STMT:
        x = ast_a(x)
    return x

fn pcsrc_let_name(n: int) -> string:
    if n < 0 || ast_kind(n) != EXPR_LET:
        return ""
    return istr_get(ast_a(n))

fn pcsrc_name(n: int) -> string:
    if n < 0:
        return ""
    if ast_kind(n) == EXPR_IDENT:
        return istr_get(ast_int_val(n))
    return ""

fn pcsrc_same_name(n: int, name: string) -> int:
    if n < 0:
        return 0
    if streq(pcsrc_name(n), name) != 0:
        return 1
    return 0

fn pcsrc_block_n(b: int) -> int:
    if b < 0 || ast_kind(b) != EXPR_BLOCK:
        return 0
    return ast_b(b)

fn pcsrc_block_at(b: int, i: int) -> int:
    return decodeField(g_block_stmts, (ast_a(b) + i) * 8, signedLittleEndianField(8))

// f(x) with only x, bool literals, !, &&, ||. Returns -1 for anything else.
fn pcsrc_set_vars1(name: string, x: int):
    g_pcsrc_nvars = 1
    g_pcsrc_v1 = name
    g_pcsrc_v2 = ""
    g_pcsrc_x1 = x
    g_pcsrc_x2 = 0

fn pcsrc_set_vars2(n1: string, n2: string):
    g_pcsrc_nvars = 2
    g_pcsrc_v1 = n1
    g_pcsrc_v2 = n2

// Evaluate f(...) over the declared variable names. Only bool literals,
// declared variables, !, &&, || are accepted; anything else returns -1.
fn pcsrc_eval(e: int, depth: int) -> int:
    if e < 0 || depth > 64:
        return -1
    k := ast_kind(e)
    if k == EXPR_BOOL:
        return ast_int_val(e) % 2
    if k == EXPR_IDENT:
        name := istr_get(ast_int_val(e))
        if g_pcsrc_nvars >= 1 && streq(name, g_pcsrc_v1) != 0:
            return g_pcsrc_x1
        if g_pcsrc_nvars >= 2 && streq(name, g_pcsrc_v2) != 0:
            return g_pcsrc_x2
        return -1
    if k == EXPR_UNARY:
        if ast_c(e) == UOP_NOT:
            v := pcsrc_eval(ast_a(e), depth + 1)
            if v < 0:
                return -1
            return 1 - v
        return -1
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op != OP_AND && op != OP_OR:
            return -1
        x := pcsrc_eval(ast_a(e), depth + 1)
        if x < 0:
            return -1
        y := pcsrc_eval(ast_b(e), depth + 1)
        if y < 0:
            return -1
        if op == OP_AND:
            if x != 0 && y != 0:
                return 1
            return 0
        if x != 0 || y != 0:
            return 1
        return 0
    return -1

fn pcsrc_block_has_break(b: int) -> int:
    if b < 0:
        return 0
    if ast_kind(b) == EXPR_BLOCK:
        n := pcsrc_block_n(b)
        i: mut = 0
        while i < n:
            s := pcsrc_unwrap(pcsrc_block_at(b, i))
            if s >= 0 && ast_kind(s) == EXPR_BREAK:
                return 1
            i = i + 1
        return 0
    s := pcsrc_unwrap(b)
    if s >= 0 && ast_kind(s) == EXPR_BREAK:
        return 1
    return 0

fn pcsrc_cond_eq(cond: int, ln: string, rn: string) -> int:
    c := pcsrc_unwrap(cond)
    if c < 0 || ast_kind(c) != EXPR_BINARY || ast_c(c) != OP_EQ:
        return 0
    if pcsrc_same_name(pcsrc_unwrap(ast_a(c)), ln) != 0 && pcsrc_same_name(pcsrc_unwrap(ast_b(c)), rn) != 0:
        return 1
    if pcsrc_same_name(pcsrc_unwrap(ast_a(c)), rn) != 0 && pcsrc_same_name(pcsrc_unwrap(ast_b(c)), ln) != 0:
        return 1
    return 0

fn pcsrc_cond_pair(cond: int, ln: string, rn: string) -> int:
    c := pcsrc_unwrap(cond)
    if c < 0 || ast_kind(c) != EXPR_BINARY || ast_c(c) != OP_AND:
        return 0
    if pcsrc_cond_eq(ast_a(c), ln, rn) != 0:
        return 1
    if pcsrc_cond_eq(ast_b(c), ln, rn) != 0:
        return 1
    return 0

// Find `name : bool, mut = ...` in the function's top-level block.
fn pcsrc_has_bool_mut(body: int, name: string) -> int:
    if body < 0 || ast_kind(body) != EXPR_BLOCK:
        return 0
    n := pcsrc_block_n(body)
    i: mut = 0
    while i < n:
        s := pcsrc_unwrap(pcsrc_block_at(body, i))
        if s >= 0 && ast_kind(s) == EXPR_LET:
            if streq(pcsrc_let_name(s), name) != 0 && ast_data(s) != 0 && ast_type_val(ast_b(s)) == TY_BOOL:
                return 1
        i = i + 1
    return 0

// Extract a single-variable FIXPT pattern from one loop body.
fn pcsrc_match_fixpt(body: int, fn_body: int) -> int:
    if pcsrc_block_n(body) != 3:
        return 0
    s0 := pcsrc_unwrap(pcsrc_block_at(body, 0))
    s1 := pcsrc_unwrap(pcsrc_block_at(body, 1))
    s2 := pcsrc_unwrap(pcsrc_block_at(body, 2))
    if s0 < 0 || s1 < 0 || s2 < 0:
        return 0
    if ast_kind(s0) != EXPR_LET || ast_kind(s1) != EXPR_IF || ast_kind(s2) != EXPR_ASSIGN:
        return 0
    xname := istr_get(ast_int_val(ast_a(s2)))
    yname := pcsrc_let_name(s0)
    if pcsrc_same_name(ast_b(s2), yname) == 0:
        return 0
    // `y := f(x)` must only reference the declared variable.
    f := ast_c(s0)
    pcsrc_set_vars1(xname, 0)
    f0 := pcsrc_eval(f, 0)
    pcsrc_set_vars1(xname, 1)
    f1 := pcsrc_eval(f, 0)
    if f0 < 0 || f1 < 0:
        return 0
    if pcsrc_cond_eq(ast_a(s1), yname, xname) == 0:
        return 0
    if pcsrc_block_has_break(ast_b(s1)) == 0:
        return 0
    if pcsrc_has_bool_mut(fn_body, xname) == 0:
        return 0
    g_pcsp_kind = PCSP_KIND_FIXPT
    g_pcsp_op_n = 2
    encodeField(g_pcsp_op_in, 0, 0, littleEndianField(8))
    encodeField(g_pcsp_op_out, 0, f0, littleEndianField(8))
    encodeField(g_pcsp_op_in, 1 * 8, 1, littleEndianField(8))
    encodeField(g_pcsp_op_out, 1 * 8, f1, littleEndianField(8))
    return 1

// Extract the two-variable MUTUAL pattern. `loop` is the EXPR_LOOP node and its
// body is EXPR_BLOCK; `ast_data(loop)` is not used here (passed body separately).
fn pcsrc_match_mutual(body: int, fn_body: int) -> int:
    if pcsrc_block_n(body) != 5:
        return 0
    s0 := pcsrc_unwrap(pcsrc_block_at(body, 0))
    s1 := pcsrc_unwrap(pcsrc_block_at(body, 1))
    s2 := pcsrc_unwrap(pcsrc_block_at(body, 2))
    s3 := pcsrc_unwrap(pcsrc_block_at(body, 3))
    s4 := pcsrc_unwrap(pcsrc_block_at(body, 4))
    if s0 < 0 || s1 < 0 || s2 < 0 || s3 < 0 || s4 < 0:
        return 0
    if ast_kind(s0) != EXPR_LET || ast_kind(s1) != EXPR_LET || ast_kind(s2) != EXPR_IF || ast_kind(s3) != EXPR_ASSIGN || ast_kind(s4) != EXPR_ASSIGN:
        return 0
    n1 := pcsrc_let_name(s0)
    n2 := pcsrc_let_name(s1)
    a1 := istr_get(ast_int_val(ast_a(s3)))
    a2 := istr_get(ast_int_val(ast_a(s4)))
    if pcsrc_same_name(ast_b(s3), n1) == 0 || pcsrc_same_name(ast_b(s4), n2) == 0:
        return 0
    if pcsrc_cond_pair(ast_a(s2), n1, a1) == 0:
        return 0
    if pcsrc_cond_pair(ast_a(s2), n2, a2) == 0:
        return 0
    if pcsrc_block_has_break(ast_b(s2)) == 0:
        return 0
    if pcsrc_has_bool_mut(fn_body, a1) == 0 || pcsrc_has_bool_mut(fn_body, a2) == 0:
        return 0
    // Evaluate the joint update table over {0,1}^2 using the actual names.
    f := ast_c(s0)
    g := ast_c(s1)
    pcsrc_set_vars2(a1, a2)
    g_pcsp_joint_n = 0
    av: mut = 0
    while av < 2:
        bv: mut = 0
        while bv < 2:
            g_pcsrc_x1 = av
            g_pcsrc_x2 = bv
            fo := pcsrc_eval(f, 0)
            gv := pcsrc_eval(g, 0)
            if fo < 0 || gv < 0:
                return 0
            encodeField(g_pcsp_joint_x, g_pcsp_joint_n * 8, fo, littleEndianField(8))
            encodeField(g_pcsp_joint_y, g_pcsp_joint_n * 8, gv, littleEndianField(8))
            g_pcsp_joint_n = g_pcsp_joint_n + 1
            bv = bv + 1
        av = av + 1
    g_pcsp_kind = PCSP_KIND_MUTUAL
    return 1

// `loop:` and `while true:` share the same body shape. Returns the loop body
// block, or -1 when the node is not a supported loop form.
fn pcsrc_loop_body(s: int) -> int:
    k := ast_kind(s)
    if k == EXPR_LOOP:
        return ast_a(s)
    if k == EXPR_WHILE:
        c := pcsrc_unwrap(ast_a(s))
        if c >= 0 && ast_kind(c) == EXPR_BOOL && ast_int_val(c) != 0:
            return ast_b(s)
    return -1

// Recursive scan of one statement. Nested loops/if blocks are visited in source
// order; the first recognisable loop wins.
fn pcsrc_scan_stmt(s0: int, fn_body: int, fn_name: string) -> int:
    s := pcsrc_unwrap(s0)
    if s < 0:
        return 0
    lb := pcsrc_loop_body(s)
    if lb >= 0:
        if pcsrc_match_fixpt(lb, fn_body) != 0:
            g_pcsrc_found = 1
            g_pcsrc_kind = PCSP_KIND_FIXPT
            g_pcsrc_fn_name = fn_name
            g_pcsrc_line = sm_span_line(ast_lo(s))
            g_pcsrc_col = sm_span_col(ast_lo(s))
            return 1
        if pcsrc_match_mutual(lb, fn_body) != 0:
            g_pcsrc_found = 1
            g_pcsrc_kind = PCSP_KIND_MUTUAL
            g_pcsrc_fn_name = fn_name
            g_pcsrc_line = sm_span_line(ast_lo(s))
            g_pcsrc_col = sm_span_col(ast_lo(s))
            return 1
        return pcsrc_scan_block(lb, fn_body, fn_name)
    k := ast_kind(s)
    if k == EXPR_BLOCK:
        return pcsrc_scan_block(s, fn_body, fn_name)
    if k == EXPR_IF:
        if pcsrc_scan_stmt(ast_b(s), fn_body, fn_name) != 0:
            return 1
        if ast_c(s) >= 0:
            if pcsrc_scan_stmt(ast_c(s), fn_body, fn_name) != 0:
                return 1
        return 0
    if k == EXPR_UNSAFE:
        return pcsrc_scan_stmt(ast_a(s), fn_body, fn_name)
    return 0

fn pcsrc_scan_block(body: int, fn_body: int, fn_name: string) -> int:
    n := pcsrc_block_n(body)
    i: mut = 0
    while i < n:
        if pcsrc_scan_stmt(pcsrc_block_at(body, i), fn_body, fn_name) != 0:
            return 1
        i = i + 1
    return 0

fn pcsrc_scan() -> int:
    i: mut = 0
    while i < g_ast_count:
        if ast_kind(i) == EXPR_FN:
            body := ast_data(i)
            if body >= 0 && ast_kind(body) == EXPR_BLOCK:
                fname := istr_get(ast_a(i))
                if pcsrc_scan_block(body, body, fname) != 0:
                    return 1
        i = i + 1
    return 0

fn pcsrc_init_lattice():
    g_pcsp_carrier_n = 2
    encodeField(g_pcsp_carrier, 0, 0, littleEndianField(8))
    encodeField(g_pcsp_carrier, 1 * 8, 1, littleEndianField(8))
    g_pcsp_leq_n = 3
    encodeField(g_pcsp_leq, 0, 0, littleEndianField(8))
    encodeField(g_pcsp_leq, 1 * 8, 0, littleEndianField(8))
    encodeField(g_pcsp_leq, 2 * 8, 0, littleEndianField(8))
    encodeField(g_pcsp_leq, 3 * 8, 1, littleEndianField(8))
    encodeField(g_pcsp_leq, 4 * 8, 1, littleEndianField(8))
    encodeField(g_pcsp_leq, 5 * 8, 1, littleEndianField(8))

// --- Receipt (`.pcr`) ---
//
// Written only after the CSR1/CERT/TRST/kernel path succeeded. It binds the
// source-content digest, function/loop position, computed identity, obligation
// count, CSR path and each obligation/evidence digest. `corec check
// --pc-receipt` re-derives all of these from the current source+CSR before it
// registers a VerifiedProofReceipt.

g_pcr_found : int, mut
g_pcr_kind : int, mut
g_pcr_graph : string, mut
g_pcr_region : int, mut
g_pcr_identity : int, mut
g_pcr_digest : string, mut
g_pcr_obligations : int, mut
g_pcr_csr : string, mut
g_pcr_csr_digest : string, mut
g_pcr_cert_n : int, mut

fn pcsrc_write_receipt(path: string, csr_path: string, expected: int) -> int:
    out: mut = "pcr 1\n"
    out = out + "kind "
    if g_pcsp_kind == PCSP_KIND_FIXPT:
        out = out + "FIXPT\n"
    else:
        out = out + "MUTUAL\n"
    out = out + "graph " + g_pcsp_graph + "\n"
    out = out + "region " + intStr(g_pcsp_region) + "\n"
    out = out + "identity " + intStr(g_pcsp_identity_computed) + "\n"
    out = out + "source_digest " + g_pcsrc_digest + "\n"
    out = out + "obligations " + intStr(expected) + "\n"
    out = out + "csr " + csr_path + "\n"
    csr_text := readFile(csr_path)
    out = out + "csr_digest " + csr1_hex(csr1_sha256(csr_text)) + "\n"
    i: mut = 0
    while i < g_spec_count:
        if decodeField(g_csr1_vc_res, i * 8, signedLittleEndianField(8)) == 1:
            oid := handleFromWord(decodeField(g_csr1_vc_oblig, i * 8, signedLittleEndianField(8)))
            eid := csr1_evidence_id(oid, handleFromWord(decodeField(g_csr1_vc_ptext, i * 8, signedLittleEndianField(8))), handleFromWord(decodeField(g_csr1_vc_pdig, i * 8, signedLittleEndianField(8))))
            out = out + "cert " + csr1_hex(oid) + " " + csr1_hex(eid) + "\n"
        i = i + 1
    if writeFile(path, out) < 0:
        return -1
    return 0

fn pcr_reset():
    g_pcr_found = 0
    g_pcr_kind = 0
    g_pcr_graph = ""
    g_pcr_region = -1
    g_pcr_identity = -1
    g_pcr_digest = ""
    g_pcr_obligations = -1
    g_pcr_csr = ""
    g_pcr_csr_digest = ""
    g_pcr_cert_n = 0

fn pcr_parse(text: string) -> int:
    pcr_reset()
    if strlen(text) == 0:
        return 0
    pos: mut = 0
    seen: mut = 0
    while pos < strlen(text):
        start: mut = pos
        ls: mut = pos
        while ls < strlen(text) && byteLoad(text, ls) != 10 && byteLoad(text, ls) != 13:
            ls = ls + 1
        le: mut = ls
        pos = le
        if pos < strlen(text) && byteLoad(text, pos) == 13:
            pos = pos + 1
        if pos < strlen(text) && byteLoad(text, pos) == 10:
            pos = pos + 1
        // trim trailing spaces
        while le > 0 && (byteLoad(text, le - 1) == 32 || byteLoad(text, le - 1) == 9):
            le = le - 1
        a: mut = start
        while a < le && (byteLoad(text, a) == 32 || byteLoad(text, a) == 9):
            a = a + 1
        if a >= le || byteLoad(text, a) == 35:
            next
        kend: mut = a
        while kend < le && byteLoad(text, kend) != 32 && byteLoad(text, kend) != 9:
            kend = kend + 1
        key := substr(text, a, kend - a)
        vstart: mut = kend
        while vstart < le && (byteLoad(text, vstart) == 32 || byteLoad(text, vstart) == 9):
            vstart = vstart + 1
        if streq(key, "pcr") != 0:
            if streq(substr(text, vstart, le - vstart), "1") == 0:
                return 0
            seen = 1
            next
        if streq(key, "kind") != 0:
            kv := substr(text, vstart, le - vstart)
            if streq(kv, "FIXPT") != 0:
                g_pcr_kind = PCSP_KIND_FIXPT
            else if streq(kv, "MUTUAL") != 0:
                g_pcr_kind = PCSP_KIND_MUTUAL
            else:
                return 0
        else if streq(key, "graph") != 0:
            g_pcr_graph = substr(text, vstart, le - vstart)
        else if streq(key, "region") != 0:
            v := pcsp_parse_int(text, vstart)
            if v < 0:
                return 0
            g_pcr_region = v
        else if streq(key, "identity") != 0:
            v := pcsp_parse_int(text, vstart)
            if v < 0:
                return 0
            g_pcr_identity = v
        else if streq(key, "source_digest") != 0:
            g_pcr_digest = substr(text, vstart, le - vstart)
        else if streq(key, "obligations") != 0:
            v := pcsp_parse_int(text, vstart)
            if v < 0:
                return 0
            g_pcr_obligations = v
        else if streq(key, "csr") != 0:
            g_pcr_csr = substr(text, vstart, le - vstart)
        else if streq(key, "csr_digest") != 0:
            g_pcr_csr_digest = substr(text, vstart, le - vstart)
        else if streq(key, "cert") != 0:
            g_pcr_cert_n = g_pcr_cert_n + 1
        else:
            return 0
        if pos <= ls:
            break
    if seen == 0 || g_pcr_kind == 0 || strlen(g_pcr_graph) == 0 || g_pcr_region < 0 || g_pcr_identity < 0 || strlen(g_pcr_digest) == 0 || g_pcr_obligations < 0 || strlen(g_pcr_csr) == 0 || strlen(g_pcr_csr_digest) == 0:
        return 0
    return 1

fn pcr_unavailable(reason: string):
    print("[pc-receipt] classification=UNKNOWN reason=")
    println(reason)

fn pc_receipt_check(receipt_path: string, src_path: string) -> int:
    text := readFile(receipt_path)
    if pcr_parse(text) == 0:
        pcr_unavailable("PC20-receipt-format")
        return 1
    if g_pcr_cert_n != g_pcr_obligations:
        pcr_unavailable("PC11-missing-cert")
        return 1
    csr_text := readFile(g_pcr_csr)
    if strlen(csr_text) == 0:
        pcr_unavailable("PC11-missing-cert")
        return 1
    csr_digest := csr1_hex(csr1_sha256(csr_text))
    if streq(csr_digest, g_pcr_csr_digest) == 0:
        pcr_unavailable("PC15-csr-digest")
        return 1
    cmd := "nice -n 19 python3 tests/kernel/csr_check.py --check \"" + g_pcr_csr + "\" --require-kernel"
    if system(cmd) != 0:
        pcr_unavailable("PC11-missing-cert")
        return 1
    if pcsrc_prepare(src_path) == 0:
        pcr_unavailable("PC10-source-digest")
        return 1
    if streq(g_pcsrc_digest, g_pcr_digest) == 0:
        pcr_unavailable("PC10-source-digest")
        return 1
    if g_pcsp_kind != g_pcr_kind || g_pcsp_region != g_pcr_region || g_pcsp_identity_computed != g_pcr_identity || streq(g_pcsp_graph, g_pcr_graph) == 0:
        pcr_unavailable("PC12-identity")
        return 1
    // Generate the graph facts and locate the loop region by AST position.
    ir_gen_all()
    classification_analyze()
    target: mut = -1
    si: mut = 0
    while si < g_sg_count:
        node := sg_ast_node(si)
        if node >= 0:
            line := sm_span_line(ast_lo(node))
            col := sm_span_col(ast_lo(node))
            if line == g_pcsrc_line && col == g_pcsrc_col:
                target = si
                break
        si = si + 1
    if target < 0:
        // Fallback: smallest region whose span contains the loop line.
        si = 0
        while si < g_sg_count:
            node := sg_ast_node(si)
            if node >= 0:
                lo := sm_span_line(ast_lo(node))
                hi := sm_span_line(ast_hi(node))
                if g_pcsrc_line >= lo && g_pcsrc_line <= hi:
                    target = si
                    break
            si = si + 1
    if target < 0:
        pcr_unavailable("PC13-region")
        return 1
    f := classification_region_facts(target)
    kind: mut = PC_KIND_FIXPT
    if g_pcr_kind == PCSP_KIND_MUTUAL:
        kind = PC_KIND_MUTUAL
    gid := pc_region_graph_identity(target)
    cid := pc_constraint_identity(target, kind, f.dep, f.loop_semantics, f.relation, f.feedback_vars)
    sid := pc_solution_identity(gid, cid, kind)
    pc_register_receipt(kind, PC_STATUS_VERIFIED, 0, gid, cid, sid, 0, 0)
    classification_analyze()
    ok: mut = 0
    if kind == PC_KIND_FIXPT:
        if classification_region_loop(target) == CLS_LOOP_FIXPT:
            ok = 1
    else:
        if classification_region_relation(target) == CLS_REL_MUTUAL:
            ok = 1
    if ok == 0:
        pcr_unavailable("PC14-gate")
        return 1
    noncausal_analyze()
    print("[pc-receipt] registered kind=")
    if kind == PC_KIND_FIXPT:
        print("FIXPT")
    else:
        print("MUTUAL")
    print(" region=")
    print(intStr(target))
    print(" graph=")
    print(g_pcsp_graph)
    print(" identity=")
    print(intStr(g_pcsp_identity_computed))
    print(" obligations=")
    println(intStr(g_pcr_obligations))
    print("[pc-receipt] classification=")
    if kind == PC_KIND_FIXPT:
        print("FIXPT")
    else:
        print("MUTUAL")
    print(" plan=")
    println(nc_class_name(mapping_plan_node(target).mclass))
    return 0

fn pcsrc_emit(out_path: string, require_kernel: int, receipt_path: string) -> int:
    g_pc_trust_active = 1
    g_pc_trust_policy = "pc-verify-source"
    g_m4_vc_base = g_spec_count
    g_m4_vc_n = 0
    expected := pcsp_append_rows()
    rc := csr1_write(out_path)
    if rc != 0:
        print("[pc-verify-source] classification=UNKNOWN reason=PC07-csr-write\n")
        return 1
    proved: mut = 0
    certs: mut = 0
    i: mut = 0
    while i < g_spec_count:
        if decodeField(g_csr1_vc_res, i * 8, signedLittleEndianField(8)) == 1:
            proved = proved + 1
            if decodeField(g_csr1_vc_cert, i * 8, signedLittleEndianField(8)) != 4294967295:
                certs = certs + 1
        i = i + 1
    if proved != expected || certs != expected || strlen(g_csr1_kernel_build) == 0:
        print("[pc-verify-source] classification=UNKNOWN reason=PC08-unproven csr=")
        print(out_path)
        print(" proved=")
        print(intStr(proved))
        print(" certs=")
        println(intStr(certs))
        return 1
    if require_kernel != 0:
        cmd := "nice -n 19 python3 tests/kernel/csr_check.py --check \"" + out_path + "\" --require-kernel"
        if system(cmd) != 0:
            print("[pc-verify-source] classification=UNKNOWN reason=PC09-external-check csr=")
            println(out_path)
            return 1
    if strlen(receipt_path) > 0:
        if pcsrc_write_receipt(receipt_path, out_path, expected) != 0:
            print("[pc-verify-source] classification=UNKNOWN reason=PC15-receipt-write\n")
            return 1
    print("[pc-verify-source] certified kind=")
    if g_pcsp_kind == PCSP_KIND_FIXPT:
        print("FIXPT")
    else:
        print("MUTUAL")
    print(" graph=")
    print(g_pcsp_graph)
    print(" region=")
    print(intStr(g_pcsp_region))
    print(" identity=")
    print(intStr(g_pcsp_identity_computed))
    print(" obligations=")
    print(intStr(expected))
    print(" proved=")
    print(intStr(proved))
    print(" certs=")
    print(intStr(certs))
    print(" csr=")
    println(out_path)
    return 0

// Bind the current parsed source to its finite pattern. Returns 1 on success and
// leaves g_pcsp_graph/region/identity + g_pcsrc_digest bound.
fn pcsrc_prepare(src_path: string) -> int:
    pcsrc_reset()
    pcsp_reset()
    pcsrc_init_lattice()
    if pcsrc_scan() == 0:
        return 0
    // Source identity = content digest + function/loop position. The digest is
    // injected into graph and the position into region, so the same source at a
    // different position or content cannot reuse a certificate.
    g_pcsrc_digest = csr1_hex(csr1_hash_parts("CORE-PC-SOURCE-1", sm_main_text(), ""))
    g_pcsp_graph = "source:" + csr1_basename(src_path) + "#" + g_pcsrc_digest + "@" + g_pcsrc_fn_name + ":" + intStr(g_pcsrc_line) + ":" + intStr(g_pcsrc_col)
    g_pcsp_region = g_pcsrc_line * 10000 + g_pcsrc_col
    if g_pcsrc_kind == PCSP_KIND_MUTUAL:
        g_pcsp_least = 0
    if pcsp_validate_lattice() == 0:
        return 0
    g_pcsp_identity_computed = pcsp_compute_identity()
    return 1

fn pc_verify_source_run(src_path: string, out_path: string, require_kernel: int, receipt_path: string) -> int:
    if pcsrc_prepare(src_path) == 0:
        if g_pcsp_err != PCSP_E_NONE:
            print("[pc-verify-source] classification=UNKNOWN reason=")
            print(pcsp_err_name(g_pcsp_err))
            print(" ")
            println(g_pcsp_msg)
        else:
            print("[pc-verify-source] classification=UNKNOWN reason=PCS01-pattern ")
            println("no finite bool fixed-point loop recognised")
        return 1
    if strlen(out_path) == 0:
        out_path = "build/pc-verify-source.csr"
    return pcsrc_emit(out_path, require_kernel, receipt_path)
