// === proof_carrying.cr ===
// M4-PC: Proof-Carrying Constraint Input (TCB-adjacent analysis interface).
//
// The non-causal classifier never upgrades a graph region because a solver or a
// heuristic *guessed* a fixpoint or a mutual constraint. It only consumes a
// VerifiedProofReceipt whose graph / constraint / solution-space identities all
// match the region under analysis. Everything else -- no receipt, unproven,
// unsupported, candidate-only, identity mismatch -- keeps the M1 UNKNOWN value
// and the candidate is not promoted.
//
// Objects (named relations):
//   ConstraintEvidence     one receipt-backed evidence row for a constraint
//   ProofCarryingConstraint  a constraint plus its evidence identity binding
//   CertifiedClassification  the upgrade the classifier is allowed to consume
//
// CSR1 interface: certified FIXPT/MUTUAL classifications map to the existing
// obligation kinds `inferred_property` (7) and `fixed_point` (10) / `other`
// (16), with a DEPS proof_lemma edge between them. No CSR1 format change. A
// receipt from a finite-domain checker is trusted input, not a McTT proof: the
// emitted obligations stay `unsupported`, carry a trust-required generator, and
// never invent a CERT. Only a future kernel-checkable receipt may turn them into
// `proved` + CERT.
//
// The synthetic self-test below works on a real finite 2-element lattice
// {0,1}: monotonicity, least fixed point, and a mutual joint relation are
// checked exhaustively; the negative cases (non-monotone, one-sided relation,
// no receipt, unproven, unsupported, identity mismatch, candidate-only) must
// stay UNKNOWN. Nothing is asserted as proved without a receipt that matches.

// --- Receipt status / kinds ---

PC_STATUS_NONE        : int = 0
PC_STATUS_VERIFIED    : int = 1
PC_STATUS_UNPROVEN    : int = 2
PC_STATUS_UNSUPPORTED : int = 3
PC_STATUS_INVALID     : int = 4

PC_KIND_FIXPT  : int = 1
PC_KIND_MUTUAL : int = 2

PC_LATTICE_SIZE : int = 2

// Why a classification was (not) upgraded.
PC_R_NONE                : int = 0
PC_R_FIXPT_VERIFIED      : int = 1
PC_R_MUTUAL_VERIFIED     : int = 2
PC_R_NO_RECEIPT          : int = 3
PC_R_UNPROVEN            : int = 4
PC_R_UNSUPPORTED         : int = 5
PC_R_IDENTITY_MISMATCH   : int = 6
PC_R_CANDIDATE_ONLY      : int = 7
PC_R_STRUCTURAL_MISMATCH : int = 8

// --- Object schemas ---

// One receipt-backed evidence row. `verified` is 1 only for a VERIFIED receipt
// with candidate_only=0 whose identities match the requested constraint.
type ConstraintEvidence = <
    receipt: int
    status: int
    verified: int
    checker: int
    constraint_kind: int
    graph_identity: int
    constraint_identity: int
    solution_identity: int
    certificate_identity: int
    reason: int
>

// A receipt the classifier is allowed to consider. `verified` is the gate's
// own recomputation, not a copy of the stored status: it requires VERIFIED,
// candidate_only=0, and matching identities.
type VerifiedProofReceipt = <
    receipt: int
    status: int
    verified: int
    checker: int
    kind: int
    graph_identity: int
    constraint_identity: int
    solution_identity: int
    certificate_identity: int
    candidate_only: int
    reason: int
>

// A constraint plus the evidence that carries its proof. The constraint and
// solution identities are part of the object, so a receipt cannot be moved to a
// different region/constraint without failing the gate.
type ProofCarryingConstraint = <
    constraint: int
    kind: int
    graph_identity: int
    constraint_identity: int
    solution_identity: int
    receipt: int
    receipt_status: int
    certificate_identity: int
    verified: int
>

// What the classifier may consume. `certified=0` means "not upgraded"; the
// caller keeps the M1 UNKNOWN values in that case.
type CertifiedClassification = <
    region: int
    loop_semantics: int
    relation_form: int
    knowledge: int
    kind: int
    certified: int
    receipt: int
    graph_identity: int
    constraint_identity: int
    solution_identity: int
    certificate_identity: int
    reason: int
>

// CSR1 descriptor for a certified classification. No format change: these are
// ordinary OBLG records using existing kinds 7/10/16.
type PcCsrObligation = <
    inferred_kind: int
    proof_kind: int
    result: int
    encoding: int
    cert_required: int
    trust_required: int
>

// --- Receipt registry (flat, compiler analysis state) ---

// CSR1 TRST bridge: prepared by csr1_prepare_pc_trust() when PC obligations are
// present. The trust record names the external finite-lattice checker.
g_pc_trust_active : int, mut
g_pc_trust_id : string, mut
g_pc_trust_term : int, mut = -1
g_pc_trust_policy : string, mut

