// Parser: recursive descent with flat AST output

// Global state for parser (shared globals in globals.cr)
g_token_pos : int, mut

// Buffer for batch declaration overflow (a, b : int = 1, 2)
g_extra_lets : string, mut
g_extra_lets_cap : int, mut
g_extra_let_count : int, mut

// Struct literals: after an identifier, '{' always starts a struct literal.
// The old ambiguity flag was removed together with brace-delimited blocks.

fn alloc_node(kind: int, a: int, b: int, c: int, iv: int, tv: int, d: int, line: int, col: int) -> int:
    return ast_alloc(kind, a, b, c, iv, tv, d, line, col)

fn cur_tok() -> int:
    return g_token_pos
fn tok_k(p: int) -> int:
    return decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8))
fn tok_lx(p: int) -> string:
    return istr_get(decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8)))
fn tok_iv(p: int) -> int:
    return decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_INTVAL, signedLittleEndianField(8))
fn tok_ln(p: int) -> int:
    return decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_LINE, signedLittleEndianField(8))
fn tok_cl(p: int) -> int:
    return decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_COL, signedLittleEndianField(8))
fn tok_file(p: int) -> int:
    return decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_FILE, signedLittleEndianField(8))
fn tok_lo(p: int) -> int:
    return decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_LO, signedLittleEndianField(8))
fn tok_hi(p: int) -> int:
    return decodeField(g_tokens, p * ESZ_TOKEN + OFF_TK_HI, signedLittleEndianField(8))

fn advance_tok() -> int:
    t := cur_tok()
    if tok_k(t) != T_EOF:
        g_token_pos = t + 1
    return t

fn check(k: int) -> bool:
    if tok_k(cur_tok()) == k:
        return true
    else:
        return false

fn expect(k: int) -> int:
    t := cur_tok()
    if tok_k(t) == k:
        return advance_tok()
    return t

// Position semantics for region tails:
// - Expression position: declaration and assignment right-hand sides, return values,
//   arguments, indexes, parenthesized expressions, tuple and array elements, and
//   struct literal field values. The last item keeps its value.
// - Statement position: statements, function bodies, if/else bodies, and
//   loop/while/for bodies. A trailing bare expression is wrapped in EXPR_STMT.
//   Block-like tails (if, match, loop, while, for, unsafe) keep their value because
//   the block itself is the value.
g_want_value : int, mut

// Line boundaries after semicolons were removed:
// NEWLINE, DEDENT, and EOF end a line. DEDENT and EOF are not consumed here; the
// block production consumes them. A line also ends immediately after a DEDENT was
// consumed, because the lexer places the next line's first token after it. Without
// this rule, a declaration or expression ending in a region would be taken as
// having another token on the same line.
fn at_line_end() -> int:
    if g_token_pos > 0 && tok_k(g_token_pos - 1) == T_DEDENT:
        return 1
    k := tok_k(cur_tok())
    if k == T_NEWLINE || k == T_DEDENT || k == T_EOF:
        return 1
    return 0

fn skip_newlines():
    loop:
        if tok_k(cur_tok()) != T_NEWLINE:
            break
        advance_tok()

// Finish a statement or declaration at a line boundary. This keeps the strictness
// of the old expect(T_SEMI): two declarations on one line are rejected.
fn end_decl(pdiag: string):
    if at_line_end() == 0:
        add_error(pdiag, "expected end of line, got '" + tok_lx(cur_tok()) + "'")
    skip_newlines()

// Region head: T_COLON_BLOCK (a colon at end of line), then NEWLINE, then T_INDENT.
// The lexer emits NEWLINE before INDENT/DEDENT. An inline colon (T_COLON_DECL) is
// rejected here, which also catches a parameter type annotation broken across lines.
// Returns 1 after consuming T_INDENT, so the region has items. Returns 0 for an
// empty region: the next line is not deeper, so there is no INDENT and no item.
// Empty regions are valid. They are needed for `loop:` with no body and for
// `interface Empty:` with no methods. Only the zero-item case is accepted; an
// inline colon still fails, and indentation for non-empty regions is unchanged.
fn expect_region_head(pdiag: string)-> int:
    if tok_k(cur_tok()) == T_COLON_BLOCK:
        advance_tok()
    else:
        add_error(pdiag, "expected ':' to open a region, got '" + tok_lx(cur_tok()) + "'")
        return 0
    skip_newlines()
    if tok_k(cur_tok()) == T_INDENT:
        advance_tok()
        return 1
    return 0

// Close a region by consuming T_DEDENT. Any other token, including EOF, reports an
// error instead of being ignored.
fn close_region(pdiag: string):
    if tok_k(cur_tok()) == T_DEDENT:
        advance_tok()
    else:
        add_error(pdiag, "expected end of region (missing DEDENT)")

// Control-flow tails in a statement-position region keep the block value. Other
// tails are wrapped in EXPR_STMT. This list is semantic, not a copy of another
// implementation's kind names:
// - while is included because this parser creates EXPR_WHILE and the checker and
//   IR generator handle it. Wrapping it in EXPR_STMT would turn the tail into unit.
// - flow is not included because flow is a declaration modifier, not an expression
//   node. parse_primary has no T_FLOW branch.
// Do not add or remove entries just to match another frontend's list.
fn is_block_like(n: int) -> int:
    if n < 0:
        return 0
    k := ast_kind(n)
    if k == EXPR_IF || k == EXPR_MATCH || k == EXPR_LOOP || k == EXPR_WHILE || k == EXPR_FOR || k == EXPR_UNSAFE:
        return 1
    return 0

// Statement nodes inside a block: let, return, break, and continue.
fn is_stmt_node(n: int) -> int:
    if n < 0:
        return 1
    k := ast_kind(n)
    if k == EXPR_LET || k == EXPR_RETURN || k == EXPR_BREAK || k == EXPR_CONTINUE:
        return 1
    return 0

// --- Type parsing ---
fn parse_type() -> int:
    t := cur_tok()
    line := tok_lo(t)
    col := tok_hi(t)
    res: mut = 0
    // `[T; N]` is kept as an inline capacity hint, not a type constructor. Its
    // semantic uses are product types, sequence interfaces with a length
    // constraint, and length facts in the F11 graph. See
    // See the language surface narrowing design under docs/superpowers/specs,
    // section 1.
    if tok_k(t) == T_LBRACKET:
        advance_tok()
        inner := parse_type()
        if check(T_SEMI):
            advance_tok()
            sz := advance_tok()
            advance_tok()
            res = alloc_node(EXPR_ARRAY, inner, 0, 0, tok_iv(sz), 0, 0, line, col)
        else:
            advance_tok()
            // Slice type [T]
            res = alloc_node(EXPR_ARRAY, inner, 0, 0, 0, 0, 0, line, col)
    else if tok_k(t) == T_LPAREN:
        advance_tok()
        first_t := parse_type()
        if check(T_COMMA):
            // V6 tuple type `(A, B, ...)`: type members are positional. The node
            // uses the tuple-literal layout (a = first wrapper, b = count,
            // wrapper.a = member type node) so the checker can resolve TYP_TUPLE.
            tys : string, mut = alloc(8 * 8)
            cnt: mut = 0
            encodeField(tys, 0, first_t, littleEndianField(8))
            cnt = 1
            loop:
                if !check(T_COMMA):
                    break
                advance_tok()
                if cnt >= 8:
                    ncap := cnt * 2
                    nb := alloc(ncap * 8)
                    byteCopy(tys, 0, nb, 0, cnt * 8)
                    tys = nb
                encodeField(tys, cnt * 8, parse_type(), littleEndianField(8))
                cnt = cnt + 1
            advance_tok()  // ')'
            wrappers : string, mut = alloc(cnt * 8)
            i: mut = 0
            loop:
                if i >= cnt:
                    break
                tn := decodeField(tys, i * 8, signedLittleEndianField(8))
                ln: mut = line
                cl: mut = col
                if tn >= 0:
                    ln = ast_lo(tn)
                    cl = ast_hi(tn)
                wl := ast_alloc(EXPR_NONE, tn, 0, 0, 0, 0, 0, ln, cl)
                encodeField(wrappers, i * 8, wl, littleEndianField(8))
                i = i + 1
            res = alloc_node(EXPR_TUPLE, decodeField(wrappers, 0, signedLittleEndianField(8)), cnt, 0, 0, 0, 0, line, col)
        else:
            advance_tok()
            res = first_t
    else if tok_k(t) == T_AMPERSAND:
        advance_tok()
        is_mut: mut = 0
        if tok_k(cur_tok()) == T_MUT:
            is_mut = 1
            advance_tok()
        inner := parse_type()
        res = alloc_node(EXPR_REFTYPE, inner, 0, 0, is_mut, 0, 0, line, col)
    else if tok_k(t) == T_STAR:
        advance_tok()
        is_mut_ptr: mut = 0
        if tok_k(cur_tok()) == T_MUT:
            is_mut_ptr = 1
            advance_tok()
        inner := parse_type()
        res = alloc_node(EXPR_PTRTYPE, inner, 0, 0, is_mut_ptr, 0, 0, line, col)
    else if tok_k(t) == T_UNIT:
        advance_tok()
        res = alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, line, col)
    else if tok_k(t) == T_NEVER:
        // `never` is a keyword, so it has its own token branch and cannot be an
        // identifier. Its type code is TY_NEVER.
        advance_tok()
        res = alloc_node(0, 0, 0, 0, 0, TY_NEVER, 0, line, col)
    else if tok_k(t) == T_DYN:
        // `dyn` is a keyword with token kind T_DYN and type code TI_DYN.
        advance_tok()
        res = alloc_node(0, 0, 0, 0, 0, TI_DYN, 0, line, col)
    else if tok_k(t) == T_FN:
        // Function/graph signature: fn(T, ...) -> R. The return type is parsed
        // recursively, so `fn(int) -> fn(int) -> int` is right-associative.
        advance_tok()
        first: mut = -1
        prev: mut = -1
        pc: mut = 0
        if !check(T_LPAREN):
            check_error(EC_P_EXPECTED, "expected '(' after 'fn' in function type", line, col)
            return alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, line, col)
        advance_tok()
        if !check(T_RPAREN):
            loop:
                pt := parse_type()
                wrapper := alloc_node(EXPR_ARG, pt, -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                if first < 0:
                    first = wrapper
                if prev >= 0:
                    ast_set_b(prev, wrapper)
                prev = wrapper
                pc = pc + 1
                if !check(T_COMMA):
                    break
                advance_tok()
        advance_tok() // )
        if !check(T_ARROW):
            check_error(EC_P_EXPECTED, "expected '->' in function type", line, col)
            return alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, line, col)
        advance_tok()
        ret := parse_type()
        res = alloc_node(EXPR_FN_TYPE, first, pc, ret, 0, 0, 0, line, col)
    else if tok_k(t) == T_IDENT || tok_k(t) == T_SELF || tok_k(t) == T_UNDERSCORE:
        lex := tok_lx(t)
        advance_tok()
        if lex == "int":
            res = alloc_node(0, 0, 0, 0, 0, TY_INT, 0, line, col)
        // dex is the exact decimal type. The old float type name was removed.
        else if lex == "dex":
            res = alloc_node(0, 0, 0, 0, 0, TY_DEX, 0, line, col)
        else if lex == "bool":
            res = alloc_node(0, 0, 0, 0, 0, TY_BOOL, 0, line, col)
        else if lex == "string":
            res = alloc_node(0, 0, 0, 0, 0, TY_STRING, 0, line, col)
        else if lex == "char":
            res = alloc_node(0, 0, 0, 0, 0, TY_CHAR, 0, line, col)
        else:
            // V4 has no explicit generic application syntax. `Box[int]` is a
            // parse error; the type comes from the constructor/use instead.
            ni := str_intern(lex)
            res = alloc_node(EXPR_IDENT, 0, 0, 0, ni, 0, 0, line, col)
    else if tok_k(t) == T_LBRACE:
        check_error(EC_P_EXPECTED, "expected type after '->', got '{' — missing return type?", line, col)
        res = alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, line, col)
    else:
        check_error(EC_P_EXPECTED, "expected type after '->'", line, col)
        res = alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, line, col)
    // `T?` produces EXPR_OPTIONAL with the inner type node in slot a.
    // This shape does not depend on a registered Option name. It also represents
    // `T? = T union null` directly; an Option generic application would be an
    // opaque named atom to the type bridge. See test_optional.py.
    if check(T_QUESTION):
        advance_tok()
        res = alloc_node(EXPR_OPTIONAL, res, 0, 0, 0, 0, 0, line, col)
    return res

fn unpack_type(typ: int) -> int:
    if ast_kind(typ) == 0:
        return ast_type_val(typ)
    return 0

// Name key for an impl target. Named types already carry their name ni; a
// primitive target is stored as a base-type node (kind 0), so map its TY_* code
// back to the same interned name used by the method table.
fn impl_type_name_ni(typ: int) -> int:
    if typ < 0:
        return -1
    if ast_kind(typ) == EXPR_IDENT:
        return ast_int_val(typ)
    if ast_kind(typ) == 0:
        tv := ast_type_val(typ)
        if tv == TY_INT:
            return str_intern("int")
        if tv == TY_DEX:
            return str_intern("dex")
        if tv == TY_BOOL:
            return str_intern("bool")
        if tv == TY_STRING:
            return str_intern("string")
        if tv == TY_CHAR:
            return str_intern("char")
    return -1

// --- Expression parsing ---
fn prec(k: int) -> int:
    // `==>` belongs to the spec-expression layer (§13.4). Ordinary source keeps
    // rejecting it until the runtime semantics are implemented, so the parser
    // gate is explicit instead of accepting it everywhere.
    if k == T_IMPLIES:
        if g_spec_expr_mode != 0:
            return 0
        return -1
    if k == T_EQ:
        return 1
    if k == T_PLUS_EQ:
        return 1
    if k == T_MINUS_EQ:
        return 1
    if k == T_STAR_EQ:
        return 1
    if k == T_SLASH_EQ:
        return 1
    if k == T_PIPEPIPE:
        return 2
    if k == T_ANDAND:
        return 3
    if k == T_EQEQ || k == T_BANGEQ:
        return 4
    if k == T_LT || k == T_GT || k == T_LTEQ || k == T_GTEQ:
        return 5
    if k == T_PLUS || k == T_MINUS:
        return 6
    if k == T_STAR || k == T_SLASH || k == T_PERCENT:
        return 7
    if k == T_COMPOSE:
        return 1
    return -1

fn tok2op(k: int) -> int:
    if k == T_IMPLIES:
        return OP_IMPLIES
    if k == T_PLUS:
        return OP_ADD
    if k == T_MINUS:
        return OP_SUB
    if k == T_STAR:
        return OP_MUL
    if k == T_SLASH:
        return OP_DIV
    if k == T_PERCENT:
        return OP_MOD
    if k == T_EQEQ:
        return OP_EQ
    if k == T_BANGEQ:
        return OP_NE
    if k == T_LT:
        return OP_LT
    if k == T_GT:
        return OP_GT
    if k == T_LTEQ:
        return OP_LE
    if k == T_GTEQ:
        return OP_GE
    if k == T_ANDAND:
        return OP_AND
    if k == T_PIPEPIPE:
        return OP_OR
    return 0

// Array element in the legacy build path. V6 sequence spread keeps its
// `...expr` marker in a V6_SPREAD node; the checker consumes the element type
// and treats the literal as a dynamic-length sequence.
// Consume one literal key in a build-path `{...}` entry. Kept separate from
// the V6 parser helper so values use the build AST (EXPR_ARG chains) instead
// of the V6 list representation.
fn parse_brace_literal_key_legacy() -> int:
    t := cur_tok()
    k := tok_k(t)
    if k == T_STRING:
        advance_tok()
        return alloc_node(EXPR_STRING, 0, 0, 0, str_intern(tok_lx(t)), TY_STRING, 0, tok_lo(t), tok_hi(t))
    if k == T_INT:
        advance_tok()
        return alloc_node(EXPR_INT, 0, 0, 0, tok_iv(t), TY_INT, 0, tok_lo(t), tok_hi(t))
    if k == T_DEX:
        advance_tok()
        return alloc_node(EXPR_DEX, 0, 0, 0, tok_iv(t), TY_DEX, 0, tok_lo(t), tok_hi(t))
    if k == T_TRUE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 1, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    if k == T_FALSE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    check_error(EC_P_EXPECTED, "expected a literal key in a '{...}' relation, got '" + tok_lx(t) + "'", tok_ln(t), tok_cl(t))
    advance_tok()
    return -1

// Build-path `{...}` entries. Values and computed keys are parsed with the
// build expression parser so calls keep the EXPR_ARG contract that checker and
// IR generation already implement. Accepts both comma-separated and Layout
// (newline-separated) entries.
fn parse_brace_entries_legacy(pdiag: string)-> int:
    t := cur_tok()
    if tok_k(t) != T_LBRACE:
        check_error(EC_P_EXPECTED, "expected '{' to open a mapping/update relation", tok_ln(t), tok_cl(t))
        return v6_empty_list()
    advance_tok()
    cap: mut = 8
    vals : string, mut = alloc(cap * 8)
    cnt: mut = 0
    skip_newlines()
    loop:
        if tok_k(cur_tok()) == T_RBRACE || tok_k(cur_tok()) == T_EOF:
            break
        e: mut = -1
        et := cur_tok()
        if tok_k(cur_tok()) == T_DOTDOTDOT:
            advance_tok()
            g_want_value = 1
            val := parse_expr(pdiag)
            e = alloc_node(V6_DYN_SPREAD, val, 0, 0, 0, 0, 0, tok_ln(et), tok_cl(et))
        else if tok_k(cur_tok()) == T_LBRACKET:
            advance_tok()
            g_want_value = 1
            key := parse_expr(pdiag)
            if tok_k(cur_tok()) == T_RBRACKET:
                advance_tok()
            else:
                check_error(EC_P_EXPECTED, "expected ']' closing the computed key", tok_ln(cur_tok()), tok_cl(cur_tok()))
            if tok_k(cur_tok()) == T_COLON_DECL:
                advance_tok()
            else:
                check_error(EC_P_EXPECTED, "expected ':' after the computed key", tok_ln(cur_tok()), tok_cl(cur_tok()))
            g_want_value = 1
            val2 := parse_expr(pdiag)
            e = alloc_node(V6_DYN_COMPUTED, key, val2, 0, 0, 0, 0, tok_ln(et), tok_cl(et))
        else if tok_k(cur_tok()) == T_IDENT && tok_k(cur_tok() + 1) == T_COLON_DECL:
            fni := str_intern(tok_lx(cur_tok()))
            advance_tok()
            advance_tok()
            g_want_value = 1
            val3 := parse_expr(pdiag)
            e = alloc_node(V6_DYN_NAMED, val3, 0, 0, fni, 0, 0, tok_ln(et), tok_cl(et))
        else:
            key2 := parse_brace_literal_key_legacy()
            if tok_k(cur_tok()) == T_COLON_DECL:
                advance_tok()
            else:
                check_error(EC_P_EXPECTED, "expected ':' after the mapping key", tok_ln(cur_tok()), tok_cl(cur_tok()))
            g_want_value = 1
            val4 := parse_expr(pdiag)
            e = alloc_node(V6_DYN_STATIC, key2, val4, 0, 0, 0, 0, tok_ln(et), tok_cl(et))
        if cnt >= cap:
            ncap := cap * 2
            nv := alloc(ncap * 8)
            byteCopy(vals, 0, nv, 0, cap * 8)
            vals = nv
            cap = ncap
        encodeField(vals, cnt * 8, e, littleEndianField(8))
        cnt = cnt + 1
        if tok_k(cur_tok()) == T_COMMA:
            advance_tok()
        skip_newlines()
        if tok_k(cur_tok()) == T_RBRACE || tok_k(cur_tok()) == T_EOF:
            break
    if tok_k(cur_tok()) == T_RBRACE:
        advance_tok()
    else:
        check_error(EC_P_EXPECTED, "expected '}' closing the mapping/update relation", tok_ln(t), tok_cl(t))
    return v6_make_list(vals, cnt)

fn parse_seq_elem_legacy(pdiag: string)-> int:
    if g_v6_mode != 0 && check(T_DOTDOTDOT):
        t := advance_tok()
        want := g_want_value
        g_want_value = 1
        inner := parse_expr(pdiag)
        g_want_value = want
        return alloc_node(V6_SPREAD, inner, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    return parse_expr(pdiag)

fn parse_expr(pdiag: string)-> int:
    left: mut = parse_binary(pdiag, 0)
    if check(T_DOTDOT):
        t := advance_tok()
        right := parse_expr(pdiag)
        return alloc_node(EXPR_RANGE, left, right, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    return left

// V6 M3 spec-expression entry (§13.4). Quantifiers are recognized only here,
// so ordinary source still cannot introduce a proposition binder. `==>` is
// gated by g_spec_expr_mode inside prec(), which means this entry also covers
// implications nested after a quantifier body.
fn parse_spec_expr(pdiag: string)-> int:
    if tok_k(cur_tok()) == T_MATCH:
        return parse_spec_result_match(pdiag)
    if tok_k(cur_tok()) == T_IDENT && tok_k(cur_tok() + 1) == T_LPAREN:
        lex := tok_lx(cur_tok())
        if streq(lex, "forall") != 0:
            return parse_quantifier(pdiag, 0)
        if streq(lex, "exists") != 0:
            return parse_quantifier(pdiag, 1)
    return parse_expr(pdiag)

// old(expr): function-entry value in a postcondition. The node only records
// the inner expression; the checker rejects it outside #ensure (V08) because
// entry-value semantics do not exist in a precondition or loop annotation.
fn parse_old_expr(pdiag: string)-> int:
    t := advance_tok()      // old
    advance_tok()           // '('
    inner := parse_spec_expr(pdiag)
    if !check(T_RPAREN):
        check_error(EC_V_ANN_SYNTAX, "Expected ')' to close 'old('", tok_ln(t), tok_cl(t))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    advance_tok()           // ')'
    return alloc_node(EXPR_OLD, inner, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))

// `match result: | Ok(value) => P | Err(error) => Q` in #ensure (§13.1).
// The general match parser needs a multi-line region, while the spec form is
// inline inside `#ensure(...)`. This dedicated parser keeps the restricted
// completion-state shape: exactly one Ok and one Err arm, each with a binding.
fn parse_spec_result_match(pdiag: string)-> int:
    t := advance_tok()      // match
    if tok_k(cur_tok()) != T_IDENT || streq(tok_lx(cur_tok()), "result") == 0:
        check_error(EC_V_ANN_SYNTAX, "spec 'match' must be 'match result:'", tok_ln(t), tok_cl(t))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    advance_tok()           // result
    if !check(T_COLON_DECL) && !check(T_COLON_BLOCK):
        check_error(EC_V_ANN_SYNTAX, "Expected ':' after 'match result'", tok_ln(t), tok_cl(t))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    advance_tok()           // ':'
    ok_expr: mut = -1
    err_expr: mut = -1
    ok_ni: mut = -1
    err_ni: mut = -1
    seen: mut = 0
    loop:
        skip_newlines()
        if tok_k(cur_tok()) == T_RPAREN || tok_k(cur_tok()) == T_EOF:
            break
        if check(T_PIPE):
            advance_tok()
        if tok_k(cur_tok()) != T_IDENT:
            check_error(EC_V_ANN_SYNTAX, "Expected 'Ok(...)' or 'Err(...)' arm in result match", tok_ln(t), tok_cl(t))
            break
        arm := tok_lx(cur_tok())
        is_ok: mut = -1
        if streq(arm, "Ok") != 0:
            is_ok = 1
        else if streq(arm, "Err") != 0:
            is_ok = 0
        if is_ok < 0:
            check_error(EC_V_ANN_SYNTAX, "Unknown result-match arm '" + arm + "' (expected 'Ok' or 'Err')", tok_ln(t), tok_cl(t))
            break
        advance_tok()       // arm name
        if !check(T_LPAREN):
            check_error(EC_V_ANN_SYNTAX, "Expected '(' after result-match arm", tok_ln(t), tok_cl(t))
            break
        advance_tok()       // '('
        if tok_k(cur_tok()) != T_IDENT:
            check_error(EC_V_ANN_SYNTAX, "Expected a binding name in result-match arm", tok_ln(t), tok_cl(t))
            break
        bind_ni := str_intern(tok_lx(cur_tok()))
        advance_tok()
        if !check(T_RPAREN):
            check_error(EC_V_ANN_SYNTAX, "Expected ')' after result-match binding", tok_ln(t), tok_cl(t))
            break
        advance_tok()       // ')'
        if !check(T_FATARROW):
            check_error(EC_V_ANN_SYNTAX, "Expected '=>' in result-match arm", tok_ln(t), tok_cl(t))
            break
        advance_tok()       // '=>'
        saved_spec_mode := g_spec_expr_mode
        g_spec_expr_mode = 1
        body := parse_spec_expr(pdiag)
        g_spec_expr_mode = saved_spec_mode
        if is_ok != 0:
            if ok_expr >= 0:
                check_error(EC_V_ANN_SYNTAX, "Duplicate 'Ok' arm in result match", tok_ln(t), tok_cl(t))
            ok_expr = body
            ok_ni = bind_ni
            seen = seen + 1
        else:
            if err_expr >= 0:
                check_error(EC_V_ANN_SYNTAX, "Duplicate 'Err' arm in result match", tok_ln(t), tok_cl(t))
            err_expr = body
            err_ni = bind_ni
            seen = seen + 1
    if seen != 2 || ok_expr < 0 || err_expr < 0:
        check_error(EC_V_ANN_SYNTAX, "result match must have exactly one Ok and one Err arm", tok_ln(t), tok_cl(t))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    return alloc_node(EXPR_SPEC_MATCH, ok_expr, err_expr, ok_ni, err_ni, 0, 0, tok_lo(t), tok_hi(t))

// forall(name: Type): SpecExpr / exists(name: Type): SpecExpr.
// EXPR_QUANT: a = name ni, b = type node, c = body, int_val = 0 forall / 1 exists.
fn parse_quantifier(pdiag: string, kind: int)-> int:
    t := advance_tok()          // forall / exists
    advance_tok()               // '('
    if tok_k(cur_tok()) != T_IDENT:
        check_error(EC_V_ANN_SYNTAX, "Expected a bound name after quantifier", tok_ln(t), tok_cl(t))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    name_tok := advance_tok()
    name_ni := str_intern(tok_lx(name_tok))
    if !check(T_COLON_DECL):
        check_error(EC_V_ANN_SYNTAX, "Expected ':' after quantifier variable name", tok_ln(name_tok), tok_cl(name_tok))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    advance_tok()               // ':'
    ty := parse_type()
    if !check(T_RPAREN):
        check_error(EC_V_ANN_SYNTAX, "Expected ')' after quantifier variable type", tok_ln(t), tok_cl(t))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    advance_tok()               // ')'
    if !check(T_COLON_DECL) && !check(T_COLON_BLOCK):
        check_error(EC_V_ANN_SYNTAX, "Expected ':' before quantifier body", tok_ln(t), tok_cl(t))
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    advance_tok()               // ':'
    body := parse_spec_expr(pdiag)
    return alloc_node(EXPR_QUANT, name_ni, ty, body, kind, 0, 0, tok_lo(t), tok_hi(t))

fn parse_binary(pdiag: string, mp: int)-> int:
    left: mut = parse_unary(pdiag)
    // If the left expression is a block-ending construct (IF, BLOCK, etc.),
    // don't allow binary operators to extend past it. The next operator
    // belongs to a new expression, not the current one.
    // This prevents `if ... { } *p = 99` from parsing `*` as multiplication.
    lk := ast_kind(left)
    if lk == EXPR_IF || lk == EXPR_BLOCK || lk == EXPR_LOOP || lk == EXPR_WHILE || lk == EXPR_FOR:
        return left
    loop:
        t := cur_tok()
        k := tok_k(t)
        // Λ0 build path: inside a named relation literal, a bare `>` closes the
        // literal instead of acting as a comparison operator.
        if g_v6_mode != 0 && g_v6_gt_depth > 0 && k == T_GT:
            break
        p := prec(k)
        if p < mp:
            break
        advance_tok()
        if p == 1:
            // Assignment and compound-assignment right-hand sides are expression
            // positions. A region tail after `=` keeps its value; see g_want_value.
            g_want_value = 1
        // `==>` is right-associative (§13.4): A ==> B ==> C parses as
        // A ==> (B ==> C). It is the only operator at precedence 0.
        right: mut = -1
        if p == 0:
            right = parse_binary(pdiag, 0)
        else:
            right = parse_binary(pdiag, p + 1)
        op := tok2op(k)
        // Compound assignment: +=, -=, *=, and /= become a = a op b
        if k == T_PLUS_EQ:
            left = alloc_node(EXPR_ASSIGN, left, alloc_node(EXPR_BINARY, left, right, OP_ADD, 0, 0, 0, tok_lo(t), tok_hi(t)), 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        else if k == T_MINUS_EQ:
            left = alloc_node(EXPR_ASSIGN, left, alloc_node(EXPR_BINARY, left, right, OP_SUB, 0, 0, 0, tok_lo(t), tok_hi(t)), 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        else if k == T_STAR_EQ:
            left = alloc_node(EXPR_ASSIGN, left, alloc_node(EXPR_BINARY, left, right, OP_MUL, 0, 0, 0, tok_lo(t), tok_hi(t)), 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        else if k == T_SLASH_EQ:
            left = alloc_node(EXPR_ASSIGN, left, alloc_node(EXPR_BINARY, left, right, OP_DIV, 0, 0, 0, tok_lo(t), tok_hi(t)), 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        // Convert assignment to EXPR_ASSIGN
        else if k == T_EQ:
            left = alloc_node(EXPR_ASSIGN, left, right, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        else if k == T_COMPOSE:
            left = alloc_node(EXPR_COMPOSE, left, right, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        else:
            left = alloc_node(EXPR_BINARY, left, right, op, 0, 0, 0, tok_lo(t), tok_hi(t))
    return left

fn parse_unary(pdiag: string)-> int:
    t := cur_tok()
    // `old(expr)` is a spec-layer primary, so it can be an operand of a larger
    // proposition (`old(a) == a`). Quantifiers are not primaries; they wrap the
    // rest of the spec expression at parse_spec_expr.
    if g_spec_expr_mode != 0 && tok_k(t) == T_IDENT && streq(tok_lx(t), "old") != 0 && tok_k(t + 1) == T_LPAREN:
        return parse_old_expr(pdiag)
    if tok_k(t) == T_MINUS:
        advance_tok()
        op := parse_unary(pdiag)
        return alloc_node(EXPR_UNARY, op, 0, UOP_NEG, 0, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_AMPERSAND:
        advance_tok()
        is_mut: mut = 0
        if tok_k(cur_tok()) == T_MUT:
            is_mut = 1
            advance_tok()
        op := parse_unary(pdiag)
        return alloc_node(EXPR_UNARY, op, 0, UOP_REF, is_mut, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_BANG:
        advance_tok()
        op := parse_unary(pdiag)
        return alloc_node(EXPR_UNARY, op, 0, UOP_NOT, 0, 0, 0, tok_lo(t), tok_hi(t))
    // `move` is an ordinary identifier. `move x` fails name resolution. The
    // keyword and its AST node were removed on 2026-10-24.
    if tok_k(t) == T_STAR:
        advance_tok()
        op := parse_unary(pdiag)
        return alloc_node(EXPR_UNARY, op, 0, UOP_DEREF, 0, 0, 0, tok_lo(t), tok_hi(t))
    node: mut = parse_postfix(pdiag)
    // `expr cast Type`. The V3 `cast<T>(expr)` form was removed: V4 rejects
    // `<T>` and the two spellings produced the same EXPR_AS node.
    loop:
        if check(T_CAST):
            legacy_forbid("'cast' is v4 syntax; declare a typed binding or use the V6 conversion form", cur_tok())
            advance_tok()
            typ := parse_type()
            node = alloc_node(EXPR_AS, node, typ, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        else:
            break
    return node

fn parse_postfix(pdiag: string)-> int:
    node: mut = parse_primary(pdiag)
    loop:
        t := cur_tok()
        if tok_k(t) == T_LPAREN:
            advance_tok()
            af: mut = -1
            ac: mut = 0
            if !check(T_RPAREN):
                // Wrap each argument in EXPR_ARG(a=expr, b=next_arg) linked list
                g_want_value = 1   // 实参 = 表达式位
                first_expr := parse_expr(pdiag)
                af = alloc_node(EXPR_ARG, first_expr, -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                ac = 1
                prev_arg: mut = af
                loop:
                    if !check(T_COMMA):
                        break
                    advance_tok()
                    g_want_value = 1
                    next_expr := parse_expr(pdiag)
                    new_arg := alloc_node(EXPR_ARG, next_expr, -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                    ast_set_b(prev_arg, new_arg)
                    prev_arg = new_arg
                    ac = ac + 1
            advance_tok()
            // Check if this is an enum constructor
            // Cases: Some(42) or Option::Some(42)
            is_enum_con: mut = 0
            name_idx: mut = -1
            if ast_kind(node) == EXPR_IDENT:
                name_idx = ast_int_val(node)
            else if ast_kind(node) == EXPR_FIELD && ast_data(node) != 0:
                // Path access Option::Some produces EXPR_FIELD(Option, Some, data=1)
                name_idx = ast_int_val(node)
            if name_idx >= 0:
                name := istr_get(name_idx)
                c := get_char(name, 0)
                if strcmp(c, "A") >= 0 && strcmp(c, "Z") <= 0:
                    is_enum_con = 1
            if is_enum_con == 1:
                // A qualified payload spelling `Enum::Variant(args)` arrives here
                // as EXPR_FIELD(Enum, Variant, data=1). Keep the qualifier in
                // int_val (+1 so 0 = unqualified); without it two enums that
                // declare the same variant name (InputResult::ProjectDirectory
                // vs WorkspaceInput::ProjectDirectory) resolve to whichever
                // variant symbol was registered last.
                con_qual: mut = 0
                if ast_kind(node) == EXPR_FIELD && ast_data(node) != 0:
                    qobj := ast_a(node)
                    if ast_kind(qobj) == EXPR_IDENT:
                        con_qual = ast_int_val(qobj) + 1
                node = alloc_node(EXPR_ENUM_CONSTRUCTOR, name_idx, af, ac, con_qual, 0, 0, tok_lo(t), tok_hi(t))
            else:
                call_func: mut = node
                call_flags: mut = 0
                // @inline(fn)(args) is a hinted call, not a call through the
                // value returned by @inline(fn).
                if ast_kind(node) == EXPR_CALL && ast_c(node) == 1:
                    wrapper := ast_a(node)
                    wrapper_arg := ast_b(node)
                    if ast_kind(wrapper) == EXPR_AT && wrapper_arg >= 0:
                        wrapper_name := istr_get(ast_a(wrapper))
                        if streq(wrapper_name, "inline") != 0:
                            call_func = ast_a(wrapper_arg)
                            call_flags = CALL_FLAG_INLINE
                node = alloc_node(EXPR_CALL, call_func, af, ac, 0, call_flags, -1, tok_lo(t), tok_hi(t))
            next
        if tok_k(t) == T_DOT && g_v6_mode != 0 && v6_tok_k_at(g_token_pos + 1) == T_LBRACE:
            // V6 relation projection `u.{name, age}`. Build a V6_PROJECTION
            // node; the checker validates the selected members and keeps the
            // projected relation identity.
            t2 := t
            advance_tok()
            advance_tok()
            v6_items_save()
            v6_items_begin()
            if tok_k(cur_tok()) != T_RBRACE:
                loop:
                    if g_v6_panic != 0:
                        break
                    fni := v6_expect_name_ni("projection field")
                    if g_v6_panic != 0:
                        break
                    v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, fni, TY_STRING, 0, tok_ln(t2), tok_cl(t2)))
                    if tok_k(cur_tok()) != T_COMMA:
                        break
                    advance_tok()
                    if tok_k(cur_tok()) == T_RBRACE:
                        break
            fields := v6_make_list(g_v6_items, g_v6_items_count)
            v6_items_restore()
            if g_v6_panic != 0:
                return -1
            if tok_k(cur_tok()) == T_RBRACE:
                advance_tok()
            else:
                check_error(EC_P_EXPECTED, "expected '}' closing the projection", tok_ln(cur_tok()), tok_cl(cur_tok()))
            node = alloc_node(V6_PROJECTION, node, fields, 0, 0, 0, 0, tok_ln(t2), tok_cl(t2))
            next
        if tok_k(t) == T_DOTDOTDOT && g_v6_mode != 0 && v6_tok_k_at(g_token_pos + 1) == T_LBRACE:
            // V6 relation update `base... { ... }`.
            t3 := t
            advance_tok()
            want := g_want_value
            entries := parse_brace_entries_legacy(pdiag)
            g_want_value = want
            node = alloc_node(V6_RELATION_UPDATE, node, entries, 0, 0, 0, 0, tok_ln(t3), tok_cl(t3))
            next
        if tok_k(t) == T_DOT:
            advance_tok()
            f := advance_tok()
            ni := str_intern(tok_lx(f))
            // type_val: for numeric field names, stores index+1 (0 means struct field)
            tv: mut = 0
            if tok_k(f) == T_INT:
                tv = tok_iv(f) + 1  // +1 so default 0 means struct field
            node = alloc_node(EXPR_FIELD, node, 0, 0, ni, tv, 0, tok_lo(t), tok_hi(t))
            next
        if tok_k(t) == T_PATHSEP:
            advance_tok()
            f := advance_tok()
            ni := str_intern(tok_lx(f))
            // V6 qualified variant `Color::Red` (no payload) is the same value
            // as the relative `Red`: build the enum-constructor node directly.
            // The legacy path would otherwise build a module field access and
            // later layout/IR lowering would treat the enum as a record.
            // With a payload call, leave the field form so the `(` postfix can
            // attach the constructor arguments and reuse the existing
            // constructor lowering; the bare form becomes the constructor node.
            if g_v6_mode != 0 && tok_k(cur_tok()) != T_LPAREN && ast_kind(node) == EXPR_IDENT && v6_enum_has_variant(ast_int_val(node), ni) != 0:
                // Keep the qualifier in int_val (+1 so 0 = unqualified) so the
                // checker can disambiguate a variant name declared by several
                // enums (e.g. InputResult::ProjectDirectory vs
                // WorkspaceInput::ProjectDirectory). The constructor name stays
                // unqualified because IR_MAKE_ENUM's tag is this name index.
                node = alloc_node(EXPR_ENUM_CONSTRUCTOR, ni, -1, 0, ast_int_val(node) + 1, 0, 0, tok_lo(t), tok_hi(t))
            else:
                node = alloc_node(EXPR_FIELD, node, 0, 0, ni, 0, 1, tok_lo(t), tok_hi(t))
            next
        if tok_k(t) == T_LBRACKET:
            advance_tok()
            g_want_value = 1   // 下标 = 表达式位
            idx := parse_expr(pdiag)
            advance_tok()
            node = alloc_node(EXPR_INDEX, node, idx, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            next
        if tok_k(t) == T_QUESTION:
            advance_tok()
            node = alloc_node(EXPR_TRY, node, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            next
        break
    return node

fn is_upper_first(s: string) -> bool:
    c := get_char(s, 0)
    if strcmp(c, "A") >= 0 && strcmp(c, "Z") <= 0:
        return true
    return false

// V6 qualified enum variant (`Color::Red`): true when `enum_ni` names a
// declared enum and `variant_ni` is one of its variants.
fn v6_enum_has_variant(enum_ni: int, variant_ni: int) -> int:
    i: mut = 0
    loop:
        if i >= g_enum_count:
            return 0
        if ei_name(i) == enum_ni:
            v: mut = 0
            loop:
                if v >= ei_variant_count(i):
                    return 0
                if ei_variant_name(i, v) == variant_ni:
                    return 1
                v = v + 1
        i = i + 1

// String interpolation expansion. The lexer splits a literal containing `${...}`
// into parts. A part is T_STRING (literal text) or T_INTERP (hole; the lexeme is the
// hole text). The iv field is filled by the lexer:
//   +1: the part belongs to an interpolated literal
//   +2: another part follows
//   4: the hole is closed (T_INTERP only)
// Addition is used instead of bit operations because the bootstrap backend does not
// support `|` or `&`. parser joins parts of the same literal only; adjacent bare
// strings still fail. A literal without holes has iv=0, one part, and the same node
// shape as before. Hole expressions are parsed at the end of parse_all, after the
// token stream is no longer needed.
fn parse_interp_run() -> int:
    t: mut = cur_tok()
    left: mut = -1
    loop:
        k := tok_k(t)
        if k != T_STRING && k != T_INTERP:
            break
        iv := tok_iv(t)
        part: mut = -1
        if k == T_INTERP:
            txt := tok_lx(t)
            if iv < 4:
                check_error(EC_P_INTERP_UNCLOSED, "unclosed string interpolation: '\${' has no matching '}'", tok_ln(t), tok_cl(t))
            else if strlen(txt) == 0:
                check_error(EC_P_INTERP_UNCLOSED, "empty string interpolation: '\${}'", tok_ln(t), tok_cl(t))
            part = alloc_node(EXPR_INTERP_HOLE, 0, 0, 0, 0, 0, str_intern(txt), tok_lo(t), tok_hi(t))
        else:
            part = alloc_node(EXPR_STRING, 0, 0, 0, str_intern(tok_lx(t)), TY_STRING, 0, tok_lo(t), tok_hi(t))
        if left < 0:
            left = part
        else:
            left = alloc_node(EXPR_BINARY, left, part, OP_ADD, 0, 0, 0, tok_lo(t), tok_hi(t))
        advance_tok()
        if (iv % 4) < 2:
            break
        t = cur_tok()
    return left

// 洞表达式统一解析（parse_all 末尾调用）：线性扫本文件新建 AST，遇 EXPR_INTERP_HOLE 即把
// Re-tokenize the hole text in the data slot, parse it as an expression, and write
// the result to slot a. This must run after the token stream is no longer needed,
// because it overwrites g_tokens.
// 洞内嵌套插值产生的新 HOLE 节点由本循环自然覆盖（上界 g_ast_count 随扫描增长）。
fn interp_parse_holes(pdiag: string):
    i: mut = 0
    loop:
        if i >= g_ast_count:
            break
        if ast_kind(i) == EXPR_INTERP_HOLE:
            txt := istr_get(ast_data(i))
            if strlen(txt) > 0:
                // This is the only reentry point in the parser. A hole is a small
                // expression cut from the source and has no layout context, so
                // layout emission is bypassed explicitly. Otherwise the hole
                // would invent indentation state and overwrite the outer stack.
                // Nested interpolation reenters recursively. The bypass is an
                // explicit argument so the call site shows the rule.
                g_layout_bypass = 1
                outer_file := g_source_file
                tokenize_source(pdiag, txt, g_layout_bypass)
                g_source_file = outer_file
                g_layout_bypass = 0
                g_token_pos = 0
                ast_set_a(i, parse_expr(pdiag))
                tk2 := cur_tok()                     // Do not write `if tok_k(cur_tok()) != T_EOF {` here. That shape would
                // collide with the top-level fallback
                if tok_k(tk2) != T_EOF:
                    //   突变锚点（tests/harness/test_criteria_mutations.py M9）撞形
                    check_error(EC_P_INTERP_UNCLOSED, "trailing tokens in string interpolation hole", ast_line(i), ast_col(i))
        i = i + 1

// `fn.name` graph reference or `fn(params) => expr` / `fn(params) -> T: block`
// anonymous graph. These are compile-time graph expressions: they become hidden
// functions and are called directly. They are not runtime function values.
fn parse_fn_value(pdiag: string)-> int:
    t := advance_tok() // fn
    if check(T_DOT):
        advance_tok()
        nt := cur_tok()
        if tok_k(nt) != T_IDENT:
            add_error(pdiag, "expected function name after 'fn.'")
            return alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, tok_lo(t), tok_hi(t))
        advance_tok()
        return alloc_node(EXPR_FNREF, 0, 0, 0, str_intern(tok_lx(nt)), 0, 0, tok_lo(t), tok_hi(t))
    if !check(T_LPAREN):
        add_error(pdiag, "expected '.' or '(' after 'fn' in expression")
        return alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, tok_lo(t), tok_hi(t))
    advance_tok() // (
    first: mut = -1
    pc: mut = 0
    if !check(T_RPAREN):
        loop:
            pt := cur_tok()
            if tok_k(pt) != T_IDENT && tok_k(pt) != T_UNDERSCORE:
                add_error(pdiag, "expected lambda parameter name")
                break
            advance_tok()
            pni := str_intern(tok_lx(pt))
            typ: mut = -1
            if check(T_COLON_DECL):
                advance_tok()
                typ = parse_type()
            pnode := alloc_node(EXPR_PARAM, pni, 0, 0, 0, unpack_type(typ), typ, tok_lo(pt), tok_hi(pt))
            if first < 0:
                first = pnode
            pc = pc + 1
            if !check(T_COMMA):
                break
            advance_tok()
    advance_tok() // )
    body: mut = -1
    ret_node: mut = -1
    if check(T_FATARROW):
        advance_tok()
        want := g_want_value
        g_want_value = 1
        body = parse_expr(pdiag)
        g_want_value = want
    else if check(T_ARROW):
        advance_tok()
        ret_node = parse_type()
        body = parse_block(pdiag)
    else if check(T_COLON_BLOCK) || check(T_COLON_DECL):
        // V6 single-expression lambda body: `fn(x: int): x * factor`.
        // Multi-line colon layouts stay with the explicit block/return form.
        advance_tok()
        nk := tok_k(cur_tok())
        if nk == T_NEWLINE || nk == T_INDENT || nk == T_DEDENT || nk == T_EOF:
            add_error(pdiag, "expected a single-expression lambda body after ':'")
        else:
            want := g_want_value
            g_want_value = 1
            body = parse_expr(pdiag)
            g_want_value = want
    else:
        add_error(pdiag, "expected '=>' or '->' after lambda parameters")
        body = alloc_node(EXPR_BLOCK, g_block_stmt_count, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    return alloc_node(EXPR_LAMBDA, first, pc, body, 0, 0, ret_node, tok_lo(t), tok_hi(t))

fn parse_primary(pdiag: string)-> int:
    t := cur_tok()
    if g_v6_mode != 0:
        sx := sx_try_expand()
        if sx >= 0:
            return sx
    if tok_k(t) == T_INT:
        if g_legacy_mode == 0:
            lx := tok_lx(t)
            if strlen(lx) >= 2:
                if byteLoad(lx, 0) == 48:
                    p2 := byteLoad(lx, 1)
                    if p2 == 120 || p2 == 88 || p2 == 111 || p2 == 79 || p2 == 98 || p2 == 66:
                        legacy_forbid("base-prefixed integer literals are v4 syntax; use a decimal literal", t)
        advance_tok()
        return alloc_node(EXPR_INT, 0, 0, 0, tok_iv(t), TY_INT, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_BIGINT:
        advance_tok()
        tl := decodeField(g_tokens, t * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8))
        return alloc_node(EXPR_BIGINT, tl, 0, 0, 0, TY_INT, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_DEX:
        advance_tok()
        // Node fields: a = binary64 bit pattern, restored from the numeric text in
        // the token lexeme; int_val = fixed-point scaled integer (the exact default
        // path). Width suffixes were removed, so the data slot is always 0.
        bits : int, mut = 0
        tl := decodeField(g_tokens, t * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8))   // 词素串下标（-1 = 无）
        if tl >= 0:
            bits = str_to_f64_bits(istr_get(tl))
        return alloc_node(EXPR_DEX, bits, 0, 0, tok_iv(t), TY_DEX, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_STRING || tok_k(t) == T_INTERP:
        return parse_interp_run()
    if tok_k(t) == T_TRUE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 1, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_FALSE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_NONE:
        // `none` is a keyword for the empty optional value. The canonical variant
        // name is still `None`, because desugar, checker, and ty_shadow compare the
        // label `None`, so this maps to that name. `None` with a capital N is an
        // ordinary identifier now; using it as a value reports an undefined name.
        advance_tok()
        return alloc_node(EXPR_ENUM_CONSTRUCTOR, str_intern("None"), -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if g_v6_mode != 0 && tok_k(t) == T_LT:
        // V6 named relation literal `<f: v, ...>`: lower to the legacy struct
        // literal shape, resolving the record by its field-name set.
        rel := v6_parse_relation_lit_legacy(pdiag)
        if g_v6_panic != 0:
            return -1
        sname: mut = v6_struct_name_for_relation(rel)
        // Unresolved at parse time (no match or two matches sharing the field
        // set): defer to the checker. It resolves from the expected type
        // (M1-B1) or reports the ambiguity (TG03). Field-level validation
        // (TS01/TS02/TS04) happens once the target record is known.
        if sname < 0:
            sname = v6_rel_pending_ni()
        lst := ast_a(rel)
        n := v6_list_count(lst)
        ff: mut = -1
        i: mut = 0
        loop:
            if i >= n:
                break
            pair := v6_list_at(lst, i)
            vnode := ast_a(pair)
            ln: mut = tok_lo(t)
            cl: mut = tok_hi(t)
            if vnode >= 0:
                ln = ast_lo(vnode)
                cl = ast_hi(vnode)
            wl := alloc_node(EXPR_NONE, vnode, ast_int_val(pair), 0, 0, 0, 0, ln, cl)
            if i == 0:
                ff = wl
            i = i + 1
        return alloc_node(EXPR_STRUCT, sname, ff, n, -1, 0, 0, tok_lo(t), tok_hi(t))
    // `Some` is no longer a keyword. `Some(x)` reaches the parse_postfix rule:
    // identifier + `(` + uppercase first letter -> EXPR_ENUM_CONSTRUCTOR, with
    // arguments in an EXPR_ARG list. A bare `Some` is an EXPR_IDENT.
    // M4 batch 2: `@comptime:` block in statement/expression position. The body
    // is a normal EXPR_BLOCK; the checker executes it at compile time.
    // The build path does not short-circuit `&&`, so each lookahead is guarded
    // by a nested condition instead of a conjunction.
    if tok_k(t) == T_AT:
        if g_v6_mode != 0:
            if v6_tok_k_at(g_token_pos + 1) == T_IDENT:
                if streq(tok_lx(g_token_pos + 1), "comptime") != 0:
                    n2 := v6_tok_k_at(g_token_pos + 2)
                    if n2 == T_COLON_BLOCK || n2 == T_COLON_DECL:
                        advance_tok()   // @
                        advance_tok()   // comptime
                        g_comptime_region_depth = g_comptime_region_depth + 1
                        body := parse_region_or_single(pdiag, g_want_value)
                        g_comptime_region_depth = g_comptime_region_depth - 1
                        return alloc_node(EXPR_COMPTIME_BLOCK, body, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_AT:
        advance_tok()
        if tok_k(cur_tok()) == T_IDENT:
            name_ni := str_intern(tok_lx(cur_tok()))
            advance_tok()
            // args_node = -1 means no args; parse_postfix will handle (args) as EXPR_CALL
            return alloc_node(EXPR_AT, name_ni, -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        add_error(pdiag, "expected identifier after @")
        return alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_FN:
        return parse_fn_value(pdiag)
    if tok_k(t) == T_IDENT || tok_k(t) == T_SELF || tok_k(t) == T_UNDERSCORE:
        advance_tok()
        name: mut = tok_lx(t)
        // V6 接收者拼写 `this`：内部符号/IR 约定仍是 `self`。
        if g_v6_mode != 0 && streq(name, "this") != 0:
            name = "self"
        ni := str_intern(name)
        // V6 error-exit form `Err <expr>` (§11.1). Lowered to the same
        // constructor shape as other enum constructions; the checker types it
        // as `never` so an `-> int` function may return it on the error path.
        if g_v6_mode != 0 && streq(name, "Err") != 0:
            g_want_value = 1
            operand := parse_expr(pdiag)
            g_want_value = 0
            arga := alloc_node(EXPR_ARG, operand, -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            return alloc_node(EXPR_ENUM_CONSTRUCTOR, str_intern("Err"), arga, 1, 0, 0, 0, tok_lo(t), tok_hi(t))
        // Braces are not block delimiters, so `Name {` always starts a struct
        // literal. No lookahead resolver or ambiguity flag is needed.
        if check(T_LBRACE):
            legacy_forbid("struct literals are v4 syntax; use '<field: value>'", t)
            advance_tok()
            // EXPR_STRUCT layout: a = type name index, b = first wrapper, c = field
            // count. Wrappers are contiguous in g_ast: kind EXPR_NONE and wrapper.a
            // is the field value node. A field value subtree is not contiguous, so
            // parse in two passes: parse all values, then build the wrappers.
            // wrapper.b stores the field name index, or -1 when absent. Without it,
            // fields would bind by declaration order and a reordered literal would
            // read the wrong value.
            cap: mut = 8
            vals : string, mut = alloc(cap * 8)
            names : string, mut = alloc(cap * 8)
            fc: mut = 0
            loop:
                // EOF guard: this loop otherwise stops only at '}', and advance_tok
                // does nothing at EOF. After the parser loses sync, the loop would
                // allocate nodes until memory is exhausted. All six loops in this
                // family exit on EOF.
                if check(T_RBRACE) || check(T_EOF):
                    break
                ft := advance_tok()
                fni := str_intern(tok_lx(ft))
                // Struct literal fields use '=' only. A ':' separator reports P030.
                // Accepting both forms would hide the difference between a field and
                // a type annotation.
                if check(T_EQ):
                    advance_tok()
                else:
                    check_error(EC_P_STRUCT_LIT_SEP, "struct literal field separator must be '=' (':' is not valid in v4)", tok_ln(cur_tok()), tok_cl(cur_tok()))
                if fc >= cap:
                    ncap := cap * 2
                    nv := alloc(ncap * 8)
                    byteCopy(vals, 0, nv, 0, cap * 8)
                    vals = nv
                    nn := alloc(ncap * 8)
                    byteCopy(names, 0, nn, 0, cap * 8)
                    names = nn
                    cap = ncap
                g_want_value = 1                 // 字段值 = 表达式位
                encodeField(vals, fc * 8, parse_expr(pdiag), littleEndianField(8))  // 字段值（子树自占若干槽）
                encodeField(names, fc * 8, fni, littleEndianField(8))          // field name index (name binding)
                fc = fc + 1
                if check(T_COMMA):
                    advance_tok()
            advance_tok()
            ff: mut = -1
            fi2: mut = 0
            loop:
                if fi2 >= fc:
                    break
                vn := decodeField(vals, fi2 * 8, signedLittleEndianField(8))
                ln: mut = tok_lo(t)
                cl: mut = tok_hi(t)
                if vn >= 0:
                    ln = ast_lo(vn)
                    cl = ast_hi(vn)
                wl := ast_alloc(EXPR_NONE, vn, decodeField(names, fi2 * 8, signedLittleEndianField(8)), 0, 0, 0, 0, ln, cl)
                if fi2 == 0:
                    ff = wl
                fi2 = fi2 + 1
            return alloc_node(EXPR_STRUCT, ni, ff, fc, -1, 0, 0, tok_lo(t), tok_hi(t))
        return alloc_node(EXPR_IDENT, 0, 0, 0, ni, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_LPAREN:
        advance_tok()
        g_want_value = 1   // 括号内 = 表达式位
        e: mut = -1
        if g_spec_expr_mode != 0:
            e = parse_spec_expr(pdiag)
        else:
            e = parse_expr(pdiag)
        if check(T_COMMA):
            // Tuple: (e1, e2, ...)
            // EXPR_TUPLE layout: a = first wrapper, b = element count. Wrappers are
            // contiguous; each wrapper is kind EXPR_NONE with wrapper.a pointing to
            // the element value. Composite values occupy several nodes, so parse all
            // values first, then build the contiguous wrappers.
            cap: mut = 8
            vals : string, mut = alloc(cap * 8)
            encodeField(vals, 0, e, littleEndianField(8))
            ec: mut = 1
            loop:
                advance_tok()  // consume comma
                if ec >= cap:
                    ncap := cap * 2
                    nv := alloc(ncap * 8)
                    byteCopy(vals, 0, nv, 0, cap * 8)
                    vals = nv
                    cap = ncap
                g_want_value = 1                 // 元组元素 = 表达式位
                if g_spec_expr_mode != 0:
                    encodeField(vals, ec * 8, parse_spec_expr(pdiag), littleEndianField(8))
                else:
                    encodeField(vals, ec * 8, parse_expr(pdiag), littleEndianField(8))  // 元素值（子树自占若干槽）
                ec = ec + 1
                if !check(T_COMMA):
                    break
            advance_tok()  // consume )
            ef: mut = -1
            ei: mut = 0
            loop:
                if ei >= ec:
                    break
                vn := decodeField(vals, ei * 8, signedLittleEndianField(8))
                ln: mut = tok_lo(t)
                cl: mut = tok_hi(t)
                if vn >= 0:
                    ln = ast_lo(vn)
                    cl = ast_hi(vn)
                wl := ast_alloc(EXPR_NONE, vn, 0, 0, 0, 0, 0, ln, cl)
                if ei == 0:
                    ef = wl
                ei = ei + 1
            return alloc_node(EXPR_TUPLE, ef, ec, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        advance_tok()
        return e
    if tok_k(t) == T_CHAR:
        advance_tok()
        return alloc_node(EXPR_CHAR, 0, 0, 0, str_intern(tok_lx(t)), TY_CHAR, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_LBRACE:
        // V6 dynamic key/value relation `{...}`. The V6 parser owns the entry
        // grammar (static/computed keys, named entries, spreads); the build path
        // reuses it and keeps the V6_DYN_RELATION shape for the checker.
        if g_v6_mode != 0:
            want := g_want_value
            entries := parse_brace_entries_legacy(pdiag)
            g_want_value = want
            return alloc_node(V6_DYN_RELATION, entries, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        // Braces are only struct literal delimiters. Blocks use ':' plus
        // indentation, so a bare '{' in expression position reports an error rather
        // than being parsed as a block.
        check_error(EC_P_EXPR, "'{' is only valid as a struct literal delimiter in v4 (blocks use ':' + indent)", tok_ln(t), tok_cl(t))
        advance_tok()
        return alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_IF:
        return parse_if_expr(pdiag)
    if tok_k(t) == T_WHILE:
        return parse_while_expr(pdiag)
    if tok_k(t) == T_LOOP:
        return parse_loop_expr(pdiag)
    if tok_k(t) == T_FOR:
        return parse_for_expr(pdiag)
    if tok_k(t) == T_GO:
        t2 := advance_tok()
            // A line boundary replaces the old semicolon check. If no token follows
        // `go` on the same logical line, report an error.
        if at_line_end() != 0:
            add_error(pdiag, "Expected expression after `go`")
            return 0
        // go [N] expr, or go var start..end expr, which desugars to a loop
        count: mut = -1
        iter_var_ni: mut = -1
        range_start: mut = -1
        range_end: mut = -1
        // Check for range syntax: go var start..end expr
        saved_pos: mut = g_token_pos
        if tok_k(cur_tok()) == T_IDENT:
            vn := str_intern(tok_lx(cur_tok()))
            advance_tok()
            if tok_k(cur_tok()) == T_INT:
                iter_var_ni = vn
                range_start = tok_iv(cur_tok())
                advance_tok()
                if tok_k(cur_tok()) == T_DOTDOT:
                    advance_tok()
                    if tok_k(cur_tok()) == T_INT:
                        range_end = tok_iv(cur_tok())
                        advance_tok()
                    body := parse_expr(pdiag)
                    // Range go: keep range info in EXPR_GO for IR gen result collection
                    range_node := alloc_node(EXPR_RANGE, range_start, range_end, 0, 0, 0, 0, tok_lo(t2), tok_hi(t2))
                    return alloc_node(EXPR_GO, -1, body, iter_var_ni, 0, 0, range_node, tok_lo(t2), tok_hi(t2))
            // Not range mode. Backtrack to a regular go expression.
            g_token_pos = saved_pos
        // Single: go expr  (no count-based batch)
        body := parse_expr(pdiag)
        return alloc_node(EXPR_GO, count, body, 0, 0, 0, 0, tok_lo(t2), tok_hi(t2))
    if tok_k(t) == T_AWAIT:
        t2 := advance_tok()
        val: mut = parse_expr(pdiag)
        return alloc_node(EXPR_AWAIT, val, 0, 0, 0, 0, 0, tok_lo(t2), tok_hi(t2))
    if tok_k(t) == T_MATCH:
        return parse_match_expr(pdiag)
    if tok_k(t) == T_UNSAFE:
        t2 := advance_tok()
        body := parse_block(pdiag)
        return alloc_node(EXPR_UNSAFE, body, 0, 0, 0, 0, 0, tok_lo(t2), tok_hi(t2))
    if tok_k(t) == T_LBRACKET:
        advance_tok()
        // Literal EXPR_ARRAY layout: a = first wrapper, b = element count. Wrappers
        // are contiguous; each is kind EXPR_NONE with wrapper.a pointing to the
        // element value. Composite elements occupy several nodes, so parse all
        // values first, then build the wrappers. The type form [T; N] or [T] is
        // produced by parse_type with a different layout and does not use this path.
        cap: mut = 8
        vals : string, mut = alloc(cap * 8)
        ec: mut = 0
        if !check(T_RBRACKET):
            g_want_value = 1            // 数组元素 = 表达式位
            encodeField(vals, 0, parse_seq_elem_legacy(pdiag), littleEndianField(8))  // 元素值（子树自占若干槽）
            ec = 1
            if check(T_SEMI):
                // Repeat array [value; count]: parse the value once, then append
                // wrappers that share the same value node.
                advance_tok()
                ct := advance_tok()
                cnt: mut = tok_iv(ct)
                if cnt > cap:
                    nv := alloc(cnt * 8)
                    byteCopy(vals, 0, nv, 0, cap * 8)
                    vals = nv
                    cap = cnt
                ri: mut = 1
                loop:
                    if ri >= cnt:
                        break
                    encodeField(vals, ri * 8, decodeField(vals, 0, signedLittleEndianField(8)), littleEndianField(8))
                    ri = ri + 1
                ec = cnt
            else:
                loop:
                    if !check(T_COMMA):
                        break
                    advance_tok()
                    if ec >= cap:
                        ncap := cap * 2
                        nv := alloc(ncap * 8)
                        byteCopy(vals, 0, nv, 0, cap * 8)
                        vals = nv
                        cap = ncap
                    g_want_value = 1                 // 数组元素 = 表达式位
                    encodeField(vals, ec * 8, parse_seq_elem_legacy(pdiag), littleEndianField(8))  // 元素值（子树自占若干槽）
                    ec = ec + 1
        advance_tok()
        ef: mut = -1
        ei2: mut = 0
        loop:
            if ei2 >= ec:
                break
            vn := decodeField(vals, ei2 * 8, signedLittleEndianField(8))
            ln: mut = tok_lo(t)
            cl: mut = tok_hi(t)
            if vn >= 0:
                ln = ast_lo(vn)
                cl = ast_hi(vn)
            wl := ast_alloc(EXPR_NONE, vn, 0, 0, 0, 0, 0, ln, cl)
            if ei2 == 0:
                ef = wl
            ei2 = ei2 + 1
        return alloc_node(EXPR_ARRAY, ef, ec, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    add_error(pdiag, "Unexpected token in expression")
    advance_tok()  // consume the unexpected token to avoid infinite loop
    return 0

// Block statement buffer. Each region collects its own segment and appends it to
// g_block_stmts when the region closes.
g_pb_stmts : string, mut
g_pb_cap : int, mut
g_pb_count : int, mut

fn block_push(n: int):
    if g_pb_count >= g_pb_cap:
        ncap: mut = g_pb_cap * 2
        if ncap < 16:
            ncap = 16
        nv := alloc(ncap * 8)
        if g_pb_cap > 0:
            byteCopy(g_pb_stmts, 0, nv, 0, g_pb_cap * 8)
        g_pb_stmts = nv
        g_pb_cap = ncap
    encodeField(g_pb_stmts, g_pb_count * 8, n, littleEndianField(8))
    g_pb_count = g_pb_count + 1

// Common entry for all regions: head and body.
fn parse_block(pdiag: string)-> int:
    head := cur_tok()
    if expect_region_head(pdiag) == 0:
        // Empty region: no items and no DEDENT. Do not call parse_block_items,
        // because its close_region requires a DEDENT.
        return alloc_node(EXPR_BLOCK, g_block_stmt_count, 0, 0, 0, 0, 0, tok_lo(head), tok_hi(head))
    return parse_block_items(pdiag, head)

// V6 single-line region body: `if cond: expr`, `while cond: expr`, etc. A
// one-statement EXPR_BLOCK keeps the same shape as an indented region, so the
// checker/IR do not need a second body form.
fn single_expr_block(e: int) -> int:
    si := g_block_stmt_count
    grow_block_stmts(si + 1)
    encodeField(g_block_stmts, si * 8, e, littleEndianField(8))
    g_block_stmt_count = si + 1
    return alloc_node(EXPR_BLOCK, si, 1, 0, 0, 0, 0, ast_lo(e), ast_hi(e))

fn parse_region_or_single(pdiag: string, want: int)-> int:
    k0 := tok_k(cur_tok())
    if g_v6_mode != 0 && (k0 == T_COLON_BLOCK || k0 == T_COLON_DECL):
        nk := tok_k(cur_tok() + 1)
        if nk != T_NEWLINE && nk != T_EOF && nk != T_DEDENT:
            advance_tok()   // ':'
            g_want_value = want
            e := parse_expr(pdiag)
            g_want_value = 0
            return single_expr_block(e)
    return parse_block(pdiag)

// Region body. The head has already been consumed. This is a separate function
// because a function body may start with spec annotations (#check / #ensure) before
// its statements; parse_body consumes those first.
// A region is T_COLON_BLOCK, NEWLINE, T_INDENT ... T_DEDENT. The last item is the
// region value; earlier items are statements. g_want_value decides whether the tail
// keeps its value. Nested regions reset to statement position and restore the
// caller's value on exit.
fn parse_block_items(pdiag: string, head: int)-> int:
    t := head
    want := g_want_value
    g_want_value = 0
    g_pb_stmts = alloc(256 * 8)
    g_pb_cap = 256
    g_pb_count = 0
    have_expr: mut = -1
    loop:
        skip_newlines()
        if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
            break
        // Loop-body spec head: parse #invariant/#variant before any statement.
        // The flag is cleared on the first non-# token, so annotations inside a
        // nested if/for body cannot attach to this loop.
        if g_parse_loop_ann_ok != 0:
            if tok_k(cur_tok()) == T_HASH:
                parse_loop_annotation(pdiag)
                next
            g_parse_loop_ann_ok = 0
        // Save and restore the collection buffer around parse_stmt, which can enter a
        // nested region and reset these globals. Without restoring this layer's
        // buffer, the inner region overwrites collected statements. Save this
        // layer's state, not the outer layer's.
        my_stmts := g_pb_stmts
        my_cap := g_pb_cap
        my_count := g_pb_count
        saved_rc := g_region_stack_count
        st: mut = parse_stmt(pdiag)
        if g_region_stack_count > saved_rc:
            row_r := decodeField(g_region_stack, (g_region_stack_count - 1) * 8, signedLittleEndianField(8))
            if regionLabelNode(state, row_r) < 0:
                regionLabelSetNode(state, row_r, st)
            g_region_stack_count = saved_rc
        g_pb_stmts = my_stmts
        g_pb_cap = my_cap
        g_pb_count = my_count
        // V6 `catch` post-clause: it binds to the immediately preceding
        // expression/statement only. The AST keeps the caught node and the
        // recovery arms together for the checker.
        if g_v6_mode != 0:
            skip_newlines()
            if tok_k(cur_tok()) == T_CATCH:
                // Catch arms may open nested regions (Layout arm bodies and
                // expressions such as `match`), and parse_block_items resets
                // the statement buffer. Without saving this layer's buffer the
                // arm statements land in the enclosing block segment too, so
                // the checker infers them at the wrong scope (pattern bindings
                // appear undefined). Same save/restore as around parse_stmt.
                my_stmts2 := g_pb_stmts
                my_cap2 := g_pb_cap
                my_count2 := g_pb_count
                catcher := parse_catch_arms(pdiag)
                g_pb_stmts = my_stmts2
                g_pb_cap = my_cap2
                g_pb_count = my_count2
                st = alloc_node(V6_CATCH_STMT, st, catcher, 0, 0, 0, 0, ast_lo(st), ast_hi(st))
        if is_stmt_node(st) != 0:
                // Statement item: a preceding bare expression is not the tail, so wrap it
            // in EXPR_STMT.
            if have_expr >= 0:
                block_push(alloc_node(EXPR_STMT, have_expr, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t)))
                have_expr = -1
            block_push(st)
        else:
            // Bare expression: tentatively the region tail. If another item follows,
            // it is wrapped in EXPR_STMT later.
            if have_expr >= 0:
                block_push(alloc_node(EXPR_STMT, have_expr, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t)))
            have_expr = st
    close_region(pdiag)
    g_want_value = want
    if want == 0 && have_expr >= 0 && is_block_like(have_expr) == 0:
        // Statement-position region whose tail is an ordinary bare expression:
        // wrap it in EXPR_STMT and treat the region as having no value.
        block_push(alloc_node(EXPR_STMT, have_expr, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t)))
        have_expr = -1
    if have_expr >= 0:
        block_push(have_expr)
    // Flush to global block_stmts array (isolated from nested blocks)
    si := g_block_stmt_count
    i: mut = 0
    loop:
        if i >= g_pb_count:
            break
        grow_block_stmts(g_block_stmt_count + 1)
        encodeField(g_block_stmts, g_block_stmt_count * 8, decodeField(g_pb_stmts, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        g_block_stmt_count = g_block_stmt_count + 1
        i = i + 1
    return alloc_node(EXPR_BLOCK, si, g_pb_count, 0, 0, 0, 0, tok_lo(t), tok_hi(t))

fn is_new_var_decl() -> bool:
    p := cur_tok()
    if tok_k(p) != T_IDENT:
        return false
    // x := expr
    if tok_k(p + 1) == T_COLON_EQ:
        return true
    // x : type ... uses T_COLON_DECL. The two colon kinds are disjoint, so a
    // T_COLON_BLOCK cannot enter the declaration branch; at statement position it
    // is handled by expect_region_head and reported. `:=` uses T_COLON_EQ and batch
    // declarations use T_COMMA. This resolver needs no lookahead.
    if tok_k(p + 1) == T_COLON_DECL:
        return true
    // a, b, ... : type ... or a, b, ... := ... (batch, any count)
    if tok_k(p + 1) == T_COMMA:
        i: mut = 2
        loop:
            if tok_k(p + i) == T_IDENT && tok_k(p + i + 1) == T_COMMA:
                i = i + 2
                next
            if tok_k(p + i) == T_IDENT && (tok_k(p + i + 1) == T_COLON_DECL || tok_k(p + i + 1) == T_COLON_EQ):
                return true
            break
    return false

fn parse_new_var_decl(pdiag: string, top_level: int)-> int:
    t := cur_tok()
    names : string, mut
    names_cap : int, mut
    names = alloc(64 * 8)
    names_cap = 64
    nc: mut = 0

    // Parse name list
    nt := advance_tok()
    unsafe:
        encodeField(names, nc * 8, @ptr_of(tok_lx(nt)), littleEndianField(8))
    // 2(a)：串字入裸字表
    nc = nc + 1
    // Batch: a, b : type = ...
    if check(T_COMMA):
        loop:
            if !check(T_COMMA):
                break
            advance_tok() // ,
            nt2 := advance_tok()
            unsafe:
                encodeField(names, nc * 8, @ptr_of(tok_lx(nt2)), littleEndianField(8))
            nc = nc + 1

    typ: mut = -1
    is_mut: mut = 0
    is_pub: mut = 0
    is_apx: mut = 0

    values : string, mut
    values_cap : int, mut
    values = alloc(64 * 8)
    values_cap = 64
    vc: mut = 0

    if check(T_COLON_EQ):
        advance_tok()
        g_want_value = 1   // 声明右值 = 表达式位
        encodeField(values, vc * 8, parse_expr(pdiag), littleEndianField(8))
        vc = vc + 1
        loop:
            if !check(T_COMMA):
                break
            advance_tok()
            g_want_value = 1
            encodeField(values, vc * 8, parse_expr(pdiag), littleEndianField(8))
            vc = vc + 1
    else:
        // consume ':'
        advance_tok()

        // V6 §4.1: `name: mut = value` is the inferred-type mutable binding.
        // `mut` here is a binding tag, not a type, so it is consumed before the
        // type slot and the annotation stays absent (`typ = -1`); the checker
        // then infers the slot from the value and `def_let_sym` records the
        // mutability. The explicit-type form `name: T, mut = value` keeps its
        // comma-separated tag path below. Accepting both forms keeps the v4
        // corpus (`name : ., mut = value`) readable after the mass rename.
        if tok_k(cur_tok()) == T_MUT:
            is_mut = 1
            advance_tok()
        else if tok_k(cur_tok()) == T_AUTO || tok_k(cur_tok()) == T_DOT:
            if tok_k(cur_tok()) == T_AUTO:
                legacy_forbid("'auto' is v4 syntax; use '.' or omit the type", cur_tok())
            typ = -1
            advance_tok()
        else:
            typ = parse_type()

        // Optional tags (built-in + plugin-extensible)
        if check(T_COMMA):
            advance_tok()
            loop:
                // A tag list ends at a line boundary or at '='. The '=' form
                // `x : int, mut, pub = e` is still accepted.
                if check(T_EQ) || at_line_end() != 0:
                    break
                tag_t := advance_tok()
                tag := tok_lx(tag_t)
                if tag == "mut":
                    is_mut = 1
                else if tag == "pub":
                    legacy_forbid("', pub' is v4 syntax; use the '@[!pub]' label group", tag_t)
                    is_pub = 1
                else if tag == "apx":
                    is_apx = 1
                else:
                    tni := str_intern(tag)
                    ei := find_plugin_tag(state, sequenceCount(state.pluginTags), tni, -1)
                    if ei >= 0:
                        pd := pluginTagData(state, ei)
                        if pd != 0:
                            is_mut = 1
                    else:
                        // 未知标签：TA08（已知标签 = mut/pub/apx + 插件注册标签）
                        check_error(EC_TA_UNKNOWN_TAG, "unknown declaration tag '" + tag + "'", tok_ln(tag_t), tok_cl(tag_t))
                if !check(T_COMMA):
                    break
                advance_tok()

        // Parse values
        encodeField(values, 0 * 8, -1, littleEndianField(8))
        if check(T_EQ):
            advance_tok()
            g_want_value = 1   // 声明右值 = 表达式位
            encodeField(values, vc * 8, parse_expr(pdiag), littleEndianField(8))
            vc = vc + 1
            loop:
                if !check(T_COMMA):
                    break
                advance_tok()
                g_want_value = 1
                encodeField(values, vc * 8, parse_expr(pdiag), littleEndianField(8))
                vc = vc + 1

    // A trailing semicolon is optional; end_decl finishes the statement at a line
    // boundary.

    // Emit LET nodes. First returned directly, extras go to g_extra_lets (dynamic grow).
    first_node: mut = -1
    i: mut = 0
    loop:
        if i >= nc:
            break
        name_str := unsafe:
            @str_of(decodeField(names, i * 8, signedLittleEndianField(8)))
        ni := str_intern(name_str)   // 2(a)：裸字读出按串用
        nv := decodeField(values, i * 8, signedLittleEndianField(8))
        // `apx` is valid only on an explicit `dex` or `int` declaration. Other
        // forms have no representation path and would carry the tag without the
        // approximation semantics. Reject them with P26 and produce no output.
        // The bootstrap parser still validates only the tag name, not its
        // applicability, so the two frontends currently differ here. Convergence
        // requires the same check in the bootstrap parser.
        if is_apx != 0:
            apx_ok: mut = 0
            if typ >= 0 && ast_kind(typ) == 0:
                tv := ast_type_val(typ)
                if tv == TY_DEX || tv == TY_INT:
                    apx_ok = 1
            if apx_ok == 0:
                check_error(EC_P_APX_TAG, "'apx' tag is only allowed on an explicit 'dex' or 'int' declaration", tok_ln(t), tok_cl(t))
        node := alloc_node(EXPR_LET, ni, typ, nv, is_apx, 0, is_mut, tok_lo(t), tok_hi(t))
        if top_level != 0 && is_pub != 0:
            lib_export_add(lib_of_line(tok_ln(t)), ni, SYM_GLOBAL, tok_ln(t))
        if i == 0:
            first_node = node
        else:
            if g_extra_lets_cap == 0:
                g_extra_lets = alloc(128)
                g_extra_lets_cap = 16
            if g_extra_let_count < g_extra_lets_cap:
                encodeField(g_extra_lets, g_extra_let_count * 8, node, littleEndianField(8))
                g_extra_let_count = g_extra_let_count + 1
        i = i + 1

    return first_node

// Skip a nested function declaration after P021 is reported. This is error
// recovery only. The skipped form starts with fn (or pub fn) and ends at a line
// boundary, or after `= expr`. Indentation depth tracks the nested region.
fn skip_nested_fn():
    // Both body forms end at a line boundary: a `:` region with INDENT/DEDENT, or
    // an inline `= expr` body. Indentation depth replaces brace matching.
    depth: mut = 0
    loop:
        k := tok_k(cur_tok())
        if k == T_EOF:
            return
        if depth == 0:
            if k == T_NEWLINE:
                advance_tok()
                return
            if k == T_COLON_BLOCK:
                advance_tok()
                skip_newlines()
                if tok_k(cur_tok()) == T_INDENT:
                    depth = 1
                    advance_tok()
                else:
                    return
                next
            advance_tok()
            next
        if k == T_INDENT:
            depth = depth + 1
        else if k == T_DEDENT:
            depth = depth - 1
        advance_tok()
        if depth == 0:
            return

// Whitelist for `@` annotations in statement position. These names are used before
// a statement or region in the documentation or corpus:
//   @preferredDomain(gpu), @executionDomain(name)
//   @NoBoundsCheck
//   @fast, @unroll(4), @section("text.hot")
// Query annotations and @inline are not included because they appear in
// expression position. Unknown names are not consumed here; they stay expressions
// and the checker rejects them.
// The list is based on documented and tested usage, not chapter numbers. Do not
// narrow it by chapter number; that would reject names with real uses.
fn is_stmt_at_annotation(name: string) -> int:
    if streq(name, "preferredDomain") != 0:
        return 1
    if streq(name, "executionDomain") != 0:
        return 1
    if streq(name, "NoBoundsCheck") != 0:
        return 1
    if streq(name, "fast") != 0:
        return 1
    if streq(name, "unroll") != 0:
        return 1
    if streq(name, "section") != 0:
        return 1
    return 0

// Consume one or more statement-leading @ annotations, one per line. Returns the count.
fn skip_stmt_at_annotations() -> int:
    cnt: mut = 0
    if g_stmt_label_count == 0 && g_stmt_label_cap == 0:
        g_stmt_label_items = ""
        g_stmt_label_cap = 0
    loop:
        if tok_k(cur_tok()) != T_AT:
            break
        save := g_token_pos
        advance_tok()   // '@'
        force: mut = 0
        neg: mut = 0
        loop:
            if tok_k(cur_tok()) == T_BANG && force == 0:
                force = 1
                advance_tok()
                next
            if tok_k(cur_tok()) == T_MINUS && neg == 0:
                neg = 1
                advance_tok()
                next
            break
        if tok_k(cur_tok()) != T_IDENT:
            g_token_pos = save
            break
        an := tok_lx(cur_tok())
        if is_stmt_at_annotation(an) == 0:
            g_token_pos = save
            break
        // `@NoBoundsCheck()` is the expression form and must reach IR (the
        // `.cir` annotation row); only the bare statement form is consumed.
        if streq(an, "NoBoundsCheck") != 0 && tok_k(save + 2) == T_LPAREN:
            g_token_pos = save
            break
        is_dom: mut = 0
        if streq(an, "executionDomain") != 0 || streq(an, "preferredDomain") != 0:
            is_dom = 1
        if (force != 0 || neg != 0) && is_dom == 0:
            g_token_pos = save
            break
        at_line := tok_ln(cur_tok())
        at_col := tok_cl(cur_tok())
        advance_tok()   // name
        args: mut = -1
        if check(T_LPAREN):
            args = v6_consume_balanced_raw()
            if g_v6_panic != 0:
                break
        if at_line_end() == 0:
            check_error(EC_V_ANN_SYNTAX, "Expected end of line after '@" + an + "' annotation", at_line, at_col)
            g_token_pos = save
            break
        if is_dom != 0:
            grow_stmt_label_items(g_stmt_label_count + 1)
            encodeField(g_stmt_label_items, g_stmt_label_count * 8, alloc_node(V6_LABEL, force, neg, args, str_intern(an), 0, 0, at_line, at_col), littleEndianField(8))
            g_stmt_label_count = g_stmt_label_count + 1
        skip_newlines()
        cnt = cnt + 1
    if g_stmt_label_count > 0:
        g_pending_stmt_labels = alloc_node(V6_LABELS, v6_make_list(g_stmt_label_items, g_stmt_label_count), 0, 0, 0, 0, 0, 1, 1)
        if tok_k(cur_tok()) != T_EOF:
            g_pending_stmt_start = tok_lo(cur_tok())
        g_stmt_label_count = 0
    return cnt

fn attach_stmt_labels(node: int) -> int:
    if node < 0 || g_pending_stmt_labels < 0:
        return node
    if g_region_pending_row >= 0:
        regionLabelSetNode(state, g_region_pending_row, node)
    g_pending_stmt_labels = -1
    return node


// A pattern is irrefutable only when it matches every value of its domain:
// wildcard/binding and tuples of those. Literals, ranges, enum variants,
// relation/mapping patterns are refutable.
fn pattern_is_refutable(p: int) -> int:
    if p < 0:
        return 1
    k := ast_kind(p)
    if k == EXPR_WILDCARD || k == EXPR_IDENT:
        return 0
    if k == EXPR_TUPLEPAT:
        w0 := ast_a(p)
        c := ast_b(p)
        i: mut = 0
        loop:
            if i >= c:
                return 0
            if pattern_is_refutable(ast_a(w0 + i)) != 0:
                return 1
            i = i + 1
    return 1

// Skip one indented region already opened by expect_region_head (the INDENT was
// consumed). Used by `catch:` in the Λ0 build path: the region is parsed for
// recovery only; dedicated catch lowering is M1 work.
fn skip_region_tokens():
    depth: mut = 1
    loop:
        k := tok_k(cur_tok())
        if k == T_EOF:
            return
        if k == T_INDENT:
            depth = depth + 1
        else if k == T_DEDENT:
            depth = depth - 1
            advance_tok()
            if depth == 0:
                return
            next
        advance_tok()

// One catch handler body: an expression or an explicit `return` statement.
fn parse_catch_handler_body(pdiag: string)-> int:
    if tok_k(cur_tok()) == T_RETURN:
        return parse_stmt(pdiag)
    g_want_value = 1
    e := parse_expr(pdiag)
    g_want_value = 0
    return e

// One catch arm body. Both forms the V6 corpus uses are accepted:
//   * single-line: `| pat => expr` / `| pat => return expr`;
//   * Layout form: `| pat =>` followed by an indented region (or the
//     compatibility spelling `| pat =>:`).
// A Layout body reuses the match-arm EXPR_BLOCK shape; the checker infers the
// block's tail statement type, so a body ending in `return` yields never and
// satisfies any handled value type.
fn parse_catch_arm_body(pdiag: string)-> int:
    is_region: mut = 0
    if check(T_COLON_BLOCK):
        is_region = 1
        advance_tok()
    else if at_line_end() != 0:
        is_region = 1
    if is_region != 0:
        head := cur_tok()
        skip_newlines()
        if tok_k(cur_tok()) == T_INDENT:
            advance_tok()
            g_want_value = 1
            return parse_block_items(pdiag, head)
        return alloc_node(EXPR_BLOCK, g_block_stmt_count, 0, 0, 0, 0, 0, tok_lo(head), tok_hi(head))
    return parse_catch_handler_body(pdiag)

// `catch:` recovery arms following the caught statement/expression. Handler
// arms use the same EXPR_ARM layout as match arms (guard slot = -1). The arms
// are attached by the caller as V6_CATCH_STMT / V6_CATCH_EXPR.
fn parse_catch_arms(pdiag: string)-> int:
    advance_tok()   // 'catch'
    if !check(T_COLON_BLOCK) && !check(T_COLON_DECL):
        add_error(pdiag, "expected ':' after 'catch'")
        return -1
    advance_tok()
    af: mut = -1
    al: mut = -1
    ac: mut = 0
    nk := tok_k(cur_tok())
    layout: mut = 0
    if nk == T_NEWLINE || nk == T_INDENT:
        layout = 1
    if layout != 0:
        skip_newlines()
        if tok_k(cur_tok()) == T_INDENT:
            advance_tok()
        loop:
            skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            if check(T_PIPE):
                advance_tok()
            pat := parse_pattern()
            if pat < 0:
                break
            if !check(T_FATARROW):
                add_error(pdiag, "expected '=>' in catch arm")
                break
            advance_tok()
            body := parse_catch_arm_body(pdiag)
            an := alloc_node(EXPR_ARM, pat, body, -1, -1, 0, 0, tok_lo(pat), tok_hi(pat))
            if ac == 0:
                af = an
            if al >= 0:
                ast_set_c(al, an)
            al = an
            ac = ac + 1
        if tok_k(cur_tok()) == T_DEDENT:
            advance_tok()
    else:
        loop:
            if check(T_PIPE):
                advance_tok()
            pat := parse_pattern()
            if pat < 0:
                break
            if !check(T_FATARROW):
                add_error(pdiag, "expected '=>' in catch arm")
                break
            advance_tok()
            body := parse_catch_arm_body(pdiag)
            an := alloc_node(EXPR_ARM, pat, body, -1, -1, 0, 0, tok_lo(pat), tok_hi(pat))
            if ac == 0:
                af = an
            if al >= 0:
                ast_set_c(al, an)
            al = an
            ac = ac + 1
            if check(T_PIPE):
                next
            break
    return af

fn parse_stmt(pdiag: string)-> int:
    // Statement entry. Reset to statement position first. Expression positions inside
    // the statement set g_want_value back to 1.
    g_want_value = 0
    // Consume statement-leading @ annotations here. Otherwise @ falls into the
    // expression path and the checker reports it as an unknown builtin (N01).
    skip_stmt_at_annotations()
    if g_pending_stmt_labels >= 0:
        grow_region_stack(g_region_stack_count + 1)
        g_region_pending_row = state.regionLabels.regionLabelCount
        par: mut = -1
        if g_region_stack_count > 0:
            par = decodeField(g_region_stack, (g_region_stack_count - 1) * 8, signedLittleEndianField(8))
        regionLabelSetNode(state, state.regionLabels.regionLabelCount, -1)
        regionLabelSetLabels(state, state.regionLabels.regionLabelCount, g_pending_stmt_labels)
        regionLabelSetFunction(state, state.regionLabels.regionLabelCount, g_parse_cur_fn_ni)
        regionLabelSetParent(state, state.regionLabels.regionLabelCount, par)
        encodeField(g_region_stack, g_region_stack_count * 8, state.regionLabels.regionLabelCount, littleEndianField(8))
        g_region_stack_count = g_region_stack_count + 1
        state.regionLabels.regionLabelCount = state.regionLabels.regionLabelCount + 1
        g_pending_stmt_labels = -1
    // Drain batch extras from previous call
    if g_extra_let_count > 0:
        g_extra_let_count = g_extra_let_count - 1
        return decodeField(g_extra_lets, g_extra_let_count * 8, signedLittleEndianField(8))

    t := cur_tok()
    // V6 destructuring declaration at statement position (`(a, b) := expr`).
    // Refutable patterns are not allowed in an infallible binding position
    // (TM09); irrefutable destructuring is not implemented in the Λ0 build path.
    if g_v6_mode != 0 && tok_k(t) == T_LPAREN:
        save_pos := g_token_pos
        pat0 := parse_pattern()
        if pat0 >= 0 && check(T_COLON_EQ):
            advance_tok()
            g_want_value = 1
            parse_expr(pdiag)
            g_want_value = 0
            if pattern_is_refutable(pat0) != 0:
                check_error(EC_TM_NESTED, "Refutable pattern in an infallible destructuring position", tok_ln(t), tok_cl(t))
            else:
                check_error(EC_P_PATTERN, "Destructuring bindings are not implemented in this build path", tok_ln(t), tok_cl(t))
            dummy0 := alloc_node(EXPR_INT, 0, 0, 0, 0, TY_INT, 0, tok_lo(t), tok_hi(t))
            return alloc_node(EXPR_STMT, dummy0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        g_token_pos = save_pos
    // Nested fn and flow declarations are not statements. Function declarations are
    // top-level only. Report P021 at the declaration and skip the whole declaration,
    // so the following statements parse normally. The old fallback consumed one
    // token, lost sync, and could spin in the struct literal loop until OOM.
    if g_comptime_region_depth > 0 && (tok_k(t) == T_IMPL || (tok_k(t) == T_PUB && tok_k(t + 1) == T_IMPL)):
        if tok_k(t) == T_PUB:
            advance_tok()
            g_v6_pending_pub = 1
        before_i := g_func_count
        it0 := cur_tok()
        saved_d := g_comptime_region_depth
        g_comptime_region_depth = 0
        parse_declaration(pdiag)
        g_comptime_region_depth = saved_d
        added := g_func_count - before_i
        if added > 0:
            if g_gen_fn_count + added > 64:
                check_error(EC_CT_GENERATED, "too many generated declarations in @comptime blocks (max 64)", tok_ln(it0), tok_cl(it0))
            else:
                grow_gen_fis(g_gen_fn_count + added)
                k: mut = 0
                loop:
                    if k >= added:
                        break
                    encodeField(g_gen_fn_fis, g_gen_fn_count * 8, before_i + k, littleEndianField(8))
                    g_gen_fn_count = g_gen_fn_count + 1
                    k = k + 1
            return alloc_node(EXPR_COMPTIME_IMPL, before_i, added, 0, 0, 0, 0, tok_lo(it0), tok_hi(it0))
        return 0
    if g_comptime_region_depth > 0 && (tok_k(t) == T_TYPE || (tok_k(t) == T_PUB && tok_k(t + 1) == T_TYPE)):
        if tok_k(t) == T_PUB:
            advance_tok()
            g_v6_pending_pub = 1
        bs := g_struct_count
        ba := g_type_alias_count
        tt := cur_tok()
        parse_declaration(pdiag)
        kind: mut = -1
        idx: mut = -1
        if g_struct_count > bs:
            kind = 0
            idx = g_struct_count - 1
        else if g_type_alias_count > ba:
            kind = 1
            idx = g_type_alias_count - 1
        if kind >= 0:
            if g_gen_fn_count + g_gen_enum_count + g_gen_type_count >= 64:
                check_error(EC_CT_GENERATED, "too many generated declarations in @comptime blocks (max 64)", tok_ln(tt), tok_cl(tt))
            else:
                grow_gen_type_rows(g_gen_type_count + 1)
                encodeField(g_gen_type_rows, g_gen_type_count * 16, kind, littleEndianField(8))
                encodeField(g_gen_type_rows, g_gen_type_count * 16 + 8, idx, littleEndianField(8))
                g_gen_type_count = g_gen_type_count + 1
            nm: mut = 0
            if kind == 0:
                nm = si_name(idx)
            else:
                nm = decodeField(g_type_aliases, idx * ESZ_TYPE_ALIAS + OFF_TA_NAME, signedLittleEndianField(8))
            return alloc_node(EXPR_COMPTIME_TYPE, idx, 0, 0, nm, 0, kind, tok_lo(tt), tok_hi(tt))
        return 0
    if g_comptime_region_depth > 0 && (tok_k(t) == T_INTERFACE || (tok_k(t) == T_PUB && tok_k(t + 1) == T_INTERFACE)):
        if tok_k(t) == T_PUB:
            advance_tok()
            g_v6_pending_pub = 1
        bi := g_iface_count
        it := cur_tok()
        parse_declaration(pdiag)
        if g_iface_count > bi:
            idx2 := g_iface_count - 1
            if g_gen_fn_count + g_gen_enum_count + g_gen_type_count >= 64:
                check_error(EC_CT_GENERATED, "too many generated declarations in @comptime blocks (max 64)", tok_ln(it), tok_cl(it))
            else:
                grow_gen_type_rows(g_gen_type_count + 1)
                encodeField(g_gen_type_rows, g_gen_type_count * 16, 2, littleEndianField(8))
                encodeField(g_gen_type_rows, g_gen_type_count * 16 + 8, idx2, littleEndianField(8))
                g_gen_type_count = g_gen_type_count + 1
            return alloc_node(EXPR_COMPTIME_IFACE, idx2, 0, 0, decodeField(g_ifaces, idx2 * ESZ_IFACEINFO + OFF_IF_NAME, signedLittleEndianField(8)), 0, 0, tok_lo(it), tok_hi(it))
        return 0
    if g_comptime_region_depth > 0 && (tok_k(t) == T_ENUM || (tok_k(t) == T_PUB && tok_k(t + 1) == T_ENUM)):
        if tok_k(t) == T_PUB:
            advance_tok()
            g_v6_pending_pub = 1
        // §17.4: generated enum declaration. The top-level enum parser builds
        // the EnumInfo/variant table; the marker lets the checker keep it hidden
        // until this declaration path executes.
        before_e := g_enum_count
        et := cur_tok()
        parse_declaration(pdiag)
        if g_enum_count > before_e:
            if g_gen_fn_count + g_gen_enum_count >= 64:
                check_error(EC_CT_GENERATED, "too many generated declarations in @comptime blocks (max 64)", tok_ln(et), tok_cl(et))
            else:
                grow_gen_enum_is(g_gen_enum_count + 1)
                encodeField(g_gen_enum_is, g_gen_enum_count * 8, g_enum_count - 1, littleEndianField(8))
                g_gen_enum_count = g_gen_enum_count + 1
            return alloc_node(EXPR_COMPTIME_ENUM, g_enum_count - 1, 0, 0, decodeField(g_enums, (g_enum_count - 1) * ESZ_ENUMINFO + OFF_EI_NAME, signedLittleEndianField(8)), 0, 0, tok_lo(et), tok_hi(et))
        return 0
    if g_comptime_region_depth > 0 && (tok_k(t) == T_FN || (tok_k(t) == T_PUB && tok_k(t + 1) == T_FN)):
        if tok_k(t) == T_PUB:
            advance_tok()
            g_v6_pending_pub = 1
        // §17.4 declaration generation: a function declared inside a top-level
        // `@comptime:` region is parsed now but only registered for compilation
        // if the checker activates its block path. The marker carries the
        // FuncInfo index; inactive entries are hidden before declaration
        // collection.
        fn_t := advance_tok()
        if tok_k(cur_tok()) != T_IDENT:
            check_error(EC_P_EXPECTED, "expected a function name after 'fn'", tok_ln(t), tok_cl(t))
            return 0
        nt := advance_tok()
        gname := tok_lx(nt)
        gni := str_intern(gname)
        before := g_func_count
        saved_depth := g_comptime_region_depth
        g_comptime_region_depth = 0
        parse_body(pdiag, gname, gni, tok_lo(fn_t), tok_hi(fn_t), 0, -1, -1)
        g_comptime_region_depth = saved_depth
        if g_func_count > before:
            if g_gen_fn_count >= 64:
                check_error(EC_CT_GENERATED, "too many generated declarations in @comptime blocks (max 64)", tok_ln(t), tok_cl(t))
            else:
                grow_gen_fis(g_gen_fn_count + 1)
                encodeField(g_gen_fn_fis, g_gen_fn_count * 8, g_func_count - 1, littleEndianField(8))
                g_gen_fn_count = g_gen_fn_count + 1
            return alloc_node(EXPR_COMPTIME_FN, g_func_count - 1, 0, 0, gni, 0, 0, tok_lo(fn_t), tok_hi(fn_t))
        return 0
    if tok_k(t) == T_FN || tok_k(t) == T_FLOW || (tok_k(t) == T_PUB && (tok_k(t + 1) == T_FN || tok_k(t + 1) == T_FLOW)):
        fnt: mut = t
        if tok_k(fnt) == T_PUB:
            fnt = fnt + 1
        msg: mut = "Nested function declaration is not supported; declare it at top level"
        if tok_k(fnt + 1) == T_IDENT:
            msg = "Nested function declaration '" + tok_lx(fnt + 1) + "' is not supported; declare it at top level"
        check_error(EC_P_NESTED_FN, msg, tok_ln(fnt), tok_cl(fnt))
        skip_nested_fn()
        return 0
    // New variable declaration syntax
    if tok_k(t) == T_IDENT && is_new_var_decl():
        return parse_new_var_decl(pdiag, 0)
    if tok_k(t) == T_RETURN:
        advance_tok()
        val: mut = -1
        // If no token follows the keyword on the same logical line, the value is
        // absent. A line boundary replaces the old semicolon check.
        if at_line_end() == 0:
            g_want_value = 1   // return 的值 = 表达式位
            val = parse_expr(pdiag)
        skip_newlines()
        return alloc_node(EXPR_RETURN, val, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_YIELD:
        advance_tok()
        val: mut = -1
        if at_line_end() == 0:
            g_want_value = 1
            val = parse_expr(pdiag)
        skip_newlines()
        return alloc_node(EXPR_YIELD, val, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_BREAK:
        advance_tok()
        skip_newlines()   // B5：语句末可选 `;` 退场
        return alloc_node(EXPR_BREAK, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    // V6 loop tail is `next`; v4 spelling `continue` stays for the v4 path.
    if tok_k(t) == T_CONTINUE || (g_v6_mode != 0 && tok_k(t) == T_NEXT):
        if tok_k(t) == T_CONTINUE:
            legacy_forbid("'continue' is v4 syntax; use 'next'", t)
        advance_tok()
        skip_newlines()
        return alloc_node(EXPR_CONTINUE, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if g_v6_mode != 0 && tok_k(t) == T_CATCH:
        // `catch` is a post-clause; it must follow the expression/statement it
        // handles. A standalone catch is malformed.
        check_error(EC_P_PATTERN, "'catch' must immediately follow an expression or statement", tok_ln(t), tok_cl(t))
        advance_tok()
        if expect_region_head(pdiag) != 0:
            skip_region_tokens()
        dummy := alloc_node(EXPR_INT, 0, 0, 0, 0, TY_INT, 0, tok_lo(t), tok_hi(t))
        return alloc_node(EXPR_STMT, dummy, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    // A bare expression is tentatively the region tail. The block loop wraps it in
    // EXPR_STMT if another item follows.
    return parse_expr(pdiag)

fn parse_if_expr(pdiag: string)-> int:
    t := advance_tok()
    want := g_want_value
    // V6 conditional binding `if name := expr:` lowers to a two-arm match on
    // the optional value: `none` -> else body, binding -> then body. The
    // binding arm reuses the `T?` refinement in the checker/IR.
    if g_v6_mode != 0 && tok_k(cur_tok()) == T_IDENT && tok_k(cur_tok() + 1) == T_COLON_EQ:
        bt := advance_tok()
        bind_ni := str_intern(tok_lx(bt))
        advance_tok()   // ':='
        g_want_value = 1
        bound := parse_expr(pdiag)
        g_want_value = want
        tb0 := parse_region_or_single(pdiag, want)
        eb0: mut = -1
        if check(T_ELSE):
            advance_tok()
            if check(T_IF):
                eb0 = parse_if_expr(pdiag)
            else:
                eb0 = parse_region_or_single(pdiag, want)
        if eb0 < 0:
            eb0 = alloc_node(EXPR_BLOCK, g_block_stmt_count, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        none_pat := alloc_node(EXPR_ENUMPAT, str_intern("None"), 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        arm_none := alloc_node(EXPR_ARM, none_pat, eb0, -1, -1, 0, 0, tok_lo(t), tok_hi(t))
        val_pat := alloc_node(EXPR_IDENT, 0, 0, 0, bind_ni, 0, 0, tok_lo(t), tok_hi(t))
        arm_val := alloc_node(EXPR_ARM, val_pat, tb0, -1, -1, 0, 0, tok_lo(t), tok_hi(t))
        ast_set_c(arm_none, arm_val)
        g_want_value = want
        return alloc_node(EXPR_MATCH, bound, arm_none, 2, 0, 0, 0, tok_lo(t), tok_hi(t))
    g_want_value = 1   // 条件恒为表达式位
    cond := parse_expr(pdiag)
    g_want_value = want
    tb := parse_region_or_single(pdiag, want)   // 两臂 region 的位置 = 本 if 表达式自身的位置
    eb: mut = -1
    if check(T_ELSE):
        advance_tok()
        g_want_value = want
        if check(T_IF):
            eb = parse_if_expr(pdiag)
        else:
            eb = parse_region_or_single(pdiag, want)
    g_want_value = want
    return alloc_node(EXPR_IF, cond, tb, eb, 0, 0, 0, tok_lo(t), tok_hi(t))

// Loop body with an annotation slot. `#invariant` / `#variant` may start the
// direct body region; the flag is cleared before any nested statement is parsed,
// so an annotation inside an if/for nested in the loop is not silently attached
// to the outer loop. Single-line bodies (`loop: expr`) keep the old path.
fn parse_loop_body(pdiag: string, site_line: int, site_col: int)-> int:
    k0 := tok_k(cur_tok())
    if g_v6_mode != 0 && (k0 == T_COLON_BLOCK || k0 == T_COLON_DECL):
        nk := tok_k(cur_tok() + 1)
        if nk != T_NEWLINE && nk != T_EOF && nk != T_DEDENT:
            return parse_region_or_single(pdiag, 0)
    saved_ok := g_parse_loop_ann_ok
    saved_line := g_parse_loop_line
    saved_col := g_parse_loop_col
    g_parse_loop_ann_ok = 1
    g_parse_loop_line = site_line
    g_parse_loop_col = site_col
    res := parse_block(pdiag)
    g_parse_loop_ann_ok = saved_ok
    g_parse_loop_line = saved_line
    g_parse_loop_col = saved_col
    return res

fn parse_loop_expr(pdiag: string)-> int:
    // A loop body is always a statement-position region, so its type is unit.
    t := advance_tok()
    want := g_want_value
    g_want_value = 0
    saved_var := g_parse_loop_var_ni
    g_parse_loop_var_ni = -1
    body := parse_loop_body(pdiag, tok_ln(t), tok_cl(t))
    g_parse_loop_var_ni = saved_var
    g_want_value = want
    return alloc_node(EXPR_LOOP, body, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))

fn parse_while_expr(pdiag: string)-> int:
    // 条件恒为表达式位；体恒为语句位 region。
    t := advance_tok()
    want := g_want_value
    g_want_value = 1
    cond := parse_expr(pdiag)
    g_want_value = 0
    saved_var := g_parse_loop_var_ni
    g_parse_loop_var_ni = -1
    body := parse_loop_body(pdiag, tok_ln(t), tok_cl(t))
    g_parse_loop_var_ni = saved_var
    g_want_value = want
    return alloc_node(EXPR_WHILE, cond, body, 0, 0, 0, 0, tok_lo(t), tok_hi(t))

fn parse_for_expr(pdiag: string)-> int:
    // for var in iter: <region>。被迭代表达式恒为表达式位；体恒为语句位 region。
    // C 风格 `for a; b; c` 不支持（`;` 在 v4 只活在 `[T; N]`）。
    t := advance_tok()
    vt := advance_tok()
    vn := str_intern(tok_lx(vt))
    advance_tok()   // in
    want := g_want_value
    g_want_value = 1
    iter := parse_expr(pdiag)
    g_want_value = 0
    saved_var := g_parse_loop_var_ni
    g_parse_loop_var_ni = vn
    body: mut = parse_loop_body(pdiag, tok_ln(t), tok_cl(t))
    g_parse_loop_var_ni = saved_var
    g_want_value = want
    return alloc_node(EXPR_FOR, vn, iter, body, 0, 0, 0, tok_lo(t), tok_hi(t))

fn parse_match_expr(pdiag: string)-> int:
    // 被匹配的值恒为表达式位；臂体 `=> Expr` 恒为表达式位（单行，不是 region）。
    t := advance_tok()
    // V6 `match?` is the partial-match form: an unmatched scrutinee yields
    // `none`. M1 lowers it to `Some(match ...)`; arms that do not match still
    // need the optional result shape. (Full partial semantics — unmatched
    // value -> none for non-exhaustive arms — is tracked in M1-B4.)
    partial: mut = 0
    if g_v6_mode != 0 && check(T_QUESTION):
        advance_tok()
        partial = 1
    want := g_want_value
    g_want_value = 1
    expr := parse_expr(pdiag)
    g_want_value = 0
    // An empty region is valid: if no deeper line follows `match c:`, there are no
    // arms. has_items == 0 skips the loop and there is no DEDENT to consume.
    has_items := expect_region_head(pdiag)
    af: mut = -1
    al: mut = -1  // last arm index
    ac: mut = 0
    loop:
        if has_items == 0:
            break
        skip_newlines()
        if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
            break
        // Both arm forms are accepted: with a leading `|` and without it. Accepting
        // `|` is additive; programs that parsed before keep the same meaning.
        if check(T_PIPE):
            advance_tok()
        pat := parse_pattern()
        // V6 OR patterns: `| true | false => ...`. Keep the alternatives and
        // emit one arm per alternative (the body is shared).
        alt_pats : string, mut = alloc(8 * 8)
        alt_c: mut = 0
        encodeField(alt_pats, 0, pat, littleEndianField(8))
        alt_c = 1
        if g_v6_mode != 0:
            loop:
                if !check(T_PIPE):
                    break
                advance_tok()
                if alt_c >= 8:
                    ncap := alt_c * 2
                    nb := alloc(ncap * 8)
                    byteCopy(alt_pats, 0, nb, 0, alt_c * 8)
                    alt_pats = nb
                encodeField(alt_pats, alt_c * 8, parse_pattern(), littleEndianField(8))
                alt_c = alt_c + 1
        // V6 guard: `Pattern if condition`. The guard expression is stored in
        // the arm's int_val slot; a guarded arm does not cover its pattern for
        // exhaustiveness (checker).
        guard: mut = -1
        if g_v6_mode != 0 && check(T_IF):
            advance_tok()
            g_want_value = 1
            guard = parse_expr(pdiag)
            g_want_value = 0
        if alt_c > 1 && g_v6_mode != 0:
            // Single-expression OR arms (the common form). Anything else keeps
            // the old single-pattern diagnostic path.
            if check(T_FATARROW):
                advance_tok()
                g_want_value = 1
                alt_body := parse_expr(pdiag)
                g_want_value = 0
                ai2: mut = 0
                loop:
                    if ai2 >= alt_c:
                        break
                    na := alloc_node(EXPR_ARM, decodeField(alt_pats, ai2 * 8, signedLittleEndianField(8)), alt_body, -1, guard, 0, 0, tok_lo(t), tok_hi(t))
                    if ac == 0:
                        af = na
                    if al >= 0:
                        ast_set_c(al, na)
                    al = na
                    ac = ac + 1
                    ai2 = ai2 + 1
                g_want_value = want
                next
        if check(T_FATARROW):
            advance_tok()
        else if g_v6_mode != 0 && (check(T_COLON_BLOCK) || check(T_COLON_DECL)):
            // V6 process-form arm `| Pattern:` (the colon stays for the region
            // detection below; single-line form consumes it there).
            if check(T_COLON_DECL):
                advance_tok()
                g_want_value = 1
                body0 := parse_expr(pdiag)
                if check(T_COMMA):
                    advance_tok()
                n0 := alloc_node(EXPR_ARM, pat, body0, -1, guard, 0, 0, tok_lo(t), tok_hi(t))
                if ac == 0:
                    af = n0
                if al >= 0:
                    ast_set_c(al, n0)
                al = n0
                ac = ac + 1
                g_want_value = want
                next
        else:
            add_error(pdiag, "expected '=>' in match arm")
        // If `=>` ends the line, the arm body is an indented region; otherwise it is
        // a single expression. The region has no `:`, because `=>` already opens it,
        // so expect_region_head cannot be used.
        body: mut = -1
        // `=>:` is accepted as a compatibility form. It has the same meaning as `=>`
        // followed by a newline and an indented region. Whether the body is a region
        // must be decided before consuming `:`, because after consuming it
        // at_line_end would see INDENT and return false.
        is_region: mut = 0
        if check(T_COLON_BLOCK):
            is_region = 1
            advance_tok()
        else if at_line_end() != 0:
            is_region = 1
        if is_region != 0:
            head := cur_tok()
            skip_newlines()
            if tok_k(cur_tok()) == T_INDENT:
                advance_tok()
                g_want_value = 1                 // Arm body is an expression position, so the region keeps its tail value.
                body = parse_block_items(pdiag, head)
            else:
                // Empty region: `| _ =>` with no deeper line has no value.
                body = alloc_node(EXPR_BLOCK, g_block_stmt_count, 0, 0, 0, 0, 0, tok_lo(head), tok_hi(head))
        else:
            g_want_value = 1
            body = parse_expr(pdiag)
        if check(T_COMMA):
            advance_tok()
        n := alloc_node(EXPR_ARM, pat, body, -1, guard, 0, 0, tok_lo(t), tok_hi(t))
        if ac == 0:
            af = n
        if al >= 0:
            ast_set_c(al, n)
        // link previous arm to this one
        al = n
        ac = ac + 1
    if has_items != 0:
        close_region(pdiag)
    g_want_value = want
    mn := alloc_node(EXPR_MATCH, expr, af, ac, 0, 0, 0, tok_lo(t), tok_hi(t))
    if partial != 0:
        // `match?` leaves the domain open: patterns select from the value branch
        // (not the empty branch), a selected arm yields `Some(value)`, and an
        // unmatched value yields `none`. `none` is therefore injected as the
        // first arm when the user did not write one, and a final `_ => none`
        // covers unmatched values when no irrefutable arm exists.
        explicit_none: mut = 0
        irrefutable: mut = 0
        a: mut = af
        last: mut = af
        loop:
            if a < 0:
                break
            last = a
            pat := ast_a(a)
            pk: mut = -1
            if pat >= 0:
                pk = ast_kind(pat)
            if pk == EXPR_IDENT || pk == EXPR_WILDCARD:
                irrefutable = 1
            if pk == EXPR_ENUMPAT:
                if streq(istr_get(ast_a(pat)), "None") != 0:
                    explicit_none = 1
            body := ast_b(a)
            if body >= 0:
                bk := ast_kind(body)
                if bk != EXPR_RETURN && bk != EXPR_STMT && bk != EXPR_BREAK && bk != EXPR_CONTINUE:
                    arga := alloc_node(EXPR_ARG, body, -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                    ast_set_b(a, alloc_node(EXPR_ENUM_CONSTRUCTOR, str_intern("Some"), arga, 1, 0, 0, 0, tok_lo(t), tok_hi(t)))
            a = ast_c(a)
        if explicit_none == 0:
            none_pat0 := alloc_node(EXPR_ENUMPAT, str_intern("None"), 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            none_body0 := alloc_node(EXPR_ENUM_CONSTRUCTOR, str_intern("None"), -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            prefix_arm := alloc_node(EXPR_ARM, none_pat0, none_body0, af, -1, 0, 0, tok_lo(t), tok_hi(t))
            af = prefix_arm
            ac = ac + 1
        if irrefutable == 0:
            wpat := alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            none_body := alloc_node(EXPR_ENUM_CONSTRUCTOR, str_intern("None"), -1, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            fall_arm := alloc_node(EXPR_ARM, wpat, none_body, -1, -1, 0, 0, tok_lo(t), tok_hi(t))
            if last >= 0:
                ast_set_c(last, fall_arm)
            else:
                if af >= 0:
                    ast_set_c(af, fall_arm)
                else:
                    af = fall_arm
            ac = ac + 1
        return alloc_node(EXPR_MATCH, expr, af, ac, 0, 0, 0, tok_lo(t), tok_hi(t))
    return mn

// Skip the remainder of a malformed tuple pattern through its matching ')'.
// The caller has already emitted P005; recovery only prevents cascading
// diagnostics from the tokens the malformed element left behind.
fn tuplepat_recover():
    depth: mut = 0
    loop:
        k := tok_k(cur_tok())
        if k == T_EOF:
            break
        if k == T_LPAREN:
            depth = depth + 1
            advance_tok()
            next
        if k == T_RPAREN:
            advance_tok()
            if depth == 0:
                break
            depth = depth - 1
            next
        advance_tok()

// V6 range pattern `a..=b` / `a..b` wraps the atom pattern. EXPR_RANGE layout:
// a = start literal pattern, b = end literal pattern, int_val = 1 when inclusive.
fn parse_pattern() -> int:
    p := parse_pattern_atom()
    if g_v6_mode != 0 && (check(T_DOTDOT) || check(T_DOTDOT_EQ)):
        inc: mut = 0
        if check(T_DOTDOT_EQ):
            inc = 1
        advance_tok()
        e := parse_pattern_atom()
        return alloc_node(EXPR_RANGE, p, e, 0, inc, 0, 0, ast_lo(p), ast_hi(p))
    return p

fn parse_pattern_atom() -> int:
    t := cur_tok()
    if tok_k(t) == T_UNDERSCORE:
        advance_tok()
        return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if g_v6_mode != 0 && (tok_k(t) == T_TRUE || tok_k(t) == T_FALSE):
        bv: mut = 0
        if tok_k(t) == T_TRUE:
            bv = 1
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, bv, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    if g_v6_mode != 0 && tok_k(t) == T_LT:
        // V6 named relation pattern `<f: pat, ...>`. The record is selected by
        // the scrutinee type in the checker (sentinel name here). Field syntax
        // mirrors EXPR_STRUCTPAT: a = name ni, b = first wrapper, c = count,
        // wrapper.a = subpattern, wrapper.b = field name ni.
        advance_tok()
        layout := v6_open_layout()
        vals : string, mut = alloc(8 * 8)
        names : string, mut = alloc(8 * 8)
        cnt: mut = 0
        loop:
            if layout != 0:
                v6_skip_newlines()
                if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                    break
            else:
                if tok_k(cur_tok()) == T_GT:
                    break
            if tok_k(cur_tok()) == T_DOTDOTDOT:
                // `..rest` in a relation pattern is accepted syntactically; the
                // rest binding is part of the later M1 pattern work.
                advance_tok()
                if tok_k(cur_tok()) == T_IDENT:
                    advance_tok()
                if layout == 0 && check(T_COMMA):
                    advance_tok()
                next
            fni := v6_expect_name_ni("field name in relation pattern")
            if g_v6_panic != 0:
                return -1
            if check(T_COLON_DECL):
                advance_tok()
            else:
                v6_err("expected ':' after field name in relation pattern")
                return -1
            if cnt >= 8:
                ncap := cnt * 2
                nv := alloc(ncap * 8)
                byteCopy(vals, 0, nv, 0, cnt * 8)
                vals = nv
                nn := alloc(ncap * 8)
                byteCopy(names, 0, nn, 0, cnt * 8)
                names = nn
            sub := parse_pattern()
            encodeField(vals, cnt * 8, sub, littleEndianField(8))
            encodeField(names, cnt * 8, fni, littleEndianField(8))
            cnt = cnt + 1
            if layout == 0 && check(T_COMMA):
                advance_tok()
        if layout != 0:
            v6_expect(T_DEDENT, "end of the relation pattern layout")
        v6_expect(T_GT, "'>' closing the relation pattern")
        if g_v6_panic != 0:
            return -1
        wrappers : string, mut = alloc((cnt + 1) * 8)
        i: mut = 0
        loop:
            if i >= cnt:
                break
            vn := decodeField(vals, i * 8, signedLittleEndianField(8))
            ln: mut = tok_lo(t)
            cl: mut = tok_hi(t)
            if vn >= 0:
                ln = ast_lo(vn)
                cl = ast_hi(vn)
            wl := ast_alloc(EXPR_NONE, vn, decodeField(names, i * 8, signedLittleEndianField(8)), 0, 0, 0, ln, cl)
            encodeField(wrappers, i * 8, wl, littleEndianField(8))
            i = i + 1
        w0: mut = -1
        if cnt > 0:
            w0 = decodeField(wrappers, 0, signedLittleEndianField(8))
        return alloc_node(EXPR_STRUCTPAT, v6_rel_pending_ni(), w0, cnt, 0, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_INT:
        advance_tok()
        return alloc_node(EXPR_INT, 0, 0, 0, tok_iv(t), TY_INT, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_BIGINT:
        advance_tok()
        tl := decodeField(g_tokens, t * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8))
        return alloc_node(EXPR_BIGINT, tl, 0, 0, 0, TY_INT, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_LPAREN:
        // Tuple pattern: (pat, pat, ...). EXPR_TUPLEPAT layout: a = first wrapper
        // (consecutive), b = element count. wrapper.a = subpattern, wrapper.b =
        // element index (0-based). The contract is the same as EXPR_STRUCTPAT,
        // except the second wrapper slot is positional instead of a field name.
        // Composite subpatterns occupy several nodes, so parse all subpatterns
        // first, then build contiguous wrappers. `(pat)` is grouping, exactly like
        // a parenthesized expression. Empty `()`, leading commas, and trailing
        // commas are hard parser diagnostics. An element that parse_pattern could
        // not parse (its fallback returns 0) is diagnosed here and never stored:
        // a node 0 must not reach the checker or IR as a pattern.
        advance_tok()
        if check(T_RPAREN):
            check_error(EC_P_PATTERN, "Empty tuple pattern is not supported; use '_'", tok_ln(cur_tok()), tok_cl(cur_tok()))
            advance_tok()
            return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        if check(T_COMMA):
            check_error(EC_P_PATTERN, "Unexpected token in pattern", tok_ln(cur_tok()), tok_cl(cur_tok()))
            tuplepat_recover()
            return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        cap: mut = 8
        vals : string, mut = alloc(cap * 8)
        et := cur_tok()
        e0 := parse_pattern()
        if e0 <= 0:
            check_error(EC_P_PATTERN, "Unexpected token in pattern", tok_ln(et), tok_cl(et))
            tuplepat_recover()
            return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        encodeField(vals, 0, e0, littleEndianField(8))
        pc: mut = 1
        loop:
            if check(T_COMMA):
                advance_tok()  // consume comma
                if check(T_RPAREN):
                    check_error(EC_P_PATTERN, "Trailing comma is not supported in a tuple pattern", tok_ln(cur_tok()), tok_cl(cur_tok()))
                    advance_tok()
                    return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                if check(T_COMMA):
                    check_error(EC_P_PATTERN, "Unexpected token in pattern", tok_ln(cur_tok()), tok_cl(cur_tok()))
                    tuplepat_recover()
                    return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                if check(T_EOF):
                    check_error(EC_P_BRACKET, "Missing closing ')' in tuple pattern", tok_ln(cur_tok()), tok_cl(cur_tok()))
                    return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                et2 := cur_tok()
                en := parse_pattern()
                if en <= 0:
                    check_error(EC_P_PATTERN, "Unexpected token in pattern", tok_ln(et2), tok_cl(et2))
                    tuplepat_recover()
                    return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
                if pc >= cap:
                    ncap := cap * 2
                    nv := alloc(ncap * 8)
                    byteCopy(vals, 0, nv, 0, cap * 8)
                    vals = nv
                    cap = ncap
                encodeField(vals, pc * 8, en, littleEndianField(8))
                pc = pc + 1
                next
            if check(T_RPAREN):
                advance_tok()
                break
            if check(T_EOF):
                check_error(EC_P_BRACKET, "Missing closing ')' in tuple pattern", tok_ln(cur_tok()), tok_cl(cur_tok()))
                return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
            // Missing separator between elements.
            check_error(EC_P_PATTERN, "Unexpected token in pattern", tok_ln(cur_tok()), tok_cl(cur_tok()))
            tuplepat_recover()
            return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        if pc == 1:
            // Parenthesized pattern: transparent grouping, same as `(expr)`.
            return decodeField(vals, 0, signedLittleEndianField(8))
        pf: mut = -1
        pi: mut = 0
        loop:
            if pi >= pc:
                break
            vn := decodeField(vals, pi * 8, signedLittleEndianField(8))
            ln: mut = tok_lo(t)
            cl: mut = tok_hi(t)
            if vn >= 0:
                ln = ast_lo(vn)
                cl = ast_hi(vn)
            wl := ast_alloc(EXPR_NONE, vn, pi, 0, 0, 0, 0, ln, cl)
            if pi == 0:
                pf = wl
            pi = pi + 1
        return alloc_node(EXPR_TUPLEPAT, pf, pc, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_STRING || tok_k(t) == T_INTERP:
        return parse_interp_run()
    if tok_k(t) == T_CHAR:
        advance_tok()
        return alloc_node(EXPR_CHAR, 0, 0, 0, str_intern(tok_lx(t)), TY_CHAR, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_TRUE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 1, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_FALSE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_NONE:
        // Lowercase `none` is a keyword and maps to the canonical variant name `None`.
        // Without this branch it would fall into the identifier case and become a
        // variable binding, which always matches. `Some` is an ordinary identifier
        // and takes the uppercase identifier branch below.
        advance_tok()
        return alloc_node(EXPR_ENUMPAT, str_intern("None"), 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
    if tok_k(t) == T_IDENT:
        advance_tok()
        name: mut = tok_lx(t)
        ni: mut = str_intern(name)
        // Handle Enum.Variant / Enum::Variant pattern (the internal name keeps
        // the dotted form; sh_match_pat_variant reads the last segment).
        if check(T_DOT) || check(T_PATHSEP):
            advance_tok()
            vt := advance_tok()
            name = name + "." + tok_lx(vt)
            ni = str_intern(name)
            if check(T_LPAREN):
                // Enum.Variant(subpat, ...)
                advance_tok()
                sub_first: mut = -1
                ac: mut = 0
                if !check(T_RPAREN):
                    sub_first = parse_pattern()
                    ac = 1
                    loop:
                        if !check(T_COMMA):
                            break
                        advance_tok()
                        parse_pattern()
                        ac = ac + 1
                advance_tok()
                return alloc_node(EXPR_ENUMPAT, ni, sub_first, ac, 0, 0, 0, tok_lo(t), tok_hi(t))
            return alloc_node(EXPR_ENUMPAT, ni, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        if check(T_LPAREN):
            advance_tok()
            sub_first: mut = -1
            ac: mut = 0
            if !check(T_RPAREN):
                sub_first = parse_pattern()
                ac = 1
                loop:
                    if !check(T_COMMA):
                        break
                    advance_tok()
                    parse_pattern()
                    ac = ac + 1
            advance_tok()
            return alloc_node(EXPR_ENUMPAT, ni, sub_first, ac, 0, 0, 0, tok_lo(t), tok_hi(t))
        if check(T_LBRACE):
            // Struct pattern: Name { field = pat, ... }
            // EXPR_STRUCTPAT layout: a = name index, b = first wrapper, c = field
            // count. Wrappers are contiguous; wrapper.a points to the subpattern and
            // wrapper.b is the field name index (same contract as struct literals).
            // Composite subpatterns occupy several nodes, so parse all subpatterns
            // first, then build the wrappers.
            advance_tok()
            cap: mut = 8
            vals : string, mut = alloc(cap * 8)
            names : string, mut = alloc(cap * 8)
            fc: mut = 0
            loop:
                if check(T_RBRACE) || check(T_EOF):
                    break
                ft := advance_tok()
                fni := str_intern(tok_lx(ft))
                // Struct patterns also use '=' as the field separator.
                if check(T_EQ):
                    advance_tok()
                else:
                    check_error(EC_P_STRUCT_LIT_SEP, "struct pattern field separator must be '='", tok_ln(cur_tok()), tok_cl(cur_tok()))
                if fc >= cap:
                    ncap := cap * 2
                    nv := alloc(ncap * 8)
                    byteCopy(vals, 0, nv, 0, cap * 8)
                    vals = nv
                    nn := alloc(ncap * 8)
                    byteCopy(names, 0, nn, 0, cap * 8)
                    names = nn
                    cap = ncap
                encodeField(vals, fc * 8, parse_pattern(), littleEndianField(8))
                encodeField(names, fc * 8, fni, littleEndianField(8))
                fc = fc + 1
                if check(T_COMMA):
                    advance_tok()
            advance_tok()
            ff: mut = -1
            fi2: mut = 0
            loop:
                if fi2 >= fc:
                    break
                vn := decodeField(vals, fi2 * 8, signedLittleEndianField(8))
                ln: mut = tok_lo(t)
                cl: mut = tok_hi(t)
                if vn >= 0:
                    ln = ast_lo(vn)
                    cl = ast_hi(vn)
                wl := ast_alloc(EXPR_NONE, vn, decodeField(names, fi2 * 8, signedLittleEndianField(8)), 0, 0, 0, 0, ln, cl)
                if fi2 == 0:
                    ff = wl
                fi2 = fi2 + 1
            return alloc_node(EXPR_STRUCTPAT, ni, ff, fc, 0, 0, 0, tok_lo(t), tok_hi(t))
        if is_upper_first(name):
            return alloc_node(EXPR_ENUMPAT, ni, 0, 0, 0, 0, 0, tok_lo(t), tok_hi(t))
        return alloc_node(EXPR_IDENT, 0, 0, 0, ni, 0, 0, tok_lo(t), tok_hi(t))
    advance_tok()
    return 0

// --- Top-level declarations ---

fn save_func_generics(fi: int, names: string, count: int):
    fi_set_generic_count(fi, count)
    gi: mut = 0
    loop:
        if gi >= count:
            break
        fi_set_generic_name(fi, gi, decodeField(names, gi * 8, signedLittleEndianField(8)))
        gi = gi + 1

fn save_func_gen_constrs(fi: int, constrs: string, count: int):
    // The table is sparse and indexed by fi * MAX_GENERICS + gi, and it is
    // shared by every function: a later function's high-water mark makes an
    // unwritten slot of an earlier function readable. Unwritten slots must read
    // -1; a 0 reads as a valid interned name and is treated as a real
    // constraint (bogus TG02 such as "does not satisfy interface 'import'").
    // Same policy as save_struct_gen_constrs: fill the whole row first.
    grow_gen_constr(fi * MAX_GENERICS + MAX_GENERICS)
    if fi * MAX_GENERICS + MAX_GENERICS > g_generic_constr_count:
        g_generic_constr_count = fi * MAX_GENERICS + MAX_GENERICS
    zi: mut = 0
    loop:
        if zi >= MAX_GENERICS:
            break
        encodeField(g_generic_constr, (fi * MAX_GENERICS + zi) * 8, -1, littleEndianField(8))
        zi = zi + 1
    gi: mut = 0
    loop:
        if gi >= count:
            break
        if decodeField(constrs, gi * 8, signedLittleEndianField(8)) >= 0:
            idx := fi * MAX_GENERICS + gi
            encodeField(g_generic_constr, idx * 8, decodeField(constrs, gi * 8, signedLittleEndianField(8)), littleEndianField(8))
        gi = gi + 1

// Struct and enum generic constraints use a separate index space:
// row * MAX_GENERICS + gi. This is a different buffer from the function-side
// g_generic_constr table.
// The table is sparse, so every slot in a row is first filled with -1. Otherwise
// an unwritten slot reads 0, which is a valid name index and would be treated as a
// real constraint. Each row then means "all parameter positions have known
// values". The reader still rejects idx >= count.
fn save_struct_gen_constrs(si: int, constrs: string, count: int):
    grow_sgen_constr(si * MAX_GENERICS + MAX_GENERICS)
    if si * MAX_GENERICS + MAX_GENERICS > g_sgen_constr_count:
        g_sgen_constr_count = si * MAX_GENERICS + MAX_GENERICS
    zi: mut = 0
    loop:
        if zi >= MAX_GENERICS:
            break
        encodeField(g_sgen_constr, (si * MAX_GENERICS + zi) * 8, -1, littleEndianField(8))
        zi = zi + 1
    gi: mut = 0
    loop:
        if gi >= count:
            break
        if gi >= MAX_GENERICS:
            break
        if decodeField(constrs, gi * 8, signedLittleEndianField(8)) >= 0:
            encodeField(g_sgen_constr, (si * MAX_GENERICS + gi) * 8, decodeField(constrs, gi * 8, signedLittleEndianField(8)), littleEndianField(8))
        gi = gi + 1

fn save_enum_gen_constrs(ei: int, constrs: string, count: int):
    grow_egen_constr(ei * MAX_GENERICS + MAX_GENERICS)
    if ei * MAX_GENERICS + MAX_GENERICS > g_egen_constr_count:
        g_egen_constr_count = ei * MAX_GENERICS + MAX_GENERICS
    zi: mut = 0
    loop:
        if zi >= MAX_GENERICS:
            break
        encodeField(g_egen_constr, (ei * MAX_GENERICS + zi) * 8, -1, littleEndianField(8))
        zi = zi + 1
    gi: mut = 0
    loop:
        if gi >= count:
            break
        if gi >= MAX_GENERICS:
            break
        if decodeField(constrs, gi * 8, signedLittleEndianField(8)) >= 0:
            encodeField(g_egen_constr, (ei * MAX_GENERICS + gi) * 8, decodeField(constrs, gi * 8, signedLittleEndianField(8)), littleEndianField(8))
        gi = gi + 1

fn add_func(name: string, pc: int, rt: int, an: int) -> int:
    idx := g_func_count
    grow_funcs(idx + 1)
    grow_func_ret(idx + 1)
    encodeField(g_func_ret_ti, idx * 8, -2, littleEndianField(8))
    if idx + 1 > g_func_ret_count:
        g_func_ret_count = idx + 1
    ni := str_intern(name)
    fi_set_name(idx, ni)
    func_set_link(idx, ni)
    fi_set_param_count(idx, pc)
    fi_set_return_type(idx, rt)
    fi_set_ast_node(idx, an)
    g_func_count = idx + 1
    return idx

fn add_struct(name: string, decl_line: int) -> int:
    idx := g_struct_count
    grow_structs(idx + 1)
    ni := str_intern(name)
    base := idx * ESZ_STRUCTINFO
    // Zero the entire struct entry
    zi: mut = 0
    loop:
        if zi >= ESZ_STRUCTINFO:
            break
        byteStore(g_structs, base + zi, 0)
        zi = zi + 1
    encodeField(g_structs, base + OFF_SI_NAME, ni, littleEndianField(8))
    encodeField(g_structs, base + OFF_SI_DECL_LINE, decl_line, littleEndianField(8))
    // Field storage starts at the side table high-water mark. Writes use base +
    // index; si_commit_fields commits the range at the end of the body.
    si_set_field_base(idx, g_si_f_used)
    g_struct_count = idx + 1
    return idx

fn add_enum(name: string, decl_line: int) -> int:
    idx := g_enum_count
    grow_enums(idx + 1)
    ni := str_intern(name)
    base := idx * ESZ_ENUMINFO
    // Zero the entire enum entry
    zi: mut = 0
    loop:
        if zi >= ESZ_ENUMINFO:
            break
        byteStore(g_enums, base + zi, 0)
        zi = zi + 1
    encodeField(g_enums, base + OFF_EI_NAME, ni, littleEndianField(8))
    encodeField(g_enums, base + OFF_EI_DECL_LINE, decl_line, littleEndianField(8))
    // Variant storage starts at the side table high-water mark. Writes use base +
    // index; ei_commit_variants commits the range at the end of the body.
    ei_set_variant_base(idx, g_ei_v_used)
    g_enum_count = idx + 1
    return idx

fn extract_hotpatch_ver(args_node: int) -> int:
    if args_node < 0:
        return -1
    arg: mut = args_node
    loop:
        if arg < 0:
            break
        expr := ast_a(arg)
        k := ast_kind(expr)
        if k == EXPR_ASSIGN:
            name_ni := ast_a(expr)
            name := istr_get(name_ni)
            val_node := ast_b(expr)
            if streq(name, "ver") != 0:
                return ast_int_val(val_node)
        arg = ast_b(arg)
    return -1

// Parse function tail tags: `fn f(...) -> T, pub:`. Tags live after the
// signature and before the body colon, matching the declaration label style.
fn parse_fn_tail_tags() -> int:
    pub_flag: mut = 0
    if !check(T_COMMA):
        return 0
    advance_tok()
    loop:
        if check(T_COLON_BLOCK) || check(T_EQ) || at_line_end() != 0:
            break
        tag_t := advance_tok()
        tag := tok_lx(tag_t)
        if tag == "pub":
            pub_flag = 1
        else:
            check_error(EC_TA_UNKNOWN_TAG, "unknown function tag '" + tag + "'", tok_ln(tag_t), tok_cl(tag_t))
        if !check(T_COMMA):
            break
        advance_tok()
    return pub_flag

// Replace `Self` type nodes with the enclosing impl type. Runs during parsing so
// declaration collection never sees an unresolved `Self`. Wrapper type nodes
// (`*Self`, `Self?`, `[Self]`, tuples) are followed.
fn rewrite_self_type(node: int, impl_ni: int):
    if node < 0 || impl_ni < 0:
        return
    k := ast_kind(node)
    if k == EXPR_IDENT:
        if streq(istr_get(ast_int_val(node)), "Self") != 0:
            ast_set_int_val(node, impl_ni)
        return
    if k == EXPR_REFTYPE || k == EXPR_PTRTYPE || k == EXPR_OPTIONAL || k == EXPR_ARRAY:
        rewrite_self_type(ast_a(node), impl_ni)
        return

// V6 接收者探测（Λ0 构建路径）：`self`/`this`、`&self`/`&this`、
// `&mut self`/`&mut this`。返回 0 = 不是接收者，1 = 值接收者，2 = 引用，
// 3 = 可变引用。`this` 在 lexer 里是上下文关键字（IDENT），只有 v6 模式接收。
fn v6_receiver_spells_self() -> int:
    k0 := tok_k(cur_tok())
    if k0 == T_SELF:
        return 1
    if k0 == T_AMPERSAND:
        k1 := tok_k(cur_tok() + 1)
        if k1 == T_SELF:
            return 1
        if k1 == T_MUT && tok_k(cur_tok() + 2) == T_SELF:
            return 1
    return 0

fn v6_receiver_kind() -> int:
    k0 := tok_k(cur_tok())
    if k0 == T_SELF:
        return 1
    if k0 == T_IDENT && streq(tok_lx(cur_tok()), "this") != 0:
        return 1
    if k0 == T_AMPERSAND:
        k1 := tok_k(cur_tok() + 1)
        if k1 == T_SELF:
            return 2
        if k1 == T_IDENT && streq(tok_lx(cur_tok() + 1), "this") != 0:
            return 2
        if k1 == T_MUT:
            k2 := tok_k(cur_tok() + 2)
            if k2 == T_SELF:
                return 3
            if k2 == T_IDENT && streq(tok_lx(cur_tok() + 2), "this") != 0:
                return 3
    return 0

// Λ0 build path: V6 type node -> legacy type node. The legacy parser consumes
// the V6 source directly for self-hosting, so named-relation field types
// (base/path/reference/optional/inferred) must use legacy type shapes.
fn v6_type_to_legacy(node: int) -> int:
    if node < 0:
        return -1
    k := ast_kind(node)
    if k == 0:
        return node
    if k == V6_BASE_TYPE:
        name := istr_get(ast_int_val(node))
        tv: mut = TY_UNIT
        if streq(name, "int") != 0:
            tv = TY_INT
        else if streq(name, "dex") != 0:
            tv = TY_DEX
        else if streq(name, "bool") != 0:
            tv = TY_BOOL
        else if streq(name, "string") != 0:
            tv = TY_STRING
        else if streq(name, "char") != 0:
            tv = TY_CHAR
        else if streq(name, "never") != 0:
            tv = TY_NEVER
        else if streq(name, "dyn") != 0:
            tv = TI_DYN
        return alloc_node(0, 0, 0, 0, 0, tv, 0, ast_lo(node), ast_hi(node))
    if k == V6_INFERRED_TYPE:
        return -1
    if k == V6_PATH_TYPE:
        lst := ast_a(node)
        n := v6_list_count(lst)
        if n <= 0:
            return -1
        last := v6_list_at(lst, n - 1)
        return alloc_node(EXPR_IDENT, 0, 0, 0, ast_int_val(last), 0, 0, ast_lo(node), ast_hi(node))
    if k == V6_REF_TYPE:
        return alloc_node(EXPR_REFTYPE, v6_type_to_legacy(ast_a(node)), 0, 0, ast_int_val(node), 0, 0, ast_lo(node), ast_hi(node))
    if k == V6_OPTIONAL_TYPE:
        return alloc_node(EXPR_OPTIONAL, v6_type_to_legacy(ast_a(node)), 0, 0, 0, 0, 0, ast_lo(node), ast_hi(node))
    return node

// Λ0 build path: `type S = <fields...>` registers the record layout in the
// existing struct side table. D5 (aliases carry no nominal identity) and
// structural compatibility are M1 concerns; Λ0 needs the layout.
fn v6_register_named_relation_struct(name: string, rel: int, line: int) -> int:
    si := add_struct(name, line)
    if si < 0:
        return si
    lst := ast_a(rel)
    n := v6_list_count(lst)
    fc: mut = 0
    loop:
        if fc >= n:
            break
        pair := v6_list_at(lst, fc)
        fty := v6_type_to_legacy(ast_a(pair))
        si_set_field_name(si, fc, ast_int_val(pair))
        si_set_field_type(si, fc, unpack_type(fty))
        si_set_field_type_node(si, fc, fty)
        si_set_field_pub(si, fc, 0)
        fc = fc + 1
    encodeField(g_structs, si * ESZ_STRUCTINFO + OFF_SI_FIELD_COUNT, fc, littleEndianField(8))
    si_commit_fields(si, fc)
    return si

// Λ0 build path: resolve a named relation literal `<f: v, ...>` to the record
// whose field-name set matches. No match / multiple matches = -1 (fail loud).
fn v6_struct_name_for_relation(rel: int) -> int:
    lst := ast_a(rel)
    n := v6_list_count(lst)
    matched: mut = 0
    hit: mut = -1
    si: mut = 0
    loop:
        if si >= g_struct_count:
            if matched == 0:
                return -1
            if matched > 1:
                // Two declared records share the same field-name set. The
                // parser cannot choose soundly; checker-side expected-type
                // propagation resolves it (M1) or diagnoses the ambiguity.
                return -2
            return hit
        if si_field_count(si) == n:
            ok: mut = 1
            i: mut = 0
            loop:
                if i >= n:
                    break
                fni := ast_int_val(v6_list_at(lst, i))
                found: mut = 0
                j: mut = 0
                loop:
                    if j >= n:
                        break
                    if si_field_name(si, j) == fni:
                        found = 1
                        break
                    j = j + 1
                if found == 0:
                    ok = 0
                    break
                i = i + 1
            if ok != 0:
                matched = matched + 1
                if hit < 0:
                    hit = si_name(si)
        si = si + 1
    return -1

// Sentinel type name for an ambiguous named relation literal. It is not an
// identifier, so user code cannot collide with it; the checker replaces it with
// the expected record (M1 expected-type propagation) or reports ambiguity.
fn v6_rel_pending_ni() -> int:
    return str_intern("$v6.pending_named_relation")

fn parse_body(pdiag: string, fn_name: string, fn_ni: int, fn_line: int, fn_col: int, hotpatch_ver: int, impl_type_ni: int, impl_type_node: int):
    gnames : string, mut
    gnames_cap : int, mut
    gnames = alloc(64 * 8)
    gnames_cap = 64
    gconstrs : string, mut
    gconstrs_cap : int, mut
    gconstrs = alloc(64 * 8)
    gconstrs_cap = 64
    gc: mut = 0

    advance_tok() // (
    pf: mut = -1
    pc: mut = 0
    if !check(T_RPAREN):
        loop:
            // Handle self/&self/&mut self params; V6 spells the receiver `this`.
            recv := v6_receiver_kind()
            if recv != 0:
                if v6_receiver_spells_self() != 0:
                    legacy_forbid("'self'/'&self' receivers are v4 syntax; use 'this'/'&this'", cur_tok())
                pt := cur_tok()
                advance_tok()                 // receiver token
                if recv == 2:
                    advance_tok()             // `self`
                if recv == 3:
                    advance_tok()             // `mut`
                    advance_tok()             // `self`
                stn: mut = -1
                stv: mut = TY_UNIT
                // The receiver never spells its type: the enclosing `impl Type`
                // binds it. `self: T` was only a compatibility form.
                if check(T_COLON_DECL):
                    check_error(EC_P_EXPECTED, "`self` receiver does not take a type annotation; the type comes from the enclosing impl", tok_ln(pt), tok_cl(pt))
                    advance_tok()
                    parse_type()
                if impl_type_ni < 0:
                    check_error(EC_P_EXPECTED, "`self` is only allowed in an impl method", tok_ln(pt), tok_cl(pt))
                else:
                    stn = impl_type_node
                    if ast_kind(stn) == 0:
                        stv = ast_type_val(stn)
                if pf < 0:
                    pf = g_ast_count
                alloc_node(EXPR_PARAM, str_intern("self"), 0, 0, recv, stv, stn, tok_lo(pt), tok_hi(pt))
                pc = pc + 1
                if !check(T_COMMA):
                    break
                advance_tok()
                next
            // Variadic: ...name:type
            if check(T_DOTDOTDOT):
                advance_tok()
                vt := advance_tok()
                vn := str_intern(tok_lx(vt))
                advance_tok()
                vty := parse_type()
                if pf < 0:
                    pf = g_ast_count
                alloc_node(EXPR_PARAM, vn, 0, 0, -1, 0, vty, tok_lo(vt), tok_hi(vt))
                pc = pc + 1
                if !check(T_COMMA):
                    break
                advance_tok()
                next
            pt := advance_tok()
            pn := str_intern(tok_lx(pt))
            pty: mut = -1
            if check(T_COLON_DECL):
                advance_tok()
                if check(T_DOT) || check(T_AUTO):
                    advance_tok()
                else:
                    pty = parse_type()
                    rewrite_self_type(pty, impl_type_ni)
            // V4: an omitted type or `.`/auto makes the parameter an implicit
            // type variable. The existing monomorph engine consumes it because
            // it is registered in the function's generic list before add_func.
            if pty < 0:
                if gc >= MAX_GENERICS:
                    check_error(EC_P_GENERIC_LIST, "too many inferred type parameters (max " + intStr(MAX_GENERICS) + ")", tok_ln(pt), tok_cl(pt))
                    pty = alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, tok_lo(pt), tok_hi(pt))
                else:
                    ini := str_intern("__infer" + intStr(g_infer_name_seq))
                    g_infer_name_seq = g_infer_name_seq + 1
                    encodeField(gnames, gc * 8, ini, littleEndianField(8))
                    encodeField(gconstrs, gc * 8, -1, littleEndianField(8))
                    gc = gc + 1
                    pty = alloc_node(EXPR_IDENT, 0, 0, 0, ini, 0, 0, tok_lo(pt), tok_hi(pt))
            if pf < 0:
                pf = g_ast_count
            alloc_node(EXPR_PARAM, pn, 0, 0, 0, unpack_type(pty), pty, tok_lo(pt), tok_hi(pt))
            pc = pc + 1
            if !check(T_COMMA):
                break
            advance_tok()
    advance_tok() // )
    rt: mut = 0
    rtv: mut = TY_UNIT
    ret_omitted: mut = 0
    if check(T_ARROW):
        advance_tok() // ->
        rt = parse_type()
        rewrite_self_type(rt, impl_type_ni)
        rtv = unpack_type(rt)
    else:
        // Defer return inference until the body is parsed. Only a function with
        // a value return becomes generic over `__ret`; void functions (no
        // `return expr`) must keep their non-generic identity for CCR/purity.
        ret_omitted = 1

    // Function tail tags: `fn f(...) -> T, pub:`.
    pub_flag: mut = parse_fn_tail_tags()
    // V6 `@[!pub]` label immediately before the declaration (Λ0 build path).
    if g_v6_mode != 0 && g_v6_pending_pub != 0:
        pub_flag = 1
        g_v6_pending_pub = 0

    // Spec annotations (#check / #ensure) appear between the signature and the body.
    // Record their start index, then backfill each row with the fn_node index after
    // the function node is allocated. The node index is unique; a function name is
    // not, because methods and multiple impls can share names.
    spec_start := g_spec_count
    tac_start := g_tac_count
    parse_spec_annotations(pdiag, fn_ni, 0)   // inline 形（兼容）：注解后紧跟 `:`，不要求行尾

    // Loop annotations inside the body need the owning function name for their
    // VC rows. Nested function declarations are rejected, so a simple save /
    // restore around body parsing is enough.
    saved_parse_fn := g_parse_cur_fn_ni
    g_parse_cur_fn_ni = fn_ni
    body: mut = -1
    body_ast_start := g_ast_count
    body_value: mut = 0
    // A body starts with a trailing colon (T_COLON_BLOCK) and a region. A
    // declaration without a body, such as an extern function, ends at a line
    // boundary. A function body is always in statement position, so a trailing bare
    // expression is wrapped in EXPR_STMT and the block type is unit. Values leave a
    // function only through an explicit return.
    sx_cat := sx_label_category(g_v6_pending_labels)
    if sx_cat >= 0:
        // M4 batch 3: a `syntax(...)` function's body is the rule, not runtime
        // code. The function declaration itself stays inert.
        sx_head := cur_tok()
        sx_line := tok_ln(sx_head)
        sx_col := tok_cl(sx_head)
        sx_open: mut = 0
        if tok_k(sx_head) == T_COLON_BLOCK || tok_k(sx_head) == T_COLON_DECL:
            sx_open = expect_region_head(pdiag)
        else:
            check_error(EC_P_EXPECTED, "expected ':' before the syntax rule body", sx_line, sx_col)
        body = sx_parse_rule(pdiag, g_v6_pending_labels, sx_cat, fn_ni, sx_line, sx_col)
        if sx_open != 0:
            skip_newlines()
            close_region(pdiag)
    else if at_line_end() != 0:
        body = -1
    else if check(T_EQ):
        // `fn f() = expr` is an expression body; the right-hand side is an
        // expression position.
        advance_tok()
        g_want_value = 1
        body_value = 1
        body = parse_expr(pdiag)
    else:
        g_want_value = 0
        // Spec annotations may appear at the start of the function region, before
        // the statements. Consume the region head here, read #check / #ensure, then
        // parse the statements. parse_block cannot do this because it starts after
        // the annotations. The inline form, with annotations between the signature
        // and the colon, is kept for compatibility with tests/spec.
        head := cur_tok()
        if expect_region_head(pdiag) == 0:
            // Empty function body: no items, no value, block type unit.
            body = alloc_node(EXPR_BLOCK, g_block_stmt_count, 0, 0, 0, 0, 0, tok_lo(head), tok_hi(head))
        else:
            parse_spec_annotations(pdiag, fn_ni, 1)   // 文档形：注解独占一行
            body = parse_block_items(pdiag, head)
    g_parse_cur_fn_ni = saved_parse_fn
    // A value return in the body turns an omitted return type into `__ret`.
    // Bare `return` and void bodies stay non-generic.
    if ret_omitted != 0 && body_value == 0:
        bi: mut = body_ast_start
        loop:
            if bi >= g_ast_count:
                break
            if ast_kind(bi) == EXPR_RETURN && ast_a(bi) >= 0:
                body_value = 1
                break
            bi = bi + 1
    if ret_omitted != 0 && body_value != 0 && gc < MAX_GENERICS:
        rni := str_intern("__ret" + intStr(g_infer_name_seq))
        g_infer_name_seq = g_infer_name_seq + 1
        encodeField(gnames, gc * 8, rni, littleEndianField(8))
        encodeField(gconstrs, gc * 8, -1, littleEndianField(8))
        gc = gc + 1
        rt = alloc_node(EXPR_IDENT, 0, 0, 0, rni, 0, 0, fn_line, fn_col)
    fn_node := alloc_node(EXPR_FN, fn_ni, pf, pc, rtv + hotpatch_ver * 256 + pub_flag * 65536, rt, body, fn_line, fn_col)
    // Backfill this function's annotation rows with fn_node.
    spec_patch: mut = spec_start
    loop:
        if spec_patch >= g_spec_count:
            break
        spec_set_fnode(spec_patch, fn_node)
        spec_patch = spec_patch + 1
    tac_patch: mut = tac_start
    loop:
        if tac_patch >= g_tac_count:
            break
        tac_set_fnode(tac_patch, fn_node)
        tac_patch = tac_patch + 1
    // FuncInfo.param_types is a fixed inline slot array of MAX_FN_PARAMS entries.
    // A larger signature cannot be represented, so reject it instead of truncating
    // or writing past the end. An out-of-bounds write previously corrupted ast_node
    // and produced TF01 with a broken binary.
    if pc > MAX_FN_PARAMS:
        check_error(EC_P_TOO_MANY_PARAMS, "Function has too many parameters (" + intStr(pc) + " > " + intStr(MAX_FN_PARAMS) + ")", fn_line, fn_col)
    fi := add_func(fn_name, pc, rtv, fn_node)
    if fi >= 0 && g_v6_pending_labels >= 0:
        grow_fn_labels(g_fn_label_count + 1)
        encodeField(g_fn_labels, g_fn_label_count * 16, fi, littleEndianField(8))
        encodeField(g_fn_labels, g_fn_label_count * 16 + 8, g_v6_pending_labels, littleEndianField(8))
        g_fn_label_count = g_fn_label_count + 1
        g_v6_pending_labels = -1
    if fi >= 0 && gc > 0:
        save_func_generics(fi, gnames, gc)
        save_func_gen_constrs(fi, gconstrs, gc)
    // Store parameter types in FuncInfo. pc > MAX_FN_PARAMS was rejected above;
    // the explicit skip here and the bounds check in fi_set_param_type are a second
    // guard.
    if fi >= 0 && pc <= MAX_FN_PARAMS:
        pstore_i: mut = 0
        pstore_n: mut = pf
        loop:
            if pstore_i >= pc:
                break
            if pstore_n < 0:
                break
            if ast_kind(pstore_n) == EXPR_PARAM:
                fi_set_param_type(fi, pstore_i, ast_type_val(pstore_n))
                pstore_i = pstore_i + 1
            pstore_n = pstore_n + 1

// Spec annotations #check(expr) and #ensure(expr) appear between a function
// signature and its body. See docs/maintainer/design/spec-design.md section 4.
// check and ensure are not keywords: the repository already has `fn check` and the
// CLI subcommand "check". Both are compared as lexemes, and the token after # is
// T_IDENT.
// Expressions use parse_expr and land in g_ast, but the body does not reference
// them and they do not enter g_block_stmts, so IR generation never reaches them
// and the emitted image is unchanged. Rows go to the spec_add side table for the
// checker and dump.
// Malformed forms report EC_V_* errors and stop without consuming the rest; the
// outer parser then reports a second signal. The function serves two positions:
//   inline: between the signature and ':', annotations on the same line,
//           need_eol=0 because the next token is T_COLON_BLOCK;
//   documented: at the start of the function region, one annotation per line,
//           need_eol=1. skip_newlines at the loop end allows a multi-line chain.
fn proof_tactic_kind(nm: string) -> int:
    if streq(nm, "induct") != 0:
        return 1
    if streq(nm, "cases") != 0:
        return 2
    if streq(nm, "simp") != 0:
        return 3
    // Recognized but not implemented proof tactics. They are recorded as
    // unsupported and diagnosed, never treated as proved.
    if streq(nm, "unfold") != 0 || streq(nm, "rewrite") != 0 || streq(nm, "apply") != 0:
        return 4
    if streq(nm, "exists") != 0 || streq(nm, "ring") != 0 || streq(nm, "field") != 0:
        return 4
    if streq(nm, "lia") != 0 || streq(nm, "lra") != 0 || streq(nm, "nia") != 0 || streq(nm, "nra") != 0:
        return 4
    if streq(nm, "bitvec") != 0 || streq(nm, "congruence") != 0 || streq(nm, "sat") != 0 || streq(nm, "smt") != 0:
        return 4
    if streq(nm, "budget") != 0:
        return 4
    return -1

fn parse_spec_annotations(pdiag: string, fn_ni: int, need_eol: int):
    loop:
        if !check(T_HASH):
            break
        at_line := tok_ln(cur_tok())
        at_col := tok_cl(cur_tok())
        advance_tok()  // '#'
        if tok_k(cur_tok()) != T_IDENT:
            check_error(EC_V_BAD_TAG, "Expected annotation name after '#'", at_line, at_col)
            return
        an_name: mut = tok_lx(cur_tok())
        tk := proof_tactic_kind(an_name)
        if tk >= 0:
            advance_tok()  // tactic name
            arg_ni: mut = -1
            if check(T_LPAREN):
                advance_tok()
                if tk == 1 || tk == 2:
                    if tok_k(cur_tok()) != T_IDENT:
                        check_error(EC_V_ANN_SYNTAX, "Expected identifier argument for '#" + an_name + "'", at_line, at_col)
                        return
                    arg_ni = str_intern(tok_lx(cur_tok()))
                    advance_tok()
                else:
                    depth: mut = 1
                    loop:
                        if depth <= 0 || tok_k(cur_tok()) == T_EOF:
                            break
                        kk := tok_k(cur_tok())
                        if kk == T_LPAREN:
                            depth = depth + 1
                        else if kk == T_RPAREN:
                            depth = depth - 1
                        advance_tok()
                if !check(T_RPAREN):
                    check_error(EC_V_ANN_SYNTAX, "Expected ')' to close '#" + an_name + "' tactic", at_line, at_col)
                    return
                advance_tok()
            else if tk == 1 || tk == 2:
                check_error(EC_V_ANN_SYNTAX, "Expected '(' after '#" + an_name + "'", at_line, at_col)
                return
            if need_eol != 0 && at_line_end() == 0:
                check_error(EC_V_ANN_SYNTAX, "Expected end of line after '#" + an_name + "' tactic", at_line, at_col)
                return
            tac_add(tk, str_intern(an_name), arg_ni, at_line, at_col)
            skip_newlines()
            next
        kind: mut = -1
        if streq(an_name, "check") != 0:
            kind = 0
        else if streq(an_name, "ensure") != 0:
            kind = 1
        if kind < 0:
            check_error(EC_V_BAD_TAG, "Unknown annotation '#" + an_name + "' (expected '#check' or '#ensure')", at_line, at_col)
            return
        advance_tok()  // 标注名
        if !check(T_LPAREN):
            check_error(EC_V_ANN_SYNTAX, "Expected '(' after '#" + an_name + "'", at_line, at_col)
            return
        advance_tok()  // '('
        saved_spec_mode := g_spec_expr_mode
        g_spec_expr_mode = 1
        expr := parse_spec_expr(pdiag)
        g_spec_expr_mode = saved_spec_mode
        if !check(T_RPAREN):
            check_error(EC_V_ANN_SYNTAX, "Expected ')' to close '#" + an_name + "' annotation", at_line, at_col)
            return
        advance_tok()  // ')'
        // A documented annotation must be alone on its line. Report a coded V03
        // diagnostic, not add_error: an uncoded message is hidden by
        // run_frontend's early return on g_diag_count > 0 and never reaches the
        // user. tests/spec/t2_neg_inbody.cr is the negative case.
        if need_eol != 0 && at_line_end() == 0:
            check_error(EC_V_ANN_SYNTAX, "Expected end of line after '#" + an_name + "' annotation", at_line, at_col)
            return
        spec_add(fn_ni, kind, expr, at_line, at_col, 0, 0)
        // Skip newlines between annotations only. A NEWLINE before the first
        // annotation belongs to the preceding body-less declaration; consuming it
        // here would make the caller see a non-boundary.
        skip_newlines()

// `#invariant(expr)` / `#variant(expr)` at the start of a loop body (§13.2).
// The row carries the loop token line/col as its graph site; checking only
// records the obligation for now (init/preserve/exit splitting is later M3).
// Accepted only while g_parse_loop_ann_ok == 1, which parse_loop_body sets for
// the direct body of loop/while/for.
fn parse_loop_annotation(pdiag: string):
    at_line := tok_ln(cur_tok())
    at_col := tok_cl(cur_tok())
    advance_tok()  // '#'
    if tok_k(cur_tok()) != T_IDENT:
        check_error(EC_V_BAD_TAG, "Expected annotation name after '#'", at_line, at_col)
        return
    an_name := tok_lx(cur_tok())
    kind: mut = -1
    if streq(an_name, "invariant") != 0:
        kind = 2
    else if streq(an_name, "variant") != 0:
        kind = 3
    if kind < 0:
        check_error(EC_V_BAD_TAG, "Unknown loop annotation '#" + an_name + "' (expected '#invariant' or '#variant')", at_line, at_col)
        return
    advance_tok()  // 标注名
    if !check(T_LPAREN):
        check_error(EC_V_ANN_SYNTAX, "Expected '(' after '#" + an_name + "'", at_line, at_col)
        return
    advance_tok()  // '('
    saved_spec_mode := g_spec_expr_mode
    g_spec_expr_mode = 1
    expr := parse_spec_expr(pdiag)
    g_spec_expr_mode = saved_spec_mode
    if !check(T_RPAREN):
        check_error(EC_V_ANN_SYNTAX, "Expected ')' to close '#" + an_name + "' annotation", at_line, at_col)
        return
    advance_tok()  // ')'
    if at_line_end() == 0:
        check_error(EC_V_ANN_SYNTAX, "Expected end of line after '#" + an_name + "' annotation", at_line, at_col)
        return
    if g_parse_cur_fn_ni < 0:
        check_error(EC_V_BAD_TAG, "Loop annotation is only valid inside a function body", at_line, at_col)
        return
    // Split source obligations into their CSR1 sub-kinds:
    //   #invariant -> init(2) / preserve(3) / exit(4)
    //   #variant   -> well_founded(5) / decrease(6)
    if kind == 2:
        spec_add(g_parse_cur_fn_ni, SPEC_KIND_INVARIANT_INIT, expr, at_line, at_col, g_parse_loop_line, g_parse_loop_col)
        spec_set_loop_var(g_spec_count - 1, g_parse_loop_var_ni)
        spec_add(g_parse_cur_fn_ni, SPEC_KIND_INVARIANT_PRESERVE, expr, at_line, at_col, g_parse_loop_line, g_parse_loop_col)
        spec_set_loop_var(g_spec_count - 1, g_parse_loop_var_ni)
        spec_add(g_parse_cur_fn_ni, SPEC_KIND_INVARIANT_EXIT, expr, at_line, at_col, g_parse_loop_line, g_parse_loop_col)
        spec_set_loop_var(g_spec_count - 1, g_parse_loop_var_ni)
    else:
        spec_add(g_parse_cur_fn_ni, SPEC_KIND_VARIANT_WELLFOUNDED, expr, at_line, at_col, g_parse_loop_line, g_parse_loop_col)
        spec_set_loop_var(g_spec_count - 1, g_parse_loop_var_ni)
        spec_add(g_parse_cur_fn_ni, SPEC_KIND_VARIANT_DECREASE, expr, at_line, at_col, g_parse_loop_line, g_parse_loop_col)
        spec_set_loop_var(g_spec_count - 1, g_parse_loop_var_ni)
    skip_newlines()

fn parse_ffi_annotation(pdiag: string)-> int:
    // Current token is T_AT; consume it and parse @ffi("lang")
    advance_tok() // skip @
    if tok_k(cur_tok()) != T_IDENT:
        add_error(pdiag, "expected ffi")
        return -1
    lex := tok_lx(cur_tok())
    if streq(lex, "ffi") == 0:
        add_error(pdiag, "expected ffi")
        return -1
    advance_tok()
    // Expect ( "lang_name" )
    if tok_k(cur_tok()) != T_LPAREN:
        add_error(pdiag, "expected (")
        return -1
    advance_tok()
    if tok_k(cur_tok()) != T_STRING:
        add_error(pdiag, "expected string literal for FFI language")
        return -1
    lang_ni := str_intern(tok_lx(cur_tok()))
    advance_tok()
    if tok_k(cur_tok()) != T_RPAREN:
        add_error(pdiag, "expected )")
        return -1
    advance_tok()
    return lang_ni

fn legacy_forbid(msg: string, t: int):
    if g_legacy_mode == 0:
        check_error(EC_P_EXPECTED, msg, tok_ln(t), tok_cl(t))

fn parse_declaration(pdiag: string):
    hotpatch_ver: mut = 0
    lead_ffi_ni: mut = -1

    // M4 batch 2: top-level `@comptime:` declaration. The body is executed once
    // by the checker after declaration/type facts are established; it does not
    // enter IR generation. Declaration generation is not part of this batch.
    if g_v6_mode != 0:
        if tok_k(cur_tok()) == T_AT:
            if v6_tok_k_at(g_token_pos + 1) == T_IDENT:
                if streq(tok_lx(g_token_pos + 1), "comptime") != 0:
                    n2 := v6_tok_k_at(g_token_pos + 2)
                    if n2 == T_COLON_BLOCK || n2 == T_COLON_DECL:
                        t0 := cur_tok()
                        advance_tok()   // @
                        advance_tok()   // comptime
                        g_comptime_region_depth = g_comptime_region_depth + 1
                        body := parse_block(pdiag)
                        g_comptime_region_depth = g_comptime_region_depth - 1
                        dn := alloc_node(EXPR_COMPTIME_DECL, body, 0, 0, 0, 0, 0, tok_lo(t0), tok_hi(t0))
                        grow_comptime_decls(g_comptime_decl_count + 1)
                        encodeField(g_comptime_decls, g_comptime_decl_count * 8, dn, littleEndianField(8))
                        g_comptime_decl_count = g_comptime_decl_count + 1
                        return

    // V6 function label groups: `@[!pub]` before a top-level function. The
    // legacy parser records the single semantic bit the build consumes
    // (public/exported) and leaves the remaining M0 labels to the syntax face.
    if g_v6_mode != 0 && tok_k(cur_tok()) == T_AT && v6_tok_k_at(g_token_pos + 1) == T_LBRACKET:
        lbls := v6_parse_label_groups()
        if g_v6_panic != 0:
            // The malformed group must still make progress, otherwise parse_all
            // retries the same token forever. Drop the rest of its line and let
            // the top-level recovery report the remaining tokens.
            loop:
                k := tok_k(cur_tok())
                if k == T_EOF || k == T_NEWLINE:
                    break
                advance_tok()
            return
        flags := v6_labels_flags(lbls)
        // Keep the full label group for M4 execution-domain/syntax validation;
        // it is attached to the FuncInfo once the declaration is parsed.
        g_v6_pending_labels = lbls
        if v6_has_flag(flags, V6_LABEL_PUB) != 0:
            g_v6_pending_pub = 1
        hv := v6_label_hotpatch_ver(lbls)
        if hv >= 0:
            hotpatch_ver = hv
        skip_newlines()
        if tok_k(cur_tok()) != T_FN:
            check_error(EC_P_EXPECTED, "function label groups only apply to functions", tok_ln(cur_tok()), tok_cl(cur_tok()))
            g_v6_pending_pub = 0
            g_v6_pending_labels = -1
            return

    // Top-level declarations may have leading @ annotations, one or more, each on
    // its own line. The allowed forms are:
    //   @ffi("Python") or @ffi("Java") before extern fn
    //   @hotpatch(ver=1) or @hotpatch(ver=2) before fn
    //   @preferredDomain(gpu) before fn
    //   @executionDomain(fpgaA) before flow
    // Any other name reports V02 here. A typo such as @hotpach must not be silently
    // dropped. @inline, @section, @fast, @NoBoundsCheck, and @sizeOf are
    // expression or statement annotations and do not belong in this position.
    loop:
        if !check(T_AT):
            break
        at_line := tok_ln(cur_tok())
        at_col := tok_cl(cur_tok())
        saved_ast := g_ast_count
        annotation := parse_expr(pdiag)
        k := ast_kind(annotation)
        an_name_ni: mut = -1
        an_args: mut = -1
        if k == EXPR_CALL:
            callee := ast_a(annotation)
            if ast_kind(callee) == EXPR_AT:
                an_name_ni = ast_a(callee)
                an_args = ast_b(annotation)
        else if k == EXPR_AT:
            an_name_ni = ast_a(annotation)
        an_name: mut = ""
        if an_name_ni >= 0:
            an_name = istr_get(an_name_ni)
        // Merge known and unknown annotations through a flag. An empty else-if
        // branch is not expressible in a region.
        known: mut = 0
        if streq(an_name, "hotpatch") != 0:
            known = 1
            hv := extract_hotpatch_ver(an_args)
            if hv >= 0:
                hotpatch_ver = hv
            else:
                hotpatch_ver = 1
        else if streq(an_name, "ffi") != 0:
            known = 1
            // @ffi("lang") before extern fn: the language name is the first string
            // argument.
            if an_args >= 0 && ast_kind(an_args) == EXPR_ARG:
                s := ast_a(an_args)
                if s >= 0 && ast_kind(s) == EXPR_STRING:
                    lead_ffi_ni = ast_int_val(s)
        else if streq(an_name, "preferredDomain") != 0:
            known = 1
        else if streq(an_name, "executionDomain") != 0:
            known = 1
        if known == 0:
            check_error(EC_V_BAD_TAG, "Unknown top-level '@" + an_name + "' annotation (expected '@hotpatch' / '@ffi' / '@preferredDomain' / '@executionDomain')", at_line, at_col)
        g_ast_count = saved_ast
        skip_newlines()

    ip: mut = 0
    if g_v6_mode != 0 && g_v6_pending_pub != 0:
        ip = 1
    if check(T_PUB):
        legacy_forbid("'pub' before a declaration is v4 syntax; use the '@[!pub]' label group", cur_tok())
        ip = 1
        advance_tok()

    // extern fn declaration (FFI)
    if check(T_EXTERN):
        t: mut = cur_tok()
        advance_tok()
        ffi_lang_ni: mut = lead_ffi_ni   // 前导 `@ffi("…")`（§13.5 文档形）
        // 兼容旧形（注解夹在 `extern` 与 `fn` 之间）
        if check(T_AT):
            ffi_lang_ni = parse_ffi_annotation(pdiag)
        // Expect fn keyword
        if tok_k(cur_tok()) != T_FN:
            add_error(pdiag, "expected 'fn' after extern")
            return
        advance_tok()
        // Parse function name
        nt := advance_tok()
        name := tok_lx(nt)
        fn_name_ni := str_intern(name)
        // Parse param list: (name: type, ...)
        advance_tok() // (
        first_param: mut = -1
        param_count: mut = 0
        // The C ABI has no optional representation, so extern parameters and return
        // types cannot be optional. Reject them with P024 and produce no output.
        // Non-optional extern declarations are unchanged.
        extern_opt: mut = 0
        if !check(T_RPAREN):
            loop:
                pt := advance_tok()
                pn := str_intern(tok_lx(pt))
                advance_tok() // :
                pty := parse_type()
                if pty >= 0 && ast_kind(pty) == EXPR_OPTIONAL:
                    extern_opt = 1
                if first_param < 0:
                    first_param = g_ast_count
                alloc_node(EXPR_PARAM, pn, 0, 0, 0, unpack_type(pty), pty, tok_lo(pt), tok_hi(pt))
                param_count = param_count + 1
                if !check(T_COMMA):
                    break
                advance_tok()
        advance_tok() // )
        // Parse return type (optional, defaults to unit)
        ret_type: mut = TY_UNIT
        if check(T_ARROW):
            advance_tok()
            ret_node: mut = parse_type()
            if ret_node >= 0 && ast_kind(ret_node) == EXPR_OPTIONAL:
                extern_opt = 1
            ret_type = unpack_type(ret_node)
        if extern_opt != 0:
            check_error(EC_P_EXTERN_OPTIONAL, "extern declaration cannot use optional type ('?') - no C ABI representation", tok_ln(t), tok_cl(t))
        ext_pub: mut = parse_fn_tail_tags()
        if g_v6_mode != 0 && g_v6_pending_pub != 0:
            ext_pub = 1
            g_v6_pending_pub = 0
        // Create EXPR_EXTERN node (no body)
        node: mut = alloc_node(EXPR_EXTERN, fn_name_ni, first_param, param_count, ext_pub * 65536, ret_type, ffi_lang_ni, tok_lo(t), tok_hi(t))
        // An extern declaration ends at a line boundary. A trailing semicolon is
        // optional.
        end_decl(pdiag)
        return

    // fn / flow
    if check(T_FN) || check(T_FLOW):
        is_flow: mut = 0
        // Both `flow name(...)` and `flow fn name(...)` are accepted. The documented
        // form omits fn; the fn form is kept for compatibility with existing corpus
        // files. The old code consumed T_FLOW and then treated T_FN as the function
        // name, which made flow functions unreachable.
        t: mut = cur_tok()
        if check(T_FLOW):
            is_flow = 1
            advance_tok()  // 消费 'flow'
            if check(T_FN):
                t = advance_tok()  // 兼容形：定位令牌取 `fn`
        else:
            advance_tok()  // 消费 'fn'
        nt := advance_tok()
        name := tok_lx(nt)
        ni := str_intern(name)
        parse_body(pdiag, name, ni, tok_lo(t), tok_hi(t), hotpatch_ver, -1, -1)

        // A flow function may contain yield. The checker detects yield and skips
        // the return type check.

        return

    // struct
    if check(T_STRUCT):
        t := advance_tok()
        legacy_forbid("'struct' is v4 syntax; use 'type Name = <field: T>'", t)
        nt := advance_tok()
        name := tok_lx(nt)
        // `struct Name layout(packed, align(n)):` — the documented layout
        // clause. The default layout is already packed, so `packed` is accepted
        // as an explicit spelling of the default; `align(n)` forces every field
        // offset and the total size up to a multiple of n.
        layout_align: mut = 0
        if check(T_IDENT) && streq(tok_lx(cur_tok()), "layout") != 0:
            advance_tok()
            if check(T_LPAREN):
                advance_tok()
                loop:
                    if check(T_RPAREN) || check(T_EOF):
                        break
                    item_tok := advance_tok()
                    item := tok_lx(item_tok)
                    if streq(item, "align") != 0:
                        if check(T_LPAREN):
                            advance_tok()
                            if check(T_INT):
                                n_tok := advance_tok()
                                layout_align = tok_iv(n_tok)
                            if check(T_RPAREN):
                                advance_tok()
                    if check(T_COMMA):
                        advance_tok()
                        next
                    break
                if check(T_RPAREN):
                    advance_tok()
        sg_names : string, mut
        sg_names_cap : int, mut
        sg_names = alloc(64 * 8)
        sg_names_cap = 64
        sg_constrs : string, mut
        sg_constrs_cap : int, mut
        sg_constrs = alloc(64 * 8)
        sg_constrs_cap = 64
        sg_count: mut = 0
        struct_pub := parse_fn_tail_tags()
        if struct_pub != 0 || ip != 0:
            lib_export_add(lib_of_line(tok_ln(t)), str_intern(name), SYM_TYPE, tok_ln(t))
        has_items := expect_region_head(pdiag)   // 0 = 空 region（如 `struct S:` 后无可达更深的行）

        si := add_struct(name, tok_ln(t))
        if si >= 0:
            si_set_layout_align(si, layout_align)
            if sg_count > 0:
                encodeField(g_structs, si * ESZ_STRUCTINFO + OFF_SI_GENERIC_COUNT, sg_count, littleEndianField(8))
                sgi: mut = 0
                loop:
                    if sgi >= sg_count:
                        break
                    encodeField(g_structs, si * ESZ_STRUCTINFO + OFF_SI_GENERIC_NAMES + sgi * 8, decodeField(sg_names, sgi * 8, signedLittleEndianField(8)), littleEndianField(8))
                    sgi = sgi + 1
                // Register struct generic constraints in the struct side table.
                // The old code wrote them to a dummy buffer and dropped them, so
                // `struct Box[T: I]` had no constraint. The instantiation point in
                // res_type_node reads this table.
                save_struct_gen_constrs(si, sg_constrs, sg_count)
            fc: mut = 0
            loop:
                if has_items == 0:
                    break
                skip_newlines()
                if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                    break
                ft := advance_tok()
                fn2 := tok_lx(ft)
                fni := str_intern(fn2)
                // Fields have no hard limit; they live in a side table. Writes past
                // the old 16-field limit are valid and cannot overflow the struct
                // record.
                si_set_field_name(si, fc, fni)
                if check(T_COLON_DECL):
                    advance_tok()
                else:
                    add_error(pdiag, "expected ':' after struct field name")
                fty: mut = -1
                if check(T_DOT) || check(T_AUTO):
                    advance_tok()
                else:
                    fty = parse_type()
                // V4: a `.` field is an implicit struct type parameter. It is
                // appended to the struct's generic list so construction sites and
                // field substitution reuse the existing generic-struct path.
                if fty < 0:
                    if sg_count >= MAX_GENERICS:
                        check_error(EC_P_GENERIC_LIST, "too many inferred type parameters (max " + intStr(MAX_GENERICS) + ")", tok_ln(ft), tok_cl(ft))
                        fty = alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, tok_lo(ft), tok_hi(ft))
                    else:
                        ini := str_intern("__infer" + intStr(g_infer_name_seq))
                        g_infer_name_seq = g_infer_name_seq + 1
                        encodeField(sg_names, sg_count * 8, ini, littleEndianField(8))
                        encodeField(sg_constrs, sg_count * 8, -1, littleEndianField(8))
                        encodeField(g_structs, si * ESZ_STRUCTINFO + OFF_SI_GENERIC_NAMES + sg_count * 8, ini, littleEndianField(8))
                        sg_count = sg_count + 1
                        encodeField(g_structs, si * ESZ_STRUCTINFO + OFF_SI_GENERIC_COUNT, sg_count, littleEndianField(8))
                        save_struct_gen_constrs(si, sg_constrs, sg_count)
                        fty = alloc_node(EXPR_IDENT, 0, 0, 0, ini, 0, 0, tok_lo(ft), tok_hi(ft))
                si_set_field_type(si, fc, unpack_type(fty))
                si_set_field_type_node(si, fc, fty)
                field_pub: mut = 0
                loop:
                    if !check(T_COMMA):
                        break
                    nk := tok_k(cur_tok() + 1)
                    is_tag: mut = 0
                    if nk == T_PUB || nk == T_MUT:
                        is_tag = 1
                    else if nk == T_IDENT && streq(tok_lx(cur_tok() + 1), "apx") != 0:
                        is_tag = 1
                    if is_tag != 0:
                        advance_tok()
                        if nk == T_PUB:
                            field_pub = 1
                        advance_tok()
                        next
                    advance_tok()
                    break
                si_set_field_pub(si, fc, field_pub)
                fc = fc + 1
            encodeField(g_structs, si * ESZ_STRUCTINFO + OFF_SI_FIELD_COUNT, fc, littleEndianField(8))
            si_commit_fields(si, fc)   // 提交字段区（高水位 = base + fc）
        if has_items != 0:
            close_region(pdiag)
        return

    // enum, including V6 `and` continuation after a previous enum group.
    if check(T_ENUM) || (g_v6_mode != 0 && g_v6_cont_pending != 0 && g_v6_cont_kind == 2):
        t: mut = cur_tok()
        nt: mut = -1
        if check(T_ENUM):
            t = advance_tok()
            nt = advance_tok()
        else:
            g_v6_cont_pending = 0
            g_v6_cont_kind = 0
            nt = advance_tok()
        name := tok_lx(nt)
        eg_names : string, mut
        eg_names_cap : int, mut
        eg_names = alloc(64 * 8)
        eg_names_cap = 64
        eg_constrs : string, mut
        eg_constrs_cap : int, mut
        eg_constrs = alloc(64 * 8)
        eg_constrs_cap = 64
        eg_count: mut = 0
        enum_pub := parse_fn_tail_tags()
        if enum_pub != 0 || ip != 0:
            lib_export_add(lib_of_line(tok_ln(t)), str_intern(name), SYM_TYPE, tok_ln(t))
        has_items := expect_region_head(pdiag)   // 0 = 空 region

        ei := add_enum(name, tok_ln(t))
        if ei >= 0:
            if eg_count > 0:
                encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_GENERIC_COUNT, eg_count, littleEndianField(8))
                egi: mut = 0
                loop:
                    if egi >= eg_count:
                        break
                    encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_GENERIC_NAMES + egi * 8, decodeField(eg_names, egi * 8, signedLittleEndianField(8)), littleEndianField(8))
                    egi = egi + 1
                // Enum generic constraints are registered the same way as struct
                // constraints.
                save_enum_gen_constrs(ei, eg_constrs, eg_count)
            vc: mut = 0
            loop:
                if has_items == 0:
                    break
                skip_newlines()
                if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                    break
                // V4 enum variants may use the documented leading `|` form.
                // The bootstrap parser already accepts it; the self-hosted
                // parser must accept the same surface. Bare layout variants
                // remain accepted for existing corpora.
                if check(T_PIPE):
                    advance_tok()
                vt := advance_tok()
                vname := tok_lx(vt)
                vni := str_intern(vname)
                // Variants have no hard limit; they live in a side table. The old
                // overflow check and slot limit were removed.
                ei_set_variant_name(ei, vc, vni)
                tc: mut = 0
                if check(T_LPAREN):
                    advance_tok()
                    loop:
                        if check(T_RPAREN):
                            break
                        // Payload fields are positional. `Circle(r: int)` used to be
                        // read as a payload of type `r`, which surfaced as an
                        // unrelated "undefined type" error.
                        if tok_k(cur_tok()) == T_IDENT && tok_k(cur_tok()+1) == T_COLON_DECL:
                            nm := advance_tok()
                            check_error(EC_P_EXPECTED, "named enum payload fields are not supported; write the payload type positionally", tok_ln(nm), tok_cl(nm))
                            advance_tok()  // ':'
                        fty: mut = -1
                        if check(T_DOT) || check(T_AUTO):
                            advance_tok()
                        else:
                            fty = parse_type()
                        // V4: a `.` enum payload is an implicit enum type
                        // parameter, mirroring struct field inference.
                        if fty < 0:
                            if eg_count >= MAX_GENERICS:
                                check_error(EC_P_GENERIC_LIST, "too many inferred type parameters (max " + intStr(MAX_GENERICS) + ")", tok_ln(vt), tok_cl(vt))
                                fty = alloc_node(0, 0, 0, 0, 0, TY_UNIT, 0, tok_lo(vt), tok_hi(vt))
                            else:
                                ini := str_intern("__infer" + intStr(g_infer_name_seq))
                                g_infer_name_seq = g_infer_name_seq + 1
                                encodeField(eg_names, eg_count * 8, ini, littleEndianField(8))
                                encodeField(eg_constrs, eg_count * 8, -1, littleEndianField(8))
                                encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_GENERIC_NAMES + eg_count * 8, ini, littleEndianField(8))
                                eg_count = eg_count + 1
                                encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_GENERIC_COUNT, eg_count, littleEndianField(8))
                                save_enum_gen_constrs(ei, eg_constrs, eg_count)
                                fty = alloc_node(EXPR_IDENT, 0, 0, 0, ini, 0, 0, tok_lo(vt), tok_hi(vt))
                        ei_set_variant_type(ei, vc, tc, unpack_type(fty))
                        // Write the payload type node together with the raw code, as
                        // struct fields do. The raw code collapses non-base payloads
                        // to 0 (TY_INT); the node is the faithful type for generic
                        // substitution and satisfaction checks.
                        ei_set_variant_type_node(ei, vc, tc, fty)
                        tc = tc + 1
                        if !check(T_COMMA):
                            break
                        advance_tok()
                    advance_tok()
                ei_set_variant_type_count(ei, vc, tc)
                vc = vc + 1
                if check(T_COMMA):
                    advance_tok()
            encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_VARIANT_COUNT, vc, littleEndianField(8))
            ei_commit_variants(ei, vc)   // 提交变体区（高水位 = base + vc）
        if has_items != 0:
            close_region(pdiag)
        if g_v6_mode != 0 && tok_k(cur_tok()) == T_IDENT && streq(tok_lx(cur_tok()), "and") != 0:
            advance_tok()
            g_v6_cont_pending = 1
            g_v6_cont_kind = 2
        return

    // interface declaration, including V6 `and` continuation after a previous
    // interface group.
    if check(T_INTERFACE) || (g_v6_mode != 0 && g_v6_cont_pending != 0 && g_v6_cont_kind == 1):
        t: mut = cur_tok()
        nt: mut = -1
        if check(T_INTERFACE):
            t = advance_tok()
            nt = advance_tok()
        else:
            g_v6_cont_pending = 0
            g_v6_cont_kind = 0
            nt = advance_tok()
        iface_name := tok_lx(nt)
        iface_ni := str_intern(iface_name)
        ig_names : string, mut
        ig_names_cap : int, mut
        ig_names = alloc(64 * 8)
        ig_names_cap = 64
        ig_dummy : string, mut
        ig_dummy_cap : int, mut
        ig_dummy = alloc(64 * 8)
        ig_dummy_cap = 64
        ig_count: mut = 0
        iface_pub := parse_fn_tail_tags()
        if iface_pub != 0 || ip != 0:
            lib_export_add(lib_of_line(tok_ln(t)), iface_ni, SYM_TYPE, tok_ln(t))
        has_items := expect_region_head(pdiag)   // 0 = empty region: a zero-method interface

        // Allocate interface entry
        grow_ifaces(g_iface_count + 1)
        iface_base := g_iface_count * ESZ_IFACEINFO
        // Zero it out
        zi: mut = 0
        loop:
            if zi >= ESZ_IFACEINFO:
                break
            byteStore(g_ifaces, iface_base + zi, 0)
            zi = zi + 1
        encodeField(g_ifaces, iface_base + OFF_IF_DECL_LINE, tok_ln(t), littleEndianField(8))
        encodeField(g_ifaces, iface_base + OFF_IF_NAME, iface_ni, littleEndianField(8))
        encodeField(g_ifaces, iface_base + OFF_IF_GENERIC_COUNT, ig_count, littleEndianField(8))
        method_count: mut = 0

        loop:
            if has_items == 0:
                break
            skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            // V6 `@[!pub]` label groups before interface-only methods.
            if g_v6_mode != 0 && tok_k(cur_tok()) == T_AT && v6_tok_k_at(g_token_pos + 1) == T_LBRACKET:
                lbls := v6_parse_label_groups()
                if g_v6_panic != 0:
                    return
                if v6_has_flag(v6_labels_flags(lbls), V6_LABEL_PUB) != 0:
                    g_v6_pending_pub = 1
                skip_newlines()
            if check(T_FN):
                advance_tok() // fn
                mt := advance_tok() // method name
                method_ni := str_intern(tok_lx(mt))
                advance_tok() // (

                // Parse params with types (handle self, &self, &mut self, name: Type)
                pc: mut = 0
                param_tis : string, mut
                param_tis_cap : int, mut
                param_tis = alloc(128 * 8)
                param_tis_cap = 128
                pi2: mut = 0
                loop:
                    if pi2 >= 8:
                        break
                    encodeField(param_tis, pi2 * 8, TY_UNIT, littleEndianField(8))
                    pi2 = pi2 + 1
                // Signature type-node slots are written next to the raw code slots,
                // as struct and enum fields are. The self receiver slot has no node;
                // both frontends share that convention.
                param_nodes : string, mut
                param_nodes_cap : int, mut
                param_nodes = alloc(128 * 8)
                param_nodes_cap = 128
                pni2: mut = 0
                loop:
                    if pni2 >= 8:
                        break
                    encodeField(param_nodes, pni2 * 8, -1, littleEndianField(8))
                    pni2 = pni2 + 1
                self_mode: mut = 0
                if !check(T_RPAREN):
                    loop:
                        fst := cur_tok()
                        // Handle self/&self/&mut self; V6 spells it `this`.
                        recv_kind := v6_receiver_kind()
                        if recv_kind != 0:
                            self_mode_t: mut = recv_kind
                            advance_tok()                 // receiver token
                            if recv_kind == 2:
                                advance_tok()             // self
                            if recv_kind == 3:
                                advance_tok()             // mut
                                advance_tok()             // self
                            if pc < 8:
                                encodeField(param_tis, pc * 8, 0, littleEndianField(8))
                            // match function's default for &self
                            if pc == 0:
                                self_mode = self_mode_t
                            // 首参 = 接收者才记模式
                            pc = pc + 1
                        else:
                            advance_tok() // param name
                            advance_tok() // :
                            ptype := parse_type()
                            if pc < 8:
                                encodeField(param_tis, pc * 8, unpack_type(ptype), littleEndianField(8))
                                encodeField(param_nodes, pc * 8, ptype, littleEndianField(8))
                            pc = pc + 1
                        if !check(T_COMMA):
                            break
                        advance_tok()
                advance_tok() // )

                // Parse return type
                ret_ti: mut = TY_UNIT
                ret_node: mut = -1
                if check(T_ARROW):
                    advance_tok()
                    rn2 := parse_type()
                    ret_node = rn2
                    ret_ti = unpack_type(rn2)
                // Interface methods have no body and no colon. They end at a line
                // boundary.
                end_decl(pdiag)

                // Store method in interface entry (with overflow checks)
                // The method limit is MAX_IFACE_METHODS. Exceeding it is a hard error,
                // not a silent truncation. A side-table migration is described in the
                // dyn_arr.cr constant comment.
                if method_count >= MAX_IFACE_METHODS:
                    check_error(EC_P_FIELD_SYNTAX, "interface '" + iface_name + "' exceeds max 16 methods", tok_ln(t), tok_cl(t))
                else:
                    mbase := iface_base + OFF_IF_METHODS + method_count * ESZ_IFMETHOD
                    encodeField(g_ifaces, mbase + OFF_IFM_NAME, method_ni, littleEndianField(8))
                    encodeField(g_ifaces, mbase + OFF_IFM_PARAM_COUNT, pc, littleEndianField(8))
                    encodeField(g_ifaces, mbase + OFF_IFM_RET_TI, ret_ti, littleEndianField(8))
                    encodeField(g_ifaces, mbase + OFF_IFM_RET_NODE, ret_node, littleEndianField(8))
                    encodeField(g_ifaces, mbase + OFF_IFM_SELF_MODE, self_mode, littleEndianField(8))
                    pj: mut = 0
                    loop:
                        if pj >= 8 || pj >= pc:
                            break
                        encodeField(g_ifaces, mbase + OFF_IFM_PARAM_TYPES + pj * 8, decodeField(param_tis, pj * 8, signedLittleEndianField(8)), littleEndianField(8))
                        encodeField(g_ifaces, mbase + OFF_IFM_PARAM_NODES + pj * 8, decodeField(param_nodes, pj * 8, signedLittleEndianField(8)), littleEndianField(8))
                        pj = pj + 1
                    if pc > 8:
                        check_error(EC_P_PARAM_TYPE, "method '" + istr_get(method_ni) + "' in interface exceeds max 8 params", tok_ln(t), tok_cl(t))
                method_count = method_count + 1
            else:
                advance_tok()
        encodeField(g_ifaces, iface_base + OFF_IF_METHOD_COUNT, method_count, littleEndianField(8))
        g_iface_count = g_iface_count + 1
        if has_items != 0:
            close_region(pdiag)
        if g_v6_mode != 0 && tok_k(cur_tok()) == T_IDENT && streq(tok_lx(cur_tok()), "and") != 0:
            advance_tok()
            g_v6_cont_pending = 1
            g_v6_cont_kind = 1
        return

    // impl block (impl Type: ... or impl Interface for Type: ...)
    if check(T_IMPL):
        t := advance_tok()
        first_type := parse_type()
        first_ni := impl_type_name_ni(first_type)
        trait_ni: mut = -1
        type_ni: mut = first_ni
        type_node: mut = first_type
        if check(T_FOR):
            advance_tok()
            trait_ni = first_ni
            type_node = parse_type()
            type_ni = impl_type_name_ni(type_node)
        type_name: mut = "?"
        if type_ni >= 0:
            type_name = istr_get(type_ni)
        has_items := expect_region_head(pdiag)   // 0 = 空 region
        loop:
            if has_items == 0:
                break
            skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            // V6 `@[!pub]` label groups before impl methods.
            if g_v6_mode != 0 && tok_k(cur_tok()) == T_AT && v6_tok_k_at(g_token_pos + 1) == T_LBRACKET:
                lbls := v6_parse_label_groups()
                if g_v6_panic != 0:
                    return
                if v6_has_flag(v6_labels_flags(lbls), V6_LABEL_PUB) != 0:
                    g_v6_pending_pub = 1
                skip_newlines()
            if check(T_FN):
                ft := advance_tok()
                method_nt := advance_tok()
                method_name := tok_lx(method_nt)
                method_ni := str_intern(method_name)
                mangled: mut = type_name + "." + method_name
                // Two Interfaces may declare the same method on the same type
                // (`impl P for int` / `impl Q for int`). They are distinct
                // contracts, so the link names must stay distinct; the call
                // site (not the declaration) decides by context / ambiguity.
                if trait_ni >= 0:
                    mangled = mangled + "@" + istr_get(trait_ni)
                mangled_ni := str_intern(mangled)
                parse_body(pdiag, mangled, mangled_ni, tok_lo(ft), tok_hi(ft), 0, type_ni, type_node)
                // Register in method lookup table
                methodRowSetType(state, state.methods.methodCount, type_ni)
                methodRowSetName(state, state.methods.methodCount, method_ni)
                methodRowSetMangled(state, state.methods.methodCount, mangled_ni)
                methodRowSetLibrary(state, state.methods.methodCount, lib_of_line(tok_ln(t)))
                state.methods.methodCount = state.methods.methodCount + 1
            else:
                advance_tok()
        if has_items != 0:
            close_region(pdiag)
        // Store impl-for relationship after processing all methods
        if trait_ni >= 0:
            grow_impl_for(g_impl_for_count + 1)
            encodeField(g_impl_for, g_impl_for_count * 16, trait_ni, littleEndianField(8))
            encodeField(g_impl_for, g_impl_for_count * 16 + 8, type_ni, littleEndianField(8))
            encodeField(g_impl_for_line, g_impl_for_count * 8, tok_ln(t), littleEndianField(8))
            g_impl_for_count = g_impl_for_count + 1
        return

    // type alias, including V6 continuous `and` groups: `type A = ...` then
    // one or more `and B = ...` lines. The group shares one category, so the
    // continuation only repeats name/=/type.
    if check(T_TYPE):
        advance_tok()
        loop:
            nt := advance_tok()
            name_idx := str_intern(tok_lx(nt))
            if check(T_EQ):
                advance_tok()
            else:
                add_error(pdiag, "expected '=' in type alias")
            if g_v6_mode != 0 && check(T_LT):
                // `type S = <...>`: record declaration. The struct name is the type
                // symbol, so no separate alias row is added (same-name alias rows
                // would collide with the struct symbol).
                rel := v6_parse_named_relation_type()
                if g_v6_panic != 0:
                    return
                v6_register_named_relation_struct(tok_lx(nt), rel, tok_ln(nt))
            else:
                type_node := parse_type()
                alias_pub := parse_fn_tail_tags()
                if alias_pub != 0 || ip != 0:
                    lib_export_add(lib_of_line(tok_ln(nt)), name_idx, SYM_TYPE, tok_ln(nt))
                grow_type_aliases(g_type_alias_count + 1)
                encodeField(g_type_aliases, g_type_alias_count * ESZ_TYPE_ALIAS, name_idx, littleEndianField(8))
                encodeField(g_type_aliases, g_type_alias_count * ESZ_TYPE_ALIAS + OFF_TA_TYPE, type_node, littleEndianField(8))
                encodeField(g_type_aliases, g_type_alias_count * ESZ_TYPE_ALIAS + OFF_TA_LINE, tok_ln(nt), littleEndianField(8))
                g_type_alias_count = g_type_alias_count + 1
            end_decl(pdiag)
            if g_v6_mode != 0 && tok_k(cur_tok()) == T_IDENT && streq(tok_lx(cur_tok()), "and") != 0:
                advance_tok()
                next
            return

    // mod declaration: mod name; or mod path::name; or mod name { ... }
    if check(T_MOD):
        t := advance_tok()
        nt := advance_tok()
        path_name: mut = tok_lx(nt)
        // Collect full path: mod a::b::c;
        loop:
            if check(T_PATHSEP):
                advance_tok()
                nt2 := advance_tok()
                path_name = path_name + "::" + tok_lx(nt2)
            else:
                break
        mod_ni := str_intern(path_name)
        // Store mod path for checker registration
        grow_mod_paths(g_mod_path_count + 1)
        encodeField(g_mod_path_names, g_mod_path_count * 8, mod_ni, littleEndianField(8))
        g_mod_path_count = g_mod_path_count + 1
        // `mod path` ends at a line boundary. `mod path:` with a region skips the
        // whole region body.
        if tok_k(cur_tok()) == T_COLON_BLOCK:
            advance_tok()
            skip_newlines()
        else:
            end_decl(pdiag)
        if tok_k(cur_tok()) == T_INDENT:
            push_scope()
            depth: mut = 1
            advance_tok()
            loop:
                if depth <= 0:
                    break
                tk := tok_k(cur_tok())
                if tk == T_EOF:
                    break
                if tk == T_DEDENT:
                    depth = depth - 1
                else if tk == T_INDENT:
                    depth = depth + 1
                advance_tok()
        return

    // import/fileid declarations are already skipped in parse_all() loop.
    // If we reach here, the token was NOT T_IMPORT/T_FILEID.

    // New syntax global variable declaration
    if check(T_IDENT) && is_new_var_decl():
        node := parse_new_var_decl(pdiag, 1)
        grow_global_lets(g_global_let_count + 1)
        encodeField(g_global_lets, g_global_let_count * 8, node, littleEndianField(8))
        g_global_let_count = g_global_let_count + 1
        // Drain batch extras to globals
        _drained: mut = 0
        loop:
            if g_extra_let_count <= 0:
                break
            g_extra_let_count = g_extra_let_count - 1
            grow_global_lets(g_global_let_count + 1)
            encodeField(g_global_lets, g_global_let_count * 8, decodeField(g_extra_lets, g_extra_let_count * 8, signedLittleEndianField(8)), littleEndianField(8))
            g_global_let_count = g_global_let_count + 1
            _drained = _drained + 1
        end_decl(pdiag)   // v4：全局声明以行边界收尾（原可选 `;` 退场）
        return

    // A '#' outside the function signature/body position is rejected. The old
    // top-level fallback consumed tokens without a diagnostic, so misplaced spec
    // annotations disappeared and compilation continued. The only valid position is
    // between a function signature and its body; see parse_spec_annotations.
    if check(T_HASH):
        check_error(EC_V_BAD_TAG, "'#' annotation is only allowed between the function signature and its body", tok_ln(cur_tok()), tok_cl(cur_tok()))
        advance_tok()   // consume '#' so parse_all makes progress
        return
    // The top-level fallback reports an unexpected token instead of consuming it
    // silently. A typo such as `stuct`, an extra '}', or a stray token is diagnosed
    // with its position, and the following declarations keep their own errors. EOF
    // is not reported because parse_all checks it first. One token is always
    // consumed for error recovery.
    if tok_k(cur_tok()) != T_EOF:
        check_error(EC_P_TOPLEVEL_TOKEN, "unexpected top-level token '" + tok_lx(cur_tok()) + "'", tok_ln(cur_tok()), tok_cl(cur_tok()))
        advance_tok()

fn parse_reset():
    g_v6_cont_pending = 0
    g_v6_cont_kind = 0
    g_infer_name_seq = 0
    g_ast_count = 0
    g_token_pos = 0
    g_global_let_count = 0
    g_global_lets_cap = 0
    g_comptime_decl_count = 0
    g_comptime_decl_cap = 0
    g_v6_pending_labels = -1
    g_comptime_region_depth = 0
    g_pending_stmt_labels = -1
    g_pending_stmt_start = -1
    state.regionLabels.regionLabelCount = 0
    g_region_label_cap = 0
    g_region_pending_row = -1
    g_region_stack_count = 0
    g_region_stack_cap = 0
    g_stmt_label_count = 0
    g_stmt_label_cap = 0
    g_gen_fn_count = 0
    g_gen_fn_cap = 0
    g_gen_fn_active_count = 0
    g_gen_fn_active_cap = 0
    g_gen_enum_count = 0
    g_gen_enum_cap = 0
    g_hidden_enum_alloc = 0
    g_gen_type_count = 0
    g_gen_type_cap = 0
    g_hidden_type_alloc = 0
    g_hidden_alloc = 0
    g_gen_keep_alloc = 0
    g_fn_label_count = 0
    g_fn_label_cap = 0
    g_func_count = 0
    g_struct_count = 0
    g_enum_count = 0
    g_type_alias_count = 0
    g_type_alias_cap = 0
    state.methods.methodCount = 0
    g_method_cap = 0
    g_loop_depth = 0
    g_extra_let_count = 0
    g_block_stmt_count = 0
    // Do not clear the parse diagnostics count. The tokenizer already accumulated errors such as
    // integer literal overflow, and run_frontend checks the count after parse_all.
    // Clearing it here would hide those errors. Parse errors append to the same
    // count.
    g_mod_path_count = 0
    g_mod_path_cap = 0
    g_iface_count = 0
    g_iface_cap = 0
    g_impl_for_count = 0
    g_impl_for_cap = 0
    g_generic_constr_count = 0
    g_generic_constr_cap = 0
    g_gen_param_count = 0
    g_gen_param_cap = 0

    g_want_value = 0

fn parse_all(pdiag: string):
    if g_parse_multi_keep == 0:
        parse_reset()
    g_token_pos = 0
    g_want_value = 0
    ci: mut = 0
    loop:
        // Top-level line boundaries: NEWLINE is a no-op. A DEDENT at top level means
        // broken indentation; the lexer already reported it, and this adds a second
        // positioned signal. This skip must run after every import, because imports
        // end at a line boundary. It is also the loop head for the import loop;
        // without it, a NEWLINE after an import would reach the top-level fallback
        // and produce a false P25.
        loop:
            skip_newlines()
            tk := tok_k(cur_tok())
            if tk == T_EOF:
                return
            if tk == T_DEDENT:
                check_error(EC_P_TOPLEVEL, "unexpected dedent at top level", tok_ln(cur_tok()), tok_cl(cur_tok()))
                advance_tok()
                next
            if tk != T_IMPORT && tk != T_FILEID && tk != T_MOD:
                break
            is_fileid := tk == T_FILEID
            is_mod := tk == T_MOD
            advance_tok()
            // Consume the whole import statement. The old code consumed only the
            // `import` keyword, leaving the path and alias tokens to the top-level
            // fallback and making every valid import look like an unexpected token.
            // The shape matches module.cr res_imports:
            // [@proj] [a(::b)*] [: alias] [;].
            // Do not widen this to "consume until semicolon" or "consume any
            // identifier": that would also consume the next declaration.
            if check(T_AT):
                advance_tok()
                if check(T_IDENT):
                    advance_tok()
            if check(T_IDENT):
                advance_tok()
                loop:
                    if check(T_PATHSEP):
                        advance_tok()
                        if check(T_IDENT):
                            advance_tok()
                        next
                    break
            if check(T_COLON_DECL):
                advance_tok()
                if check(T_IDENT):
                    advance_tok()
            // V6 spells both headers with a string / path operand:
            // `fileid "name"`, `mod pkg::name`. The v4 integer fileid form stays
            // accepted for compatibility.
            if is_fileid && (check(T_INT) || check(T_STRING)):
                advance_tok()
            if is_mod && check(T_IDENT):
                advance_tok()
                loop:
                    if check(T_PATHSEP):
                        advance_tok()
                        if check(T_IDENT):
                            advance_tok()
                        next
                    break
            // Import and fileid declarations end at a line boundary. An optional
            // trailing semicolon is still accepted.
        t_cur := cur_tok()
        t_kind := tok_k(t_cur)
        if t_kind == T_EOF:
            break
        if ci > 5:
            ci = 0
        parse_declaration(pdiag)
        if tok_k(cur_tok()) == T_EOF:
            break
        ci = ci + 1
    // Parse interpolation hole expressions after the token stream is no longer
    // needed. Re-tokenizing is safe here; see interp_parse_holes.
    interp_parse_holes(pdiag)

// Rule labels for the pre-registration pass: one `syntax(category)` label.
fn sx_make_syntax_labels(cat_ni: int, line: int, col: int) -> int:
    raw := alloc_node(V6_RAW, 0, 0, 0, cat_ni, 0, 0, line, col)
    arr := alloc(8)
    encodeField(arr, 0, raw, littleEndianField(8))
    args := v6_make_list(arr, 1)
    lbl := alloc_node(V6_LABEL, 0, 0, args, str_intern("syntax"), 0, 0, line, col)
    larr := alloc(8)
    encodeField(larr, 0, lbl, littleEndianField(8))
    return alloc_node(V6_LABELS, v6_make_list(larr, 1), 0, 0, 0, 0, 0, line, 1)

// Independent pre-registration pass (task-21). Imported modules are scanned for
// top-level `@[!syntax(...)]` rule declarations and only their rule templates are
// parsed/registered; no FuncInfo, type, global or symbol is created. The main
// unit keeps its normal main-first AST parse order, so function/symbol identity
// and canary stay unchanged for programs without imported syntax rules.
fn sx_preregister_import_rules(pdiag: string):
    if g_import_count <= 1:
        return
    i: mut = 1
    loop:
        if i >= g_import_count:
            break
        sm := decodeField(g_import_sm, i * 8, signedLittleEndianField(8))
        if sm != g_main_sm:
            tokenize(pdiag, sm, 0)
            k: mut = 0
            loop:
                if k >= g_token_count:
                    break
                if tok_k(k) == T_AT && tok_k(k + 1) == T_LBRACKET:
                    d: mut = 0
                    j: mut = k + 1
                    close: mut = -1
                    loop:
                        if j >= g_token_count:
                            break
                        if tok_k(j) == T_LBRACKET:
                            d = d + 1
                        else if tok_k(j) == T_RBRACKET:
                            d = d - 1
                            if d == 0:
                                close = j
                                break
                        j = j + 1
                    if close >= 0:
                        cat: mut = -1
                        j = k + 2
                        loop:
                            if j >= close:
                                break
                            if tok_k(j) == T_IDENT && streq(tok_lx(j), "syntax") != 0 && tok_k(j + 1) == T_LPAREN && tok_k(j + 2) == T_IDENT:
                                cat = str_intern(tok_lx(j + 2))
                                break
                            j = j + 1
                        if cat >= 0:
                            p: mut = close + 1
                            loop:
                                if p >= g_token_count:
                                    break
                                if tok_k(p) != T_NEWLINE:
                                    break
                                p = p + 1
                            if tok_k(p) == T_FN && tok_k(p + 1) == T_IDENT:
                                name_ni := str_intern(tok_lx(p + 1))
                                line := tok_ln(k)
                                col := tok_cl(k)
                                q: mut = p + 2
                                if tok_k(q) == T_LPAREN:
                                    pd: mut = 0
                                    loop:
                                        if q >= g_token_count:
                                            break
                                        if tok_k(q) == T_LPAREN:
                                            pd = pd + 1
                                        else if tok_k(q) == T_RPAREN:
                                            pd = pd - 1
                                            if pd == 0:
                                                q = q + 1
                                                break
                                        q = q + 1
                                if tok_k(q) == T_COLON_BLOCK:
                                    q = q + 1
                                    g_token_pos = q
                                    skip_newlines()
                                    opened: mut = 0
                                    if tok_k(cur_tok()) == T_INDENT:
                                        advance_tok()
                                        opened = 1
                                    lbls := sx_make_syntax_labels(cat, line, col)
                                    sx_parse_rule(pdiag, lbls, cat, name_ni, line, col)
                                    if opened != 0:
                                        skip_newlines()
                                        if tok_k(cur_tok()) == T_DEDENT:
                                            advance_tok()
                                    k = g_token_pos
                                    next
                k = k + 1
        i = i + 1

fn parse_all_files(pdiag: string):
    // Reset once, then pre-register imported syntax rules before the normal
    // main-first parse. parse_all() therefore must not reset again.
    if g_parse_multi_keep == 0:
        parse_reset()
        g_parse_multi_keep = 1
        sx_preregister_import_rules(pdiag)
    // Static runtime declarations precede main, as they did when rt.cr was
    // prepended to the source text.
    started: mut = 0
    if g_prelude_sm >= 0:
        tokenize(pdiag, g_prelude_sm, 0)
        parse_all(pdiag)
        g_parse_multi_keep = 1
        started = 1
    // Parse order is load order (main first), preserving function/symbol
    // identity for existing caches and canary. Cross-module syntax rules are a
    // separate feature and must not reorder the AST.
    i: mut = 0
    loop:
        if i >= g_import_count:
            break
        sm := decodeField(g_import_sm, i * 8, signedLittleEndianField(8))
        tokenize(pdiag, sm, 0)
        parse_all(pdiag)
        g_parse_multi_keep = 1
        i = i + 1
    g_parse_multi_keep = 0
    vm0 := g_ast_count
    g_source_len = strlen(sm_main_text())
    g_source_file = g_main_sm
    g_line_base = sm_file_line_base(g_main_sm)

// ════════════════════════════════════════════════════════════════════════
// V6 M0 parser (`corec parse-v6 FILE`, `corec check --v6 FILE`)
//
// Judgement source = docs/developer/syntax.md (the only normative V6 syntax
// document). The read-only reference implementation is
// bootstrap/corec/frontend/parser_v6.py; this is a port to the flat AST.
//
// M0 boundary: this path **accepts syntax and builds an AST**. Type checking,
// relation semantics, exhaustiveness, error-set inference, HDFG and execution
// mapping belong to M1+, so nothing here rejects legal syntax because a semantic
// is unimplemented. Documented M0 lowerings (same conventions as the bootstrap
// M0 face):
//   * `a |> f` lowers to the call `f(a)` (§9.6);
//   * `next` produces the loop-tail node (§1.3.1; v4 spells it `continue`);
//   * `base... { ... }` produces a relation-update node without evaluating it.
//
// Error strategy: the v6 path has no exception unwinding, so the first syntax
// error records a diagnostic and raises g_v6_panic. Every parse function returns
// -1 immediately afterwards, which ends the parse without inventing local
// recovery. g_v6_probe suppresses diagnostics for speculative parses (pattern
// type constraints), where the caller backtracks on the same saved position.
// ════════════════════════════════════════════════════════════════════════

g_v6_probe : int, mut
// Debug trace switch for the list-collection protocol (set by main.cr).
g_v6_trace : int, mut
g_v6_buf_seq : int, mut
g_v6_buf_id : int, mut
// Collected list items. v6_items_begin/push/make_list build one V6_LIST; nested
// lists save and restore this state through the stack below, so nesting is safe.
g_v6_items : string, mut
g_v6_items_cap : int, mut
g_v6_items_count : int, mut
// Raw statement items collected by a region before tail/value classification.
g_v6_raw_items : string, mut
g_v6_raw_cap : int, mut
g_v6_raw_count : int, mut
// Label accumulation and arm-form out values.
g_v6_label_flags : int, mut
g_v6_label_last_line : int, mut
g_v6_arm_form : int, mut
// Split result of an interpolation hole (`expr` / `:format`).
g_v6_hole_src : string, mut
g_v6_hole_fmt : int, mut

fn v6_reset():
    g_v6_panic = 0
    g_v6_probe = 0
    g_v6_buf_id = 0
    g_v6_buf_seq = 0
    g_v6_items = ""
    g_v6_items_cap = 0
    g_v6_items_count = 0
    g_v6_stack = []
    g_v6_stack_len = 0
    g_v6_stack_cap = 0
    g_v6_raw_items = ""
    g_v6_raw_cap = 0
    g_v6_raw_count = 0
    g_v6_gt_depth = 0
    g_v6_cont_indents = 0
    g_v6_label_flags = 0
    g_v6_label_last_line = 0
    g_v6_arm_form = 0

fn v6_err(msg: string):
    if g_v6_probe == 0:
        check_error(EC_P_EXPECTED, "v6: " + msg, tok_ln(cur_tok()), tok_cl(cur_tok()))
    g_v6_panic = 1

fn v6_err_at(msg: string, line: int, col: int):
    if g_v6_probe == 0:
        check_error(EC_P_EXPECTED, "v6: " + msg, line, col)
    g_v6_panic = 1

fn v6_here() -> string:
    s := tok_lx(cur_tok())
    if strlen(s) == 0:
        return "<end of line>"
    return s

fn v6_tok_k_at(i: int) -> int:
    if i < 0 || i >= g_token_count:
        return T_EOF
    return tok_k(i)

fn v6_expect(k: int, what: string) -> int:
    if tok_k(cur_tok()) == k:
        return advance_tok()
    v6_err("expected " + what + ", got '" + v6_here() + "'")
    return -1

// Name positions accept the keyword tokens as ordinary member/field names, which
// §1.7 requires (`<value: int, next: ExprNode?>`). The token set mirrors the
// bootstrap NAME_KEYWORD_TYPES set, minus the bool/none literals.
fn v6_is_name_kw(k: int) -> int:
    if k == T_IDENT:
        return 1
    if k == T_FN || k == T_STRUCT || k == T_ENUM || k == T_INTERFACE:
        return 1
    if k == T_IMPL || k == T_TYPE || k == T_MUT || k == T_GO:
        return 1
    if k == T_AWAIT || k == T_FLOW || k == T_YIELD || k == T_IF:
        return 1
    if k == T_ELSE || k == T_MATCH || k == T_FOR || k == T_IN:
        return 1
    if k == T_LOOP || k == T_WHILE || k == T_RETURN || k == T_BREAK:
        return 1
    if k == T_CONTINUE || k == T_PUB || k == T_MOD || k == T_IMPORT:
        return 1
    if k == T_FILEID || k == T_CAST || k == T_AUTO || k == T_UNSAFE:
        return 1
    if k == T_SELF || k == T_CATCH || k == T_FAIL:
        return 1
    if k == T_EXTERN || k == T_NEXT:
        return 1
    return 0

fn v6_is_word(w: string) -> int:
    if tok_k(cur_tok()) != T_IDENT:
        return 0
    if streq(tok_lx(cur_tok()), w) != 0:
        return 1
    return 0

fn v6_expect_name_ni(what: string) -> int:
    if v6_is_name_kw(tok_k(cur_tok())) != 0:
        ni := str_intern(tok_lx(cur_tok()))
        advance_tok()
        return ni
    v6_err("expected " + what + ", got '" + v6_here() + "'")
    return -1

fn v6_is_identifier(name: string) -> int:
    sl := strlen(name)
    if sl == 0:
        return 0
    c0 := byteLoad(name, 0)
    if is_alpha(c0) == 0:
        return 0
    i: mut = 1
    loop:
        if i >= sl:
            break
        c := byteLoad(name, i)
        if is_ident_char(c) == 0 && c != 39:
            return 0
        i = i + 1
    return 1

fn v6_is_upper_first(s: string) -> int:
    if strlen(s) == 0:
        return 0
    c := byteLoad(s, 0)
    if c >= 65 && c <= 90:
        return 1
    return 0

// ── node / list construction ─────────────────────────────────────────────
fn v6_node(kind: int, a: int, b: int, c: int, iv: int, tv: int, d: int, line: int, col: int) -> int:
    return alloc_node(kind, a, b, c, iv, tv, d, line, col)

fn v6_empty_list() -> int:
    return alloc_node(V6_LIST, -1, 0, 0, 0, 0, 0, 0, 0)

// Allocate one contiguous wrapper node per item, then the list node itself. The
// wrappers are allocated in a tight loop after all items are parsed, so the
// wrapper run is contiguous even when item subtrees are not.
fn v6_make_list(items: string, cnt: int) -> int:
    if g_v6_trace != 0:
        println("[makelist id=" + intStr(g_v6_buf_id) + " cnt=" + intStr(cnt) + "]")
    first: mut = -1
    i: mut = 0
    loop:
        if i >= cnt:
            break
        w := alloc_node(EXPR_NONE, decodeField(items, i * 8, signedLittleEndianField(8)), 0, 0, 0, 0, 0, 0, 0)
        if first < 0:
            first = w
        i = i + 1
    return alloc_node(V6_LIST, first, cnt, 0, 0, 0, 0, 0, 0)

fn v6_list_at(list_node: int, i: int) -> int:
    if list_node < 0:
        return -1
    first := ast_a(list_node)
    if first < 0:
        return -1
    return ast_a(first + i)

fn v6_list_count(list_node: int) -> int:
    if list_node < 0:
        return 0
    return ast_b(list_node)

// List-collection save/restore is a **stack**, not a single slot. List parsing
// nests arbitrarily deep (a match arm inside a block inside a parameter list), so
// a one-slot save would be clobbered by the next nested save and the outer
// restore would then restore the inner state. Each frame records the buffer
// pointer, capacity, count and trace id.
G_V6_FRAME : int = 32
g_v6_stack : [string], mut = []
g_v6_stack_len : int, mut
g_v6_stack_cap : int, mut

fn v6_items_save():
    if g_v6_stack_len >= g_v6_stack_cap:
        ncap: mut = g_v6_stack_cap * 2
        if ncap < 16:
            ncap = 16
        nb := alloc(ncap * G_V6_FRAME)
        if g_v6_stack_cap > 0:
            byteCopy(g_v6_stack, 0, nb, 0, g_v6_stack_cap * G_V6_FRAME)
        g_v6_stack = nb
        g_v6_stack_cap = ncap
    base := g_v6_stack_len * G_V6_FRAME
    g_v6_stack = replaceItem(g_v6_stack, base, g_v6_items)
    encodeField(g_v6_stack, base + 8, g_v6_items_cap, littleEndianField(8))
    encodeField(g_v6_stack, base + 16, g_v6_items_count, littleEndianField(8))
    encodeField(g_v6_stack, base + 24, g_v6_buf_id, littleEndianField(8))
    g_v6_stack_len = g_v6_stack_len + 1

fn v6_items_restore():
    if g_v6_stack_len <= 0:
        return
    g_v6_stack_len = g_v6_stack_len - 1
    base := g_v6_stack_len * G_V6_FRAME
    g_v6_items = g_v6_stack[base]
    g_v6_items_cap = decodeField(g_v6_stack, base + 8, signedLittleEndianField(8))
    g_v6_items_count = decodeField(g_v6_stack, base + 16, signedLittleEndianField(8))
    g_v6_buf_id = decodeField(g_v6_stack, base + 24, signedLittleEndianField(8))
    if g_v6_trace != 0:
        println("[restore id=" + intStr(g_v6_buf_id) + " cnt=" + intStr(g_v6_items_count) + "]")

fn v6_items_begin():
    g_v6_buf_seq = g_v6_buf_seq + 1
    g_v6_buf_id = g_v6_buf_seq
    if g_v6_trace != 0:
        println("[begin id=" + intStr(g_v6_buf_id) + "]")
    g_v6_items = alloc(64)
    g_v6_items_cap = 8
    g_v6_items_count = 0

fn v6_items_push(v: int):
    if g_v6_trace != 0:
        println("[push id=" + intStr(g_v6_buf_id) + " cnt=" + intStr(g_v6_items_count) + "] node=" + intStr(v))
    if g_v6_items_count >= g_v6_items_cap:
        ncap: mut = g_v6_items_cap * 2
        if ncap < 8:
            ncap = 8
        nb := alloc(ncap * 8)
        if g_v6_items_cap > 0:
            byteCopy(g_v6_items, 0, nb, 0, g_v6_items_cap * 8)
        g_v6_items = nb
        g_v6_items_cap = ncap
    encodeField(g_v6_items, g_v6_items_count * 8, v, littleEndianField(8))
    g_v6_items_count = g_v6_items_count + 1

fn v6_raw_push(v: int):
    if g_v6_raw_count >= g_v6_raw_cap:
        ncap: mut = g_v6_raw_cap * 2
        if ncap < 8:
            ncap = 8
        nb := alloc(ncap * 8)
        if g_v6_raw_cap > 0:
            byteCopy(g_v6_raw_items, 0, nb, 0, g_v6_raw_cap * 8)
        g_v6_raw_items = nb
        g_v6_raw_cap = ncap
    encodeField(g_v6_raw_items, g_v6_raw_count * 8, v, littleEndianField(8))
    g_v6_raw_count = g_v6_raw_count + 1

fn v6_base_type(name: string, line: int, col: int) -> int:
    return alloc_node(V6_BASE_TYPE, 0, 0, 0, str_intern(name), 0, 0, line, col)

// ── line / layout helpers ────────────────────────────────────────────────
fn v6_at_line_end() -> int:
    if g_token_pos > 0 && tok_k(g_token_pos - 1) == T_DEDENT:
        return 1
    k := tok_k(cur_tok())
    if k == T_NEWLINE || k == T_DEDENT || k == T_EOF:
        return 1
    // A line end already consumed inside the current production (empty region or
    // empty match body) leaves the next line's first token current.
    if g_token_pos > 0:
        pk := tok_k(g_token_pos - 1)
        if pk == T_NEWLINE || pk == T_DEDENT:
            return 1
    return 0

fn v6_skip_newlines():
    loop:
        if tok_k(cur_tok()) != T_NEWLINE:
            break
        advance_tok()

fn v6_close_cont_indents():
    loop:
        if g_v6_cont_indents <= 0:
            break
        v6_skip_newlines()
        if tok_k(cur_tok()) != T_DEDENT:
            break
        advance_tok()
        g_v6_cont_indents = g_v6_cont_indents - 1

fn v6_end_stmt():
    if v6_at_line_end() == 0:
        v6_err("expected end of line, got '" + v6_here() + "'")
    if tok_k(cur_tok()) == T_NEWLINE:
        advance_tok()
    v6_close_cont_indents()

fn v6_is_cont_binary(k: int) -> int:
    if k == T_PIPE_GT || k == T_COMPOSE || k == T_IMPLIES:
        return 1
    if k == T_QUESTION_QUESTION || k == T_PIPEPIPE || k == T_ANDAND:
        return 1
    if k == T_EQEQ || k == T_BANGEQ || k == T_LT || k == T_LTEQ:
        return 1
    if k == T_GT || k == T_GTEQ || k == T_PLUS || k == T_SLASH:
        return 1
    if k == T_PERCENT || k == T_DOTDOT || k == T_DOTDOT_EQ:
        return 1
    return 0

fn v6_is_cont_postfix(k: int) -> int:
    if k == T_DOT || k == T_QUESTION_DOT || k == T_LBRACKET || k == T_DOTDOTDOT:
        return 1
    return 0

fn v6_is_unambiguous_cont(k: int) -> int:
    if k == T_PIPE_GT || k == T_COMPOSE || k == T_IMPLIES:
        return 1
    if k == T_QUESTION_QUESTION || k == T_PIPEPIPE || k == T_ANDAND:
        return 1
    if k == T_EQEQ || k == T_BANGEQ || k == T_GT || k == T_GTEQ:
        return 1
    if k == T_LTEQ || k == T_PLUS || k == T_SLASH || k == T_PERCENT:
        return 1
    if k == T_DOTDOT || k == T_DOTDOT_EQ:
        return 1
    return 0

// §1.6: a deeper-indented continuation line that starts with a binary or postfix
// operator still belongs to the current expression.
fn v6_maybe_continue_expr(cls: int):
    if g_v6_panic != 0:
        return
    if tok_k(cur_tok()) != T_NEWLINE:
        return
    i: mut = g_token_pos + 1
    loop:
        if i >= g_token_count:
            break
        if tok_k(i) != T_NEWLINE:
            break
        i = i + 1
    saw_indent: mut = 0
    if i < g_token_count && tok_k(i) == T_INDENT:
        saw_indent = 1
        i = i + 1
        loop:
            if i >= g_token_count:
                break
            if tok_k(i) != T_NEWLINE:
                break
            i = i + 1
    if i >= g_token_count:
        return
    nk := tok_k(i)
    ok: mut = 0
    if cls == 0:
        ok = v6_is_cont_binary(nk)
    else:
        ok = v6_is_cont_postfix(nk)
    if ok == 0:
        return
    if saw_indent == 0 && g_v6_cont_indents == 0:
        if v6_is_unambiguous_cont(nk) == 0:
            return
    advance_tok()
    if saw_indent != 0:
        advance_tok()
        g_v6_cont_indents = g_v6_cont_indents + 1

fn v6_open_layout() -> int:
    if tok_k(cur_tok()) == T_NEWLINE:
        advance_tok()
        if tok_k(cur_tok()) == T_INDENT:
            advance_tok()
            return 1
    return 0

fn v6_check_layout_member_end():
    k := tok_k(cur_tok())
    if k == T_NEWLINE || k == T_COMMA || k == T_DEDENT || k == T_EOF:
        return
    if k == T_GT || k == T_RBRACKET || k == T_RBRACE:
        return
    v6_err("expected end of layout member, got '" + v6_here() + "'")

fn v6_peek_next_significant() -> int:
    i: mut = g_token_pos + 1
    loop:
        if i >= g_token_count:
            break
        if tok_k(i) != T_NEWLINE:
            break
        i = i + 1
    if i >= g_token_count:
        return T_EOF
    return tok_k(i)

// Scan one balanced delimited group starting at token index `start` and return
// the index just after its closing delimiter. Used for the destructuring-binding
// lookahead; -1 means the delimiters do not balance.
fn v6_scan_balanced(start: int) -> int:
    i: mut = start
    depth: mut = 0
    loop:
        if i >= g_token_count:
            return -1
        k := tok_k(i)
        if k == T_EOF:
            return -1
        if k == T_LPAREN || k == T_LBRACKET || k == T_LBRACE || k == T_LT:
            depth = depth + 1
        else if k == T_RPAREN || k == T_RBRACKET || k == T_RBRACE || k == T_GT:
            depth = depth - 1
            if depth <= 0:
                return i + 1
        else if depth == 0:
            return i
        i = i + 1
    return -1

// True when the tokens at the current position form `<pattern> :=`, i.e. a
// destructuring binding rather than a tuple/relation expression.
fn v6_destructure_ahead() -> int:
    k := tok_k(cur_tok())
    if k != T_LPAREN && k != T_LT && k != T_LBRACE:
        return 0
    end := v6_scan_balanced(g_token_pos)
    if end < 0:
        return 0
    if v6_tok_k_at(end) == T_COLON_EQ:
        return 1
    return 0

// `a, b: T` / `x :=` shape lookahead for a binding declaration.
fn v6_looks_like_binding_decl() -> int:
    if v6_is_name_kw(tok_k(cur_tok())) == 0:
        return 0
    i: mut = g_token_pos + 1
    loop:
        if v6_tok_k_at(i) != T_COMMA:
            break
        i = i + 1
        if v6_is_name_kw(v6_tok_k_at(i)) == 0:
            return 0
        i = i + 1
    k := v6_tok_k_at(i)
    if k == T_COLON_EQ || k == T_COLON_DECL:
        return 1
    return 0

// ── compilation unit / file header (§2 / §12) ───────────────────────────
fn v6_is_fileid_decl() -> int:
    if tok_k(cur_tok()) == T_FILEID:
        return 1
    if tok_k(cur_tok()) == T_IDENT && streq(tok_lx(cur_tok()), "fileid") != 0:
        if v6_tok_k_at(g_token_pos + 1) == T_STRING:
            return 1
    return 0

fn v6_parse_path_list() -> int:
    v6_items_save()
    v6_items_begin()
    loop:
        if g_v6_panic != 0:
            break
        seg := v6_expect_name_ni("path segment")
        if g_v6_panic != 0:
            break
        v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, seg, TY_STRING, 0, tok_ln(cur_tok()), tok_cl(cur_tok())))
        if tok_k(cur_tok()) != T_PATHSEP:
            break
        advance_tok()
    res := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return res

fn v6_parse_import() -> int:
    t0 := cur_tok()
    v6_expect(T_IMPORT, "'import'")
    if g_v6_panic != 0:
        return -1
    proj: mut = -1
    if tok_k(cur_tok()) == T_AT:
        advance_tok()
        proj = v6_expect_name_ni("project name")
        if g_v6_panic != 0:
            return -1
    fid := v6_expect_name_ni("imported file identifier")
    if g_v6_panic != 0:
        return -1
    alias: mut = -1
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        alias = v6_expect_name_ni("import alias")
        if g_v6_panic != 0:
            return -1
    else if tok_k(cur_tok()) == T_COLON_BLOCK:
        v6_err("import alias must appear on the same line as 'import'")
        return -1
    v6_end_stmt()
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_IMPORT, alias, proj, 0, fid, 0, 0, tok_ln(t0), tok_cl(t0))

// §2.1: the default file identifier is the source file's basename without the
// `.cr` suffix. Only a name that is a valid identifier is used.
fn v6_basename_stem(path: string) -> string:
    sl := strlen(path)
    start: mut = 0
    i: mut = 0
    loop:
        if i >= sl:
            break
        if byteLoad(path, i) == 47:
            start = i + 1
        i = i + 1
    stem: mut = substr(path, start, sl - start)
    el := strlen(stem)
    if el > 2:
        c0 := byteLoad(stem, el - 3)
        c1 := byteLoad(stem, el - 2)
        c2 := byteLoad(stem, el - 1)
        if c0 == 46 && c1 == 99 && c2 == 114:
            stem = substr(stem, 0, el - 3)
    return stem

// Parse the whole V6 compilation unit. `default_fileid` is the §2.1 fallback
// (source basename without `.cr`), or -1 when there is none. Returns the unit
// node, or -1 on error.
fn parse_v6_unit(pdiag: string, default_fileid: int)-> int:
    v6_reset()
    g_token_pos = 0
    v6_items_save()
    v6_items_begin()
    fileid_ni: mut = default_fileid
    seen_fileid: mut = 0
    seen_mod: mut = 0
    loop:
        if g_v6_panic != 0:
            break
        v6_skip_newlines()
        if tok_k(cur_tok()) == T_EOF:
            break
        if v6_is_fileid_decl() != 0:
            if seen_fileid != 0:
                v6_err("duplicate 'fileid' declaration")
                break
            seen_fileid = 1
            advance_tok()
            if tok_k(cur_tok()) != T_STRING:
                v6_err("fileid requires a string literal")
                break
            s := tok_lx(cur_tok())
            advance_tok()
            if v6_is_identifier(s) == 0:
                v6_err("fileid must be a valid identifier, got '" + s + "'")
                break
            fileid_ni = str_intern(s)
            v6_end_stmt()
            next
        if tok_k(cur_tok()) == T_MOD:
            if seen_mod != 0:
                v6_err("duplicate 'mod' declaration")
                break
            seen_mod = 1
            t0m := cur_tok()
            advance_tok()
            segs := v6_parse_path_list()
            if g_v6_panic == 0:
                v6_items_push(alloc_node(V6_MOD_DECL, segs, 0, 0, 0, 0, 0, tok_ln(t0m), tok_cl(t0m)))
            v6_end_stmt()
            next
        if tok_k(cur_tok()) == T_IMPORT:
            imp := v6_parse_import()
            if g_v6_panic == 0:
                v6_items_push(imp)
            next
        break
    // ── top-level declarations ──
    loop:
        if g_v6_panic != 0:
            break
        v6_skip_newlines()
        if tok_k(cur_tok()) == T_EOF:
            break
        if tok_k(cur_tok()) == T_DEDENT:
            v6_err("unexpected dedent at top level")
            break
        if tok_k(cur_tok()) == T_MOD || tok_k(cur_tok()) == T_IMPORT:
            v6_err("fileid/mod/import must appear in the file header before declarations")
            break
        if v6_is_fileid_decl() != 0:
            v6_err("fileid/mod/import must appear in the file header before declarations")
            break
        v6_parse_top_decl(pdiag)
    items := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_UNIT, items, fileid_ni, 0, 0, 0, 0, 0, 0)

fn v6_parse_top_decl(pdiag: string):
    if g_v6_panic != 0:
        return
    labels := v6_parse_label_groups()
    if g_v6_panic != 0:
        return
    if labels >= 0:
        if tok_k(cur_tok()) != T_FN:
            v6_err("function label groups only apply to functions")
            return
        d := v6_parse_fn_decl(pdiag, labels)
        if g_v6_panic == 0:
            v6_items_push(d)
        return
    k := tok_k(cur_tok())
    if k == T_TYPE:
        v6_parse_type_alias_group()
        return
    if k == T_ENUM:
        v6_parse_enum_group()
        return
    if k == T_INTERFACE:
        v6_parse_interface_group(pdiag)
        return
    if k == T_IMPL:
        d2 := v6_parse_impl_decl(pdiag)
        if g_v6_panic == 0:
            v6_items_push(d2)
        return
    if k == T_FN:
        d3 := v6_parse_fn_decl(pdiag, -1)
        if g_v6_panic == 0:
            v6_items_push(d3)
        return
    if k == T_FLOW:
        d3f := v6_parse_fn_decl(pdiag, -1)
        if g_v6_panic == 0:
            v6_items_push(d3f)
        return
    if k == T_AT:
        d4 := v6_try_parse_comptime_decl(pdiag)
        if g_v6_panic != 0:
            return
        if d4 >= 0:
            v6_items_push(d4)
            return
        v6_err("only '@[...]' function label groups are valid before a declaration")
        return
    if v6_is_name_kw(k) != 0 && v6_looks_like_binding_decl() != 0:
        d5 := v6_parse_binding_decl(pdiag, 1)
        if g_v6_panic == 0:
            v6_items_push(d5)
        return
    if k == T_LPAREN || k == T_LT || k == T_LBRACE:
        if v6_destructure_ahead() != 0:
            d6 := v6_parse_destructure_decl(pdiag, 1)
            if g_v6_panic == 0:
                v6_items_push(d6)
            return
    v6_err("unexpected '" + v6_here() + "' at top level")

fn v6_try_parse_comptime_decl(pdiag: string)-> int:
    // `@comptime:` top-level Region (§17.1; M0 accepts the syntax only).
    if v6_tok_k_at(g_token_pos + 1) != T_IDENT:
        return -1
    is_ct: mut = 0
    if streq(tok_lx(g_token_pos + 1), "comptime") != 0:
        is_ct = 1
    if is_ct == 0:
        return -1
    n2 := v6_tok_k_at(g_token_pos + 2)
    if n2 != T_COLON_BLOCK && n2 != T_COLON_DECL:
        return -1
    t0 := cur_tok()
    advance_tok()
    advance_tok()
    g_comptime_region_depth = g_comptime_region_depth + 1
    blk := v6_parse_process_body(pdiag)
    g_comptime_region_depth = g_comptime_region_depth - 1
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_COMPTIME_DECL, blk, 0, 0, 0, 0, 0, tok_ln(t0), tok_cl(t0))

// ── function label groups (§8.1 / §1.3.5) ────────────────────────────────
fn v6_label_known(name: string) -> int:
    if streq(name, "pub") != 0:
        return 1
    if streq(name, "extern") != 0:
        return 1
    if streq(name, "flow") != 0:
        return 1
    if streq(name, "comptime") != 0:
        return 1
    if streq(name, "lazy") != 0:
        return 1
    if streq(name, "apx") != 0:
        return 1
    if streq(name, "ffi") != 0:
        return 1
    if streq(name, "hotpatch") != 0:
        return 1
    if streq(name, "executionDomain") != 0:
        return 1
    if streq(name, "syntax") != 0:
        return 1
    if streq(name, "spec") != 0:
        return 1
    if streq(name, "unsafe") != 0:
        return 1
    return 0

// Consume `(` ... `)` at token level and return a V6_LIST of V6_RAW lexemes.
// M0 keeps the original text for label arguments and directive arguments; it
// builds no semantics for them.
// ─── M4 batch 3: minimal syntax-extension rules (§17.5/§17.8) ──────────────
// Supported subset: expression rules whose pattern is a sequence of string
// literals and `Identifier` captures, followed by `=> expression`. Rules are
// visible in their defining file. Matching is token-exact; ambiguity is SX02,
// expansions are bounded, and captured identifiers keep their call-site binding.
SX_RULE_CELLS : int = 9

fn sx_label_category(lbls: int) -> int:
    if lbls < 0:
        return -1
    lst := ast_a(lbls)
    n := v6_list_count(lst)
    i: mut = 0
    loop:
        if i >= n:
            return -1
        lbl := v6_list_at(lst, i)
        if streq(istr_get(ast_int_val(lbl)), "syntax") != 0:
            args := ast_c(lbl)
            if args < 0:
                return -1
            if v6_list_count(args) < 1:
                return -1
            raw := v6_list_at(args, 0)
            if raw < 0:
                return -1
            return ast_int_val(raw)
        i = i + 1
    return -1

fn sx_pat_push(kind: int, val: int):
    if g_sx_pat_count >= g_sx_pat_cap:
        grow_sx_pats(g_sx_pat_count + 1)
    encodeField(g_sx_pat_kind, g_sx_pat_count * 8, kind, littleEndianField(8))
    encodeField(g_sx_pat_val, g_sx_pat_count * 8, val, littleEndianField(8))
    g_sx_pat_count = g_sx_pat_count + 1

fn sx_empty_block(line: int, col: int) -> int:
    return alloc_node(EXPR_BLOCK, g_block_stmt_count, 0, 0, 0, 0, 0, line, col)

fn sx_parse_rule(pdiag: string, lbls: int, cat_ni: int, fn_name_ni: int, fn_line: int, fn_col: int)-> int:
    cat := istr_get(cat_ni)
    if streq(cat, "expression") == 0:
        check_error(EC_SX_RULE, "syntax rule category not supported in this batch; only 'expression' is implemented", fn_line, fn_col)
        return sx_empty_block(fn_line, fn_col)
    pat_start := g_sx_pat_count
    pat_n: mut = 0
    first_lit: mut = -1
    loop:
        if tok_k(cur_tok()) == T_NEWLINE:
            advance_tok()
            next
        if tok_k(cur_tok()) == T_FATARROW || tok_k(cur_tok()) == T_EOF:
            break
        t := cur_tok()
        if tok_k(t) == T_STRING:
            lit := str_intern(tok_lx(t))
            if pat_n == 0:
                first_lit = lit
            sx_pat_push(0, lit)
            pat_n = pat_n + 1
            advance_tok()
        else if tok_k(t) == T_IDENT && tok_k(t + 1) == T_COLON_DECL:
            cname := str_intern(tok_lx(t))
            advance_tok()   // capture name
            advance_tok()   // ':'
            if tok_k(cur_tok()) != T_IDENT:
                check_error(EC_SX_RULE, "syntax capture requires a syntax category after ':'", tok_ln(t), tok_cl(t))
                return sx_empty_block(fn_line, fn_col)
            cat2 := tok_lx(cur_tok())
            advance_tok()
            if streq(cat2, "Identifier") == 0:
                check_error(EC_SX_RULE, "syntax capture category not supported in this batch; only 'Identifier' is implemented", tok_ln(t), tok_cl(t))
                return sx_empty_block(fn_line, fn_col)
            sx_pat_push(1, cname)
            pat_n = pat_n + 1
        else:
            check_error(EC_SX_RULE, "unsupported syntax-rule pattern item; use string literals and 'name: Identifier' captures", tok_ln(t), tok_cl(t))
            return sx_empty_block(fn_line, fn_col)
    if first_lit < 0 || pat_n == 0:
        check_error(EC_SX_RULE, "syntax rule pattern must start with a string literal", fn_line, fn_col)
        return sx_empty_block(fn_line, fn_col)
    while tok_k(cur_tok()) == T_NEWLINE:
        advance_tok()
    if tok_k(cur_tok()) != T_FATARROW:
        check_error(EC_SX_RULE, "syntax rule requires '=>' followed by its expansion", fn_line, fn_col)
        return sx_empty_block(fn_line, fn_col)
    advance_tok()   // '=>'
    g_want_value = 1
    exp := parse_expr(pdiag)
    g_want_value = 0
    if exp < 0:
        check_error(EC_SX_RULE, "syntax rule expansion is not a valid expression", fn_line, fn_col)
        return sx_empty_block(fn_line, fn_col)
    owner_fid := fileid_of_line(fn_line)
    dup: mut = 0
    di: mut = 0
    loop:
        if di >= g_sx_rule_count:
            break
        drow := di * SX_RULE_CELLS * 8
        if decodeField(g_sx_rules, drow + 48, signedLittleEndianField(8)) == owner_fid && decodeField(g_sx_rules, drow + 56, signedLittleEndianField(8)) == fn_line:
            dup = 1
            break
        di = di + 1
    if dup != 0:
        return sx_empty_block(fn_line, fn_col)
    grow_sx_rules(g_sx_rule_count + 1)
    row := g_sx_rule_count * SX_RULE_CELLS * 8
    encodeField(g_sx_rules, row, fn_name_ni, littleEndianField(8))
    encodeField(g_sx_rules, row + 8, cat_ni, littleEndianField(8))
    encodeField(g_sx_rules, row + 16, first_lit, littleEndianField(8))
    encodeField(g_sx_rules, row + 24, pat_start, littleEndianField(8))
    encodeField(g_sx_rules, row + 32, pat_n, littleEndianField(8))
    encodeField(g_sx_rules, row + 40, exp, littleEndianField(8))
    encodeField(g_sx_rules, row + 48, fileid_of_line(fn_line), littleEndianField(8))
    encodeField(g_sx_rules, row + 56, fn_line, littleEndianField(8))
    encodeField(g_sx_rules, row + 64, fn_col, littleEndianField(8))
    g_sx_rule_count = g_sx_rule_count + 1
    if g_v6_trace != 0:
        println("[sx] registered count=" + intStr(g_sx_rule_count) + " cat=" + istr_get(cat_ni) + " first=" + istr_get(first_lit) + " pat_n=" + intStr(pat_n))
    return sx_empty_block(fn_line, fn_col)

fn sx_clone_plain(n: int, line: int, col: int) -> int:
    if n < 0:
        return -1
    k := ast_kind(n)
    if k == EXPR_INT || k == EXPR_BOOL || k == EXPR_STRING || k == EXPR_CHAR || k == EXPR_DEX:
        return alloc_node(k, 0, 0, 0, ast_int_val(n), ast_type_val(n), 0, line, col)
    if k == EXPR_IDENT:
        return alloc_node(EXPR_IDENT, 0, 0, 0, ast_int_val(n), 0, 0, line, col)
    if k == EXPR_UNARY:
        a := sx_clone_plain(ast_a(n), line, col)
        return alloc_node(EXPR_UNARY, a, 0, ast_c(n), 0, 0, 0, line, col)
    if k == EXPR_BINARY:
        a := sx_clone_plain(ast_a(n), line, col)
        b := sx_clone_plain(ast_b(n), line, col)
        return alloc_node(EXPR_BINARY, a, b, ast_c(n), 0, 0, 0, line, col)
    if k == EXPR_CALL:
        f := sx_clone_plain(ast_a(n), line, col)
        first: mut = -1
        prev: mut = -1
        an: mut = ast_b(n)
        loop:
            if an < 0:
                break
            av := sx_clone_plain(ast_a(an), line, col)
            wn := alloc_node(EXPR_ARG, av, -1, 0, 0, 0, 0, line, col)
            if first < 0:
                first = wn
            if prev >= 0:
                ast_set_b(prev, wn)
            prev = wn
            an = ast_b(an)
        return alloc_node(EXPR_CALL, f, first, ast_c(n), 0, ast_type_val(n), 0, line, col)
    if k == EXPR_FIELD:
        a := sx_clone_plain(ast_a(n), line, col)
        return alloc_node(EXPR_FIELD, a, 0, 0, ast_int_val(n), 0, ast_data(n), line, col)
    if k == EXPR_INDEX:
        a := sx_clone_plain(ast_a(n), line, col)
        b := sx_clone_plain(ast_b(n), line, col)
        return alloc_node(EXPR_INDEX, a, b, 0, 0, 0, 0, line, col)
    return -1

fn sx_clone_exp(n: int, cap_names: string, cap_vals: string, cap_n: int, rule_line: int, line: int, col: int) -> int:
    if n < 0:
        return -1
    k := ast_kind(n)
    if k == EXPR_IDENT:
        name_ni := ast_int_val(n)
        i: mut = 0
        loop:
            if i >= cap_n:
                break
            if decodeField(cap_names, i * 8, signedLittleEndianField(8)) == name_ni:
                return sx_clone_plain(decodeField(cap_vals, i * 8, signedLittleEndianField(8)), line, col)
            i = i + 1
        return alloc_node(EXPR_IDENT, 0, 0, 0, name_ni, 0, 0, line, col)
    if k == EXPR_INT || k == EXPR_BOOL || k == EXPR_STRING || k == EXPR_CHAR || k == EXPR_DEX:
        return alloc_node(k, 0, 0, 0, ast_int_val(n), ast_type_val(n), 0, line, col)
    if k == EXPR_UNARY:
        a := sx_clone_exp(ast_a(n), cap_names, cap_vals, cap_n, rule_line, line, col)
        return alloc_node(EXPR_UNARY, a, 0, ast_c(n), 0, 0, 0, line, col)
    if k == EXPR_BINARY:
        a := sx_clone_exp(ast_a(n), cap_names, cap_vals, cap_n, rule_line, line, col)
        b := sx_clone_exp(ast_b(n), cap_names, cap_vals, cap_n, rule_line, line, col)
        return alloc_node(EXPR_BINARY, a, b, ast_c(n), 0, 0, 0, line, col)
    if k == EXPR_CALL:
        f := sx_clone_exp(ast_a(n), cap_names, cap_vals, cap_n, rule_line, line, col)
        first: mut = -1
        prev: mut = -1
        an: mut = ast_b(n)
        loop:
            if an < 0:
                break
            av := sx_clone_exp(ast_a(an), cap_names, cap_vals, cap_n, rule_line, line, col)
            wn := alloc_node(EXPR_ARG, av, -1, 0, 0, 0, 0, line, col)
            if first < 0:
                first = wn
            if prev >= 0:
                ast_set_b(prev, wn)
            prev = wn
            an = ast_b(an)
        return alloc_node(EXPR_CALL, f, first, ast_c(n), 0, ast_type_val(n), 0, line, col)
    if k == EXPR_FIELD:
        a := sx_clone_exp(ast_a(n), cap_names, cap_vals, cap_n, rule_line, line, col)
        return alloc_node(EXPR_FIELD, a, 0, 0, ast_int_val(n), 0, ast_data(n), line, col)
    if k == EXPR_INDEX:
        a := sx_clone_exp(ast_a(n), cap_names, cap_vals, cap_n, rule_line, line, col)
        b := sx_clone_exp(ast_b(n), cap_names, cap_vals, cap_n, rule_line, line, col)
        return alloc_node(EXPR_INDEX, a, b, 0, 0, 0, 0, line, col)
    check_error(EC_SX_EXPANSION, "syntax expansion construct is not supported in this batch", rule_line, col)
    return -1

fn sx_sm_of_fid(fid: int) -> int:
    if fid < 0:
        return -1
    i: mut = 0
    loop:
        if i >= state.files.fileCount:
            return -1
        if fileRowName(state, i) == fid:
            return fileRowSourceMap(state, i)
        i = i + 1
    return -1

// A rule is visible in its own file and in files that (transitively) import the
// rule's file. Unimported modules are not visible.
fn sx_rule_visible(caller_fid: int, rule_fid: int) -> int:
    if caller_fid < 0 || rule_fid < 0:
        return 0
    if caller_fid == rule_fid:
        return 1
    csm := sx_sm_of_fid(caller_fid)
    rsm := sx_sm_of_fid(rule_fid)
    if csm < 0 || rsm < 0:
        return 0
    // SourceManager ids include the prelude/manifests and are not bounded by
    // g_import_count; size the visited tables by the largest referenced id.
    n: mut = g_import_count + 1
    fi2: mut = 0
    loop:
        if fi2 >= state.files.fileCount:
            break
        sid := fileRowSourceMap(state, fi2)
        if sid + 1 > n:
            n = sid + 1
        fi2 = fi2 + 1
    ee2: mut = 0
    loop:
        if ee2 >= g_import_edge_count:
            break
        sid2 := decodeField(g_import_to_sm, ee2 * 8, signedLittleEndianField(8))
        if sid2 + 1 > n:
            n = sid2 + 1
        ee2 = ee2 + 1
    mark := alloc(n * 8)
    frontier := alloc(n * 8)
    i: mut = 0
    loop:
        if i >= n:
            break
        encodeField(mark, i * 8, 0, littleEndianField(8))
        i = i + 1
    encodeField(mark, csm * 8, 1, littleEndianField(8))
    encodeField(frontier, 0, csm, littleEndianField(8))
    fc: mut = 1
    head: mut = 0
    loop:
        if head >= fc:
            return 0
        cur := decodeField(frontier, head * 8, signedLittleEndianField(8))
        if cur == rsm:
            return 1
        e: mut = 0
        loop:
            if e >= g_import_edge_count:
                break
            if decodeField(g_import_from_sm, e * 8, signedLittleEndianField(8)) == cur:
                nxt := decodeField(g_import_to_sm, e * 8, signedLittleEndianField(8))
                if nxt >= 0 && nxt < n && decodeField(mark, nxt * 8, signedLittleEndianField(8)) == 0:
                    encodeField(mark, nxt * 8, 1, littleEndianField(8))
                    encodeField(frontier, fc * 8, nxt, littleEndianField(8))
                    fc = fc + 1
            e = e + 1
        head = head + 1
    return 0

fn sx_try_expand() -> int:
    t := cur_tok()
    if tok_k(t) == T_EOF:
        return -1
    line := tok_ln(t)
    col := tok_cl(t)
    fid := fileid_of_line(line)
    lx := tok_lx(t)
    if g_v6_trace != 0:
        println("[sx] try lx=" + lx + " rules=" + intStr(g_sx_rule_count))
    matches: mut = 0
    match_rule: mut = -1
    match_end: mut = -1
    sel_names : string, mut = ""
    sel_vals : string, mut = ""
    sel_n: mut = 0
    sel_lines : string, mut = ""
    sel_cols : string, mut = ""
    i: mut = 0
    loop:
        if i >= g_sx_rule_count:
            break
        row := i * SX_RULE_CELLS * 8
        rfid := decodeField(g_sx_rules, row + 48, signedLittleEndianField(8))
        if sx_rule_visible(fid, rfid) != 0:
            first := decodeField(g_sx_rules, row + 16, signedLittleEndianField(8))
            if streq(lx, istr_get(first)) != 0:
                save_pos := g_token_pos
                save_ast := g_ast_count
                pat_start := decodeField(g_sx_rules, row + 24, signedLittleEndianField(8))
                pat_n := decodeField(g_sx_rules, row + 32, signedLittleEndianField(8))
                cnames := alloc((pat_n + 1) * 8)
                cvals := alloc((pat_n + 1) * 8)
                clines := alloc((pat_n + 1) * 8)
                ccols := alloc((pat_n + 1) * 8)
                cn: mut = 0
                ok: mut = 1
                j: mut = 0
                loop:
                    if j >= pat_n:
                        break
                    kind := decodeField(g_sx_pat_kind, (pat_start + j) * 8, signedLittleEndianField(8))
                    val := decodeField(g_sx_pat_val, (pat_start + j) * 8, signedLittleEndianField(8))
                    if kind == 0:
                        if tok_k(cur_tok()) == T_EOF:
                            ok = 0
                            break
                        if streq(tok_lx(cur_tok()), istr_get(val)) == 0:
                            ok = 0
                            break
                        advance_tok()
                    else:
                        if tok_k(cur_tok()) != T_IDENT:
                            ok = 0
                            break
                        ct := cur_tok()
                        encodeField(cnames, cn * 8, val, littleEndianField(8))
                        encodeField(cvals, cn * 8, str_intern(tok_lx(ct)), littleEndianField(8))
                        encodeField(clines, cn * 8, tok_ln(ct), littleEndianField(8))
                        encodeField(ccols, cn * 8, tok_cl(ct), littleEndianField(8))
                        cn = cn + 1
                        advance_tok()
                    j = j + 1
                if ok != 0:
                    matches = matches + 1
                    match_rule = i
                    match_end = g_token_pos
                    sel_names = cnames
                    sel_vals = cvals
                    sel_n = cn
                    sel_lines = clines
                    sel_cols = ccols
                g_token_pos = save_pos
                g_ast_count = save_ast
        i = i + 1
    if g_v6_trace != 0:
        println("[sx] result matches=" + intStr(matches) + " rule=" + intStr(match_rule))
    if matches > 1:
        check_error(EC_SX_CONFLICT, "syntax extension conflict: multiple rules match this call site", line, col)
        return -1
    if matches == 0:
        return -1
    g_sx_expansions = g_sx_expansions + 1
    if g_sx_expansions > 1024:
        check_error(EC_SX_BUDGET, "syntax expansion budget exceeded (limit 1024)", line, col)
        return -1
    g_token_pos = match_end
    cap_nodes := alloc((sel_n + 1) * 8)
    k: mut = 0
    loop:
        if k >= sel_n:
            break
        cn2 := alloc_node(EXPR_IDENT, 0, 0, 0, decodeField(sel_vals, k * 8, signedLittleEndianField(8)), 0, 0, decodeField(sel_lines, k * 8, signedLittleEndianField(8)), decodeField(sel_cols, k * 8, signedLittleEndianField(8)))
        encodeField(cap_nodes, k * 8, cn2, littleEndianField(8))
        k = k + 1
    crow := match_rule * SX_RULE_CELLS * 8
    rule_line := decodeField(g_sx_rules, crow + 56, signedLittleEndianField(8))
    return sx_clone_exp(decodeField(g_sx_rules, crow + 40, signedLittleEndianField(8)), sel_names, cap_nodes, sel_n, rule_line, line, col)

fn v6_consume_balanced_raw() -> int:
    v6_items_save()
    v6_items_begin()
    v6_expect(T_LPAREN, "'('")
    if g_v6_panic != 0:
        v6_items_restore()
        return -1
    depth: mut = 1
    loop:
        if g_v6_panic != 0:
            break
        k := tok_k(cur_tok())
        if k == T_EOF:
            v6_err("unterminated '('")
            break
        if k == T_LPAREN:
            depth = depth + 1
        else if k == T_RPAREN:
            depth = depth - 1
            if depth == 0:
                advance_tok()
                break
        t := cur_tok()
        v6_items_push(alloc_node(V6_RAW, 0, 0, 0, str_intern(tok_lx(t)), 0, 0, tok_ln(t), tok_cl(t)))
        advance_tok()
    res := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return res

fn v6_parse_label_group():
    at_line := tok_ln(cur_tok())
    advance_tok()
    v6_expect(T_LBRACKET, "'[' after '@'")
    if g_v6_panic != 0:
        return
    if tok_ln(cur_tok()) != at_line:
        v6_err("function label group must be written on a single line")
        return
    if tok_k(cur_tok()) != T_RBRACKET:
        loop:
            if g_v6_panic != 0:
                return
            force: mut = 0
            negative: mut = 0
            if tok_k(cur_tok()) == T_BANG:
                force = 1
                advance_tok()
            if tok_k(cur_tok()) == T_MINUS:
                negative = 1
                advance_tok()
            if v6_is_name_kw(tok_k(cur_tok())) == 0:
                v6_err("expected function label name, got '" + v6_here() + "'")
                return
            name := tok_lx(cur_tok())
            advance_tok()
            if v6_label_known(name) == 0:
                v6_err("unknown function label '" + name + "'")
                return
            args: mut = -1
            if tok_k(cur_tok()) == T_LPAREN:
                args = v6_consume_balanced_raw()
                if g_v6_panic != 0:
                    return
            // §8.1 direction/strength rules for the labels with defined forms.
            if streq(name, "pub") != 0:
                if negative != 0:
                    v6_err("label 'pub' does not support a negative form")
                    return
                g_v6_label_flags = g_v6_label_flags + V6_LABEL_PUB
            if streq(name, "flow") != 0:
                if negative == 0:
                    g_v6_label_flags = g_v6_label_flags + V6_LABEL_FLOW
            if streq(name, "extern") != 0:
                if negative != 0:
                    v6_err("label 'extern' does not support a negative form")
                    return
                g_v6_label_flags = g_v6_label_flags + V6_LABEL_EXTERN
                if force != 0:
                    g_v6_label_flags = g_v6_label_flags + V6_LABEL_FORCED_EXTERN
            if streq(name, "unsafe") != 0:
                if negative != 0 || force == 0:
                    v6_err("label 'unsafe' only supports the forced form '@[!unsafe]'")
                    return
            if streq(name, "spec") != 0:
                if force != 0 || negative != 0:
                    v6_err("label 'spec' only supports the bare form '@[spec]'")
                    return
            ln := alloc_node(V6_LABEL, force, negative, args, str_intern(name), 0, 0, at_line, tok_cl(cur_tok()))
            v6_items_push(ln)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                next
            break
    rbr := v6_expect(T_RBRACKET, "']' closing the label group")
    if g_v6_panic != 0:
        return
    if tok_ln(rbr) != at_line:
        v6_err("function label group must be written on a single line")
        return
    g_v6_label_last_line = tok_ln(rbr)
    v6_end_stmt()

fn v6_parse_label_groups() -> int:
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) != T_AT:
        return -1
    if v6_tok_k_at(g_token_pos + 1) != T_LBRACKET:
        return -1
    v6_items_save()
    v6_items_begin()
    g_v6_label_flags = 0
    last_line: mut = -1
    loop:
        if tok_k(cur_tok()) != T_AT:
            break
        if v6_tok_k_at(g_token_pos + 1) != T_LBRACKET:
            break
        v6_parse_label_group()
        if g_v6_panic != 0:
            v6_items_restore()
            return -1
        last_line = g_v6_label_last_line
    if tok_k(cur_tok()) == T_EOF:
        v6_err("function label group is not followed by a function")
        v6_items_restore()
        return -1
    if tok_ln(cur_tok()) != last_line + 1:
        v6_err("function label group must be immediately followed by its function (no blank line)")
        v6_items_restore()
        return -1
    node := alloc_node(V6_LABELS, v6_make_list(g_v6_items, g_v6_items_count), 0, 0, g_v6_label_flags, 0, 0, last_line, 1)
    v6_items_restore()
    return node

fn v6_labels_flags(labels: int) -> int:
    if labels < 0:
        return 0
    return ast_int_val(labels)

// Λ0 build path: `@[hotpatch(ver=N)]` / `@[!hotpatch]` carries the hotpatch
// version the legacy build consumes (it previously came from `@hotpatch(ver=N)`).
fn v6_label_hotpatch_ver(labels: int) -> int:
    if labels < 0:
        return -1
    lst := ast_a(labels)
    n := v6_list_count(lst)
    i: mut = 0
    loop:
        if i >= n:
            return -1
        lbl := v6_list_at(lst, i)
        if streq(istr_get(ast_int_val(lbl)), "hotpatch") != 0:
            args := ast_c(lbl)
            if args < 0:
                return 1
            an := v6_list_count(args)
            j: mut = 0
            loop:
                if j + 2 >= an:
                    return 1
                a0 := v6_list_at(args, j)
                a1 := v6_list_at(args, j + 1)
                a2 := v6_list_at(args, j + 2)
                if streq(istr_get(ast_int_val(a0)), "ver") != 0 && streq(istr_get(ast_int_val(a1)), "=") != 0:
                    return atoi(istr_get(ast_int_val(a2)))
                j = j + 1
        i = i + 1

fn v6_has_flag(flags: int, bit: int) -> int:
    if flags <= 0:
        return 0
    v: mut = flags
    b: mut = bit
    loop:
        if b <= 1:
            break
        v = v / 2
        b = b / 2
    if v % 2 == 1:
        return 1
    return 0

// ── functions (§8) ───────────────────────────────────────────────────────
fn v6_parse_params(pdiag: string)-> int:
    v6_items_save()
    v6_items_begin()
    if tok_k(cur_tok()) != T_RPAREN:
        loop:
            if g_v6_panic != 0:
                break
            p := v6_parse_param(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(p)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_RPAREN:
                    break
                next
            break
    res := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return res

fn v6_parse_param(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    // Receiver form (§12.3): this / &this / &mut this.
    if tok_k(cur_tok()) == T_AMPERSAND:
        advance_tok()
        m: mut = 0
        if tok_k(cur_tok()) == T_MUT:
            m = 1
            advance_tok()
        if v6_is_word("this") == 0:
            v6_err("only 'this' may be used as a reference receiver")
            return -1
        advance_tok()
        pat := alloc_node(V6_IDENT_PATTERN, 0, 0, 0, str_intern("this"), 0, 0, line, col)
        inner := v6_base_type("this", line, col)
        typ := alloc_node(V6_REF_TYPE, inner, 0, 0, m, 0, 0, line, col)
        return alloc_node(V6_PARAM, pat, typ, -1, 0, 0, 0, line, col)
    if tok_k(cur_tok()) == T_MUT:
        v6_err("'mut' must follow a parameter name")
        return -1
    pat2 := v6_parse_pattern(pdiag, 0)
    if g_v6_panic != 0:
        return -1
    typ2: mut = -1
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        typ2 = v6_parse_type()
        if g_v6_panic != 0:
            return -1
    default: mut = -1
    if tok_k(cur_tok()) == T_EQ:
        advance_tok()
        default = v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
    if typ2 < 0 && ast_kind(pat2) == V6_IDENT_PATTERN:
        if streq(istr_get(ast_int_val(pat2)), "this") != 0:
            typ2 = v6_base_type("this", line, col)
    return alloc_node(V6_PARAM, pat2, typ2, default, 0, 0, 0, line, col)

fn v6_parse_fn_decl(pdiag: string, labels: int)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    if tok_k(cur_tok()) == T_FLOW:
        advance_tok()
        if tok_k(cur_tok()) == T_FN:
            advance_tok()
    else:
        v6_expect(T_FN, "'fn'")
        if g_v6_panic != 0:
            return -1
    name_ni := v6_expect_name_ni("function name")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_LBRACKET:
        v6_err("explicit generic parameter lists are not V6 syntax")
        return -1
    v6_expect(T_LPAREN, "'(' after the function name")
    if g_v6_panic != 0:
        return -1
    params := v6_parse_params(pdiag)
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RPAREN, "')' closing the parameter list")
    if g_v6_panic != 0:
        return -1
    ret: mut = -1
    if tok_k(cur_tok()) == T_ARROW:
        advance_tok()
        ret = v6_parse_type()
        if g_v6_panic != 0:
            return -1
    body: mut = -1
    if tok_k(cur_tok()) == T_COLON_DECL:
        // Single-expression body (§8.2).
        advance_tok()
        if v6_at_line_end() != 0:
            v6_err("expected a single-expression function body after ':'")
            return -1
        body = v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        v6_end_stmt()
    else if tok_k(cur_tok()) == T_COLON_BLOCK:
        body = v6_parse_region(pdiag, 0, 1)
        if g_v6_panic != 0:
            return -1
        v6_end_stmt()
    else:
        v6_end_stmt()
    if g_v6_panic != 0:
        return -1
    if body < 0:
        // §8.1: a body-less declaration must be forced with `@[!extern]`.
        flags := v6_labels_flags(labels)
        if v6_has_flag(flags, V6_LABEL_EXTERN) == 0:
            v6_err("a function declaration without a body requires the '@[!extern]' label")
            return -1
        if v6_has_flag(flags, V6_LABEL_FORCED_EXTERN) == 0:
            v6_err("a body-less function requires the forced form '@[!extern]'")
            return -1
    if ret < 0:
        ret = v6_base_type("unit", line, col)
    return alloc_node(V6_FN_DECL, params, labels, ret, name_ni, 0, body, line, col)

// ── continuous declaration groups (§1.7) ─────────────────────────────────
fn v6_parse_one_type_alias():
    t0 := cur_tok()
    name_ni := v6_expect_name_ni("type alias name")
    if g_v6_panic != 0:
        return
    v6_expect(T_EQ, "'=' after the type alias name")
    if g_v6_panic != 0:
        return
    typ := v6_parse_type()
    if g_v6_panic != 0:
        return
    v6_end_stmt()
    if g_v6_panic != 0:
        return
    v6_items_push(alloc_node(V6_TYPE_ALIAS, typ, 0, 0, name_ni, 0, 0, tok_ln(t0), tok_cl(t0)))

fn v6_and_starts_decl() -> int:
    k := tok_k(cur_tok())
    if k == T_TYPE || k == T_ENUM || k == T_INTERFACE || k == T_FN:
        return 1
    return 0

fn v6_parse_type_alias_group():
    v6_expect(T_TYPE, "'type'")
    if g_v6_panic != 0:
        return
    v6_parse_one_type_alias()
    if g_v6_panic != 0:
        return
    v6_skip_newlines()
    loop:
        if g_v6_panic != 0:
            return
        if v6_is_word("and") == 0:
            break
        advance_tok()
        if v6_and_starts_decl() != 0:
            v6_err("'and' may only continue declarations of the same category")
            return
        v6_parse_one_type_alias()
        v6_skip_newlines()

fn v6_parse_enum_variant() -> int:
    t0 := cur_tok()
    name_ni := v6_expect_name_ni("enum variant name")
    if g_v6_panic != 0:
        return -1
    types: mut = -1
    if tok_k(cur_tok()) == T_LPAREN:
        advance_tok()
        v6_items_save()
        v6_items_begin()
        if tok_k(cur_tok()) != T_RPAREN:
            loop:
                if g_v6_panic != 0:
                    break
                ty := v6_parse_type()
                if g_v6_panic != 0:
                    break
                v6_items_push(ty)
                if tok_k(cur_tok()) == T_COMMA:
                    advance_tok()
                    if tok_k(cur_tok()) == T_RPAREN:
                        break
                    next
                break
        types = v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RPAREN, "')' closing the variant payload")
        if g_v6_panic != 0:
            return -1
    return alloc_node(V6_VARIANT, types, 0, 0, name_ni, 0, 0, tok_ln(t0), tok_cl(t0))

fn v6_parse_enum_variants() -> int:
    v6_items_save()
    v6_items_begin()
    if tok_k(cur_tok()) == T_COLON_DECL:
        // Single-line form: `enum E: | A | B(int)`
        advance_tok()
        loop:
            if g_v6_panic != 0:
                break
            if tok_k(cur_tok()) == T_PIPE:
                advance_tok()
            else if g_v6_items_count == 0:
                v6_err("expected an enum variant")
                break
            else:
                break
            vv := v6_parse_enum_variant()
            if g_v6_panic != 0:
                break
            v6_items_push(vv)
            if tok_k(cur_tok()) != T_PIPE:
                break
    else:
        v6_expect(T_COLON_BLOCK, "':' to open the enum body")
        if g_v6_panic != 0:
            v6_items_restore()
            return -1
        v6_skip_newlines()
        if tok_k(cur_tok()) != T_INDENT:
            res0 := v6_make_list(g_v6_items, g_v6_items_count)
            v6_items_restore()
            return res0
        advance_tok()
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            if tok_k(cur_tok()) == T_PIPE:
                advance_tok()
            vv2 := v6_parse_enum_variant()
            if g_v6_panic != 0:
                break
            v6_items_push(vv2)
            v6_end_stmt()
        v6_expect(T_DEDENT, "end of enum body")
    res := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return res

fn v6_parse_one_enum():
    t0 := cur_tok()
    name_ni := v6_expect_name_ni("enum name")
    if g_v6_panic != 0:
        return
    if tok_k(cur_tok()) == T_LBRACKET:
        v6_err("explicit generic parameter lists are not V6 syntax")
        return
    variants := v6_parse_enum_variants()
    if g_v6_panic != 0:
        return
    v6_end_stmt()
    if g_v6_panic != 0:
        return
    v6_items_push(alloc_node(V6_ENUM_DECL, variants, 0, 0, name_ni, 0, 0, tok_ln(t0), tok_cl(t0)))

fn v6_parse_enum_group():
    v6_expect(T_ENUM, "'enum'")
    if g_v6_panic != 0:
        return
    v6_parse_one_enum()
    if g_v6_panic != 0:
        return
    v6_skip_newlines()
    loop:
        if g_v6_panic != 0:
            return
        if v6_is_word("and") == 0:
            break
        advance_tok()
        if v6_and_starts_decl() != 0:
            v6_err("'and' may only continue declarations of the same category")
            return
        v6_parse_one_enum()
        v6_skip_newlines()

fn v6_parse_interface_method(pdiag: string, labels: int)-> int:
    t0 := cur_tok()
    v6_expect(T_FN, "'fn'")
    if g_v6_panic != 0:
        return -1
    name_ni := v6_expect_name_ni("method name")
    if g_v6_panic != 0:
        return -1
    v6_expect(T_LPAREN, "'(' after the method name")
    if g_v6_panic != 0:
        return -1
    params := v6_parse_params(pdiag)
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RPAREN, "')' closing the parameter list")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) != T_ARROW:
        v6_err("interface method signatures require '-> Type'")
        return -1
    advance_tok()
    ret := v6_parse_type()
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_COLON_BLOCK || tok_k(cur_tok()) == T_COLON_DECL:
        v6_err("interface methods must not have a body")
        return -1
    return alloc_node(V6_METHOD, params, labels, ret, name_ni, 0, 0, tok_ln(t0), tok_cl(t0))

fn v6_parse_interface_methods(pdiag: string)-> int:
    v6_items_save()
    v6_items_begin()
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        m := v6_parse_interface_method(pdiag, -1)
        if g_v6_panic == 0:
            v6_items_push(m)
        resd := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        return resd
    v6_expect(T_COLON_BLOCK, "':' to open the interface body")
    if g_v6_panic != 0:
        v6_items_restore()
        return -1
    v6_skip_newlines()
    if tok_k(cur_tok()) != T_INDENT:
        rese := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        return rese
    advance_tok()
    loop:
        if g_v6_panic != 0:
            break
        v6_skip_newlines()
        if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
            break
        im_labels := v6_parse_label_groups()
        if g_v6_panic != 0:
            break
        if tok_k(cur_tok()) != T_FN:
            v6_err("expected a method signature 'fn' in interface")
            break
        m2 := v6_parse_interface_method(pdiag, im_labels)
        if g_v6_panic != 0:
            break
        v6_items_push(m2)
        v6_end_stmt()
    v6_expect(T_DEDENT, "end of interface body")
    res := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return res

fn v6_parse_one_interface(pdiag: string):
    t0 := cur_tok()
    name_ni := v6_expect_name_ni("interface name")
    if g_v6_panic != 0:
        return
    if tok_k(cur_tok()) == T_LBRACKET:
        v6_err("explicit generic parameter lists are not V6 syntax")
        return
    methods := v6_parse_interface_methods(pdiag)
    if g_v6_panic != 0:
        return
    v6_end_stmt()
    if g_v6_panic != 0:
        return
    v6_items_push(alloc_node(V6_INTERFACE_DECL, methods, 0, 0, name_ni, 0, 0, tok_ln(t0), tok_cl(t0)))

fn v6_parse_interface_group(pdiag: string):
    v6_expect(T_INTERFACE, "'interface'")
    if g_v6_panic != 0:
        return
    v6_parse_one_interface(pdiag)
    if g_v6_panic != 0:
        return
    v6_skip_newlines()
    loop:
        if g_v6_panic != 0:
            return
        if v6_is_word("and") == 0:
            break
        advance_tok()
        if v6_and_starts_decl() != 0:
            v6_err("'and' may only continue declarations of the same category")
            return
        v6_parse_one_interface(pdiag)
        v6_skip_newlines()

fn v6_parse_impl_decl(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_IMPL, "'impl'")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_LBRACKET:
        v6_err("explicit generic parameter lists are not V6 syntax")
        return -1
    first := v6_parse_path_list()
    if g_v6_panic != 0:
        return -1
    trait: mut = -1
    for_type: mut = first
    if tok_k(cur_tok()) == T_FOR:
        advance_tok()
        trait = first
        for_type = v6_parse_path_list()
        if g_v6_panic != 0:
            return -1
    methods: mut = -1
    if tok_k(cur_tok()) == T_COLON_DECL:
        v6_items_save()
        v6_items_begin()
        advance_tok()
        m := v6_parse_fn_decl(pdiag, -1)
        if g_v6_panic == 0:
            v6_items_push(m)
        methods = v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_IMPL_DECL, trait, for_type, methods, 0, 0, 0, line, col)
    v6_items_save()
    v6_items_begin()
    v6_expect(T_COLON_BLOCK, "':' to open the impl body")
    if g_v6_panic != 0:
        v6_items_restore()
        return -1
    v6_skip_newlines()
    if tok_k(cur_tok()) == T_INDENT:
        advance_tok()
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            lbls := v6_parse_label_groups()
            if g_v6_panic != 0:
                break
            if tok_k(cur_tok()) != T_FN:
                v6_err("expected a method declaration 'fn' in impl")
                break
            mm := v6_parse_fn_decl(pdiag, lbls)
            if g_v6_panic != 0:
                break
            v6_items_push(mm)
        v6_expect(T_DEDENT, "end of impl body")
    methods2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_IMPL_DECL, trait, for_type, methods2, 0, 0, 0, line, col)

// ── bindings (§4) / destructuring (§3.6) ─────────────────────────────────
fn v6_tag_ends_value() -> int:
    k := v6_tok_k_at(g_token_pos + 1)
    if k == T_EQ || k == T_COMMA || k == T_NEWLINE || k == T_DEDENT || k == T_EOF:
        return 1
    return 0

fn v6_parse_decl_tag() -> int:
    if tok_k(cur_tok()) == T_MUT:
        advance_tok()
        return V6_TAG_MUT
    if tok_k(cur_tok()) == T_IDENT:
        if streq(tok_lx(cur_tok()), "apx") != 0:
            advance_tok()
            return V6_TAG_APX
        if streq(tok_lx(cur_tok()), "pub") != 0:
            advance_tok()
            return V6_TAG_PUB
    v6_err("unknown declaration tag '" + v6_here() + "'")
    return 0

fn v6_parse_binding_decl(pdiag: string, top: int)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    // names
    v6_items_save()
    v6_items_begin()
    loop:
        if g_v6_panic != 0:
            break
        nni := v6_expect_name_ni("binding name")
        if g_v6_panic != 0:
            break
        v6_items_push(alloc_node(V6_NAME, 0, 0, 0, nni, 0, 0, line, col))
        if tok_k(cur_tok()) != T_COMMA:
            break
        advance_tok()
    names := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    tagmask: mut = 0
    typ: mut = -1
    inferred: mut = 0
    if tok_k(cur_tok()) == T_COLON_EQ:
        advance_tok()
        inferred = 1
    else:
        v6_expect(T_COLON_DECL, "':' or ':=' in a binding declaration")
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) == T_MUT:
            advance_tok()
            tagmask = tagmask + V6_TAG_MUT
        else if v6_is_word("apx") != 0 && v6_tag_ends_value() != 0:
            advance_tok()
            tagmask = tagmask + V6_TAG_APX
        else:
            typ = v6_parse_type()
            if g_v6_panic != 0:
                return -1
        loop:
            if tok_k(cur_tok()) != T_COMMA:
                break
            advance_tok()
            tagmask = tagmask + v6_parse_decl_tag()
            if g_v6_panic != 0:
                return -1
    // values
    v6_items_save()
    v6_items_begin()
    if inferred != 0:
        if v6_at_line_end() != 0:
            v6_err("expected a value after ':='")
            v6_items_restore()
            return -1
        loop:
            if g_v6_panic != 0:
                break
            vv := v6_parse_expr(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(vv)
            if tok_k(cur_tok()) != T_COMMA:
                break
            advance_tok()
    else if tok_k(cur_tok()) == T_EQ:
        advance_tok()
        loop:
            if g_v6_panic != 0:
                break
            vv2 := v6_parse_expr(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(vv2)
            if tok_k(cur_tok()) != T_COMMA:
                break
            advance_tok()
    values := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_end_stmt()
    if g_v6_panic != 0:
        return -1
    // Apply the declaration tags to every bound name.
    i: mut = 0
    loop:
        if i >= v6_list_count(names):
            break
        nm := v6_list_at(names, i)
        if nm >= 0:
            ast_set_a(nm, tagmask)
        i = i + 1
    return alloc_node(V6_LET, names, values, typ, -1, 0, 0, line, col)

fn v6_parse_destructure_decl(pdiag: string, top: int)-> int:
    pat := v6_parse_pattern(pdiag, 0)
    if g_v6_panic != 0:
        return -1
    v6_expect(T_COLON_EQ, "':=' after the destructuring pattern")
    if g_v6_panic != 0:
        return -1
    v6_items_save()
    v6_items_begin()
    loop:
        if g_v6_panic != 0:
            break
        vv := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            break
        v6_items_push(vv)
        if tok_k(cur_tok()) != T_COMMA:
            break
        advance_tok()
    values := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_end_stmt()
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_LET, v6_empty_list(), values, -1, pat, 0, 0, ast_lo(pat), ast_hi(pat))

// ── statements / regions (§8.3: process bodies have no implicit tail value) ──
fn v6_is_stmt_kind(k: int) -> int:
    if k == V6_LET || k == EXPR_RETURN || k == EXPR_BREAK || k == EXPR_CONTINUE:
        return 1
    if k == V6_DIRECTIVE || k == V6_LOCAL_FN || k == V6_ANNOTATED || k == V6_CATCH_STMT:
        return 1
    return 0

fn v6_finish_block(items: string, cnt: int, allow_tail: int, specs: int, line: int, col: int) -> int:
    v6_items_save()
    v6_items_begin()
    tail: mut = -1
    i: mut = 0
    loop:
        if i >= cnt:
            break
        it := decodeField(items, i * 8, signedLittleEndianField(8))
        if v6_is_stmt_kind(ast_kind(it)) != 0:
            v6_items_push(it)
        else if allow_tail != 0 && i == cnt - 1:
            tail = it
        else:
            v6_items_push(alloc_node(EXPR_STMT, it, 0, 0, 0, 0, 0, ast_lo(it), ast_hi(it)))
        i = i + 1
    stmts := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    return alloc_node(EXPR_BLOCK, stmts, tail, specs, 0, 0, 0, line, col)

fn v6_parse_region(pdiag: string, allow_tail: int, want_specs: int)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_COLON_BLOCK, "':' to open a region")
    if g_v6_panic != 0:
        return -1
    v6_skip_newlines()
    if tok_k(cur_tok()) != T_INDENT:
        // Empty regions are legal (`fn f():` with no body lines, empty interface).
        return alloc_node(EXPR_BLOCK, v6_empty_list(), -1, -1, 0, 0, 0, line, col)
    advance_tok()
    specs: mut = -1
    if want_specs != 0:
        specs = v6_parse_spec_list()
        if g_v6_panic != 0:
            return -1
    raw_buf := g_v6_raw_items
    raw_cap := g_v6_raw_cap
    raw_cnt := g_v6_raw_count
    g_v6_raw_items = alloc(64)
    g_v6_raw_cap = 8
    g_v6_raw_count = 0
    loop:
        if g_v6_panic != 0:
            break
        v6_skip_newlines()
        if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
            break
        item: mut = v6_parse_stmt_item(pdiag)
        if g_v6_panic != 0:
            break
        v6_end_stmt()
        if g_v6_panic != 0:
            break
        loop:
            if tok_k(cur_tok()) != T_CATCH:
                break
            item = v6_attach_catch(pdiag, item)
            if g_v6_panic != 0:
                break
            v6_end_stmt()
        v6_raw_push(item)
    cnt := g_v6_raw_count
    buf := g_v6_raw_items
    g_v6_raw_items = raw_buf
    g_v6_raw_cap = raw_cap
    g_v6_raw_count = raw_cnt
    if g_v6_panic != 0:
        return -1
    v6_expect(T_DEDENT, "end of region")
    if g_v6_panic != 0:
        return -1
    return v6_finish_block(buf, cnt, allow_tail, specs, line, col)

// `#check(...)` / `#ensure(...)` / `#invariant(...)` / proof tactics (§13).
fn v6_parse_directive() -> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_HASH, "'#'")
    if g_v6_panic != 0:
        return -1
    if v6_is_name_kw(tok_k(cur_tok())) == 0:
        v6_err("expected a directive name after '#'")
        return -1
    name: mut = tok_lx(cur_tok())
    advance_tok()
    loop:
        if tok_k(cur_tok()) != T_DOT:
            break
        advance_tok()
        if v6_is_name_kw(tok_k(cur_tok())) == 0:
            v6_err("expected a directive name segment after '.'")
            return -1
        name = name + "." + tok_lx(cur_tok())
        advance_tok()
    args: mut = -1
    if tok_k(cur_tok()) == T_LPAREN:
        args = v6_consume_balanced_raw()
        if g_v6_panic != 0:
            return -1
    return alloc_node(V6_DIRECTIVE, args, 0, 0, str_intern(name), 0, 0, line, col)

fn v6_parse_spec_list() -> int:
    v6_items_save()
    v6_items_begin()
    loop:
        if g_v6_panic != 0:
            break
        v6_skip_newlines()
        if tok_k(cur_tok()) != T_HASH:
            break
        d := v6_parse_directive()
        if g_v6_panic != 0:
            break
        v6_items_push(d)
    res := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return res

fn v6_parse_return_stmt(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_RETURN, "'return'")
    if g_v6_panic != 0:
        return -1
    if v6_at_line_end() != 0:
        return alloc_node(EXPR_RETURN, -1, 0, 0, 0, 0, 0, line, col)
    if tok_k(cur_tok()) == T_IDENT && streq(tok_lx(cur_tok()), "Err") != 0:
        // §11.1: `return Err e` is the error-exit form.
        advance_tok()
        inner := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        v6_items_save()
        v6_items_begin()
        v6_items_push(inner)
        args := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        ctor := v6_make_ctor("Err", args, line, col)
        return alloc_node(EXPR_RETURN, ctor, 0, 0, 0, 0, 0, line, col)
    val := v6_parse_expr(pdiag)
    if g_v6_panic != 0:
        return -1
    return alloc_node(EXPR_RETURN, val, 0, 0, 0, 0, 0, line, col)

fn v6_make_ctor(name: string, args: int, line: int, col: int) -> int:
    v6_items_save()
    v6_items_begin()
    v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, str_intern(name), TY_STRING, 0, line, col))
    segs := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    return alloc_node(V6_CTOR, segs, args, 0, 0, 0, 0, line, col)

fn v6_parse_stmt_item(pdiag: string)-> int:
    if g_v6_panic != 0:
        return -1
    k := tok_k(cur_tok())
    if k == T_RETURN:
        return v6_parse_return_stmt(pdiag)
    if k == T_BREAK:
        t := advance_tok()
        return alloc_node(EXPR_BREAK, 0, 0, 0, 0, 0, 0, tok_ln(t), tok_cl(t))
    if k == T_NEXT:
        // §1.3.1 loop tail; AST reuses the loop-tail node (same role as v4
        // `continue`), so the two spellings accept the same shape in v6 mode.
        t2 := advance_tok()
        return alloc_node(EXPR_CONTINUE, 0, 0, 0, 0, 0, 0, tok_ln(t2), tok_cl(t2))
    if k == T_HASH:
        return v6_parse_directive()
    if k == T_AT && v6_tok_k_at(g_token_pos + 1) == T_LBRACKET:
        lbls := v6_parse_label_groups()
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) != T_FN:
            v6_err("function label groups only apply to functions")
            return -1
        d := v6_parse_fn_decl(pdiag, lbls)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_LOCAL_FN, d, 0, 0, 0, 0, 0, ast_lo(d), ast_hi(d))
    if k == T_AT:
        return v6_parse_at_stmt(pdiag)
    if k == T_FN && v6_is_name_kw(v6_tok_k_at(g_token_pos + 1)) != 0:
        d2 := v6_parse_fn_decl(pdiag, -1)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_LOCAL_FN, d2, 0, 0, 0, 0, 0, ast_lo(d2), ast_hi(d2))
    if v6_is_name_kw(k) != 0 && v6_looks_like_binding_decl() != 0:
        return v6_parse_binding_decl(pdiag, 0)
    if k == T_LPAREN || k == T_LT || k == T_LBRACE:
        if v6_destructure_ahead() != 0:
            return v6_parse_destructure_decl(pdiag, 0)
    return v6_parse_expr(pdiag)

fn v6_parse_at_stmt(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    // `@comptime:` Region (§17.1).
    if v6_tok_k_at(g_token_pos + 1) == T_IDENT && streq(tok_lx(g_token_pos + 1), "comptime") != 0:
        n2 := v6_tok_k_at(g_token_pos + 2)
        if n2 == T_COLON_BLOCK || n2 == T_COLON_DECL:
            advance_tok()
            advance_tok()
            blk := v6_parse_process_body(pdiag)
            if g_v6_panic != 0:
                return -1
            return alloc_node(V6_COMPTIME_BLOCK, blk, 0, 0, 0, 0, 0, line, col)
    // Statement-leading annotations (§16.7): `@executionDomain(...)`.
    v6_items_save()
    v6_items_begin()
    loop:
        if g_v6_panic != 0:
            break
        if tok_k(cur_tok()) != T_AT:
            break
        if v6_tok_k_at(g_token_pos + 1) == T_LBRACKET:
            break
        save := g_token_pos
        advance_tok()
        force: mut = 0
        if tok_k(cur_tok()) == T_BANG:
            force = 1
            advance_tok()
        if tok_k(cur_tok()) != T_IDENT:
            g_token_pos = save
            break
        nm := tok_lx(cur_tok())
        okname: mut = 0
        if streq(nm, "executionDomain") != 0:
            okname = 1
        if streq(nm, "preferredDomain") != 0:
            okname = 1
        if okname == 0:
            g_token_pos = save
            break
        advance_tok()
        args: mut = -1
        if tok_k(cur_tok()) == T_LPAREN:
            args = v6_consume_balanced_raw()
            if g_v6_panic != 0:
                break
        if v6_at_line_end() == 0:
            g_token_pos = save
            break
        v6_end_stmt()
        v6_items_push(alloc_node(V6_ANNOT, args, force, 0, str_intern(nm), 0, 0, line, col))
    if g_v6_panic != 0:
        v6_items_restore()
        return -1
    if g_v6_items_count > 0:
        annots := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        v6_skip_newlines()
        inner := v6_parse_stmt_item(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_ANNOTATED, annots, inner, 0, 0, 0, 0, line, col)
    v6_items_restore()
    return v6_parse_expr(pdiag)

fn v6_attach_catch(pdiag: string, item: int)-> int:
    if g_v6_panic != 0:
        return -1
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_CATCH, "'catch'")
    if g_v6_panic != 0:
        return -1
    arms := v6_parse_branch_arms(pdiag)
    if g_v6_panic != 0:
        return -1
    k := ast_kind(item)
    if k == EXPR_STMT:
        inner := ast_a(item)
        ce := alloc_node(V6_CATCH_EXPR, inner, arms, 0, 0, 0, 0, line, col)
        return alloc_node(EXPR_STMT, ce, 0, 0, 0, 0, 0, line, col)
    if k == V6_LET:
        vals := ast_b(item)
        if v6_list_count(vals) != 1:
            v6_err("'catch' may only follow a single-value binding")
            return -1
        v0 := v6_list_at(vals, 0)
        ce2 := alloc_node(V6_CATCH_EXPR, v0, arms, 0, 0, 0, 0, line, col)
        v6_items_save()
        v6_items_begin()
        v6_items_push(ce2)
        vals2 := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        ast_set_b(item, vals2)
        return item
    if v6_is_stmt_kind(k) == 0:
        return alloc_node(V6_CATCH_EXPR, item, arms, 0, 0, 0, 0, line, col)
    return alloc_node(V6_CATCH_STMT, item, arms, 0, 0, 0, 0, line, col)

// `:` + single-line statement, or `:` + Layout region (§8.3).
fn v6_parse_process_body(pdiag: string)-> int:
    if tok_k(cur_tok()) == T_COLON_BLOCK:
        return v6_parse_region(pdiag, 0, 0)
    if tok_k(cur_tok()) == T_COLON_DECL:
        t0 := cur_tok()
        line := tok_ln(t0)
        col := tok_cl(t0)
        advance_tok()
        if v6_at_line_end() != 0:
            v6_err("expected a single-statement body after ':'")
            return -1
        item: mut = v6_parse_stmt_item(pdiag)
        if g_v6_panic != 0:
            return -1
        v6_items_save()
        v6_items_begin()
        if v6_is_stmt_kind(ast_kind(item)) != 0:
            v6_items_push(item)
        else:
            v6_items_push(alloc_node(EXPR_STMT, item, 0, 0, 0, 0, 0, ast_lo(item), ast_hi(item)))
        stmts := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        return alloc_node(EXPR_BLOCK, stmts, -1, -1, 0, 0, 0, line, col)
    v6_err("expected ':' to open a process body, got '" + v6_here() + "'")
    return -1

// ── expressions (§9.1 precedence; Postfix/Unary/Primary follow) ──────────
fn v6_tok_op(k: int) -> int:
    if k == T_PLUS:
        return OP_ADD
    if k == T_MINUS:
        return OP_SUB
    if k == T_STAR:
        return OP_MUL
    if k == T_SLASH:
        return OP_DIV
    if k == T_PERCENT:
        return OP_MOD
    if k == T_EQEQ:
        return OP_EQ
    if k == T_BANGEQ:
        return OP_NE
    if k == T_LT:
        return OP_LT
    if k == T_GT:
        return OP_GT
    if k == T_LTEQ:
        return OP_LE
    if k == T_GTEQ:
        return OP_GE
    if k == T_ANDAND:
        return OP_AND
    if k == T_PIPEPIPE:
        return OP_OR
    if k == T_IMPLIES:
        return OP_IMPLIES
    if k == T_QUESTION_QUESTION:
        return OP_NULL_COALESCE
    return 0

fn v6_bin(left: int, right: int, op: int, line: int, col: int) -> int:
    return alloc_node(EXPR_BINARY, left, right, op, 0, 0, 0, line, col)

fn v6_parse_expr_gt0(pdiag: string)-> int:
    saved := g_v6_gt_depth
    g_v6_gt_depth = 0
    r := v6_parse_expr(pdiag)
    g_v6_gt_depth = saved
    return r

fn v6_parse_expr(pdiag: string) -> int:
    if g_v6_panic != 0:
        return -1
    left := v6_parse_assignment(pdiag)
    if g_v6_panic != 0:
        return -1
    v6_maybe_continue_expr(0)
    if g_v6_panic != 0:
        return -1
    k := tok_k(cur_tok())
    if k == T_DOTDOT || k == T_DOTDOT_EQ:
        inc: mut = 0
        if k == T_DOTDOT_EQ:
            inc = 1
        t := advance_tok()
        right := v6_parse_assignment(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_RANGE, left, right, 0, inc, 0, 0, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_assignment(pdiag: string)-> int:
    left: mut = v6_parse_implies(pdiag)
    if g_v6_panic != 0:
        return -1
    v6_maybe_continue_expr(0)
    if g_v6_panic != 0:
        return -1
    k := tok_k(cur_tok())
    if k == T_EQ:
        t := advance_tok()
        right := v6_parse_assignment(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_ASSIGN, left, right, 0, 0, 0, 0, tok_ln(t), tok_cl(t))
    if k == T_PLUS_EQ || k == T_MINUS_EQ || k == T_STAR_EQ || k == T_SLASH_EQ:
        t2 := advance_tok()
        right2 := v6_parse_assignment(pdiag)
        if g_v6_panic != 0:
            return -1
        op: mut = OP_ADD
        if k == T_MINUS_EQ:
            op = OP_SUB
        if k == T_STAR_EQ:
            op = OP_MUL
        if k == T_SLASH_EQ:
            op = OP_DIV
        // Compound assignment lowers to `target = target op value`, matching the
        // v4 shape so the two forms stay structurally comparable.
        bin := v6_bin(left, right2, op, tok_ln(t2), tok_cl(t2))
        return alloc_node(EXPR_ASSIGN, left, bin, 0, 0, 0, 0, tok_ln(t2), tok_cl(t2))
    return left

fn v6_parse_implies(pdiag: string)-> int:
    // §13.4: `==>` is right associative and binds below `||`.
    left: mut = v6_parse_pipeline(pdiag)
    if g_v6_panic != 0:
        return -1
    v6_maybe_continue_expr(0)
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_IMPLIES:
        t := advance_tok()
        right := v6_parse_implies(pdiag)
        if g_v6_panic != 0:
            return -1
        return v6_bin(left, right, OP_IMPLIES, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_pipeline(pdiag: string)-> int:
    // §9.6: `|>` is left associative; M0 lowers `a |> f` to `f(a)`.
    left: mut = v6_parse_compose(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) != T_PIPE_GT:
            break
        t := advance_tok()
        right := v6_parse_compose(pdiag)
        if g_v6_panic != 0:
            return -1
        v6_items_save()
        v6_items_begin()
        v6_items_push(left)
        args := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        left = alloc_node(EXPR_CALL, right, args, 0, 0, 0, 0, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_compose(pdiag: string)-> int:
    // §8.14: `>|` binds tighter than `|>` and is left associative.
    left: mut = v6_parse_null_coalesce(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) != T_COMPOSE:
            break
        t := advance_tok()
        right := v6_parse_null_coalesce(pdiag)
        if g_v6_panic != 0:
            return -1
        left = alloc_node(EXPR_COMPOSE, left, right, 0, 0, 0, 0, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_null_coalesce(pdiag: string)-> int:
    // §9.4: `??` null coalescing, left associative.
    left: mut = v6_parse_logical_or(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) != T_QUESTION_QUESTION:
            break
        t := advance_tok()
        right := v6_parse_logical_or(pdiag)
        if g_v6_panic != 0:
            return -1
        left = v6_bin(left, right, OP_NULL_COALESCE, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_logical_or(pdiag: string)-> int:
    left: mut = v6_parse_logical_and(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) != T_PIPEPIPE:
            break
        t := advance_tok()
        right := v6_parse_logical_and(pdiag)
        if g_v6_panic != 0:
            return -1
        left = v6_bin(left, right, OP_OR, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_logical_and(pdiag: string)-> int:
    left: mut = v6_parse_equality(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) != T_ANDAND:
            break
        t := advance_tok()
        right := v6_parse_equality(pdiag)
        if g_v6_panic != 0:
            return -1
        left = v6_bin(left, right, OP_AND, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_equality(pdiag: string)-> int:
    left: mut = v6_parse_comparison(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        k := tok_k(cur_tok())
        if k != T_EQEQ && k != T_BANGEQ:
            break
        t := advance_tok()
        right := v6_parse_comparison(pdiag)
        if g_v6_panic != 0:
            return -1
        op: mut = OP_EQ
        if k == T_BANGEQ:
            op = OP_NE
        left = v6_bin(left, right, op, tok_ln(t), tok_cl(t))
    return left

fn v6_parse_comparison(pdiag: string)-> int:
    left: mut = v6_parse_addition(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        k := tok_k(cur_tok())
        if k == T_LT || k == T_LTEQ || k == T_GTEQ:
            t := advance_tok()
            right := v6_parse_addition(pdiag)
            if g_v6_panic != 0:
                return -1
            left = v6_bin(left, right, v6_tok_op(k), tok_ln(t), tok_cl(t))
            next
        if k == T_GT && g_v6_gt_depth == 0:
            // S1: a bare top-level `>` closes a named relation member value;
            // parenthesize the comparison instead.
            t2 := advance_tok()
            right2 := v6_parse_addition(pdiag)
            if g_v6_panic != 0:
                return -1
            left = v6_bin(left, right2, OP_GT, tok_ln(t2), tok_cl(t2))
            next
        break
    return left

fn v6_parse_addition(pdiag: string)-> int:
    left: mut = v6_parse_multiplication(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        k := tok_k(cur_tok())
        if k != T_PLUS && k != T_MINUS:
            break
        t := advance_tok()
        right := v6_parse_multiplication(pdiag)
        if g_v6_panic != 0:
            return -1
        left = v6_bin(left, right, v6_tok_op(k), tok_ln(t), tok_cl(t))
    return left

fn v6_parse_multiplication(pdiag: string)-> int:
    left: mut = v6_parse_unary(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(0)
        if g_v6_panic != 0:
            return -1
        k := tok_k(cur_tok())
        if k != T_STAR && k != T_SLASH && k != T_PERCENT:
            break
        t := advance_tok()
        right := v6_parse_unary(pdiag)
        if g_v6_panic != 0:
            return -1
        left = v6_bin(left, right, v6_tok_op(k), tok_ln(t), tok_cl(t))
    return left

fn v6_parse_unary(pdiag: string) -> int:
    if g_v6_panic != 0:
        return -1
    t := cur_tok()
    k := tok_k(t)
    if k == T_MINUS || k == T_BANG || k == T_STAR:
        advance_tok()
        op: mut = UOP_NEG
        if k == T_BANG:
            op = UOP_NOT
        if k == T_STAR:
            op = UOP_DEREF
        inner := v6_parse_unary(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_UNARY, inner, 0, op, 0, 0, 0, tok_ln(t), tok_cl(t))
    if k == T_AMPERSAND:
        advance_tok()
        m: mut = 0
        if tok_k(cur_tok()) == T_MUT:
            m = 1
            advance_tok()
        inner2 := v6_parse_unary(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_UNARY, inner2, 0, UOP_REF, m, 0, 0, tok_ln(t), tok_cl(t))
    return v6_parse_postfix(pdiag)

fn v6_parse_postfix(pdiag: string) -> int:
    node: mut = v6_parse_primary(pdiag)
    loop:
        if g_v6_panic != 0:
            return -1
        v6_maybe_continue_expr(1)
        if g_v6_panic != 0:
            return -1
        k := tok_k(cur_tok())
        if k == T_LPAREN:
            t := cur_tok()
            args := v6_parse_call_args(pdiag)
            if g_v6_panic != 0:
                return -1
            node = alloc_node(EXPR_CALL, node, args, 0, 0, 0, 0, tok_ln(t), tok_cl(t))
            next
        if k == T_DOT:
            if v6_tok_k_at(g_token_pos + 1) == T_LBRACE:
                t2 := cur_tok()
                advance_tok()
                advance_tok()
                v6_items_save()
                v6_items_begin()
                if tok_k(cur_tok()) != T_RBRACE:
                    loop:
                        if g_v6_panic != 0:
                            break
                        fni := v6_expect_name_ni("projection field")
                        if g_v6_panic != 0:
                            break
                        v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, fni, TY_STRING, 0, tok_ln(t2), tok_cl(t2)))
                        if tok_k(cur_tok()) != T_COMMA:
                            break
                        advance_tok()
                        if tok_k(cur_tok()) == T_RBRACE:
                            break
                fields := v6_make_list(g_v6_items, g_v6_items_count)
                v6_items_restore()
                if g_v6_panic != 0:
                    return -1
                v6_expect(T_RBRACE, "'}' closing the projection")
                if g_v6_panic != 0:
                    return -1
                node = alloc_node(V6_PROJECTION, node, fields, 0, 0, 0, 0, tok_ln(t2), tok_cl(t2))
                next
            t3 := advance_tok()
            fni2 := v6_expect_name_ni("field name")
            if g_v6_panic != 0:
                return -1
            node = alloc_node(EXPR_FIELD, node, 0, 0, fni2, 0, 0, tok_ln(t3), tok_cl(t3))
            next
        if k == T_QUESTION_DOT:
            t4 := advance_tok()
            fni3 := v6_expect_name_ni("field name")
            if g_v6_panic != 0:
                return -1
            node = alloc_node(V6_SAFE_FIELD, node, 0, 0, fni3, 0, 0, tok_ln(t4), tok_cl(t4))
            next
        if k == T_QUESTION && v6_tok_k_at(g_token_pos + 1) == T_LBRACKET:
            t5 := advance_tok()
            advance_tok()
            idx := v6_parse_expr_gt0(pdiag)
            if g_v6_panic != 0:
                return -1
            v6_expect(T_RBRACKET, "']' closing the safe index")
            if g_v6_panic != 0:
                return -1
            node = alloc_node(V6_SAFE_INDEX, node, idx, 0, 0, 0, 0, tok_ln(t5), tok_cl(t5))
            next
        if k == T_LBRACKET:
            t6 := advance_tok()
            idx2 := v6_parse_expr_gt0(pdiag)
            if g_v6_panic != 0:
                return -1
            v6_expect(T_RBRACKET, "']' closing the index")
            if g_v6_panic != 0:
                return -1
            node = alloc_node(EXPR_INDEX, node, idx2, 0, 0, 0, 0, tok_ln(t6), tok_cl(t6))
            next
        if k == T_DOTDOTDOT && v6_tok_k_at(g_token_pos + 1) == T_LBRACE:
            t7 := advance_tok()
            entries := v6_parse_brace_entries(pdiag)
            if g_v6_panic != 0:
                return -1
            node = alloc_node(V6_RELATION_UPDATE, node, entries, 0, 0, 0, 0, tok_ln(t7), tok_cl(t7))
            next
        break
    return node

fn v6_parse_primary(pdiag: string) -> int:
    if g_v6_panic != 0:
        return -1
    t := cur_tok()
    k := tok_k(t)
    line := tok_ln(t)
    col := tok_cl(t)
    if k == T_INT:
        advance_tok()
        return alloc_node(EXPR_INT, 0, 0, 0, tok_iv(t), TY_INT, 0, line, col)
    if k == T_BIGINT:
        advance_tok()
        tl := decodeField(g_tokens, t * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8))
        return alloc_node(EXPR_BIGINT, tl, 0, 0, 0, TY_INT, 0, line, col)
    if k == T_DEX:
        advance_tok()
        return alloc_node(EXPR_DEX, 0, 0, 0, tok_iv(t), TY_DEX, 0, line, col)
    if k == T_STRING || k == T_INTERP:
        return v6_parse_string_run()
    if k == T_TRUE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 1, TY_BOOL, 0, line, col)
    if k == T_FALSE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, line, col)
    if k == T_CHAR:
        advance_tok()
        cp: mut = 0
        lx := tok_lx(t)
        if strlen(lx) > 0:
            cp = byteLoad(lx, 0)
        return alloc_node(EXPR_CHAR, 0, 0, 0, cp, TY_CHAR, 0, line, col)
    if k == T_NONE:
        advance_tok()
        return alloc_node(V6_NONE_LIT, 0, 0, 0, 0, 0, 0, line, col)
    if k == T_LPAREN:
        return v6_parse_paren_expr(pdiag)
    if k == T_LBRACKET:
        return v6_parse_list_lit(pdiag)
    if k == T_LBRACE:
        entries := v6_parse_brace_entries(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_DYN_RELATION, entries, 0, 0, 0, 0, 0, line, col)
    if k == T_LT:
        return v6_parse_relation_lit(pdiag)
    if k == T_FN:
        return v6_parse_fn_primary(pdiag)
    if k == T_AT:
        return v6_parse_builtin(pdiag)
    if k == T_DOT:
        advance_tok()
        nm := v6_expect_name_ni("relative enum constructor name")
        if g_v6_panic != 0:
            return -1
        args: mut = -1
        if tok_k(cur_tok()) == T_LPAREN:
            args = v6_parse_call_args(pdiag)
            if g_v6_panic != 0:
                return -1
        return alloc_node(V6_RELATIVE_CTOR, args, 0, 0, nm, 0, 0, line, col)
    if k == T_IF:
        return v6_parse_if(pdiag)
    if k == T_MATCH:
        return v6_parse_match(pdiag)
    if k == T_LOOP:
        advance_tok()
        blk := v6_parse_process_body(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_LOOP, blk, 0, 0, 0, 0, 0, line, col)
    if k == T_WHILE:
        advance_tok()
        cond := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        blk2 := v6_parse_process_body(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_WHILE, cond, blk2, 0, 0, 0, 0, line, col)
    if k == T_FOR:
        return v6_parse_for(pdiag)
    if k == T_GO:
        advance_tok()
        body := v6_parse_unary(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_GO, -1, body, 0, 0, 0, 0, line, col)
    if k == T_AWAIT:
        advance_tok()
        body2 := v6_parse_unary(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_AWAIT, body2, 0, 0, 0, 0, 0, line, col)
    if k == T_YIELD:
        advance_tok()
        body3 := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_YIELD, body3, 0, 0, 0, 0, 0, line, col)
    if k == T_UNSAFE:
        advance_tok()
        reg := v6_parse_region_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_UNSAFE, reg, 0, 0, 0, 0, 0, line, col)
    if v6_is_name_kw(k) != 0:
        return v6_parse_ident_expr(pdiag)
    v6_err("unexpected token in expression: '" + v6_here() + "'")
    return -1

fn v6_parse_ident_expr(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    name := tok_lx(t)
    advance_tok()
    v6_items_save()
    v6_items_begin()
    v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, str_intern(name), TY_STRING, 0, line, col))
    last_name: mut = name
    loop:
        if tok_k(cur_tok()) != T_PATHSEP:
            break
        advance_tok()
        seg_ni := v6_expect_name_ni("path segment")
        if g_v6_panic != 0:
            break
        last_name = istr_get(seg_ni)
        v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, seg_ni, TY_STRING, 0, line, col))
    segcount := g_v6_items_count
    segs := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_LPAREN:
        args := v6_parse_call_args(pdiag)
        if g_v6_panic != 0:
            return -1
        if segcount > 1 && v6_is_upper_first(last_name) != 0:
            return alloc_node(V6_CTOR, segs, args, 0, 0, 0, 0, line, col)
        if segcount == 1 && v6_is_upper_first(name) != 0:
            return alloc_node(V6_CTOR, segs, args, 0, 0, 0, 0, line, col)
        callee: mut = -1
        if segcount > 1:
            callee = alloc_node(V6_PATH, segs, 0, 0, 0, 0, 0, line, col)
        else:
            callee = alloc_node(EXPR_IDENT, 0, 0, 0, str_intern(name), 0, 0, line, col)
        return alloc_node(EXPR_CALL, callee, args, 0, 0, 0, 0, line, col)
    if segcount > 1 && v6_is_upper_first(last_name) != 0:
        return alloc_node(V6_CTOR, segs, -1, 0, 0, 0, 0, line, col)
    if segcount > 1:
        return alloc_node(V6_PATH, segs, 0, 0, 0, 0, 0, line, col)
    return alloc_node(EXPR_IDENT, 0, 0, 0, str_intern(name), 0, 0, line, col)

fn v6_parse_fn_primary(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    v6_expect(T_FN, "'fn'")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_DOT:
        advance_tok()
        nm := v6_expect_name_ni("function reference name")
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_FNREF, 0, 0, 0, nm, 0, 0, line, col)
    if tok_k(cur_tok()) != T_LPAREN:
        v6_err("'fn' in expression position must be a function reference 'fn.name' or a lambda")
        return -1
    advance_tok()
    params := v6_parse_params(pdiag)
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RPAREN, "')' closing the lambda parameter list")
    if g_v6_panic != 0:
        return -1
    ret: mut = -1
    if tok_k(cur_tok()) == T_ARROW:
        advance_tok()
        ret = v6_parse_type()
        if g_v6_panic != 0:
            return -1
    body: mut = -1
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        body = v6_parse_expr(pdiag)
    else if tok_k(cur_tok()) == T_COLON_BLOCK:
        body = v6_parse_region(pdiag, 0, 0)
    else:
        v6_err("expected ':' to open a lambda body")
        return -1
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_LAMBDA, params, body, ret, 0, 0, 0, line, col)

fn v6_parse_builtin(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    v6_expect(T_AT, "'@'")
    if g_v6_panic != 0:
        return -1
    nm := v6_expect_name_ni("builtin name")
    if g_v6_panic != 0:
        return -1
    args: mut = -1
    if tok_k(cur_tok()) == T_LPAREN:
        args = v6_parse_call_args(pdiag)
        if g_v6_panic != 0:
            return -1
    return alloc_node(EXPR_AT, nm, args, 0, 0, 0, 0, line, col)

fn v6_parse_call_args(pdiag: string)-> int:
    v6_items_save()
    v6_items_begin()
    v6_expect(T_LPAREN, "'('")
    if g_v6_panic != 0:
        v6_items_restore()
        return -1
    if tok_k(cur_tok()) != T_RPAREN:
        loop:
            if g_v6_panic != 0:
                break
            labelled: mut = 0
            if v6_is_name_kw(tok_k(cur_tok())) != 0:
                if v6_tok_k_at(g_token_pos + 1) == T_COLON_DECL:
                    kk := tok_k(cur_tok())
                    if kk != T_TRUE && kk != T_FALSE && kk != T_NONE:
                        labelled = 1
            if labelled != 0:
                label := tok_lx(cur_tok())
                t0 := cur_tok()
                advance_tok()
                advance_tok()
                val := v6_parse_expr_gt0(pdiag)
                if g_v6_panic != 0:
                    break
                v6_items_push(alloc_node(V6_NAMED_ARG, val, 0, 0, str_intern(label), 0, 0, tok_ln(t0), tok_cl(t0)))
            else:
                arg := v6_parse_expr_gt0(pdiag)
                if g_v6_panic != 0:
                    break
                v6_items_push(arg)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_RPAREN:
                    break
                next
            break
    res := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RPAREN, "')' closing the argument list")
    if g_v6_panic != 0:
        return -1
    return res

fn v6_parse_paren_expr(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    v6_expect(T_LPAREN, "'('")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_RPAREN:
        advance_tok()
        return alloc_node(V6_UNIT_LIT, 0, 0, 0, 0, 0, 0, line, col)
    first := v6_parse_expr_gt0(pdiag)
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_COMMA:
        v6_items_save()
        v6_items_begin()
        v6_items_push(first)
        loop:
            if tok_k(cur_tok()) != T_COMMA:
                break
            advance_tok()
            if tok_k(cur_tok()) == T_RPAREN:
                break
            el := v6_parse_expr_gt0(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(el)
        elems := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RPAREN, "')' closing the tuple")
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_TUPLE_LIT, elems, 0, 0, 0, 0, 0, line, col)
    v6_expect(T_RPAREN, "')' closing the group")
    if g_v6_panic != 0:
        return -1
    return first

fn v6_parse_sequence_element(pdiag: string)-> int:
    if tok_k(cur_tok()) == T_DOTDOTDOT:
        t := advance_tok()
        inner := v6_parse_expr_gt0(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_SPREAD, inner, 0, 0, 0, 0, 0, tok_ln(t), tok_cl(t))
    return v6_parse_expr_gt0(pdiag)

fn v6_parse_list_lit(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    v6_expect(T_LBRACKET, "'['")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            el := v6_parse_sequence_element(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(el)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        els := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_DEDENT, "end of list layout")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RBRACKET, "']' closing the list")
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_LIST_LIT, els, 0, 0, 0, 0, 0, line, col)
    if tok_k(cur_tok()) != T_RBRACKET:
        loop:
            if g_v6_panic != 0:
                break
            el2 := v6_parse_sequence_element(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(el2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_RBRACKET:
                    break
                next
            break
    els2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RBRACKET, "']' closing the list")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_LIST_LIT, els2, 0, 0, 0, 0, 0, line, col)

// ── dynamic relation `{...}` / relation update entries (§3.4 / §3.9) ─────
fn v6_parse_literal_key() -> int:
    t := cur_tok()
    k := tok_k(t)
    line := tok_ln(t)
    col := tok_cl(t)
    if k == T_STRING:
        advance_tok()
        // Mapping keys must be static literals; an interpolated key is rejected
        // because its parts carry the interpolation flag.
        iv := tok_iv(t)
        if iv % 4 >= 1:
            v6_err_at("mapping keys must be static literals", line, col)
            return -1
        return alloc_node(EXPR_STRING, 0, 0, 0, str_intern(tok_lx(t)), TY_STRING, 0, line, col)
    if k == T_INTERP:
        v6_err_at("mapping keys must be static literals", line, col)
        return -1
    if k == T_INT:
        advance_tok()
        return alloc_node(EXPR_INT, 0, 0, 0, tok_iv(t), TY_INT, 0, line, col)
    if k == T_DEX:
        advance_tok()
        return alloc_node(EXPR_DEX, 0, 0, 0, tok_iv(t), TY_DEX, 0, line, col)
    if k == T_TRUE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 1, TY_BOOL, 0, line, col)
    if k == T_FALSE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, line, col)
    v6_err("expected a literal key in a '{...}' relation, got '" + v6_here() + "'")
    return -1

fn v6_parse_entry_value(pdiag: string)-> int:
    return v6_parse_expr_gt0(pdiag)

fn v6_parse_brace_entry(pdiag: string)-> int:
    if g_v6_panic != 0:
        return -1
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    if tok_k(cur_tok()) == T_DOTDOTDOT:
        // §3.9: `...` spread marker before a constructed member.
        advance_tok()
        val := v6_parse_entry_value(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_DYN_SPREAD, val, 0, 0, 0, 0, 0, line, col)
    if tok_k(cur_tok()) == T_LBRACKET:
        advance_tok()
        key := v6_parse_expr_gt0(pdiag)
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RBRACKET, "']' closing the computed key")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_COLON_DECL, "':' after the computed key")
        if g_v6_panic != 0:
            return -1
        val2 := v6_parse_entry_value(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_DYN_COMPUTED, key, val2, 0, 0, 0, 0, line, col)
    if v6_is_name_kw(tok_k(cur_tok())) != 0 && v6_tok_k_at(g_token_pos + 1) == T_COLON_DECL:
        name_ni := str_intern(tok_lx(cur_tok()))
        advance_tok()
        advance_tok()
        val3 := v6_parse_entry_value(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_DYN_NAMED, val3, 0, 0, name_ni, 0, 0, line, col)
    key2 := v6_parse_literal_key()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_COLON_DECL, "':' after the mapping key")
    if g_v6_panic != 0:
        return -1
    val4 := v6_parse_entry_value(pdiag)
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_DYN_STATIC, key2, val4, 0, 0, 0, 0, line, col)

// Parse `{ ... }` entries. The caller must be positioned at '{'.
fn v6_parse_brace_entries(pdiag: string)-> int:
    t := cur_tok()
    v6_expect(T_LBRACE, "'{'")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            en := v6_parse_brace_entry(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(en)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        ents := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_DEDENT, "end of mapping layout")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RBRACE, "'}' closing the mapping")
        if g_v6_panic != 0:
            return -1
        return ents
    if tok_k(cur_tok()) != T_RBRACE:
        loop:
            if g_v6_panic != 0:
                break
            en2 := v6_parse_brace_entry(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(en2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_RBRACE:
                    break
                next
            break
    ents2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RBRACE, "'}' closing the mapping")
    if g_v6_panic != 0:
        return -1
    return ents2

// ── named relation values `<...>` (§3.2; S1 bare-`>` terminates) ─────────
fn v6_parse_relation_value(pdiag: string)-> int:
    g_v6_gt_depth = g_v6_gt_depth + 1
    r := v6_parse_expr(pdiag)
    g_v6_gt_depth = g_v6_gt_depth - 1
    return r

fn v6_parse_nested_layout_relation_body(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    v6_skip_newlines()
    if tok_k(cur_tok()) != T_INDENT:
        v6_err("expected an indented named relation body after ':'")
        return -1
    advance_tok()
    v6_items_save()
    v6_items_begin()
    loop:
        if g_v6_panic != 0:
            break
        v6_skip_newlines()
        if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
            break
        f := v6_parse_relation_member(pdiag)
        if g_v6_panic != 0:
            break
        v6_items_push(f)
        if tok_k(cur_tok()) == T_COMMA:
            advance_tok()
        v6_check_layout_member_end()
    fields := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_DEDENT, "end of the named relation body")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_RELATION_LIT, fields, 0, 0, 0, 0, 0, line, col)

fn v6_parse_relation_member(pdiag: string)-> int:
    if g_v6_panic != 0:
        return -1
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    if tok_k(cur_tok()) == T_DOTDOTDOT:
        // §3.9: spread marker before a constructed member.
        advance_tok()
        val := v6_parse_relation_value(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_REL_SPREAD, val, 0, 0, 0, 0, 0, line, col)
    name_ni := v6_expect_name_ni("relation member name")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_COLON_BLOCK:
        advance_tok()
        nested := v6_parse_nested_layout_relation_body(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_PAIR, nested, 0, 0, name_ni, 0, 0, line, col)
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        val2 := v6_parse_relation_value(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_PAIR, val2, 0, 0, name_ni, 0, 0, line, col)
    // Shorthand `<name>`: the member value is the same-named binding.
    shorthand := alloc_node(EXPR_IDENT, 0, 0, 0, name_ni, 0, 0, line, col)
    return alloc_node(V6_PAIR, shorthand, 0, 0, name_ni, 0, 0, line, col)

// Λ0 build path: named relation literal with **legacy** expression values.
// `v6_parse_relation_lit` compiles values through the V6 expression parser, whose
// call/argument node layout is not what the legacy checker consumes. The build
// path reads V6 source with the legacy parser, so relation literal values must be
// legacy expression nodes (`parse_expr`). Layout handling is the same as the V6
// syntax face. Nested layout bodies are rejected instead of guessed.
fn v6_parse_relation_member_legacy(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    name_ni := v6_expect_name_ni("relation member name")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_COLON_BLOCK:
        v6_err("nested named relation bodies are not implemented in the Λ0 build path")
        return -1
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        // A missing member value (`<a: >`) would otherwise build a pair whose
        // value node is the legacy `parse_expr` recovery sentinel and crash
        // later lowering. Reject it here, before any node is allocated.
        mk := tok_k(cur_tok())
        if mk == T_GT || mk == T_COMMA || mk == T_NEWLINE || mk == T_DEDENT || mk == T_EOF:
            v6_err("expected a relation member value")
            return -1
        g_want_value = 1
        g_v6_gt_depth = g_v6_gt_depth + 1
        e0 := parse_diag_count(pdiag)
        val := parse_expr(pdiag)
        g_v6_gt_depth = g_v6_gt_depth - 1
        g_want_value = 0
        // Only this member's value parse failure aborts the member; a stale
        // global error count from an earlier unit must not poison every later
        // relation literal (it would silently push -1 members and surface as P01).
        if parse_diag_count(pdiag) > e0:
            return -1
        if val < 0:
            v6_err("expected a relation member value")
            return -1
        pairn := alloc_node(V6_PAIR, val, 0, 0, name_ni, 0, 0, line, col)
        return pairn
    shorthand := alloc_node(EXPR_IDENT, 0, 0, 0, name_ni, 0, 0, line, col)
    return alloc_node(V6_PAIR, shorthand, 0, 0, name_ni, 0, 0, line, col)

fn v6_parse_relation_lit_legacy(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    v6_expect(T_LT, "'<'")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            mem := v6_parse_relation_member_legacy(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(mem)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        fields := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_DEDENT, "end of the named relation layout")
        v6_expect(T_GT, "'>' closing the named relation")
        rn := alloc_node(V6_RELATION_LIT, fields, 0, 0, 0, 0, 0, line, col)
        return rn
    if tok_k(cur_tok()) != T_GT:
        loop:
            if g_v6_panic != 0:
                break
            mem2 := v6_parse_relation_member_legacy(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(mem2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_GT:
                    break
                next
            break
    fields2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) != T_GT:
        // Recover to the end of the malformed member list so the enclosing
        // statement/block loop cannot retry the same token forever.
        v6_err("expected '>' closing the named relation")
        loop:
            k := tok_k(cur_tok())
            if k == T_GT || k == T_NEWLINE || k == T_EOF:
                break
            advance_tok()
        if tok_k(cur_tok()) == T_GT:
            advance_tok()
    else:
        advance_tok()
    rn2 := alloc_node(V6_RELATION_LIT, fields2, 0, 0, 0, 0, 0, line, col)
    return rn2

fn v6_parse_relation_lit(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    v6_expect(T_LT, "'<'")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            mem := v6_parse_relation_member(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(mem)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        fields := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_DEDENT, "end of the named relation layout")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_GT, "'>' closing the named relation")
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_RELATION_LIT, fields, 0, 0, 0, 0, 0, line, col)
    if tok_k(cur_tok()) != T_GT:
        loop:
            if g_v6_panic != 0:
                break
            mem2 := v6_parse_relation_member(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(mem2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_GT:
                    break
                next
            break
    fields2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_GT, "'>' closing the named relation")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_RELATION_LIT, fields2, 0, 0, 0, 0, 0, line, col)

// ── string family / interpolation (§1.4 / §9.9) ─────────────────────────
fn v6_trim(s: string) -> string:
    sl := strlen(s)
    i: mut = 0
    loop:
        if i >= sl:
            break
        c := byteLoad(s, i)
        if c != 32 && c != 9:
            break
        i = i + 1
    j: mut = sl
    loop:
        if j <= i:
            break
        c2 := byteLoad(s, j - 1)
        if c2 != 32 && c2 != 9:
            break
        j = j - 1
    if j <= i:
        return ""
    return substr(s, i, j - i)

fn v6_fmt_valid(fspec: string) -> int:
    // Mirrors bootstrap FORMAT_SPEC_RE: `[dxb]` / `.Nf` / `<N` / `^N` / `>N`.
    sl := strlen(fspec)
    if sl == 0:
        return 0
    c0 := byteLoad(fspec, 0)
    if sl == 1:
        if c0 == 100 || c0 == 120 || c0 == 98:
            return 1
        return 0
    if c0 == 46:
        // .<digits>f
        if sl < 3:
            return 0
        last := byteLoad(fspec, sl - 1)
        if last != 102:
            return 0
        i: mut = 1
        loop:
            if i >= sl - 1:
                break
            d := byteLoad(fspec, i)
            if d < 48 || d > 57:
                return 0
            i = i + 1
        return 1
    if c0 == 60 || c0 == 62 || c0 == 94:
        if sl < 2:
            return 0
        i2: mut = 1
        loop:
            if i2 >= sl:
                break
            d2 := byteLoad(fspec, i2)
            if d2 < 48 || d2 > 57:
                return 0
            i2 = i2 + 1
        return 1
    return 0

// Split an interpolation hole body into `expr` and optional `:format`. The split
// point is the first top-level ':' that is not part of '::'. Results are carried
// in g_v6_hole_src / g_v6_hole_fmt.
fn v6_split_hole(inner: string, line: int, col: int):
    sl := strlen(inner)
    depth: mut = 0
    i: mut = 0
    quote: mut = 0
    g_v6_hole_fmt = -1
    loop:
        if i >= sl:
            break
        ch := byteLoad(inner, i)
        if quote != 0:
            if ch == 92:
                i = i + 2
                next
            if ch == quote:
                quote = 0
            i = i + 1
            next
        if ch == 34 || ch == 39:
            quote = ch
        else if ch == 40 || ch == 91 || ch == 123:
            depth = depth + 1
        else if ch == 41 || ch == 93 || ch == 125:
            depth = depth - 1
        else if ch == 58:
            if i + 1 < sl && byteLoad(inner, i + 1) == 58:
                i = i + 2
                next
            if depth == 0:
                fspec := v6_trim(substr(inner, i + 1, sl - i - 1))
                if strlen(fspec) > 0 && v6_fmt_valid(fspec) == 0:
                    v6_err_at("invalid string interpolation format specifier '" + fspec + "'", line, col)
                    g_v6_hole_src = v6_trim(substr(inner, 0, i))
                    return
                g_v6_hole_src = v6_trim(substr(inner, 0, i))
                if strlen(g_v6_hole_src) == 0:
                    v6_err_at("empty string interpolation hole", line, col)
                    return
                if strlen(fspec) > 0:
                    g_v6_hole_fmt = str_intern(fspec)
                return
        i = i + 1
    g_v6_hole_src = v6_trim(inner)
    if strlen(g_v6_hole_src) == 0:
        v6_err_at("empty string interpolation hole", line, col)

fn v6_parse_string_run() -> int:
    t0 := cur_tok()
    has_hole: mut = 0
    v6_items_save()
    v6_items_begin()
    loop:
        k := tok_k(cur_tok())
        if k != T_STRING && k != T_INTERP:
            break
        tv := cur_tok()
        iv := tok_iv(tv)
        line := tok_ln(tv)
        col := tok_cl(tv)
        if k == T_INTERP:
            txt := tok_lx(tv)
            if iv % 4 < 1:
                v6_err_at("unclosed string interpolation: '\${' has no matching '}'", line, col)
                v6_items_restore()
                return -1
            if iv < 5:
                v6_err_at("unclosed string interpolation: '\${' has no matching '}'", line, col)
                v6_items_restore()
                return -1
            v6_split_hole(txt, line, col)
            if g_v6_panic != 0:
                v6_items_restore()
                return -1
            h := alloc_node(V6_HOLE, -1, 0, 0, g_v6_hole_fmt, 0, str_intern(g_v6_hole_src), line, col)
            v6_items_push(h)
            has_hole = 1
        else:
            v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, str_intern(tok_lx(tv)), TY_STRING, 0, line, col))
        advance_tok()
        if iv % 4 < 2:
            break
    parts := v6_make_list(g_v6_items, g_v6_items_count)
    pcount := g_v6_items_count
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    if has_hole == 0:
        if pcount == 1:
            return v6_list_at(parts, 0)
        return alloc_node(V6_INTERP_STRING, parts, 0, 0, 0, 0, 0, tok_ln(t0), tok_cl(t0))
    return alloc_node(V6_INTERP_STRING, parts, 0, 0, 0, 0, 0, tok_ln(t0), tok_cl(t0))

// Parse hole expressions after the main token stream is no longer needed: the
// tokenizer is a single global buffer, so holes are re-tokenized and re-parsed at
// the end, exactly as the v4 EXPR_INTERP_HOLE path does.
fn v6_interp_parse_holes(pdiag: string):
    i: mut = 0
    loop:
        if i >= g_ast_count:
            break
        if ast_kind(i) == V6_HOLE:
            if ast_a(i) < 0:
                txt := istr_get(ast_data(i))
                if strlen(txt) > 0:
                    outer_panic := g_v6_panic
                    g_v6_panic = 0
                    g_layout_bypass = 1
                    outer_file := g_source_file
                    tokenize_source(pdiag, txt, g_layout_bypass)
                    g_source_file = outer_file
                    g_layout_bypass = 0
                    g_token_pos = 0
                    expr := v6_parse_expr(pdiag)
                    if g_v6_panic == 0 && tok_k(cur_tok()) != T_EOF:
                        v6_err_at("trailing tokens in string interpolation hole", ast_lo(i), ast_hi(i))
                    if g_v6_panic == 0:
                        ast_set_a(i, expr)
                    else:
                        g_v6_panic = outer_panic
        i = i + 1

// ── control flow (§8.6 / §10) ────────────────────────────────────────────
// True when a `:=` at depth 0 follows the current position before the branch
// separator: that is a conditional binding (`if Pattern := expr:`), not a
// comparison inside the condition.
fn v6_binding_ahead() -> int:
    i: mut = g_token_pos
    depth: mut = 0
    loop:
        if i >= g_token_count:
            return 0
        k := tok_k(i)
        if k == T_EOF || k == T_NEWLINE:
            return 0
        if k == T_LPAREN || k == T_LBRACKET || k == T_LBRACE || k == T_LT:
            depth = depth + 1
        else if k == T_RPAREN || k == T_RBRACKET || k == T_RBRACE:
            depth = depth - 1
        else if k == T_GT:
            if depth > 0:
                depth = depth - 1
        else if depth == 0:
            if k == T_COLON_EQ:
                return 1
            if k == T_COLON_BLOCK || k == T_COLON_DECL || k == T_FATARROW:
                return 0
        i = i + 1
    return 0

fn v6_parse_if_condition(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    if v6_binding_ahead() != 0:
        pat := v6_parse_pattern(pdiag, 0)
        if g_v6_panic != 0:
            return -1
        v6_expect(T_COLON_EQ, "':=' in a conditional binding")
        if g_v6_panic != 0:
            return -1
        val := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_COND_BINDING, pat, val, 0, 0, 0, 0, line, col)
    return v6_parse_expr(pdiag)

fn v6_parse_if(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_IF, "'if'")
    if g_v6_panic != 0:
        return -1
    cond := v6_parse_if_condition(pdiag)
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_FATARROW:
        advance_tok()
        then := v6_parse_result_body(pdiag)
        if g_v6_panic != 0:
            return -1
        other := v6_parse_else(pdiag, 0)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_IF_EXPR, cond, then, other, 0, 0, 0, line, col)
    if tok_k(cur_tok()) == T_COLON_BLOCK || tok_k(cur_tok()) == T_COLON_DECL:
        then2 := v6_parse_process_body(pdiag)
        if g_v6_panic != 0:
            return -1
        other2 := v6_parse_else(pdiag, 1)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_IF, cond, then2, other2, 0, 0, 0, line, col)
    v6_err("expected '=>' (result form) or ':' (process form) after an if condition")
    return -1

fn v6_parse_result_body(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    if tok_k(cur_tok()) == T_RETURN:
        // §11.2: `return` is allowed in result positions (catch / match arms).
        advance_tok()
        if v6_at_line_end() != 0:
            return alloc_node(V6_RETURN_EXPR, -1, 0, 0, 0, 0, 0, line, col)
        if tok_k(cur_tok()) == T_IDENT && streq(tok_lx(cur_tok()), "Err") != 0:
            advance_tok()
            inner := v6_parse_expr(pdiag)
            if g_v6_panic != 0:
                return -1
            v6_items_save()
            v6_items_begin()
            v6_items_push(inner)
            args := v6_make_list(g_v6_items, g_v6_items_count)
            v6_items_restore()
            return alloc_node(V6_RETURN_EXPR, v6_make_ctor("Err", args, line, col), 0, 0, 0, 0, 0, line, col)
        val := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_RETURN_EXPR, val, 0, 0, 0, 0, 0, line, col)
    if tok_k(cur_tok()) == T_NEWLINE:
        advance_tok()
        if tok_k(cur_tok()) != T_INDENT:
            v6_err("expected a result expression after '=>'")
            return -1
        advance_tok()
        body := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            return -1
        v6_skip_newlines()
        v6_expect(T_DEDENT, "end of the result expression")
        if g_v6_panic != 0:
            return -1
        return body
    return v6_parse_expr(pdiag)

fn v6_parse_else(pdiag: string, form: int)-> int:
    save := g_token_pos
    save_cont := g_v6_cont_indents
    // Close any continuation indent opened by the then-branch expression, or the
    // `else` would be separated by a DEDENT.
    v6_close_cont_indents()
    noise: mut = 0
    v6_skip_newlines()
    if tok_k(cur_tok()) == T_INDENT && v6_peek_next_significant() == T_ELSE:
        advance_tok()
        noise = noise + 1
        v6_skip_newlines()
    if tok_k(cur_tok()) != T_ELSE:
        g_token_pos = save
        g_v6_cont_indents = save_cont
        return -1
    advance_tok()
    other: mut = -1
    if tok_k(cur_tok()) == T_IF:
        other = v6_parse_if(pdiag)
        if g_v6_panic != 0:
            return -1
        if form == 0 && ast_kind(other) != V6_IF_EXPR:
            v6_err("cannot mix result-form '=>' and process-form ':' branches")
            return -1
        if form == 1 && ast_kind(other) != EXPR_IF:
            v6_err("cannot mix result-form '=>' and process-form ':' branches")
            return -1
    else if form == 0:
        if tok_k(cur_tok()) != T_FATARROW:
            v6_err("result-form 'else' branch must use '=>'")
            return -1
        advance_tok()
        other = v6_parse_result_body(pdiag)
    else:
        if tok_k(cur_tok()) == T_FATARROW:
            v6_err("cannot mix result-form '=>' and process-form ':' branches")
            return -1
        other = v6_parse_process_body(pdiag)
    if g_v6_panic != 0:
        return -1
    n: mut = 0
    loop:
        if n >= noise:
            break
        v6_skip_newlines()
        v6_expect(T_DEDENT, "end of the else branch")
        n = n + 1
    if g_v6_panic != 0:
        return -1
    return other

fn v6_parse_for(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_FOR, "'for'")
    if g_v6_panic != 0:
        return -1
    pat := v6_parse_pattern(pdiag, 0)
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_IN:
        advance_tok()
    else if v6_is_word("in") != 0:
        advance_tok()
    else:
        v6_err("expected 'in' in a for header, got '" + v6_here() + "'")
        return -1
    src := v6_parse_expr(pdiag)
    if g_v6_panic != 0:
        return -1
    body := v6_parse_process_body(pdiag)
    if g_v6_panic != 0:
        return -1
    var_ni: mut = -1
    pat_ni: mut = -1
    if ast_kind(pat) == V6_IDENT_PATTERN:
        var_ni = ast_int_val(pat)
    else:
        pat_ni = pat
    return alloc_node(EXPR_FOR, var_ni, src, body, pat_ni, 0, 0, line, col)

// `unsafe: expr` / `unsafe:` + Layout (§4.4 / §15.4).
fn v6_parse_region_expr(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        val := v6_parse_expr_gt0(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(EXPR_BLOCK, v6_empty_list(), val, -1, 0, 0, 0, line, col)
    if tok_k(cur_tok()) == T_COLON_BLOCK:
        return v6_parse_region(pdiag, 1, 0)
    v6_err("expected ':' after 'unsafe'")
    return -1

fn v6_parse_match(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    v6_expect(T_MATCH, "'match'")
    if g_v6_panic != 0:
        return -1
    partial: mut = 0
    if tok_k(cur_tok()) == T_QUESTION:
        // §10.14: `match?` partial match.
        advance_tok()
        partial = 1
    scr := v6_parse_expr(pdiag)
    if g_v6_panic != 0:
        return -1
    arms := v6_parse_branch_arms(pdiag)
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_MATCH, scr, arms, g_v6_arm_form, partial, 0, 0, line, col)

fn v6_parse_branch_arms(pdiag: string)-> int:
    layout: mut = 0
    if tok_k(cur_tok()) == T_COLON_BLOCK:
        advance_tok()
        layout = 1
        v6_skip_newlines()
        if tok_k(cur_tok()) != T_INDENT:
            g_v6_arm_form = 0
            return v6_empty_list()
        advance_tok()
    else if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
    else:
        v6_err("expected ':' to open match/catch branches, got '" + v6_here() + "'")
        return -1
    v6_items_save()
    v6_items_begin()
    form: mut = -1
    loop:
        if g_v6_panic != 0:
            break
        if layout != 0:
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            if tok_k(cur_tok()) != T_PIPE:
                v6_err("match/catch arms must start with '|'")
                break
            advance_tok()
        else:
            if tok_k(cur_tok()) == T_PIPE:
                advance_tok()
            else if g_v6_items_count == 0:
                v6_err("expected a '|' arm")
                break
            else:
                break
        arm := v6_parse_one_arm(pdiag)
        if g_v6_panic != 0:
            break
        af := ast_int_val(arm)
        if form < 0:
            form = af
        else if form != af:
            v6_err("cannot mix result-form '=>' and process-form ':' branches in one match")
            break
        v6_items_push(arm)
        v6_close_cont_indents()
        if layout == 0:
            if tok_k(cur_tok()) != T_PIPE:
                break
    arms := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    if layout != 0:
        v6_expect(T_DEDENT, "end of match arms")
        if g_v6_panic != 0:
            return -1
    v6_end_stmt()
    if g_v6_panic != 0:
        return -1
    if form < 0:
        form = 0
    g_v6_arm_form = form
    return arms

fn v6_parse_one_arm(pdiag: string)-> int:
    t0 := cur_tok()
    line := tok_ln(t0)
    col := tok_cl(t0)
    pat := v6_parse_pattern(pdiag, 1)
    if g_v6_panic != 0:
        return -1
    if ast_kind(pat) == V6_GUARD_GROUP:
        return alloc_node(V6_ARM, pat, -1, 0, ast_int_val(pat), 0, 0, line, col)
    if tok_k(cur_tok()) == T_FATARROW:
        advance_tok()
        body := v6_parse_result_body(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_ARM, pat, body, 0, 0, 0, 0, line, col)
    if tok_k(cur_tok()) == T_COLON_BLOCK || tok_k(cur_tok()) == T_COLON_DECL:
        body2 := v6_parse_process_body(pdiag)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_ARM, pat, body2, 0, 1, 0, 0, line, col)
    v6_err("match arm requires '=>' (result form) or ':' (process form)")
    return -1

fn v6_parse_guard_group_arms(pdiag: string)-> int:
    v6_expect(T_MATCH, "'match'")
    if g_v6_panic != 0:
        return -1
    layout: mut = 0
    if tok_k(cur_tok()) == T_COLON_BLOCK:
        advance_tok()
        layout = 1
        v6_skip_newlines()
        if tok_k(cur_tok()) != T_INDENT:
            g_v6_arm_form = 0
            return v6_empty_list()
        advance_tok()
    else if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
    else:
        v6_err("a guard group requires 'match:' after the pattern")
        return -1
    v6_items_save()
    v6_items_begin()
    form: mut = -1
    loop:
        if g_v6_panic != 0:
            break
        if layout != 0:
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            if tok_k(cur_tok()) != T_PIPE:
                v6_err("guard group arms must start with '|'")
                break
            advance_tok()
        else:
            if tok_k(cur_tok()) == T_PIPE:
                advance_tok()
            else if g_v6_items_count == 0:
                v6_err("expected a '|' guard condition")
                break
            else:
                break
        gt := cur_tok()
        gl := tok_ln(gt)
        gc := tok_cl(gt)
        cond := v6_parse_expr(pdiag)
        if g_v6_panic != 0:
            break
        body: mut = -1
        af: mut = 0
        if tok_k(cur_tok()) == T_FATARROW:
            advance_tok()
            body = v6_parse_result_body(pdiag)
            af = 0
        else if tok_k(cur_tok()) == T_COLON_BLOCK || tok_k(cur_tok()) == T_COLON_DECL:
            body = v6_parse_process_body(pdiag)
            af = 1
        else:
            v6_err("a guard condition requires '=>' or ':'")
            break
        if g_v6_panic != 0:
            break
        if form < 0:
            form = af
        else if form != af:
            v6_err("cannot mix result-form '=>' and process-form ':' branches")
            break
        v6_items_push(alloc_node(V6_GUARD_ARM, cond, body, 0, af, 0, 0, gl, gc))
        v6_close_cont_indents()
        if layout == 0:
            if tok_k(cur_tok()) != T_PIPE:
                break
    arms := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    if layout != 0:
        v6_expect(T_DEDENT, "end of the guard group")
        if g_v6_panic != 0:
            return -1
    if form < 0:
        form = 0
    g_v6_arm_form = form
    return arms

// ── patterns (§10.8–§10.12) ──────────────────────────────────────────────
fn v6_type_constraint_follows() -> int:
    k := tok_k(cur_tok())
    if k == T_FATARROW || k == T_COLON_BLOCK || k == T_COLON_DECL:
        return 1
    if k == T_IF || k == T_MATCH || k == T_COMMA || k == T_NEWLINE:
        return 1
    if k == T_DEDENT || k == T_EOF || k == T_RPAREN || k == T_GT:
        return 1
    if k == T_RBRACKET || k == T_RBRACE || k == T_PIPE:
        return 1
    return 0

fn v6_parse_pattern(pdiag: string, allow_type: int)-> int:
    pat: mut = v6_parse_or_pattern(pdiag)
    if g_v6_panic != 0:
        return -1
    loop:
        if g_v6_panic != 0:
            return -1
        if allow_type != 0 && tok_k(cur_tok()) == T_COLON_DECL:
            // Speculative type parse: `p: T` is a type-constraint pattern only
            // when a constraint token follows the type. Otherwise the colon opens
            // a process-form arm body, so the caller's position is restored.
            save := g_token_pos
            save_ast := g_ast_count
            advance_tok()
            old_probe := g_v6_probe
            g_v6_probe = 1
            typ := v6_parse_type()
            g_v6_probe = old_probe
            if g_v6_panic != 0:
                g_v6_panic = 0
                g_token_pos = save
                g_ast_count = save_ast
                return pat
            if v6_type_constraint_follows() != 0:
                t0 := cur_tok()
                pat = alloc_node(V6_TYPE_PATTERN, pat, typ, 0, 0, 0, 0, tok_ln(t0), tok_cl(t0))
                next
            g_token_pos = save
            g_ast_count = save_ast
            return pat
        if v6_is_word("as") != 0:
            t1 := cur_tok()
            advance_tok()
            nm := v6_expect_name_ni("alias name")
            if g_v6_panic != 0:
                return -1
            pat = alloc_node(V6_ALIAS_PATTERN, pat, 0, 0, nm, 0, 0, tok_ln(t1), tok_cl(t1))
            next
        if tok_k(cur_tok()) == T_IF:
            t2 := advance_tok()
            cond := v6_parse_expr(pdiag)
            if g_v6_panic != 0:
                return -1
            pat = alloc_node(V6_GUARD_PATTERN, pat, cond, 0, 0, 0, 0, tok_ln(t2), tok_cl(t2))
            next
        if tok_k(cur_tok()) == T_MATCH:
            nk := v6_tok_k_at(g_token_pos + 1)
            if nk == T_COLON_BLOCK || nk == T_COLON_DECL:
                t3 := cur_tok()
                arms := v6_parse_guard_group_arms(pdiag)
                if g_v6_panic != 0:
                    return -1
                pat = alloc_node(V6_GUARD_GROUP, pat, arms, 0, g_v6_arm_form, 0, 0, tok_ln(t3), tok_cl(t3))
                next
        return pat

fn v6_parse_or_pattern(pdiag: string)-> int:
    first := v6_parse_pattern_atom(pdiag)
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) != T_PIPE:
        return first
    t0 := cur_tok()
    v6_items_save()
    v6_items_begin()
    v6_items_push(first)
    loop:
        if tok_k(cur_tok()) != T_PIPE:
            break
        advance_tok()
        nxt := v6_parse_pattern_atom(pdiag)
        if g_v6_panic != 0:
            break
        v6_items_push(nxt)
    pats := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_OR_PATTERN, pats, 0, 0, 0, 0, 0, tok_ln(t0), tok_cl(t0))

fn v6_parse_rest_pattern() -> int:
    t := cur_tok()
    v6_expect(T_DOTDOT, "'..'")
    if g_v6_panic != 0:
        return -1
    nm: mut = -1
    if v6_is_name_kw(tok_k(cur_tok())) != 0:
        nm = str_intern(tok_lx(cur_tok()))
        advance_tok()
    return alloc_node(V6_REST_PATTERN, 0, 0, 0, nm, 0, 0, tok_ln(t), tok_cl(t))

fn v6_parse_literal_pattern() -> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    negative: mut = 0
    if tok_k(cur_tok()) == T_MINUS:
        negative = 1
        advance_tok()
    k := tok_k(cur_tok())
    tt := cur_tok()
    if k == T_INT:
        advance_tok()
        v: mut = tok_iv(tt)
        if negative != 0:
            v = 0 - v
        return alloc_node(EXPR_INT, 0, 0, 0, v, TY_INT, 0, tok_ln(tt), tok_cl(tt))
    if k == T_DEX:
        advance_tok()
        v2: mut = tok_iv(tt)
        if negative != 0:
            v2 = 0 - v2
        return alloc_node(EXPR_DEX, 0, 0, 0, v2, TY_DEX, 0, tok_ln(tt), tok_cl(tt))
    if negative != 0:
        v6_err_at("expected a numeric literal after '-' in a pattern", line, col)
        return -1
    if k == T_STRING:
        advance_tok()
        if tok_iv(tt) % 4 >= 1:
            v6_err_at("pattern strings must not contain interpolation", line, col)
            return -1
        return alloc_node(EXPR_STRING, 0, 0, 0, str_intern(tok_lx(tt)), TY_STRING, 0, line, col)
    if k == T_TRUE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 1, TY_BOOL, 0, line, col)
    if k == T_FALSE:
        advance_tok()
        return alloc_node(EXPR_BOOL, 0, 0, 0, 0, TY_BOOL, 0, line, col)
    v6_err("expected a literal in a pattern, got '" + v6_here() + "'")
    return -1

fn v6_parse_tuple_pattern(pdiag: string)-> int:
    t := cur_tok()
    v6_expect(T_LPAREN, "'('")
    if g_v6_panic != 0:
        return -1
    v6_items_save()
    v6_items_begin()
    if tok_k(cur_tok()) != T_RPAREN:
        loop:
            if g_v6_panic != 0:
                break
            p := v6_parse_pattern(pdiag, 1)
            if g_v6_panic != 0:
                break
            v6_items_push(p)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_RPAREN:
                    break
                next
            break
    pats := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RPAREN, "')' closing the tuple pattern")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_TUPLE_PATTERN, pats, 0, 0, 0, 0, 0, tok_ln(t), tok_cl(t))

fn v6_parse_list_pattern(pdiag: string)-> int:
    t := cur_tok()
    v6_expect(T_LBRACKET, "'['")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    rest: mut = -1
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            if tok_k(cur_tok()) == T_DOTDOT:
                rest = ast_int_val(v6_parse_rest_pattern())
                break
            p := v6_parse_pattern(pdiag, 1)
            if g_v6_panic != 0:
                break
            v6_items_push(p)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        pats := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_skip_newlines()
        v6_expect(T_DEDENT, "end of the list pattern layout")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RBRACKET, "']' closing the list pattern")
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_LIST_PATTERN, pats, 0, 0, rest, 0, 0, tok_ln(t), tok_cl(t))
    if tok_k(cur_tok()) != T_RBRACKET:
        loop:
            if g_v6_panic != 0:
                break
            if tok_k(cur_tok()) == T_DOTDOT:
                rest = ast_int_val(v6_parse_rest_pattern())
                break
            p2 := v6_parse_pattern(pdiag, 1)
            if g_v6_panic != 0:
                break
            v6_items_push(p2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_RBRACKET:
                    break
                next
            break
    pats2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RBRACKET, "']' closing the list pattern")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_LIST_PATTERN, pats2, 0, 0, rest, 0, 0, tok_ln(t), tok_cl(t))

fn v6_parse_relation_pattern_member(pdiag: string)-> int:
    if g_v6_panic != 0:
        return -1
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    if tok_k(cur_tok()) == T_UNDERSCORE || (tok_k(cur_tok()) == T_IDENT && streq(tok_lx(cur_tok()), "_") != 0):
        // §3.6 `<name, _>`: a wildcard member keeps its ignored slot.
        advance_tok()
        w := alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, line, col)
        return alloc_node(V6_PAIR, w, 0, 0, str_intern("_"), 0, 0, line, col)
    name_ni := v6_expect_name_ni("named relation member name")
    if g_v6_panic != 0:
        return -1
    if tok_k(cur_tok()) == T_COLON_DECL:
        advance_tok()
        p := v6_parse_pattern(pdiag, 1)
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_PAIR, p, 0, 0, name_ni, 0, 0, line, col)
    shorthand := alloc_node(V6_IDENT_PATTERN, 0, 0, 0, name_ni, 0, 0, line, col)
    return alloc_node(V6_PAIR, shorthand, 0, 0, name_ni, 0, 0, line, col)

fn v6_parse_relation_pattern(pdiag: string)-> int:
    t := cur_tok()
    v6_expect(T_LT, "'<'")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    rest: mut = -1
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            if tok_k(cur_tok()) == T_DOTDOT:
                rest = ast_int_val(v6_parse_rest_pattern())
                break
            f := v6_parse_relation_pattern_member(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(f)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        fields := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_skip_newlines()
        v6_expect(T_DEDENT, "end of the relation pattern layout")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_GT, "'>' closing the relation pattern")
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_RELATION_PATTERN, fields, 0, 0, rest, 0, 0, tok_ln(t), tok_cl(t))
    if tok_k(cur_tok()) != T_GT:
        loop:
            if g_v6_panic != 0:
                break
            if tok_k(cur_tok()) == T_DOTDOT:
                rest = ast_int_val(v6_parse_rest_pattern())
                break
            f2 := v6_parse_relation_pattern_member(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(f2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_GT:
                    break
                next
            break
    fields2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_GT, "'>' closing the relation pattern")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_RELATION_PATTERN, fields2, 0, 0, rest, 0, 0, tok_ln(t), tok_cl(t))

fn v6_parse_mapping_pattern_member(pdiag: string)-> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    key := v6_parse_literal_key()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_COLON_DECL, "':' after the mapping key")
    if g_v6_panic != 0:
        return -1
    p := v6_parse_pattern(pdiag, 1)
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_PAIR, p, key, 0, -1, 0, 0, line, col)

fn v6_parse_mapping_pattern(pdiag: string)-> int:
    t := cur_tok()
    v6_expect(T_LBRACE, "'{'")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    rest: mut = -1
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            if tok_k(cur_tok()) == T_DOTDOT:
                rest = ast_int_val(v6_parse_rest_pattern())
                break
            en := v6_parse_mapping_pattern_member(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(en)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        ents := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_skip_newlines()
        v6_expect(T_DEDENT, "end of the mapping pattern layout")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RBRACE, "'}' closing the mapping pattern")
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_MAPPING_PATTERN, ents, 0, 0, rest, 0, 0, tok_ln(t), tok_cl(t))
    if tok_k(cur_tok()) != T_RBRACE:
        loop:
            if g_v6_panic != 0:
                break
            if tok_k(cur_tok()) == T_DOTDOT:
                rest = ast_int_val(v6_parse_rest_pattern())
                break
            en2 := v6_parse_mapping_pattern_member(pdiag)
            if g_v6_panic != 0:
                break
            v6_items_push(en2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_RBRACE:
                    break
                next
            break
    ents2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_RBRACE, "'}' closing the mapping pattern")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_MAPPING_PATTERN, ents2, 0, 0, rest, 0, 0, tok_ln(t), tok_cl(t))

fn v6_parse_pattern_atom(pdiag: string)-> int:
    if g_v6_panic != 0:
        return -1
    t := cur_tok()
    k := tok_k(t)
    line := tok_ln(t)
    col := tok_cl(t)
    if k == T_UNDERSCORE:
        advance_tok()
        return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, line, col)
    if k == T_IDENT && streq(tok_lx(t), "_") != 0:
        // The shared lexer classifies `_` as an identifier (is_alpha includes
        // '_'), so the wildcard also arrives as an IDENT with lexeme "_".
        advance_tok()
        return alloc_node(EXPR_WILDCARD, 0, 0, 0, 0, 0, 0, line, col)
    if k == T_DOTDOT:
        return v6_parse_rest_pattern()
    if k == T_NONE:
        advance_tok()
        return alloc_node(V6_NONE_PATTERN, 0, 0, 0, 0, 0, 0, line, col)
    if k == T_INT || k == T_DEX || k == T_STRING || k == T_TRUE || k == T_FALSE || k == T_MINUS:
        lit := v6_parse_literal_pattern()
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) == T_DOTDOT || tok_k(cur_tok()) == T_DOTDOT_EQ:
            inc: mut = 0
            if tok_k(cur_tok()) == T_DOTDOT_EQ:
                inc = 1
            advance_tok()
            end_lit := v6_parse_literal_pattern()
            if g_v6_panic != 0:
                return -1
            return alloc_node(V6_RANGE_PATTERN, lit, end_lit, 0, inc, 0, 0, line, col)
        return lit
    if k == T_LPAREN:
        return v6_parse_tuple_pattern(pdiag)
    if k == T_LBRACKET:
        return v6_parse_list_pattern(pdiag)
    if k == T_LT:
        return v6_parse_relation_pattern(pdiag)
    if k == T_LBRACE:
        return v6_parse_mapping_pattern(pdiag)
    if v6_is_name_kw(k) != 0:
        name := tok_lx(t)
        name_ni := str_intern(name)
        advance_tok()
        v6_items_save()
        v6_items_begin()
        v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, name_ni, TY_STRING, 0, line, col))
        segcount: mut = 1
        last_name: mut = name
        loop:
            if tok_k(cur_tok()) != T_PATHSEP:
                break
            advance_tok()
            seg_ni := v6_expect_name_ni("path segment")
            if g_v6_panic != 0:
                break
            last_name = istr_get(seg_ni)
            segcount = segcount + 1
            v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, seg_ni, TY_STRING, 0, line, col))
        segs := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) == T_LPAREN:
            advance_tok()
            v6_items_save()
            v6_items_begin()
            if tok_k(cur_tok()) != T_RPAREN:
                loop:
                    if g_v6_panic != 0:
                        break
                    sp := v6_parse_pattern(pdiag, 1)
                    if g_v6_panic != 0:
                        break
                    v6_items_push(sp)
                    if tok_k(cur_tok()) == T_COMMA:
                        advance_tok()
                        if tok_k(cur_tok()) == T_RPAREN:
                            break
                        next
                    break
            subs := v6_make_list(g_v6_items, g_v6_items_count)
            v6_items_restore()
            if g_v6_panic != 0:
                return -1
            v6_expect(T_RPAREN, "')' closing the enum pattern")
            if g_v6_panic != 0:
                return -1
            return alloc_node(V6_ENUM_PATTERN, segs, subs, 0, 0, 0, 0, line, col)
        if segcount > 1 || v6_is_upper_first(name) != 0:
            return alloc_node(V6_ENUM_PATTERN, segs, -1, 0, 0, 0, 0, line, col)
        return alloc_node(V6_IDENT_PATTERN, 0, 0, 0, name_ni, 0, 0, line, col)
    v6_err("unexpected token in a pattern: '" + v6_here() + "'")
    return -1

// ── type expressions (§5.1–§5.11) ────────────────────────────────────────
fn v6_is_base_type_name(name: string) -> int:
    if streq(name, "int") != 0:
        return 1
    if streq(name, "dex") != 0:
        return 1
    if streq(name, "bool") != 0:
        return 1
    if streq(name, "string") != 0:
        return 1
    if streq(name, "unit") != 0:
        return 1
    if streq(name, "never") != 0:
        return 1
    if streq(name, "dyn") != 0:
        return 1
    if streq(name, "none") != 0:
        return 1
    if streq(name, "char") != 0:
        return 1
    return 0

fn v6_parse_named_relation_type_member() -> int:
    t := cur_tok()
    line := tok_ln(t)
    col := tok_cl(t)
    name_ni := v6_expect_name_ni("named relation member name")
    if g_v6_panic != 0:
        return -1
    v6_expect(T_COLON_DECL, "':' after the named relation member name")
    if g_v6_panic != 0:
        return -1
    ty := v6_parse_type()
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_PAIR, ty, 0, 0, name_ni, 0, 0, line, col)

fn v6_parse_named_relation_type() -> int:
    t := cur_tok()
    v6_expect(T_LT, "'<'")
    if g_v6_panic != 0:
        return -1
    layout := v6_open_layout()
    v6_items_save()
    v6_items_begin()
    if layout != 0:
        loop:
            if g_v6_panic != 0:
                break
            v6_skip_newlines()
            if tok_k(cur_tok()) == T_DEDENT || tok_k(cur_tok()) == T_EOF:
                break
            f := v6_parse_named_relation_type_member()
            if g_v6_panic != 0:
                break
            v6_items_push(f)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
            v6_check_layout_member_end()
        fields := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_DEDENT, "end of the named relation type layout")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_GT, "'>' closing the named relation type")
        if g_v6_panic != 0:
            return -1
        return alloc_node(V6_NAMED_RELATION_TYPE, fields, 0, 0, 0, 0, 0, tok_ln(t), tok_cl(t))
    if tok_k(cur_tok()) != T_GT:
        loop:
            if g_v6_panic != 0:
                break
            f2 := v6_parse_named_relation_type_member()
            if g_v6_panic != 0:
                break
            v6_items_push(f2)
            if tok_k(cur_tok()) == T_COMMA:
                advance_tok()
                if tok_k(cur_tok()) == T_GT:
                    break
                next
            break
    fields2 := v6_make_list(g_v6_items, g_v6_items_count)
    v6_items_restore()
    if g_v6_panic != 0:
        return -1
    v6_expect(T_GT, "'>' closing the named relation type")
    if g_v6_panic != 0:
        return -1
    return alloc_node(V6_NAMED_RELATION_TYPE, fields2, 0, 0, 0, 0, 0, tok_ln(t), tok_cl(t))

fn v6_parse_type() -> int:
    if g_v6_panic != 0:
        return -1
    t := cur_tok()
    k := tok_k(t)
    line := tok_ln(t)
    col := tok_cl(t)
    typ: mut = -1
    if k == T_LT:
        typ = v6_parse_named_relation_type()
    else if k == T_LBRACKET:
        advance_tok()
        inner := v6_parse_type()
        if g_v6_panic != 0:
            return -1
        if tok_k(cur_tok()) == T_SEMI:
            advance_tok()
            size: mut = 0
            sname: mut = -1
            if tok_k(cur_tok()) == T_INT:
                size = tok_iv(cur_tok())
                advance_tok()
            else if v6_is_name_kw(tok_k(cur_tok())) != 0:
                sname = str_intern(tok_lx(cur_tok()))
                advance_tok()
                // `[T; CONST * N]`: M0 keeps the constant name; it does not
                // evaluate the size expression.
                if tok_k(cur_tok()) == T_STAR:
                    advance_tok()
                    if tok_k(cur_tok()) == T_INT:
                        advance_tok()
            else:
                v6_err("expected an integer literal or constant name for the array size")
                return -1
            v6_expect(T_RBRACKET, "']' closing the array type")
            if g_v6_panic != 0:
                return -1
            typ = alloc_node(V6_ARRAY_TYPE, inner, sname, 0, size, 0, 0, line, col)
        else:
            v6_expect(T_RBRACKET, "']' closing the slice type")
            if g_v6_panic != 0:
                return -1
            typ = alloc_node(V6_SLICE_TYPE, inner, 0, 0, 0, 0, 0, line, col)
    else if k == T_LPAREN:
        advance_tok()
        if tok_k(cur_tok()) == T_RPAREN:
            advance_tok()
            typ = v6_base_type("unit", line, col)
        else:
            v6_items_save()
            v6_items_begin()
            loop:
                if g_v6_panic != 0:
                    break
                ty := v6_parse_type()
                if g_v6_panic != 0:
                    break
                v6_items_push(ty)
                if tok_k(cur_tok()) == T_COMMA:
                    advance_tok()
                    if tok_k(cur_tok()) == T_RPAREN:
                        break
                    next
                break
            tys := v6_make_list(g_v6_items, g_v6_items_count)
            cnt := g_v6_items_count
            v6_items_restore()
            if g_v6_panic != 0:
                return -1
            v6_expect(T_RPAREN, "')' closing the tuple type")
            if g_v6_panic != 0:
                return -1
            if cnt == 1:
                typ = v6_list_at(tys, 0)
            else:
                typ = alloc_node(V6_TUPLE_TYPE, tys, 0, 0, 0, 0, 0, line, col)
    else if k == T_AMPERSAND:
        advance_tok()
        m: mut = 0
        if tok_k(cur_tok()) == T_MUT:
            m = 1
            advance_tok()
        inner2 := v6_parse_type()
        if g_v6_panic != 0:
            return -1
        typ = alloc_node(V6_REF_TYPE, inner2, 0, 0, m, 0, 0, line, col)
    else if k == T_STAR:
        advance_tok()
        m2: mut = 0
        if tok_k(cur_tok()) == T_MUT:
            m2 = 1
            advance_tok()
        inner3 := v6_parse_type()
        if g_v6_panic != 0:
            return -1
        typ = alloc_node(V6_PTR_TYPE, inner3, 0, 0, m2, 0, 0, line, col)
    else if k == T_FN:
        advance_tok()
        v6_expect(T_LPAREN, "'(' in the function type")
        if g_v6_panic != 0:
            return -1
        v6_items_save()
        v6_items_begin()
        if tok_k(cur_tok()) != T_RPAREN:
            loop:
                if g_v6_panic != 0:
                    break
                pt := v6_parse_type()
                if g_v6_panic != 0:
                    break
                v6_items_push(pt)
                if tok_k(cur_tok()) == T_COMMA:
                    advance_tok()
                    if tok_k(cur_tok()) == T_RPAREN:
                        break
                    next
                break
        pts := v6_make_list(g_v6_items, g_v6_items_count)
        v6_items_restore()
        if g_v6_panic != 0:
            return -1
        v6_expect(T_RPAREN, "')' in the function type")
        if g_v6_panic != 0:
            return -1
        v6_expect(T_ARROW, "'->' in the function type")
        if g_v6_panic != 0:
            return -1
        rt := v6_parse_type()
        if g_v6_panic != 0:
            return -1
        typ = alloc_node(V6_FN_TYPE, pts, rt, 0, 0, 0, 0, line, col)
    else if k == T_DOT:
        // `.` inference placeholder (§5.4).
        advance_tok()
        typ = alloc_node(V6_INFERRED_TYPE, 0, 0, 0, 0, 0, 0, line, col)
    else if k == T_NONE:
        advance_tok()
        typ = v6_base_type("none", line, col)
    else if k == T_UNIT:
        advance_tok()
        typ = v6_base_type("unit", line, col)
    else if k == T_NEVER:
        advance_tok()
        typ = v6_base_type("never", line, col)
    else if k == T_DYN:
        advance_tok()
        typ = v6_base_type("dyn", line, col)
    else if k == T_AUTO:
        v6_err("'auto' is not a V6 type marker (use '.' or omit the type)")
        return -1
    else if k == T_SELF || v6_is_name_kw(k) != 0:
        name := tok_lx(t)
        advance_tok()
        if v6_is_base_type_name(name) != 0:
            typ = v6_base_type(name, line, col)
        else:
            v6_items_save()
            v6_items_begin()
            v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, str_intern(name), TY_STRING, 0, line, col))
            loop:
                if tok_k(cur_tok()) != T_PATHSEP:
                    break
                advance_tok()
                seg_ni := v6_expect_name_ni("path segment")
                if g_v6_panic != 0:
                    break
                v6_items_push(alloc_node(EXPR_STRING, 0, 0, 0, seg_ni, TY_STRING, 0, line, col))
            segs := v6_make_list(g_v6_items, g_v6_items_count)
            v6_items_restore()
            if g_v6_panic != 0:
                return -1
            if tok_k(cur_tok()) == T_LBRACKET:
                advance_tok()
                v6_items_save()
                v6_items_begin()
                loop:
                    if g_v6_panic != 0:
                        break
                    ga := v6_parse_type()
                    if g_v6_panic != 0:
                        break
                    v6_items_push(ga)
                    if tok_k(cur_tok()) == T_COMMA:
                        advance_tok()
                        if tok_k(cur_tok()) == T_RBRACKET:
                            break
                        next
                    break
                gargs := v6_make_list(g_v6_items, g_v6_items_count)
                v6_items_restore()
                if g_v6_panic != 0:
                    return -1
                v6_expect(T_RBRACKET, "']' closing the generic arguments")
                if g_v6_panic != 0:
                    return -1
                typ = alloc_node(V6_GENERIC_TYPE, segs, gargs, 0, 0, 0, 0, line, col)
            else:
                typ = alloc_node(V6_PATH_TYPE, segs, 0, 0, 0, 0, 0, line, col)
    else:
        v6_err("expected a type expression, got '" + v6_here() + "'")
        return -1
    if g_v6_panic != 0:
        return -1
    loop:
        if tok_k(cur_tok()) != T_QUESTION:
            break
        tq := advance_tok()
        typ = alloc_node(V6_OPTIONAL_TYPE, typ, 0, 0, 0, 0, 0, tok_ln(tq), tok_cl(tq))
    return typ

// ── AST dump channel (`corec parse-v6 FILE`) ─────────────────────────────
// One line per node; indentation is the tree depth. This is the M0 structural
// evidence channel: it shows what the syntax became, without asserting any M1
// semantics.
fn v6_dump_pad(depth: int):
    i: mut = 0
    loop:
        if i >= depth:
            break
        print("  ")
        i = i + 1

fn v6_kind_name(k: int) -> string:
    if k == EXPR_NONE:
        return "wrapper"
    if k == V6_UNIT:
        return "unit"
    if k == V6_IMPORT:
        return "import"
    if k == V6_MOD_DECL:
        return "mod"
    if k == V6_LIST:
        return "list"
    if k == V6_RELATION_LIT:
        return "relation"
    if k == V6_PAIR:
        return "member"
    if k == V6_REL_SPREAD:
        return "relation-spread"
    if k == V6_DYN_RELATION:
        return "mapping"
    if k == V6_DYN_NAMED:
        return "mapping-entry-named"
    if k == V6_DYN_STATIC:
        return "mapping-entry-static"
    if k == V6_DYN_COMPUTED:
        return "mapping-entry-computed"
    if k == V6_DYN_SPREAD:
        return "mapping-spread"
    if k == V6_RELATION_UPDATE:
        return "relation-update"
    if k == V6_PROJECTION:
        return "projection"
    if k == V6_SAFE_FIELD:
        return "safe-field"
    if k == V6_SAFE_INDEX:
        return "safe-index"
    if k == V6_NAMED_ARG:
        return "named-arg"
    if k == V6_SPREAD:
        return "spread"
    if k == V6_RELATIVE_CTOR:
        return "relative-ctor"
    if k == V6_INTERP_STRING:
        return "interpolated-string"
    if k == V6_HOLE:
        return "hole"
    if k == V6_PATH:
        return "path"
    if k == V6_IF_EXPR:
        return "if-result"
    if k == V6_COND_BINDING:
        return "conditional-binding"
    if k == V6_CATCH_EXPR:
        return "catch-expr"
    if k == V6_RETURN_EXPR:
        return "return-expr"
    if k == V6_COMPTIME_BLOCK:
        return "comptime-block"
    if k == V6_COMPTIME_DECL:
        return "comptime-decl"
    if k == V6_MATCH:
        return "match"
    if k == V6_ARM:
        return "arm"
    if k == V6_GUARD_ARM:
        return "guard-arm"
    if k == V6_GUARD_GROUP:
        return "guard-group"
    if k == V6_LET:
        return "let"
    if k == V6_NAME:
        return "name"
    if k == V6_DIRECTIVE:
        return "directive"
    if k == V6_RAW:
        return "raw"
    if k == V6_LOCAL_FN:
        return "local-fn"
    if k == V6_ANNOTATED:
        return "annotated"
    if k == V6_ANNOT:
        return "annotation"
    if k == V6_CATCH_STMT:
        return "catch-stmt"
    if k == V6_PARAM:
        return "param"
    if k == V6_LABELS:
        return "labels"
    if k == V6_LABEL:
        return "label"
    if k == V6_FN_DECL:
        return "fn"
    if k == V6_TYPE_ALIAS:
        return "type-alias"
    if k == V6_ENUM_DECL:
        return "enum"
    if k == V6_VARIANT:
        return "variant"
    if k == V6_INTERFACE_DECL:
        return "interface"
    if k == V6_METHOD:
        return "method"
    if k == V6_IMPL_DECL:
        return "impl"
    if k == V6_PATH_TYPE:
        return "path-type"
    if k == V6_BASE_TYPE:
        return "base-type"
    if k == V6_SLICE_TYPE:
        return "slice-type"
    if k == V6_ARRAY_TYPE:
        return "array-type"
    if k == V6_TUPLE_TYPE:
        return "tuple-type"
    if k == V6_REF_TYPE:
        return "ref-type"
    if k == V6_PTR_TYPE:
        return "ptr-type"
    if k == V6_FN_TYPE:
        return "fn-type"
    if k == V6_OPTIONAL_TYPE:
        return "optional-type"
    if k == V6_INFERRED_TYPE:
        return "inferred-type"
    if k == V6_GENERIC_TYPE:
        return "generic-type"
    if k == V6_NAMED_RELATION_TYPE:
        return "relation-type"
    if k == V6_NONE_PATTERN:
        return "none-pattern"
    if k == V6_RANGE_PATTERN:
        return "range-pattern"
    if k == V6_LIST_PATTERN:
        return "list-pattern"
    if k == V6_RELATION_PATTERN:
        return "relation-pattern"
    if k == V6_MAPPING_PATTERN:
        return "mapping-pattern"
    if k == V6_TYPE_PATTERN:
        return "type-pattern"
    if k == V6_ALIAS_PATTERN:
        return "alias-pattern"
    if k == V6_OR_PATTERN:
        return "or-pattern"
    if k == V6_REST_PATTERN:
        return "rest-pattern"
    if k == V6_GUARD_PATTERN:
        return "guard-pattern"
    if k == V6_TUPLE_PATTERN:
        return "tuple-pattern"
    if k == V6_ENUM_PATTERN:
        return "enum-pattern"
    if k == V6_IDENT_PATTERN:
        return "ident-pattern"
    if k == V6_TUPLE_LIT:
        return "tuple"
    if k == V6_LIST_LIT:
        return "list-literal"
    if k == V6_NONE_LIT:
        return "none"
    if k == V6_UNIT_LIT:
        return "unit-value"
    if k == V6_LAMBDA:
        return "lambda"
    if k == V6_CTOR:
        return "ctor"
    if k == EXPR_INT:
        return "int"
    if k == EXPR_DEX:
        return "dex"
    if k == EXPR_STRING:
        return "string"
    if k == EXPR_CHAR:
        return "char"
    if k == EXPR_BOOL:
        return "bool"
    if k == EXPR_BIGINT:
        return "bigint"
    if k == EXPR_IDENT:
        return "ident"
    if k == EXPR_BINARY:
        return "binary"
    if k == EXPR_UNARY:
        return "unary"
    if k == EXPR_CALL:
        return "call"
    if k == EXPR_FIELD:
        return "field"
    if k == EXPR_INDEX:
        return "index"
    if k == EXPR_ASSIGN:
        return "assign"
    if k == EXPR_COMPOSE:
        return "compose"
    if k == EXPR_RANGE:
        return "range"
    if k == EXPR_BLOCK:
        return "block"
    if k == EXPR_IF:
        return "if"
    if k == EXPR_LOOP:
        return "loop"
    if k == EXPR_WHILE:
        return "while"
    if k == EXPR_FOR:
        return "for"
    if k == EXPR_GO:
        return "go"
    if k == EXPR_AWAIT:
        return "await"
    if k == EXPR_YIELD:
        return "yield"
    if k == EXPR_UNSAFE:
        return "unsafe"
    if k == EXPR_AT:
        return "builtin"
    if k == EXPR_FNREF:
        return "fn-ref"
    if k == EXPR_BREAK:
        return "break"
    if k == EXPR_CONTINUE:
        return "loop-tail"
    if k == EXPR_RETURN:
        return "return"
    if k == EXPR_STMT:
        return "expr-stmt"
    if k == EXPR_WILDCARD:
        return "wildcard"
    return "kind-" + intStr(k)

fn v6_dump_ni(label: string, ni: int):
    print(label)
    print("=")
    if ni < 0:
        print("_")
    else:
        print(istr_get(ni))

fn v6_dump_num(label: string, v: int):
    print(label)
    print("=")
    print(intStr(v))

fn v6_dump_list(label: string, n: int, depth: int):
    v6_dump_pad(depth)
    print(label)
    print("=")
    print(intStr(v6_list_count(n)))
    println("")
    v6_dump_children(n, depth + 1)

fn v6_dump_children(n: int, depth: int):
    if n < 0:
        return
    if ast_kind(n) != V6_LIST:
        return
    c := v6_list_count(n)
    i: mut = 0
    loop:
        if i >= c:
            break
        v6_dump_node(v6_list_at(n, i), depth)
        i = i + 1

fn v6_dump_node(n: int, depth: int):
    if n < 0:
        return
    k := ast_kind(n)
    v6_dump_pad(depth)
    print(v6_kind_name(k))
    if k == V6_UNIT:
        v6_dump_ni(" fileid", ast_b(n))
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_IMPORT:
        v6_dump_ni(" file", ast_int_val(n))
        v6_dump_ni(" alias", ast_a(n))
        v6_dump_ni(" project", ast_b(n))
        println("")
        return
    if k == V6_MOD_DECL:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_LIST:
        v6_dump_num(" n", ast_b(n))
        println("")
        v6_dump_children(n, depth + 1)
        return
    if k == V6_NAME:
        v6_dump_ni(" name", ast_int_val(n))
        v6_dump_num(" tags", ast_a(n))
        println("")
        return
    if k == V6_RAW:
        v6_dump_ni(" text", ast_int_val(n))
        println("")
        return
    if k == V6_LABEL:
        v6_dump_ni(" name", ast_int_val(n))
        v6_dump_num(" force", ast_a(n))
        v6_dump_num(" negative", ast_b(n))
        println("")
        v6_dump_children(ast_c(n), depth + 1)
        return
    if k == V6_LABELS:
        v6_dump_num(" flags", ast_int_val(n))
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_FN_DECL:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        v6_dump_list("params", ast_a(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_node(ast_b(n), depth + 1)
        v6_dump_node(ast_c(n), depth + 1)
        if ast_data(n) >= 0:
            v6_dump_node(ast_data(n), depth + 1)
        return
    if k == V6_PARAM:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_node(ast_b(n), depth + 1)
        if ast_c(n) >= 0:
            v6_dump_node(ast_c(n), depth + 1)
        return
    if k == V6_METHOD:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        v6_dump_list("params", ast_a(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_node(ast_b(n), depth + 1)
        v6_dump_node(ast_c(n), depth + 1)
        return
    if k == V6_VARIANT:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        if ast_a(n) >= 0:
            v6_dump_list("payload", ast_a(n), depth + 1)
        return
    if k == V6_TYPE_ALIAS:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_ENUM_DECL || k == V6_INTERFACE_DECL:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_IMPL_DECL:
        println("")
        if ast_a(n) >= 0:
            v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        v6_dump_children(ast_c(n), depth + 1)
        return
    if k == V6_LET:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        if ast_c(n) >= 0:
            v6_dump_node(ast_c(n), depth + 1)
        if ast_int_val(n) >= 0:
            v6_dump_pad(depth + 1)
            print("pattern:")
            println("")
            v6_dump_node(ast_int_val(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_DIRECTIVE:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        if ast_a(n) >= 0:
            v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_ANNOT:
        v6_dump_ni(" name", ast_int_val(n))
        v6_dump_num(" force", ast_b(n))
        println("")
        if ast_a(n) >= 0:
            v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_ANNOTATED:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_LOCAL_FN:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_CATCH_STMT:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_COMPTIME_DECL || k == V6_COMPTIME_BLOCK:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_MATCH:
        v6_dump_num(" partial", ast_int_val(n))
        v6_dump_num(" form", ast_c(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_ARM || k == V6_GUARD_ARM:
        v6_dump_num(" form", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_GUARD_GROUP:
        v6_dump_num(" form", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_RELATION_LIT || k == V6_DYN_RELATION:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_PAIR:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_DYN_NAMED:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_DYN_STATIC || k == V6_DYN_COMPUTED:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_RELATION_UPDATE:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_PROJECTION:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_SAFE_FIELD:
        v6_dump_ni(" field", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_NAMED_ARG:
        v6_dump_ni(" label", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_RELATIVE_CTOR:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        if ast_a(n) >= 0:
            v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_CTOR:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_INTERP_STRING:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_HOLE:
        v6_dump_ni(" format", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_PATH:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_IF_EXPR:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        if ast_c(n) >= 0:
            v6_dump_node(ast_c(n), depth + 1)
        return
    if k == V6_COND_BINDING:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_CATCH_EXPR:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_RETURN_EXPR:
        println("")
        if ast_a(n) >= 0:
            v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_SAFE_INDEX:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_SPREAD || k == V6_REL_SPREAD || k == V6_DYN_SPREAD:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_TUPLE_LIT || k == V6_LIST_LIT:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_LAMBDA:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        if ast_c(n) >= 0:
            v6_dump_node(ast_c(n), depth + 1)
        return
    if k == V6_BASE_TYPE:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        return
    if k == V6_PATH_TYPE:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_GENERIC_TYPE:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == V6_SLICE_TYPE || k == V6_OPTIONAL_TYPE:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_ARRAY_TYPE:
        v6_dump_num(" size", ast_int_val(n))
        v6_dump_ni(" const", ast_b(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_TUPLE_TYPE:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_REF_TYPE || k == V6_PTR_TYPE:
        v6_dump_num(" mut", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_FN_TYPE:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_NAMED_RELATION_TYPE:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_INFERRED_TYPE || k == V6_NONE_PATTERN || k == V6_NONE_LIT || k == V6_UNIT_LIT:
        println("")
        return
    if k == V6_IDENT_PATTERN:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        return
    if k == V6_REST_PATTERN:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        return
    if k == V6_ALIAS_PATTERN:
        v6_dump_ni(" as", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == V6_RANGE_PATTERN:
        v6_dump_num(" inclusive", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_LIST_PATTERN || k == V6_RELATION_PATTERN || k == V6_MAPPING_PATTERN:
        v6_dump_ni(" rest", ast_int_val(n))
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_TUPLE_PATTERN || k == V6_OR_PATTERN:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        return
    if k == V6_TYPE_PATTERN || k == V6_GUARD_PATTERN:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == V6_ENUM_PATTERN:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_children(ast_b(n), depth + 1)
        return
    if k == EXPR_IDENT || k == EXPR_FNREF:
        v6_dump_ni(" name", ast_int_val(n))
        println("")
        return
    if k == EXPR_INT || k == EXPR_BIGINT:
        v6_dump_num(" value", ast_int_val(n))
        println("")
        return
    if k == EXPR_DEX:
        v6_dump_num(" scaled", ast_int_val(n))
        println("")
        return
    if k == EXPR_STRING:
        v6_dump_ni(" text", ast_int_val(n))
        println("")
        return
    if k == EXPR_BOOL:
        v6_dump_num(" value", ast_int_val(n))
        println("")
        return
    if k == EXPR_CHAR:
        v6_dump_num(" codepoint", ast_int_val(n))
        println("")
        return
    if k == EXPR_BINARY:
        v6_dump_num(" op", ast_c(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_UNARY:
        v6_dump_num(" op", ast_c(n))
        v6_dump_num(" mut", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == EXPR_CALL:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_children(ast_b(n), depth + 1)
        return
    if k == EXPR_FIELD:
        v6_dump_ni(" field", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == EXPR_INDEX:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_ASSIGN:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_COMPOSE:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_RANGE:
        v6_dump_num(" inclusive", ast_int_val(n))
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_BLOCK:
        println("")
        v6_dump_children(ast_a(n), depth + 1)
        if ast_c(n) >= 0:
            v6_dump_children(ast_c(n), depth + 1)
        if ast_b(n) >= 0:
            v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_IF:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        if ast_c(n) >= 0:
            v6_dump_node(ast_c(n), depth + 1)
        return
    if k == EXPR_WHILE:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_LOOP:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == EXPR_FOR:
        v6_dump_ni(" var", ast_a(n))
        println("")
        if ast_int_val(n) >= 0:
            v6_dump_node(ast_int_val(n), depth + 1)
        v6_dump_node(ast_b(n), depth + 1)
        v6_dump_node(ast_c(n), depth + 1)
        return
    if k == EXPR_GO:
        println("")
        v6_dump_node(ast_b(n), depth + 1)
        return
    if k == EXPR_AWAIT || k == EXPR_YIELD || k == EXPR_UNSAFE:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    if k == EXPR_AT:
        v6_dump_ni(" name", ast_a(n))
        println("")
        if ast_b(n) >= 0:
            v6_dump_children(ast_b(n), depth + 1)
        return
    if k == EXPR_BREAK || k == EXPR_CONTINUE:
        println("")
        return
    if k == EXPR_RETURN:
        println("")
        if ast_a(n) >= 0:
            v6_dump_node(ast_a(n), depth + 1)
        return
    if k == EXPR_STMT:
        println("")
        v6_dump_node(ast_a(n), depth + 1)
        return
    println("")
    return

// Tokenize and parse the loaded source as a V6 compilation unit. With dump != 0
// the flat AST is printed; otherwise the command prints `ok`. Returns 0 when the
// syntax is accepted.
fn run_v6_frontend(source_name: string, dump: int)-> int:
    pdiag := parse_diag_new()
    g_v6_panic = 0
    g_source_name = source_name
    g_source_path = source_name
    source_file := g_main_sm
    if source_file < 0:
        println("error: no input source")
        return 1
    g_ast_count = 0
    g_diag_count = 0
    tokenize(pdiag, source_file, 0)
    if parse_diag_count(pdiag) > 0:
        print_parse_errors(pdiag)
        return 1
    def_fileid: mut = -1
    stem := v6_basename_stem(source_name)
    if strlen(stem) > 0 && v6_is_identifier(stem) != 0:
        def_fileid = str_intern(stem)
    unit_node := parse_v6_unit(pdiag, def_fileid)
    if g_diag_count > 0:
        print_diagnostics()
        return 1
    if g_v6_panic != 0:
        return 1
    v6_interp_parse_holes(pdiag)
    if g_diag_count > 0:
        print_diagnostics()
        return 1
    if dump != 0:
        v6_dump_node(unit_node, 0)
    else:
        println("ok")
    return 0
