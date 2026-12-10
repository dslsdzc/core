// === noncausal.cr ===
// V6 M4 non-causal skeleton: S24 SolutionSpace, S25 nested mapping-plan tree
// with candidate generation/selection, and the S27 special-semantics registry
// with region bindings and instantiated certificate obligations.
//
// Batch 2 scope:
//   * generate mapping candidates (Exact, Causalization, Approximation,
//     Degradation, Delegation) from the M1 graph facts and the region's special
//     semantics binding;
//   * select a mapping only when the candidate is structurally applicable and
//     every prerequisite it needs (region-scoped authorization, registered
//     capability) is present; otherwise keep UNKNOWN;
//   * record the evidence a selected mapping still owes (semantics preservation,
//     observation equivalence, error bound, loss declaration, trust boundary, or
//     the special-semantics obligation). No evidence is ever marked discharged
//     in this batch: there is no verification-kernel hand-off yet, so no mapping
//     is Verified;
//   * compose the tree with S25 rules: a child UNKNOWN keeps its ancestors
//     UNKNOWN; Non-executable propagates; a child authorization never lifts to
//     its parent;
//   * instantiate S27 obligations for regions bound to a special semantics.
//
// What is still NOT here (do not over-read a green test):
//   * no joint constraint predicate node exists in the M1 graph facts, so
//     SolutionSpace properties stay UNKNOWN and FIXPT/MUTUAL are never emitted;
//     consequence: Causalization/Approximation/Degradation/Delegation have no
//     real M1 input yet (the rule layer is exercised by the self-test only);
//   * no impossibility proof producer, so Non-executable is never selected;
//   * no mapping certificate is checked, so every `state` is `open`;
//   * no automatic detection of special semantics on real regions (the binding
//     API is present; no analyzer calls it yet);
//   * no platform capability registration in the real pipeline (both the special
//     capability table and the external-executor flag default to unregistered).
//
// Storage shape follows classify.cr: the wire-facing schema is the `type` below
// and one fixed-size record per region lives in a flat table. Analysis-only
// consumers receive named relation values from the accessors, so they never see
// the flat offsets. These tables are compiler analysis state, not runtime
// containers (I4: a SolutionSpace is not an ordinary runtime array).

// --- Seven execution-mapping result classes (S25) ---

NC_CLASS_EXACT          : int = 0
NC_CLASS_CAUSALIZATION  : int = 1
NC_CLASS_APPROXIMATION  : int = 2
NC_CLASS_DEGRADATION    : int = 3
NC_CLASS_DELEGATION     : int = 4
NC_CLASS_NON_EXECUTABLE : int = 5
NC_CLASS_UNKNOWN        : int = 6
NC_CLASS_COUNT          : int = 7

NC_CLASS_BIT_EXACT          : int = 1
NC_CLASS_BIT_CAUSALIZATION  : int = 2
NC_CLASS_BIT_APPROXIMATION  : int = 4
NC_CLASS_BIT_DEGRADATION    : int = 8
NC_CLASS_BIT_DELEGATION     : int = 16
NC_CLASS_BIT_NON_EXECUTABLE : int = 32
NC_CLASS_BIT_UNKNOWN        : int = 64

// --- Plan components ---

NC_PRES_PRESERVE  : int = 0
NC_PRES_WEAKEN    : int = 1
NC_PRES_DELEGATED : int = 2
NC_PRES_NA        : int = 3

NC_STRAT_DIRECT        : int = 0
NC_STRAT_CAUSALIZATION : int = 1
NC_STRAT_APPROXIMATION : int = 2
NC_STRAT_DEGRADATION   : int = 3
NC_STRAT_DELEGATION    : int = 4
NC_STRAT_NONE          : int = 5

// Executability status. EXECUTABLE means the mapping can be emitted; it is not
// a correctness proof. Verification is the separate `evidence_state` axis.
NC_STATUS_EXECUTABLE     : int = 0
NC_STATUS_NON_EXECUTABLE : int = 1
NC_STATUS_UNKNOWN        : int = 2

// Authorization scope carried by the plan node. An authorization is valid only
// for the region it names; a child authorization never lifts to its parent.
NC_AUTH_NONE     : int = 0
NC_AUTH_SCOPED   : int = 1
NC_AUTH_CONTRACT : int = 2

// --- Execution placement (M4 executionDomain labels, §16.7) ---
//
// Placement is orthogonal to the mapping class: a region can be Exact and still
// have UNKNOWN placement when the label asks for a domain migration the
// compiler cannot implement yet. REQUIRE(cpu) is a real placement; REQUIRE(x)
// with x != cpu is UNKNOWN until cross-domain migration exists; PREFER is an
// advisory candidate; AVOID is advisory-only and stays UNKNOWN.
NC_PLACE_PLACED         : int = 0
NC_PLACE_CANDIDATE      : int = 1
NC_PLACE_UNKNOWN        : int = 2
NC_PLACE_NON_EXECUTABLE : int = 3

NC_PLACE_AUTH_NONE       : int = 0
NC_PLACE_AUTH_COMPILER   : int = 1
NC_PLACE_AUTH_DEPLOYMENT : int = 2
NC_PLACE_AUTH_ADVISORY   : int = 3

NC_PLACE_R_AUTO_CPU                    : int = 0
NC_PLACE_R_REQUIRED_CPU                : int = 1
NC_PLACE_R_MIGRATION_UNIMPLEMENTED     : int = 2
NC_PLACE_R_PREFER_CANDIDATE            : int = 3
NC_PLACE_R_AVOID_ADVISORY              : int = 4
NC_PLACE_R_REQUIRED_UNAVAILABLE        : int = 5
NC_PLACE_R_NO_LEGAL_DOMAIN             : int = 6
NC_PLACE_R_CONFLICT                    : int = 7
NC_PLACE_R_BACKEND_MATCH               : int = 8
NC_PLACE_R_BACKEND_MISMATCH            : int = 9

// --- Function-level apx labels (§16.7 / §17.7.5) ---
//
// `@[apx]` = PREFER approximation, `@[!apx]` = REQUIRE it, `@[-apx]` = AVOID
// it, `@[!-apx]` = FORBID it. Value/member `apx` tags authorize approximate
// values; they are recorded separately from the function-level mode.
NC_APX_NONE     : int = 0
NC_APX_PREFER   : int = 1
NC_APX_REQUIRE  : int = 2
NC_APX_AVOID    : int = 3
NC_APX_FORBID   : int = 4
NC_APX_CONFLICT : int = 5

// --- Evidence requirement / state ---

// Evidence requirements are bits: a mapping can owe several certificates at
// once (e.g. an approximation of BSS values owes an error bound AND the
// exact-arithmetic obligation of the special semantics).
NC_EVQ_NONE                     : int = 0
NC_EVQ_SEMANTICS_PRESERVATION   : int = 1
NC_EVQ_OBSERVATION_EQUIVALENCE  : int = 2
NC_EVQ_ERROR_BOUND              : int = 4
NC_EVQ_LOSS_DECLARATION         : int = 8
NC_EVQ_TRUST_BOUNDARY           : int = 16
NC_EVQ_IMPOSSIBILITY_PROOF      : int = 32
NC_EVQ_SPECIAL_EXCEPTION_CHANNEL : int = 64
NC_EVQ_SPECIAL_EXACT_ARITHMETIC  : int = 128
NC_EVQ_SPECIAL_GRADED_IMPLICATION : int = 256
NC_EVQ_SPECIAL_COINDUCTION        : int = 512
NC_EVQ_SPECIAL_LIMIT_BOUNDARY     : int = 1024
NC_EVQ_SPECIAL_PRESERVE_STATE     : int = 2048

NC_EVD_NONE       : int = 0
NC_EVD_OPEN       : int = 1   // recorded obligation, not checked yet
NC_EVD_DISCHARGED : int = 2   // no producer in this batch (no kernel hand-off)
NC_EVD_FAILED     : int = 3

// --- Candidate applicability / capability / selection rules ---

NC_APL_STRUCTURAL_EXACT        : int = 0
NC_APL_NON_CAUSAL_EVIDENCE     : int = 1
NC_APL_DELEGATION_EVIDENCE     : int = 2
NC_APL_IMPOSSIBILITY_PROOF     : int = 3
NC_APL_DEFAULT                 : int = 4

NC_CAPREQ_NONE        : int = 0
NC_CAPREQ_SPECIAL_ONLY : int = 1
NC_CAPREQ_REQUIRED    : int = 2

NC_SEL_OPEN_OBLIGATION     : int = 0
NC_SEL_AUTHORIZED          : int = 1
NC_SEL_CAPABILITY          : int = 2
NC_SEL_NEVER_WITHOUT_PROOF : int = 3
NC_SEL_DEFAULT             : int = 4

// Why a plan node stayed UNKNOWN.
NC_BLOCK_NONE                      : int = 0
NC_BLOCK_CLASSIFICATION_PARTIAL    : int = 1
NC_BLOCK_NO_APPLICABLE             : int = 2
NC_BLOCK_AUTHORIZATION_MISSING     : int = 3
NC_BLOCK_CAPABILITY_MISSING        : int = 4
NC_BLOCK_SPECIAL_CAPABILITY_MISSING : int = 5
NC_BLOCK_APX_REQUIRED_UNAVAILABLE   : int = 6
NC_BLOCK_APX_FORBIDDEN              : int = 7
NC_BLOCK_APX_CONFLICT               : int = 8

// --- SolutionSpace vocabulary (S24) ---

NC_TD_UNKNOWN : int = 0
NC_TD_PARTIAL : int = 1
NC_TD_TYPED   : int = 2

NC_SAT_UNKNOWN  : int = 0
NC_SAT_ASSERTED : int = 1
NC_SAT_NA       : int = 2

NC_CARD_UNKNOWN   : int = 0
NC_CARD_EMPTY     : int = 1
NC_CARD_UNIQUE    : int = 2
NC_CARD_MULTI     : int = 3
NC_CARD_CONTINUUM : int = 4

NC_ORD_UNKNOWN : int = 0
NC_ORD_NONE    : int = 1
NC_ORD_PARTIAL : int = 2
NC_ORD_LATTICE : int = 3

NC_COMP_UNKNOWN      : int = 0
NC_COMP_COMPUTABLE   : int = 1
NC_COMP_UNCOMPUTABLE : int = 2
NC_COMP_UNDECIDABLE  : int = 3

NC_MAT_UNKNOWN            : int = 0
NC_MAT_MATERIALIZABLE     : int = 1
NC_MAT_NOT_MATERIALIZABLE : int = 2

NC_SS_R_NO_CONSTRAINT_MODEL : int = 0
NC_SS_R_INVALID_REGION      : int = 1

// --- Special semantics (S27) ---

NC_SPEC_ORACLE         : int = 0
NC_SPEC_BSS            : int = 1
NC_SPEC_FUZZY          : int = 2
NC_SPEC_NU             : int = 3
NC_SPEC_TRANSFINITE    : int = 4
NC_SPEC_UNRECOMPUTABLE : int = 5
NC_SPEC_KIND_COUNT     : int = 6

NC_SPEC_STATUS_UNKNOWN               : int = 0
NC_SPEC_STATUS_NON_EXECUTABLE        : int = 1
NC_SPEC_STATUS_EXECUTABLE_UNVERIFIED : int = 2

NC_OBL_NONE               : int = 0
NC_OBL_EXCEPTION_CHANNEL  : int = 1
NC_OBL_EXACT_ARITHMETIC   : int = 2
NC_OBL_GRADED_IMPLICATION : int = 3
NC_OBL_COINDUCTION        : int = 4
NC_OBL_LIMIT_BOUNDARY     : int = 5
NC_OBL_PRESERVE_STATE     : int = 6

NC_SINK_CLAIM_VERIFIED : int = 0
NC_SINK_TO_FLOAT       : int = 1
NC_SINK_TO_BOOL        : int = 2
NC_SINK_TO_MU          : int = 3
NC_SINK_FINITE_UNROLL  : int = 4
NC_SINK_ORDINARY_EVICT : int = 5
NC_SINK_COUNT          : int = 6

NC_SINK_BIT_CLAIM_VERIFIED : int = 1
NC_SINK_BIT_TO_FLOAT       : int = 2
NC_SINK_BIT_TO_BOOL        : int = 4
NC_SINK_BIT_TO_MU          : int = 8
NC_SINK_BIT_FINITE_UNROLL  : int = 16
NC_SINK_BIT_ORDINARY_EVICT : int = 32

// Authorization kinds a candidate can require. Approximations and degradations
// need an explicit, region-scoped authorization; delegations need a contract
// with a registered executor instead.
NC_AUTHK_APX         : int = 0
NC_AUTHK_DEGRADATION : int = 1
NC_AUTHK_COUNT       : int = 2

// --- Object schemas ---

// S24 typed-assignment model for one graph region. See batch-1 notes: the M1
// graph facts carry no constraint predicate node, so every property stays
// UNKNOWN and the satisfaction relation is not established.
type SolutionSpace = <
    region: int
    owner_func: int
    region_kind: int
    node_start: int
    node_end: int
    parent: int
    source_fingerprint: int
    unknown_values: int
    type_domain: int
    constraints: int
    satisfaction: int
    cardinality: int
    order_topology: int
    computability: int
    materializability: int
    property_reason: int
>

// One node of the S25 nested mapping-plan tree. `mclass` is a node label;
// `evidence` is the obligation the selected mapping still owes and
// `evidence_state` says whether it has been discharged. `aggregate` is the
// subtree combination (UNKNOWN priority, Non-executable propagation).
type MappingPlanNode = <
    region: int
    owner_func: int
    region_kind: int
    parent: int
    mclass: int
    preservation: int
    strategy: int
    status: int
    authorization: int
    evidence: int
    evidence_state: int
    special_kind: int
    candidates: int
    blocking: int
    aggregate: int
    domain: int
    placement: int
    migration_required: int
    place_authority: int
    place_capability: int
    placement_reason: int
    apx_mode: int
    apx_values: int
    apx_authorization: int
    apx_override: int
>

// Function-level apx mode plus the value/member authorizations observed in the
// region. `authorization` is a bitmask: 1 = function label, 2 = value apx tag.
type ApxState = <
    mode: int
    values: int
    authorization: int
>

// One placement resolution derived from executionDomain labels. `domain` is the
// interned logical domain name (-1 = no domain conclusion); capability is 1 when
// the deployment registry provides that domain.
type PlacementResult = <
    domain: int
    status: int
    migration_required: int
    authority: int
    capability: int
    reason: int
>

// One row of the static S25 policy table: what makes a class applicable, what
// evidence it owes, what authorization/capability it needs, and how it can be
// selected. This is the "why" behind candidate generation and selection.
type MappingPolicy = <
    mclass: int
    applies: int
    evidence: int
    authorization: int
    capability: int
    selection: int
>

// One S27 capability-registry row. `allowed_mask` is policy (which classes are
// admissible for this semantics), not a selection. `forbidden_mask` lists the
// silent shortcuts the semantics must never take.
type SpecialSemanticsEntry = <
    kind: int
    capability: int
    status: int
    allowed_mask: int
    obligation: int
    forbidden_mask: int
>

// --- Flat records (internal storage) ---

NCS_P_REGION            : int = 0
NCS_P_OWNER_FUNC        : int = 8
NCS_P_REGION_KIND       : int = 16
NCS_P_NODE_START        : int = 24
NCS_P_NODE_END          : int = 32
NCS_P_PARENT            : int = 40
NCS_P_FINGERPRINT       : int = 48
NCS_P_UNKNOWN_VALUES    : int = 56
NCS_P_TYPE_DOMAIN       : int = 64
NCS_P_CONSTRAINTS       : int = 72
NCS_P_SATISFACTION      : int = 80
NCS_P_CARDINALITY       : int = 88
NCS_P_ORDER             : int = 96
NCS_P_COMPUTABILITY     : int = 104
NCS_P_MATERIALIZABILITY : int = 112
NCS_P_PROPERTY_REASON   : int = 120
ESZ_NC_SOL              : int = 128

NCP_P_REGION         : int = 0
NCP_P_OWNER_FUNC     : int = 8
NCP_P_REGION_KIND    : int = 16
NCP_P_PARENT         : int = 24
NCP_P_CLASS          : int = 32
NCP_P_PRESERVATION   : int = 40
NCP_P_STRATEGY       : int = 48
NCP_P_STATUS         : int = 56
NCP_P_AUTHORIZATION  : int = 64
NCP_P_EVIDENCE       : int = 72
NCP_P_EVIDENCE_STATE : int = 80
NCP_P_SPECIAL        : int = 88
NCP_P_CANDIDATES     : int = 96
NCP_P_BLOCKING       : int = 104
NCP_P_AGGREGATE      : int = 112
NCP_P_DOMAIN         : int = 120
NCP_P_PLACEMENT      : int = 128
NCP_P_MIGRATION      : int = 136
NCP_P_PLACE_AUTH     : int = 144
NCP_P_PLACE_CAP      : int = 152
NCP_P_PLACE_REASON   : int = 160
NCP_P_APX_MODE       : int = 168
NCP_P_APX_VALUES     : int = 176
NCP_P_APX_AUTH       : int = 184
NCP_P_APX_OVERRIDE   : int = 192
ESZ_NC_PLAN          : int = 200

// --- Tables ---

g_nc_sol : string, mut
g_nc_sol_cap : int, mut
g_nc_sol_count : int, mut

g_nc_plan : string, mut
g_nc_plan_cap : int, mut
g_nc_plan_count : int, mut

// Six special-semantics capability flags.
g_nc_cap : string, mut
g_nc_cap_count : int, mut

// Region -> special semantics kind, or -1 when unbound. Allocated lazily with
// an explicit -1 fill (the zero value would mean Oracle, not "unbound").
g_nc_bind : string, mut
g_nc_bind_cap : int, mut

// Region -> two region-scoped authorization flags (APX, degradation).
g_nc_auth : string, mut
g_nc_auth_cap : int, mut

// External executor capability for Delegation on non-special regions.
g_nc_ext_cap : int, mut

g_nc_test_count : int, mut
g_nc_test_pass : int, mut
g_nc_test_fail : int, mut

// --- Table growth / initialization ---

fn nc_grow_sol(needed: int):
    if needed < g_nc_sol_cap:
        return
    nc: mut = g_nc_sol_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * ESZ_NC_SOL)
    i: mut = 0
    loop:
        if i >= nc * ESZ_NC_SOL:
            break
        encodeField(nb, i, 0, littleEndianField(8))
        i = i + 8
    if g_nc_sol_cap > 0:
        byteCopy(g_nc_sol, 0, nb, 0, g_nc_sol_cap * ESZ_NC_SOL)
    g_nc_sol = nb
    g_nc_sol_cap = nc

fn nc_grow_plan(needed: int):
    if needed < g_nc_plan_cap:
        return
    nc: mut = g_nc_plan_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * ESZ_NC_PLAN)
    i: mut = 0
    loop:
        if i >= nc * ESZ_NC_PLAN:
            break
        encodeField(nb, i, 0, littleEndianField(8))
        i = i + 8
    if g_nc_plan_cap > 0:
        byteCopy(g_nc_plan, 0, nb, 0, g_nc_plan_cap * ESZ_NC_PLAN)
    g_nc_plan = nb
    g_nc_plan_cap = nc