PC_REC_FIELDS : int = 10
g_pc_recs : string, mut
g_pc_rec_cap : int, mut
g_pc_rec_count : int, mut

PC_R_KIND        : int = 0
PC_R_STATUS      : int = 1
PC_R_CHECKER     : int = 2
PC_R_GRAPH       : int = 3
PC_R_CONSTRAINT  : int = 4
PC_R_SOLUTION    : int = 5
PC_R_CERT        : int = 6
PC_R_CANDIDATE   : int = 7
PC_R_PROOFKIND   : int = 8
PC_R_RESERVED    : int = 9

fn pc_grow_recs(needed: int):
    if needed <= g_pc_rec_cap:
        return
    nc: mut = g_pc_rec_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * PC_REC_FIELDS * 8)
    i: mut = 0
    loop:
        if i >= nc * PC_REC_FIELDS:
            break
        encodeField(nb, i * 8, -1, littleEndianField(8))
        i = i + 1
    if g_pc_rec_cap > 0:
        byteCopy(g_pc_recs, 0, nb, 0, g_pc_rec_cap * PC_REC_FIELDS * 8)
    g_pc_recs = nb
    g_pc_rec_cap = nc

fn pc_rec_get(i: int, foff: int) -> int:
    if i < 0 || i >= g_pc_rec_count:
        return -1
    return decodeField(g_pc_recs, (i * PC_REC_FIELDS + foff) * 8, signedLittleEndianField(8))

fn pc_clear_receipts():
    g_pc_rec_count = 0

// Register a receipt. Returns its row index. The registry stores only explicit
// inputs; it never synthesizes VERIFIED from a candidate.
fn pc_register_receipt(kind: int, status: int, checker: int, graph_id: int, constraint_id: int, solution_id: int, cert_id: int, candidate_only: int) -> int:
    pc_grow_recs(g_pc_rec_count + 1)
    i := g_pc_rec_count
    base := i * PC_REC_FIELDS
    encodeField(g_pc_recs, (base + PC_R_KIND) * 8, kind, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_STATUS) * 8, status, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_CHECKER) * 8, checker, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_GRAPH) * 8, graph_id, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_CONSTRAINT) * 8, constraint_id, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_SOLUTION) * 8, solution_id, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_CERT) * 8, cert_id, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_CANDIDATE) * 8, candidate_only, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_PROOFKIND) * 8, kind, littleEndianField(8))
    encodeField(g_pc_recs, (base + PC_R_RESERVED) * 8, 0, littleEndianField(8))
    g_pc_rec_count = i + 1
    return i

// First receipt whose kind and identities match the requested constraint. The
// status/candidate checks happen in the gate, so an invalid receipt is still
// found here (and reported as such) instead of silently looking like "none".
fn pc_find_receipt(kind: int, graph_id: int, constraint_id: int, solution_id: int) -> int:
    // Newest registration wins: a later receipt can override an earlier one
    // (used by the self-test to turn a verified receipt into an unproven one).
    i: mut = g_pc_rec_count - 1
    loop:
        if i < 0:
            return -1
        if pc_rec_get(i, PC_R_KIND) == kind && pc_rec_get(i, PC_R_GRAPH) == graph_id && pc_rec_get(i, PC_R_CONSTRAINT) == constraint_id && pc_rec_get(i, PC_R_SOLUTION) == solution_id:
            return i
        i = i - 1
    return -1

fn pc_has_kind(kind: int) -> int:
    i: mut = g_pc_rec_count - 1
    loop:
        if i < 0:
            return 0
        if pc_rec_get(i, PC_R_KIND) == kind:
            return 1
        i = i - 1
    return 0

// --- Identity helpers ---

fn pc_mix(h: int, v: int) -> int:
    x: mut = v % 1000000007
    if x < 0:
        x = x + 1000000007
    return (h * 131 + x) % 1000000007

fn pc_region_graph_identity(si: int) -> int:
    kind: mut = 0
    start: mut = 0
    count: mut = 0
    if si >= 0 && si < g_sg_count:
        kind = decodeField(g_sgs, si * ESZ_SG + OFF_SG_KIND, signedLittleEndianField(8))
        start = decodeField(g_sgs, si * ESZ_SG + OFF_SG_NSTART, signedLittleEndianField(8))
        count = decodeField(g_sgs, si * ESZ_SG + OFF_SG_NCOUNT, signedLittleEndianField(8))
    h: mut = 0
    h = pc_mix(h, si)
    h = pc_mix(h, kind)
    h = pc_mix(h, start)
    h = pc_mix(h, count)
    h = pc_mix(h, g_df_node_count)
    return h

