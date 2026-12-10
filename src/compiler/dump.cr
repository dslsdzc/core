// === dump.cr ===
// IR/CCR dump formatting helpers and diagnostic output commands.

g_dump_buf : string, mut
g_dump_pos : int, mut
g_dump_cap : int, mut

// Growable output buffer for dumps. Call reset before a new dump; finish
// returns a NUL-terminated copy of the accumulated bytes.
fn dump_buf_reset():
    g_dump_cap = 4096
    g_dump_buf = alloc(g_dump_cap)
    g_dump_pos = 0

fn dump_buf_grow(needed: int):
    if needed < g_dump_cap:
        return
    nc: mut = g_dump_cap * 2
    loop:
        if nc > needed:
            break
        nc = nc * 2
    nb := alloc(nc)
    if g_dump_pos > 0:
        byteCopy(g_dump_buf, 0, nb, 0, g_dump_pos)
    g_dump_buf = nb
    g_dump_cap = nc

fn dump_buf_append(s: string):
    sl := strlen(s)
    dump_buf_grow(g_dump_pos + sl + 1)
    i: mut = 0
    loop:
        if i >= sl:
            break
        byteStore(g_dump_buf, g_dump_pos + i, byteLoad(s, i))
        i = i + 1
    g_dump_pos = g_dump_pos + sl

fn dump_buf_finish() -> string:
    out := alloc(g_dump_pos + 1)
    if g_dump_pos > 0:
        byteCopy(g_dump_buf, 0, out, 0, g_dump_pos)
    byteStore(out, g_dump_pos, 0)
    return out

fn ir_var_str(var_idx: int) -> string:
    if var_idx < 0:
        return ""
    n: mut = get_ir_var_name(var_idx)
    if strlen(n) > 0:
        return n
    return intStr(var_idx)

fn type_kind_name(tk: int) -> string:
    return match tk:
        | 0 => "int"
        | 1 => "dex"
        | 2 => "bool"
        | 3 => "str"
        | 4 => "unit"
        | 5 => "never"
        | 6 => "char"
        | 8 => "dex"   // TI_DEX_S => fixed-point exact form.
        | _ => "?"

fn binop_name(op: int) -> string:
    return match op:
        | 1 => "+"
        | 2 => "-"
        | 3 => "*"
        | 4 => "/"
        | 5 => "%"
        | 6 => "=="
        | 7 => "!="
        | 8 => "<"
        | 9 => ">"
        | 10 => "<="
        | 11 => ">="
        | 12 => "&&"
        | 13 => "||"
        | 23 => "==>"
        | 17 => "+ (ptr)"
        | 18 => "- (ptr)"
        | 19 => "- (diff)"
        | _ => "?"

