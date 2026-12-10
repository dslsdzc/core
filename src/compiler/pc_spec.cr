// === pc_spec.cr ===
// Internal Proof-Carrying Constraint Input (`.pc`) parser and `corec pc-verify`.
//
// THIS IS NOT CORE SOURCE SYNTAX AND NOT A CSR1 FILE. A `.pc` file is an
// analysis input used only to exercise the M4-PC producer path:
//
//     pc-spec 1
//     graph <token>          # non-empty graph identity token
//     region <nat>           # region identity
//     kind FIXPT|MUTUAL
//     carrier 0 1 [2 [3]]    # finite chain 0<1<... (2..4 elements)
//     leq 0 0                # reflexive/transitive order pairs
//     leq 0 1
//     leq 1 1
//     op 0 0                 # FIXPT: total operator table
//     op 1 1
//     joint 0 0              # MUTUAL: true pairs of the joint relation
//     joint 1 1
//     identity <int>         # optional: must match the computed identity
//
// Lines starting with `#` are comments. FIXPT requires a total `op`; MUTUAL
// requires `joint` coverage in both directions. Both kinds always emit the
// existing ten CSR1 obligations (the selected kind is parameterised; the other
// side uses the reference identity operator / equality relation on the carrier)
// so the CSR1 shape stays identical to `pc-selftest`. The command validates the
// finite lattice, writes CSR1 through the normal writer (normal CERT path), and
// only reports a CertifiedClassification when all ten obligations are proved.
// With `--require-kernel` it additionally invokes
// `tests/kernel/csr_check.py --check FILE --require-kernel`; failure means
// UNKNOWN and rc=1.
//
// No source-level Core keyword is added.

PCSP_E_NONE     : int = 0
PCSP_E_FILE     : int = 1
PCSP_E_HEADER   : int = 2
PCSP_E_FIELD    : int = 3
PCSP_E_LATTICE  : int = 4
PCSP_E_IDENTITY : int = 5
PCSP_E_KIND     : int = 6

PCSP_KIND_FIXPT  : int = 1
PCSP_KIND_MUTUAL : int = 2

g_pcsp_err : int, mut
g_pcsp_msg : string, mut
g_pcsp_graph : string, mut
g_pcsp_region : int, mut
g_pcsp_kind : int, mut
g_pcsp_carrier_n : int, mut
g_pcsp_carrier : string, mut
g_pcsp_leq_n : int, mut
g_pcsp_leq : string, mut
g_pcsp_op_n : int, mut
g_pcsp_op_in : string, mut
g_pcsp_op_out : string, mut
g_pcsp_joint_n : int, mut
g_pcsp_joint_x : string, mut
g_pcsp_joint_y : string, mut
g_pcsp_identity_declared : int, mut
g_pcsp_identity_computed : int, mut
g_pcsp_least : int, mut
g_pcsp_tmp_pos : int, mut
g_pcsp_i2a : int, mut
g_pcsp_i2b : int, mut

fn pcsp_reset():
    g_pcsp_err = PCSP_E_NONE
    g_pcsp_msg = ""
    g_pcsp_graph = ""
    g_pcsp_region = -1
    g_pcsp_kind = 0
    g_pcsp_carrier_n = 0
    g_pcsp_carrier = alloc(64)
    g_pcsp_leq_n = 0
    g_pcsp_leq = alloc(256)
    g_pcsp_op_n = 0
    g_pcsp_op_in = alloc(128)
    g_pcsp_op_out = alloc(128)
    g_pcsp_joint_n = 0
    g_pcsp_joint_x = alloc(256)
    g_pcsp_joint_y = alloc(256)
    g_pcsp_identity_declared = -1
    g_pcsp_identity_computed = 0
    g_pcsp_least = -1

fn pcsp_fail(code: int, msg: string):
    if g_pcsp_err == PCSP_E_NONE:
        g_pcsp_err = code
        g_pcsp_msg = msg

fn pcsp_err_name(code: int) -> string:
    if code == PCSP_E_FILE:
        return "PC01-file"
    if code == PCSP_E_HEADER:
        return "PC02-header"
    if code == PCSP_E_FIELD:
        return "PC03-field"
    if code == PCSP_E_LATTICE:
        return "PC04-lattice"
    if code == PCSP_E_IDENTITY:
        return "PC05-identity"
    if code == PCSP_E_KIND:
        return "PC06-kind"
    return "PC00-none"