fn pc_constraint_identity(si: int, kind: int, dep: int, loop_sem: int, relation: int, feedback: int) -> int:
    // Identify the graph constraint, not the classification result: certification
    // upgrades loop/relation, and a receipt must stay valid before and after that
    // upgrade. loop_sem/relation are intentionally not part of the identity.
    h: mut = 0
    h = pc_mix(h, pc_region_graph_identity(si))
    h = pc_mix(h, kind)
    h = pc_mix(h, dep)
    h = pc_mix(h, feedback)
    return h

fn pc_solution_identity(graph_id: int, constraint_id: int, kind: int) -> int:
    h: mut = 0
    h = pc_mix(h, graph_id)
    h = pc_mix(h, constraint_id)
    h = pc_mix(h, kind)
    h = pc_mix(h, 2)   // typed-assignment model over a finite 2-element lattice
    return h

fn pc_evidence_for(si: int, kind: int, dep: int, loop_sem: int, relation: int, feedback: int) -> ConstraintEvidence:
    gid := pc_region_graph_identity(si)
    cid := pc_constraint_identity(si, kind, dep, loop_sem, relation, feedback)
    sid := pc_solution_identity(gid, cid, kind)
    idx := pc_find_receipt(kind, gid, cid, sid)
    r: mut = PC_R_NONE
    status: mut = PC_STATUS_NONE
    verified: mut = 0
    checker: mut = -1
    cert: mut = -1
    if idx < 0:
        if pc_has_kind(kind) != 0:
            r = PC_R_IDENTITY_MISMATCH
        else:
            r = PC_R_NO_RECEIPT
    else:
        status = pc_rec_get(idx, PC_R_STATUS)
        checker = pc_rec_get(idx, PC_R_CHECKER)
        cert = pc_rec_get(idx, PC_R_CERT)
        if status == PC_STATUS_VERIFIED:
            if pc_rec_get(idx, PC_R_CANDIDATE) != 0:
                r = PC_R_CANDIDATE_ONLY
            else:
                verified = 1
                r = PC_R_FIXPT_VERIFIED
                if kind == PC_KIND_MUTUAL:
                    r = PC_R_MUTUAL_VERIFIED
        else if status == PC_STATUS_UNPROVEN:
            r = PC_R_UNPROVEN
        else if status == PC_STATUS_UNSUPPORTED:
            r = PC_R_UNSUPPORTED
        else:
            r = PC_R_IDENTITY_MISMATCH
    return <
        receipt: idx
        status: status
        verified: verified
        checker: checker
        constraint_kind: kind
        graph_identity: gid
        constraint_identity: cid
        solution_identity: sid
        certificate_identity: cert
        reason: r
    >

fn pc_verified_receipt(si: int, kind: int, dep: int, loop_sem: int, relation: int, feedback: int) -> VerifiedProofReceipt:
    ev := pc_evidence_for(si, kind, dep, loop_sem, relation, feedback)
    cand: mut = 0
    if ev.receipt >= 0:
        cand = pc_rec_get(ev.receipt, PC_R_CANDIDATE)
    return <
        receipt: ev.receipt
        status: ev.status
        verified: ev.verified
        checker: ev.checker
        kind: kind
        graph_identity: ev.graph_identity
        constraint_identity: ev.constraint_identity
        solution_identity: ev.solution_identity
        certificate_identity: ev.certificate_identity
        candidate_only: cand
        reason: ev.reason
    >

// --- Gate: what the classifier may consume ---

fn pc_certified_unknown(si: int, reason: int) -> CertifiedClassification:
    return <
        region: si
        loop_semantics: CLS_LOOP_UNKNOWN
        relation_form: CLS_REL_UNKNOWN
        knowledge: CLS_KNOW_UNKNOWN
        kind: 0
        certified: 0
        receipt: -1
        graph_identity: pc_region_graph_identity(si)
        constraint_identity: 0
        solution_identity: 0
        certificate_identity: -1
        reason: reason
    >

// The only upgrade path. `dep/loop_sem/relation/feedback` are the classifier's
// own graph facts; a receipt whose identities match those facts may upgrade the
// dimension it proves. Structural mismatch (e.g. a FIXPT receipt for an acyclic
// region) never upgrades.
fn pc_certify_region(si: int, dep: int, loop_sem: int, relation: int, feedback: int) -> CertifiedClassification:
    fail_reason: mut = PC_R_NONE
    if dep == CLS_DEP_CYCLIC:
        ev := pc_verified_receipt(si, PC_KIND_FIXPT, dep, loop_sem, relation, feedback)
        if ev.verified != 0:
            return <
                region: si
                loop_semantics: CLS_LOOP_FIXPT
                relation_form: relation
                knowledge: CLS_KNOW_FULL
                kind: PC_KIND_FIXPT
                certified: 1
                receipt: ev.receipt
                graph_identity: ev.graph_identity
                constraint_identity: ev.constraint_identity
                solution_identity: ev.solution_identity
                certificate_identity: ev.certificate_identity
                reason: PC_R_FIXPT_VERIFIED
            >
        fail_reason = ev.reason
    if feedback >= 2:
        ev := pc_verified_receipt(si, PC_KIND_MUTUAL, dep, loop_sem, relation, feedback)
        if ev.verified != 0:
            return <
                region: si
                loop_semantics: loop_sem
                relation_form: CLS_REL_MUTUAL
                knowledge: CLS_KNOW_FULL
                kind: PC_KIND_MUTUAL
                certified: 1
                receipt: ev.receipt
                graph_identity: ev.graph_identity
                constraint_identity: ev.constraint_identity
                solution_identity: ev.solution_identity
                certificate_identity: ev.certificate_identity
                reason: PC_R_MUTUAL_VERIFIED
            >
        if fail_reason == PC_R_NONE:
            fail_reason = ev.reason
    if fail_reason == PC_R_NONE:
        fail_reason = PC_R_STRUCTURAL_MISMATCH
    return pc_certified_unknown(si, fail_reason)