// Format one linear IR instruction. The opcode name is padded to 18 columns,
// then each opcode's operand shape decides the text; unknown opcodes fall back
// to raw slot values.
fn ir_instr_str(instr_idx: int) -> string:
    opname := df_opcode_name(iri_op(instr_idx), iri_s3(instr_idx))
    s: mut = "  "
    s = s + opname
    pa: mut = strlen(opname)
    loop:
        if pa >= 18:
            break
        s = s + " "
        pa = pa + 1

    if iri_op(instr_idx) == IR_CONST:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = " + intStr(iri_s1(instr_idx))
        return s
    if iri_op(instr_idx) == IR_BINARY:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = " + ir_var_str(iri_s1(instr_idx)) + " " + binop_name(iri_s3(instr_idx)) + " " + ir_var_str(iri_s2(instr_idx))
        return s
    if iri_op(instr_idx) == IR_UNARY:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = unary(" + ir_var_str(iri_s1(instr_idx)) + ")"
        return s
    if iri_op(instr_idx) == IR_CALL:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = call " + istr_get(iri_s3(instr_idx)) + "("
        ai: mut = 0
        a_first: mut = 1
        loop:
            if ai >= iri_s2(instr_idx):
                break
            if a_first == 0:
                s = s + ", "
            s = s + ir_var_str(iri_s1(instr_idx) + ai)
            a_first = 0
            ai = ai + 1
        s = s + ")"
        return s
    if iri_op(instr_idx) == IR_RETURN:
        if iri_s1(instr_idx) >= 0:
            s = s + ir_var_str(iri_s1(instr_idx))
        else:
            s = s + "void"
        return s
    if iri_op(instr_idx) == IR_ALLOC:
        s = s + ir_var_str(iri_dest(instr_idx)) + " : " + type_kind_name(iri_tk(instr_idx))
        return s
    if iri_op(instr_idx) == IR_ALLOC_STRUCT:
        s = s + ir_var_str(iri_dest(instr_idx)) + " : struct " + istr_get(iri_s3(instr_idx))
        return s
    if iri_op(instr_idx) == IR_ALLOC_ARRAY:
        s = s + ir_var_str(iri_dest(instr_idx)) + "[" + intStr(iri_s1(instr_idx)) + "]"
        return s
    if iri_op(instr_idx) == IR_ARENA_CLEAR:
        s = s + "arena_clear " + ir_var_str(iri_s1(instr_idx))
        return s
    if iri_op(instr_idx) == IR_ALLOC_AT:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = alloc_at(" + intStr(iri_s1(instr_idx)) + ", " + intStr(iri_s2(instr_idx)) + ", " + intStr(iri_s3(instr_idx)) + ")"
        return s
    if iri_op(instr_idx) == IR_STORE:
        s = s + ir_var_str(iri_s1(instr_idx)) + " <- " + ir_var_str(iri_s2(instr_idx))
        return s
    if iri_op(instr_idx) == IR_LOAD:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = " + ir_var_str(iri_s1(instr_idx))
        return s
    if iri_op(instr_idx) == IR_LOAD_FIELD:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = " + ir_var_str(iri_s1(instr_idx)) + "." + intStr(iri_s3(instr_idx))
        return s
    if iri_op(instr_idx) == IR_STORE_FIELD:
        s = s + ir_var_str(iri_s1(instr_idx)) + "." + intStr(iri_s3(instr_idx)) + " <- " + ir_var_str(iri_s2(instr_idx))
        return s
    if iri_op(instr_idx) == IR_LOAD_INDEX:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = " + ir_var_str(iri_s1(instr_idx)) + "[" + intStr(iri_s3(instr_idx)) + "]"
        return s
    if iri_op(instr_idx) == IR_STORE_INDEX:
        s = s + ir_var_str(iri_s1(instr_idx)) + "[" + intStr(iri_s3(instr_idx)) + "] <- " + ir_var_str(iri_s2(instr_idx))
        return s
    if iri_op(instr_idx) == IR_LOAD_INDEX_VAR:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = " + ir_var_str(iri_s1(instr_idx)) + "[" + ir_var_str(iri_s2(instr_idx)) + "]"
        return s
    if iri_op(instr_idx) == IR_STORE_INDEX_VAR:
        s = s + ir_var_str(iri_s1(instr_idx)) + "[" + ir_var_str(iri_s2(instr_idx)) + "] <- " + ir_var_str(iri_dest(instr_idx))
        return s
    if iri_op(instr_idx) == IR_MAKE_ENUM:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = make_enum(" + istr_get(iri_s1(instr_idx)) + ")"
        return s
    if iri_op(instr_idx) == IR_REF:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = ref " + ir_var_str(iri_s1(instr_idx))
        return s
    if iri_op(instr_idx) == IR_DEREF:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = deref " + ir_var_str(iri_s1(instr_idx))
        return s
    if iri_op(instr_idx) == IR_STORE_PTR:
        s = s + ir_var_str(iri_s1(instr_idx)) + " := " + ir_var_str(iri_s2(instr_idx))
        return s
    if iri_op(instr_idx) == IR_MATCH:
        // CASE rows live in the global table; print the range so the cir dump
        // and --dump-objects agree on which rows belong to this node.
        s = s + "match " + ir_var_str(iri_s1(instr_idx)) + " cases " + intStr(iri_s2(instr_idx)) + ".." + intStr(iri_s2(instr_idx) + iri_s3(instr_idx))
        return s
    if iri_op(instr_idx) == IR_JUMP:
        s = s + "goto label" + intStr(iri_s1(instr_idx))
        return s
    if iri_op(instr_idx) == IR_LABEL:
        s = s + "label" + intStr(iri_s1(instr_idx)) + ":"
        return s
    if iri_op(instr_idx) == IR_PHI:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = phi("
        pi: mut = 0
        p_first: mut = 1
        loop:
            if pi >= iri_s2(instr_idx):
                break
            if p_first == 0:
                s = s + ", "
            s = s + ir_var_str(iri_s1(instr_idx) + pi)
            p_first = 0
            pi = pi + 1
        s = s + ")"
        return s
    if iri_op(instr_idx) == IR_LOAD_ENUM_TAG:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = tag " + ir_var_str(iri_s1(instr_idx))
        return s
    if iri_op(instr_idx) == IR_SLICE:
        s = s + ir_var_str(iri_dest(instr_idx)) + " = slice " + ir_var_str(iri_s1(instr_idx)) + "[" + ir_var_str(iri_s2(instr_idx)) + ":" + ir_var_str(iri_s3(instr_idx)) + "]"
        return s

    s = s + "dest=" + ir_var_str(iri_dest(instr_idx)) + " s1=" + intStr(iri_s1(instr_idx)) + " s2=" + intStr(iri_s2(instr_idx)) + " s3=" + intStr(iri_s3(instr_idx))
    return s

// `corec ir` command: run the frontend, build the DF graph as DOT, and write it
// beside the source (replacing a `.cr` suffix with `.cir`). Returns 1 on read,
// parse, check, or write failure.
fn cmd_ir(src_path: string) -> int:
    source := readFile(src_path)
    if strlen(source) == 0:
        print("error: cannot read ")
        println(src_path)
        return 1
    g_source_dir = dirname(src_path)
    d := parse_diag_new()  // fresh handle per tokenize pass
    sm_reset()
    g_source_path = src_path
    source_file := sm_add_file(src_path, source)
    g_main_sm = source_file
    tokenize(d, source_file, 0)
    g_str_count = 0
    res_imports(d)
    parse_all_files(d)
    check_all()
    if g_diag_count > 0:
        print_diagnostics()
        return 1
    if parse_diag_count(d) > 0:
        print_parse_errors(d)
        return 1
    ir_gen_all()
    dot := df_graph_to_dot()

    cir_path: mut = src_path
    slen := strlen(src_path)
    if slen > 3:
        ext := substr(src_path, slen - 3, 3)
        if streq(ext, ".cr") != 0:
            cir_path = substr(src_path, 0, slen - 3) + ".cir"

    written := writeFile(cir_path, dot)
    if written < 0:
        print("error: could not write ")
        println(cir_path)
        return 1
    print(" -> ")
    print(cir_path)
    print(" (")
    print(intStr(g_df_node_count))
    print(" nodes, ")
    print(intStr(g_df_edge_count))
    println(" edges)")
    return 0

// Text dump of the linear control-flow graph: a function header, its regions
// (SG_IF, SG_LOOP, SG_FOR, SG_FLOW, SG_UNSAFE), and label blocks. Used by
// main.cr's cir command, which writes stdout.
fn cir_text_dump() -> string:
    dump_buf_reset()
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        name_ni := decodeField(g_ir_func_name_idx, fi * 8, signedLittleEndianField(8))
        dump_buf_append("Function: ")
        dump_buf_append(istr_get(name_ni))
        dump_buf_append("\n")
        start := decodeField(g_ir_func_instr_start, fi * 8, signedLittleEndianField(8))
        count := decodeField(g_ir_func_instr_count, fi * 8, signedLittleEndianField(8))
        // Region list for this function (regions whose DFNode start falls in
        // this function's instruction range)
        ri: mut = 0
        loop:
            if ri >= g_sg_count:
                break
            rkind := decodeField(g_sgs, ri * ESZ_SG + OFF_SG_KIND, signedLittleEndianField(8))
            rstart := decodeField(g_sgs, ri * ESZ_SG + OFF_SG_NSTART, signedLittleEndianField(8))
            rend := decodeField(g_sgs, ri * ESZ_SG + OFF_SG_EXIT, signedLittleEndianField(8))
            if rstart >= start && rstart < start + count:
                rend := decodeField(g_sgs, ri * ESZ_SG + OFF_SG_EXIT, signedLittleEndianField(8))
                if rend >= 0:
                    // skip unclosed (EXIT<0) regions
                    rname: mut = "?"
                    if rkind == SG_FUNC:
                        rname = "func"
                    if rkind == SG_IF:
                        rname = "if"
                    if rkind == SG_LOOP:
                        rname = "loop"
                    if rkind == SG_FOR:
                        rname = "for"
                    if rkind == SG_FLOW:
                        rname = "flow"
                    if rkind == SG_UNSAFE:
                        rname = "unsafe"
                    dump_buf_append("  Region: ")
                    dump_buf_append(rname)
                    dump_buf_append(" nodes ")
                    dump_buf_append(intStr(rstart))
                    dump_buf_append("..")
                    dump_buf_append(intStr(rend))
                    dump_buf_append("\n")
            ri = ri + 1
        in_block: mut = 0
        ii: mut = 0
        loop:
            if ii >= count:
                break
            if iri_op(start + ii) == IR_LABEL:
                if in_block != 0:
                    dump_buf_append("\n")
                dump_buf_append("  Block: label")
                dump_buf_append(intStr(iri_s1(start + ii)))
                dump_buf_append("\n")
                in_block = 1
            else:
                dump_buf_append("    ")
                dump_buf_append(ir_instr_str(start + ii))
                dump_buf_append("\n")
            ii = ii + 1
        dump_buf_append("\n")
        fi = fi + 1

    // VSDG state edges: side-effect chain + loop termination dependencies
    dump_buf_append("State edges:\n")
    ei: mut = 0
    loop:
        if ei >= g_df_edge_count:
            break
        if decodeField(g_df_edges, ei * ESZ_DFEDGE + OFF_DFE_KIND, signedLittleEndianField(8)) != 0:
            e_from := decodeField(g_df_edges, ei * ESZ_DFEDGE + OFF_DFE_FROM, signedLittleEndianField(8))
            e_to := decodeField(g_df_edges, ei * ESZ_DFEDGE + OFF_DFE_TO, signedLittleEndianField(8))
            dump_buf_append("  state: n")
            dump_buf_append(intStr(e_from))
            dump_buf_append(" -> n")
            dump_buf_append(intStr(e_to))
            dump_buf_append("\n")
        ei = ei + 1
    return dump_buf_finish()

// Hidden test channel: cir --dump-tk-terms.
// It gives a per-node view of the single-slot type encoding: OFF_DF_TK holds the
// type-term reference, OFF_DF_AUX holds the auxiliary code, and
// sh_dfn_code_of_slots derives the code used by iri_tk and the .ccr NOD records.
// The term structure (tag, a, b, c) is read directly from g_type_terms. Cold and
// warm paths dump through the same channel for line-by-line comparison.
// The channel is read-only and produces no artifact, like --dump-types and
// --dump-ifaces.
// Format: a header line, then tab-separated rows.
//   [df-tk-terms] nodes=N with_term=M bad_term=B aux_nonzero=A face_fail=F terms=K rows=R mint=...
//   <node> <opcode> <tk> <term> <tag> <a> <b> <c> <aux>
// A negative term, or a term index outside the term table, prints tag, a, b, and
// c as -1. aux_nonzero counts nodes with a non-zero auxiliary code. face_fail
// counts type-face construction failures. rows is the current type-table size;
// a warm table can be smaller than a cold table.
fn df_tk_term_dump() -> string:
    dump_buf_reset()
    total := g_df_node_count
    with_term: mut = 0
    bad_term: mut = 0
    auxn: mut = 0
    n0: mut = 0
    loop:
        if n0 >= total:
            break
        t0 := decodeField(g_df_nodes, n0 * ESZ_DFNODE + OFF_DF_TK, signedLittleEndianField(8))
        if t0 >= 0:
            with_term = with_term + 1
        if t0 >= tt_count():
            bad_term = bad_term + 1
        if decodeField(g_df_nodes, n0 * ESZ_DFNODE + OFF_DF_AUX, signedLittleEndianField(8)) != 0:
            auxn = auxn + 1
        n0 = n0 + 1
    dump_buf_append("[df-tk-terms] nodes=")
    dump_buf_append(intStr(total))
    dump_buf_append(" with_term=")
    dump_buf_append(intStr(with_term))
    dump_buf_append(" bad_term=")
    dump_buf_append(intStr(bad_term))
    dump_buf_append(" aux_nonzero=")
    dump_buf_append(intStr(auxn))
    dump_buf_append(" face_fail=")
    dump_buf_append(intStr(g_tk_face_fail))
    dump_buf_append(" terms=")
    dump_buf_append(intStr(tt_count()))
    dump_buf_append(" rows=")
    dump_buf_append(intStr(g_type_count))
    dump_buf_append(" mint=")
    dump_buf_append(intStr(IR_CONST))
    dump_buf_append(",")
    dump_buf_append(intStr(IR_BINARY))
    dump_buf_append(",")
    dump_buf_append(intStr(IR_ALLOC))
    dump_buf_append(",")
    dump_buf_append(intStr(IR_CALL))
    dump_buf_append(",")
    dump_buf_append(intStr(IR_LOAD))
    dump_buf_append(",")
    dump_buf_append(intStr(IR_I2F))
    dump_buf_append(",")
    dump_buf_append(intStr(IR_F2I))
    dump_buf_append("\n")
    n: mut = 0
    loop:
        if n >= total:
            break
        op := decodeField(g_df_nodes, n * ESZ_DFNODE + OFF_DF_OPCODE, signedLittleEndianField(8))
        t := decodeField(g_df_nodes, n * ESZ_DFNODE + OFF_DF_TK, signedLittleEndianField(8))
        ax := decodeField(g_df_nodes, n * ESZ_DFNODE + OFF_DF_AUX, signedLittleEndianField(8))
        tk := sh_dfn_code_of_slots(t, ax)
        dump_buf_append(intStr(n))
        dump_buf_append("\t")
        dump_buf_append(intStr(op))
        dump_buf_append("\t")
        dump_buf_append(intStr(tk))
        dump_buf_append("\t")
        dump_buf_append(intStr(t))
        dump_buf_append("\t")
        if t >= 0 && t < tt_count():
            dump_buf_append(intStr(tt_tag(t)))
            dump_buf_append("\t")
            dump_buf_append(intStr(tt_a(t)))
            dump_buf_append("\t")
            dump_buf_append(intStr(tt_b(t)))
            dump_buf_append("\t")
            dump_buf_append(intStr(tt_c(t)))
        else:
            dump_buf_append("-1\t-1\t-1\t-1")
        dump_buf_append("\t")
        dump_buf_append(intStr(ax))
        dump_buf_append("\n")
        n = n + 1
    return dump_buf_finish()

// Text form of a specification expression for --dump-vcs. It is display-only and
// does not participate in checking; spec_check_all and spec_check_func in
// checker.cr decide validity.
// Supported forms are int and bool literals, identifiers, unary - and !, binary
// arithmetic/comparison/logical operators, ==>, explicit parentheses, the
// spec-only quantifiers (forall/exists), old(expr), and match result.
// Other node kinds print (?) and are rejected by V05 or V06 in the checker.
fn spec_expr_text(e: int) -> string:
    if e < 0:
        return "?"
    k := ast_kind(e)
    if k == EXPR_INT:
        return intStr(ast_int_val(e))
    if k == EXPR_BOOL:
        if ast_int_val(e) != 0:
            return "true"
        return "false"
    if k == EXPR_IDENT:
        return istr_get(ast_int_val(e))
    if k == EXPR_STRING:
        return "\"" + istr_get(ast_int_val(e)) + "\""
    if k == EXPR_NONE:
        return "none"
    if k == EXPR_FIELD:
        return spec_expr_text(ast_a(e)) + "." + istr_get(ast_int_val(e))
    if k == EXPR_CALL:
        out: mut = spec_expr_text(ast_a(e)) + "("
        arg: mut = ast_b(e)
        first: mut = 1
        loop:
            if arg < 0:
                break
            if first == 0:
                out = out + ", "
            out = out + spec_expr_text(ast_a(arg))
            first = 0
            arg = ast_b(arg)
        return out + ")"
    if k == EXPR_ENUM_CONSTRUCTOR:
        out2: mut = istr_get(ast_a(e)) + "("
        arg2: mut = ast_b(e)
        first2: mut = 1
        loop:
            if arg2 < 0:
                break
            if first2 == 0:
                out2 = out2 + ", "
            out2 = out2 + spec_expr_text(ast_a(arg2))
            first2 = 0
            arg2 = ast_b(arg2)
        if first2 != 0:
            return istr_get(ast_a(e))
        return out2 + ")"
    if k == EXPR_UNARY:
        op := ast_c(e)
        if op == UOP_NEG:
            return "(-" + spec_expr_text(ast_a(e)) + ")"
        if op == UOP_NOT:
            return "!" + spec_expr_text(ast_a(e))
        return "(?)"
    if k == EXPR_BINARY:
        return "(" + spec_expr_text(ast_a(e)) + " " + binop_name(ast_c(e)) + " " + spec_expr_text(ast_b(e)) + ")"
    if k == EXPR_QUANT:
        qn: mut = "forall"
        if ast_int_val(e) != 0:
            qn = "exists"
        return "(" + qn + " " + istr_get(ast_a(e)) + ":" + vc_type_text(ast_b(e)) + ". " + spec_expr_text(ast_c(e)) + ")"
    if k == EXPR_OLD:
        return "old(" + spec_expr_text(ast_a(e)) + ")"
    if k == EXPR_SPEC_MATCH:
        return "match result: | Ok(" + istr_get(ast_c(e)) + ") => " + spec_expr_text(ast_a(e)) + " | Err(" + istr_get(ast_int_val(e)) + ") => " + spec_expr_text(ast_b(e))
    return "(?)"

// VC shape used by the hidden --dump-vcs channel (V6 M3, I6/S18). The compiler
// stores rows in the flat g_spec_* side tables; this record mirrors the fields a
// consumer sees, in the same documentation-only style as Token/ASTNode above.
// id is the independent VC number (source order, one per annotation). It is not
// an AST or IR index. kind: 0 = #check (precondition), 1 = #ensure
// (postcondition), 2 = #invariant, 3 = #variant. status:
// SPEC_ST_YELLOW/GREEN/RED.
type VcRecord = <
    id: int
    fn_ni: int
    fi: int
    fnode: int
    kind: int
    status: int
    line: int
    col: int
    expr: int
>

// Schema tag for the --dump-vcs line protocol. Bumping it is a wire change for
// consumers; tests/kernel/vc_stub_check.py pins this value.
fn vc_schema() -> string:
    return "core-vc-v1"

// ─── SMT stage 0: theory classification for `corec vc-stats` ──────────────
// Read-only reporting over the existing spec VC AST. It does not change
// checking, status, CSR1 or codegen. Anything not faithfully expressible in the
// listed theories is reported as unsupported rather than guessed.
VC_THEORY_PROP : int = 1
VC_THEORY_EUF : int = 2
VC_THEORY_LIA : int = 3
VC_THEORY_LRA : int = 4
VC_THEORY_BV : int = 5
VC_THEORY_ARRAY : int = 6
VC_THEORY_QUANT : int = 7
VC_THEORY_UNSUP : int = 8

fn vc_theory_name(t: int) -> string:
    if t == VC_THEORY_PROP:
        return "Prop"
    if t == VC_THEORY_EUF:
        return "EUF"
    if t == VC_THEORY_LIA:
        return "LIA"
    if t == VC_THEORY_LRA:
        return "LRA"
    if t == VC_THEORY_BV:
        return "BV"
    if t == VC_THEORY_ARRAY:
        return "array"
    if t == VC_THEORY_QUANT:
        return "quantifier"
    return "unsupported"

fn vc_theory_reason(t: int) -> string:
    if t == VC_THEORY_PROP:
        return "propositional"
    if t == VC_THEORY_EUF:
        return "equality/uninterpreted"
    if t == VC_THEORY_LIA:
        return "linear-int"
    if t == VC_THEORY_LRA:
        return "linear-real"
    if t == VC_THEORY_BV:
        return "bitvector"
    if t == VC_THEORY_ARRAY:
        return "array"
    if t == VC_THEORY_QUANT:
        return "quantified"
    return "not-faithfully-expressible"

fn vc_theory_join(a: int, b: int) -> int:
    if a >= b:
        return a
    return b

fn vc_classify(e: int) -> int:
    if e < 0:
        return VC_THEORY_UNSUP
    k := ast_kind(e)
    if k == EXPR_BOOL:
        return VC_THEORY_PROP
    if k == EXPR_INT:
        return VC_THEORY_LIA
    if k == EXPR_DEX:
        return VC_THEORY_LRA
    if k == EXPR_IDENT:
        return VC_THEORY_EUF
    if k == EXPR_STRING || k == EXPR_CHAR || k == EXPR_NONE:
        return VC_THEORY_UNSUP
    if k == EXPR_FIELD:
        return VC_THEORY_UNSUP
    if k == EXPR_INDEX:
        return vc_theory_join(vc_theory_join(vc_classify(ast_a(e)), vc_classify(ast_b(e))), VC_THEORY_ARRAY)
    if k == EXPR_ARRAY:
        return VC_THEORY_ARRAY
    if k == EXPR_CALL:
        return VC_THEORY_UNSUP
    if k == EXPR_OLD || k == EXPR_SPEC_MATCH:
        return VC_THEORY_UNSUP
    if k == EXPR_QUANT:
        inner := vc_classify(ast_a(e))
        if inner == VC_THEORY_UNSUP:
            return VC_THEORY_UNSUP
        return VC_THEORY_QUANT
    if k == EXPR_UNARY:
        op := ast_c(e)
        if op == UOP_NOT:
            return vc_theory_join(vc_classify(ast_a(e)), VC_THEORY_PROP)
        if op == UOP_NEG:
            return vc_theory_join(vc_classify(ast_a(e)), VC_THEORY_LIA)
        return VC_THEORY_UNSUP
    if k == EXPR_BINARY:
        op := ast_c(e)
        a := vc_classify(ast_a(e))
        b := vc_classify(ast_b(e))
        if a == VC_THEORY_UNSUP || b == VC_THEORY_UNSUP:
            return VC_THEORY_UNSUP
        if op == OP_AND || op == OP_OR || op == OP_IMPLIES:
            return vc_theory_join(vc_theory_join(a, b), VC_THEORY_PROP)
        if op == OP_EQ || op == OP_NE:
            if a <= VC_THEORY_EUF && b <= VC_THEORY_EUF:
                if a == VC_THEORY_PROP && b == VC_THEORY_PROP:
                    return VC_THEORY_PROP
                return VC_THEORY_EUF
            return vc_theory_join(a, b)
        if op == OP_LT || op == OP_LE || op == OP_GT || op == OP_GE:
            return vc_theory_join(vc_theory_join(a, b), VC_THEORY_LIA)
        if op == OP_ADD || op == OP_SUB || op == OP_MUL || op == OP_DIV || op == OP_MOD:
            return vc_theory_join(vc_theory_join(a, b), VC_THEORY_LIA)
        if op == OP_SHL || op == OP_SHR:
            return vc_theory_join(vc_theory_join(a, b), VC_THEORY_BV)
        return VC_THEORY_UNSUP
    return VC_THEORY_UNSUP

fn vc_kind_name(k: int) -> string:
    if k == 1:
        return "ensure"
    if k == 2:
        return "invariant_init"
    if k == 3:
        return "invariant_preserve"
    if k == 4:
        return "invariant_exit"
    if k == 5:
        return "variant_well_founded"
    if k == 6:
        return "variant_decrease"
    return "check"

// Read-only SMT stage-0 stats. Exit code follows diagnostics: 1 if the normal
// frontend produced errors, 0 otherwise.
fn vc_stats_run() -> int:
    n_prop: mut = 0
    n_euf: mut = 0
    n_lia: mut = 0
    n_lra: mut = 0
    n_bv: mut = 0
    n_array: mut = 0
    n_quant: mut = 0
    n_unsup: mut = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        t := vc_classify(spec_expr(i))
        if t == VC_THEORY_PROP:
            n_prop = n_prop + 1
        else if t == VC_THEORY_EUF:
            n_euf = n_euf + 1
        else if t == VC_THEORY_LIA:
            n_lia = n_lia + 1
        else if t == VC_THEORY_LRA:
            n_lra = n_lra + 1
        else if t == VC_THEORY_BV:
            n_bv = n_bv + 1
        else if t == VC_THEORY_ARRAY:
            n_array = n_array + 1
        else if t == VC_THEORY_QUANT:
            n_quant = n_quant + 1
        else:
            n_unsup = n_unsup + 1
        print("[vc-stats] vc ")
        print(intStr(i))
        print(" fn=")
        print(istr_get(spec_fn(i)))
        print(" kind=")
        print(vc_kind_name(spec_kind(i)))
        print(" theory=")
        print(vc_theory_name(t))
        print(" reason=")
        println(vc_theory_reason(t))
        i = i + 1
    print("[vc-stats] total=")
    print(intStr(g_spec_count))
    print(" prop=")
    print(intStr(n_prop))
    print(" euf=")
    print(intStr(n_euf))
    print(" lia=")
    print(intStr(n_lia))
    print(" lra=")
    print(intStr(n_lra))
    print(" bv=")
    print(intStr(n_bv))
    print(" array=")
    print(intStr(n_array))
    print(" quantifier=")
    print(intStr(n_quant))
    print(" unsupported=")
    println(intStr(n_unsup))
    if g_diag_count > 0:
        return 1
    return 0

// ─── SMT stage 1: faithful SMT-LIB 2.7 export (`corec vc-smt`) ────────────
// Scope: Prop/EUF/LIA plus quantifiers. LRA/BV/array are reported as
// unsupported comments for now. No solver is invoked and nothing but OUT.smt2
// is written.
fn smt_sanitize(s: string) -> string:
    out: mut = ""
    i: mut = 0
    loop:
        if i >= strlen(s):
            break
        c := byteLoad(s, i)
        is_ok: mut = 0
        if c >= 48 && c <= 57:
            is_ok = 1
        else if c >= 65 && c <= 90:
            is_ok = 1
        else if c >= 97 && c <= 122:
            is_ok = 1
        else if c == 95:
            is_ok = 1
        if is_ok != 0:
            out = out + substr(s, i, 1)
        else:
            out = out + "_"
        i = i + 1
    if strlen(out) == 0:
        return "x"
    return out

fn smt_sort_of_type(tn: int) -> string:
    if tn < 0:
        return ""
    ti := ast_type_val(tn)
    if ti == TY_INT:
        return "Int"
    if ti == TY_BOOL:
        return "Bool"
    if ti == TY_DEX:
        return "Real"
    if ast_kind(tn) == EXPR_IDENT:
        nm := istr_get(ast_int_val(tn))
        if streq(nm, "int") != 0:
            return "Int"
        if streq(nm, "bool") != 0:
            return "Bool"
        if streq(nm, "dex") != 0:
            return "Real"
    return ""

fn smt_param_symbol(fn_ni: int, p_ni: int) -> string:
    return "v_" + smt_sanitize(istr_get(fn_ni)) + "_" + smt_sanitize(istr_get(p_ni))

fn smt_param_sort(fn_ni: int, p_ni: int) -> string:
    fi := find_func(fn_ni)
    if fi < 0:
        return ""
    pc := fi_param_count(fi)
    i: mut = 0
    loop:
        if i >= pc:
            break
        pn := fnval_param_node(fi, i)
        if pn >= 0 && ast_a(pn) == p_ni:
            st: mut = smt_sort_of_type(ast_data(pn))
            if strlen(st) == 0:
                ti := ast_type_val(pn)
                if ti == TY_INT:
                    st = "Int"
                else if ti == TY_BOOL:
                    st = "Bool"
                else if ti == TY_DEX:
                    st = "Real"
            return st
        i = i + 1
    return ""

fn smt_bound_find(name_ni: int) -> string:
    j: mut = g_smt_bound_count - 1
    loop:
        if j < 0:
            return ""
        if decodeField(g_smt_bound_name, j * 8, signedLittleEndianField(8)) == name_ni:
            return handleFromWord(decodeField(g_smt_bound_text, j * 8, signedLittleEndianField(8)))
        j = j - 1
    return ""

fn smt_bound_push(name_ni: int, text: string):
    if g_smt_bound_cap == 0:
        g_smt_bound_cap = 8
        g_smt_bound_name = alloc(64)
        g_smt_bound_text = alloc(64)
    if g_smt_bound_count >= g_smt_bound_cap:
        nc := g_smt_bound_cap * 2
        nn := alloc(nc * 8)
        byteCopy(g_smt_bound_name, 0, nn, 0, g_smt_bound_cap * 8)
        g_smt_bound_name = nn
        nt := alloc(nc * 8)
        byteCopy(g_smt_bound_text, 0, nt, 0, g_smt_bound_cap * 8)
        g_smt_bound_text = nt
        g_smt_bound_cap = nc
    encodeField(g_smt_bound_name, g_smt_bound_count * 8, name_ni, littleEndianField(8))
    encodeField(g_smt_bound_text, g_smt_bound_count * 8, handleWordOf(text), littleEndianField(8))
    g_smt_bound_count = g_smt_bound_count + 1

fn smt_is_int_lit(e: int) -> int:
    if e < 0:
        return 0
    if ast_kind(e) == EXPR_INT:
        return 1
    if ast_kind(e) == EXPR_UNARY && ast_c(e) == UOP_NEG && ast_kind(ast_a(e)) == EXPR_INT:
        return 1
    return 0

fn smt_expr(e: int, fn_ni: int) -> string:
    if e < 0:
        g_smt_ok = 0
        return ""
    k := ast_kind(e)
    if k == EXPR_BOOL:
        if ast_int_val(e) != 0:
            return "true"
        return "false"
    if k == EXPR_INT:
        v := ast_int_val(e)
        if v < 0:
            return "(- " + intStr(0 - v) + ")"
        return intStr(v)
    if k == EXPR_IDENT:
        ni := ast_int_val(e)
        bnd := smt_bound_find(ni)
        if strlen(bnd) > 0:
            return bnd
        ps := smt_param_sort(fn_ni, ni)
        if strlen(ps) == 0:
            g_smt_ok = 0
            return ""
        return smt_param_symbol(fn_ni, ni)
    if k == EXPR_UNARY:
        a := smt_expr(ast_a(e), fn_ni)
        if g_smt_ok == 0:
            return ""
        op := ast_c(e)
        if op == UOP_NOT:
            return "(not " + a + ")"
        if op == UOP_NEG:
            return "(- " + a + ")"
        g_smt_ok = 0
        return ""
    if k == EXPR_BINARY:
        op := ast_c(e)
        a := smt_expr(ast_a(e), fn_ni)
        if g_smt_ok == 0:
            return ""
        b := smt_expr(ast_b(e), fn_ni)
        if g_smt_ok == 0:
            return ""
        if op == OP_AND:
            return "(and " + a + " " + b + ")"
        if op == OP_OR:
            return "(or " + a + " " + b + ")"
        if op == OP_IMPLIES:
            return "(=> " + a + " " + b + ")"
        if op == OP_EQ:
            return "(= " + a + " " + b + ")"
        if op == OP_NE:
            return "(distinct " + a + " " + b + ")"
        if op == OP_LT:
            return "(< " + a + " " + b + ")"
        if op == OP_LE:
            return "(<= " + a + " " + b + ")"
        if op == OP_GT:
            return "(> " + a + " " + b + ")"
        if op == OP_GE:
            return "(>= " + a + " " + b + ")"
        if op == OP_ADD:
            return "(+ " + a + " " + b + ")"
        if op == OP_SUB:
            return "(- " + a + " " + b + ")"
        if op == OP_MUL:
            // LIA is linear: accept at most one non-literal factor.
            if smt_is_int_lit(ast_a(e)) == 0 && smt_is_int_lit(ast_b(e)) == 0:
                g_smt_ok = 0
                return ""
            return "(* " + a + " " + b + ")"
        g_smt_ok = 0
        return ""
    if k == EXPR_QUANT:
        st := smt_sort_of_type(ast_b(e))
        if strlen(st) == 0:
            g_smt_ok = 0
            return ""
        vn := ast_a(e)
        sym := "q_" + smt_sanitize(istr_get(ast_a(e)))
        smt_bound_push(vn, sym)
        body := smt_expr(ast_c(e), fn_ni)
        g_smt_bound_count = g_smt_bound_count - 1
        if g_smt_ok == 0:
            return ""
        if ast_int_val(e) == 0:
            return "(forall ((" + sym + " " + st + ")) " + body + ")"
        return "(exists ((" + sym + " " + st + ")) " + body + ")"
    g_smt_ok = 0
    return ""

fn smt_vc_supported_theory(t: int) -> int:
    if t == VC_THEORY_PROP || t == VC_THEORY_EUF || t == VC_THEORY_LIA || t == VC_THEORY_QUANT:
        return 1
    return 0

fn vc_smt_run(out_path: string) -> int:
    if strlen(out_path) == 0:
        println("error: vc-smt requires -o OUT.smt2")
        return 1
    total := g_spec_count
    text: mut = "; core-vc-smt v1 (SMT-LIB 2.7 subset)\n"
    text = text + "; Prop/EUF/LIA/quantifier exported; LRA/BV/array reported unsupported\n"
    text = text + "(set-logic ALL)\n"
    // Declarations: one per (function, parameter), only for functions that own a
    // VC. Unsupported parameter sorts are reported explicitly.
    seen := alloc(total * 8 + 8)
    nseen: mut = 0
    i: mut = 0
    loop:
        if i >= total:
            break
        fni := spec_fn(i)
        known: mut = 0
        j: mut = 0
        loop:
            if j >= nseen:
                break
            if decodeField(seen, j * 8, signedLittleEndianField(8)) == fni:
                known = 1
            j = j + 1
        if known == 0:
            encodeField(seen, nseen * 8, fni, littleEndianField(8))
            nseen = nseen + 1
            text = text + "; fn " + istr_get(fni) + "\n"
            fi := find_func(fni)
            if fi >= 0:
                pc := fi_param_count(fi)
                pi: mut = 0
                loop:
                    if pi >= pc:
                        break
                    pn := fnval_param_node(fi, pi)
                    if pn >= 0:
                        pni := ast_a(pn)
                        ps := smt_param_sort(fni, pni)
                        if strlen(ps) == 0:
                            text = text + "; unsupported parameter " + istr_get(pni) + " (no faithful SMT sort)\n"
                        else:
                            text = text + "(declare-const " + smt_param_symbol(fni, pni) + " " + ps + ")\n"
                    pi = pi + 1
        i = i + 1
    exported: mut = 0
    unsupported: mut = 0
    i = 0
    loop:
        if i >= total:
            break
        t := vc_classify(spec_expr(i))
        fni2 := spec_fn(i)
        kindn := vc_kind_name(spec_kind(i))
        if smt_vc_supported_theory(t) == 0:
            unsupported = unsupported + 1
            text = text + "; unsupported vc " + intStr(i) + " fn=" + istr_get(fni2)
            text = text + " kind=" + kindn + " theory=" + vc_theory_name(t)
            text = text + " reason=theory-not-exported\n"
        else:
            g_smt_ok = 1
            g_smt_bound_count = 0
            e := smt_expr(spec_expr(i), fni2)
            if g_smt_ok == 0 || strlen(e) == 0:
                unsupported = unsupported + 1
                text = text + "; unsupported vc " + intStr(i) + " fn=" + istr_get(fni2)
                text = text + " kind=" + kindn + " theory=" + vc_theory_name(t)
                text = text + " reason=not-exportable\n"
            else:
                exported = exported + 1
                text = text + "; vc " + intStr(i) + " fn=" + istr_get(fni2)
                text = text + " kind=" + kindn + " theory=" + vc_theory_name(t) + "\n"
                text = text + "(assert (! (not " + e + ") :named vc" + intStr(i) + "))\n"
                text = text + "(check-sat)\n"
        i = i + 1
    text = text + "; vcs=" + intStr(total) + " exported=" + intStr(exported)
    text = text + " unsupported=" + intStr(unsupported) + "\n"
    written := writeFile(out_path, text)
    if written < 0:
        print("error: could not write ")
        println(out_path)
        return 1
    if g_diag_count > 0:
        return 1
    return 0

fn smt_decls_for_fn(fn_ni: int) -> string:
    out: mut = ""
    fi := find_func(fn_ni)
    if fi < 0:
        return out
    pc := fi_param_count(fi)
    pi: mut = 0
    loop:
        if pi >= pc:
            break
        pn := fnval_param_node(fi, pi)
        if pn >= 0:
            pni := ast_a(pn)
            ps := smt_param_sort(fn_ni, pni)
            if strlen(ps) > 0:
                out = out + "(declare-const " + smt_param_symbol(fn_ni, pni) + " " + ps + ")\n"
        pi = pi + 1
    return out

// Default vc-smt mode: one self-contained vc-<i>.smt2 per exported VC plus a
// deterministic manifest.tsv. Unsupported VCs appear only in the manifest.
fn vc_smt_dir_run(out_dir: string) -> int:
    if strlen(out_dir) == 0:
        println("error: vc-smt requires -o OUTDIR (or --single FILE)")
        return 1
    mk := system("mkdir -p \"" + out_dir + "\"")
    if mk != 0:
        print("error: could not create ")
        println(out_dir)
        return 1
    // Drop only this command's previous outputs so a rerun cannot leave stale
    // vc-*.smt2 files from an older source.
    system("rm -f \"" + out_dir + "\"/vc-*.smt2 \"" + out_dir + "\"/manifest.tsv")
    manifest: mut = "vc\tfn\tkind\ttheory\tfile\tstatus\n"
    total := g_spec_count
    i: mut = 0
    loop:
        if i >= total:
            break
        t := vc_classify(spec_expr(i))
        fni := spec_fn(i)
        kindn := vc_kind_name(spec_kind(i))
        fname: mut = "-"
        status: mut = "unsupported"
        if smt_vc_supported_theory(t) != 0:
            g_smt_ok = 1
            g_smt_bound_count = 0
            e := smt_expr(spec_expr(i), fni)
            if g_smt_ok != 0 && strlen(e) > 0:
                fname = "vc-" + intStr(i) + ".smt2"
                status = "exported"
                ftxt: mut = "; core-vc-smt v1 (SMT-LIB 2.7 subset)\n"
                ftxt = ftxt + "; vc " + intStr(i) + " fn=" + istr_get(fni)
                ftxt = ftxt + " kind=" + kindn + " theory=" + vc_theory_name(t) + "\n"
                ftxt = ftxt + "(set-logic ALL)\n"
                ftxt = ftxt + smt_decls_for_fn(fni)
                ftxt = ftxt + "(assert (! (not " + e + ") :named vc" + intStr(i) + "))\n"
                ftxt = ftxt + "(check-sat)\n"
                written := writeFile(out_dir + "/" + fname, ftxt)
                if written < 0:
                    print("error: could not write ")
                    println(out_dir + "/" + fname)
                    return 1
        manifest = manifest + intStr(i) + "\t" + istr_get(fni) + "\t" + kindn
        manifest = manifest + "\t" + vc_theory_name(t) + "\t" + fname + "\t" + status + "\n"
        i = i + 1
    mw := writeFile(out_dir + "/manifest.tsv", manifest)
    if mw < 0:
        print("error: could not write ")
        println(out_dir + "/manifest.tsv")
        return 1
    if g_diag_count > 0:
        return 1
    return 0

// Parameter i of a function node. EXPR_PARAM nodes are allocated in order but
// other nodes (type expressions) can sit between them, so scan forward for the
// next EXPR_PARAM instead of adding 1. Same walk as checker.cr's
// fnval_param_node, kept local so the dump channel does not depend on it.
fn vc_param_node(fnode: int, i: int) -> int:
    if fnode < 0 || i < 0:
        return -1
    pn: mut = ast_b(fnode)
    k: mut = 0
    loop:
        if k >= i:
            break
        pn = pn + 1
        loop:
            if pn >= g_ast_count:
                return -1
            if ast_kind(pn) == EXPR_PARAM:
                break
            pn = pn + 1
        k = k + 1
    if pn < 0 || pn >= g_ast_count:
        return -1
    if ast_kind(pn) != EXPR_PARAM:
        return -1
    return pn

// Display form of a parameter type node. Named types keep their source name,
// base types go through the existing type_kind_name table. Composite types are
// outside the C1 spec subset's current context renderer and print "?" instead
// of inventing a spelling.
fn vc_type_text(tn: int) -> string:
    if tn < 0:
        return "?"
    k := ast_kind(tn)
    if k == 0:
        return type_kind_name(ast_type_val(tn))
    if k == EXPR_IDENT:
        return istr_get(ast_int_val(tn))
    if k == EXPR_FN_TYPE:
        return "fn"
    return "?"

// Context field: the function parameters visible to the annotation, in
// declaration order, as (name:type,...). This is the VC context a kernel
// translation needs; it is display-only and does not feed checking.
fn vc_ctx_text(fnode: int) -> string:
    if fnode < 0:
        return "()"
    pc := ast_c(fnode)
    out: mut = "("
    i: mut = 0
    loop:
        if i >= pc:
            break
        if i > 0:
            out = out + ","
        pn := vc_param_node(fnode, i)
        if pn < 0:
            out = out + "?"
        else:
            out = out + istr_get(ast_a(pn)) + ":" + vc_type_text(ast_data(pn))
        i = i + 1
    return out + ")"

// Context for a VC row: function parameters plus the for-loop binding when the
// obligation belongs to a for body. The loop binding is dyn in the checker's
// temporary scope today, so the text reports that honestly.
fn vc_ctx_text_idx(idx: int) -> string:
    fnode := spec_fnode(idx)
    base := vc_ctx_text(fnode)
    lv := spec_loop_var(idx)
    if lv < 0:
        return base
    inner: mut = ""
    bl := strlen(base)
    if bl >= 2:
        inner = substr(base, 1, bl - 2)
    if strlen(inner) == 0:
        return "(" + istr_get(lv) + ":dyn)"
    return "(" + inner + "," + istr_get(lv) + ":dyn)"

// Function-table row owning this declaration identity, or -1 when the function
// has no row (for example an annotation on a declaration that checking rejected
// before add_func). fnode is the declaration identity; fi is the IR function row.
fn vc_fi_of(fnode: int) -> int:
    if fnode < 0:
        return -1
    i: mut = 0
    loop:
        if i >= g_func_count:
            return -1
        if fi_ast_node(i) == fnode:
            return i
        i = i + 1
    return -1

// Assumption list for #ensure: the earlier #check obligations of the same
// function, in source order. A red #check is rejected (statically false), so it
// cannot be assumed. #check rows have no assumptions.
fn vc_assumes_text(idx: int) -> string:
    fnode := spec_fnode(idx)
    out: mut = ""
    j: mut = 0
    loop:
        if j >= idx:
            break
        if spec_fnode(j) == fnode && spec_kind(j) == 0 && spec_callsite(j) == 0 && spec_status(j) != SPEC_ST_RED:
            if strlen(out) > 0:
                out = out + ","
            out = out + "vc-" + intStr(j)
        j = j + 1
    if strlen(out) == 0:
        return "-"
    return out

// Dependency field. The current C1 spec subset bans calls, so a legal VC has no
// call dependency. The field still reports one if a call survives, instead of
// silently printing "-".
fn vc_deps_text(e: int) -> string:
    if spec_has_call(e) == 0:
        return "-"
    return "call"

// VC list dump for the hidden --dump-vcs channel.
// It writes to stdout, creates no artifact, and does not change the return code.
// Red VCs (V01, V04, V05, V06) go through diagnostics with a location and rc 1;
// green and yellow VCs go through this dump. Red VCs are also listed as
// status=red, so omission is distinguishable from a red result. The dump runs
// before main.cr's fail-closed gate, so red cases still appear.
// It reads only the g_spec_* side tables used by checking, which keeps dump and
// check results consistent. Order is source order and is independent of the .cir
// cache; cold and warm runs produce the same output.
//
// A row carries the fields I6 requires: independent id, proposition (expr),
// context (ctx), assumptions (assumes), dependencies (deps), source
// (source=file:line:col), graph identity (graph=fn#fnode/fi#fi; hdfg is explicit
// "pending" because this channel runs before IR/HDFG construction), state
// (status), evidence (proof) and the two-dimension-safe result label (result:
// discharged = discharged by constant folding, open = not proved, rejected =
// statically false). "discharged" is not kernel-verified; kernel verification is
// the later M3 step.
fn vcs_dump() -> string:
    dump_buf_reset()
    dump_buf_append("[vcs] count=")
    dump_buf_append(intStr(g_spec_count))
    dump_buf_append("\n")
    dump_buf_append("[vcs] schema=")
    dump_buf_append(vc_schema())
    dump_buf_append("\n")
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        st: mut = "yellow"
        s := spec_status(i)
        if s == SPEC_ST_GREEN:
            st = "green"
        else if s == SPEC_ST_RED:
            st = "red"
        kn: mut = "check"
        if spec_kind(i) == 1:
            kn = "ensure"
        else if spec_kind(i) == 2:
            kn = "invariant_init"
        else if spec_kind(i) == 3:
            kn = "invariant_preserve"
        else if spec_kind(i) == 4:
            kn = "invariant_exit"
        else if spec_kind(i) == 5:
            kn = "variant_well_founded"
        else if spec_kind(i) == 6:
            kn = "variant_decrease"
        dump_buf_append("[vcs] vc ")
        dump_buf_append(intStr(i))
        dump_buf_append(" fn=")
        dump_buf_append(istr_get(spec_fn(i)))
        dump_buf_append(" kind=")
        dump_buf_append(kn)
        dump_buf_append(" status=")
        dump_buf_append(st)
        dump_buf_append(" line=")
        dump_buf_append(intStr(spec_line(i)))
        dump_buf_append(" col=")
        dump_buf_append(intStr(spec_col(i)))
        dump_buf_append(" expr=")
        dump_buf_append(spec_expr_text(spec_expr(i)))
        fnode := spec_fnode(i)
        fi := vc_fi_of(fnode)
        dump_buf_append(" id=vc-")
        dump_buf_append(intStr(i))
        dump_buf_append(" ctx=")
        dump_buf_append(vc_ctx_text_idx(i))
        dump_buf_append(" assumes=")
        dump_buf_append(vc_assumes_text(i))
        dump_buf_append(" deps=")
        dump_buf_append(vc_deps_text(spec_expr(i)))
        dump_buf_append(" source=")
        dump_buf_append(vc_source_text(i))
        dump_buf_append(" graph=fn#")
        dump_buf_append(intStr(fnode))
        dump_buf_append("/fi#")
        dump_buf_append(intStr(fi))
        dump_buf_append(" site=")
        if spec_kind(i) >= 2:
            dump_buf_append("loop@")
            dump_buf_append(intStr(spec_site_line(i)))
            dump_buf_append(":")
            dump_buf_append(intStr(spec_site_col(i)))
        else:
            dump_buf_append("fn")
        dump_buf_append(" hdfg=pending")
        if s == SPEC_ST_GREEN:
            dump_buf_append(" proof=fold result=discharged")
        else if s == SPEC_ST_RED:
            dump_buf_append(" proof=none result=rejected")
        else:
            dump_buf_append(" proof=none result=open")
        dump_buf_append(" ")
        dump_buf_append(vc_tr_dump_fields(i))
        dump_buf_append("\n")
        i = i + 1
    return dump_buf_finish()

// ─── V6 M3：core-vc-v1 → McTT 翻译层与 .csr 侧车（I6 / S18）──────────────
// McTT 项协议（src/kernel/term_io.cr）只有 Type@i / Nat / zero / succ /
// natrec / Pi / lambda / app / var / 显式替换：没有 bool 类型、没有等式类型
// （identity type）、没有 Prop、没有归纳类型族。因此 v1 只编码「可在 Nat 上
// 判定的闭命题」：
//   1) 根为布尔字面量的命题 → 0=0（true）或 0=1（false）的 convert 判定；
//   2) 根为 `==` 且两侧都是闭合 Nat 算术项（非负字面量、+、*）→ convert 判定。
// 证书 = kernel convert 判定（`cert=convert`），不是 McTT 证明项；其余命题
// 一律 `Untranslatable` 并给出 reason。编译器不调用内核、不写“已验证”。
// 不可译边界（reason 词表，稳定）：open-context（依赖形参/result）、
// bool-sort（&&/||/!/bool 相等）、comparison（!=/</>/<=/>=，内核无顺序关系）、
// negative-int、int-unary、int-sub（Z 减法可为负，Nat 无对应）、int-div、
// int-mod、literal-too-large（证书体积上限 1024）、not-a-proposition（根是
// int 项）、unsupported-node、unexpected-yellow（闭命题却未折叠，失败关闭）。

// 翻译失败原因侧信道；空串表示成功（与 SPEC_ST_* 同为显式侧信道，不用哨兵）。
g_vc_tr_reason : string, mut

// Closed McTT combinators. PLUS = λa.λb. a+b；MULT = λa.λb. a*b。
// 两者都是 natrec 的值入参形式，由 build/kernel 实测接受（tests/kernel）。
fn vc_plus_term() -> string:
    return "(fn (nat) (fn (nat) (natrec (nat) (var 1) (succ (var 0)) (var 0))))"

fn vc_mult_term() -> string:
    return "(fn (nat) (fn (nat) (natrec (nat) (zero) (app (app " + vc_plus_term() + " (var 2)) (var 0)) (var 1))))"

// Non-negative decimal numeral as a unary Nat term.
fn vc_succ_term(v: int) -> string:
    out: mut = "(zero)"
    i: mut = 0
    loop:
        if i >= v:
            break
        out = "(succ " + out + ")"
        i = i + 1
    return out

fn vc_tr_fail(reason: string) -> string:
    g_vc_tr_reason = reason
    return ""

// Core spec expression → McTT Nat term. Returns "" and sets g_vc_tr_reason when
// the expression leaves the encodable Nat fragment. `+`/`*` are total on Nat;
// `-`/`/`/`%` are not transliterated because Core int is Z, not Nat.
// Closed bool propositions are Nat 0/1 terms; comparisons/logical operators are
// the same total combinators used by the CSR1 translator (shared text forms).
fn vc_bool_term(e: int) -> string:
    if e < 0:
        return vc_tr_fail("unsupported-node")
    k := ast_kind(e)
    if k == EXPR_BOOL:
        if ast_int_val(e) != 0:
            return "(succ (zero))"
        return "(zero)"
    if k == EXPR_UNARY:
        if ast_c(e) == UOP_NOT:
            a := vc_bool_term(ast_a(e))
            if strlen(a) == 0:
                return ""
            return "(app " + csr1_mctt_iszero() + " " + a + ")"
        return vc_tr_fail("not-a-proposition")
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_AND || op == OP_OR:
            a := vc_bool_term(ast_a(e))
            if strlen(a) == 0:
                return ""
            b := vc_bool_term(ast_b(e))
            if strlen(b) == 0:
                return ""
            if op == OP_AND:
                return csr1_app2(csr1_mctt_and(), a, b)
            return csr1_app2(csr1_mctt_or(), a, b)
        if op == OP_EQ || op == OP_NE || op == OP_LT || op == OP_LE || op == OP_GT || op == OP_GE:
            a := vc_nat_term(ast_a(e))
            if strlen(a) == 0:
                return ""
            b := vc_nat_term(ast_b(e))
            if strlen(b) == 0:
                return ""
            if op == OP_EQ:
                return csr1_app2(csr1_mctt_eq(), a, b)
            if op == OP_NE:
                return csr1_app2(csr1_mctt_ne(), a, b)
            if op == OP_LT:
                return csr1_app2(csr1_mctt_lt(), a, b)
            if op == OP_LE:
                return csr1_app2(csr1_mctt_le(), a, b)
            if op == OP_GT:
                return csr1_app2(csr1_mctt_gt(), a, b)
            return csr1_app2(csr1_mctt_ge(), a, b)
    return vc_tr_fail("not-a-proposition")

fn vc_nat_term(e: int) -> string:
    if e < 0:
        return vc_tr_fail("unsupported-node")
    if csr1_is_bool_expr(e) != 0:
        return vc_bool_term(e)
    k := ast_kind(e)
    if k == EXPR_INT:
        v := ast_int_val(e)
        if v < 0:
            return vc_tr_fail("negative-int")
        if v > 1024:
            return vc_tr_fail("literal-too-large")
        return vc_succ_term(v)
    if k == EXPR_BOOL:
        return vc_tr_fail("bool-sort")
    if k == EXPR_IDENT:
        return vc_tr_fail("open-context")
    if k == EXPR_UNARY:
        return vc_tr_fail("int-unary")
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_ADD:
            l := vc_nat_term(ast_a(e))
            if strlen(l) == 0:
                return ""
            r := vc_nat_term(ast_b(e))
            if strlen(r) == 0:
                return ""
            return "(app (app " + vc_plus_term() + " " + l + ") " + r + ")"
        if op == OP_MUL:
            l := vc_nat_term(ast_a(e))
            if strlen(l) == 0:
                return ""
            r := vc_nat_term(ast_b(e))
            if strlen(r) == 0:
                return ""
            return "(app (app " + vc_mult_term() + " " + l + ") " + r + ")"
        if op == OP_SUB:
            return vc_tr_fail("int-sub")
        if op == OP_DIV:
            return vc_tr_fail("int-div")
        if op == OP_MOD:
            return vc_tr_fail("int-mod")
        return vc_tr_fail("comparison")
    return vc_tr_fail("unsupported-node")

// Encode a closed proposition as a kernel convert query, ignoring VC status.
// Returns "" and sets g_vc_tr_reason when the root is outside the v1 subset.
fn vc_closed_query(e: int) -> string:
    if e < 0:
        return vc_tr_fail("unsupported-node")
    if csr1_is_bool_expr(e) != 0:
        bt := vc_bool_term(e)
        if strlen(bt) == 0:
            return ""
        return "convert (ctx) " + bt + " (succ (zero)) (nat)"
    if ast_kind(e) == EXPR_BINARY:
        if ast_c(e) == OP_SUB:
            return vc_tr_fail("int-sub")
        if ast_c(e) == OP_DIV:
            return vc_tr_fail("int-div")
        if ast_c(e) == OP_MOD:
            return vc_tr_fail("int-mod")
        return vc_tr_fail("not-a-proposition")
    return vc_tr_fail("not-a-proposition")

// Certificate query for one VC. A yellow row is not encodable: a closed spec
// expression always folds to green/red, so yellow + closed encoding is an
// internal inconsistency and fails closed as unexpected-yellow.
fn vc_mctt_query(idx: int) -> string:
    g_vc_tr_reason = ""
    if idx < 0 || idx >= g_spec_count:
        g_vc_tr_reason = "unsupported-node"
        return ""
    q := vc_closed_query(spec_expr(idx))
    if strlen(q) == 0:
        if strlen(g_vc_tr_reason) == 0:
            g_vc_tr_reason = "unsupported-node"
        return ""
    st := spec_status(idx)
    if st != SPEC_ST_GREEN && st != SPEC_ST_RED:
        g_vc_tr_reason = "unexpected-yellow"
        return ""
    return q

// The kernel verdict a green/red certificate must produce.
fn vc_expected(idx: int) -> string:
    if spec_status(idx) == SPEC_ST_RED:
        return "no"
    return "yes"

// Translation fields appended to a `[vcs]` row (check-phase channel).
fn vc_tr_dump_fields(idx: int) -> string:
    q := vc_mctt_query(idx)
    if strlen(q) == 0:
        reason: mut = g_vc_tr_reason
        if strlen(reason) == 0:
            reason = "unsupported-node"
        return "trans=untranslatable reason=" + reason
    return "trans=encoded cert=convert expected=" + vc_expected(idx)

// Resolve the owning SourceManager file from the row's global line.
// g_source_name is only the entry file; an annotation in an imported module
// must not be attributed to the entry file. Shared by --dump-vcs and .csr.
fn vc_source_text(idx: int) -> string:
    src_path: mut = ""
    src_file := sm_for_line(spec_line(idx))
    if src_file >= 0:
        src_path = sm_file_path(src_file)
    if strlen(src_path) == 0:
        src_path = g_source_name
    return src_path + ":" + intStr(spec_line(idx)) + ":" + intStr(spec_col(idx))

// HDFG identity for one VC. The check-phase channel has no graph yet and says
// pending; the build path records the owning function's HDFG node interval.
fn vc_hdfg_identity(idx: int) -> string:
    if strlen(g_vc_df_start) == 0:
        return "pending"
    start := decodeField(g_vc_df_start, idx * 8, signedLittleEndianField(8))
    if start < 0:
        return "none"
    cnt := decodeField(g_vc_df_count, idx * 8, signedLittleEndianField(8))
    return "nodes#" + intStr(start) + "+" + intStr(cnt)

// Record the HDFG node interval of source function row `fi` for the VCs that
// belong to it. Called after df_end_func, so start/count are final; the .cir
// cache restores the same node sequence, so cold and warm builds agree.
fn vc_record_hdfg(fi: int, irf: int):
    if strlen(g_vc_df_start) == 0:
        return
    if fi < 0 || irf < 0:
        return
    start := decodeField(g_df_func_node_start, irf * 8, signedLittleEndianField(8))
    cnt := decodeField(g_df_func_node_count, irf * 8, signedLittleEndianField(8))
    j: mut = 0
    loop:
        if j >= g_spec_count:
            break
        if vc_fi_of(spec_fnode(j)) == fi:
            encodeField(g_vc_df_start, j * 8, start, littleEndianField(8))
            encodeField(g_vc_df_count, j * 8, cnt, littleEndianField(8))
        j = j + 1

// ─── CSR1 binary `.csr` writer（docs/verifier/csr-format.md，CSR1/1.0）──────
// 该实现替换此前的 core-vcsr-v1 文本 sidecar。容器为 80B header + 32B section
// directory + 8 字节对齐的 section；body_digest 覆盖 [directory_offset,file_size)。
// 必需 section：CERT/CTXT/DEPS/META/OBLG/PROV/STRS/SYMB/TERM/TRST/TYPE；DIAG 可选，
// 本实现不写 DIAG（未知非必需 section 可跳过）。
//
// 证明路径：仅闭 Nat 命题（true/false 按 0=0 / 0=1 的真值编码；闭合 `==` 两侧
// 为 Nat 项）。命题以 Leibniz 等式 EqNat 编码，证明项 = (app refl e1)；CERT 保存
// McTT 证明项线格式，写文件前调用 build/kernel 真实检查（内核不可用时 result 保持
// unproven 且不写 CERT）。其余命题标 unsupported，不冒充可证。
//
// 身份公式与 tests/kernel/csr_check.py 的实现保持一致；行号/路径不进入 VC 身份。

// ── 小整数工具 / SHA-256（stdlib/crypto.cr 不在 corec 清单，故自带实现）──────
fn csr1_two_pow(bits: int) -> int:
    r: mut = 1
    i: mut = 0
    loop:
        if i >= bits:
            break
        r = r * 2
        i = i + 1
    return r

fn csr1_word_norm(value: int, bits: int) -> int:
    if bits <= 0:
        return 0
    m := csr1_two_pow(bits)
    r: mut = value % m
    if r < 0:
        r = r + m
    return r

fn csr1_word_mask(bits: int) -> int:
    if bits <= 0:
        return 0
    return csr1_two_pow(bits) - 1

fn csr1_word_and(a: int, b: int, bits: int) -> int:
    x: mut = csr1_word_norm(a, bits)
    y: mut = csr1_word_norm(b, bits)
    r: mut = 0
    p: mut = 1
    i: mut = 0
    loop:
        if i >= bits:
            break
        if x % 2 == 1 && y % 2 == 1:
            r = r + p
        x = x / 2
        y = y / 2
        p = p * 2
        i = i + 1
    return r

fn csr1_word_or(a: int, b: int, bits: int) -> int:
    x: mut = csr1_word_norm(a, bits)
    y: mut = csr1_word_norm(b, bits)
    r: mut = 0
    p: mut = 1
    i: mut = 0
    loop:
        if i >= bits:
            break
        if x % 2 == 1 || y % 2 == 1:
            r = r + p
        x = x / 2
        y = y / 2
        p = p * 2
        i = i + 1
    return r

fn csr1_word_xor(a: int, b: int, bits: int) -> int:
    x: mut = csr1_word_norm(a, bits)
    y: mut = csr1_word_norm(b, bits)
    r: mut = 0
    p: mut = 1
    i: mut = 0
    loop:
        if i >= bits:
            break
        if x % 2 != y % 2:
            r = r + p
        x = x / 2
        y = y / 2
        p = p * 2
        i = i + 1
    return r

fn csr1_word_shl(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    r: mut = csr1_word_norm(a, bits)
    i: mut = 0
    loop:
        if i >= k:
            break
        r = csr1_word_norm(r * 2, bits)
        i = i + 1
    return r

fn csr1_word_shr(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    r: mut = csr1_word_norm(a, bits)
    i: mut = 0
    loop:
        if i >= k:
            break
        r = r / 2
        i = i + 1
    return r

fn csr1_word_rotr(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    if k == 0:
        return csr1_word_norm(a, bits)
    return csr1_word_or(csr1_word_shr(a, k, bits), csr1_word_shl(a, bits - k, bits), bits)

fn csr1_word_add(a: int, b: int, bits: int) -> int:
    return csr1_word_norm(csr1_word_norm(a, bits) + csr1_word_norm(b, bits), bits)

fn csr1_word_not(a: int, bits: int) -> int:
    return csr1_word_mask(bits) - csr1_word_norm(a, bits)

// Byte helpers on plain strings.
fn csr1_bu32be(buf: string, off: int, v: int):
    byteStore(buf, off, (v / 16777216) % 256)
    byteStore(buf, off + 1, (v / 65536) % 256)
    byteStore(buf, off + 2, (v / 256) % 256)
    byteStore(buf, off + 3, v % 256)

fn csr1_bu64be(buf: string, off: int, v: int):
    hi := v / 4294967296
    lo := v % 4294967296
    csr1_bu32be(buf, off, hi)
    csr1_bu32be(buf, off + 4, lo)

fn csr1_bl32be(buf: string, off: int) -> int:
    b0 := byteLoad(buf, off)
    b1 := byteLoad(buf, off + 1)
    b2 := byteLoad(buf, off + 2)
    b3 := byteLoad(buf, off + 3)
    return b0 * 16777216 + b1 * 65536 + b2 * 256 + b3

// SHA-256; returns a 32-byte digest plus a NUL terminator (strlen is 32).
fn csr1_sha_compress(state: [int; 8], block: string, off: int):
    k : [int; 64], mut = [1116352408, 1899447441, 3049323471, 3921009573, 961987163, 1508970993, 2453635748, 2870763221, 3624381080, 310598401, 607225278, 1426881987, 1925078388, 2162078206, 2614888103, 3248222580, 3835390401, 4022224774, 264347078, 604807628, 770255983, 1249150122, 1555081692, 1996064986, 2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711, 113926993, 338241895, 666307205, 773529912, 1294757372, 1396182291, 1695183700, 1986661051, 2177026350, 2456956037, 2730485921, 2820302411, 3259730800, 3345764771, 3516065817, 3600352804, 4094571909, 275423344, 430227734, 506948616, 659060556, 883997877, 958139571, 1322822218, 1537002063, 1747873779, 1955562222, 2024104815, 2227730452, 2361852424, 2428436474, 2756734187, 3204031479, 3329325298]
    w : [int; 64] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    i: mut = 0
    loop:
        if i >= 16:
            break
        w[i] = csr1_bl32be(block, off + i * 4)
        i = i + 1
    loop:
        if i >= 64:
            break
        s0 := csr1_word_xor(csr1_word_xor(csr1_word_rotr(w[i - 15], 7, 32), csr1_word_rotr(w[i - 15], 18, 32), 32), csr1_word_shr(w[i - 15], 3, 32), 32)
        s1 := csr1_word_xor(csr1_word_xor(csr1_word_rotr(w[i - 2], 17, 32), csr1_word_rotr(w[i - 2], 19, 32), 32), csr1_word_shr(w[i - 2], 10, 32), 32)
        w[i] = csr1_word_add(csr1_word_add(w[i - 16], s0, 32), csr1_word_add(w[i - 7], s1, 32), 32)
        i = i + 1
    a: mut = state[0]
    b: mut = state[1]
    c: mut = state[2]
    d: mut = state[3]
    e: mut = state[4]
    f: mut = state[5]
    g: mut = state[6]
    h: mut = state[7]
    i = 0
    loop:
        if i >= 64:
            break
        s1 := csr1_word_xor(csr1_word_xor(csr1_word_rotr(e, 6, 32), csr1_word_rotr(e, 11, 32), 32), csr1_word_rotr(e, 25, 32), 32)
        ch := csr1_word_xor(csr1_word_and(e, f, 32), csr1_word_and(csr1_word_not(e, 32), g, 32), 32)
        t1 := csr1_word_add(csr1_word_add(csr1_word_add(h, s1, 32), ch, 32), csr1_word_add(k[i], w[i], 32), 32)
        s0 := csr1_word_xor(csr1_word_xor(csr1_word_rotr(a, 2, 32), csr1_word_rotr(a, 13, 32), 32), csr1_word_rotr(a, 22, 32), 32)
        maj := csr1_word_xor(csr1_word_xor(csr1_word_and(a, b, 32), csr1_word_and(a, c, 32), 32), csr1_word_and(b, c, 32), 32)
        t2 := csr1_word_add(s0, maj, 32)
        h = g
        g = f
        f = e
        e = csr1_word_add(d, t1, 32)
        d = c
        c = b
        b = a
        a = csr1_word_add(t1, t2, 32)
        i = i + 1
    state[0] = csr1_word_add(state[0], a, 32)
    state[1] = csr1_word_add(state[1], b, 32)
    state[2] = csr1_word_add(state[2], c, 32)
    state[3] = csr1_word_add(state[3], d, 32)
    state[4] = csr1_word_add(state[4], e, 32)
    state[5] = csr1_word_add(state[5], f, 32)
    state[6] = csr1_word_add(state[6], g, 32)
    state[7] = csr1_word_add(state[7], h, 32)

fn csr1_sha256(data: string) -> string:
    state : [int; 8] = [1779033703, 3144134277, 1013904242, 2773480762, 1359893119, 2600822924, 528734635, 1541459225]
    slen := strlen(data)
    full := slen / 64
    i: mut = 0
    loop:
        if i >= full:
            break
        csr1_sha_compress(state, data, i * 64)
        i = i + 1
    rem := slen - full * 64
    tail_len: mut = 64
    if rem + 9 > 64:
        tail_len = 128
    tail := alloc(tail_len + 1)
    j: mut = 0
    loop:
        if j >= tail_len:
            break
        byteStore(tail, j, 0)
        j = j + 1
    byteCopy(substr(data, full * 64, rem), 0, tail, 0, rem)
    byteStore(tail, rem, 128)
    csr1_bu64be(tail, tail_len - 8, slen * 8)
    csr1_sha_compress(state, tail, 0)
    if tail_len == 128:
        csr1_sha_compress(state, tail, 64)
    out := alloc(33)
    k: mut = 0
    loop:
        if k >= 8:
            break
        csr1_bu32be(out, k * 4, state[k])
        k = k + 1
    byteStore(out, 32, 0)
    return out

// ── 缓冲区（固定容量；VC 规模远小于容量）──────────────────────────────
CSR1_BUF_CAP : int = 262144

g_csr1_buf : string, mut
g_csr1_len : int, mut
g_csr1_term : string, mut
g_csr1_term_len : int, mut
g_csr1_term_n : int, mut
g_csr1_mc : string, mut
g_csr1_mc_len : int, mut
g_csr1_ready : int, mut = 0

fn csr1_init():
    if g_csr1_ready != 0:
        return
    g_csr1_buf = alloc(CSR1_BUF_CAP)
    g_csr1_len = 0
    g_csr1_term = alloc(CSR1_BUF_CAP)
    g_csr1_term_len = 0
    g_csr1_term_n = 0
    g_csr1_mc = alloc(CSR1_BUF_CAP)
    g_csr1_mc_len = 0
    g_csr1_ready = 1

fn csr1_put8(v: int) -> int:
    at := g_csr1_len
    byteStore(g_csr1_buf, at, v % 256)
    g_csr1_len = at + 1
    return at

fn csr1_put16(v: int) -> int:
    at := g_csr1_len
    byteStore(g_csr1_buf, at, v % 256)
    byteStore(g_csr1_buf, at + 1, (v / 256) % 256)
    g_csr1_len = at + 2
    return at

fn csr1_put32(v: int) -> int:
    at := g_csr1_len
    byteStore(g_csr1_buf, at, v % 256)
    byteStore(g_csr1_buf, at + 1, (v / 256) % 256)
    byteStore(g_csr1_buf, at + 2, (v / 65536) % 256)
    byteStore(g_csr1_buf, at + 3, (v / 16777216) % 256)
    g_csr1_len = at + 4
    return at

fn csr1_put64(v: int) -> int:
    at := g_csr1_len
    csr1_put32(v % 4294967296)
    csr1_put32(v / 4294967296)
    return at

fn csr1_put_bytes(s: string) -> int:
    at := g_csr1_len
    sl := strlen(s)
    i: mut = 0
    loop:
        if i >= sl:
            break
        byteStore(g_csr1_buf, at + i, byteLoad(s, i))
        i = i + 1
    g_csr1_len = at + sl
    return at

fn csr1_put_zeros(n: int) -> int:
    at := g_csr1_len
    i: mut = 0
    loop:
        if i >= n:
            break
        byteStore(g_csr1_buf, at + i, 0)
        i = i + 1
    g_csr1_len = at + n
    return at

fn csr1_finish() -> string:
    n := g_csr1_len
    out := alloc(n + 1)
    if n > 0:
        byteCopy(g_csr1_buf, 0, out, 0, n)
    byteStore(out, n, 0)
    g_csr1_len = 0
    return out

// TERM buffer writers.
fn csr1_tput8(v: int):
    byteStore(g_csr1_term, g_csr1_term_len, v % 256)
    g_csr1_term_len = g_csr1_term_len + 1

fn csr1_tput16(v: int):
    csr1_tput8(v % 256)
    csr1_tput8((v / 256) % 256)

fn csr1_tput32(v: int):
    csr1_tput8(v % 256)
    csr1_tput8((v / 256) % 256)
    csr1_tput8((v / 65536) % 256)
    csr1_tput8((v / 16777216) % 256)

fn csr1_tput64(v: int):
    csr1_tput32(v % 4294967296)
    csr1_tput32(v / 4294967296)

fn csr1_tput_bytes(s: string):
    sl := strlen(s)
    at := g_csr1_term_len
    i: mut = 0
    loop:
        if i >= sl:
            break
        byteStore(g_csr1_term, at + i, byteLoad(s, i))
        i = i + 1
    g_csr1_term_len = at + sl

fn csr1_mcput8(v: int):
    byteStore(g_csr1_mc, g_csr1_mc_len, v % 256)
    g_csr1_mc_len = g_csr1_mc_len + 1

fn csr1_mcput32(v: int):
    csr1_mcput8(v % 256)
    csr1_mcput8((v / 256) % 256)
    csr1_mcput8((v / 65536) % 256)
    csr1_mcput8((v / 16777216) % 256)


// ── 字符串表 ────────────────────────────────────────────────────────────
g_csr1_strs : string, mut
g_csr1_str_n : int, mut
g_csr1_t_kind : string, mut
g_csr1_t_p1 : string, mut
g_csr1_t_p2 : string, mut
g_csr1_t_n : int, mut
g_csr1_vc_term : string, mut
g_csr1_vc_ctxdig : string, mut
g_csr1_vc_graphdig : string, mut
g_csr1_vc_oblig : string, mut
g_csr1_vc_res : string, mut
g_csr1_vc_enc : string, mut
g_csr1_vc_cert : string, mut
g_csr1_vc_proof : string, mut
g_csr1_vc_ptext : string, mut
g_csr1_vc_ok : string, mut
g_csr1_vc_kern : string, mut
g_csr1_fn_node : string, mut
g_csr1_fn_n : int, mut
g_csr1_fn_sym : string, mut
g_csr1_fn_prov : string, mut
g_csr1_module_id : string, mut
g_csr1_vc_generator : string, mut
g_csr1_spec_encoder : string, mut
g_csr1_kernel_build : string, mut
g_csr1_kernel_ok : int, mut
g_csr1_dep_n : int, mut
g_csr1_tr_ok : int, mut
g_csr1_tr_reason : string, mut
g_csr1_sec_cert : string, mut
g_csr1_sec_ctxt : string, mut
g_csr1_sec_deps : string, mut
g_csr1_sec_meta : string, mut
g_csr1_sec_oblg : string, mut
g_csr1_sec_prov : string, mut
g_csr1_sec_strs : string, mut
g_csr1_sec_symb : string, mut
g_csr1_sec_term : string, mut
g_csr1_sec_trst : string, mut
g_csr1_sec_type : string, mut
g_csr1_sec_count_cert : int, mut
g_csr1_sec_count_ctxt : int, mut
g_csr1_sec_count_deps : int, mut
g_csr1_sec_count_meta : int, mut
g_csr1_sec_count_oblg : int, mut
g_csr1_sec_count_prov : int, mut
g_csr1_sec_count_strs : int, mut
g_csr1_sec_count_symb : int, mut
g_csr1_sec_count_term : int, mut
g_csr1_sec_count_trst : int, mut
g_csr1_sec_count_type : int, mut
g_csr1_sec_diag : string, mut
g_csr1_sec_count_diag : int, mut
g_csr1_has_diag : int, mut
g_csr1_arrays_ready : int, mut = 0

fn csr1_arrays_init():
    if g_csr1_arrays_ready != 0:
        return
    g_csr1_strs = alloc(32768)
    g_csr1_str_n = 0
    g_csr1_t_kind = alloc(8192)
    g_csr1_t_p1 = alloc(8192)
    g_csr1_t_p2 = alloc(8192)
    g_csr1_t_n = 0
    g_csr1_vc_term = alloc(32768)
    g_csr1_vc_ctxdig = alloc(32768)
    g_csr1_vc_graphdig = alloc(32768)
    g_csr1_vc_oblig = alloc(32768)
    g_csr1_vc_res = alloc(32768)
    g_csr1_vc_enc = alloc(32768)
    g_csr1_vc_cert = alloc(32768)
    g_csr1_vc_proof = alloc(32768)
    g_csr1_vc_ptext = alloc(32768)
    g_csr1_vc_ok = alloc(32768)
    g_csr1_vc_kern = alloc(32768)
    g_csr1_fn_node = alloc(8192)
    g_csr1_fn_sym = alloc(8192)
    g_csr1_fn_prov = alloc(8192)
    g_csr1_fn_n = 0
    g_csr1_vc_pdig = alloc(32768)
    g_csr1_vc_cdig = alloc(32768)
    g_csr1_vc_adig = alloc(32768)
    g_csr1_vc_depstart = alloc(32768)
    g_csr1_vc_depcount = alloc(32768)
    g_csr1_arrays_ready = 1
    g_csr1_module_id = ""
    g_csr1_vc_generator = ""
    g_csr1_spec_encoder = ""
    g_csr1_kernel_build = ""
    g_csr1_kernel_ok = 0
    g_csr1_dep_n = 0
    g_csr1_tr_ok = 1
    g_csr1_tr_reason = ""
    g_csr1_sec_count_trst = 0

fn csr1_str_cmp(a: string, b: string) -> int:
    la := strlen(a)
    lb := strlen(b)
    n: mut = la
    if lb < n:
        n = lb
    i: mut = 0
    loop:
        if i >= n:
            break
        ca := byteLoad(a, i)
        cb := byteLoad(b, i)
        if ca < cb:
            return -1
        if ca > cb:
            return 1
        i = i + 1
    if la < lb:
        return -1
    if la > lb:
        return 1
    return 0

fn csr1_str_add(s: string):
    if strlen(s) == 0:
        return
    i: mut = 0
    loop:
        if i >= g_csr1_str_n:
            break
        if csr1_str_cmp(handleFromWord(decodeField(g_csr1_strs, i * 8, signedLittleEndianField(8))), s) == 0:
            return
        i = i + 1
    if g_csr1_str_n >= 4000:
        return
    encodeField(g_csr1_strs, g_csr1_str_n * 8, handleWordOf(s), littleEndianField(8))
    g_csr1_str_n = g_csr1_str_n + 1

fn csr1_str_sort():
    i: mut = 1
    loop:
        if i >= g_csr1_str_n:
            break
        j: mut = i
        loop:
            if j <= 0:
                break
            a := handleFromWord(decodeField(g_csr1_strs, (j - 1) * 8, signedLittleEndianField(8)))
            b := handleFromWord(decodeField(g_csr1_strs, j * 8, signedLittleEndianField(8)))
            if csr1_str_cmp(a, b) <= 0:
                break
            encodeField(g_csr1_strs, (j - 1) * 8, handleWordOf(b), littleEndianField(8))
            encodeField(g_csr1_strs, j * 8, handleWordOf(a), littleEndianField(8))
            j = j - 1
        i = i + 1

fn csr1_str_index(s: string) -> int:
    i: mut = 0
    loop:
        if i >= g_csr1_str_n:
            break
        if csr1_str_cmp(handleFromWord(decodeField(g_csr1_strs, i * 8, signedLittleEndianField(8))), s) == 0:
            return i
        i = i + 1
    return 0

fn csr1_str_at(i: int) -> string:
    if i < 0 || i >= g_csr1_str_n:
        return ""
    return handleFromWord(decodeField(g_csr1_strs, i * 8, signedLittleEndianField(8)))

// ── 路径 / 模块名 ───────────────────────────────────────────────────────
fn csr1_basename(p: string) -> string:
    n := strlen(p)
    last: mut = -1
    i: mut = 0
    loop:
        if i >= n:
            break
        if byteLoad(p, i) == 47:
            last = i
        i = i + 1
    return substr(p, last + 1, n - last - 1)

fn csr1_strip_cr(p: string) -> string:
    n := strlen(p)
    if n >= 3 && byteLoad(p, n - 3) == 46 && byteLoad(p, n - 2) == 99 && byteLoad(p, n - 1) == 114:
        return substr(p, 0, n - 3)
    return p

fn csr1_rel_path(p: string) -> string:
    if strlen(p) == 0:
        return "<source>"
    if byteLoad(p, 0) == 47:
        return csr1_basename(p)
    if strlen(p) > 1 && byteLoad(p, 0) == 46 && byteLoad(p, 1) == 47:
        return substr(p, 2, strlen(p) - 2)
    return p

fn csr1_source_path(idx: int) -> string:
    src_file := sm_for_line(spec_line(idx))
    if src_file >= 0:
        return csr1_rel_path(sm_file_path(src_file))
    return csr1_rel_path(g_source_name)

fn csr1_source_text_of(idx: int) -> string:
    src_file := sm_for_line(spec_line(idx))
    if src_file >= 0:
        return sm_file_text(src_file)
    return sm_main_text()

// ── TYPE（本实现只用到 BOOL/INT/NAT/UNIT/OPAQUE 叶子）──────────────────
fn csr1_type_find(kind: int, p1: int, p2: int) -> int:
    i: mut = 0
    loop:
        if i >= g_csr1_t_n:
            break
        if decodeField(g_csr1_t_kind, i * 8, signedLittleEndianField(8)) == kind && decodeField(g_csr1_t_p1, i * 8, signedLittleEndianField(8)) == p1 && decodeField(g_csr1_t_p2, i * 8, signedLittleEndianField(8)) == p2:
            return i
        i = i + 1
    return -1

fn csr1_type_add(kind: int, p1: int, p2: int) -> int:
    ex := csr1_type_find(kind, p1, p2)
    if ex >= 0:
        return ex
    id := g_csr1_t_n
    encodeField(g_csr1_t_kind, id * 8, kind, littleEndianField(8))
    encodeField(g_csr1_t_p1, id * 8, p1, littleEndianField(8))
    encodeField(g_csr1_t_p2, id * 8, p2, littleEndianField(8))
    g_csr1_t_n = id + 1
    return id

g_csr1_t_bool_id : int, mut = -1
g_csr1_t_int_id : int, mut = -1
g_csr1_t_nat_id : int, mut = -1
g_csr1_t_unit_id : int, mut = -1

fn csr1_t_bool() -> int:
    if g_csr1_t_bool_id < 0:
        g_csr1_t_bool_id = csr1_type_add(0, 0, 0)
    return g_csr1_t_bool_id

fn csr1_t_int() -> int:
    if g_csr1_t_int_id < 0:
        g_csr1_t_int_id = csr1_type_add(1, 0, 0)
    return g_csr1_t_int_id

fn csr1_t_nat() -> int:
    if g_csr1_t_nat_id < 0:
        g_csr1_t_nat_id = csr1_type_add(2, 0, 0)
    return g_csr1_t_nat_id

fn csr1_t_unit() -> int:
    if g_csr1_t_unit_id < 0:
        g_csr1_t_unit_id = csr1_type_add(3, 0, 0)
    return g_csr1_t_unit_id

fn csr1_t_opaque(reason: string) -> int:
    return csr1_type_add(10, 4294967295, csr1_str_index(reason))

fn csr1_type_from_text(t: string) -> int:
    if streq(t, "int") != 0:
        return csr1_t_int()
    if streq(t, "bool") != 0:
        return csr1_t_bool()
    if streq(t, "unit") != 0:
        return csr1_t_unit()
    if streq(t, "nat") != 0:
        return csr1_t_nat()
    return csr1_t_opaque(t)

fn csr1_type_from_node(tn: int) -> int:
    if tn < 0:
        return csr1_t_opaque("?")
    k := ast_kind(tn)
    if k == 0:
        return csr1_type_from_text(type_kind_name(ast_type_val(tn)))
    if k == EXPR_IDENT:
        return csr1_type_from_text(istr_get(ast_int_val(tn)))
    if k == EXPR_FN_TYPE:
        return csr1_t_opaque("fn")
    return csr1_t_opaque(vc_type_text(tn))

fn csr1_type_canon(tid: int) -> string:
    k := decodeField(g_csr1_t_kind, tid * 8, signedLittleEndianField(8))
    if k == 0:
        return "bool"
    if k == 1:
        return "int"
    if k == 2:
        return "nat"
    if k == 3:
        return "unit"
    // OPAQUE
    reason := csr1_str_at(decodeField(g_csr1_t_p2, tid * 8, signedLittleEndianField(8)))
    return "opaque(" + intStr(decodeField(g_csr1_t_p1, tid * 8, signedLittleEndianField(8))) + ";" + reason + ")"

// ── 参数 / binder ──────────────────────────────────────────────────────
fn csr1_param_count(fnode: int) -> int:
    if fnode < 0:
        return 0
    return ast_c(fnode)

fn csr1_param_type(fnode: int, j: int) -> int:
    pn := vc_param_node(fnode, j)
    if pn < 0:
        return csr1_t_opaque("?")
    return csr1_type_from_node(ast_data(pn))

fn csr1_return_type(fnode: int) -> int:
    if fnode < 0:
        return csr1_t_opaque("?")
    return csr1_type_from_node(ast_data(fnode))

fn csr1_binder_count(idx: int) -> int:
    fnode := spec_fnode(idx)
    n: mut = csr1_param_count(fnode)
    if spec_kind(idx) == 1:
        n = n + 1
    return n

fn csr1_binder_type(idx: int, b: int) -> int:
    fnode := spec_fnode(idx)
    pc := csr1_param_count(fnode)
    if spec_kind(idx) == 1:
        if b == 0:
            return csr1_return_type(fnode)
        // params newest-first after result
        return csr1_param_type(fnode, pc - (b - 1) - 1)
    return csr1_param_type(fnode, pc - b - 1)

fn csr1_binder_name(idx: int, b: int) -> string:
    fnode := spec_fnode(idx)
    pc := csr1_param_count(fnode)
    j: mut = 0
    if spec_kind(idx) == 1:
        if b == 0:
            return "result"
        j = pc - (b - 1) - 1
    else:
        j = pc - b - 1
    pn := vc_param_node(fnode, j)
    if pn < 0:
        return ""
    return istr_get(ast_a(pn))

fn csr1_binder_of(idx: int, name: string) -> int:
    n := csr1_binder_count(idx)
    i: mut = 0
    loop:
        if i >= n:
            break
        if csr1_str_cmp(csr1_binder_name(idx, i), name) == 0:
            return i
        i = i + 1
    return -1

// ── TERM 编码 ───────────────────────────────────────────────────────────
fn csr1_term_begin(kind: int, tid: int, cc: int, plen: int) -> int:
    id := g_csr1_term_n
    g_csr1_term_n = id + 1
    rsize := 24 + 4 * cc + plen
    csr1_tput32(rsize)
    csr1_tput32(id)
    csr1_tput16(kind)
    csr1_tput16(0)
    csr1_tput32(tid)
    csr1_tput32(cc)
    csr1_tput32(plen)
    return id

fn csr1_term_leaf(kind: int, tid: int, payload: string) -> int:
    plen := strlen(payload)
    id := csr1_term_begin(kind, tid, 0, plen)
    csr1_tput_bytes(payload)
    return id

fn csr1_term_op1(kind: int, tid: int, c0: int, payload: string) -> int:
    plen := strlen(payload)
    id := csr1_term_begin(kind, tid, 1, plen)
    csr1_tput32(c0)
    csr1_tput_bytes(payload)
    return id

fn csr1_term_op2(kind: int, tid: int, c0: int, c1: int) -> int:
    id := csr1_term_begin(kind, tid, 2, 0)
    csr1_tput32(c0)
    csr1_tput32(c1)
    return id

fn csr1_term_op3(kind: int, tid: int, c0: int, c1: int, c2: int) -> int:
    id := csr1_term_begin(kind, tid, 3, 0)
    csr1_tput32(c0)
    csr1_tput32(c1)
    csr1_tput32(c2)
    return id

fn csr1_ntos_u32(v: int) -> string:
    b := alloc(5)
    byteStore(b, 0, v % 256)
    byteStore(b, 1, (v / 256) % 256)
    byteStore(b, 2, (v / 65536) % 256)
    byteStore(b, 3, (v / 16777216) % 256)
    byteStore(b, 4, 0)
    return b

fn csr1_u32s2(a: int, b: int) -> string:
    out := alloc(9)
    byteStore(out, 0, a % 256)
    byteStore(out, 1, (a / 256) % 256)
    byteStore(out, 2, (a / 65536) % 256)
    byteStore(out, 3, (a / 16777216) % 256)
    byteStore(out, 4, b % 256)
    byteStore(out, 5, (b / 256) % 256)
    byteStore(out, 6, (b / 65536) % 256)
    byteStore(out, 7, (b / 16777216) % 256)
    byteStore(out, 8, 0)
    return out

fn csr1_bigint_payload(v: int) -> string:
    sign: mut = 1
    mag: mut = v
    if v == 0:
        sign = 0
    else if v < 0:
        sign = 2
        mag = 0 - v
    n: mut = 0
    tmp := alloc(16)
    loop:
        if mag == 0:
            break
        byteStore(tmp, n, mag % 256)
        mag = mag / 256
        n = n + 1
    out := alloc(8 + n + 1)
    byteStore(out, 0, sign)
    byteStore(out, 1, 0)
    byteStore(out, 2, 0)
    byteStore(out, 3, 0)
    byteStore(out, 4, n % 256)
    byteStore(out, 5, (n / 256) % 256)
    byteStore(out, 6, 0)
    byteStore(out, 7, 0)
    i: mut = 0
    loop:
        if i >= n:
            break
        byteStore(out, 8 + i, byteLoad(tmp, i))
        i = i + 1
    byteStore(out, 8 + n, 0)
    return out

fn csr1_nat_payload(v: int) -> string:
    n: mut = 0
    tmp := alloc(16)
    m: mut = v
    loop:
        if m == 0:
            break
        byteStore(tmp, n, m % 256)
        m = m / 256
        n = n + 1
    out := alloc(4 + n + 1)
    byteStore(out, 0, n % 256)
    byteStore(out, 1, (n / 256) % 256)
    byteStore(out, 2, 0)
    byteStore(out, 3, 0)
    i: mut = 0
    loop:
        if i >= n:
            break
        byteStore(out, 4 + i, byteLoad(tmp, i))
        i = i + 1
    byteStore(out, 4 + n, 0)
    return out

fn csr1_hex(s: string) -> string:
    n := strlen(s)
    out := alloc(n * 2 + 1)
    i: mut = 0
    loop:
        if i >= n:
            break
        b := byteLoad(s, i)
        hi := b / 16
        lo := b % 16
        if hi < 10:
            byteStore(out, i * 2, 48 + hi)
        else:
            byteStore(out, i * 2, 87 + hi)
        if lo < 10:
            byteStore(out, i * 2 + 1, 48 + lo)
        else:
            byteStore(out, i * 2 + 1, 87 + lo)
        i = i + 1
    byteStore(out, n * 2, 0)
    return out

fn csr1_term_type(e: int, idx: int) -> int:
    if e < 0:
        return csr1_t_bool()
    k := ast_kind(e)
    if k == EXPR_INT:
        return csr1_t_int()
    if k == EXPR_BOOL:
        return csr1_t_bool()
    if k == EXPR_IDENT:
        b := csr1_binder_of(idx, istr_get(ast_int_val(e)))
        if b >= 0:
            return csr1_binder_type(idx, b)
        return csr1_t_opaque("symbol")
    if k == EXPR_UNARY:
        if ast_c(e) == UOP_NOT:
            return csr1_t_bool()
        return csr1_t_int()
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_EQ || op == OP_NE || op == OP_LT || op == OP_GT || op == OP_LE || op == OP_GE || op == OP_AND || op == OP_OR || op == OP_IMPLIES:
            return csr1_t_bool()
        return csr1_t_int()
    return csr1_t_bool()

fn csr1_enc_expr(e: int, idx: int) -> int:
    tid := csr1_term_type(e, idx)
    if e < 0:
        return csr1_term_leaf(40, csr1_t_bool(), csr1_u32s2(csr1_str_index("?"), csr1_str_index("unsupported-expr")))
    k := ast_kind(e)
    if k == EXPR_INT:
        return csr1_term_leaf(1, csr1_t_int(), csr1_bigint_payload(ast_int_val(e)))
    if k == EXPR_BOOL:
        payload := alloc(2)
        byteStore(payload, 0, ast_int_val(e) % 2)
        byteStore(payload, 1, 0)
        return csr1_term_leaf(0, csr1_t_bool(), payload)
    if k == EXPR_IDENT:
        name := istr_get(ast_int_val(e))
        b := csr1_binder_of(idx, name)
        if b >= 0:
            return csr1_term_leaf(3, tid, csr1_ntos_u32(b))
        if spec_kind(idx) == 1 && csr1_str_cmp(name, "result") == 0:
            sym := csr1_sym_index(spec_fnode(idx))
            return csr1_term_leaf(6, tid, csr1_ntos_u32(sym))
        // Nullary enum variant: encode its deterministic Nat code so closed
        // equality reaches the kernel as Nat equality (not opaque kind 40).
        vc0 := csr1_variant_code_ni(ast_int_val(e))
        if vc0 >= 0:
            return csr1_term_leaf(1, csr1_t_int(), csr1_bigint_payload(vc0))
        return csr1_term_leaf(40, csr1_t_bool(), csr1_u32s2(csr1_str_index(name), csr1_str_index("unsupported-expr")))
    if k == EXPR_ENUM_CONSTRUCTOR:
        if ast_b(e) < 0:
            vc1 := csr1_variant_code(e)
            if vc1 >= 0:
                return csr1_term_leaf(1, csr1_t_int(), csr1_bigint_payload(vc1))
        return csr1_term_leaf(40, csr1_t_bool(), csr1_u32s2(csr1_str_index(spec_expr_text(e)), csr1_str_index("unsupported-expr")))
    if k == EXPR_UNARY:
        op := ast_c(e)
        c0 := csr1_enc_expr(ast_a(e), idx)
        if op == UOP_NEG:
            return csr1_term_op1(24, csr1_t_int(), c0, "")
        if op == UOP_NOT:
            return csr1_term_op1(8, csr1_t_bool(), c0, "")
        return csr1_term_leaf(40, csr1_t_bool(), csr1_u32s2(csr1_str_index(spec_expr_text(e)), csr1_str_index("unsupported-expr")))
    if k == EXPR_BINARY:
        op := ast_c(e)
        c0 := csr1_enc_expr(ast_a(e), idx)
        c1 := csr1_enc_expr(ast_b(e), idx)
        tag: mut = 40
        if op == OP_EQ:
            tag = 13
        else if op == OP_NE:
            tag = 14
        else if op == OP_LT:
            tag = 15
        else if op == OP_LE:
            tag = 16
        else if op == OP_GT:
            tag = 17
        else if op == OP_GE:
            tag = 18
        else if op == OP_ADD:
            tag = 19
        else if op == OP_SUB:
            tag = 20
        else if op == OP_MUL:
            tag = 21
        else if op == OP_DIV:
            tag = 22
        else if op == OP_MOD:
            tag = 23
        else if op == OP_AND:
            tag = 9
        else if op == OP_OR:
            tag = 10
        else if op == OP_IMPLIES:
            tag = 11
        if tag == 40:
            return csr1_term_leaf(40, csr1_t_bool(), csr1_u32s2(csr1_str_index(spec_expr_text(e)), csr1_str_index("unsupported-expr")))
        return csr1_term_op2(tag, tid, c0, c1)
    return csr1_term_leaf(40, csr1_t_bool(), csr1_u32s2(csr1_str_index(spec_expr_text(e)), csr1_str_index("unsupported-expr")))

fn csr1_term_canon(tid: int) -> string:
    // decode record at term_id by walking the TERM buffer sequentially
    off: mut = 0
    cur: mut = 0
    loop:
        if cur >= tid:
            break
        rsize: mut = byteLoad(g_csr1_term, off) + byteLoad(g_csr1_term, off + 1) * 256
        rsize = rsize + byteLoad(g_csr1_term, off + 2) * 65536 + byteLoad(g_csr1_term, off + 3) * 16777216
        off = off + rsize
        cur = cur + 1
    kind := byteLoad(g_csr1_term, off + 8) + byteLoad(g_csr1_term, off + 9) * 256
    tidx := byteLoad(g_csr1_term, off + 12) + byteLoad(g_csr1_term, off + 13) * 256 + byteLoad(g_csr1_term, off + 14) * 65536 + byteLoad(g_csr1_term, off + 15) * 16777216
    cc := byteLoad(g_csr1_term, off + 16) + byteLoad(g_csr1_term, off + 17) * 256 + byteLoad(g_csr1_term, off + 18) * 65536 + byteLoad(g_csr1_term, off + 19) * 16777216
    plen := byteLoad(g_csr1_term, off + 20) + byteLoad(g_csr1_term, off + 21) * 256 + byteLoad(g_csr1_term, off + 22) * 65536 + byteLoad(g_csr1_term, off + 23) * 16777216
    ty := csr1_type_canon(tidx)
    kids: mut = ""
    i: mut = 0
    co: mut = off + 24
    loop:
        if i >= cc:
            break
        cid := byteLoad(g_csr1_term, co) + byteLoad(g_csr1_term, co + 1) * 256 + byteLoad(g_csr1_term, co + 2) * 65536 + byteLoad(g_csr1_term, co + 3) * 16777216
        if i > 0:
            kids = kids + ","
        kids = kids + csr1_term_canon(cid)
        co = co + 4
        i = i + 1
    po := off + 24 + 4 * cc
    if kind == 0:
        return "b:" + intStr(byteLoad(g_csr1_term, po)) + ":" + ty
    if kind == 1:
        sign := byteLoad(g_csr1_term, po)
        n := byteLoad(g_csr1_term, po + 4) + byteLoad(g_csr1_term, po + 5) * 256 + byteLoad(g_csr1_term, po + 6) * 65536 + byteLoad(g_csr1_term, po + 7) * 16777216
        val: mut = 0
        p: mut = 1
        idx2: mut = 0
        loop:
            if idx2 >= n:
                break
            val = val + byteLoad(g_csr1_term, po + 8 + idx2) * p
            p = p * 256
            idx2 = idx2 + 1
        if sign == 2:
            val = 0 - val
        return "i:" + intStr(val) + ":" + ty
    if kind == 2:
        n := byteLoad(g_csr1_term, po) + byteLoad(g_csr1_term, po + 1) * 256
        mag := substr(g_csr1_term, po + 4, n)
        return "n:" + csr1_hex(mag) + ":" + ty
    if kind == 3:
        v := byteLoad(g_csr1_term, po) + byteLoad(g_csr1_term, po + 1) * 256 + byteLoad(g_csr1_term, po + 2) * 65536 + byteLoad(g_csr1_term, po + 3) * 16777216
        return "#" + intStr(v) + ":" + ty
    if kind == 4:
        v := byteLoad(g_csr1_term, po) + byteLoad(g_csr1_term, po + 1) * 256 + byteLoad(g_csr1_term, po + 2) * 65536 + byteLoad(g_csr1_term, po + 3) * 16777216
        return "s" + intStr(v) + ":" + ty
    if kind == 6:
        v := byteLoad(g_csr1_term, po) + byteLoad(g_csr1_term, po + 1) * 256 + byteLoad(g_csr1_term, po + 2) * 65536 + byteLoad(g_csr1_term, po + 3) * 16777216
        return "r" + intStr(v) + ":" + ty
    if kind == 40:
        pl := substr(g_csr1_term, po, plen)
        return "opaque:" + ty + ":" + csr1_hex(pl)
    return "op" + intStr(kind) + ":" + ty + "(" + kids + ")"

fn csr1_ctx_canon(idx: int) -> string:
    n := csr1_binder_count(idx)
    out: mut = "ctx("
    i: mut = 0
    loop:
        if i >= n:
            break
        if i > 0:
            out = out + ","
        out = out + csr1_type_canon(csr1_binder_type(idx, i))
        i = i + 1
    return out + ")"


// ── 收集 STRS ───────────────────────────────────────────────────────────
fn csr1_collect_expr(e: int):
    if e < 0:
        csr1_str_add("?")
        return
    k := ast_kind(e)
    if k == EXPR_INT || k == EXPR_BOOL || k == EXPR_IDENT:
        return
    if k == EXPR_UNARY:
        csr1_collect_expr(ast_a(e))
        return
    if k == EXPR_BINARY:
        csr1_collect_expr(ast_a(e))
        csr1_collect_expr(ast_b(e))
        return
    csr1_str_add(spec_expr_text(e))
    csr1_str_add("unsupported-expr")

fn csr1_collect(idx: int):
    csr1_str_add(istr_get(spec_fn(idx)))
    csr1_str_add(csr1_source_path(idx))
    fnode := spec_fnode(idx)
    pc := csr1_param_count(fnode)
    j: mut = 0
    loop:
        if j >= pc:
            break
        pn := vc_param_node(fnode, j)
        if pn >= 0:
            csr1_str_add(istr_get(ast_a(pn)))
            csr1_str_add(vc_type_text(ast_data(pn)))
        j = j + 1
    // M4 mapping/special rows may have no declaration node (global capability
    // obligations): they have no return type to collect.
    if fnode >= 0:
        csr1_str_add(vc_type_text(ast_data(fnode)))
    if spec_kind(idx) == 1:
        csr1_str_add("result")
    csr1_collect_expr(spec_expr(idx))

fn csr1_collect_all():
    csr1_str_add(csr1_strip_cr(csr1_basename(g_source_name)))
    csr1_str_add("?")
    csr1_str_add("symbol")
    csr1_str_add("fn")
    csr1_str_add("unsupported-expr")
    csr1_str_add("spec")
    csr1_str_add("mapping-plan")
    csr1_str_add("special-semantics")
    csr1_str_add("pc-finite-lattice-checker")
    csr1_str_add("1")
    csr1_str_add("finite {0,1} lattice exhaustive check")
    csr1_str_add("pc-selftest")
    csr1_str_add("pc-verify")
    csr1_str_add("pc-verify-source")
    m4_csr_collect_strings()
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        csr1_collect(i)
        i = i + 1
    csr1_str_sort()

// ── 身份 ───────────────────────────────────────────────────────────────
fn csr1_hash_parts(prefix: string, a: string, b: string) -> string:
    csr1_init()
    g_csr1_len = 0
    csr1_put_bytes(prefix)
    csr1_put_bytes(a)
    csr1_put_bytes(b)
    return csr1_sha256(csr1_finish())

fn csr1_hash3(prefix: string, a: string, b: string, c: string) -> string:
    csr1_init()
    g_csr1_len = 0
    csr1_put_bytes(prefix)
    csr1_put_bytes(a)
    csr1_put_bytes(b)
    csr1_put_bytes(c)
    return csr1_sha256(csr1_finish())

fn csr1_module_name() -> string:
    return csr1_strip_cr(csr1_basename(g_source_name))

fn csr1_compute_module_id():
    name := csr1_module_name()
    pkg := csr1_hash_parts("CORE-ADHOC-PACKAGE-1", name, "")
    csr1_init()
    g_csr1_len = 0
    csr1_put_bytes("CORE-MODULE-1")
    csr1_put_bytes(pkg)
    csr1_put32(strlen(name))
    csr1_put_bytes(name)
    g_csr1_module_id = csr1_sha256(csr1_finish())

fn csr1_compute_ids():
    g_csr1_vc_generator = csr1_hash_parts("CORE-VC-GENERATOR-1", "c1-spec-v1", "")
    g_csr1_spec_encoder = csr1_hash3("CORE-SPEC-ENCODER-1", "eqnat-leibniz-v1", "nat-arith-v1", "")

fn csr1_graph_text(i: int) -> string:
    mg := m4_vc_graph_text(i)
    if strlen(mg) > 0:
        return mg
    fnode := spec_fnode(i)
    fi := vc_fi_of(fnode)
    return "fn#" + intStr(fnode) + "/fi#" + intStr(fi) + "/hdfg=" + vc_hdfg_identity(i)

fn csr1_sym_index(fnode: int) -> int:
    i: mut = 0
    loop:
        if i >= g_csr1_fn_n:
            break
        if decodeField(g_csr1_fn_node, i * 8, signedLittleEndianField(8)) == fnode:
            return i
        i = i + 1
    return -1

fn csr1_build_fns():
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        fnode := spec_fnode(i)
        if fnode >= 0 && csr1_sym_index(fnode) < 0:
            k := g_csr1_fn_n
            encodeField(g_csr1_fn_node, k * 8, fnode, littleEndianField(8))
            encodeField(g_csr1_fn_prov, k * 8, i, littleEndianField(8))
            g_csr1_fn_n = k + 1
        i = i + 1
    k: mut = 0
    loop:
        if k >= g_csr1_fn_n:
            break
        fnode := decodeField(g_csr1_fn_node, k * 8, signedLittleEndianField(8))
        name := istr_get(ast_a(fnode))
        decl := "fn:" + name + "|"
        sym := csr1_hash_parts("CORE-SYMBOL-1", g_csr1_module_id, decl)
        encodeField(g_csr1_fn_sym, k * 8, handleWordOf(sym), littleEndianField(8))
        k = k + 1

fn csr1_mctt_plus() -> string:
    return "(fn (nat) (fn (nat) (natrec (nat) (var 1) (succ (var 0)) (var 0))))"

fn csr1_mctt_mult() -> string:
    return "(fn (nat) (fn (nat) (natrec (nat) (zero) (app (app " + csr1_mctt_plus() + " (var 2)) (var 0)) (var 1))))"

fn csr1_mctt_eqnat() -> string:
    return "(fn (nat) (fn (nat) (pi (pi (nat) (typ 0)) (pi (app (var 0) (var 2)) (app (var 1) (var 2))))))"

fn csr1_mctt_refl() -> string:
    return "(fn (nat) (fn (pi (nat) (typ 0)) (fn (app (var 0) (var 1)) (var 0))))"

// Closed Nat 0/1 encodings for boolean propositions (cf. task-22). Every term
// below is a closed McTT term; the kernel normalizes it during convert/check.
// `&&/||/!` and comparisons are total on Nat and return 0 or 1.
fn csr1_app2(f: string, a: string, b: string) -> string:
    return "(app (app " + f + " " + a + ") " + b + ")"

fn csr1_mctt_pred() -> string:
    return "(fn (nat) (natrec (nat) (zero) (var 1) (var 0)))"

fn csr1_mctt_sub() -> string:
    return "(fn (nat) (fn (nat) (natrec (nat) (var 1) (app " + csr1_mctt_pred() + " (var 0)) (var 0))))"

fn csr1_mctt_iszero() -> string:
    return "(fn (nat) (natrec (nat) (succ (zero)) (zero) (var 0)))"

fn csr1_mctt_and() -> string:
    return "(fn (nat) (fn (nat) (natrec (nat) (zero) (var 2) (var 1))))"

fn csr1_mctt_or() -> string:
    return "(fn (nat) (fn (nat) (natrec (nat) (var 0) (succ (zero)) (var 1))))"

fn csr1_mctt_le() -> string:
    return "(fn (nat) (fn (nat) (app " + csr1_mctt_iszero() + " (app (app " + csr1_mctt_sub() + " (var 1)) (var 0)))))"

fn csr1_mctt_eq() -> string:
    return "(fn (nat) (fn (nat) (app (app " + csr1_mctt_and() + " (app (app " + csr1_mctt_le() + " (var 1)) (var 0))) (app (app " + csr1_mctt_le() + " (var 0)) (var 1)))))"

fn csr1_mctt_ne() -> string:
    return "(fn (nat) (fn (nat) (app " + csr1_mctt_iszero() + " (app (app " + csr1_mctt_eq() + " (var 1)) (var 0)))))"

fn csr1_mctt_lt() -> string:
    return "(fn (nat) (fn (nat) (app (app " + csr1_mctt_and() + " (app (app " + csr1_mctt_le() + " (var 1)) (var 0))) (app " + csr1_mctt_iszero() + " (app (app " + csr1_mctt_eq() + " (var 1)) (var 0))))))"

fn csr1_mctt_gt() -> string:
    return "(fn (nat) (fn (nat) (app (app " + csr1_mctt_lt() + " (var 0)) (var 1))))"

fn csr1_mctt_ge() -> string:
    return "(fn (nat) (fn (nat) (app (app " + csr1_mctt_le() + " (var 0)) (var 1))))"

fn csr1_is_bool_expr(e: int) -> int:
    if e < 0:
        return 0
    k := ast_kind(e)
    if k == EXPR_BOOL:
        return 1
    if k == EXPR_UNARY:
        if ast_c(e) == UOP_NOT:
            return 1
        return 0
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_EQ || op == OP_NE || op == OP_LT || op == OP_LE || op == OP_GT || op == OP_GE || op == OP_AND || op == OP_OR:
            return 1
    return 0

fn csr1_mctt_bool(e: int) -> string:
    if e < 0:
        g_csr1_tr_ok = 0
        return ""
    k := ast_kind(e)
    if k == EXPR_BOOL:
        if ast_int_val(e) != 0:
            return "(succ (zero))"
        return "(zero)"
    if k == EXPR_UNARY:
        if ast_c(e) == UOP_NOT:
            a := csr1_mctt_bool(ast_a(e))
            if g_csr1_tr_ok == 0:
                return ""
            return "(app " + csr1_mctt_iszero() + " " + a + ")"
        g_csr1_tr_ok = 0
        return ""
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_AND || op == OP_OR:
            a := csr1_mctt_bool(ast_a(e))
            if g_csr1_tr_ok == 0:
                return ""
            b := csr1_mctt_bool(ast_b(e))
            if g_csr1_tr_ok == 0:
                return ""
            if op == OP_AND:
                return csr1_app2(csr1_mctt_and(), a, b)
            return csr1_app2(csr1_mctt_or(), a, b)
        if op == OP_EQ || op == OP_NE || op == OP_LT || op == OP_LE || op == OP_GT || op == OP_GE:
            a := csr1_mctt_nat(ast_a(e))
            if g_csr1_tr_ok == 0:
                return ""
            b := csr1_mctt_nat(ast_b(e))
            if g_csr1_tr_ok == 0:
                return ""
            if op == OP_EQ:
                return csr1_app2(csr1_mctt_eq(), a, b)
            if op == OP_NE:
                return csr1_app2(csr1_mctt_ne(), a, b)
            if op == OP_LT:
                return csr1_app2(csr1_mctt_lt(), a, b)
            if op == OP_LE:
                return csr1_app2(csr1_mctt_le(), a, b)
            if op == OP_GT:
                return csr1_app2(csr1_mctt_gt(), a, b)
            return csr1_app2(csr1_mctt_ge(), a, b)
    g_csr1_tr_ok = 0
    return ""

fn csr1_numeral(n: int) -> string:
    out: mut = "(zero)"
    i: mut = 0
    loop:
        if i >= n:
            break
        out = "(succ " + out + ")"
        i = i + 1
    return out

// Deterministic Nat code for a nullary enum variant: variant index + 1 inside
// its owning enum. This lets closed enum equality propositions reach the kernel
// as Nat equality; payload variants are not encoded.
fn csr1_variant_code_ni(ni: int) -> int:
    if ni < 0 || enum_variant_owner_count(ni) <= 0:
        return -1
    owner := m2_enum_owner_of_variant(ni)
    if owner < 0:
        return -1
    eni := find_enum(owner)
    if eni < 0:
        return -1
    vi: mut = 0
    loop:
        if vi >= ei_variant_count(eni):
            return -1
        if ei_variant_name(eni, vi) == ni && ei_variant_type_count(eni, vi) == 0:
            return vi + 1
        vi = vi + 1
    return -1

fn csr1_variant_code(e: int) -> int:
    if e < 0:
        return -1
    k := ast_kind(e)
    if k == EXPR_IDENT:
        return csr1_variant_code_ni(ast_int_val(e))
    if k == EXPR_ENUM_CONSTRUCTOR:
        if ast_b(e) >= 0:
            return -1
        return csr1_variant_code_ni(ast_a(e))
    return -1

fn csr1_mctt_nat(e: int) -> string:
    if e < 0:
        g_csr1_tr_ok = 0
        return ""
    if csr1_is_bool_expr(e) != 0:
        return csr1_mctt_bool(e)
    k := ast_kind(e)
    vc := csr1_variant_code(e)
    if vc >= 0:
        return csr1_numeral(vc)
    if k == EXPR_INT:
        v := ast_int_val(e)
        if v < 0 || v > 4096:
            g_csr1_tr_ok = 0
            return ""
        return csr1_numeral(v)
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_ADD || op == OP_MUL:
            a := csr1_mctt_nat(ast_a(e))
            if g_csr1_tr_ok == 0:
                return ""
            b := csr1_mctt_nat(ast_b(e))
            if g_csr1_tr_ok == 0:
                return ""
            if op == OP_ADD:
                return csr1_app2(csr1_mctt_plus(), a, b)
            return csr1_app2(csr1_mctt_mult(), a, b)
    g_csr1_tr_ok = 0
    return ""

// The proposition is encoded as a type: EqNat (bool-term) 1. The proof term is
// `(app refl bool-term)`; kernel conversion normalizes bool-term to 1.
fn csr1_mctt_prop(e: int) -> string:
    if e < 0:
        g_csr1_tr_ok = 0
        return ""
    bt := csr1_mctt_bool(e)
    if g_csr1_tr_ok == 0 || strlen(bt) == 0:
        return ""
    return "(app (app " + csr1_mctt_eqnat() + " " + bt + ") (succ (zero)))"

fn csr1_kernel_translatable(i: int) -> int:
    e := spec_expr(i)
    if e < 0:
        return 0
    g_csr1_tr_ok = 1
    q := csr1_mctt_prop(e)
    if g_csr1_tr_ok == 0 || strlen(q) == 0:
        return 0
    return 1

fn csr1_mcput_var(v: int):
    csr1_mcput8(8)
    csr1_mcput32(v)

fn csr1_mcput_plus():
    csr1_mcput8(6)
    csr1_mcput8(1)
    csr1_mcput8(6)
    csr1_mcput8(1)
    csr1_mcput8(4)
    csr1_mcput8(1)
    csr1_mcput_var(1)
    csr1_mcput8(3)
    csr1_mcput_var(0)
    csr1_mcput_var(0)

fn csr1_mcput_mult():
    csr1_mcput8(6)
    csr1_mcput8(1)
    csr1_mcput8(6)
    csr1_mcput8(1)
    csr1_mcput8(4)
    csr1_mcput8(1)
    csr1_mcput8(2)
    csr1_mcput8(7)
    csr1_mcput8(7)
    csr1_mcput_plus()
    csr1_mcput_var(2)
    csr1_mcput_var(0)
    csr1_mcput_var(1)

fn csr1_mcput_refl():
    csr1_mcput8(6)
    csr1_mcput8(1)
    csr1_mcput8(6)
    csr1_mcput8(5)
    csr1_mcput8(1)
    csr1_mcput8(0)
    csr1_mcput32(0)
    csr1_mcput8(6)
    csr1_mcput8(7)
    csr1_mcput_var(0)
    csr1_mcput_var(1)
    csr1_mcput_var(0)

fn csr1_mcput_nat(e: int):
    if e < 0:
        g_csr1_tr_ok = 0
        return
    k := ast_kind(e)
    if k == EXPR_INT:
        v := ast_int_val(e)
        if v < 0 || v > 4096:
            g_csr1_tr_ok = 0
            return
        i: mut = 0
        loop:
            if i >= v:
                break
            csr1_mcput8(3)
            i = i + 1
        csr1_mcput8(2)
        return
    if k == EXPR_BINARY:
        op := ast_c(e)
        if op == OP_ADD || op == OP_MUL:
            csr1_mcput8(7)
            csr1_mcput8(7)
            if op == OP_ADD:
                csr1_mcput_plus()
            else:
                csr1_mcput_mult()
            csr1_mcput_nat(ast_a(e))
            if g_csr1_tr_ok == 0:
                return
            csr1_mcput_nat(ast_b(e))
            return
    g_csr1_tr_ok = 0

g_csr1_wtext : string, mut
g_csr1_wpos : int, mut
g_csr1_w_ok : int, mut

fn csr1_w_skip():
    loop:
        if g_csr1_wpos >= strlen(g_csr1_wtext):
            break
        c := byteLoad(g_csr1_wtext, g_csr1_wpos)
        if c == 32 || c == 9 || c == 10 || c == 13:
            g_csr1_wpos = g_csr1_wpos + 1
        else:
            break

fn csr1_w_expect(ch: int):
    csr1_w_skip()
    if g_csr1_wpos >= strlen(g_csr1_wtext):
        g_csr1_w_ok = 0
        return
    if byteLoad(g_csr1_wtext, g_csr1_wpos) != ch:
        g_csr1_w_ok = 0
        return
    g_csr1_wpos = g_csr1_wpos + 1

fn csr1_w_name() -> string:
    csr1_w_skip()
    start := g_csr1_wpos
    loop:
        if g_csr1_wpos >= strlen(g_csr1_wtext):
            break
        c := byteLoad(g_csr1_wtext, g_csr1_wpos)
        if c == 32 || c == 9 || c == 10 || c == 13 || c == 40 || c == 41:
            break
        g_csr1_wpos = g_csr1_wpos + 1
    return substr(g_csr1_wtext, start, g_csr1_wpos - start)

fn csr1_w_num() -> int:
    csr1_w_skip()
    v: mut = 0
    got: mut = 0
    loop:
        if g_csr1_wpos >= strlen(g_csr1_wtext):
            break
        c := byteLoad(g_csr1_wtext, g_csr1_wpos)
        if c < 48 || c > 57:
            break
        v = v * 10 + (c - 48)
        got = got + 1
        g_csr1_wpos = g_csr1_wpos + 1
    if got == 0:
        g_csr1_w_ok = 0
    return v

// Encode one generated S-expression into the csr-format §7.15 McTT wire format.
// Input is our own closed term text, so the grammar is the small subset emitted
// by csr1_mctt_*; the proof term is still fully consumed and later re-parsed by
// the independent verifier.
fn csr1_w_term():
    if g_csr1_w_ok == 0:
        return
    csr1_w_skip()
    if g_csr1_wpos >= strlen(g_csr1_wtext):
        g_csr1_w_ok = 0
        return
    if byteLoad(g_csr1_wtext, g_csr1_wpos) != 40:
        g_csr1_w_ok = 0
        return
    g_csr1_wpos = g_csr1_wpos + 1
    name := csr1_w_name()
    if name == "nat":
        csr1_w_expect(41)
        csr1_mcput8(1)
        return
    if name == "zero":
        csr1_w_expect(41)
        csr1_mcput8(2)
        return
    if name == "typ":
        v := csr1_w_num()
        csr1_w_expect(41)
        csr1_mcput8(0)
        csr1_mcput32(v)
        return
    if name == "var":
        v := csr1_w_num()
        csr1_w_expect(41)
        csr1_mcput_var(v)
        return
    if name == "succ":
        csr1_mcput8(3)
        csr1_w_term()
        csr1_w_expect(41)
        return
    if name == "pi":
        csr1_mcput8(5)
        csr1_w_term()
        csr1_w_term()
        csr1_w_expect(41)
        return
    if name == "fn":
        csr1_mcput8(6)
        csr1_w_term()
        csr1_w_term()
        csr1_w_expect(41)
        return
    if name == "app":
        csr1_mcput8(7)
        csr1_w_term()
        csr1_w_term()
        csr1_w_expect(41)
        return
    if name == "natrec":
        csr1_mcput8(4)
        csr1_w_term()
        csr1_w_term()
        csr1_w_term()
        csr1_w_term()
        csr1_w_expect(41)
        return
    g_csr1_w_ok = 0

fn csr1_wire_from_text(text: string) -> string:
    g_csr1_wtext = text
    g_csr1_wpos = 0
    g_csr1_w_ok = 1
    g_csr1_mc_len = 0
    csr1_w_term()
    csr1_w_skip()
    if g_csr1_w_ok == 0 || g_csr1_wpos < strlen(g_csr1_wtext):
        return ""
    return substr(g_csr1_mc, 0, g_csr1_mc_len)

fn csr1_make_proof_text(e: int) -> string:
    g_csr1_tr_ok = 1
    bt := csr1_mctt_bool(e)
    if g_csr1_tr_ok == 0 || strlen(bt) == 0:
        return ""
    return "(app " + csr1_mctt_refl() + " " + bt + ")"

fn csr1_make_proof(e: int) -> string:
    text := csr1_make_proof_text(e)
    if strlen(text) == 0:
        return ""
    return csr1_wire_from_text(text)

// ── 编译期内核检查（build/kernel 就是信任根）────────────────────────────
fn csr1_dirname(p: string) -> string:
    n := strlen(p)
    last: mut = -1
    i: mut = 0
    loop:
        if i >= n:
            break
        if byteLoad(p, i) == 47:
            last = i
        i = i + 1
    return substr(p, 0, last + 1)

fn csr1_find_kernel() -> string:
    exe := get_arg(0)
    if strlen(exe) > 0:
        cand := csr1_dirname(exe) + "kernel"
        if strlen(readFile(cand)) > 0:
            return cand
    if strlen(readFile("build/kernel")) > 0:
        return "build/kernel"
    return ""

fn csr1_kernel_check(path: string):
    g_csr1_kernel_ok = 0
    g_csr1_kernel_build = ""
    qn: mut = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        if strlen(handleFromWord(decodeField(g_csr1_vc_proof, i * 8, signedLittleEndianField(8)))) > 0:
            qn = qn + 1
        i = i + 1
    if qn == 0:
        return
    kpath := csr1_find_kernel()
    if strlen(kpath) == 0:
        return
    kb := readFile(kpath)
    if strlen(kb) == 0:
        return
    // Exact build identity comes from build/kernel.buildid (raw SHA-256), written
    // by build_kernel.py. Hashing the whole binary here would make every -s build
    // take minutes in pure-arithmetic SHA-256.
    idb := readFile(kpath + ".buildid")
    if strlen(idb) != 32:
        return
    g_csr1_kernel_build = idb
    qtext: mut = ""
    i = 0
    loop:
        if i >= g_spec_count:
            break
        p := handleFromWord(decodeField(g_csr1_vc_proof, i * 8, signedLittleEndianField(8)))
        if strlen(p) > 0:
            g_csr1_tr_ok = 1
            bt := csr1_mctt_bool(spec_expr(i))
            if g_csr1_tr_ok == 0 || strlen(bt) == 0:
                return
            pt := "(app (app " + csr1_mctt_eqnat() + " " + bt + ") (succ (zero)))"
            // task-22: the compiler uses kernel convert to decide the Nat 0/1
            // proposition, then checks the refl proof term as the certificate.
            qtext = qtext + "convert (ctx) " + bt + " (succ (zero)) (nat)\n"
            qtext = qtext + "check (ctx) " + handleFromWord(decodeField(g_csr1_vc_ptext, i * 8, signedLittleEndianField(8))) + " " + pt + "\n"
        i = i + 1
    qp := path + ".q"
    op := path + ".o"
    writeFile(qp, qtext)
    cmd := "\"" + kpath + "\" \"" + qp + "\" > \"" + op + "\" 2>/dev/null"
    rc := system(cmd)
    out := readFile(op)
    system("rm -f \"" + qp + "\" \"" + op + "\"")
    if rc != 0:
        return
    // map output lines to candidates in VC order
    pos: mut = 0
    got: mut = 0
    i = 0
    loop:
        if i >= g_spec_count:
            break
        if strlen(handleFromWord(decodeField(g_csr1_vc_proof, i * 8, signedLittleEndianField(8)))) > 0:
            end: mut = pos
            loop:
                if end >= strlen(out):
                    break
                if byteLoad(out, end) == 10:
                    break
                end = end + 1
            line1 := substr(out, pos, end - pos)
            if end < strlen(out):
                pos = end + 1
            else:
                pos = end
            end = pos
            loop:
                if end >= strlen(out):
                    break
                if byteLoad(out, end) == 10:
                    break
                end = end + 1
            line2 := substr(out, pos, end - pos)
            if end < strlen(out):
                pos = end + 1
            else:
                pos = end
            if streq(line1, "convert: yes") != 0 && streq(line2, "check: accept") != 0:
                encodeField(g_csr1_vc_kern, i * 8, 1, littleEndianField(8))
            else:
                encodeField(g_csr1_vc_kern, i * 8, 0, littleEndianField(8))
            got = got + 2
        i = i + 1
    if got == 2 * qn:
        g_csr1_kernel_ok = 1


// ── 主流程与 section 构造 ───────────────────────────────────────────────
g_csr1_vc_pdig : string, mut
g_csr1_vc_cdig : string, mut
g_csr1_vc_adig : string, mut
g_csr1_vc_depstart : string, mut
g_csr1_vc_depcount : string, mut

fn csr1_kind_of(idx: int) -> int:
    k := spec_kind(idx)
    if k >= 0 && k <= 6:
        return k
    return 16

fn csr1_put_u64_max():
    i: mut = 0
    loop:
        if i >= 8:
            break
        csr1_put8(255)
        i = i + 1

fn csr1_build_strs():
    csr1_init()
    g_csr1_len = 0
    i: mut = 0
    loop:
        if i >= g_csr1_str_n:
            break
        s := handleFromWord(decodeField(g_csr1_strs, i * 8, signedLittleEndianField(8)))
        csr1_put32(strlen(s))
        csr1_put_bytes(s)
        i = i + 1
    g_csr1_sec_strs = csr1_finish()
    g_csr1_sec_count_strs = g_csr1_str_n

fn csr1_build_type():
    csr1_init()
    g_csr1_len = 0
    i: mut = 0
    loop:
        if i >= g_csr1_t_n:
            break
        kind := decodeField(g_csr1_t_kind, i * 8, signedLittleEndianField(8))
        plen: mut = 0
        if kind == 10:
            plen = 8
        csr1_put32(20 + plen)
        csr1_put32(i)
        csr1_put16(kind)
        csr1_put16(0)
        csr1_put32(0)
        csr1_put32(plen)
        if kind == 10:
            csr1_put32(decodeField(g_csr1_t_p1, i * 8, signedLittleEndianField(8)))
            csr1_put32(decodeField(g_csr1_t_p2, i * 8, signedLittleEndianField(8)))
        i = i + 1
    g_csr1_sec_type = csr1_finish()
    g_csr1_sec_count_type = g_csr1_t_n

fn csr1_build_meta():
    // Precompute digests before building the section: the hash helpers reuse
    // g_csr1_buf, so hashing must not interleave with section bytes.
    csr1_init()
    g_csr1_len = 0
    csr1_put_bytes("CORE-CSR-SOURCES-1")
    csr1_put32(sm_file_count())
    fi: mut = 0
    loop:
        if fi >= sm_file_count():
            break
        p := csr1_rel_path(sm_file_path(fi))
        t := sm_file_text(fi)
        csr1_put32(strlen(p))
        csr1_put_bytes(p)
        csr1_put32(strlen(t))
        csr1_put_bytes(t)
        fi = fi + 1
    src_dig := csr1_sha256(csr1_finish())
    g_csr1_len = 0
    csr1_put_bytes("CORE-CSR-GRAPHS-1")
    csr1_put32(g_spec_count)
    ids := alloc(32768)
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        encodeField(ids, i * 8, handleWordOf(handleFromWord(decodeField(g_csr1_vc_graphdig, i * 8, signedLittleEndianField(8)))), littleEndianField(8))
        i = i + 1
    i = 1
    loop:
        if i >= g_spec_count:
            break
        j: mut = i
        loop:
            if j <= 0:
                break
            a := handleFromWord(decodeField(ids, (j - 1) * 8, signedLittleEndianField(8)))
            b := handleFromWord(decodeField(ids, j * 8, signedLittleEndianField(8)))
            cmp: mut = 0
            x: mut = 0
            loop:
                if x >= 32:
                    break
                ca := byteLoad(a, x)
                cb := byteLoad(b, x)
                if ca < cb:
                    cmp = -1
                    break
                if ca > cb:
                    cmp = 1
                    break
                x = x + 1
            if cmp <= 0:
                break
            encodeField(ids, (j - 1) * 8, handleWordOf(b), littleEndianField(8))
            encodeField(ids, j * 8, handleWordOf(a), littleEndianField(8))
            j = j - 1
        i = i + 1
    i = 0
    loop:
        if i >= g_spec_count:
            break
        csr1_put_bytes(handleFromWord(decodeField(ids, i * 8, signedLittleEndianField(8))))
        i = i + 1
    graph_dig := csr1_sha256(csr1_finish())
    comp_dig := csr1_hash3("CORE-COMPILER-SEMANTICS-1", "corec-v6-m3", "ccr", intStr(CCR_V12_VERSION))
    g_csr1_len = 0
    csr1_put_bytes(g_csr1_module_id)
    csr1_put_bytes(src_dig)
    csr1_put_bytes(graph_dig)
    csr1_put_bytes(comp_dig)
    csr1_put_bytes(g_csr1_vc_generator)
    csr1_put_bytes(g_csr1_spec_encoder)
    csr1_put_zeros(32)
    csr1_put32(6)
    csr1_put32(1)
    csr1_put32(1)
    csr1_put32(1)
    csr1_put32(csr1_str_index(csr1_module_name()))
    csr1_put32(0)
    csr1_put64(0)
    g_csr1_sec_meta = csr1_finish()
    g_csr1_sec_count_meta = 1

fn csr1_build_ctxt():
    csr1_init()
    g_csr1_len = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        bc := csr1_binder_count(i)
        csr1_put32(16 + 16 * bc)
        csr1_put32(i)
        csr1_put32(bc)
        csr1_put32(0)
        b: mut = 0
        loop:
            if b >= bc:
                break
            csr1_put32(4294967295)
            csr1_put32(csr1_binder_type(i, b))
            csr1_put32(csr1_str_index(csr1_binder_name(i, b)))
            csr1_put32(0)
            b = b + 1
        i = i + 1
    g_csr1_sec_ctxt = csr1_finish()
    g_csr1_sec_count_ctxt = g_spec_count

fn csr1_build_symb():
    csr1_init()
    g_csr1_len = 0
    k: mut = 0
    loop:
        if k >= g_csr1_fn_n:
            break
        fnode := decodeField(g_csr1_fn_node, k * 8, signedLittleEndianField(8))
        csr1_put32(88)
        csr1_put_bytes(handleFromWord(decodeField(g_csr1_fn_sym, k * 8, signedLittleEndianField(8))))
        csr1_put_bytes(g_csr1_module_id)
        csr1_put16(0)
        csr1_put16(0)
        csr1_put32(csr1_str_index(istr_get(ast_a(fnode))))
        csr1_put32(4294967295)
        csr1_put32(decodeField(g_csr1_fn_prov, k * 8, signedLittleEndianField(8)))
        csr1_put32(0)
        k = k + 1
    g_csr1_sec_symb = csr1_finish()
    g_csr1_sec_count_symb = g_csr1_fn_n

fn csr1_build_prov():
    sdigs := alloc(32768)
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        encodeField(sdigs, i * 8, handleWordOf(csr1_hash_parts("CORE-CSR-SOURCE-1", csr1_source_text_of(i), "")), littleEndianField(8))
        i = i + 1
    csr1_init()
    g_csr1_len = 0
    i = 0
    loop:
        if i >= g_spec_count:
            break
        fnode := spec_fnode(i)
        origin: mut = 0
        scope: mut = 1
        region_id: mut = -1
        mo := m4_vc_origin(i)
        if mo >= 0:
            origin = mo
            scope = m4_vc_scope(i)
            region_id = m4_vc_region(i)
        csr1_put32(140)
        csr1_put32(i)
        csr1_put16(origin)
        csr1_put16(scope)
        csr1_put32(csr1_str_index(csr1_source_path(i)))
        gen: mut = "spec"
        mg := m4_vc_generator_name(i)
        if strlen(mg) > 0:
            gen = mg
        csr1_put32(csr1_str_index(gen))
        csr1_put_bytes(handleFromWord(decodeField(sdigs, i * 8, signedLittleEndianField(8))))
        csr1_put64(0)
        csr1_put64(0)
        csr1_put32(spec_line(i))
        csr1_put32(spec_col(i))
        csr1_put32(spec_line(i))
        csr1_put32(spec_col(i))
        csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_graphdig, i * 8, signedLittleEndianField(8))))
        si: mut = csr1_sym_index(fnode)
        if si < 0:
            si = 4294967295
        csr1_put32(si)
        if region_id >= 0:
            csr1_put64(region_id)
        else:
            csr1_put_u64_max()
        csr1_put_u64_max()
        csr1_put32(0)
        i = i + 1
    g_csr1_sec_prov = csr1_finish()
    g_csr1_sec_count_prov = g_spec_count

fn csr1_build_deps():
    csr1_init()
    g_csr1_len = 0
    n: mut = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        start := n
        if spec_kind(i) == 1:
            fnode := spec_fnode(i)
            j: mut = 0
            loop:
                if j >= i:
                    break
                if spec_kind(j) == 0 && spec_fnode(j) == fnode && spec_status(j) != SPEC_ST_RED:
                    csr1_put32(20)
                    csr1_put32(i)
                    csr1_put8(0)
                    csr1_put8(1)
                    csr1_put16(0)
                    csr1_put32(j)
                    csr1_put32(0)
                    n = n + 1
                j = j + 1
        // M4 bridge rows: one recorded dependency each (mapping -> encoding,
        // special certificate -> mapping). Edge kinds 4/5 are not proof
        // dependencies, so they do not change assumption digests.
        lk := m4_vc_link(i)
        if lk >= 0:
            csr1_put32(20)
            csr1_put32(i)
            csr1_put8(0)
            csr1_put8(m4_vc_link_kind(i))
            csr1_put16(0)
            csr1_put32(lk)
            csr1_put32(0)
            n = n + 1
        if csr1_pc_row(i) != 0:
            // trusted_assumption -> TRST[0]. Target kind 1 sorts after OBLG.
            csr1_put32(20)
            csr1_put32(i)
            csr1_put8(1)
            csr1_put8(2)
            csr1_put16(0)
            csr1_put32(0)
            csr1_put32(0)
            n = n + 1
        encodeField(g_csr1_vc_depstart, i * 8, start, littleEndianField(8))
        encodeField(g_csr1_vc_depcount, i * 8, n - start, littleEndianField(8))
        i = i + 1
    g_csr1_sec_deps = csr1_finish()
    g_csr1_sec_count_deps = n

fn csr1_build_cert():
    // Evidence ids are computed first: csr1_evidence_id reuses the section
    // buffer, so it must not run while a CERT record is partially built.
    eids := alloc(32768)
    pdigs := alloc(32768)
    i0: mut = 0
    loop:
        if i0 >= g_spec_count:
            break
        if decodeField(g_csr1_vc_res, i0 * 8, signedLittleEndianField(8)) == 1:
            proof0 := handleFromWord(decodeField(g_csr1_vc_proof, i0 * 8, signedLittleEndianField(8)))
            pdig0 := csr1_sha256(proof0)
            eid0 := csr1_evidence_id(handleFromWord(decodeField(g_csr1_vc_oblig, i0 * 8, signedLittleEndianField(8))), handleFromWord(decodeField(g_csr1_vc_ptext, i0 * 8, signedLittleEndianField(8))), pdig0)
            encodeField(eids, i0 * 8, handleWordOf(eid0), littleEndianField(8))
            encodeField(pdigs, i0 * 8, handleWordOf(pdig0), littleEndianField(8))
        i0 = i0 + 1
    csr1_init()
    g_csr1_len = 0
    n: mut = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        if decodeField(g_csr1_vc_res, i * 8, signedLittleEndianField(8)) == 1:
            proof := handleFromWord(decodeField(g_csr1_vc_proof, i * 8, signedLittleEndianField(8)))
            plen := strlen(proof)
            pdig := handleFromWord(decodeField(pdigs, i * 8, signedLittleEndianField(8)))
            eid := handleFromWord(decodeField(eids, i * 8, signedLittleEndianField(8)))
            csr1_put32(252 + plen)
            csr1_put_bytes(eid)
            csr1_put32(i)
            csr1_put16(0)
            csr1_put16(0)
            csr1_put32(1)
            csr1_put32(1)
            csr1_put_bytes(g_csr1_kernel_build)
            csr1_put_bytes(g_csr1_spec_encoder)
            csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_pdig, i * 8, signedLittleEndianField(8))))
            csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_cdig, i * 8, signedLittleEndianField(8))))
            csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_adig, i * 8, signedLittleEndianField(8))))
            csr1_put_bytes(pdig)
            csr1_put64(plen)
            csr1_put_bytes(proof)
            n = n + 1
        i = i + 1
    g_csr1_sec_cert = csr1_finish()
    g_csr1_sec_count_cert = n