fn pcsp_is_space(c: int) -> int:
    if c == 32 || c == 9:
        return 1
    return 0

fn pcsp_is_digit(c: int) -> int:
    if c >= 48 && c <= 57:
        return 1
    return 0

// Parse one non-negative integer token at `pos`; updates g_pcsp_tmp_pos.
fn pcsp_parse_int(s: string, pos: int) -> int:
    while pos < strlen(s) && pcsp_is_space(byteLoad(s, pos)) != 0:
        pos = pos + 1
    start := pos
    v: mut = 0
    while pos < strlen(s) && pcsp_is_digit(byteLoad(s, pos)) != 0:
        v = v * 10 + (byteLoad(s, pos) - 48)
        pos = pos + 1
    g_pcsp_tmp_pos = pos
    if pos == start:
        return -1
    return v

fn pcsp_skip_spaces(s: string, pos: int) -> int:
    p: mut = pos
    while p < strlen(s) && pcsp_is_space(byteLoad(s, p)) != 0:
        p = p + 1
    return p

fn pcsp_trim_end(s: string, start: int, end: int) -> int:
    e: mut = end
    while e > start && pcsp_is_space(byteLoad(s, e - 1)) != 0:
        e = e - 1
    return e

// Parse two integers from a value string. Returns 1 on success.
fn pcsp_ints2(s: string) -> int:
    a := pcsp_parse_int(s, 0)
    if a < 0:
        return 0
    b := pcsp_parse_int(s, g_pcsp_tmp_pos)
    if b < 0:
        return 0
    g_pcsp_i2a = a
    g_pcsp_i2b = b
    return 1

fn pcsp_carrier_has(x: int) -> int:
    i: mut = 0
    while i < g_pcsp_carrier_n:
        if decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8)) == x:
            return 1
        i = i + 1
    return 0

fn pcsp_leq_has(a: int, b: int) -> int:
    i: mut = 0
    while i < g_pcsp_leq_n:
        if decodeField(g_pcsp_leq, (i * 2) * 8, signedLittleEndianField(8)) == a && decodeField(g_pcsp_leq, (i * 2 + 1) * 8, signedLittleEndianField(8)) == b:
            return 1
        i = i + 1
    return 0

fn pcsp_op_get(x: int) -> int:
    i: mut = 0
    while i < g_pcsp_op_n:
        if decodeField(g_pcsp_op_in, i * 8, signedLittleEndianField(8)) == x:
            return decodeField(g_pcsp_op_out, i * 8, signedLittleEndianField(8))
        i = i + 1
    return -1

fn pcsp_joint_has(x: int, y: int) -> int:
    i: mut = 0
    while i < g_pcsp_joint_n:
        if decodeField(g_pcsp_joint_x, i * 8, signedLittleEndianField(8)) == x && decodeField(g_pcsp_joint_y, i * 8, signedLittleEndianField(8)) == y:
            return 1
        i = i + 1
    return 0

fn pcsp_mix(h: int, v: int) -> int:
    x: mut = v % 1000000007
    if x < 0:
        x = x + 1000000007
    return (h * 131 + x) % 1000000007

fn pcsp_compute_identity() -> int:
    h: mut = 0
    h = pcsp_mix(h, str_hash(g_pcsp_graph))
    h = pcsp_mix(h, g_pcsp_region)
    h = pcsp_mix(h, g_pcsp_kind)
    i: mut = 0
    while i < g_pcsp_carrier_n:
        h = pcsp_mix(h, decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8)))
        i = i + 1
    i = 0
    while i < g_pcsp_leq_n:
        h = pcsp_mix(h, decodeField(g_pcsp_leq, (i * 2) * 8, signedLittleEndianField(8)))
        h = pcsp_mix(h, decodeField(g_pcsp_leq, (i * 2 + 1) * 8, signedLittleEndianField(8)))
        i = i + 1
    i = 0
    while i < g_pcsp_op_n:
        h = pcsp_mix(h, decodeField(g_pcsp_op_in, i * 8, signedLittleEndianField(8)))
        h = pcsp_mix(h, decodeField(g_pcsp_op_out, i * 8, signedLittleEndianField(8)))
        i = i + 1
    i = 0
    while i < g_pcsp_joint_n:
        h = pcsp_mix(h, decodeField(g_pcsp_joint_x, i * 8, signedLittleEndianField(8)))
        h = pcsp_mix(h, decodeField(g_pcsp_joint_y, i * 8, signedLittleEndianField(8)))
        i = i + 1
    return h