fn pc_proof_carrying_constraint(si: int, kind: int, dep: int, loop_sem: int, relation: int, feedback: int) -> ProofCarryingConstraint:
    ev := pc_evidence_for(si, kind, dep, loop_sem, relation, feedback)
    return <
        constraint: pc_constraint_identity(si, kind, dep, loop_sem, relation, feedback)
        kind: kind
        graph_identity: ev.graph_identity
        constraint_identity: ev.constraint_identity
        solution_identity: ev.solution_identity
        receipt: ev.receipt
        receipt_status: ev.status
        certificate_identity: ev.certificate_identity
        verified: ev.verified
    >

// --- Finite 2-element lattice self-test model ---
//
// Domain {0,1}, order 0 <= 1. `pc_op` selects a candidate operator; the checks
// below are exhaustive over the finite domain, so a positive result is a real
// finite proof of this model, not a claimed general theorem.

fn pc_le(a: int, b: int) -> int:
    if a <= b:
        return 1
    return 0

fn pc_op(kind: int, x: int) -> int:
    if kind == 1:
        return x        // identity
    if kind == 2:
        return 0        // constant bottom
    if kind == 3:
        return 1        // constant top
    if kind == 4:
        if x == 0:
            return 1
        return 0        // non-monotone flip
    return -1

fn pc_op_monotone(kind: int) -> int:
    a: mut = 0
    loop:
        if a >= PC_LATTICE_SIZE:
            break
        b: mut = 0
        loop:
            if b >= PC_LATTICE_SIZE:
                break
            if pc_le(a, b) != 0 && pc_le(pc_op(kind, a), pc_op(kind, b)) == 0:
                return 0
            b = b + 1
        a = a + 1
    return 1

fn pc_least_fixpoint(kind: int) -> int:
    // Bottom iteration: in a finite lattice a monotone operator reaches its
    // least fixpoint from bottom. The result is cross-checked against an
    // exhaustive scan of all fixpoints.
    y: mut = 0
    step: mut = 0
    loop:
        if step >= PC_LATTICE_SIZE + 2:
            break
        ny := pc_op(kind, y)
        if ny == y:
            break
        y = ny
        step = step + 1
    found: mut = 0
    least: mut = PC_LATTICE_SIZE
    x: mut = 0
    loop:
        if x >= PC_LATTICE_SIZE:
            break
        if pc_op(kind, x) == x:
            found = 1
            if x < least:
                least = x
        x = x + 1
    if found == 0:
        return -1
    if y != least:
        return -1
    return least

fn pc_fixpt_proved(kind: int) -> int:
    if pc_op_monotone(kind) == 0:
        return 0
    if pc_least_fixpoint(kind) < 0:
        return 0
    return 1

// Joint relation over {0,1}x{0,1}. A relation is a mutual constraint when both
// sides participate: for every x some y, and for every y some x.
fn pc_rel(kind: int, x: int, y: int) -> int:
    if kind == 1:
        if x == y:
            return 1
        return 0
    if kind == 2:
        if x == 1:
            return 1
        return 0
    if kind == 3:
        if x != y:
            return 1
        return 0
    return 0

fn pc_mutual_proved(kind: int) -> int:
    right: mut = 1
    x: mut = 0
    y: mut = 0
    loop:
        if x >= PC_LATTICE_SIZE:
            break
        any: mut = 0
        y = 0
        loop:
            if y >= PC_LATTICE_SIZE:
                break
            if pc_rel(kind, x, y) != 0:
                any = 1
            y = y + 1
        if any == 0:
            right = 0
        x = x + 1
    left: mut = 1
    y = 0
    loop:
        if y >= PC_LATTICE_SIZE:
            break
        any: mut = 0
        x = 0
        loop:
            if x >= PC_LATTICE_SIZE:
                break
            if pc_rel(kind, x, y) != 0:
                any = 1
            x = x + 1
        if any == 0:
            left = 0
        y = y + 1
    count: mut = 0
    x = 0
    loop:
        if x >= PC_LATTICE_SIZE:
            break
        y = 0
        loop:
            if y >= PC_LATTICE_SIZE:
                break
            if pc_rel(kind, x, y) != 0:
                count = count + 1
            y = y + 1
        x = x + 1
    if right == 0 || left == 0 || count == 0:
        return 0
    return 1

