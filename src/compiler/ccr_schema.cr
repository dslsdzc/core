// === ccr_schema.cr ===
// Record layouts shared by .ccr serialization and the in-memory tables that
// feed it. These constants describe the carrier, not the target machine.

// Type-term entry: six 8-byte fields in memory.
ESZ_TYPE_TERM : int = 48
ESZ_TYPE_TERM_DISK : int = 40
OFF_TT_TAG : int = 0
OFF_TT_A : int = 8
OFF_TT_B : int = 16
OFF_TT_C : int = 24
OFF_TT_D : int = 32
OFF_TT_HASH : int = 40

// Optimization metadata record: header plus up to five register pairs.
OPT_META_STRIDE : int = 64

// ── .ccr v12 wire schema (spec §3; v12 extends ENT, 8 segments) ─────────
// These constants name wire-format roles and fixed record sizes in the
// carrier file. They are neither language types nor target widths, and they
// imply no machine convention. ccr_io.cr writes this schema; v11 and older are
// rejected outright (a stale `.ccr` is rebuilt from source, never patched).

CCR_V12_VERSION : int = 786432      // 0x000C0000
CCR_V12_SEG_COUNT : int = 8
CCR_V12_SEG_STR : int = 1
CCR_V12_SEG_TYPE : int = 2
CCR_V12_SEG_IFACE : int = 3
CCR_V12_SEG_SYM : int = 4
CCR_V12_SEG_NOD : int = 5
CCR_V12_SEG_ENT : int = 6
CCR_V12_SEG_EDG : int = 7
CCR_V12_SEG_CASE : int = 8

// Fixed on-disk record sizes for the graph segments.
CCR_V12_NOD_DISK : int = 40
CCR_V12_ENT_DISK : int = 56
CCR_V12_EDG_DISK : int = 8
CCR_V12_CASE_DISK : int = 24

// v12 ENT record (56B, fourteen 4-byte slots). Slots 0..5 keep the v11 meaning
// so every existing reader keeps its coordinates. Slots 6..13 carry the
// existence-structure fields (S26/E2). A slot is an unsigned 32-bit value on
// the wire; signed roles (var/def/identity node/location ordinal) are read back
// sign-extended. No slot stores a machine address, register number, or byte
// extent: `location` is a logical materialization description and the runtime
// `home` is rebuilt by the allocator after load.
//   0 var_id           i32  variable id (-1 = anonymous entry)
//   4 version          u32  1-based version within the identity group
//   8 def_nod          i32  defining NOD id (-1 = no generating method)
//  12 live_start       u32  existence interval start (inclusive)
//  16 live_end         u32  existence interval end (half-open)
//  20 flags            u32  ENT feature word (bit0 retired in v12)
//  24 identity_kind    u32  EXIST_IDENTITY_*
//  28 identity_id      i32  var id or producing NOD id
//  32 recipe           u32  EXIST_RECIPE_*
//  36 authority        u32  EXIST_AUTHORITY_*
//  40 location_kind    u32  EXIST_LOCATION_*
//  44 location_ref     i32  logical descriptor within the class (-1 = none)
//  48 persistence      u32  EXIST_PERSISTENCE_*
//  52 replicability    u32  EXIST_REPLICABILITY_*
CCR_ENT_VAR : int = 0
CCR_ENT_VERSION : int = 4
CCR_ENT_DEF : int = 8
CCR_ENT_LIVE_START : int = 12
CCR_ENT_LIVE_END : int = 16
CCR_ENT_FLAGS : int = 20
CCR_ENT_IDENTITY_KIND : int = 24
CCR_ENT_IDENTITY_ID : int = 28
CCR_ENT_RECIPE : int = 32
CCR_ENT_AUTHORITY : int = 36
CCR_ENT_LOCATION_KIND : int = 40
CCR_ENT_LOCATION_REF : int = 44
CCR_ENT_PERSISTENCE : int = 48
CCR_ENT_REPLICABILITY : int = 52