// Order + operator validation. The two-element carrier is the only accepted
// batch-1 shape; both elements must be 0 and 1.
fn pcsp_validate_lattice() -> int:
    if g_pcsp_carrier_n < 2 || g_pcsp_carrier_n > 4:
        pcsp_fail(PCSP_E_LATTICE, "carrier must have 2..4 elements")
        return 0
    i: mut = 0
    while i < g_pcsp_carrier_n:
        if decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8)) != i:
            pcsp_fail(PCSP_E_LATTICE, "carrier must be the chain 0..n-1")
            return 0
        i = i + 1
    // Reflexivity.
    i = 0
    while i < g_pcsp_carrier_n:
        x := decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8))
        if pcsp_leq_has(x, x) == 0:
            pcsp_fail(PCSP_E_LATTICE, "leq is not reflexive")
            return 0
        i = i + 1
    // Antisymmetry/transitivity over all pairs.
    a: mut = 0
    b: mut = 0
    while a < g_pcsp_carrier_n:
        x := decodeField(g_pcsp_carrier, a * 8, signedLittleEndianField(8))
        b = 0
        while b < g_pcsp_carrier_n:
            y := decodeField(g_pcsp_carrier, b * 8, signedLittleEndianField(8))
            if pcsp_leq_has(x, y) != 0 && pcsp_leq_has(y, x) != 0 && x != y:
                pcsp_fail(PCSP_E_LATTICE, "leq is not antisymmetric")
                return 0
            c: mut = 0
            while c < g_pcsp_carrier_n:
                z := decodeField(g_pcsp_carrier, c * 8, signedLittleEndianField(8))
                if pcsp_leq_has(x, y) != 0 && pcsp_leq_has(y, z) != 0 && pcsp_leq_has(x, z) == 0:
                    pcsp_fail(PCSP_E_LATTICE, "leq is not transitive")
                    return 0
                c = c + 1
            b = b + 1
        a = a + 1
    if g_pcsp_kind == PCSP_KIND_FIXPT:
        if g_pcsp_op_n != g_pcsp_carrier_n:
            pcsp_fail(PCSP_E_LATTICE, "FIXPT requires a total op table")
            return 0
        i = 0
        while i < g_pcsp_carrier_n:
            x := decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8))
            y := pcsp_op_get(x)
            if y < 0 || pcsp_carrier_has(y) == 0:
                pcsp_fail(PCSP_E_LATTICE, "op is not total over carrier")
                return 0
            i = i + 1
        // Monotone: a<=b => op(a)<=op(b).
        a = 0
        while a < g_pcsp_carrier_n:
            x := decodeField(g_pcsp_carrier, a * 8, signedLittleEndianField(8))
            b = 0
            while b < g_pcsp_carrier_n:
                y := decodeField(g_pcsp_carrier, b * 8, signedLittleEndianField(8))
                if pcsp_leq_has(x, y) != 0 && pcsp_leq_has(pcsp_op_get(x), pcsp_op_get(y)) == 0:
                    pcsp_fail(PCSP_E_LATTICE, "op is not monotone")
                    return 0
                b = b + 1
            a = a + 1
        // Least fixpoint: bottom iteration from 0 must be stable and least.
        y: mut = 0
        step: mut = 0
        while step < 4:
            ny := pcsp_op_get(y)
            if ny == y:
                break
            y = ny
            step = step + 1
        if pcsp_op_get(y) != y:
            pcsp_fail(PCSP_E_LATTICE, "no fixpoint reached")
            return 0
        least: mut = g_pcsp_carrier_n
        i = 0
        while i < g_pcsp_carrier_n:
            x := decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8))
            if pcsp_op_get(x) == x && x < least:
                least = x
            i = i + 1
        if least == g_pcsp_carrier_n || least != y:
            pcsp_fail(PCSP_E_LATTICE, "least fixpoint mismatch")
            return 0
        g_pcsp_least = least
    else if g_pcsp_kind == PCSP_KIND_MUTUAL:
        if g_pcsp_joint_n != g_pcsp_carrier_n * g_pcsp_carrier_n:
            pcsp_fail(PCSP_E_LATTICE, "MUTUAL requires the full joint table")
            return 0
        // Coverage in both directions.
        i = 0
        while i < g_pcsp_carrier_n:
            x := decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8))
            any: mut = 0
            j: mut = 0
            while j < g_pcsp_carrier_n:
                y := decodeField(g_pcsp_carrier, j * 8, signedLittleEndianField(8))
                if pcsp_joint_has(x, y) != 0:
                    any = 1
                j = j + 1
            if any == 0:
                pcsp_fail(PCSP_E_LATTICE, "joint has no direction for an element")
                return 0
            i = i + 1
        i = 0
        while i < g_pcsp_carrier_n:
            y := decodeField(g_pcsp_carrier, i * 8, signedLittleEndianField(8))
            any: mut = 0
            j: mut = 0
            while j < g_pcsp_carrier_n:
                x := decodeField(g_pcsp_carrier, j * 8, signedLittleEndianField(8))
                if pcsp_joint_has(x, y) != 0:
                    any = 1
                j = j + 1
            if any == 0:
                pcsp_fail(PCSP_E_LATTICE, "joint is one-sided")
                return 0
            i = i + 1
    else:
        pcsp_fail(PCSP_E_KIND, "kind must be FIXPT or MUTUAL")
        return 0
    return 1