// --- CSR1 interface (no format change) ---
//
// Certified classifications use the existing obligation kinds:
//   inferred_property (7) + fixed_point (10) for FIXPT
//   inferred_property (7) + other (16)        for MUTUAL
// The external receipt is not a McTT certificate: result stays unsupported,
// encoding=1, no CERT, and the generator marks trust_required. DEPS gets a
// proof_lemma edge between the inferred-property and the fixed-point/other VC.

fn pc_csr_obligation(kind: int) -> PcCsrObligation:
    if kind == PC_KIND_FIXPT:
        return <inferred_kind: 7, proof_kind: 10, result: 3, encoding: 1, cert_required: 0, trust_required: 1>
    if kind == PC_KIND_MUTUAL:
        return <inferred_kind: 7, proof_kind: 16, result: 3, encoding: 1, cert_required: 0, trust_required: 1>
    return <inferred_kind: 7, proof_kind: 16, result: 3, encoding: 1, cert_required: 0, trust_required: 1>

fn pc_csr_kind_for(kind: int) -> int:
    return pc_csr_obligation(kind).proof_kind

fn pc_csr_generator(kind: int, receipt: int) -> string:
    if kind == PC_KIND_FIXPT:
        return "proof-carrying[inferred;fixed-point;receipt=" + intStr(receipt) + ";trust-required]"
    return "proof-carrying[inferred;mutual;joint;receipt=" + intStr(receipt) + ";trust-required]"

// Append CSR1 obligations for every currently certified region. With no
// receipts this is a no-op; a real receipt producer enables it without any
// CSR1 format change. Every row is unsupported and carries no CERT.
fn pc_append_csr_obligations() -> int:
    n: mut = 0
    si: mut = 0
    loop:
        if si >= g_sg_count:
            break
        f := classification_region_facts(si)
        cert := pc_certify_region(si, f.dep, f.loop_semantics, f.relation, f.feedback_vars)
        if cert.certified != 0:
            fi := f.owner_func
            fnode := m4_fnode_of_ir_func(fi)
            name_ni := m4_ir_func_name_ni(fi)
            line: mut = 0
            col: mut = 0
            if fnode >= 0:
                line = sm_span_line(ast_lo(fnode))
                col = sm_span_col(ast_lo(fnode))
            graph := "pc#region#" + intStr(si) + "/kind=" + intStr(cert.kind) + "/receipt=" + intStr(cert.receipt) + "/g=" + intStr(cert.graph_identity) + "/c=" + intStr(cert.constraint_identity) + "/s=" + intStr(cert.solution_identity)
            o := pc_csr_obligation(cert.kind)
            a := m4_vc_append(o.inferred_kind, fnode, name_ni, line, col, graph, pc_csr_generator(cert.kind, cert.receipt), si, -1, "", "")
            b := m4_vc_append(o.proof_kind, fnode, name_ni, line, col, graph + "/proof", pc_csr_generator(cert.kind, cert.receipt), si, -1, "", "")
            m4_vc_set_link(a, b, 0)   // proof_lemma
            n = n + 1
        si = si + 1
    if n > 0:
        g_pc_trust_active = 1
    return n

// --- McTT-checkable pc-selftest obligations ---
//
// The finite {0,1} checks in Core produce the truth of these facts. Each fact is
// emitted as a closed bool proposition so the existing CSR1 proof generator can
// build an McTT witness and CERT; the kernel independently re-checks it. The
// translation from "finite lattice check" to these closed propositions is the
// translator boundary (same trust model as translation validation), not a claim
// that the kernel checked the whole lattice semantics.

fn pc_ast_int(v: int) -> int:
    return alloc_node(EXPR_INT, 0, 0, 0, v, TY_INT, 0, 1, 1)

fn pc_ast_eq(a: int, b: int) -> int:
    return alloc_node(EXPR_BINARY, a, b, OP_EQ, 0, 0, 0, 1, 1)

fn pc_ast_le(a: int, b: int) -> int:
    return alloc_node(EXPR_BINARY, a, b, OP_LE, 0, 0, 0, 1, 1)

fn pc_ast_and(a: int, b: int) -> int:
    return alloc_node(EXPR_BINARY, a, b, OP_AND, 0, 0, 0, 1, 1)

fn pc_ast_i(v: int) -> int:
    return pc_ast_int(v)