// Existence-structure value domains (S26/E2, materialization-space.md). These
// are semantic classes carried by the slots above. `recipe` is the only field
// with a producer today: an entry with no defining node has no in-graph
// generating method and is therefore unrecomputable. `authority`, `location`,
// `persistence`, and `replicability` have no analysis producer yet; the writer
// emits the documented baseline (single authority, unassigned location, free
// persistence for recomputable entries, transfer-required otherwise) and the
// fail-closed replicability value (forbidden) until linear/affine analysis
// lands. Load-side validation enforces the two field relations:
//   recipe = unrecomputable => persistence in {transfer-required, externally-owned}
//   replicability = forbidden => authority = single
EXIST_IDENTITY_VAR : int = 0   // named variable identity (id = var_id)
EXIST_IDENTITY_NODE : int = 1  // anonymous constant (id = producing node)
EXIST_IDENTITY_EXPR : int = 2  // anonymous non-constant expression result (id = producing node)

EXIST_RECIPE_RECOMPUTABLE : int = 0
EXIST_RECIPE_UNRECOMPUTABLE : int = 1

EXIST_AUTHORITY_SINGLE : int = 0
EXIST_AUTHORITY_SHARED_READONLY : int = 1
EXIST_AUTHORITY_UNRESOLVED : int = 2

EXIST_LOCATION_UNASSIGNED : int = 0
EXIST_LOCATION_FRAME : int = 1
EXIST_LOCATION_REGISTER_CLASS : int = 2
EXIST_LOCATION_SHARED_CELL : int = 3
EXIST_LOCATION_DEVICE_ENDPOINT : int = 4
EXIST_LOCATION_EXTERNAL_ENDPOINT : int = 5

EXIST_PERSISTENCE_FREE : int = 0
EXIST_PERSISTENCE_TRANSFER_REQUIRED : int = 1
EXIST_PERSISTENCE_EXTERNALLY_OWNED : int = 2

EXIST_REPLICABILITY_FREE : int = 0
EXIST_REPLICABILITY_READONLY_SHARE : int = 1
EXIST_REPLICABILITY_FORBIDDEN : int = 2

// CASE record (24B): value i64, kind u32, str index i32, target NOD id i32,
// flags u32. The target names an IR_LABEL node; CASE carries no width, byte
// extent, or target layout fact. CCR_V12_CASE_DISK is the one canonical record
// size used by size calculation, writer, and loader.
CCR_CASE_VALUE : int = 0
CCR_CASE_KIND : int = 8
CCR_CASE_STR : int = 12
CCR_CASE_TARGET : int = 16
CCR_CASE_FLAGS : int = 20

// CASE semantic kinds. VALUE covers int/bool/char literals, ENUM covers enum
// variant tags, STRING names a STR entry, and DEFAULT is the fall-through arm.
CCR_CASE_KIND_VALUE : int = 0
CCR_CASE_KIND_ENUM : int = 1
CCR_CASE_KIND_STRING : int = 2
CCR_CASE_KIND_DEFAULT : int = 3

// v12 header flags (spec §3.1). They describe program properties only; no bit
// carries raw-int, external-binary-interface, or target identity.
//   bit 0 PORTABLE   no raw/FFI/external-binary boundary
//   bit 1 SYSTEM     contains a system boundary node (or raw-int build mode)
//   bit 2 CONCURRENT contains concurrency/execution-policy nodes
//   bit 3+ reserved, must be zero
CCR_FLAG_PORTABLE : int = 1
CCR_FLAG_SYSTEM : int = 2
CCR_FLAG_CONCURRENT : int = 4
CCR_FLAG_KNOWN_MASK : int = 7

// v12 NOD semantic flags. These are node features, not target facts: no bit
// carries a machine extent or physical location. corearch reconstructs those
// from the semantic type and the active target layout.
//   bit 0  IR_BOUNDS_CHECK: bound is a runtime value (legacy tk == 1)
//   bit 1  reserved (retired IR_SPAWN dynamic flag)
//   bit 2  IR_DEREF/IR_STORE_PTR: runtime allocation bound is present
CCR_NOD_FLAG_DYNAMIC_LIMIT : int = 1
CCR_NOD_FLAG_RUNTIME_PTR_BOUNDS : int = 4
CCR_NOD_FLAG_KNOWN_MASK : int = 7