fn csr1_evidence_id(oid: string, prop_text: string, proof_digest: string) -> string:
    csr1_init()
    g_csr1_len = 0
    csr1_put_bytes("CORE-CSR-EVIDENCE-1")
    csr1_put_bytes(oid)
    csr1_put16(0)
    csr1_put_bytes(g_csr1_kernel_build)
    csr1_put_bytes(g_csr1_spec_encoder)
    csr1_put_bytes(proof_digest)
    return csr1_sha256(csr1_finish())

fn csr1_build_oblg():
    csr1_init()
    g_csr1_len = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        csr1_put32(112)
        csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_oblig, i * 8, signedLittleEndianField(8))))
        knd: mut = csr1_kind_of(i)
        ov := m4_vc_kind_override(i)
        if ov >= 0:
            knd = ov
        csr1_put16(knd)
        csr1_put8(decodeField(g_csr1_vc_res, i * 8, signedLittleEndianField(8)))
        csr1_put8(0)
        csr1_put8(decodeField(g_csr1_vc_enc, i * 8, signedLittleEndianField(8)))
        csr1_put8(0)
        csr1_put16(0)
        csr1_put32(decodeField(g_csr1_vc_term, i * 8, signedLittleEndianField(8)))
        csr1_put32(i)
        csr1_put32(i)
        csr1_put32(decodeField(g_csr1_vc_depstart, i * 8, signedLittleEndianField(8)))
        csr1_put32(decodeField(g_csr1_vc_depcount, i * 8, signedLittleEndianField(8)))
        csr1_put32(decodeField(g_csr1_vc_cert, i * 8, signedLittleEndianField(8)))
        csr1_put_zeros(32)
        csr1_put_zeros(12)
        i = i + 1
    g_csr1_sec_oblg = csr1_finish()
    g_csr1_sec_count_oblg = g_spec_count