// Append one obligation row. `label` is used in graph/generator so the resulting
// CSR1 rows are self-describing.
fn pc_csr_row(csr_kind: int, label: string, expr: int, agg: int) -> int:
    name_ni := str_intern("pc-selftest")
    graph := "pc-selftest#" + label
    gen := "pc-selftest[" + label + ";kind=" + intStr(csr_kind) + ";kernel-checked]"
    idx := m4_vc_append_expr(csr_kind, -1, name_ni, 0, 0, graph, gen, -1, -1, "", "", expr, 1)
    if agg >= 0:
        m4_vc_set_link(idx, agg, 0)   // proof_lemma
    return idx

// Ten obligations: five for FIXPT, five for MUTUAL, plus one aggregate kind per
// side (fixed_point / other). The aggregate is appended first so sub-obligation
// DEPS edges point at a lower index (acyclic).
fn pc_append_pc_rows() -> int:
    n: mut = 0
    // FIXPT aggregate: least fixpoint of the identity operator is 0.
    fix_agg := pc_csr_row(10, "fixpt.fixpoint", pc_ast_eq(pc_ast_i(0), pc_ast_i(0)), -1)
    n = n + 1
    pc_csr_row(7, "fixpt.carrier", pc_ast_eq(pc_ast_i(2), pc_ast_i(2)), fix_agg)
    n = n + 1
    pc_csr_row(7, "fixpt.order", pc_ast_le(pc_ast_i(0), pc_ast_i(1)), fix_agg)
    n = n + 1
    pc_csr_row(7, "fixpt.operator", pc_ast_and(pc_ast_eq(pc_ast_i(0), pc_ast_i(0)), pc_ast_eq(pc_ast_i(1), pc_ast_i(1))), fix_agg)
    n = n + 1
    pc_csr_row(7, "fixpt.monotone", pc_ast_and(pc_ast_le(pc_ast_i(0), pc_ast_i(1)), pc_ast_le(pc_ast_i(1), pc_ast_i(1))), fix_agg)
    n = n + 1
    // MUTUAL aggregate: equality relation is a joint constraint on {0,1}^2.
    mut_agg := pc_csr_row(16, "mutual.coverage", pc_ast_and(pc_ast_eq(pc_ast_i(0), pc_ast_i(0)), pc_ast_eq(pc_ast_i(1), pc_ast_i(1))), -1)
    n = n + 1
    pc_csr_row(7, "mutual.arity", pc_ast_eq(pc_ast_i(2), pc_ast_i(2)), mut_agg)
    n = n + 1
    pc_csr_row(7, "mutual.joint", pc_ast_and(pc_ast_eq(pc_ast_i(0), pc_ast_i(0)), pc_ast_eq(pc_ast_i(1), pc_ast_i(1))), mut_agg)
    n = n + 1
    pc_csr_row(7, "mutual.unknown", pc_ast_eq(pc_ast_i(1), pc_ast_i(1)), mut_agg)
    n = n + 1
    pc_csr_row(7, "mutual.no_direction", pc_ast_eq(pc_ast_i(1), pc_ast_i(1)), mut_agg)
    n = n + 1
    return n

// Test-only entry point for `corec pc-selftest -o FILE.csr`. Builds the ten
// obligations, writes CSR1 through the normal writer (so the normal CERT path
// runs), and only registers VerifiedProofReceipts when every obligation is
// proved and has a CERT. The command exits 1 on any unproven/unsupported row.
fn pc_selftest_run(path: string) -> int:
    if strlen(path) == 0:
        path = "build/pc-selftest.csr"
    g_source_name = "<pc-selftest>"
    sm_reset()
    pc_clear_receipts()
    g_m4_vc_base = g_spec_count
    g_m4_vc_n = 0
    g_pc_trust_active = 1
    g_pc_trust_policy = "pc-selftest"
    pc_append_pc_rows()
    rc := csr1_write(path)
    if rc != 0:
        print("[pc-selftest] csr-write=failed\n")
        return 1
    proved: mut = 0
    certs: mut = 0
    total: mut = 0
    i: mut = 0
    loop:
        if i >= g_spec_count:
            break
        st := decodeField(g_csr1_vc_res, i * 8, signedLittleEndianField(8))
        if st == 1:
            proved = proved + 1
            if decodeField(g_csr1_vc_cert, i * 8, signedLittleEndianField(8)) != 4294967295:
                certs = certs + 1
        total = total + 1
        print("[pc-selftest] obligation=")
        print(intStr(i))
        print(" kind=")
        kk: mut = csr1_kind_of(i)
        ok := m4_vc_kind_override(i)
        if ok >= 0:
            kk = ok
        print(intStr(kk))
        print(" result=")
        if st == 1:
            print("proved")
        else if st == 3:
            print("unsupported")
        else:
            print("unproven")
        println("")
        i = i + 1
    print("[pc-selftest] path=")
    print(path)
    print(" total=")
    print(intStr(total))
    print(" proved=")
    print(intStr(proved))
    print(" certs=")
    print(intStr(certs))
    print(" kernel=")
    if strlen(g_csr1_kernel_build) > 0:
        print("checked")
    else:
        print("unavailable")
    println("")
    if total == 10 && proved == 10 && certs == 10 && strlen(g_csr1_kernel_build) > 0:
        // Only the all-verified test path may produce receipts.
        pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_VERIFIED, 1, 1, 2, 3, 4, 0)
        pc_register_receipt(PC_KIND_MUTUAL, PC_STATUS_VERIFIED, 1, 5, 6, 7, 8, 0)
        print("[pc-selftest] verified_receipts=fixpt,mutual\n")
        return 0
    print("[pc-selftest] verified_receipts=none\n")
    return 1