fn nc_ensure_bind(regions: int):
    if regions <= g_nc_bind_cap:
        return
    nc: mut = g_nc_bind_cap * 2
    if nc < 8:
        nc = 8
    if nc < regions:
        nc = regions + 8
    nb := alloc(nc * 8)
    i: mut = 0
    loop:
        if i >= nc:
            break
        encodeField(nb, i * 8, -1, littleEndianField(8))
        i = i + 1
    if g_nc_bind_cap > 0:
        byteCopy(g_nc_bind, 0, nb, 0, g_nc_bind_cap * 8)
    g_nc_bind = nb
    g_nc_bind_cap = nc

fn nc_ensure_auth(regions: int):
    if regions <= g_nc_auth_cap:
        return
    nc: mut = g_nc_auth_cap * 2
    if nc < 8:
        nc = 8
    if nc < regions:
        nc = regions + 8
    nb := alloc(nc * NC_AUTHK_COUNT * 8)
    i: mut = 0
    loop:
        if i >= nc * NC_AUTHK_COUNT:
            break
        encodeField(nb, i * 8, 0, littleEndianField(8))
        i = i + 1
    if g_nc_auth_cap > 0:
        byteCopy(g_nc_auth, 0, nb, 0, g_nc_auth_cap * NC_AUTHK_COUNT * 8)
    g_nc_auth = nb
    g_nc_auth_cap = nc

// --- Object accessors ---

fn solution_space_count() -> int:
    return g_nc_sol_count

fn mapping_plan_count() -> int:
    return g_nc_plan_count

fn solution_space_region(si: int) -> SolutionSpace:
    if si < 0 || si >= g_nc_sol_count:
        return <
            region: si
            owner_func: -1
            region_kind: -1
            node_start: -1
            node_end: -1
            parent: -1
            source_fingerprint: 0
            unknown_values: 0
            type_domain: NC_TD_UNKNOWN
            constraints: 0
            satisfaction: NC_SAT_UNKNOWN
            cardinality: NC_CARD_UNKNOWN
            order_topology: NC_ORD_UNKNOWN
            computability: NC_COMP_UNKNOWN
            materializability: NC_MAT_UNKNOWN
            property_reason: NC_SS_R_INVALID_REGION
        >
    base := si * ESZ_NC_SOL
    return <
        region: decodeField(g_nc_sol, base + NCS_P_REGION, signedLittleEndianField(8))
        owner_func: decodeField(g_nc_sol, base + NCS_P_OWNER_FUNC, signedLittleEndianField(8))
        region_kind: decodeField(g_nc_sol, base + NCS_P_REGION_KIND, signedLittleEndianField(8))
        node_start: decodeField(g_nc_sol, base + NCS_P_NODE_START, signedLittleEndianField(8))
        node_end: decodeField(g_nc_sol, base + NCS_P_NODE_END, signedLittleEndianField(8))
        parent: decodeField(g_nc_sol, base + NCS_P_PARENT, signedLittleEndianField(8))
        source_fingerprint: decodeField(g_nc_sol, base + NCS_P_FINGERPRINT, signedLittleEndianField(8))
        unknown_values: decodeField(g_nc_sol, base + NCS_P_UNKNOWN_VALUES, signedLittleEndianField(8))
        type_domain: decodeField(g_nc_sol, base + NCS_P_TYPE_DOMAIN, signedLittleEndianField(8))
        constraints: decodeField(g_nc_sol, base + NCS_P_CONSTRAINTS, signedLittleEndianField(8))
        satisfaction: decodeField(g_nc_sol, base + NCS_P_SATISFACTION, signedLittleEndianField(8))
        cardinality: decodeField(g_nc_sol, base + NCS_P_CARDINALITY, signedLittleEndianField(8))
        order_topology: decodeField(g_nc_sol, base + NCS_P_ORDER, signedLittleEndianField(8))
        computability: decodeField(g_nc_sol, base + NCS_P_COMPUTABILITY, signedLittleEndianField(8))
        materializability: decodeField(g_nc_sol, base + NCS_P_MATERIALIZABILITY, signedLittleEndianField(8))
        property_reason: decodeField(g_nc_sol, base + NCS_P_PROPERTY_REASON, signedLittleEndianField(8))
    >

fn mapping_plan_node(si: int) -> MappingPlanNode:
    if si < 0 || si >= g_nc_plan_count:
        return <
            region: si
            owner_func: -1
            region_kind: -1
            parent: -1
            mclass: NC_CLASS_UNKNOWN
            preservation: NC_PRES_NA
            strategy: NC_STRAT_NONE
            status: NC_STATUS_UNKNOWN
            authorization: NC_AUTH_NONE
            evidence: NC_EVQ_NONE
            evidence_state: NC_EVD_NONE
            special_kind: -1
            candidates: 0
            blocking: NC_BLOCK_NO_APPLICABLE
            aggregate: NC_STATUS_UNKNOWN
            domain: -1
            placement: NC_PLACE_UNKNOWN
            migration_required: 0
            place_authority: NC_PLACE_AUTH_NONE
            place_capability: 0
            placement_reason: NC_PLACE_R_NO_LEGAL_DOMAIN
            apx_mode: NC_APX_NONE
            apx_values: 0
            apx_authorization: 0
            apx_override: 0
        >
    base := si * ESZ_NC_PLAN
    return <
        region: decodeField(g_nc_plan, base + NCP_P_REGION, signedLittleEndianField(8))
        owner_func: decodeField(g_nc_plan, base + NCP_P_OWNER_FUNC, signedLittleEndianField(8))
        region_kind: decodeField(g_nc_plan, base + NCP_P_REGION_KIND, signedLittleEndianField(8))
        parent: decodeField(g_nc_plan, base + NCP_P_PARENT, signedLittleEndianField(8))
        mclass: decodeField(g_nc_plan, base + NCP_P_CLASS, signedLittleEndianField(8))
        preservation: decodeField(g_nc_plan, base + NCP_P_PRESERVATION, signedLittleEndianField(8))
        strategy: decodeField(g_nc_plan, base + NCP_P_STRATEGY, signedLittleEndianField(8))
        status: decodeField(g_nc_plan, base + NCP_P_STATUS, signedLittleEndianField(8))
        authorization: decodeField(g_nc_plan, base + NCP_P_AUTHORIZATION, signedLittleEndianField(8))
        evidence: decodeField(g_nc_plan, base + NCP_P_EVIDENCE, signedLittleEndianField(8))
        evidence_state: decodeField(g_nc_plan, base + NCP_P_EVIDENCE_STATE, signedLittleEndianField(8))
        special_kind: decodeField(g_nc_plan, base + NCP_P_SPECIAL, signedLittleEndianField(8))
        candidates: decodeField(g_nc_plan, base + NCP_P_CANDIDATES, signedLittleEndianField(8))
        blocking: decodeField(g_nc_plan, base + NCP_P_BLOCKING, signedLittleEndianField(8))
        aggregate: decodeField(g_nc_plan, base + NCP_P_AGGREGATE, signedLittleEndianField(8))
        domain: decodeField(g_nc_plan, base + NCP_P_DOMAIN, signedLittleEndianField(8))
        placement: decodeField(g_nc_plan, base + NCP_P_PLACEMENT, signedLittleEndianField(8))
        migration_required: decodeField(g_nc_plan, base + NCP_P_MIGRATION, signedLittleEndianField(8))
        place_authority: decodeField(g_nc_plan, base + NCP_P_PLACE_AUTH, signedLittleEndianField(8))
        place_capability: decodeField(g_nc_plan, base + NCP_P_PLACE_CAP, signedLittleEndianField(8))
        placement_reason: decodeField(g_nc_plan, base + NCP_P_PLACE_REASON, signedLittleEndianField(8))
        apx_mode: decodeField(g_nc_plan, base + NCP_P_APX_MODE, signedLittleEndianField(8))
        apx_values: decodeField(g_nc_plan, base + NCP_P_APX_VALUES, signedLittleEndianField(8))
        apx_authorization: decodeField(g_nc_plan, base + NCP_P_APX_AUTH, signedLittleEndianField(8))
        apx_override: decodeField(g_nc_plan, base + NCP_P_APX_OVERRIDE, signedLittleEndianField(8))
    >

// --- Query helpers ---

fn nc_class_bit(c: int) -> int:
    if c == NC_CLASS_EXACT:
        return NC_CLASS_BIT_EXACT
    if c == NC_CLASS_CAUSALIZATION:
        return NC_CLASS_BIT_CAUSALIZATION
    if c == NC_CLASS_APPROXIMATION:
        return NC_CLASS_BIT_APPROXIMATION
    if c == NC_CLASS_DEGRADATION:
        return NC_CLASS_BIT_DEGRADATION
    if c == NC_CLASS_DELEGATION:
        return NC_CLASS_BIT_DELEGATION
    if c == NC_CLASS_NON_EXECUTABLE:
        return NC_CLASS_BIT_NON_EXECUTABLE
    if c == NC_CLASS_UNKNOWN:
        return NC_CLASS_BIT_UNKNOWN
    return 0

fn nc_sink_bit(s: int) -> int:
    if s == NC_SINK_CLAIM_VERIFIED:
        return NC_SINK_BIT_CLAIM_VERIFIED
    if s == NC_SINK_TO_FLOAT:
        return NC_SINK_BIT_TO_FLOAT
    if s == NC_SINK_TO_BOOL:
        return NC_SINK_BIT_TO_BOOL
    if s == NC_SINK_TO_MU:
        return NC_SINK_BIT_TO_MU
    if s == NC_SINK_FINITE_UNROLL:
        return NC_SINK_BIT_FINITE_UNROLL
    if s == NC_SINK_ORDINARY_EVICT:
        return NC_SINK_BIT_ORDINARY_EVICT
    return 0

fn nc_mask_has(mask: int, bit: int) -> int:
    if bit <= 0:
        return 0
    return (mask / bit) % 2

// S25 subtree combination:
//   * any UNKNOWN part keeps the whole subtree UNKNOWN;
//   * otherwise any Non-executable part (with no admissible alternative) makes
//     the whole Non-executable;
//   * only an all-executable subtree is executable.
fn nc_combine(parent: int, child: int) -> int:
    if parent == NC_STATUS_UNKNOWN || child == NC_STATUS_UNKNOWN:
        return NC_STATUS_UNKNOWN
    if parent == NC_STATUS_NON_EXECUTABLE || child == NC_STATUS_NON_EXECUTABLE:
        return NC_STATUS_NON_EXECUTABLE
    return NC_STATUS_EXECUTABLE

fn nc_class_authorization(c: int) -> int:
    if c == NC_CLASS_APPROXIMATION || c == NC_CLASS_DEGRADATION:
        return NC_AUTH_SCOPED
    if c == NC_CLASS_DELEGATION:
        return NC_AUTH_CONTRACT
    return NC_AUTH_NONE

// --- Candidate rules ---
//
// Applicability is structural (facts + S27 policy mask). Prerequisites
// (authorization/capability) decide eligibility. Evidence is always recorded as
// OPEN: a selected mapping owes a certificate to the validation face.

fn nc_non_causal_evidence(loop_sem: int, relation: int) -> int:
    if loop_sem == CLS_LOOP_FIXPT || relation == CLS_REL_MUTUAL:
        return 1
    return 0

fn nc_exact_applicable(dep: int, loop_sem: int, relation: int, knowledge: int, spec: int) -> int:
    if knowledge != CLS_KNOW_FULL:
        return 0
    if dep != CLS_DEP_DAG:
        return 0
    if relation != CLS_REL_NONMUTUAL && relation != CLS_REL_NA:
        return 0
    if spec >= 0 && special_allows(spec, NC_CLASS_EXACT) == 0:
        return 0
    return 1

fn nc_causalization_applicable(loop_sem: int, relation: int, knowledge: int, spec: int) -> int:
    if knowledge == CLS_KNOW_UNKNOWN:
        return 0
    if nc_non_causal_evidence(loop_sem, relation) == 0:
        return 0
    if spec >= 0 && special_allows(spec, NC_CLASS_CAUSALIZATION) == 0:
        return 0
    return 1

fn nc_approximation_applicable(loop_sem: int, relation: int, knowledge: int, spec: int) -> int:
    if knowledge == CLS_KNOW_UNKNOWN:
        return 0
    if nc_non_causal_evidence(loop_sem, relation) == 0:
        return 0
    if spec >= 0 && special_allows(spec, NC_CLASS_APPROXIMATION) == 0:
        return 0
    return 1

fn nc_degradation_applicable(loop_sem: int, relation: int, knowledge: int, spec: int) -> int:
    if knowledge == CLS_KNOW_UNKNOWN:
        return 0
    if nc_non_causal_evidence(loop_sem, relation) == 0:
        return 0
    if spec >= 0 && special_allows(spec, NC_CLASS_DEGRADATION) == 0:
        return 0
    return 1

fn nc_delegation_applicable(loop_sem: int, relation: int, knowledge: int, spec: int) -> int:
    if spec >= 0:
        return special_allows(spec, NC_CLASS_DELEGATION)
    return nc_non_causal_evidence(loop_sem, relation)

fn nc_candidate_auth_kind(c: int) -> int:
    if c == NC_CLASS_APPROXIMATION:
        return NC_AUTHK_APX
    if c == NC_CLASS_DEGRADATION:
        return NC_AUTHK_DEGRADATION
    return -1

fn nc_candidate_capability_requirement(c: int, spec: int) -> int:
    if spec >= 0:
        return NC_CAPREQ_SPECIAL_ONLY
    if c == NC_CLASS_DELEGATION:
        return NC_CAPREQ_REQUIRED
    return NC_CAPREQ_NONE

fn nc_special_evidence_bit(k: int) -> int:
    if k == NC_SPEC_ORACLE:
        return NC_EVQ_SPECIAL_EXCEPTION_CHANNEL
    if k == NC_SPEC_BSS:
        return NC_EVQ_SPECIAL_EXACT_ARITHMETIC
    if k == NC_SPEC_FUZZY:
        return NC_EVQ_SPECIAL_GRADED_IMPLICATION
    if k == NC_SPEC_NU:
        return NC_EVQ_SPECIAL_COINDUCTION
    if k == NC_SPEC_TRANSFINITE:
        return NC_EVQ_SPECIAL_LIMIT_BOUNDARY
    if k == NC_SPEC_UNRECOMPUTABLE:
        return NC_EVQ_SPECIAL_PRESERVE_STATE
    return 0

fn nc_candidate_evidence(c: int, spec: int) -> int:
    m: mut = NC_EVQ_NONE
    if c == NC_CLASS_EXACT:
        m = NC_EVQ_SEMANTICS_PRESERVATION
    else if c == NC_CLASS_CAUSALIZATION:
        m = NC_EVQ_OBSERVATION_EQUIVALENCE
    else if c == NC_CLASS_APPROXIMATION:
        m = NC_EVQ_ERROR_BOUND
    else if c == NC_CLASS_DEGRADATION:
        m = NC_EVQ_LOSS_DECLARATION
    else if c == NC_CLASS_DELEGATION:
        m = NC_EVQ_TRUST_BOUNDARY
    if spec >= 0:
        m = m + nc_special_evidence_bit(spec)
    return m

// `auth_ok` and `cap_ok` are 1 when the prerequisite is satisfied or not
// required. Exact/Causalization may be selected with an open obligation; the
// weaker classes need their explicit authorization, and Delegation needs a
// registered executor.
fn nc_candidate_eligible(c: int, applicable: int, auth_ok: int, cap_ok: int) -> int:
    if applicable == 0:
        return 0
    if c == NC_CLASS_EXACT || c == NC_CLASS_CAUSALIZATION:
        return cap_ok
    if c == NC_CLASS_APPROXIMATION || c == NC_CLASS_DEGRADATION:
        if auth_ok == 0:
            return 0
        return cap_ok
    if c == NC_CLASS_DELEGATION:
        return cap_ok
    return 0

// Preference order follows S25's "preserve first": Exact, Causalization,
// Approximation, Degradation, Delegation. Non-executable is a denial with no
// producer in this batch, so it is never selected here.
fn nc_select_from(e0: int, e1: int, e2: int, e3: int, e4: int) -> int:
    if e0 != 0:
        return NC_CLASS_EXACT
    if e1 != 0:
        return NC_CLASS_CAUSALIZATION
    if e2 != 0:
        return NC_CLASS_APPROXIMATION
    if e3 != 0:
        return NC_CLASS_DEGRADATION
    if e4 != 0:
        return NC_CLASS_DELEGATION
    return NC_CLASS_UNKNOWN

// --- Static policy table ---

fn nc_policy_count() -> int:
    return NC_CLASS_COUNT

fn nc_policy_row(i: int) -> MappingPolicy:
    if i == NC_CLASS_EXACT:
        return <mclass: NC_CLASS_EXACT, applies: NC_APL_STRUCTURAL_EXACT, evidence: NC_EVQ_SEMANTICS_PRESERVATION, authorization: NC_AUTH_NONE, capability: NC_CAPREQ_SPECIAL_ONLY, selection: NC_SEL_OPEN_OBLIGATION>
    if i == NC_CLASS_CAUSALIZATION:
        return <mclass: NC_CLASS_CAUSALIZATION, applies: NC_APL_NON_CAUSAL_EVIDENCE, evidence: NC_EVQ_OBSERVATION_EQUIVALENCE, authorization: NC_AUTH_NONE, capability: NC_CAPREQ_SPECIAL_ONLY, selection: NC_SEL_OPEN_OBLIGATION>
    if i == NC_CLASS_APPROXIMATION:
        return <mclass: NC_CLASS_APPROXIMATION, applies: NC_APL_NON_CAUSAL_EVIDENCE, evidence: NC_EVQ_ERROR_BOUND, authorization: NC_AUTH_SCOPED, capability: NC_CAPREQ_SPECIAL_ONLY, selection: NC_SEL_AUTHORIZED>
    if i == NC_CLASS_DEGRADATION:
        return <mclass: NC_CLASS_DEGRADATION, applies: NC_APL_NON_CAUSAL_EVIDENCE, evidence: NC_EVQ_LOSS_DECLARATION, authorization: NC_AUTH_SCOPED, capability: NC_CAPREQ_SPECIAL_ONLY, selection: NC_SEL_AUTHORIZED>
    if i == NC_CLASS_DELEGATION:
        return <mclass: NC_CLASS_DELEGATION, applies: NC_APL_DELEGATION_EVIDENCE, evidence: NC_EVQ_TRUST_BOUNDARY, authorization: NC_AUTH_CONTRACT, capability: NC_CAPREQ_REQUIRED, selection: NC_SEL_CAPABILITY>
    if i == NC_CLASS_NON_EXECUTABLE:
        return <mclass: NC_CLASS_NON_EXECUTABLE, applies: NC_APL_IMPOSSIBILITY_PROOF, evidence: NC_EVQ_IMPOSSIBILITY_PROOF, authorization: NC_AUTH_NONE, capability: NC_CAPREQ_NONE, selection: NC_SEL_NEVER_WITHOUT_PROOF>
    return <mclass: NC_CLASS_UNKNOWN, applies: NC_APL_DEFAULT, evidence: NC_EVQ_NONE, authorization: NC_AUTH_NONE, capability: NC_CAPREQ_NONE, selection: NC_SEL_DEFAULT>