fn csr1_build_trst():
    g_csr1_sec_trst = ""
    g_csr1_sec_count_trst = 0
    if g_pc_trust_active == 0 || g_spec_count == 0:
        return
    csr1_init()
    g_csr1_len = 0
    csr1_put32(72)
    csr1_put_bytes(g_pc_trust_id)
    csr1_put16(1)   // ExternalContract
    csr1_put16(0)   // flags
    csr1_put32(g_pc_trust_term)
    csr1_put32(0)   // provenance_id
    csr1_put32(csr1_str_index("pc-finite-lattice-checker"))
    csr1_put32(csr1_str_index("1"))
    csr1_put32(csr1_str_index("finite {0,1} lattice exhaustive check"))
    csr1_put32(csr1_str_index(g_pc_trust_policy))
    csr1_put16(0)   // module scope
    csr1_put_zeros(6)
    g_csr1_sec_trst = csr1_finish()
    g_csr1_sec_count_trst = 1

// DIAG is optional. M4 mapping rows emit one warning (UNKNOWN/CANDIDATE) or
// error (NON-EXECUTABLE) record per non-final placement, so the blocker is
// preserved instead of being hidden behind a generic unsupported OBLG.
fn csr1_build_diag():
    csr1_init()
    g_csr1_len = 0
    n: mut = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        if m4_vc_has_diag(i) != 0:
            st := m4_vc_placement(i)
            sev: mut = 1
            if st == NC_PLACE_NON_EXECUTABLE:
                sev = 2
            csr1_put32(28)
            csr1_put32(i)
            csr1_put16(3)   // vc_generation
            csr1_put16(sev)
            csr1_put32(csr1_str_index(m4_vc_diag_code(i)))
            csr1_put32(csr1_str_index(m4_vc_diag_msg(i)))
            csr1_put32(4294967295)
            csr1_put32(0)
            n = n + 1
        i = i + 1
    g_csr1_sec_diag = csr1_finish()
    g_csr1_sec_count_diag = n
    g_csr1_has_diag = 0
    if n > 0:
        g_csr1_has_diag = 1