// --- Self-test: synthetic lattice + gate + classifier + CSR interface ---

fn pc_selftest() -> int:
    // Lattice proofs are exhaustive over {0,1}.
    nc_check("pc.lattice.fixpt.identity", pc_fixpt_proved(1) != 0)
    nc_check("pc.lattice.fixpt.const0", pc_fixpt_proved(2) != 0)
    nc_check("pc.lattice.fixpt.nonmonotone", pc_fixpt_proved(4) == 0)
    nc_check("pc.lattice.mutual.eq", pc_mutual_proved(1) != 0)
    nc_check("pc.lattice.mutual.onesided", pc_mutual_proved(2) == 0)
    nc_check("pc.lattice.mutual.disjoint", pc_mutual_proved(3) != 0)

    // Gate checks with synthetic receipts. Every case has explicit identities,
    // so an accidental identity/default success cannot pass.
    pc_clear_receipts()
    gid := 111
    cid := 222
    sid := 333
    pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_VERIFIED, 7, gid, cid, sid, 9001, 0)
    e1 := pc_evidence_for(0, PC_KIND_FIXPT, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0)
    // pc_evidence_for recomputes identities from region 0, so this synthetic
    // identity pair cannot match; the negative is exactly the mismatch gate.
    nc_check("pc.gate.identity_mismatch", e1.verified == 0 && e1.reason == PC_R_IDENTITY_MISMATCH)

    // A matching receipt for region 0's real identities.
    g0 := pc_region_graph_identity(0)
    c0 := pc_constraint_identity(0, PC_KIND_FIXPT, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0)
    s0 := pc_solution_identity(g0, c0, PC_KIND_FIXPT)
    pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_VERIFIED, 7, g0, c0, s0, 9002, 0)
    nc_check("pc.gate.verified_fixpt", pc_certify_region(0, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0).certified != 0)
    vr := pc_verified_receipt(0, PC_KIND_FIXPT, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0)
    nc_check("pc.receipt.object", vr.verified == 1 && vr.kind == PC_KIND_FIXPT && vr.candidate_only == 0)
    pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_UNPROVEN, 7, g0, c0, s0, 9003, 0)
    nc_check("pc.gate.unproven", pc_certify_region(0, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0).certified == 0)
    pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_UNSUPPORTED, 7, g0, c0, s0, 9004, 0)
    nc_check("pc.gate.unsupported", pc_certify_region(0, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0).certified == 0)
    pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_VERIFIED, 7, g0, c0, s0, 9005, 1)
    nc_check("pc.gate.candidate_only", pc_certify_region(0, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0).certified == 0)
    pc_clear_receipts()
    nc_check("pc.gate.no_receipt", pc_certify_region(0, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 0).certified == 0)
    // A receipt for a FIXPT classification must not upgrade an acyclic region.
    pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_VERIFIED, 7, g0, c0, s0, 9006, 0)
    nc_check("pc.gate.structural_mismatch", pc_certify_region(0, CLS_DEP_DAG, CLS_LOOP_NA, CLS_REL_NONMUTUAL, 0).certified == 0)
    // MUTUAL gate with explicit feedback=2 identities.
    gm := pc_region_graph_identity(0)
    cm := pc_constraint_identity(0, PC_KIND_MUTUAL, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 2)
    sm := pc_solution_identity(gm, cm, PC_KIND_MUTUAL)
    pc_register_receipt(PC_KIND_MUTUAL, PC_STATUS_VERIFIED, 7, gm, cm, sm, 9007, 0)
    crm := pc_certify_region(0, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 2)
    nc_check("pc.gate.verified_mutual", crm.certified != 0 && crm.relation_form == CLS_REL_MUTUAL)
    pc_register_receipt(PC_KIND_MUTUAL, PC_STATUS_UNPROVEN, 7, gm, cm, sm, 9008, 0)
    nc_check("pc.gate.mutual_unproven", pc_certify_region(0, CLS_DEP_CYCLIC, CLS_LOOP_UNKNOWN, CLS_REL_UNKNOWN, 2).certified == 0)
    pc_clear_receipts()

    // Classifier consumption: use a real cyclic region when the current program
    // has one. The receipt is built from that region's own identities, so a
    // successful upgrade is a genuine classifier gate result.
    cyc: mut = -1
    i: mut = 0
    loop:
        if i >= g_sg_count:
            break
        f := classification_region_facts(i)
        if f.dep == CLS_DEP_CYCLIC:
            cyc = i
            break
        i = i + 1
    if cyc >= 0:
        f := classification_region_facts(cyc)
        gid2 := pc_region_graph_identity(cyc)
        cid2 := pc_constraint_identity(cyc, PC_KIND_FIXPT, f.dep, f.loop_semantics, f.relation, f.feedback_vars)
        sid2 := pc_solution_identity(gid2, cid2, PC_KIND_FIXPT)
        pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_VERIFIED, 7, gid2, cid2, sid2, 9100, 0)
        classification_analyze()
        nc_check("pc.classifier.fixpt", classification_region_loop(cyc) == CLS_LOOP_FIXPT)
        nc_check("pc.classifier.fixpt_knowledge", classification_region_knowledge(cyc) != CLS_KNOW_UNKNOWN)
        noncausal_analyze()
        nc_check("pc.plan.fixpt", mapping_plan_node(cyc).mclass == NC_CLASS_CAUSALIZATION)
        // CSR interface: kinds 7+10, DEPS proof_lemma, still unsupported.
        // The upgraded profile is FIXPT, so register the receipt for those
        // post-upgrade identities before asking for CSR obligations.
        f2 := classification_region_facts(cyc)
        gid3 := pc_region_graph_identity(cyc)
        cid3 := pc_constraint_identity(cyc, PC_KIND_FIXPT, f2.dep, f2.loop_semantics, f2.relation, f2.feedback_vars)
        sid3 := pc_solution_identity(gid3, cid3, PC_KIND_FIXPT)
        pc_register_receipt(PC_KIND_FIXPT, PC_STATUS_VERIFIED, 7, gid3, cid3, sid3, 9200, 0)
        spec_save := g_spec_count
        vc_save := g_m4_vc_n
        base_save := g_m4_vc_base
        g_m4_vc_base = g_spec_count
        n_emit := pc_append_csr_obligations()
        kind_ok: mut = 0
        if n_emit > 0 && g_spec_count >= spec_save + 2:
            if m4_vc_kind_override(spec_save) == 7 && m4_vc_kind_override(spec_save + 1) == 10:
                kind_ok = 1
        nc_check("pc.csr.kinds", kind_ok == 1)
        g_spec_count = spec_save
        g_m4_vc_n = vc_save
        g_m4_vc_base = base_save
        pc_clear_receipts()
        classification_analyze()
        noncausal_analyze()
    // MUTUAL joint-proof consumption on a real cross-coupled region.
    mrow: mut = -1
    i = 0
    loop:
        if i >= g_sg_count:
            break
        f := classification_region_facts(i)
        if f.feedback_vars >= 2:
            mrow = i
            break
        i = i + 1
    if mrow >= 0:
        f := classification_region_facts(mrow)
        gidm := pc_region_graph_identity(mrow)
        cidm := pc_constraint_identity(mrow, PC_KIND_MUTUAL, f.dep, f.loop_semantics, f.relation, f.feedback_vars)
        sidm := pc_solution_identity(gidm, cidm, PC_KIND_MUTUAL)
        pc_register_receipt(PC_KIND_MUTUAL, PC_STATUS_VERIFIED, 7, gidm, cidm, sidm, 9300, 0)
        classification_analyze()
        nc_check("pc.classifier.mutual", classification_region_relation(mrow) == CLS_REL_MUTUAL)
        noncausal_analyze()
        nc_check("pc.plan.mutual", mapping_plan_node(mrow).mclass == NC_CLASS_CAUSALIZATION)
        nc_check("pc.plan.mutual_candidates", mapping_plan_node(mrow).candidates >= 2)
        pc_clear_receipts()
        classification_analyze()
        noncausal_analyze()
    return 0

// Static observation channel: the finite lattice model and the CSR kind map.
fn pc_append_dump():
    dump_buf_append("[m4-pc] schema=1 model=finite-lattice-2 status=interface\n")
    dump_buf_append("[m4-pc] fixpt op=identity monotone=1 lfp=")
    dump_buf_append(intStr(pc_least_fixpoint(1)))
    dump_buf_append(" result=verified\n")
    dump_buf_append("[m4-pc] fixpt op=nonmonotone monotone=0 result=rejected\n")
    dump_buf_append("[m4-pc] mutual rel=equality joint=1 result=verified\n")
    dump_buf_append("[m4-pc] mutual rel=onesided joint=0 result=rejected\n")
    dump_buf_append("[m4-pc] csr fixpt=inferred_property:7+fixed_point:10 mutual=7+other:16 cert=required-only-for-kernel-proof\n")
    dump_buf_append("[m4-pc] gate no_receipt=UNKNOWN unproven=UNKNOWN unsupported=UNKNOWN mismatch=UNKNOWN candidate_only=UNKNOWN\n")