// --- Special-semantics registry (S27) ---

fn special_kind_count() -> int:
    return NC_SPEC_KIND_COUNT

fn special_kind_name(k: int) -> string:
    if k == NC_SPEC_ORACLE:
        return "oracle"
    if k == NC_SPEC_BSS:
        return "bss"
    if k == NC_SPEC_FUZZY:
        return "fuzzy"
    if k == NC_SPEC_NU:
        return "nu"
    if k == NC_SPEC_TRANSFINITE:
        return "transfinite-loop"
    if k == NC_SPEC_UNRECOMPUTABLE:
        return "unrecomputable"
    return "none"

fn special_allowed_mask(k: int) -> int:
    if k == NC_SPEC_ORACLE:
        return NC_CLASS_BIT_EXACT + NC_CLASS_BIT_DELEGATION
    if k == NC_SPEC_BSS:
        return NC_CLASS_BIT_EXACT + NC_CLASS_BIT_APPROXIMATION + NC_CLASS_BIT_DELEGATION
    if k == NC_SPEC_FUZZY:
        return NC_CLASS_BIT_EXACT + NC_CLASS_BIT_APPROXIMATION + NC_CLASS_BIT_DELEGATION
    if k == NC_SPEC_NU:
        return NC_CLASS_BIT_EXACT + NC_CLASS_BIT_CAUSALIZATION
    if k == NC_SPEC_TRANSFINITE:
        return NC_CLASS_BIT_DELEGATION
    if k == NC_SPEC_UNRECOMPUTABLE:
        return NC_CLASS_BIT_EXACT
    return 0

fn special_obligation(k: int) -> int:
    if k == NC_SPEC_ORACLE:
        return NC_OBL_EXCEPTION_CHANNEL
    if k == NC_SPEC_BSS:
        return NC_OBL_EXACT_ARITHMETIC
    if k == NC_SPEC_FUZZY:
        return NC_OBL_GRADED_IMPLICATION
    if k == NC_SPEC_NU:
        return NC_OBL_COINDUCTION
    if k == NC_SPEC_TRANSFINITE:
        return NC_OBL_LIMIT_BOUNDARY
    if k == NC_SPEC_UNRECOMPUTABLE:
        return NC_OBL_PRESERVE_STATE
    return NC_OBL_NONE

fn special_forbidden_mask(k: int) -> int:
    if k == NC_SPEC_ORACLE:
        return NC_SINK_BIT_CLAIM_VERIFIED
    if k == NC_SPEC_BSS:
        return NC_SINK_BIT_TO_FLOAT
    if k == NC_SPEC_FUZZY:
        return NC_SINK_BIT_TO_BOOL
    if k == NC_SPEC_NU:
        return NC_SINK_BIT_TO_MU
    if k == NC_SPEC_TRANSFINITE:
        return NC_SINK_BIT_FINITE_UNROLL
    if k == NC_SPEC_UNRECOMPUTABLE:
        return NC_SINK_BIT_ORDINARY_EVICT
    return 0

fn special_forbids(k: int, sink: int) -> int:
    return nc_mask_has(special_forbidden_mask(k), nc_sink_bit(sink))

fn special_allows(k: int, mclass: int) -> int:
    return nc_mask_has(special_allowed_mask(k), nc_class_bit(mclass))

fn special_capability_flags() -> string:
    if g_nc_cap_count == 0:
        g_nc_cap = alloc(NC_SPEC_KIND_COUNT * 8)
        i: mut = 0
        loop:
            if i >= NC_SPEC_KIND_COUNT:
                break
            encodeField(g_nc_cap, i * 8, 0, littleEndianField(8))
            i = i + 1
        g_nc_cap_count = NC_SPEC_KIND_COUNT
    return g_nc_cap

fn special_capability_registered(k: int) -> int:
    if k < 0 || k >= NC_SPEC_KIND_COUNT:
        return 0
    return decodeField(special_capability_flags(), k * 8, signedLittleEndianField(8))

// Platform adapters call this when they can actually execute the semantics. A
// registration makes the status EXECUTABLE, never VERIFIED: the certificate
// obligation stays listed and unproved.
fn special_register_capability(k: int):
    if k < 0 || k >= NC_SPEC_KIND_COUNT:
        return
    encodeField(special_capability_flags(), k * 8, 1, littleEndianField(8))

fn special_reset_capabilities():
    i: mut = 0
    loop:
        if i >= NC_SPEC_KIND_COUNT:
            break
        encodeField(special_capability_flags(), i * 8, 0, littleEndianField(8))
        i = i + 1

fn special_status(k: int) -> int:
    if special_capability_registered(k) == 0:
        return NC_SPEC_STATUS_UNKNOWN
    return NC_SPEC_STATUS_EXECUTABLE_UNVERIFIED

fn special_semantics_entry(k: int) -> SpecialSemanticsEntry:
    return <
        kind: k
        capability: special_capability_registered(k)
        status: special_status(k)
        allowed_mask: special_allowed_mask(k)
        obligation: special_obligation(k)
        forbidden_mask: special_forbidden_mask(k)
    >

// --- Region -> special semantics binding ---

fn special_bind_region(r: int, k: int):
    if r < 0 || k < 0 || k >= NC_SPEC_KIND_COUNT:
        return
    nc_ensure_bind(r + 1)
    encodeField(g_nc_bind, r * 8, k, littleEndianField(8))

fn special_unbind_region(r: int):
    if r < 0 || r >= g_nc_bind_cap:
        return
    encodeField(g_nc_bind, r * 8, -1, littleEndianField(8))

fn special_region_kind(r: int) -> int:
    if r < 0 || r >= g_nc_bind_cap:
        return -1
    return decodeField(g_nc_bind, r * 8, signedLittleEndianField(8))

fn special_obligation_active(r: int) -> int:
    if special_region_kind(r) < 0:
        return 0
    return 1

// Instantiated obligation for a bound region (NC_OBL_NONE when unbound).
fn special_region_obligation(r: int) -> int:
    k := special_region_kind(r)
    if k < 0:
        return NC_OBL_NONE
    return special_obligation(k)

fn special_certificate_required(k: int) -> int:
    if k < 0 || k >= NC_SPEC_KIND_COUNT:
        return 0
    return 1

fn special_binding_count() -> int:
    n: mut = 0
    r: mut = 0
    loop:
        if r >= g_nc_bind_cap:
            break
        if decodeField(g_nc_bind, r * 8, signedLittleEndianField(8)) >= 0:
            n = n + 1
        r = r + 1
    return n

fn special_reset_region_bindings():
    r: mut = 0
    loop:
        if r >= g_nc_bind_cap:
            break
        encodeField(g_nc_bind, r * 8, -1, littleEndianField(8))
        r = r + 1

// --- Region-scoped authorization ---

fn nc_authorized(r: int, kind: int) -> int:
    if r < 0 || kind < 0 || kind >= NC_AUTHK_COUNT:
        return 0
    nc_ensure_auth(r + 1)
    return decodeField(g_nc_auth, (r * NC_AUTHK_COUNT + kind) * 8, signedLittleEndianField(8))

fn nc_authorize(r: int, kind: int):
    if r < 0 || kind < 0 || kind >= NC_AUTHK_COUNT:
        return
    nc_ensure_auth(r + 1)
    encodeField(g_nc_auth, (r * NC_AUTHK_COUNT + kind) * 8, 1, littleEndianField(8))

fn nc_reset_authorizations():
    i: mut = 0
    loop:
        if i >= g_nc_auth_cap * NC_AUTHK_COUNT:
            break
        encodeField(g_nc_auth, i * 8, 0, littleEndianField(8))
        i = i + 1

// --- External executor capability (Delegation on non-special regions) ---

fn nc_external_executor_registered() -> int:
    return g_nc_ext_cap

fn nc_register_external_executor():
    g_nc_ext_cap = 1

fn nc_reset_external_executor():
    g_nc_ext_cap = 0

// --- Derivation ---

fn nc_fingerprint(f: GraphRegionFacts) -> int:
    h: mut = 0
    h = (h * 131 + f.kind + 3) % 1000000007
    h = (h * 131 + f.node_start + 5) % 1000000007
    h = (h * 131 + f.node_end + 7) % 1000000007
    h = (h * 131 + f.parent + 11) % 1000000007
    h = (h * 131 + f.data_edges) % 1000000007
    h = (h * 131 + f.state_edges) % 1000000007
    h = (h * 131 + f.control_edges) % 1000000007
    h = (h * 131 + f.stores) % 1000000007
    h = (h * 131 + f.feedback_vars) % 1000000007
    h = (h * 131 + f.mutual_candidates) % 1000000007
    return h

fn nc_write_solution_space(si: int, f: GraphRegionFacts):
    base := si * ESZ_NC_SOL
    // M1 retains a count of candidate participants (feedback variables), not
    // their identities/types, and builds no constraint predicate node.
    candidates := f.feedback_vars
    constraints: mut = 0
    reason: mut = NC_SS_R_NO_CONSTRAINT_MODEL
    if f.kind < 0:
        reason = NC_SS_R_INVALID_REGION
    encodeField(g_nc_sol, base + NCS_P_REGION, si, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_OWNER_FUNC, f.owner_func, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_REGION_KIND, f.kind, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_NODE_START, f.node_start, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_NODE_END, f.node_end, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_PARENT, f.parent, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_FINGERPRINT, nc_fingerprint(f), littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_UNKNOWN_VALUES, candidates, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_TYPE_DOMAIN, NC_TD_UNKNOWN, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_CONSTRAINTS, constraints, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_SATISFACTION, NC_SAT_UNKNOWN, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_CARDINALITY, NC_CARD_UNKNOWN, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_ORDER, NC_ORD_UNKNOWN, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_COMPUTABILITY, NC_COMP_UNKNOWN, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_MATERIALIZABILITY, NC_MAT_UNKNOWN, littleEndianField(8))
    encodeField(g_nc_sol, base + NCS_P_PROPERTY_REASON, reason, littleEndianField(8))

// Highest-priority apx mode from the owning function's labels. Hard forms win;
// requiring and forbidding at the same time is a conflict, never silently
// resolved in favour of one side.
fn m4_fn_apx_mode(fnode: int) -> int:
    lbls := m4_fn_labels_node(fnode)
    if lbls < 0:
        return NC_APX_NONE
    lst := ast_a(lbls)
    n := v6_list_count(lst)
    req: mut = 0
    frb: mut = 0
    pref: mut = 0
    avoid: mut = 0
    j: mut = 0
    loop:
        if j >= n:
            break
        lbl := v6_list_at(lst, j)
        if streq(istr_get(ast_int_val(lbl)), "apx") != 0:
            if ast_a(lbl) != 0:
                if ast_b(lbl) != 0:
                    frb = 1
                else:
                    req = 1
            else:
                if ast_b(lbl) != 0:
                    avoid = 1
                else:
                    pref = 1
        j = j + 1
    if req != 0 && frb != 0:
        return NC_APX_CONFLICT
    if frb != 0:
        return NC_APX_FORBID
    if req != 0:
        return NC_APX_REQUIRE
    if avoid != 0:
        return NC_APX_AVOID
    if pref != 0:
        return NC_APX_PREFER
    return NC_APX_NONE

// Value/member `apx` tags are emitted as IR_APPROX at their declarations.
fn m4_count_region_apx_nodes(f: GraphRegionFacts) -> int:
    n: mut = 0
    i: mut = f.node_start
    loop:
        if i >= f.node_end:
            break
        if iri_op(i) == IR_APPROX:
            n = n + 1
        i = i + 1
    return n

fn m4_apx_state(si: int, f: GraphRegionFacts) -> ApxState:
    mode := m4_fn_apx_mode(m4_fnode_of_ir_func(f.owner_func))
    values := m4_count_region_apx_nodes(f)
    auth: mut = 0
    if mode == NC_APX_PREFER || mode == NC_APX_REQUIRE:
        auth = auth + 1
    if values > 0:
        auth = auth + 2
    return <mode, values, authorization: auth>

// Selection with the apx mode applied. REQUIRE forces Approximation (UNKNOWN
// when no Approx candidate exists); PREFER moves it ahead of Exact; FORBID
// removes it; AVOID keeps the normal Exact-first order.
fn nc_select_with_apx(mode: int, e0: int, e1: int, e2: int, e3: int, e4: int) -> int:
    if mode == NC_APX_CONFLICT:
        return NC_CLASS_UNKNOWN
    if mode == NC_APX_REQUIRE:
        if e2 != 0:
            return NC_CLASS_APPROXIMATION
        return NC_CLASS_UNKNOWN
    if mode == NC_APX_FORBID:
        return nc_select_from(e0, e1, 0, e3, e4)
    if mode == NC_APX_PREFER:
        if e2 != 0:
            return NC_CLASS_APPROXIMATION
        return nc_select_from(e0, e1, e2, e3, e4)
    return nc_select_from(e0, e1, e2, e3, e4)

// Applies/eligibility for one region. The capability flags are resolved here so
// the selection scan and the plan writer cannot disagree.
fn nc_plan_select(si: int, f: GraphRegionFacts) -> int:
    spec := special_region_kind(si)
    apx := m4_apx_state(si, f)
    cert := pc_certify_region(si, f.dep, f.loop_semantics, f.relation, f.feedback_vars)
    exact_app := nc_exact_applicable(f.dep, f.loop_semantics, f.relation, f.knowledge, spec)
    causal_app: mut = nc_causalization_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if cert.certified != 0:
        causal_app = 1
    approx_app: mut = nc_approximation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if apx.mode == NC_APX_FORBID || apx.mode == NC_APX_CONFLICT:
        approx_app = 0
    degrad_app := nc_degradation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    deleg_app: mut = nc_delegation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if cert.certified != 0 && cert.kind == PC_KIND_MUTUAL:
        deleg_app = 1

    // A bound special semantics needs its capability for every class.
    cap_special: mut = 1
    if spec >= 0:
        cap_special = special_capability_registered(spec)
    cap_external := nc_external_executor_registered()

    exact_ok := nc_candidate_eligible(NC_CLASS_EXACT, exact_app, 1, cap_special)
    causal_ok := nc_candidate_eligible(NC_CLASS_CAUSALIZATION, causal_app, 1, cap_special)
    approx_auth: mut = nc_authorized(si, NC_AUTHK_APX)
    if apx.mode == NC_APX_PREFER || apx.mode == NC_APX_REQUIRE:
        approx_auth = 1
    approx_ok := nc_candidate_eligible(NC_CLASS_APPROXIMATION, approx_app, approx_auth, cap_special)
    degrad_ok := nc_candidate_eligible(NC_CLASS_DEGRADATION, degrad_app, nc_authorized(si, NC_AUTHK_DEGRADATION), cap_special)
    deleg_cap: mut = cap_special
    if spec < 0:
        deleg_cap = cap_external
    deleg_ok := nc_candidate_eligible(NC_CLASS_DELEGATION, deleg_app, 1, deleg_cap)
    return nc_select_with_apx(apx.mode, exact_ok, causal_ok, approx_ok, degrad_ok, deleg_ok)

fn nc_plan_candidate_count(si: int, f: GraphRegionFacts) -> int:
    spec := special_region_kind(si)
    cert := pc_certify_region(si, f.dep, f.loop_semantics, f.relation, f.feedback_vars)
    n: mut = 0
    n = n + nc_exact_applicable(f.dep, f.loop_semantics, f.relation, f.knowledge, spec)
    n = n + nc_causalization_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if cert.certified != 0:
        n = n + 1
        if cert.kind == PC_KIND_MUTUAL:
            n = n + 1
    // Count structurally applicable candidates. A banned Approximation is
    // still listed by the candidate dump with eligible=0/apx_ban=1 so the ban
    // is observable; selection never uses it.
    n = n + nc_approximation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    n = n + nc_degradation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    n = n + nc_delegation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    return n

fn nc_plan_blocking(si: int, f: GraphRegionFacts) -> int:
    spec := special_region_kind(si)
    apx := m4_apx_state(si, f)
    if apx.mode == NC_APX_CONFLICT:
        return NC_BLOCK_APX_CONFLICT
    approx_app := nc_approximation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if apx.mode == NC_APX_REQUIRE && approx_app == 0:
        return NC_BLOCK_APX_REQUIRED_UNAVAILABLE
    if apx.mode == NC_APX_FORBID && approx_app != 0:
        // Only a forbidden Approximation left? Report the ban, not a generic
        // no-applicable.
        exact_app := nc_exact_applicable(f.dep, f.loop_semantics, f.relation, f.knowledge, spec)
        causal_app := nc_causalization_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
        if exact_app == 0 && causal_app == 0:
            return NC_BLOCK_APX_FORBIDDEN
    if spec >= 0 && special_capability_registered(spec) == 0:
        return NC_BLOCK_SPECIAL_CAPABILITY_MISSING
    if approx_app != 0 && nc_authorized(si, NC_AUTHK_APX) == 0:
        return NC_BLOCK_AUTHORIZATION_MISSING
    degrad_app := nc_degradation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if degrad_app != 0 && nc_authorized(si, NC_AUTHK_DEGRADATION) == 0:
        return NC_BLOCK_AUTHORIZATION_MISSING
    deleg_app := nc_delegation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if spec < 0 && deleg_app != 0 && nc_external_executor_registered() == 0:
        return NC_BLOCK_CAPABILITY_MISSING
    if f.knowledge != CLS_KNOW_FULL:
        return NC_BLOCK_CLASSIFICATION_PARTIAL
    return NC_BLOCK_NO_APPLICABLE

// --- Placement from executionDomain labels (§16.7) ---

fn m4_fi_of_fnode(fnode: int) -> int:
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

fn m4_fn_labels_node(fnode: int) -> int:
    fi := m4_fi_of_fnode(fnode)
    if fi < 0:
        return -1
    i: mut = 0
    loop:
        if i >= g_fn_label_count:
            return -1
        if decodeField(g_fn_labels, i * 16, signedLittleEndianField(8)) == fi:
            return decodeField(g_fn_labels, i * 16 + 8, signedLittleEndianField(8))
        i = i + 1
    return -1

fn m4_domain_in(arr: string, n: int, d: int) -> int:
    i: mut = 0
    loop:
        if i >= n:
            return 0
        if decodeField(arr, i * 8, signedLittleEndianField(8)) == d:
            return 1
        i = i + 1
    return 0

// Scan one V6_LABELS list into REQUIRE / FORBID / PREFER / AVOID arrays.
// Returns packed counts: req*1000000 + forbid*10000 + prefer*100 + avoid.
fn m4_scan_domain_labels(lbls: int, req: string, frb: string, pref: string, avoid: string) -> int:
    rn: mut = 0
    fn_: mut = 0
    pn: mut = 0
    an: mut = 0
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
            d := ed_label_domain_ni(lbl)
            if d >= 0:
                if ast_a(lbl) != 0:
                    if ast_b(lbl) != 0:
                        encodeField(frb, fn_ * 8, d, littleEndianField(8))
                        fn_ = fn_ + 1
                    else:
                        encodeField(req, rn * 8, d, littleEndianField(8))
                        rn = rn + 1
                else:
                    if ast_b(lbl) != 0:
                        encodeField(avoid, an * 8, d, littleEndianField(8))
                        an = an + 1
                    else:
                        encodeField(pref, pn * 8, d, littleEndianField(8))
                        pn = pn + 1
        j = j + 1
    return rn * 1000000 + fn_ * 10000 + pn * 100 + an