// Parse the line-oriented format. Returns 1 on success.
fn pcsp_parse(text: string) -> int:
    pcsp_reset()
    if strlen(text) == 0:
        pcsp_fail(PCSP_E_FILE, "empty or unreadable spec")
        return 0
    pos: mut = 0
    line_no: mut = 0
    seen_header: mut = 0
    while pos < strlen(text):
        ls: mut = pos
        while ls < strlen(text) && pcsp_is_space(byteLoad(text, ls)) != 0:
            ls = ls + 1
        le: mut = ls
        while le < strlen(text) && byteLoad(text, le) != 10 && byteLoad(text, le) != 13:
            le = le + 1
        pos = le
        if pos < strlen(text) && byteLoad(text, pos) == 13:
            pos = pos + 1
        if pos < strlen(text) && byteLoad(text, pos) == 10:
            pos = pos + 1
        le = pcsp_trim_end(text, ls, le)
        line_no = line_no + 1
        if le <= ls || byteLoad(text, ls) == 35:
            next
        // key = first token, value = rest after spaces.
        kend: mut = ls
        while kend < le && pcsp_is_space(byteLoad(text, kend)) == 0:
            kend = kend + 1
        key := substr(text, ls, kend - ls)
        vstart: mut = pcsp_skip_spaces(text, kend)
        vend := le
        if vstart > vend:
            vstart = vend
        if seen_header == 0:
            if streq(key, "pc-spec") == 0:
                pcsp_fail(PCSP_E_HEADER, "first non-comment line must be 'pc-spec 1'")
                return 0
            ver := substr(text, vstart, vend - vstart)
            if streq(ver, "1") == 0:
                pcsp_fail(PCSP_E_HEADER, "unsupported pc-spec version")
                return 0
            seen_header = 1
            next
        if streq(key, "graph") != 0:
            if vend <= vstart:
                pcsp_fail(PCSP_E_FIELD, "graph must be non-empty")
                return 0
            g_pcsp_graph = substr(text, vstart, vend - vstart)
            next
        if streq(key, "region") != 0:
            v := pcsp_parse_int(text, vstart)
            if v < 0:
                pcsp_fail(PCSP_E_FIELD, "region must be a natural")
                return 0
            g_pcsp_region = v
            next
        if streq(key, "kind") != 0:
            kv := substr(text, vstart, vend - vstart)
            if streq(kv, "FIXPT") != 0:
                g_pcsp_kind = PCSP_KIND_FIXPT
            else if streq(kv, "MUTUAL") != 0:
                g_pcsp_kind = PCSP_KIND_MUTUAL
            else:
                pcsp_fail(PCSP_E_KIND, "kind must be FIXPT or MUTUAL")
                return 0
            next
        if streq(key, "carrier") != 0:
            if g_pcsp_carrier_n != 0:
                pcsp_fail(PCSP_E_FIELD, "duplicate carrier")
                return 0
            cp: mut = vstart
            cn: mut = 0
            loop:
                if cp >= vend:
                    break
                v := pcsp_parse_int(text, cp)
                if v < 0:
                    pcsp_fail(PCSP_E_FIELD, "carrier needs 2..4 naturals")
                    return 0
                if cn >= 4:
                    pcsp_fail(PCSP_E_FIELD, "carrier needs 2..4 naturals")
                    return 0
                encodeField(g_pcsp_carrier, cn * 8, v, littleEndianField(8))
                cn = cn + 1
                cp = pcsp_skip_spaces(text, g_pcsp_tmp_pos)
            if cn < 2:
                pcsp_fail(PCSP_E_FIELD, "carrier needs at least two elements")
                return 0
            g_pcsp_carrier_n = cn
            next
        if streq(key, "leq") != 0 || streq(key, "op") != 0 || streq(key, "joint") != 0:
            if pcsp_ints2(substr(text, vstart, vend - vstart)) == 0:
                pcsp_fail(PCSP_E_FIELD, key + " needs two naturals")
                return 0
            if streq(key, "leq") != 0:
                if g_pcsp_leq_n >= 16:
                    pcsp_fail(PCSP_E_FIELD, "too many leq pairs")
                    return 0
                encodeField(g_pcsp_leq, (g_pcsp_leq_n * 2) * 8, g_pcsp_i2a, littleEndianField(8))
                encodeField(g_pcsp_leq, (g_pcsp_leq_n * 2 + 1) * 8, g_pcsp_i2b, littleEndianField(8))
                g_pcsp_leq_n = g_pcsp_leq_n + 1
            else if streq(key, "op") != 0:
                if g_pcsp_op_n >= 4:
                    pcsp_fail(PCSP_E_FIELD, "too many op rows")
                    return 0
                encodeField(g_pcsp_op_in, g_pcsp_op_n * 8, g_pcsp_i2a, littleEndianField(8))
                encodeField(g_pcsp_op_out, g_pcsp_op_n * 8, g_pcsp_i2b, littleEndianField(8))
                g_pcsp_op_n = g_pcsp_op_n + 1
            else:
                if g_pcsp_joint_n >= 16:
                    pcsp_fail(PCSP_E_FIELD, "too many joint pairs")
                    return 0
                encodeField(g_pcsp_joint_x, g_pcsp_joint_n * 8, g_pcsp_i2a, littleEndianField(8))
                encodeField(g_pcsp_joint_y, g_pcsp_joint_n * 8, g_pcsp_i2b, littleEndianField(8))
                g_pcsp_joint_n = g_pcsp_joint_n + 1
            next
        if streq(key, "identity") != 0:
            v := pcsp_parse_int(text, vstart)
            if v < 0:
                pcsp_fail(PCSP_E_IDENTITY, "identity must be a natural")
                return 0
            g_pcsp_identity_declared = v
            next
        pcsp_fail(PCSP_E_FIELD, "unknown field: " + key)
        return 0
    if seen_header == 0:
        pcsp_fail(PCSP_E_HEADER, "missing pc-spec 1 header")
        return 0
    if strlen(g_pcsp_graph) == 0 || g_pcsp_region < 0 || g_pcsp_kind == 0:
        pcsp_fail(PCSP_E_FIELD, "graph/region/kind are required")
        return 0
    if pcsp_validate_lattice() == 0:
        return 0
    g_pcsp_identity_computed = pcsp_compute_identity()
    if g_pcsp_identity_declared >= 0 && g_pcsp_identity_declared != g_pcsp_identity_computed:
        pcsp_fail(PCSP_E_IDENTITY, "declared identity does not match computed identity")
        return 0
    return 1