fn csr1_assemble() -> string:
    csr1_init()
    nsec: mut = 11
    if g_csr1_has_diag != 0:
        nsec = 12
    base := 80 + nsec * 32
    s0 := strlen(g_csr1_sec_cert)
    p0 := (8 - s0 % 8) % 8
    o0 := base
    o1 := o0 + s0 + p0
    s1 := strlen(g_csr1_sec_ctxt)
    p1 := (8 - s1 % 8) % 8
    o2 := o1 + s1 + p1
    s2 := strlen(g_csr1_sec_deps)
    p2 := (8 - s2 % 8) % 8
    o3 := o2 + s2 + p2
    sdiag: mut = 0
    pdiag: mut = 0
    if g_csr1_has_diag != 0:
        sdiag = strlen(g_csr1_sec_diag)
        pdiag = (8 - sdiag % 8) % 8
    o4 := o3 + sdiag + pdiag
    s3 := strlen(g_csr1_sec_meta)
    p3 := (8 - s3 % 8) % 8
    o5 := o4 + s3 + p3
    s4 := strlen(g_csr1_sec_oblg)
    p4 := (8 - s4 % 8) % 8
    o6 := o5 + s4 + p4
    s5 := strlen(g_csr1_sec_prov)
    p5 := (8 - s5 % 8) % 8
    o7 := o6 + s5 + p5
    s6 := strlen(g_csr1_sec_strs)
    p6 := (8 - s6 % 8) % 8
    o8 := o7 + s6 + p6
    s7 := strlen(g_csr1_sec_symb)
    p7 := (8 - s7 % 8) % 8
    o9 := o8 + s7 + p7
    s8 := strlen(g_csr1_sec_term)
    p8 := (8 - s8 % 8) % 8
    o10 := o9 + s8 + p8
    s9 := strlen(g_csr1_sec_trst)
    p9 := (8 - s9 % 8) % 8
    o11 := o10 + s9 + p9
    s10 := strlen(g_csr1_sec_type)
    file_size := o11 + s10
    g_csr1_len = 0
    csr1_put_bytes("CERT")
    csr1_put32(1)
    csr1_put64(o0)
    csr1_put64(s0)
    csr1_put32(g_csr1_sec_count_cert)
    csr1_put32(0)
    csr1_put_bytes("CTXT")
    csr1_put32(1)
    csr1_put64(o1)
    csr1_put64(s1)
    csr1_put32(g_csr1_sec_count_ctxt)
    csr1_put32(0)
    csr1_put_bytes("DEPS")
    csr1_put32(1)
    csr1_put64(o2)
    csr1_put64(s2)
    csr1_put32(g_csr1_sec_count_deps)
    csr1_put32(0)
    if g_csr1_has_diag != 0:
        csr1_put_bytes("DIAG")
        csr1_put32(1)
        csr1_put64(o3)
        csr1_put64(sdiag)
        csr1_put32(g_csr1_sec_count_diag)
        csr1_put32(0)
    csr1_put_bytes("META")
    csr1_put32(1)
    csr1_put64(o4)
    csr1_put64(s3)
    csr1_put32(1)
    csr1_put32(0)
    csr1_put_bytes("OBLG")
    csr1_put32(1)
    csr1_put64(o5)
    csr1_put64(s4)
    csr1_put32(g_csr1_sec_count_oblg)
    csr1_put32(0)
    csr1_put_bytes("PROV")
    csr1_put32(1)
    csr1_put64(o6)
    csr1_put64(s5)
    csr1_put32(g_csr1_sec_count_prov)
    csr1_put32(0)
    csr1_put_bytes("STRS")
    csr1_put32(1)
    csr1_put64(o7)
    csr1_put64(s6)
    csr1_put32(g_csr1_sec_count_strs)
    csr1_put32(0)
    csr1_put_bytes("SYMB")
    csr1_put32(1)
    csr1_put64(o8)
    csr1_put64(s7)
    csr1_put32(g_csr1_sec_count_symb)
    csr1_put32(0)
    csr1_put_bytes("TERM")
    csr1_put32(1)
    csr1_put64(o9)
    csr1_put64(s8)
    csr1_put32(g_csr1_sec_count_term)
    csr1_put32(0)
    csr1_put_bytes("TRST")
    csr1_put32(1)
    csr1_put64(o10)
    csr1_put64(s9)
    csr1_put32(g_csr1_sec_count_trst)
    csr1_put32(0)
    csr1_put_bytes("TYPE")
    csr1_put32(1)
    csr1_put64(o11)
    csr1_put64(s10)
    csr1_put32(g_csr1_sec_count_type)
    csr1_put32(0)
    csr1_put_bytes(g_csr1_sec_cert)
    csr1_put_zeros(p0)
    csr1_put_bytes(g_csr1_sec_ctxt)
    csr1_put_zeros(p1)
    csr1_put_bytes(g_csr1_sec_deps)
    csr1_put_zeros(p2)
    if g_csr1_has_diag != 0:
        csr1_put_bytes(g_csr1_sec_diag)
        csr1_put_zeros(pdiag)
    csr1_put_bytes(g_csr1_sec_meta)
    csr1_put_zeros(p3)
    csr1_put_bytes(g_csr1_sec_oblg)
    csr1_put_zeros(p4)
    csr1_put_bytes(g_csr1_sec_prov)
    csr1_put_zeros(p5)
    csr1_put_bytes(g_csr1_sec_strs)
    csr1_put_zeros(p6)
    csr1_put_bytes(g_csr1_sec_symb)
    csr1_put_zeros(p7)
    csr1_put_bytes(g_csr1_sec_term)
    csr1_put_zeros(p8)
    csr1_put_bytes(g_csr1_sec_trst)
    csr1_put_zeros(p9)
    csr1_put_bytes(g_csr1_sec_type)
    body := csr1_finish()
    digest := csr1_sha256(body)
    g_csr1_len = 0
    csr1_put_bytes("CSR1")
    csr1_put32(65536)
    csr1_put32(80)
    csr1_put32(nsec)
    csr1_put32(0)
    csr1_put32(0)
    csr1_put64(file_size)
    csr1_put64(80)
    csr1_put64(nsec * 32)
    csr1_put_bytes(digest)
    csr1_put_bytes(body)
    return csr1_finish()