// Nearest annotated region (exact AST node match) walking SG parents.
// Returns a g_region_labels row or -1.
fn m4_region_label_node(si: int) -> int:
    cur: mut = si
    loop:
        if cur < 0:
            return -1
        node := sg_ast_node(cur)
        if node >= 0:
            r: mut = 0
            loop:
                if r >= state.regionLabels.regionLabelCount:
                    break
                if regionLabelNode(state, r) == node:
                    return r
                r = r + 1
        cur = decodeField(g_sgs, cur * ESZ_SG + OFF_SG_PARENT, signedLittleEndianField(8))
    return -1

fn m4_first_legal_domain(frb: string, frb_n: int) -> int:
    ed_registry_init()
    i: mut = 0
    loop:
        if i >= g_exec_domain_count:
            return -1
        d := decodeField(g_exec_domains, i * 8, signedLittleEndianField(8))
        if m4_domain_in(frb, frb_n, d) == 0:
            return d
        i = i + 1
    return -1

// Pure placement decision. Availability is passed in so the self-test can
// exercise missing domains without mutating the deployment registry.
fn m4_domain_target_backend_ok(d: int) -> int:
    if d < 0:
        return 0
    if streq(istr_get(d), "cpu") != 0:
        return 1
    // Without an explicit Core.toml domain/backend, a non-cpu requirement has
    // no known backend: it must stay UNKNOWN/migration, never PLACED.
    if g_exec_cfg_found == 0:
        return 0
    canon: mut = d
    i: mut = 0
    loop:
        if i >= sequenceCount(g_exec_domains):
            break
        if strlen(g_exec_domains[i].alias) > 0 && streq(g_exec_domains[i].alias, istr_get(d)) != 0:
            canon = g_exec_domains[i].name
            break
        i = i + 1
    i = 0
    loop:
        if i >= sequenceCount(g_exec_domains):
            return 0
        if g_exec_domains[i].name == canon:
            b := g_exec_domains[i].backend
            if strlen(b) > 0 && streq(b, "cpu") != 0:
                return 1
            return 0
        i = i + 1
    return 0

fn m4_place_decide(req_n: int, req_dom: int, frb: string, frb_n: int, pref_n: int, pref_dom: int, avoid_n: int, avoid_dom: int, req_avail: int, pref_avail: int, alt_dom: int, has_alt: int) -> PlacementResult:
    cpu := str_intern("cpu")
    domain: mut = cpu
    status: mut = NC_PLACE_PLACED
    migration: mut = 0
    authority: mut = NC_PLACE_AUTH_COMPILER
    capability: mut = 1
    reason: mut = NC_PLACE_R_AUTO_CPU
    if req_n > 0:
        domain = req_dom
        authority = NC_PLACE_AUTH_DEPLOYMENT
        if m4_domain_in(frb, frb_n, req_dom) != 0:
            status = NC_PLACE_NON_EXECUTABLE
            capability = 0
            reason = NC_PLACE_R_CONFLICT
        else if req_avail == 0:
            status = NC_PLACE_NON_EXECUTABLE
            capability = 0
            reason = NC_PLACE_R_REQUIRED_UNAVAILABLE
        else if req_dom == cpu:
            status = NC_PLACE_PLACED
            reason = NC_PLACE_R_REQUIRED_CPU
        else if m4_domain_target_backend_ok(req_dom) != 0:
            // Core.toml backend matches the target backend: the domain can be
            // placed without device code generation.
            status = NC_PLACE_PLACED
            migration = 0
            reason = NC_PLACE_R_BACKEND_MATCH
        else:
            status = NC_PLACE_UNKNOWN
            migration = 1
            reason = NC_PLACE_R_BACKEND_MISMATCH
    else if pref_n > 0:
        authority = NC_PLACE_AUTH_ADVISORY
        status = NC_PLACE_CANDIDATE
        reason = NC_PLACE_R_PREFER_CANDIDATE
        if pref_avail != 0 && m4_domain_in(frb, frb_n, pref_dom) == 0:
            domain = pref_dom
            migration = 1
            if pref_dom == cpu:
                migration = 0
        else:
            domain = cpu
            migration = 0
    else if avoid_n > 0:
        authority = NC_PLACE_AUTH_ADVISORY
        status = NC_PLACE_UNKNOWN
        reason = NC_PLACE_R_AVOID_ADVISORY
        domain = cpu
        migration = 0
    else:
        if m4_domain_in(frb, frb_n, cpu) != 0:
            if has_alt != 0:
                domain = alt_dom
                migration = 1
                status = NC_PLACE_UNKNOWN
                authority = NC_PLACE_AUTH_DEPLOYMENT
                reason = NC_PLACE_R_MIGRATION_UNIMPLEMENTED
            else:
                domain = -1
                status = NC_PLACE_NON_EXECUTABLE
                capability = 0
                reason = NC_PLACE_R_NO_LEGAL_DOMAIN
    return <
        domain: domain
        status: status
        migration_required: migration
        authority: authority
        capability: capability
        reason: reason
    >