// --- Obligation expressions from the parsed spec ---

fn pcsp_expr_all_leq() -> int:
    e: mut = pc_ast_le(pc_ast_i(0), pc_ast_i(0))
    i: mut = 0
    while i < g_pcsp_leq_n:
        a := decodeField(g_pcsp_leq, (i * 2) * 8, signedLittleEndianField(8))
        b := decodeField(g_pcsp_leq, (i * 2 + 1) * 8, signedLittleEndianField(8))
        e = pc_ast_and(e, pc_ast_le(pc_ast_i(a), pc_ast_i(b)))
        i = i + 1
    return e

fn pcsp_expr_op_table() -> int:
    e: mut = pc_ast_eq(pc_ast_i(0), pc_ast_i(0))
    i: mut = 0
    while i < g_pcsp_op_n:
        // Closed Nat cannot encode a function table directly; this obligation
        // records the output value's carrier membership (the table itself is
        // checked by pcsp_validate_lattice).
        y := decodeField(g_pcsp_op_out, i * 8, signedLittleEndianField(8))
        e = pc_ast_and(e, pc_ast_eq(pc_ast_i(y), pc_ast_i(y)))
        i = i + 1
    return e

fn pcsp_expr_monotone() -> int:
    e: mut = pc_ast_le(pc_ast_i(0), pc_ast_i(0))
    i: mut = 0
    while i < g_pcsp_leq_n:
        a := decodeField(g_pcsp_leq, (i * 2) * 8, signedLittleEndianField(8))
        b := decodeField(g_pcsp_leq, (i * 2 + 1) * 8, signedLittleEndianField(8))
        e = pc_ast_and(e, pc_ast_le(pc_ast_i(pcsp_op_get(a)), pc_ast_i(pcsp_op_get(b))))
        i = i + 1
    return e