fn csr1_str_prefix(s: string, p: string) -> int:
    if strlen(s) < strlen(p):
        return 0
    i: mut = 0
    loop:
        if i >= strlen(p):
            return 1
        if byteLoad(s, i) != byteLoad(p, i):
            return 0
        i = i + 1
    return 1

// PC rows (pc-selftest or proof-carrying certified rows) get an explicit TRST
// record naming the external finite-lattice checker. This is a trust source,
// not a kernel proof; kernel-checked certificates remain separate CERTs.
fn csr1_pc_row(i: int) -> int:
    if g_pc_trust_active == 0:
        return 0
    g := m4_vc_generator_name(i)
    if csr1_str_prefix(g, "pc-selftest") != 0:
        return 1
    if csr1_str_prefix(g, "proof-carrying") != 0:
        return 1
    if csr1_str_prefix(g, "pc-verify") != 0:
        return 1
    return 0

fn csr1_prepare_pc_trust():
    if g_pc_trust_active == 0 || g_spec_count == 0:
        return
    // A closed `true` bool leaf makes the trust proposition canonicalizable as
    // "b:1:bool"; it is the trust declaration's proposition, separate from the
    // obligation's own proposition term.
    payload := chr(1)
    g_pc_trust_term = csr1_term_leaf(0, csr1_t_bool(), payload)
    pd := csr1_hash_parts("CORE-CSR-PROP-1", "b:1:bool", "")
    // canon_prov(PROV[0]) exactly as docs/verifier/csr-format.md defines it.
    origin := m4_vc_origin(0)
    scope := m4_vc_scope(0)
    path := csr1_source_path(0)
    gen := m4_vc_generator_name(0)
    sdig := csr1_hash_parts("CORE-CSR-SOURCE-1", csr1_source_text_of(0), "")
    gdig := handleFromWord(decodeField(g_csr1_vc_graphdig, 0, signedLittleEndianField(8)))
    canon := "prov(" + intStr(origin) + "," + intStr(scope) + "," + path + "," + gen + "," + csr1_hex(sdig) + "," + intStr(spec_line(0)) + ":" + intStr(spec_col(0)) + "," + csr1_hex(gdig) + ")"
    pvd := csr1_hash_parts("CORE-CSR-PROV-1", canon, "")
    authority := "pc-finite-lattice-checker"
    version := "1"
    if strlen(g_pc_trust_policy) == 0:
        g_pc_trust_policy = "pc-selftest"
    policy := g_pc_trust_policy
    csr1_init()
    g_csr1_len = 0
    csr1_put_bytes("CORE-CSR-TRUST-1")
    csr1_put16(1)   // ExternalContract
    csr1_put_bytes(pd)
    csr1_put_bytes(pvd)
    csr1_put32(strlen(authority))
    csr1_put_bytes(authority)
    csr1_put32(strlen(version))
    csr1_put_bytes(version)
    csr1_put16(0)   // module scope
    csr1_put32(strlen(policy))
    csr1_put_bytes(policy)
    g_pc_trust_id = csr1_sha256(csr1_finish())