fn m4_placement_compute(si: int, f: GraphRegionFacts) -> PlacementResult:
    ed_registry_init()
    cpu := str_intern("cpu")
    fnode := m4_fnode_of_ir_func(f.owner_func)
    flbls := m4_fn_labels_node(fnode)
    rrow := m4_region_label_node(si)
    rlbls: mut = -1
    if rrow >= 0:
        rlbls = regionLabelLabels(state, rrow)
    freq := alloc(32 * 8)
    ffrb := alloc(32 * 8)
    fpref := alloc(32 * 8)
    fav := alloc(32 * 8)
    rreq := alloc(32 * 8)
    rfrb := alloc(32 * 8)
    rpref := alloc(32 * 8)
    rav := alloc(32 * 8)
    fp := m4_scan_domain_labels(flbls, freq, ffrb, fpref, fav)
    rp: mut = 0
    if rlbls >= 0:
        rp = m4_scan_domain_labels(rlbls, rreq, rfrb, rpref, rav)
    f_req_n := fp / 1000000
    f_fr_n := (fp / 10000) % 100
    f_pref_n := (fp / 100) % 100
    f_av_n := fp % 100
    r_req_n := rp / 1000000
    r_fr_n := (rp / 10000) % 100
    r_pref_n := (rp / 100) % 100
    r_av_n := rp % 100
    // Nearest annotated region wins for REQUIRE/PREFER/AVOID; FORBID is a hard
    // inherited constraint and is unioned.
    req_n: mut = 0
    req_dom: mut = -1
    if r_req_n > 0:
        req_n = 1
        req_dom = decodeField(rreq, 0, signedLittleEndianField(8))
    else if f_req_n > 0:
        req_n = 1
        req_dom = decodeField(freq, 0, signedLittleEndianField(8))
    pref_n: mut = 0
    pref_dom: mut = -1
    if r_pref_n > 0:
        pref_n = 1
        pref_dom = decodeField(rpref, 0, signedLittleEndianField(8))
    else if f_pref_n > 0:
        pref_n = 1
        pref_dom = decodeField(fpref, 0, signedLittleEndianField(8))
    avoid_n: mut = 0
    avoid_dom: mut = -1
    if r_av_n > 0:
        avoid_n = 1
        avoid_dom = decodeField(rav, 0, signedLittleEndianField(8))
    else if f_av_n > 0:
        avoid_n = 1
        avoid_dom = decodeField(fav, 0, signedLittleEndianField(8))
    frb := alloc(64 * 8)
    frb_n: mut = 0
    i: mut = 0
    loop:
        if i >= f_fr_n:
            break
        encodeField(frb, frb_n * 8, decodeField(ffrb, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        frb_n = frb_n + 1
        i = i + 1
    i = 0
    loop:
        if i >= r_fr_n:
            break
        encodeField(frb, frb_n * 8, decodeField(rfrb, i * 8, signedLittleEndianField(8)), littleEndianField(8))
        frb_n = frb_n + 1
        i = i + 1
    req_avail: mut = 0
    if req_n > 0:
        req_avail = ed_has(req_dom)
    pref_avail: mut = 0
    if pref_n > 0:
        pref_avail = ed_has(pref_dom)
    alt := m4_first_legal_domain(frb, frb_n)
    has_alt: mut = 0
    if alt >= 0 && alt != cpu:
        has_alt = 1
    return m4_place_decide(req_n, req_dom, frb, frb_n, pref_n, pref_dom, avoid_n, avoid_dom, req_avail, pref_avail, alt, has_alt)

fn nc_write_plan(si: int, f: GraphRegionFacts):
    base := si * ESZ_NC_PLAN
    spec := special_region_kind(si)
    selected := nc_plan_select(si, f)
    encodeField(g_nc_plan, base + NCP_P_REGION, si, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_OWNER_FUNC, f.owner_func, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_REGION_KIND, f.kind, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_PARENT, f.parent, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_SPECIAL, spec, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_CANDIDATES, nc_plan_candidate_count(si, f), littleEndianField(8))
    pl := m4_placement_compute(si, f)
    encodeField(g_nc_plan, base + NCP_P_DOMAIN, pl.domain, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_PLACEMENT, pl.status, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_MIGRATION, pl.migration_required, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_PLACE_AUTH, pl.authority, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_PLACE_CAP, pl.capability, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_PLACE_REASON, pl.reason, littleEndianField(8))
    apx := m4_apx_state(si, f)
    encodeField(g_nc_plan, base + NCP_P_APX_MODE, apx.mode, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_APX_VALUES, apx.values, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_APX_AUTH, apx.authorization, littleEndianField(8))
    encodeField(g_nc_plan, base + NCP_P_APX_OVERRIDE, 0, littleEndianField(8))
    if apx.mode == NC_APX_AVOID && selected == NC_CLASS_APPROXIMATION:
        encodeField(g_nc_plan, base + NCP_P_APX_OVERRIDE, 1, littleEndianField(8))
    if selected != NC_CLASS_UNKNOWN:
        encodeField(g_nc_plan, base + NCP_P_CLASS, selected, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_PRESERVATION, nc_class_preservation(selected), littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_STRATEGY, nc_class_strategy(selected), littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_STATUS, nc_class_status(selected), littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_AUTHORIZATION, nc_class_authorization(selected), littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_EVIDENCE, nc_candidate_evidence(selected, spec), littleEndianField(8))
        // No verification-kernel hand-off exists in this batch: a selected
        // mapping always carries an OPEN obligation, never a discharged one.
        encodeField(g_nc_plan, base + NCP_P_EVIDENCE_STATE, NC_EVD_OPEN, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_BLOCKING, NC_BLOCK_NONE, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_AGGREGATE, nc_class_status(selected), littleEndianField(8))
    else:
        encodeField(g_nc_plan, base + NCP_P_CLASS, NC_CLASS_UNKNOWN, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_PRESERVATION, NC_PRES_NA, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_STRATEGY, NC_STRAT_NONE, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_STATUS, NC_STATUS_UNKNOWN, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_AUTHORIZATION, NC_AUTH_NONE, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_EVIDENCE, NC_EVQ_NONE, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_EVIDENCE_STATE, NC_EVD_NONE, littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_BLOCKING, nc_plan_blocking(si, f), littleEndianField(8))
        encodeField(g_nc_plan, base + NCP_P_AGGREGATE, NC_STATUS_UNKNOWN, littleEndianField(8))

fn noncausal_analyze():
    nc_grow_sol(g_sg_count)
    nc_grow_plan(g_sg_count)
    nc_ensure_bind(g_sg_count)
    nc_ensure_auth(g_sg_count)
    g_nc_sol_count = g_sg_count
    g_nc_plan_count = g_sg_count
    si: mut = 0
    loop:
        if si >= g_sg_count:
            break
        f := classification_region_facts(si)
        nc_write_solution_space(si, f)
        nc_write_plan(si, f)
        si = si + 1
    // Tree aggregation. sg_push appends children after their parent, so one
    // reverse sweep combines every child into its ancestor. A parent can hold
    // children of different classes; only the aggregate status is combined.
    si = g_nc_plan_count - 1
    loop:
        if si < 0:
            break
        p := decodeField(g_nc_plan, si * ESZ_NC_PLAN + NCP_P_PARENT, signedLittleEndianField(8))
        if p >= 0 && p < g_nc_plan_count:
            pa := decodeField(g_nc_plan, p * ESZ_NC_PLAN + NCP_P_AGGREGATE, signedLittleEndianField(8))
            ca := decodeField(g_nc_plan, si * ESZ_NC_PLAN + NCP_P_AGGREGATE, signedLittleEndianField(8))
            encodeField(g_nc_plan, p * ESZ_NC_PLAN + NCP_P_AGGREGATE, nc_combine(pa, ca), littleEndianField(8))
        si = si - 1

// --- Names ---

fn nc_class_name(c: int) -> string:
    if c == NC_CLASS_EXACT:
        return "Exact"
    if c == NC_CLASS_CAUSALIZATION:
        return "Causalization"
    if c == NC_CLASS_APPROXIMATION:
        return "Approximation"
    if c == NC_CLASS_DEGRADATION:
        return "Degradation"
    if c == NC_CLASS_DELEGATION:
        return "Delegation"
    if c == NC_CLASS_NON_EXECUTABLE:
        return "Non-executable"
    return "UNKNOWN"

fn nc_class_preservation(c: int) -> int:
    if c == NC_CLASS_EXACT || c == NC_CLASS_CAUSALIZATION:
        return NC_PRES_PRESERVE
    if c == NC_CLASS_APPROXIMATION || c == NC_CLASS_DEGRADATION:
        return NC_PRES_WEAKEN
    if c == NC_CLASS_DELEGATION:
        return NC_PRES_DELEGATED
    return NC_PRES_NA

fn nc_class_strategy(c: int) -> int:
    if c == NC_CLASS_EXACT:
        return NC_STRAT_DIRECT
    if c == NC_CLASS_CAUSALIZATION:
        return NC_STRAT_CAUSALIZATION
    if c == NC_CLASS_APPROXIMATION:
        return NC_STRAT_APPROXIMATION
    if c == NC_CLASS_DEGRADATION:
        return NC_STRAT_DEGRADATION
    if c == NC_CLASS_DELEGATION:
        return NC_STRAT_DELEGATION
    return NC_STRAT_NONE

fn nc_class_status(c: int) -> int:
    if c == NC_CLASS_NON_EXECUTABLE:
        return NC_STATUS_NON_EXECUTABLE
    if c == NC_CLASS_UNKNOWN:
        return NC_STATUS_UNKNOWN
    return NC_STATUS_EXECUTABLE

fn nc_preservation_name(v: int) -> string:
    if v == NC_PRES_PRESERVE:
        return "PRESERVE"
    if v == NC_PRES_WEAKEN:
        return "WEAKEN"
    if v == NC_PRES_DELEGATED:
        return "DELEGATED"
    return "N/A"

fn nc_strategy_name(v: int) -> string:
    if v == NC_STRAT_DIRECT:
        return "DIRECT"
    if v == NC_STRAT_CAUSALIZATION:
        return "CAUSALIZATION"
    if v == NC_STRAT_APPROXIMATION:
        return "APPROXIMATION"
    if v == NC_STRAT_DEGRADATION:
        return "DEGRADATION"
    if v == NC_STRAT_DELEGATION:
        return "DELEGATION"
    return "NONE"

fn nc_status_name(v: int) -> string:
    if v == NC_STATUS_EXECUTABLE:
        return "EXECUTABLE"
    if v == NC_STATUS_NON_EXECUTABLE:
        return "NON-EXECUTABLE"
    return "UNKNOWN"

fn nc_auth_name(v: int) -> string:
    if v == NC_AUTH_SCOPED:
        return "SCOPED"
    if v == NC_AUTH_CONTRACT:
        return "CONTRACT"
    return "NONE"

fn nc_append_name(s: string, part: string) -> string:
    if strlen(s) == 0:
        return part
    return s + "|" + part

fn nc_evidence_name(v: int) -> string:
    s: mut = ""
    if nc_mask_has(v, NC_EVQ_SEMANTICS_PRESERVATION) != 0:
        s = nc_append_name(s, "semantics-preservation")
    if nc_mask_has(v, NC_EVQ_OBSERVATION_EQUIVALENCE) != 0:
        s = nc_append_name(s, "observation-equivalence")
    if nc_mask_has(v, NC_EVQ_ERROR_BOUND) != 0:
        s = nc_append_name(s, "error-bound")
    if nc_mask_has(v, NC_EVQ_LOSS_DECLARATION) != 0:
        s = nc_append_name(s, "loss-declaration")
    if nc_mask_has(v, NC_EVQ_TRUST_BOUNDARY) != 0:
        s = nc_append_name(s, "trust-boundary")
    if nc_mask_has(v, NC_EVQ_IMPOSSIBILITY_PROOF) != 0:
        s = nc_append_name(s, "impossibility-proof")
    if nc_mask_has(v, NC_EVQ_SPECIAL_EXCEPTION_CHANNEL) != 0:
        s = nc_append_name(s, "exception-channel")
    if nc_mask_has(v, NC_EVQ_SPECIAL_EXACT_ARITHMETIC) != 0:
        s = nc_append_name(s, "exact-arithmetic")
    if nc_mask_has(v, NC_EVQ_SPECIAL_GRADED_IMPLICATION) != 0:
        s = nc_append_name(s, "graded-implication")
    if nc_mask_has(v, NC_EVQ_SPECIAL_COINDUCTION) != 0:
        s = nc_append_name(s, "coinduction")
    if nc_mask_has(v, NC_EVQ_SPECIAL_LIMIT_BOUNDARY) != 0:
        s = nc_append_name(s, "limit-boundary")
    if nc_mask_has(v, NC_EVQ_SPECIAL_PRESERVE_STATE) != 0:
        s = nc_append_name(s, "preserve-required-state")
    if strlen(s) == 0:
        s = "none"
    return s

fn nc_evidence_state_name(v: int) -> string:
    if v == NC_EVD_OPEN:
        return "open"
    if v == NC_EVD_DISCHARGED:
        return "discharged"
    if v == NC_EVD_FAILED:
        return "failed"
    return "none"

fn nc_apx_mode_name(v: int) -> string:
    if v == NC_APX_PREFER:
        return "prefer"
    if v == NC_APX_REQUIRE:
        return "require"
    if v == NC_APX_AVOID:
        return "avoid"
    if v == NC_APX_FORBID:
        return "forbid"
    if v == NC_APX_CONFLICT:
        return "conflict"
    return "none"

fn nc_apx_auth_name(v: int) -> string:
    if v == 3:
        return "function+value"
    if v == 1:
        return "function"
    if v == 2:
        return "value"
    return "none"

fn nc_blocking_name(v: int) -> string:
    if v == NC_BLOCK_NONE:
        return "none"
    if v == NC_BLOCK_CLASSIFICATION_PARTIAL:
        return "classification-partial"
    if v == NC_BLOCK_AUTHORIZATION_MISSING:
        return "authorization-missing"
    if v == NC_BLOCK_CAPABILITY_MISSING:
        return "capability-missing"
    if v == NC_BLOCK_SPECIAL_CAPABILITY_MISSING:
        return "special-capability-missing"
    if v == NC_BLOCK_APX_REQUIRED_UNAVAILABLE:
        return "apx-required-unavailable"
    if v == NC_BLOCK_APX_FORBIDDEN:
        return "apx-forbidden"
    if v == NC_BLOCK_APX_CONFLICT:
        return "apx-conflict"
    return "no-applicable"

fn nc_applies_name(v: int) -> string:
    if v == NC_APL_STRUCTURAL_EXACT:
        return "structural-exact"
    if v == NC_APL_NON_CAUSAL_EVIDENCE:
        return "non-causal-evidence"
    if v == NC_APL_DELEGATION_EVIDENCE:
        return "non-causal-or-special"
    if v == NC_APL_IMPOSSIBILITY_PROOF:
        return "impossibility-proof"
    return "default"

fn nc_capreq_name(v: int) -> string:
    if v == NC_CAPREQ_SPECIAL_ONLY:
        return "special-when-bound"
    if v == NC_CAPREQ_REQUIRED:
        return "required"
    return "none"

fn nc_selection_name(v: int) -> string:
    if v == NC_SEL_OPEN_OBLIGATION:
        return "open-obligation"
    if v == NC_SEL_AUTHORIZED:
        return "authorized"
    if v == NC_SEL_CAPABILITY:
        return "capability"
    if v == NC_SEL_NEVER_WITHOUT_PROOF:
        return "never-without-proof"
    return "default"

fn nc_placement_name(v: int) -> string:
    if v == NC_PLACE_PLACED:
        return "PLACED"
    if v == NC_PLACE_CANDIDATE:
        return "CANDIDATE"
    if v == NC_PLACE_NON_EXECUTABLE:
        return "NON-EXECUTABLE"
    return "UNKNOWN"

fn nc_place_auth_name(v: int) -> string:
    if v == NC_PLACE_AUTH_COMPILER:
        return "compiler"
    if v == NC_PLACE_AUTH_DEPLOYMENT:
        return "deployment"
    if v == NC_PLACE_AUTH_ADVISORY:
        return "advisory"
    return "none"

fn nc_place_reason_name(v: int) -> string:
    if v == NC_PLACE_R_REQUIRED_CPU:
        return "required-cpu"
    if v == NC_PLACE_R_MIGRATION_UNIMPLEMENTED:
        return "migration-unimplemented"
    if v == NC_PLACE_R_PREFER_CANDIDATE:
        return "prefer-candidate"
    if v == NC_PLACE_R_AVOID_ADVISORY:
        return "avoid-advisory"
    if v == NC_PLACE_R_REQUIRED_UNAVAILABLE:
        return "required-unavailable"
    if v == NC_PLACE_R_NO_LEGAL_DOMAIN:
        return "no-legal-domain"
    if v == NC_PLACE_R_CONFLICT:
        return "conflict"
    if v == NC_PLACE_R_BACKEND_MATCH:
        return "backend-match"
    if v == NC_PLACE_R_BACKEND_MISMATCH:
        return "backend-mismatch"
    return "auto-cpu"

fn nc_domain_name(d: int) -> string:
    if d < 0:
        return "auto"
    return istr_get(d)

fn nc_type_domain_name(v: int) -> string:
    if v == NC_TD_PARTIAL:
        return "PARTIAL"
    if v == NC_TD_TYPED:
        return "TYPED"
    return "UNKNOWN"

fn nc_satisfaction_name(v: int) -> string:
    if v == NC_SAT_ASSERTED:
        return "ASSERTED"
    if v == NC_SAT_NA:
        return "N/A"
    return "UNKNOWN"

fn nc_cardinality_name(v: int) -> string:
    if v == NC_CARD_EMPTY:
        return "EMPTY"
    if v == NC_CARD_UNIQUE:
        return "UNIQUE"
    if v == NC_CARD_MULTI:
        return "MULTI"
    if v == NC_CARD_CONTINUUM:
        return "CONTINUUM"
    return "UNKNOWN"

fn nc_order_name(v: int) -> string:
    if v == NC_ORD_NONE:
        return "NONE"
    if v == NC_ORD_PARTIAL:
        return "PARTIAL"
    if v == NC_ORD_LATTICE:
        return "LATTICE"
    return "UNKNOWN"

fn nc_computability_name(v: int) -> string:
    if v == NC_COMP_COMPUTABLE:
        return "COMPUTABLE"
    if v == NC_COMP_UNCOMPUTABLE:
        return "UNCOMPUTABLE"
    if v == NC_COMP_UNDECIDABLE:
        return "UNDECIDABLE"
    return "UNKNOWN"

fn nc_materializability_name(v: int) -> string:
    if v == NC_MAT_MATERIALIZABLE:
        return "MATERIALIZABLE"
    if v == NC_MAT_NOT_MATERIALIZABLE:
        return "NOT-MATERIALIZABLE"
    return "UNKNOWN"

fn nc_property_reason_name(v: int) -> string:
    if v == NC_SS_R_INVALID_REGION:
        return "invalid-region"
    return "no-constraint-model"

fn nc_special_status_name(v: int) -> string:
    if v == NC_SPEC_STATUS_NON_EXECUTABLE:
        return "NON-EXECUTABLE"
    if v == NC_SPEC_STATUS_EXECUTABLE_UNVERIFIED:
        return "EXECUTABLE-UNVERIFIED"
    return "UNKNOWN"

fn nc_obligation_name(v: int) -> string:
    if v == NC_OBL_EXCEPTION_CHANNEL:
        return "exception-channel"
    if v == NC_OBL_EXACT_ARITHMETIC:
        return "exact-arithmetic"
    if v == NC_OBL_GRADED_IMPLICATION:
        return "graded-implication"
    if v == NC_OBL_COINDUCTION:
        return "coinduction-observation-equivalence"
    if v == NC_OBL_LIMIT_BOUNDARY:
        return "limit-boundary"
    if v == NC_OBL_PRESERVE_STATE:
        return "preserve-required-state"
    return "none"

fn nc_sink_name(s: int) -> string:
    if s == NC_SINK_CLAIM_VERIFIED:
        return "claim-verified"
    if s == NC_SINK_TO_FLOAT:
        return "to-float"
    if s == NC_SINK_TO_BOOL:
        return "to-bool"
    if s == NC_SINK_TO_MU:
        return "to-mu"
    if s == NC_SINK_FINITE_UNROLL:
        return "finite-unroll"
    if s == NC_SINK_ORDINARY_EVICT:
        return "ordinary-evict"
    return "unknown-sink"

fn nc_class_mask_name(mask: int) -> string:
    s: mut = ""
    c: mut = 0
    loop:
        if c >= NC_CLASS_COUNT:
            break
        if nc_mask_has(mask, nc_class_bit(c)) != 0:
            if strlen(s) > 0:
                s = s + "|"
            s = s + nc_class_name(c)
        c = c + 1
    if strlen(s) == 0:
        s = "none"
    return s

fn nc_sink_mask_name(mask: int) -> string:
    s: mut = ""
    k: mut = 0
    loop:
        if k >= NC_SINK_COUNT:
            break
        if nc_mask_has(mask, nc_sink_bit(k)) != 0:
            if strlen(s) > 0:
                s = s + "|"
            s = s + nc_sink_name(k)
        k = k + 1
    if strlen(s) == 0:
        s = "none"
    return s

// --- Self-checks ---

fn nc_check(name: string, cond: bool):
    g_nc_test_count = g_nc_test_count + 1
    dump_buf_append("[m4-selftest] check=")
    dump_buf_append(name)
    if cond:
        g_nc_test_pass = g_nc_test_pass + 1
        dump_buf_append(" pass=1\n")
    else:
        g_nc_test_fail = g_nc_test_fail + 1
        dump_buf_append(" pass=0\n")

fn nc_classes_distinct() -> int:
    a: mut = 0
    b: mut = 0
    loop:
        if a >= NC_CLASS_COUNT:
            break
        b = a + 1
        loop:
            if b >= NC_CLASS_COUNT:
                break
            if nc_class_bit(a) == nc_class_bit(b):
                return 0
            b = b + 1
        a = a + 1
    return 1

fn nc_class_names_distinct() -> int:
    a: mut = 0
    b: mut = 0
    loop:
        if a >= NC_CLASS_COUNT:
            break
        if strlen(nc_class_name(a)) == 0:
            return 0
        b = a + 1
        loop:
            if b >= NC_CLASS_COUNT:
                break
            if streq(nc_class_name(a), nc_class_name(b)) != 0:
                return 0
            b = b + 1
        a = a + 1
    return 1

fn nc_expected_preservation(c: int) -> int:
    if c == NC_CLASS_EXACT || c == NC_CLASS_CAUSALIZATION:
        return NC_PRES_PRESERVE
    if c == NC_CLASS_APPROXIMATION || c == NC_CLASS_DEGRADATION:
        return NC_PRES_WEAKEN
    if c == NC_CLASS_DELEGATION:
        return NC_PRES_DELEGATED
    return NC_PRES_NA

fn nc_expected_strategy(c: int) -> int:
    if c == NC_CLASS_EXACT:
        return NC_STRAT_DIRECT
    if c == NC_CLASS_CAUSALIZATION:
        return NC_STRAT_CAUSALIZATION
    if c == NC_CLASS_APPROXIMATION:
        return NC_STRAT_APPROXIMATION
    if c == NC_CLASS_DEGRADATION:
        return NC_STRAT_DEGRADATION
    if c == NC_CLASS_DELEGATION:
        return NC_STRAT_DELEGATION
    return NC_STRAT_NONE

fn nc_expected_status(c: int) -> int:
    if c == NC_CLASS_NON_EXECUTABLE:
        return NC_STATUS_NON_EXECUTABLE
    if c == NC_CLASS_UNKNOWN:
        return NC_STATUS_UNKNOWN
    return NC_STATUS_EXECUTABLE

fn nc_class_components_match() -> int:
    c: mut = 0
    loop:
        if c >= NC_CLASS_COUNT:
            break
        if nc_class_preservation(c) != nc_expected_preservation(c):
            return 0
        if nc_class_strategy(c) != nc_expected_strategy(c):
            return 0
        if nc_class_status(c) != nc_expected_status(c):
            return 0
        c = c + 1
    return 1

fn nc_all_special_unregistered_unknown() -> int:
    k: mut = 0
    loop:
        if k >= NC_SPEC_KIND_COUNT:
            break
        if special_capability_registered(k) != 0:
            return 0
        if special_status(k) != NC_SPEC_STATUS_UNKNOWN:
            return 0
        k = k + 1
    return 1

fn nc_solution_no_fabricated_property() -> int:
    si: mut = 0
    loop:
        if si >= g_nc_sol_count:
            break
        base := si * ESZ_NC_SOL
        if decodeField(g_nc_sol, base + NCS_P_TYPE_DOMAIN, signedLittleEndianField(8)) != NC_TD_UNKNOWN:
            return 0
        if decodeField(g_nc_sol, base + NCS_P_SATISFACTION, signedLittleEndianField(8)) != NC_SAT_UNKNOWN:
            return 0
        if decodeField(g_nc_sol, base + NCS_P_CARDINALITY, signedLittleEndianField(8)) != NC_CARD_UNKNOWN:
            return 0
        if decodeField(g_nc_sol, base + NCS_P_ORDER, signedLittleEndianField(8)) != NC_ORD_UNKNOWN:
            return 0
        if decodeField(g_nc_sol, base + NCS_P_COMPUTABILITY, signedLittleEndianField(8)) != NC_COMP_UNKNOWN:
            return 0
        if decodeField(g_nc_sol, base + NCS_P_MATERIALIZABILITY, signedLittleEndianField(8)) != NC_MAT_UNKNOWN:
            return 0
        si = si + 1
    return 1

// No plan node may claim a discharged obligation or a Non-executable result in
// this batch: there is no kernel hand-off and no impossibility-proof producer.
fn nc_plan_no_verified() -> int:
    si: mut = 0
    loop:
        if si >= g_nc_plan_count:
            break
        base := si * ESZ_NC_PLAN
        st := decodeField(g_nc_plan, base + NCP_P_EVIDENCE_STATE, signedLittleEndianField(8))
        if st == NC_EVD_DISCHARGED:
            return 0
        if st == NC_EVD_FAILED:
            return 0
        if decodeField(g_nc_plan, base + NCP_P_CLASS, signedLittleEndianField(8)) == NC_CLASS_NON_EXECUTABLE:
            return 0
        if decodeField(g_nc_plan, base + NCP_P_STATUS, signedLittleEndianField(8)) == NC_STATUS_NON_EXECUTABLE:
            return 0
        si = si + 1
    return 1

// Every selected class must be the result of the same selection rule, and every
// selected node must have at least one structurally applicable candidate.
fn nc_plan_selected_admissible() -> int:
    si: mut = 0
    loop:
        if si >= g_nc_plan_count:
            break
        base := si * ESZ_NC_PLAN
        c := decodeField(g_nc_plan, base + NCP_P_CLASS, signedLittleEndianField(8))
        if c != NC_CLASS_UNKNOWN:
            f := classification_region_facts(si)
            if nc_plan_select(si, f) != c:
                return 0
            if decodeField(g_nc_plan, base + NCP_P_CANDIDATES, signedLittleEndianField(8)) <= 0:
                return 0
            if decodeField(g_nc_plan, base + NCP_P_EVIDENCE, signedLittleEndianField(8)) == NC_EVQ_NONE:
                return 0
            if decodeField(g_nc_plan, base + NCP_P_EVIDENCE_STATE, signedLittleEndianField(8)) != NC_EVD_OPEN:
                return 0
        si = si + 1
    return 1

fn nc_expected_aggregate(si: int) -> int:
    v: mut = decodeField(g_nc_plan, si * ESZ_NC_PLAN + NCP_P_STATUS, signedLittleEndianField(8))
    c: mut = 0
    loop:
        if c >= g_nc_plan_count:
            break
        cb := c * ESZ_NC_PLAN
        if decodeField(g_nc_plan, cb + NCP_P_PARENT, signedLittleEndianField(8)) == si:
            v = nc_combine(v, decodeField(g_nc_plan, cb + NCP_P_AGGREGATE, signedLittleEndianField(8)))
        c = c + 1
    return v

fn nc_plan_aggregate_consistent() -> int:
    si: mut = 0
    loop:
        if si >= g_nc_plan_count:
            break
        stored := decodeField(g_nc_plan, si * ESZ_NC_PLAN + NCP_P_AGGREGATE, signedLittleEndianField(8))
        if stored != nc_expected_aggregate(si):
            return 0
        si = si + 1
    return 1

// Synthetic facts for rule-level self-checks. The selector is exercised for the
// classes that real M1 input cannot reach yet (FIXPT/MUTUAL are never emitted by
// the classifier), without claiming that such a region exists.
fn nc_synth_facts(dep: int, loop_sem: int, relation: int, knowledge: int) -> GraphRegionFacts:
    return <
        region: 0
        owner_func: 0
        kind: SG_FUNC
        node_start: 0
        node_end: 1
        parent: -1
        dep: dep
        loop_semantics: loop_sem
        relation: relation
        knowledge: knowledge
        data_edges: 1
        state_edges: 0
        control_edges: 0
        stores: 0
        feedback_vars: 0
        mutual_candidates: 0
        control_back_edges: 0
    >

fn nc_reset_demo_state():
    nc_reset_authorizations()
    nc_reset_external_executor()
    special_reset_capabilities()
    special_reset_region_bindings()

fn nc_select_demo_clean() -> int:
    nc_reset_demo_state()
    f := nc_synth_facts(CLS_DEP_DAG, CLS_LOOP_NA, CLS_REL_NONMUTUAL, CLS_KNOW_FULL)
    if nc_plan_select(0, f) == NC_CLASS_EXACT:
        return 1
    return 0

fn nc_select_demo_causal() -> int:
    nc_reset_demo_state()
    f := nc_synth_facts(CLS_DEP_CYCLIC, CLS_LOOP_FIXPT, CLS_REL_MUTUAL, CLS_KNOW_FULL)
    if nc_plan_select(0, f) == NC_CLASS_CAUSALIZATION:
        return 1
    return 0

fn nc_select_demo_partial() -> int:
    nc_reset_demo_state()
    f := nc_synth_facts(CLS_DEP_DAG, CLS_LOOP_NA, CLS_REL_UNKNOWN, CLS_KNOW_PARTIAL)
    if nc_plan_select(0, f) == NC_CLASS_UNKNOWN:
        return 1
    return 0

// BSS + FIXPT: without an approximation authorization the region delegates to
// the exact service; with one, the preferred Approximation is selected. The
// special capability is registered in both cases; the evidence stays open.
fn nc_select_demo_bss_delegate() -> int:
    nc_reset_demo_state()
    special_bind_region(0, NC_SPEC_BSS)
    special_register_capability(NC_SPEC_BSS)
    f := nc_synth_facts(CLS_DEP_CYCLIC, CLS_LOOP_FIXPT, CLS_REL_MUTUAL, CLS_KNOW_FULL)
    r := nc_plan_select(0, f)
    nc_reset_demo_state()
    if r == NC_CLASS_DELEGATION:
        return 1
    return 0

fn nc_select_demo_bss_approx() -> int:
    nc_reset_demo_state()
    special_bind_region(0, NC_SPEC_BSS)
    special_register_capability(NC_SPEC_BSS)
    nc_authorize(0, NC_AUTHK_APX)
    f := nc_synth_facts(CLS_DEP_CYCLIC, CLS_LOOP_FIXPT, CLS_REL_MUTUAL, CLS_KNOW_FULL)
    r := nc_plan_select(0, f)
    nc_reset_demo_state()
    if r == NC_CLASS_APPROXIMATION:
        return 1
    return 0

// Transfinite loop only admits Delegation, so it selects Delegation once the
// capability is registered.
fn nc_select_demo_transfinite() -> int:
    nc_reset_demo_state()
    special_bind_region(0, NC_SPEC_TRANSFINITE)
    special_register_capability(NC_SPEC_TRANSFINITE)
    f := nc_synth_facts(CLS_DEP_CYCLIC, CLS_LOOP_FIXPT, CLS_REL_MUTUAL, CLS_KNOW_FULL)
    r := nc_plan_select(0, f)
    nc_reset_demo_state()
    if r == NC_CLASS_DELEGATION:
        return 1
    return 0

fn nc_bind_obligation_code() -> int:
    special_reset_region_bindings()
    special_bind_region(0, NC_SPEC_TRANSFINITE)
    if special_obligation_active(0) == 0:
        special_reset_region_bindings()
        return 0
    if special_region_obligation(0) != NC_OBL_LIMIT_BOUNDARY:
        special_reset_region_bindings()
        return 0
    if special_certificate_required(NC_SPEC_TRANSFINITE) == 0:
        special_reset_region_bindings()
        return 0
    special_reset_region_bindings()
    if special_region_obligation(0) != NC_OBL_NONE:
        return 0
    return 1

fn nc_demo_frb(d: int) -> string:
    a := alloc(16)
    encodeField(a, 0, d, littleEndianField(8))
    return a

fn nc_placement_default() -> int:
    p := m4_place_decide(0, -1, "", 0, 0, -1, 0, -1, 0, 0, -1, 0)
    cpu := str_intern("cpu")
    if p.status == NC_PLACE_PLACED && p.domain == cpu && p.authority == NC_PLACE_AUTH_COMPILER && p.capability == 1 && p.migration_required == 0 && p.reason == NC_PLACE_R_AUTO_CPU:
        return 1
    return 0

fn nc_placement_require_cpu() -> int:
    cpu := str_intern("cpu")
    p := m4_place_decide(1, cpu, "", 0, 0, -1, 0, -1, 1, 0, -1, 0)
    if p.status == NC_PLACE_PLACED && p.domain == cpu && p.authority == NC_PLACE_AUTH_DEPLOYMENT && p.reason == NC_PLACE_R_REQUIRED_CPU && p.migration_required == 0:
        return 1
    return 0

fn nc_placement_require_remote() -> int:
    gpu := str_intern("gpu")
    p := m4_place_decide(1, gpu, "", 0, 0, -1, 0, -1, 1, 0, -1, 0)
    if p.status == NC_PLACE_UNKNOWN && p.domain == gpu && p.migration_required == 1 && p.capability == 1 && (p.reason == NC_PLACE_R_MIGRATION_UNIMPLEMENTED || p.reason == NC_PLACE_R_BACKEND_MISMATCH):
        return 1
    return 0

fn nc_placement_require_missing() -> int:
    gpu := str_intern("gpu")
    p := m4_place_decide(1, gpu, "", 0, 0, -1, 0, -1, 0, 0, -1, 0)
    if p.status == NC_PLACE_NON_EXECUTABLE && p.capability == 0 && p.reason == NC_PLACE_R_REQUIRED_UNAVAILABLE:
        return 1
    return 0

fn nc_placement_prefer() -> int:
    gpu := str_intern("gpu")
    p := m4_place_decide(0, -1, "", 0, 1, gpu, 0, -1, 0, 1, -1, 0)
    if p.status == NC_PLACE_CANDIDATE && p.domain == gpu && p.migration_required == 1 && p.authority == NC_PLACE_AUTH_ADVISORY:
        return 1
    return 0

fn nc_placement_prefer_fallback() -> int:
    gpu := str_intern("gpu")
    cpu := str_intern("cpu")
    p := m4_place_decide(0, -1, "", 0, 1, gpu, 0, -1, 0, 0, -1, 0)
    if p.status == NC_PLACE_CANDIDATE && p.domain == cpu && p.migration_required == 0:
        return 1
    return 0

fn nc_placement_avoid() -> int:
    gpu := str_intern("gpu")
    p := m4_place_decide(0, -1, "", 0, 0, -1, 1, gpu, 0, 0, -1, 0)
    if p.status == NC_PLACE_UNKNOWN && p.authority == NC_PLACE_AUTH_ADVISORY && p.reason == NC_PLACE_R_AVOID_ADVISORY:
        return 1
    return 0

fn nc_placement_forbid_cpu_alt() -> int:
    cpu := str_intern("cpu")
    gpu := str_intern("gpu")
    p := m4_place_decide(0, -1, nc_demo_frb(cpu), 1, 0, -1, 0, -1, 0, 0, gpu, 1)
    if p.status == NC_PLACE_UNKNOWN && p.domain == gpu && p.migration_required == 1 && (p.reason == NC_PLACE_R_MIGRATION_UNIMPLEMENTED || p.reason == NC_PLACE_R_BACKEND_MISMATCH):
        return 1
    return 0

fn nc_placement_forbid_all() -> int:
    cpu := str_intern("cpu")
    p := m4_place_decide(0, -1, nc_demo_frb(cpu), 1, 0, -1, 0, -1, 0, 0, -1, 0)
    if p.status == NC_PLACE_NON_EXECUTABLE && p.capability == 0 && p.reason == NC_PLACE_R_NO_LEGAL_DOMAIN:
        return 1
    return 0

fn nc_placement_conflict() -> int:
    cpu := str_intern("cpu")
    p := m4_place_decide(1, cpu, nc_demo_frb(cpu), 1, 0, -1, 0, -1, 1, 0, -1, 0)
    if p.status == NC_PLACE_NON_EXECUTABLE && p.reason == NC_PLACE_R_CONFLICT:
        return 1
    return 0

// No fabricated cross-domain placement: a PLACED node may only be cpu with no
// migration, and a non-zero migration cannot be PLACED.
fn nc_placement_no_fabricated() -> int:
    cpu := str_intern("cpu")
    si: mut = 0
    loop:
        if si >= g_nc_plan_count:
            break
        base := si * ESZ_NC_PLAN
        st := decodeField(g_nc_plan, base + NCP_P_PLACEMENT, signedLittleEndianField(8))
        dom := decodeField(g_nc_plan, base + NCP_P_DOMAIN, signedLittleEndianField(8))
        mig := decodeField(g_nc_plan, base + NCP_P_MIGRATION, signedLittleEndianField(8))
        cap := decodeField(g_nc_plan, base + NCP_P_PLACE_CAP, signedLittleEndianField(8))
        if st == NC_PLACE_PLACED:
            if dom != cpu:
                return 0
            if mig != 0:
                return 0
            if cap != 1:
                return 0
        if st == NC_PLACE_CANDIDATE:
            if dom < 0 || cap != 1:
                return 0
        if st == NC_PLACE_NON_EXECUTABLE:
            if cap != 0:
                return 0
        si = si + 1
    return 1

fn nc_apx_plan_consistent() -> int:
    si: mut = 0
    loop:
        if si >= g_nc_plan_count:
            break
        base := si * ESZ_NC_PLAN
        mode := decodeField(g_nc_plan, base + NCP_P_APX_MODE, signedLittleEndianField(8))
        cls := decodeField(g_nc_plan, base + NCP_P_CLASS, signedLittleEndianField(8))
        if mode == NC_APX_FORBID && cls == NC_CLASS_APPROXIMATION:
            return 0
        if mode == NC_APX_CONFLICT && cls != NC_CLASS_UNKNOWN:
            return 0
        if mode == NC_APX_REQUIRE && cls != NC_CLASS_APPROXIMATION && cls != NC_CLASS_UNKNOWN:
            return 0
        si = si + 1
    return 1

fn nc_auth_scope_roundtrip() -> int:
    nc_reset_authorizations()
    nc_authorize(0, NC_AUTHK_APX)
    if nc_authorized(0, NC_AUTHK_APX) == 0:
        nc_reset_authorizations()
        return 0
    if nc_authorized(1, NC_AUTHK_APX) != 0:
        nc_reset_authorizations()
        return 0
    if nc_authorized(0, NC_AUTHK_DEGRADATION) != 0:
        nc_reset_authorizations()
        return 0
    nc_reset_authorizations()
    if nc_authorized(0, NC_AUTHK_APX) != 0:
        return 0
    // Reverse direction: a child-region authorization must not lift upward.
    nc_authorize(1, NC_AUTHK_APX)
    if nc_authorized(0, NC_AUTHK_APX) != 0:
        nc_reset_authorizations()
        return 0
    nc_reset_authorizations()
    return 1

fn nc_bind_roundtrip() -> int:
    special_reset_region_bindings()
    if special_binding_count() != 0:
        return 0
    special_bind_region(0, NC_SPEC_BSS)
    if special_region_kind(0) != NC_SPEC_BSS:
        special_reset_region_bindings()
        return 0
    if special_region_kind(1) != -1:
        special_reset_region_bindings()
        return 0
    if special_obligation_active(0) == 0:
        special_reset_region_bindings()
        return 0
    if special_certificate_required(NC_SPEC_BSS) == 0:
        special_reset_region_bindings()
        return 0
    special_reset_region_bindings()
    if special_region_kind(0) != -1:
        return 0
    if special_obligation_active(0) != 0:
        return 0
    return 1

// A bound special semantics gates selection on its registered capability, and
// even a registered capability leaves the certificate obligation OPEN.
fn nc_special_capability_gating() -> int:
    special_reset_capabilities()
    special_bind_region(0, NC_SPEC_BSS)
    if special_region_kind(0) != NC_SPEC_BSS:
        special_reset_region_bindings()
        return 0
    app := nc_exact_applicable(CLS_DEP_DAG, CLS_LOOP_NA, CLS_REL_NONMUTUAL, CLS_KNOW_FULL, NC_SPEC_BSS)
    if app == 0:
        special_reset_region_bindings()
        return 0
    if special_capability_registered(NC_SPEC_BSS) != 0:
        special_reset_region_bindings()
        return 0
    if nc_candidate_eligible(NC_CLASS_EXACT, app, 1, 0) != 0:
        special_reset_region_bindings()
        return 0
    special_register_capability(NC_SPEC_BSS)
    if nc_candidate_eligible(NC_CLASS_EXACT, app, 1, special_capability_registered(NC_SPEC_BSS)) == 0:
        special_reset_capabilities()
        special_reset_region_bindings()
        return 0
    if nc_candidate_evidence(NC_CLASS_EXACT, NC_SPEC_BSS) != NC_EVQ_SEMANTICS_PRESERVATION + NC_EVQ_SPECIAL_EXACT_ARITHMETIC:
        special_reset_capabilities()
        special_reset_region_bindings()
        return 0
    special_reset_capabilities()
    special_reset_region_bindings()
    return 1

fn nc_external_cap_roundtrip() -> int:
    nc_reset_external_executor()
    if nc_external_executor_registered() != 0:
        return 0
    if nc_candidate_eligible(NC_CLASS_DELEGATION, 1, 1, nc_external_executor_registered()) != 0:
        return 0
    nc_register_external_executor()
    if nc_candidate_eligible(NC_CLASS_DELEGATION, 1, 1, nc_external_executor_registered()) == 0:
        nc_reset_external_executor()
        return 0
    nc_reset_external_executor()
    if nc_external_executor_registered() != 0:
        return 0
    return 1

fn nc_policy_matches() -> int:
    if nc_policy_count() != NC_CLASS_COUNT:
        return 0
    p: mut = nc_policy_row(NC_CLASS_EXACT)
    if p.applies != NC_APL_STRUCTURAL_EXACT:
        return 0
    if p.evidence != NC_EVQ_SEMANTICS_PRESERVATION:
        return 0
    if p.authorization != NC_AUTH_NONE:
        return 0
    if p.selection != NC_SEL_OPEN_OBLIGATION:
        return 0
    p = nc_policy_row(NC_CLASS_CAUSALIZATION)
    if p.applies != NC_APL_NON_CAUSAL_EVIDENCE:
        return 0
    if p.evidence != NC_EVQ_OBSERVATION_EQUIVALENCE:
        return 0
    p = nc_policy_row(NC_CLASS_APPROXIMATION)
    if p.evidence != NC_EVQ_ERROR_BOUND:
        return 0
    if p.authorization != NC_AUTH_SCOPED:
        return 0
    if p.selection != NC_SEL_AUTHORIZED:
        return 0
    p = nc_policy_row(NC_CLASS_DEGRADATION)
    if p.evidence != NC_EVQ_LOSS_DECLARATION:
        return 0
    if p.authorization != NC_AUTH_SCOPED:
        return 0
    p = nc_policy_row(NC_CLASS_DELEGATION)
    if p.evidence != NC_EVQ_TRUST_BOUNDARY:
        return 0
    if p.authorization != NC_AUTH_CONTRACT:
        return 0
    if p.capability != NC_CAPREQ_REQUIRED:
        return 0
    if p.selection != NC_SEL_CAPABILITY:
        return 0
    p = nc_policy_row(NC_CLASS_NON_EXECUTABLE)
    if p.evidence != NC_EVQ_IMPOSSIBILITY_PROOF:
        return 0
    if p.selection != NC_SEL_NEVER_WITHOUT_PROOF:
        return 0
    p = nc_policy_row(NC_CLASS_UNKNOWN)
    if p.applies != NC_APL_DEFAULT:
        return 0
    if p.selection != NC_SEL_DEFAULT:
        return 0
    return 1

fn nc_selftest():
    g_nc_test_count = 0
    g_nc_test_pass = 0
    g_nc_test_fail = 0
    nc_check("class.count", NC_CLASS_COUNT == 7)
    nc_check("class.distinct", nc_classes_distinct() != 0)
    nc_check("class.names", nc_class_names_distinct() != 0)
    nc_check("class.components", nc_class_components_match() != 0)
    nc_check("combine.unknown_left", nc_combine(NC_STATUS_UNKNOWN, NC_STATUS_EXECUTABLE) == NC_STATUS_UNKNOWN)
    nc_check("combine.unknown_right", nc_combine(NC_STATUS_EXECUTABLE, NC_STATUS_UNKNOWN) == NC_STATUS_UNKNOWN)
    nc_check("combine.nonexec_left", nc_combine(NC_STATUS_NON_EXECUTABLE, NC_STATUS_EXECUTABLE) == NC_STATUS_NON_EXECUTABLE)
    nc_check("combine.nonexec_right", nc_combine(NC_STATUS_EXECUTABLE, NC_STATUS_NON_EXECUTABLE) == NC_STATUS_NON_EXECUTABLE)
    nc_check("combine.unknown_beats_nonexec", nc_combine(NC_STATUS_UNKNOWN, NC_STATUS_NON_EXECUTABLE) == NC_STATUS_UNKNOWN)
    nc_check("combine.executable", nc_combine(NC_STATUS_EXECUTABLE, NC_STATUS_EXECUTABLE) == NC_STATUS_EXECUTABLE)
    nc_check("special.count", special_kind_count() == 6)
    nc_check("special.default.unknown", nc_all_special_unregistered_unknown() != 0)
    nc_check("special.forbid.bss_float", special_forbids(NC_SPEC_BSS, NC_SINK_TO_FLOAT) == 1)
    nc_check("special.forbid.fuzzy_bool", special_forbids(NC_SPEC_FUZZY, NC_SINK_TO_BOOL) == 1)
    nc_check("special.forbid.nu_mu", special_forbids(NC_SPEC_NU, NC_SINK_TO_MU) == 1)
    nc_check("special.forbid.transfinite_unroll", special_forbids(NC_SPEC_TRANSFINITE, NC_SINK_FINITE_UNROLL) == 1)
    nc_check("special.forbid.oracle_verified", special_forbids(NC_SPEC_ORACLE, NC_SINK_CLAIM_VERIFIED) == 1)
    nc_check("special.forbid.unrecomputable_evict", special_forbids(NC_SPEC_UNRECOMPUTABLE, NC_SINK_ORDINARY_EVICT) == 1)
    nc_check("special.allow.unrelated", special_forbids(NC_SPEC_BSS, NC_SINK_TO_BOOL) == 0)
    nc_check("special.register.roundtrip", nc_register_roundtrip() != 0)
    nc_check("solution.no_fabricated_property", nc_solution_no_fabricated_property() != 0)
    nc_check("plan.no_verified", nc_plan_no_verified() != 0)
    nc_check("plan.selected_admissible", nc_plan_selected_admissible() != 0)
    nc_check("plan.aggregate_consistent", nc_plan_aggregate_consistent() != 0)
    nc_check("candidate.exact.clean", nc_exact_applicable(CLS_DEP_DAG, CLS_LOOP_NA, CLS_REL_NONMUTUAL, CLS_KNOW_FULL, -1) == 1)
    nc_check("candidate.exact.partial", nc_exact_applicable(CLS_DEP_DAG, CLS_LOOP_NA, CLS_REL_NONMUTUAL, CLS_KNOW_PARTIAL, -1) == 0)
    nc_check("candidate.exact.cyclic", nc_exact_applicable(CLS_DEP_CYCLIC, CLS_LOOP_ITER, CLS_REL_NONMUTUAL, CLS_KNOW_FULL, -1) == 0)
    nc_check("candidate.exact.mutual", nc_exact_applicable(CLS_DEP_DAG, CLS_LOOP_NA, CLS_REL_MUTUAL, CLS_KNOW_FULL, -1) == 0)
    nc_check("candidate.causalization.fixpt", nc_causalization_applicable(CLS_LOOP_FIXPT, CLS_REL_MUTUAL, CLS_KNOW_FULL, -1) == 1)
    nc_check("candidate.causalization.causal_only", nc_causalization_applicable(CLS_LOOP_ITER, CLS_REL_NONMUTUAL, CLS_KNOW_FULL, -1) == 0)
    nc_check("candidate.approx.needs_auth", nc_candidate_eligible(NC_CLASS_APPROXIMATION, 1, 0, 1) == 0)
    nc_check("candidate.approx.auth_ok", nc_candidate_eligible(NC_CLASS_APPROXIMATION, 1, 1, 1) == 1)
    nc_check("candidate.degrad.needs_auth", nc_candidate_eligible(NC_CLASS_DEGRADATION, 1, 0, 1) == 0)
    nc_check("candidate.degrad.auth_ok", nc_candidate_eligible(NC_CLASS_DEGRADATION, 1, 1, 1) == 1)
    nc_check("candidate.delegation.needs_cap", nc_candidate_eligible(NC_CLASS_DELEGATION, 1, 1, 0) == 0)
    nc_check("candidate.delegation.cap_ok", nc_candidate_eligible(NC_CLASS_DELEGATION, 1, 1, 1) == 1)
    nc_check("candidate.special.bss_restricts", special_allows(NC_SPEC_BSS, NC_CLASS_CAUSALIZATION) == 0 && special_allows(NC_SPEC_BSS, NC_CLASS_DEGRADATION) == 0 && special_allows(NC_SPEC_BSS, NC_CLASS_APPROXIMATION) == 1)
    nc_check("candidate.special.transfinite_delegation", special_allows(NC_SPEC_TRANSFINITE, NC_CLASS_DELEGATION) == 1 && special_allows(NC_SPEC_TRANSFINITE, NC_CLASS_EXACT) == 0)
    nc_check("select.preference.exact", nc_select_from(1, 1, 1, 1, 1) == NC_CLASS_EXACT)
    nc_check("select.preference.causal", nc_select_from(0, 1, 1, 1, 1) == NC_CLASS_CAUSALIZATION)
    nc_check("select.preference.approx", nc_select_from(0, 0, 1, 1, 1) == NC_CLASS_APPROXIMATION)
    nc_check("select.preference.degrad", nc_select_from(0, 0, 0, 1, 1) == NC_CLASS_DEGRADATION)
    nc_check("select.preference.delegation", nc_select_from(0, 0, 0, 0, 1) == NC_CLASS_DELEGATION)
    nc_check("select.unknown", nc_select_from(0, 0, 0, 0, 0) == NC_CLASS_UNKNOWN)
    nc_check("select.nonexec.never", nc_select_from(0, 0, 0, 0, 0) != NC_CLASS_NON_EXECUTABLE && nc_select_from(1, 1, 1, 1, 1) != NC_CLASS_NON_EXECUTABLE)
    nc_check("policy.matches", nc_policy_matches() != 0)
    nc_check("placement.default", nc_placement_default() != 0)
    nc_check("placement.require_cpu", nc_placement_require_cpu() != 0)
    nc_check("placement.require_remote", nc_placement_require_remote() != 0)
    nc_check("placement.require_missing", nc_placement_require_missing() != 0)
    nc_check("placement.prefer", nc_placement_prefer() != 0)
    nc_check("placement.prefer_fallback", nc_placement_prefer_fallback() != 0)
    nc_check("placement.avoid", nc_placement_avoid() != 0)
    nc_check("placement.forbid_cpu_alt", nc_placement_forbid_cpu_alt() != 0)
    nc_check("placement.forbid_all", nc_placement_forbid_all() != 0)
    nc_check("placement.conflict", nc_placement_conflict() != 0)
    nc_check("placement.no_fabricated", nc_placement_no_fabricated() != 0)
    nc_check("apx.select.none", nc_select_with_apx(NC_APX_NONE, 1, 1, 1, 1, 1) == NC_CLASS_EXACT)
    nc_check("apx.select.require", nc_select_with_apx(NC_APX_REQUIRE, 1, 1, 1, 1, 1) == NC_CLASS_APPROXIMATION)
    nc_check("apx.select.require_unavailable", nc_select_with_apx(NC_APX_REQUIRE, 1, 1, 0, 1, 1) == NC_CLASS_UNKNOWN)
    nc_check("apx.select.forbid", nc_select_with_apx(NC_APX_FORBID, 0, 0, 1, 0, 0) == NC_CLASS_UNKNOWN)
    nc_check("apx.select.forbid_keeps_exact", nc_select_with_apx(NC_APX_FORBID, 1, 1, 1, 1, 1) == NC_CLASS_EXACT)
    nc_check("apx.select.prefer", nc_select_with_apx(NC_APX_PREFER, 1, 1, 1, 1, 1) == NC_CLASS_APPROXIMATION)
    nc_check("apx.select.avoid", nc_select_with_apx(NC_APX_AVOID, 1, 1, 1, 1, 1) == NC_CLASS_EXACT)
    nc_check("apx.select.conflict", nc_select_with_apx(NC_APX_CONFLICT, 1, 1, 1, 1, 1) == NC_CLASS_UNKNOWN)
    nc_check("apx.plan_consistent", nc_apx_plan_consistent() != 0)
    nc_check("auth.scope.roundtrip", nc_auth_scope_roundtrip() != 0)
    nc_check("special.bind.roundtrip", nc_bind_roundtrip() != 0)
    nc_check("special.obligation.code", nc_bind_obligation_code() != 0)
    nc_check("special.capability.gating", nc_special_capability_gating() != 0)
    nc_check("candidate.evidence.combined", nc_candidate_evidence(NC_CLASS_APPROXIMATION, NC_SPEC_BSS) == NC_EVQ_ERROR_BOUND + NC_EVQ_SPECIAL_EXACT_ARITHMETIC)
    nc_check("select.plan.clean", nc_select_demo_clean() != 0)
    nc_check("select.plan.causal", nc_select_demo_causal() != 0)
    nc_check("select.plan.partial", nc_select_demo_partial() != 0)
    nc_check("select.plan.bss_delegate", nc_select_demo_bss_delegate() != 0)
    nc_check("select.plan.bss_approx", nc_select_demo_bss_approx() != 0)
    nc_check("select.plan.transfinite", nc_select_demo_transfinite() != 0)
    nc_check("external.cap.roundtrip", nc_external_cap_roundtrip() != 0)
    pc_selftest()
    dump_buf_append("[m4-selftest] checks=")
    dump_buf_append(intStr(g_nc_test_count))
    dump_buf_append(" pass=")
    dump_buf_append(intStr(g_nc_test_pass))
    dump_buf_append(" fail=")
    dump_buf_append(intStr(g_nc_test_fail))
    dump_buf_append("\n")

fn nc_register_roundtrip() -> int:
    special_reset_capabilities()
    if special_status(NC_SPEC_ORACLE) != NC_SPEC_STATUS_UNKNOWN:
        return 0
    special_register_capability(NC_SPEC_ORACLE)
    if special_status(NC_SPEC_ORACLE) != NC_SPEC_STATUS_EXECUTABLE_UNVERIFIED:
        return 0
    special_reset_capabilities()
    if special_status(NC_SPEC_ORACLE) != NC_SPEC_STATUS_UNKNOWN:
        return 0
    return 1

// --- Dump ---

fn nc_dump_solution_space():
    dump_buf_append("[solution-space] schema=1 regions=")
    dump_buf_append(intStr(g_nc_sol_count))
    dump_buf_append(" scope=m4-skeleton\n")
    dump_buf_append("[solution-space] model=typed-assignment domain=region-nodes unknown=candidate-feedback-values constraints=from-hdfg\n")
    si: mut = 0
    loop:
        if si >= g_nc_sol_count:
            break
        s := solution_space_region(si)
        dump_buf_append("[solution-space] sg=")
        dump_buf_append(intStr(s.region))
        dump_buf_append(" fn=")
        dump_buf_append(cls_owner_name(s.owner_func))
        dump_buf_append(" kind=")
        dump_buf_append(cls_kind_name(s.region_kind))
        dump_buf_append(" nodes=")
        dump_buf_append(intStr(s.node_start))
        dump_buf_append("..")
        dump_buf_append(intStr(s.node_end))
        dump_buf_append(" parent=")
        dump_buf_append(intStr(s.parent))
        dump_buf_append(" fingerprint=")
        dump_buf_append(intStr(s.source_fingerprint))
        dump_buf_append(" candidates=")
        dump_buf_append(intStr(s.unknown_values))
        dump_buf_append(" typedomain=")
        dump_buf_append(nc_type_domain_name(s.type_domain))
        dump_buf_append(" constraints=")
        dump_buf_append(intStr(s.constraints))
        dump_buf_append(" satisfaction=")
        dump_buf_append(nc_satisfaction_name(s.satisfaction))
        dump_buf_append(" cardinality=")
        dump_buf_append(nc_cardinality_name(s.cardinality))
        dump_buf_append(" order=")
        dump_buf_append(nc_order_name(s.order_topology))
        dump_buf_append(" computability=")
        dump_buf_append(nc_computability_name(s.computability))
        dump_buf_append(" materializability=")
        dump_buf_append(nc_materializability_name(s.materializability))
        dump_buf_append(" reason=")
        dump_buf_append(nc_property_reason_name(s.property_reason))
        dump_buf_append("\n")
        si = si + 1

fn nc_dump_mapping_classes():
    dump_buf_append("[mapping-class] schema=1 count=")
    dump_buf_append(intStr(NC_CLASS_COUNT))
    dump_buf_append("\n")
    c: mut = 0
    loop:
        if c >= NC_CLASS_COUNT:
            break
        dump_buf_append("[mapping-class] class=")
        dump_buf_append(nc_class_name(c))
        dump_buf_append(" preservation=")
        dump_buf_append(nc_preservation_name(nc_class_preservation(c)))
        dump_buf_append(" strategy=")
        dump_buf_append(nc_strategy_name(nc_class_strategy(c)))
        dump_buf_append(" status=")
        dump_buf_append(nc_status_name(nc_class_status(c)))
        dump_buf_append("\n")
        c = c + 1

fn nc_dump_mapping_policy():
    dump_buf_append("[mapping-policy] schema=2 count=")
    dump_buf_append(intStr(nc_policy_count()))
    dump_buf_append("\n")
    i: mut = 0
    loop:
        if i >= nc_policy_count():
            break
        p := nc_policy_row(i)
        dump_buf_append("[mapping-policy] class=")
        dump_buf_append(nc_class_name(p.mclass))
        dump_buf_append(" applies=")
        dump_buf_append(nc_applies_name(p.applies))
        dump_buf_append(" evidence=")
        dump_buf_append(nc_evidence_name(p.evidence))
        dump_buf_append(" authorization=")
        dump_buf_append(nc_auth_name(p.authorization))
        dump_buf_append(" capability=")
        dump_buf_append(nc_capreq_name(p.capability))
        dump_buf_append(" selection=")
        dump_buf_append(nc_selection_name(p.selection))
        dump_buf_append("\n")
        i = i + 1

// Dumps only structurally applicable candidates: real M1 input usually has a
// single Exact candidate, or none. The full rule table is in `[mapping-policy]`.
fn nc_dump_mapping_candidates():
    count: mut = 0
    si: mut = 0
    loop:
        if si >= g_sg_count:
            break
        f := classification_region_facts(si)
        spec := special_region_kind(si)
        if nc_exact_applicable(f.dep, f.loop_semantics, f.relation, f.knowledge, spec) != 0:
            count = count + 1
        if nc_causalization_applicable(f.loop_semantics, f.relation, f.knowledge, spec) != 0:
            count = count + 1
        if nc_approximation_applicable(f.loop_semantics, f.relation, f.knowledge, spec) != 0:
            count = count + 1
        if nc_degradation_applicable(f.loop_semantics, f.relation, f.knowledge, spec) != 0:
            count = count + 1
        if nc_delegation_applicable(f.loop_semantics, f.relation, f.knowledge, spec) != 0:
            count = count + 1
        si = si + 1
    dump_buf_append("[mapping-candidate] schema=2 count=")
    dump_buf_append(intStr(count))
    dump_buf_append("\n")
    si = 0
    loop:
        if si >= g_sg_count:
            break
        f := classification_region_facts(si)
        spec := special_region_kind(si)
        nc_dump_candidate_row(si, NC_CLASS_EXACT, f, spec)
        nc_dump_candidate_row(si, NC_CLASS_CAUSALIZATION, f, spec)
        nc_dump_candidate_row(si, NC_CLASS_APPROXIMATION, f, spec)
        nc_dump_candidate_row(si, NC_CLASS_DEGRADATION, f, spec)
        nc_dump_candidate_row(si, NC_CLASS_DELEGATION, f, spec)
        si = si + 1

fn nc_dump_candidate_row(si: int, c: int, f: GraphRegionFacts, spec: int):
    applicable := nc_candidate_applicable(c, f, spec)
    if applicable == 0:
        return
    cap_req := nc_candidate_capability_requirement(c, spec)
    cap_ok: mut = 0
    if cap_req == NC_CAPREQ_NONE:
        cap_ok = 1
    else if cap_req == NC_CAPREQ_SPECIAL_ONLY:
        if spec >= 0:
            cap_ok = special_capability_registered(spec)
        else:
            cap_ok = 1
    else:
        if spec >= 0:
            cap_ok = special_capability_registered(spec)
        else:
            cap_ok = nc_external_executor_registered()
    auth_kind := nc_candidate_auth_kind(c)
    auth_ok: mut = 1
    if auth_kind >= 0:
        auth_ok = nc_authorized(si, auth_kind)
    apx_mode: mut = NC_APX_NONE
    ban: mut = 0
    if c == NC_CLASS_APPROXIMATION:
        apx := m4_apx_state(si, f)
        apx_mode = apx.mode
        if apx.mode == NC_APX_PREFER || apx.mode == NC_APX_REQUIRE:
            auth_ok = 1
        if apx.mode == NC_APX_FORBID || apx.mode == NC_APX_CONFLICT:
            ban = 1
    eligible: mut = nc_candidate_eligible(c, applicable, auth_ok, cap_ok)
    if ban != 0:
        eligible = 0
    dump_buf_append("[mapping-candidate] sg=")
    dump_buf_append(intStr(si))
    dump_buf_append(" class=")
    dump_buf_append(nc_class_name(c))
    dump_buf_append(" evidence=")
    dump_buf_append(nc_evidence_name(nc_candidate_evidence(c, spec)))
    dump_buf_append(" state=open authorization=")
    dump_buf_append(nc_auth_name(nc_class_authorization(c)))
    dump_buf_append(" capability=")
    dump_buf_append(nc_capreq_name(cap_req))
    dump_buf_append(" capok=")
    dump_buf_append(intStr(cap_ok))
    dump_buf_append(" authorized=")
    dump_buf_append(intStr(auth_ok))
    dump_buf_append(" eligible=")
    dump_buf_append(intStr(eligible))
    dump_buf_append(" special=")
    dump_buf_append(special_kind_name(spec))
    if c == NC_CLASS_APPROXIMATION:
        dump_buf_append(" apx=")
        dump_buf_append(nc_apx_mode_name(apx_mode))
        dump_buf_append(" apx_ban=")
        dump_buf_append(intStr(ban))
    dump_buf_append("\n")

fn nc_candidate_applicable(c: int, f: GraphRegionFacts, spec: int) -> int:
    if c == NC_CLASS_EXACT:
        return nc_exact_applicable(f.dep, f.loop_semantics, f.relation, f.knowledge, spec)
    if c == NC_CLASS_CAUSALIZATION:
        return nc_causalization_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if c == NC_CLASS_APPROXIMATION:
        return nc_approximation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if c == NC_CLASS_DEGRADATION:
        return nc_degradation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    if c == NC_CLASS_DELEGATION:
        return nc_delegation_applicable(f.loop_semantics, f.relation, f.knowledge, spec)
    return 0

// Whether the selected mapping's authorization prerequisite is satisfied.
// Classes that need no authorization report 1; an unselected node reports 0.
fn nc_plan_authorized(si: int, n: MappingPlanNode) -> int:
    if n.mclass == NC_CLASS_UNKNOWN:
        return 0
    kind := nc_candidate_auth_kind(n.mclass)
    if kind < 0:
        return 1
    return nc_authorized(si, kind)

fn nc_dump_mapping_plan():
    nc_dump_mapping_classes()
    nc_dump_mapping_policy()
    nc_dump_mapping_candidates()
    dump_buf_append("[mapping-plan] schema=2 regions=")
    dump_buf_append(intStr(g_nc_plan_count))
    dump_buf_append(" scope=m4-candidate-generation\n")
    si: mut = 0
    loop:
        if si >= g_nc_plan_count:
            break
        n := mapping_plan_node(si)
        dump_buf_append("[mapping-plan] sg=")
        dump_buf_append(intStr(n.region))
        dump_buf_append(" fn=")
        dump_buf_append(cls_owner_name(n.owner_func))
        dump_buf_append(" kind=")
        dump_buf_append(cls_kind_name(n.region_kind))
        dump_buf_append(" parent=")
        dump_buf_append(intStr(n.parent))
        dump_buf_append(" class=")
        dump_buf_append(nc_class_name(n.mclass))
        dump_buf_append(" preservation=")
        dump_buf_append(nc_preservation_name(n.preservation))
        dump_buf_append(" strategy=")
        dump_buf_append(nc_strategy_name(n.strategy))
        dump_buf_append(" status=")
        dump_buf_append(nc_status_name(n.status))
        dump_buf_append(" authorization=")
        dump_buf_append(nc_auth_name(n.authorization))
        dump_buf_append(" authorized=")
        dump_buf_append(intStr(nc_plan_authorized(si, n)))
        dump_buf_append(" evidence=")
        dump_buf_append(nc_evidence_name(n.evidence))
        dump_buf_append(" state=")
        dump_buf_append(nc_evidence_state_name(n.evidence_state))
        dump_buf_append(" special=")
        dump_buf_append(special_kind_name(n.special_kind))
        dump_buf_append(" candidates=")
        dump_buf_append(intStr(n.candidates))
        dump_buf_append(" blocking=")
        dump_buf_append(nc_blocking_name(n.blocking))
        dump_buf_append(" aggregate=")
        dump_buf_append(nc_status_name(n.aggregate))
        dump_buf_append(" domain=")
        dump_buf_append(nc_domain_name(n.domain))
        dump_buf_append(" placement=")
        dump_buf_append(nc_placement_name(n.placement))
        dump_buf_append(" migration_required=")
        dump_buf_append(intStr(n.migration_required))
        dump_buf_append(" authority=")
        dump_buf_append(nc_place_auth_name(n.place_authority))
        dump_buf_append(" capability=")
        dump_buf_append(intStr(n.place_capability))
        dump_buf_append(" placement_reason=")
        dump_buf_append(nc_place_reason_name(n.placement_reason))
        dump_buf_append(" apx=")
        dump_buf_append(nc_apx_mode_name(n.apx_mode))
        dump_buf_append(" apx_values=")
        dump_buf_append(intStr(n.apx_values))
        dump_buf_append(" apx_authorization=")
        dump_buf_append(nc_apx_auth_name(n.apx_authorization))
        dump_buf_append(" apx_override=")
        dump_buf_append(intStr(n.apx_override))
        dump_buf_append(" pc=")
        pf := classification_region_facts(n.region)
        pcert := pc_certify_region(n.region, pf.dep, pf.loop_semantics, pf.relation, pf.feedback_vars)
        if pcert.certified != 0 && pcert.kind == PC_KIND_FIXPT:
            dump_buf_append("fixpt")
        else if pcert.certified != 0 && pcert.kind == PC_KIND_MUTUAL:
            dump_buf_append("mutual")
        else:
            dump_buf_append("none")
        dump_buf_append("\n")
        si = si + 1

fn nc_dump_special_semantics():
    registered: mut = 0
    k: mut = 0
    loop:
        if k >= NC_SPEC_KIND_COUNT:
            break
        if special_capability_registered(k) != 0:
            registered = registered + 1
        k = k + 1
    dump_buf_append("[special-semantics] schema=2 kinds=")
    dump_buf_append(intStr(NC_SPEC_KIND_COUNT))
    dump_buf_append(" registered=")
    dump_buf_append(intStr(registered))
    dump_buf_append(" scope=m4-capability-registry\n")
    k = 0
    loop:
        if k >= NC_SPEC_KIND_COUNT:
            break
        e := special_semantics_entry(k)
        dump_buf_append("[special-semantics] kind=")
        dump_buf_append(special_kind_name(e.kind))
        dump_buf_append(" capability=")
        if e.capability != 0:
            dump_buf_append("registered")
        else:
            dump_buf_append("none")
        dump_buf_append(" default=")
        dump_buf_append(nc_special_status_name(e.status))
        dump_buf_append(" allowed=")
        dump_buf_append(nc_class_mask_name(e.allowed_mask))
        dump_buf_append(" obligation=")
        dump_buf_append(nc_obligation_name(e.obligation))
        dump_buf_append(" forbidden=")
        dump_buf_append(nc_sink_mask_name(e.forbidden_mask))
        dump_buf_append(" certificate=required")
        dump_buf_append("\n")
        k = k + 1

fn nc_dump_special_bindings():
    dump_buf_append("[special-binding] schema=1 regions=")
    dump_buf_append(intStr(g_sg_count))
    dump_buf_append(" bindings=")
    dump_buf_append(intStr(special_binding_count()))
    dump_buf_append("\n")
    r: mut = 0
    loop:
        if r >= g_sg_count:
            break
        k := special_region_kind(r)
        if k >= 0:
            dump_buf_append("[special-binding] region=")
            dump_buf_append(intStr(r))
            dump_buf_append(" kind=")
            dump_buf_append(special_kind_name(k))
            dump_buf_append(" obligation=")
            dump_buf_append(nc_obligation_name(special_region_obligation(r)))
            dump_buf_append(" certificate=required discharged=0 capability=")
            if special_capability_registered(k) != 0:
                dump_buf_append("registered")
            else:
                dump_buf_append("none")
            dump_buf_append("\n")
        r = r + 1
    dump_buf_append("[special-obligation] schema=1 active=")
    dump_buf_append(intStr(special_binding_count()))
    dump_buf_append("\n")

// Appends the M4 observation channel to the current dump buffer. Called from
// classification_dump so `cir --dump-classification` exposes both the M1
// profile and the M4 mapping/special-semantics state; section prefixes keep
// consumers independent.
fn noncausal_append_dump():
    noncausal_analyze()
    nc_dump_solution_space()
    nc_dump_mapping_plan()
    nc_dump_special_semantics()
    nc_dump_special_bindings()
    pc_append_dump()
    nc_selftest()

// === V6 M4 -> CSR1 mapping-obligation bridge (task-14) ===
//
// The check path writes `.csr` without building an HDFG, so mapping obligations
// are appended only when the graph exists (build path, `--emit-csr`). Each
// selected mapping contributes one mapping_preservation VC (kind 8) and one
// encoding_correctness VC (kind 9); a bound special-semantics region adds its
// certificate obligation, and the six registry kinds contribute capability-gap
// obligations. Every appended row has no source expression (`expr=-1`), so the
// CSR1 builder records it as `result=unsupported, encoding=unsupported`: no
// evidence, no CERT, no Verified. Source location, graph digest, context and
// dependencies (mapping -> encoding, special -> mapping) are carried by the
// standard CSR1 sections.
//
// This code is deliberately outside dump.cr: dump.cr gets small additive hooks
// that call these functions (see m4_vc_kind_override / m4_vc_graph_text /
// m4_vc_generator_name / m4_vc_link / m4_vc_link_kind / m4_csr_append_obligations).

M4_CSR_KIND_MAPPING_PRESERVATION : int = 8
M4_CSR_KIND_ENCODING_CORRECTNESS  : int = 9
M4_SPEC_KIND_MAPPING_VC           : int = 7

g_m4_vc_base : int, mut = -1
g_m4_vc_n : int, mut
g_m4_vc_cap : int, mut
g_m4_vc_kind : string, mut
g_m4_vc_graph : string, mut
g_m4_vc_gen : string, mut
g_m4_vc_link : string, mut
g_m4_vc_linkkind : string, mut
g_m4_vc_region : string, mut
g_m4_vc_place : string, mut
g_m4_vc_code : string, mut
g_m4_vc_msg : string, mut
g_m4_csr_done : int, mut

fn m4_vc_grow(needed: int):
    if needed <= g_m4_vc_cap:
        return
    nc: mut = g_m4_vc_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nk := alloc(nc * 8)
    ng := alloc(nc * 8)
    nn := alloc(nc * 8)
    nl := alloc(nc * 8)
    nlk := alloc(nc * 8)
    nreg := alloc(nc * 8)
    npl := alloc(nc * 8)
    ncode := alloc(nc * 8)
    nmsg := alloc(nc * 8)
    i: mut = 0
    loop:
        if i >= nc * 8:
            break
        encodeField(nk, i, 0, littleEndianField(8))
        encodeField(ng, i, 0, littleEndianField(8))
        encodeField(nn, i, 0, littleEndianField(8))
        encodeField(nl, i, -1, littleEndianField(8))
        encodeField(nlk, i, 0, littleEndianField(8))
        encodeField(nreg, i, -1, littleEndianField(8))
        encodeField(npl, i, -1, littleEndianField(8))
        encodeField(ncode, i, 0, littleEndianField(8))
        encodeField(nmsg, i, 0, littleEndianField(8))
        i = i + 8
    if g_m4_vc_cap > 0:
        byteCopy(g_m4_vc_kind, 0, nk, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_graph, 0, ng, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_gen, 0, nn, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_link, 0, nl, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_linkkind, 0, nlk, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_region, 0, nreg, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_place, 0, npl, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_code, 0, ncode, 0, g_m4_vc_cap * 8)
        byteCopy(g_m4_vc_msg, 0, nmsg, 0, g_m4_vc_cap * 8)
    g_m4_vc_kind = nk
    g_m4_vc_graph = ng
    g_m4_vc_gen = nn
    g_m4_vc_link = nl
    g_m4_vc_linkkind = nlk
    g_m4_vc_region = nreg
    g_m4_vc_place = npl
    g_m4_vc_code = ncode
    g_m4_vc_msg = nmsg
    g_m4_vc_cap = nc

fn m4_vc_ord(idx: int) -> int:
    if g_m4_vc_base < 0:
        return -1
    off := idx - g_m4_vc_base
    if off < 0 || off >= g_m4_vc_n:
        return -1
    return off

// CSR1 kind override for appended M4 rows; -1 means "not an M4 row".
fn m4_vc_kind_override(idx: int) -> int:
    o := m4_vc_ord(idx)
    if o < 0:
        return -1
    return decodeField(g_m4_vc_kind, o * 8, signedLittleEndianField(8))

fn m4_vc_graph_text(idx: int) -> string:
    o := m4_vc_ord(idx)
    if o < 0:
        return ""
    return handleFromWord(decodeField(g_m4_vc_graph, o * 8, signedLittleEndianField(8)))

fn m4_vc_generator_name(idx: int) -> string:
    o := m4_vc_ord(idx)
    if o < 0:
        return ""
    return handleFromWord(decodeField(g_m4_vc_gen, o * 8, signedLittleEndianField(8)))

fn m4_vc_region(idx: int) -> int:
    o := m4_vc_ord(idx)
    if o < 0:
        return -1
    return decodeField(g_m4_vc_region, o * 8, signedLittleEndianField(8))

fn m4_vc_placement(idx: int) -> int:
    o := m4_vc_ord(idx)
    if o < 0:
        return -1
    return decodeField(g_m4_vc_place, o * 8, signedLittleEndianField(8))

// 1 when this M4 row needs a placement DIAG (non-final or capability loss).
fn m4_vc_has_diag(idx: int) -> int:
    p := m4_vc_placement(idx)
    if p < 0 || p == NC_PLACE_PLACED:
        return 0
    return 1

fn m4_vc_diag_code(idx: int) -> string:
    o := m4_vc_ord(idx)
    if o < 0:
        return ""
    return handleFromWord(decodeField(g_m4_vc_code, o * 8, signedLittleEndianField(8)))

fn m4_vc_diag_msg(idx: int) -> string:
    o := m4_vc_ord(idx)
    if o < 0:
        return ""
    return handleFromWord(decodeField(g_m4_vc_msg, o * 8, signedLittleEndianField(8)))

// PROV origin/scope: mapping-generated, encoding-generated, or
// compiler-inferred (global capability rows). Region rows use scope=region.
fn m4_vc_origin(idx: int) -> int:
    if m4_vc_ord(idx) < 0:
        return -1
    k := m4_vc_kind_override(idx)
    if k == M4_CSR_KIND_ENCODING_CORRECTNESS:
        return 3
    if m4_vc_region(idx) >= 0:
        return 2
    return 1

fn m4_vc_scope(idx: int) -> int:
    if m4_vc_ord(idx) < 0:
        return -1
    if m4_vc_region(idx) >= 0:
        return 2
    return 0

fn m4_vc_link(idx: int) -> int:
    o := m4_vc_ord(idx)
    if o < 0:
        return -1
    return decodeField(g_m4_vc_link, o * 8, signedLittleEndianField(8))

fn m4_vc_link_kind(idx: int) -> int:
    o := m4_vc_ord(idx)
    if o < 0:
        return 0
    return decodeField(g_m4_vc_linkkind, o * 8, signedLittleEndianField(8))

fn m4_vc_set_link(idx: int, target: int, edge_kind: int):
    o := m4_vc_ord(idx)
    if o < 0:
        return
    encodeField(g_m4_vc_link, o * 8, target, littleEndianField(8))
    encodeField(g_m4_vc_linkkind, o * 8, edge_kind, littleEndianField(8))

// S27 semantics -> CSR1 obligation kind (docs/verifier/csr-format.md 3.1).
fn m4_special_csr_kind(k: int) -> int:
    if k == NC_SPEC_ORACLE:
        return 15    // delegation_contract: external/trusted channel
    if k == NC_SPEC_BSS:
        return 16    // other: exact-arithmetic obligation
    if k == NC_SPEC_FUZZY:
        return 11    // approximation_bound: graded implication bound
    if k == NC_SPEC_NU:
        return 13    // coinduction
    if k == NC_SPEC_TRANSFINITE:
        return 10    // fixed_point: ordinal-depth limit
    if k == NC_SPEC_UNRECOMPUTABLE:
        return 16    // other: PreserveRequiredState
    return 16

// Mapping obligations are emitted for user translation-unit regions. Library /
// prelude regions are compiler-internal and would otherwise add hundreds of
// unsupported VCs to every sidecar (and seconds of pure-arithmetic SHA-256).
fn m4_fnode_is_user(fnode: int) -> int:
    if fnode < 0:
        return 0
    lo := ast_lo(fnode)
    fid := sm_span_file(lo)
    if fid < 0:
        return 0
    lid := sm_file_lib(fid)
    if lid < 0:
        return 0
    if lib_kind(lid) == LIB_KIND_USER:
        return 1
    return 0

fn m4_ir_func_name_ni(fi: int) -> int:
    if fi < 0 || fi >= g_ir_func_count:
        return str_intern("mapping")
    return decodeField(g_ir_func_name_idx, fi * 8, signedLittleEndianField(8))

// AST EXPR_FN node of an IR function row, found by declaration name. The IR row
// and the checker's function table are separate indexes; the name is the stable
// join they share.
fn m4_fnode_of_ir_func(fi: int) -> int:
    if fi < 0 || fi >= g_ir_func_count:
        return -1
    ni := decodeField(g_ir_func_name_idx, fi * 8, signedLittleEndianField(8))
    i: mut = 0
    loop:
        if i >= g_func_count:
            return -1
        if fi_name(i) == ni:
            return fi_ast_node(i)
        i = i + 1
    return -1

fn m4_region_graph_text(si: int, f: GraphRegionFacts, fnode: int, fi: int) -> string:
    return "fn#" + intStr(fnode) + "/fi#" + intStr(fi) + "/hdfg=region#" + intStr(si) + "/nodes#" + intStr(f.node_start) + "+" + intStr(f.node_end - f.node_start) + "/dep=" + intStr(f.dep) + "/loop=" + intStr(f.loop_semantics) + "/rel=" + intStr(f.relation) + "/know=" + intStr(f.knowledge)

fn m4_placement_text(n: MappingPlanNode) -> string:
    backend: mut = ""
    device: mut = ""
    if g_exec_cfg_found != 0 && n.domain >= 0:
        canon: mut = n.domain
        i: mut = 0
        loop:
            if i >= sequenceCount(g_exec_domains):
                break
            if strlen(g_exec_domains[i].alias) > 0 && streq(g_exec_domains[i].alias, istr_get(n.domain)) != 0:
                canon = g_exec_domains[i].name
                break
            i = i + 1
        i = 0
        loop:
            if i >= sequenceCount(g_exec_domains):
                break
            if g_exec_domains[i].name == canon:
                backend = g_exec_domains[i].backend
                device = g_exec_domains[i].device
                break
            i = i + 1
    return "domain=" + nc_domain_name(n.domain) + ";placement=" + nc_placement_name(n.placement) + ";migration_required=" + intStr(n.migration_required) + ";authority=" + nc_place_auth_name(n.place_authority) + ";capability=" + intStr(n.place_capability) + ";reason=" + nc_place_reason_name(n.placement_reason) + ";backend=" + backend + ";device=" + device

fn m4_placement_gen(prefix: string, n: MappingPlanNode) -> string:
    return prefix + "[" + m4_placement_text(n) + "]"

fn m4_placement_diag_code(n: MappingPlanNode) -> string:
    if n.placement == NC_PLACE_NON_EXECUTABLE:
        return "PLACE-NON-EXECUTABLE"
    if n.placement == NC_PLACE_CANDIDATE:
        return "PLACE-CANDIDATE"
    if n.placement == NC_PLACE_UNKNOWN:
        if n.placement_reason == NC_PLACE_R_BACKEND_MISMATCH:
            return "PLACE-BACKEND"
        if n.migration_required != 0:
            return "PLACE-MIGRATION"
        return "PLACE-UNKNOWN"
    return ""

fn m4_placement_diag_msg(n: MappingPlanNode) -> string:
    if n.placement == NC_PLACE_PLACED:
        return ""
    return "placement " + nc_placement_name(n.placement) + ": " + m4_placement_text(n)

// Add every M4 generator/diagnostic string to STRS before the table is sorted.
fn m4_csr_collect_strings():
    o: mut = 0
    loop:
        if o >= g_m4_vc_n:
            break
        csr1_str_add(handleFromWord(decodeField(g_m4_vc_gen, o * 8, signedLittleEndianField(8))))
        csr1_str_add(handleFromWord(decodeField(g_m4_vc_code, o * 8, signedLittleEndianField(8))))
        csr1_str_add(handleFromWord(decodeField(g_m4_vc_msg, o * 8, signedLittleEndianField(8))))
        o = o + 1

fn m4_vc_append(csr_kind: int, fnode: int, name_ni: int, line: int, col: int, graph: string, gen: string, region: int, place: int, code: string, msg: string) -> int:
    idx := g_spec_count
    spec_add(name_ni, M4_SPEC_KIND_MAPPING_VC, -1, line, col, 0, 0)
    spec_set_fnode(idx, fnode)
    ord := g_m4_vc_n
    m4_vc_grow(ord + 1)
    encodeField(g_m4_vc_kind, ord * 8, csr_kind, littleEndianField(8))
    encodeField(g_m4_vc_graph, ord * 8, handleWordOf(graph), littleEndianField(8))
    encodeField(g_m4_vc_gen, ord * 8, handleWordOf(gen), littleEndianField(8))
    encodeField(g_m4_vc_link, ord * 8, -1, littleEndianField(8))
    encodeField(g_m4_vc_linkkind, ord * 8, 0, littleEndianField(8))
    encodeField(g_m4_vc_region, ord * 8, region, littleEndianField(8))
    encodeField(g_m4_vc_place, ord * 8, place, littleEndianField(8))
    encodeField(g_m4_vc_code, ord * 8, handleWordOf(code), littleEndianField(8))
    encodeField(g_m4_vc_msg, ord * 8, handleWordOf(msg), littleEndianField(8))
    g_m4_vc_n = ord + 1
    return idx

// Variant for rows that carry a real closed proposition (M4-PC pc-selftest).
// `green=1` marks the proposition as statically true so the existing CSR1
// proof generator can build an McTT certificate. Normal mapping rows use the
// expr=-1 path above and stay unsupported.
fn m4_vc_append_expr(csr_kind: int, fnode: int, name_ni: int, line: int, col: int, graph: string, gen: string, region: int, place: int, code: string, msg: string, expr: int, green: int) -> int:
    idx := g_spec_count
    spec_add(name_ni, M4_SPEC_KIND_MAPPING_VC, expr, line, col, 0, 0)
    spec_set_fnode(idx, fnode)
    if green != 0:
        spec_set_status(idx, SPEC_ST_GREEN)
    ord := g_m4_vc_n
    m4_vc_grow(ord + 1)
    encodeField(g_m4_vc_kind, ord * 8, csr_kind, littleEndianField(8))
    encodeField(g_m4_vc_graph, ord * 8, handleWordOf(graph), littleEndianField(8))
    encodeField(g_m4_vc_gen, ord * 8, handleWordOf(gen), littleEndianField(8))
    encodeField(g_m4_vc_link, ord * 8, -1, littleEndianField(8))
    encodeField(g_m4_vc_linkkind, ord * 8, 0, littleEndianField(8))
    encodeField(g_m4_vc_region, ord * 8, region, littleEndianField(8))
    encodeField(g_m4_vc_place, ord * 8, place, littleEndianField(8))
    encodeField(g_m4_vc_code, ord * 8, handleWordOf(code), littleEndianField(8))
    encodeField(g_m4_vc_msg, ord * 8, handleWordOf(msg), littleEndianField(8))
    g_m4_vc_n = ord + 1
    return idx

fn m4_csr_append_obligations() -> int:
    if g_m4_csr_done != 0:
        return 0
    if g_df_node_count <= 0 || g_sg_count <= 0:
        return 0
    g_m4_csr_done = 1
    classification_analyze()
    noncausal_analyze()
    g_m4_vc_base = g_spec_count
    g_m4_vc_n = 0
    si: mut = 0
    loop:
        if si >= g_nc_plan_count:
            break
        n := mapping_plan_node(si)
        if n.mclass != NC_CLASS_UNKNOWN:
            f := classification_region_facts(si)
            fi := n.owner_func
            fnode := m4_fnode_of_ir_func(fi)
            if m4_fnode_is_user(fnode) != 0:
                name_ni := m4_ir_func_name_ni(fi)
                line: mut = 0
                col: mut = 0
                if fnode >= 0:
                    line = sm_span_line(ast_lo(fnode))
                    col = sm_span_col(ast_lo(fnode))
                graph := m4_region_graph_text(si, f, fnode, fi)
                pgen := m4_placement_gen("mapping-plan", n)
                egen := m4_placement_gen("encoding-correctness", n)
                pcode := m4_placement_diag_code(n)
                pmsg := m4_placement_diag_msg(n)
                midx := m4_vc_append(M4_CSR_KIND_MAPPING_PRESERVATION, fnode, name_ni, line, col, graph, pgen, si, n.placement, pcode, pmsg)
                eidx := m4_vc_append(M4_CSR_KIND_ENCODING_CORRECTNESS, fnode, name_ni, line, col, graph + "/encoding", egen, si, n.placement, pcode, pmsg)
                m4_vc_set_link(midx, eidx, 5)   // mapping_to_encoding
                if n.special_kind >= 0:
                    sgraph := graph + "/special=" + special_kind_name(n.special_kind)
                    sidx := m4_vc_append(m4_special_csr_kind(n.special_kind), fnode, name_ni, line, col, sgraph, m4_placement_gen("special-semantics", n), si, n.placement, pcode, pmsg)
                    m4_vc_set_link(sidx, midx, 4)   // hdfg_to_mapping
        si = si + 1
    // Capability-gap obligations for the six S27 registry kinds. They are global
    // (no region uses them in the current pipeline) and unsupported because no
    // capability is registered and no certificate exists.
    special_name_ni := str_intern("special-semantics")
    k: mut = 0
    loop:
        if k >= NC_SPEC_KIND_COUNT:
            break
        cgraph := "capability#" + special_kind_name(k)
        m4_vc_append(m4_special_csr_kind(k), -1, special_name_ni, 0, 0, cgraph, "special-semantics", -1, -1, "", "")
        k = k + 1
    // M4-PC: certified FIXPT/MUTUAL classifications use CSR1 kinds 7/10/16 with
    // a DEPS proof_lemma edge. No receipts are produced by the current pipeline,
    // so this is a no-op today; the interface is exercised by pc_selftest.
    pc_append_csr_obligations()
    return 1