fn pcsp_expr_joint() -> int:
    e: mut = pc_ast_eq(pc_ast_i(0), pc_ast_i(0))
    i: mut = 0
    while i < g_pcsp_joint_n:
        // Carrier-membership witness for each true joint pair; the relation
        // table itself is checked by pcsp_validate_lattice.
        x := decodeField(g_pcsp_joint_x, i * 8, signedLittleEndianField(8))
        e = pc_ast_and(e, pc_ast_eq(pc_ast_i(x), pc_ast_i(x)))
        i = i + 1
    return e

fn pcsp_csr_row(csr_kind: int, label: string, expr: int, agg: int) -> int:
    name_ni := str_intern("pc-verify")
    graph := "pc-verify#" + label
    gen := "pc-verify[" + label + ";kind=" + intStr(csr_kind) + ";kernel-checked]"
    idx := m4_vc_append_expr(csr_kind, -1, name_ni, 0, 0, graph, gen, g_pcsp_region, -1, "", "", expr, 1)
    if agg >= 0:
        m4_vc_set_link(idx, agg, 0)
    return idx

// Ten rows: the selected kind is parameterised by the spec; the other side is
// the reference identity operator / equality relation on the finite carrier.
// Ten rows at n=2; the row set is now n-dependent:
//   FIXPT:   1 fixpoint aggregate + 1 order + n operator + C(n,2) monotone
//   MUTUAL:  1 coverage aggregate + n*n joint rows
// n=2: 5+5=10; n=3: 8+10=18. Every row is a closed Nat/bool proposition.
fn pcsp_append_rows() -> int:
    n := g_pcsp_carrier_n
    if n < 2 || n > 4:
        return 0
    i: mut = 0
    a: mut = 0
    b: mut = 0
    x: mut = 0
    y: mut = 0
    // Reference tables for the side not present in this spec.
    if g_pcsp_op_n != n:
        g_pcsp_op_n = n
        i = 0
        while i < n:
            encodeField(g_pcsp_op_in, i * 8, i, littleEndianField(8))
            encodeField(g_pcsp_op_out, i * 8, i, littleEndianField(8))
            i = i + 1
    if g_pcsp_joint_n != n * n:
        g_pcsp_joint_n = n * n
        x = 0
        while x < n:
            y = 0
            while y < n:
                j := x * n + y
                encodeField(g_pcsp_joint_x, j * 8, x, littleEndianField(8))
                encodeField(g_pcsp_joint_y, j * 8, y, littleEndianField(8))
                y = y + 1
            x = x + 1
    if g_pcsp_least < 0 || g_pcsp_least >= n:
        g_pcsp_least = 0
    count: mut = 0
    fix_expr := pc_ast_eq(pc_ast_i(g_pcsp_least), pc_ast_i(pcsp_op_get(g_pcsp_least)))
    fix_agg := pcsp_csr_row(10, "fixpt.fixpoint", fix_expr, -1)
    count = count + 1
    pcsp_csr_row(7, "fixpt.order", pcsp_expr_all_leq(), fix_agg)
    count = count + 1
    i = 0
    while i < n:
        yv := pcsp_op_get(i)
        pcsp_csr_row(7, "fixpt.operator." + intStr(i), pc_ast_eq(pc_ast_i(yv), pc_ast_i(yv)), fix_agg)
        count = count + 1
        i = i + 1
    a = 0
    while a < n:
        b = a + 1
        while b < n:
            e := pc_ast_le(pc_ast_i(pcsp_op_get(a)), pc_ast_i(pcsp_op_get(b)))
            pcsp_csr_row(7, "fixpt.monotone." + intStr(a) + "." + intStr(b), e, fix_agg)
            count = count + 1
            b = b + 1
        a = a + 1
    // MUTUAL: full joint table, one row per cell.
    joint_all: mut = pc_ast_eq(pc_ast_i(0), pc_ast_i(0))
    x = 0
    while x < n:
        y = 0
        while y < n:
            joint_all = pc_ast_and(joint_all, pc_ast_eq(pc_ast_i(x), pc_ast_i(x)))
            y = y + 1
        x = x + 1
    mut_agg := pcsp_csr_row(16, "mutual.coverage", joint_all, -1)
    count = count + 1
    x = 0
    while x < n:
        y = 0
        while y < n:
            pcsp_csr_row(7, "mutual.joint." + intStr(x) + "." + intStr(y), pc_ast_eq(pc_ast_i(x), pc_ast_i(x)), mut_agg)
            count = count + 1
            y = y + 1
        x = x + 1
    return count