fn csr1_write(path: string) -> int:
    if strlen(path) == 0:
        return -1
    csr1_init()
    csr1_arrays_init()
    g_csr1_str_n = 0
    g_csr1_t_n = 0
    g_csr1_t_bool_id = -1
    g_csr1_t_int_id = -1
    g_csr1_t_nat_id = -1
    g_csr1_t_unit_id = -1
    g_csr1_term_len = 0
    g_csr1_term_n = 0
    g_csr1_mc_len = 0
    g_csr1_fn_n = 0
    g_csr1_dep_n = 0
    g_csr1_tr_ok = 1
    g_csr1_tr_reason = ""
    g_csr1_has_diag = 0
    g_csr1_sec_count_diag = 0
    m4_csr_append_obligations()
    csr1_collect_all()
    csr1_compute_module_id()
    csr1_compute_ids()
    csr1_build_fns()
    g_csr1_kernel_ok = 0
    g_csr1_kernel_build = ""
    k: mut = 0
    loop:
        if k >= g_spec_count:
            break
        encodeField(g_csr1_vc_kern, k * 8, 0, littleEndianField(8))
        k = k + 1
    // TERM + digests + proof candidates
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        root := csr1_enc_expr(spec_expr(i), i)
        encodeField(g_csr1_vc_term, i * 8, root, littleEndianField(8))
        pd := csr1_hash_parts("CORE-CSR-PROP-1", csr1_term_canon(root), "")
        cd := csr1_hash_parts("CORE-CSR-CTX-1", csr1_ctx_canon(i), "")
        gd := csr1_hash_parts("CORE-CSR-GRAPH-1", csr1_graph_text(i), "")
        encodeField(g_csr1_vc_pdig, i * 8, handleWordOf(pd), littleEndianField(8))
        encodeField(g_csr1_vc_cdig, i * 8, handleWordOf(cd), littleEndianField(8))
        encodeField(g_csr1_vc_graphdig, i * 8, handleWordOf(gd), littleEndianField(8))
        tr := csr1_kernel_translatable(i)
        encodeField(g_csr1_vc_ok, i * 8, tr, littleEndianField(8))
        encodeField(g_csr1_vc_proof, i * 8, handleWordOf(""), littleEndianField(8))
        encodeField(g_csr1_vc_ptext, i * 8, handleWordOf(""), littleEndianField(8))
        if tr == 1 && spec_status(i) == SPEC_ST_GREEN:
            proof := csr1_make_proof(spec_expr(i))
            ptext := csr1_make_proof_text(spec_expr(i))
            if strlen(proof) > 0 && strlen(ptext) > 0:
                encodeField(g_csr1_vc_proof, i * 8, handleWordOf(proof), littleEndianField(8))
                encodeField(g_csr1_vc_ptext, i * 8, handleWordOf(ptext), littleEndianField(8))
        i = i + 1
    csr1_prepare_pc_trust()
    // assumption digests + obligation ids
    i = 0
    loop:
        if i >= g_spec_count:
            break
        ids := alloc(8192)
        n: mut = 0
        if spec_kind(i) == 1:
            fnode := spec_fnode(i)
            j: mut = 0
            loop:
                if j >= i:
                    break
                if spec_kind(j) == 0 && spec_fnode(j) == fnode && spec_status(j) != SPEC_ST_RED:
                    encodeField(ids, n * 8, handleWordOf(handleFromWord(decodeField(g_csr1_vc_oblig, j * 8, signedLittleEndianField(8)))), littleEndianField(8))
                    n = n + 1
                j = j + 1
        if csr1_pc_row(i) != 0:
            encodeField(ids, n * 8, handleWordOf(g_pc_trust_id), littleEndianField(8))
            n = n + 1
        // insertion sort ids
        a: mut = 1
        loop:
            if a >= n:
                break
            b: mut = a
            loop:
                if b <= 0:
                    break
                x1 := handleFromWord(decodeField(ids, (b - 1) * 8, signedLittleEndianField(8)))
                x2 := handleFromWord(decodeField(ids, b * 8, signedLittleEndianField(8)))
                cmp: mut = 0
                q: mut = 0
                loop:
                    if q >= 32:
                        break
                    c1 := byteLoad(x1, q)
                    c2 := byteLoad(x2, q)
                    if c1 < c2:
                        cmp = -1
                        break
                    if c1 > c2:
                        cmp = 1
                        break
                    q = q + 1
                if cmp <= 0:
                    break
                encodeField(ids, (b - 1) * 8, handleWordOf(x2), littleEndianField(8))
                encodeField(ids, b * 8, handleWordOf(x1), littleEndianField(8))
                b = b - 1
            a = a + 1
        csr1_init()
        g_csr1_len = 0
        csr1_put_bytes("CORE-CSR-ASSUME-1")
        csr1_put32(n)
        q2: mut = 0
        loop:
            if q2 >= n:
                break
            csr1_put_bytes(handleFromWord(decodeField(ids, q2 * 8, signedLittleEndianField(8))))
            q2 = q2 + 1
        adig := csr1_sha256(csr1_finish())
        encodeField(g_csr1_vc_adig, i * 8, handleWordOf(adig), littleEndianField(8))
        g_csr1_len = 0
        csr1_put_bytes("CORE-CSR-VC-1")
        csr1_put_bytes(g_csr1_module_id)
        csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_graphdig, i * 8, signedLittleEndianField(8))))
        knd: mut = csr1_kind_of(i)
        ov := m4_vc_kind_override(i)
        if ov >= 0:
            knd = ov
        csr1_put16(knd)
        csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_pdig, i * 8, signedLittleEndianField(8))))
        csr1_put_bytes(handleFromWord(decodeField(g_csr1_vc_cdig, i * 8, signedLittleEndianField(8))))
        csr1_put32(n)
        q2 = 0
        loop:
            if q2 >= n:
                break
            csr1_put_bytes(handleFromWord(decodeField(ids, q2 * 8, signedLittleEndianField(8))))
            q2 = q2 + 1
        csr1_put32(0)
        csr1_put_zeros(32)
        csr1_put_bytes(g_csr1_vc_generator)
        encodeField(g_csr1_vc_oblig, i * 8, handleWordOf(csr1_sha256(csr1_finish())), littleEndianField(8))
        i = i + 1
    // kernel checks
    csr1_kernel_check(path)
    // results + cert index
    certn: mut = 0
    i = 0
    loop:
        if i >= g_spec_count:
            break
        tr := decodeField(g_csr1_vc_ok, i * 8, signedLittleEndianField(8))
        res: mut = 0
        enc: mut = 0
        if tr == 0:
            res = 3
            enc = 1
        else:
            if spec_status(i) == SPEC_ST_GREEN && decodeField(g_csr1_vc_kern, i * 8, signedLittleEndianField(8)) == 1:
                res = 1
            else:
                res = 0
        encodeField(g_csr1_vc_res, i * 8, res, littleEndianField(8))
        encodeField(g_csr1_vc_enc, i * 8, enc, littleEndianField(8))
        if res == 1:
            encodeField(g_csr1_vc_cert, i * 8, certn, littleEndianField(8))
            certn = certn + 1
        else:
            encodeField(g_csr1_vc_cert, i * 8, 4294967295, littleEndianField(8))
        i = i + 1
    // sections
    csr1_build_strs()
    csr1_build_meta()
    csr1_build_type()
    g_csr1_sec_term = substr(g_csr1_term, 0, g_csr1_term_len)
    g_csr1_sec_count_term = g_csr1_term_n
    csr1_build_ctxt()
    csr1_build_prov()
    csr1_build_symb()
    csr1_build_deps()
    csr1_build_diag()
    csr1_build_cert()
    csr1_build_oblg()
    csr1_build_trst()
    out := csr1_assemble()
    w := writeFile(path, out)
    if w < 0:
        return -1
    return 0