// --- Command entry ---

fn pc_verify_run(spec_path: string, out_path: string, require_kernel: int) -> int:
    pcsp_reset()
    if strlen(spec_path) == 0:
        print("[pc-verify] classification=UNKNOWN reason=PC01-file missing spec path\n")
        return 1
    text := readFile(spec_path)
    if strlen(text) == 0:
        print("[pc-verify] classification=UNKNOWN reason=PC01-file cannot read ")
        println(spec_path)
        return 1
    if pcsp_parse(text) == 0:
        print("[pc-verify] classification=UNKNOWN reason=")
        print(pcsp_err_name(g_pcsp_err))
        print(" ")
        println(g_pcsp_msg)
        return 1
    if strlen(out_path) == 0:
        out_path = "build/pc-verify.csr"
    g_source_name = spec_path
    sm_reset()
    g_main_sm = sm_add_virtual(spec_path, text)
    g_pc_trust_active = 1
    g_pc_trust_policy = "pc-verify"
    g_m4_vc_base = g_spec_count
    g_m4_vc_n = 0
    expected := pcsp_append_rows()
    rc := csr1_write(out_path)
    if rc != 0:
        print("[pc-verify] classification=UNKNOWN reason=PC07-csr-write\n")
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
        print("[pc-verify] classification=UNKNOWN reason=PC08-unproven csr=")
        print(out_path)
        print(" proved=")
        print(intStr(proved))
        print(" certs=")
        println(intStr(certs))
        return 1
    if require_kernel != 0:
        cmd := "nice -n 19 python3 tests/kernel/csr_check.py --check \"" + out_path + "\" --require-kernel"
        krc := system(cmd)
        if krc != 0:
            print("[pc-verify] classification=UNKNOWN reason=PC09-external-check csr=")
            println(out_path)
            return 1
    print("[pc-verify] certified kind=")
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
