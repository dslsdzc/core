# tests/m4 — V6 M4 (metaprogramming, syntax extension, non-causal mapping)

This directory holds the M4 checks. Both runners are wired into
`src/ci/selfhost_tests.list` (`tests/m4/run.py`, `tests/m4/test_noncausal.py`)
and classified by the `m4` area in `src/ci/areas.toml`.

Current measured state (2026-12-01): `run.py` **104 passed / 0 failed**
(including 7 properties) and `test_noncausal.py` **170 passed / 0 failed**.
Green means the listed checks pass; it does **not** mean M4 is complete. The
per-batch sections below state what is implemented and what is still missing
(notably non-cpu execution/migration, `@graphInfo`/`@existenceInfo`/annotation
queries staying Unknown, and generated type/enum/interface declarations).

Execution-mapping status at the same date (details in the batch sections):

| Area | State |
|---|---|
| Placement (task-23/24) | Function/Region `@[executionDomain]` family maps to `MappingPlanNode`; CSR1 mapping_preservation/encoding_correctness PROV + PLACE-* DIAG; non-final placement stays UNKNOWN/NON-EXECUTABLE. Not a codegen input; non-cpu execution/migration still absent. |
| Core.toml execution (task-26/27) | `[execution] default` + `[execution.domain.<id>] backend/device/alias/available`; ED04/ED05/ED06; config hash in the IR cache key. |
| apx (task-25) | `@[apx]`/`@[!apx]`/`@[-apx]`/`@[!-apx]` feed Approximation eligibility/forbid/required blockers and `apx_authorization`; no error bound or certificate. |
| CPU↔CPU fake heterogeneity (task-28) | Two backend=cpu logical domains; REQUIRING the remote one is PLACED with no device code; ELF/`.ccr` byte-identical; CSR placement text records domain/device/backend. |

## Non-causal skeleton

    python3 tests/m4/test_noncausal.py

Requires `build/corec` (`nice -n 19 python3 build_selfhost_native.py`). The suite
runs `corec cir FILE --dump-classification` (read-only) and checks the M4
sections appended to the M1 classification channel:

- `[solution-space]` — one S24 typed-assignment model per SG region;
- `[mapping-class]` — the seven S25 result classes and their component triples;
- `[mapping-policy]` — applicability / evidence / authorization / capability /
  selection rule for every class;
- `[mapping-candidate]` — structurally applicable candidates with prerequisites;
- `[mapping-plan]` — one S25 plan node per SG region: selected class, evidence
  state, blocking reason, subtree aggregate;
- `[special-semantics]` — the S27 capability registry and forbidden shortcuts;
- `[special-binding]` / `[special-obligation]` — region-to-semantics bindings and
  instantiated certificate obligations (empty by default);
- `[m4-selftest]` — fixed-case checks of the pure rules and the APIs.

State of this batch (do not over-read the green result):

| Item | State |
|---|---|
| SolutionSpace object (S24 fields, region identity, graph fingerprint) | skeleton, all properties UNKNOWN |
| Seven mapping classes as objects | present, with S25 component table |
| Candidate generation (Exact/Causalization/Approximation/Degradation/Delegation) | rule layer present |
| Actual selection | clean causal region becomes Exact with an **open** semantics-preservation obligation; partial classification stays UNKNOWN |
| Tree composition (UNKNOWN priority, Non-executable propagation) | implemented and self-tested |
| Evidence discharged / Verified | never (no verification-kernel hand-off) |
| Non-executable producer | absent (needs an impossibility proof) |
| Authorizations / capability registration | APIs + region-scoped tables; real pipeline registers nothing |
| Special semantics region binding + obligation instantiation | APIs present; no automatic detection yet |
| Constraint predicate nodes / C(x) | still absent from the M1 graph facts |
| FIXPT / MUTUAL classification | still never emitted, so there is no real Causalization/Approximation/Degradation/Delegation input |

Summary: candidate generation, selection gates, tree composition,
region bindings and obligation instantiation exist and are tested; every selected
mapping still owes an unchecked certificate, no mapping is Verified, and the
non-causal evidence needed for the weaker classes is not produced by the M1
classifier yet.

## `@comptime` deterministic evaluator (`tests/m4/run.py`)

    python3 tests/m4/run.py
    python3 tests/m4/run.py --case comptime
    python3 tests/m4/run.py --list

This is a separate, independently judged corpus (task-12) for the build face
(`corec check` / `corec build`). It does not assert the non-causal skeleton
above.

### Evaluated subset and failure contract

- Expression `@comptime(expr)` and block/top-level `@comptime:` regions.
- Values: int, bool, string, records, lists, unit. Operations: `-`, `!`,
  arithmetic/comparison/logical binary operators, `if`, block `let`, `return`,
  ordinary Core function calls and recursion (including mutual recursion).
- Success rewrites the call/block to a literal (or unit no-op) before IR
  generation; the `judge=ir` case asserts the folded constant and the absence of
  the runtime call. `ir_gen` additionally fails closed (ICE) if a `@comptime`
  node ever reaches it.
- Failure is always a CT0x diagnostic, never a runtime fallback:
  - `CT01` unsupported construct / non-int-bool-unit result / division by zero;
  - `CT02` fuel or call-depth budget exhausted (reports used/limit);
  - `CT03` runtime state, extern/FFI, mutation, I/O, unsafe, concurrency or
    address operation;
  - `CT04` invalid reflection query (forbidden `@decls` scope).
- A rejected build writes no artifact.

### S17 reflection schema (compile-time values)

All nine queries return a **versioned record** (`schema=1`) with explicit tagged
state (`state`: 0 Known / 1 Unknown / 2 NotApplicable), a `reason` code and an
independent `partial` flag. The canonical observation channel is the
compile-time `inspect(value)`, which prints `[comptime] inspect rec(...)` during
checking. Queries are read-only; they never mutate the AST, graph or Entry.

| Query | Known facts in this batch | Unknown/NA facts |
|---|---|---|
| `@typeInfo(TypeOrExpr)` | schema, kind (base/struct/enum/interface), name/name_len, field/method/variant counts, size, align | type not resolvable leads to Unknown(reason 1) |
| `@fields(TypeOrExpr)` | per-field FieldInfo records: name, has, offset, width, index | non-struct leads to NotApplicable(reason 2) |
| `@field(TypeOrExpr, "name")` | has/offset/width/index for an existing field; `has=0` is a known negative | non-struct leads to NotApplicable(2) |
| `@hasField(TypeOrExpr, "name")` | Known bool value | non-struct leads to NotApplicable(2) |
| `@decls(scope)` | current module (fileid identifier) declaration list, or a declaration reference | forbidden/executable scope gives CT04 |
| `@graphInfo(expr)` | — | Unknown(reason 4), partial=1 (HDFG not built during checking) |
| `@existenceInfo(value)` | — | seven fields each Unknown(reason 5), partial=1 |
| `@annotationsOf(expr)` | — | Unknown(reason 6), partial=1 |
| `@obligationsOf(expr)` | — | Unknown(reason 7), partial=1 |

`@decls` ScopeExpr accepts only the current module identifier, an explicit
module path resolved by `lib_find`, or a declaration reference. Arbitrary
executable filter expressions are rejected with CT04 (S17).

### Deterministic resource policy (fuel and depth)

- Default fuel is derived from the AST size of the `@comptime` expression plus
  the bodies of the ordinary functions reachable from it:
  `fuel = clamp(1_000_000, 1000 * reachable_nodes, 100_000_000)`.
- Default call-depth limit is derived from fuel:
  `depth = clamp(256, fuel / 1000, 8192)` (so the default cap is 1000 calls for
  a small program). No wall clock, memory or randomness participates.
- Overrides (explicit policy, not language semantics):
  - `--comptime-fuel N` or `--comptime-fuel unbounded` (space-separated form;
    the shared CLI parser does not accept `--flag=value`);
  - `--comptime-max-depth N`;
  - environment `CORE_COMPTIME_FUEL` / `CORE_COMPTIME_MAX_DEPTH`.
  Unbounded fuel is only available through an explicit opt-in.
- Explicit overrides are mixed into the incremental-cache key
  (`_ctf<fuel>_ctd<depth>`), and default derivation is deterministic from the
  source (already covered by the function fingerprint's source hash).
- `CT02` reports used and limit; there is no automatic retry after a resource
  failure, and exhaustion is never interpreted as `false`, an empty solution or
  "does not exist".
- `CORE_COMPTIME_TRACE=1` prints a deterministic evaluator trace (debug only).

### Not in this batch

- `@comptime:` declaration generation (§17.4): block/decl bodies execute for
  validation/inspection, but generated declarations are not inserted into the
  program.
- Compile-time `match`, loops, mutation of compile-time locals and compound
  runtime values are outside the subset.
- `@annotationsOf` / `@obligationsOf` do not yet read the parsed function labels
  or spec-obligation tables; they stay explicitly Unknown.
- `syntax(...)` and execution-domain **minimal** rules are implemented in the
  third batch (see below); full macro categories/hygiene and region-level
  domains remain open.
- `tests/m4/run.py` is wired into `src/ci/selfhost_tests.list` (see the top of
  this file); this batch keeps the corpus independently judged.

## M4 batch 3: syntax rules and execution domains

### Minimal `syntax(...)` expression rules

Supported subset (explicitly not a full macro system):

- category `expression` only; `statement`/`declaration`/`pattern`/`operator`
  rules are rejected with `SX01`;
- pattern = ordered sequence of **string literals** and `name: Identifier`
  captures; a pattern must start with a string literal; `Expr`/`Layout` capture
  categories are rejected with `SX01`;
- `=>` expansion is one ordinary Core expression over literals, identifiers,
  unary/binary operators, calls and field/index projections; other expansion
  constructs are rejected with `SX04`;
- matching is token-exact at expression position, scoped to the rule's defining
  file (import-scope visibility is a known gap);
- two rules matching one call site are `SX02`;
- captured identifiers keep their **call-site** binding (hygiene rule for
  captures). Rule-introduced local bindings and their renaming are not part of
  this subset (no `let` in expansions);
- a global expansion budget of 1024 expansions is enforced (`SX03`); the
  regression generator in `run.py` exceeds it deliberately.

### Function-level execution domains (§16.7)

- `@[executionDomain(x)]` means PREFER, `@[-executionDomain(x)]` means AVOID (advisory;
  a missing target falls back and is not a diagnostic).
- `@[!executionDomain(x)]` means REQUIRE; `@[!-executionDomain(x)]` means FORBID.
- Registry: `cpu` is always available; `CORE_EXECUTION_DOMAINS=a,b` adds
  deployment-provided logical domains (comma separated).
- Diagnostics:
  - `ED01` required domain is not provided by the deployment;
  - `ED02` conflicting directives (two distinct REQUIRE targets, or one target
    both required and forbidden);
  - `ED03` the forbidden set covers every available domain (no legal target).
- No execution-domain label means AUTO.
- Region-level `@executionDomain(...)` annotations and physical placement remain
  gaps (parsed/dropped); only function-level labels are validated in this batch.

## M4 batch 4: `@comptime:` declaration generation (§17.4)

Minimal subset: a **top-level** `@comptime:` region may declare functions; the
declaration is materialized only when compile-time execution reaches it.

```core
@comptime:
    if true:
        fn chosen(x: int) -> int:
            return x * 2

fn main() -> int:
    return chosen(21)     // 42
```

Contract and boundaries:

- **Activation**: every generated function starts hidden. The checker runs the
  declaration-generating blocks before `collect_decls`; reaching an
  `EXPR_COMPTIME_FN` marker unhides that function. `if` branches therefore decide
  generation (`if false` leaves the declaration hidden; a call then reports
  `N06`).
- **Scope/naming**: generated functions belong to the defining module (same
  `lib_of_line`); the name is the literal identifier in the source (no dynamic
  string names). A name that conflicts with an existing function or type is
  `CT05`; a region may generate at most 64 declarations (also `CT05`).
- **Only referenced/exported materialize**: after collection the checker marks
  generated functions referenced by a call or `fn.name` (and exported ones);
  `ir_gen` skips active generated functions with no reference. `check` still
  type-checks generated bodies.
- **Top-level only**: a generated declaration inside a function-body region is
  `CT05` (the parser accepts the syntax; the checker rejects the stage).
- **Fail-closed**: a generation block whose compile-time execution fails emits
  the normal CT0x diagnostic and activates nothing; inactive declarations are
  hidden before collection, so no runtime fallback exists. A marker reaching IR
  generation is an ICE.
- **Budget/identity**: generation runs under the existing `@comptime` fuel/depth
  policy and the same 64-declaration cap. The block source text is part of the
  function/cache identity (the incremental cache hashes every graph file), so a
  changed generated body recompiles; a property in `run.py` checks this.
- **Not in this batch**: generated `type`/`enum`/`interface` declarations,
  generated methods/impls, re-analysis loops for declarations that change
  already-analysed regions, public export of generated functions, and the V6 AST
  face (`check --v6` remains syntax-only).

## M4 batch 5: remaining reflection facts

### `@annotationsOf(fn)` — Known from function labels

For a resolvable function reference (`name` or `fn.name`), the query returns the
function's parsed `@[...]` labels read from the parser's label side table:

- each item: `name` (string), `strength` (0 PREFER, 1 AVOID, 2 REQUIRE,
  3 FORBID), `scope` (0 = function), plus `domain` for execution-domain labels;
- no labels on an existing function = Known empty list (a fact, not Unknown);
- an unresolvable reference or a non-function declaration = Unknown(reason 6).

### `@obligationsOf(fn)` — Known from the spec side table

For a resolvable function, returns one item per `#check`/`#ensure`/`#invariant`/
`#variant` row attached to that function:

- `kind` (0 check, 1 ensure, 2 invariant, 3 variant), `line`, `status`
  (0 unproved, 1 green, 2 red);
- a function with no spec rows = Known empty list;
- unresolvable reference = Unknown(reason 7).
The rows are read after `spec_check_all`, so constant status is populated.

### `@graphInfo(expr)` — phase split

- Check face: the HDFG does not exist yet, so `state=Unknown`, reason 4,
  partial=1; nodes/edges/classification are nested Unknown. No fabrication.
- Build face: after `df_state_finalize()`/DCE, top-level `@comptime:` blocks that
  query `@graphInfo` are executed again (the check face keeps its Unknown
  result). They report `state=Known`, partial=1, `nodes`, `edges`, `regions`;
  four-dimensional classification stays a nested Unknown because the classifier
  has not run on this channel.

## CSR1 mapping obligations (task-14)

The build path (`corec build ... --emit-csr` / `-s`) appends M4 obligations to
the CSR1 sidecar. The check path (`--csr-out`) has no HDFG, so it stays exactly
as before (no M4 rows).

Per selected mapping region (user translation-unit functions only):

- `mapping_preservation` (kind 8), result `unsupported`, encoding `unsupported`;
- `encoding_correctness` (kind 9), same result, with a `mapping_to_encoding`
  (edge_kind 5) dependency from the kind-8 row;
- a per-region special-semantics certificate row when the region is bound
  (kind 10 fixed_point / 11 approximation_bound / 13 coinduction /
  15 delegation_contract / 16 other), with an `hdfg_to_mapping` (edge_kind 4)
  dependency.

The six S27 registry kinds also produce global capability-gap obligations with
the same kind mapping and `result=unsupported`. No evidence index, no `CERT`,
and no `proved` is ever emitted by this bridge: the CSR loader still reports
`verified=0 trust=stub-not-trust-root` unless a kernel-checked source proof
exists for a source VC.

Source path, graph digest, function context and dependencies are carried by the
standard PROV/CTXT/DEPS sections; the graph digest covers the region identity and
its M1 classification facts (`dep/loop/rel/know`). Mapping rows assume nothing
(no kind-1/2 DEPS edges), which keeps their assumption digest consistent with
the CSR1 identity formula.

Still missing: source-to-HDFG VCs (so the `source_to_hdfg` edge kind cannot be
emitted yet), automatic special-semantics detection (bindings are API-only), and
any McTT encoding/proof of a mapping obligation.

## M4 batch 6: generated enums (task-17 minimal)

A top-level `@comptime:` region may also declare an `enum`; the declaration is
materialized only when compile-time execution reaches it.

```core
@comptime:
    enum Color:
        Red, Green
    fn pick() -> Color:
        return Green()

fn main() -> int:
    c := pick()
    return match c:
        Red => 7, Green => 8
```

- Parser: the existing top-level enum parser runs inside the comptime region and
  produces an `EXPR_COMPTIME_ENUM` marker (EnumInfo index); the enum and its
  variant constructors are registered in the enum side table.
- Checker activation: generated enums start hidden; `gen_prepass` executes the
  declaration path before `collect_decls` and unhides reached markers. Hidden
  enums are skipped by `collect_decls`, `find_enum`, variant-constructor
  registration and type resolution, so an inactive generated enum behaves as if
  it was never declared (`N01` on a use; `N06`/`N07` depending on the reference).
- Naming/limits: generated enum names are source literals; collision with an
  existing enum/struct/interface/function is `CT05`; the 64 generated-declaration
  cap is shared with generated functions (`CT05`).
- IR materialization: enums have no function body; none of their constructors
  are registered when hidden. Only type rows used by compiled code are emitted,
  so an unreferenced active enum adds no runtime artifact.
- Fail-closed / budget / cache identity match generated functions: execution
  failure emits CT0x and activates nothing; execution uses the same comptime
  fuel/depth; the block text is in the source hash and participates in cache
  identity.
- Not in this batch: generated `type` aliases/structs/interfaces, generated
  methods/impls, cross-module export, and the V6 AST face.

## M4 batch 7: generated types and interfaces (task-17 second batch)

Inside a top-level `@comptime:` region the build parser now also accepts:

- `type Name = <...>` — a relation/struct declaration (registered as a struct;
  the alias form `type Name = T` uses the type-alias table);
- `interface Name:` — an interface declaration (methods registered in the
  interface table).

They work like generated functions/enums:

- parser emits `EXPR_COMPTIME_TYPE` (data = 0 struct / 1 alias) or
  `EXPR_COMPTIME_IFACE` markers; the existing top-level parsers build the fact
  tables;
- `gen_prepass` hides every generated struct/alias/interface before
  `collect_decls`, then unhides only markers reached during comptime execution;
- hidden entries are skipped by `collect_decls`, `find_struct`, `find_enum`,
  `find_iface` and alias registration, so inactive declarations behave as if
  absent (a use reports the normal undefined-type diagnostic);
- name collision with any existing struct/enum/interface/alias/function is
  `CT05`; the shared 64 generated-declaration cap also covers these markers;
- execution failure emits CT0x and activates nothing (fail-closed), uses the
  same comptime fuel/depth policy, and the block text participates in the
  source/cache identity.

Reflection visibility: an **active** generated struct/enum/interface is visible
to `@typeInfo`/`@fields` with Known facts (kind, name, field/variant/method
counts; generated enum variants appear in `variant_count`). A generated struct
reports its fields through `@fields`. Inactive generated types stay invisible.

Not in this batch: generated struct construction/use from runtime code is left
to the existing parser/checker semantics (no new lowering), generated methods /
impls, generated type aliases in public signatures, cross-module export, and the
V6 AST face.

## M4 batch 8: generated impl/methods, struct runtime, alias semantics

- Generated `impl Type:` inside a top-level `@comptime:` region: the existing
  top-level impl parser builds the method FuncInfos and impl-for rows; the
  parser emits `EXPR_COMPTIME_IMPL` (first FuncInfo + method count). Method
  functions join the generated-function hidden set, so an inactive impl's
  methods are invisible (a method call then reports the normal type/name
  diagnostic, currently TF01).
- Activation reaches every method in the marker; method references are marked
  by matching the call's method name against the generated mangled
  `Type.method` suffix, so `ir_gen` materializes only referenced methods.
  `p.sum()` over a generated struct/impl closes end-to-end (exit 42).
- Generated struct runtime: `Point { x = a, y = b }` and field access
  `p.x + p.y` work over a generated relation/struct type.
- Generated alias: `type MyInt = int` + generated `fn bump(x: MyInt)` works at
  runtime; `@typeInfo(MyInt)` resolves to the underlying `int` (kind=0, base).
- Same fail-closed/64-cap/cache-identity rules as other generated declarations.

Not in this batch: generated interface implementation/`impl I for T` bodies with
generated interfaces, method overload conflict subtleties, cross-module export,
and the V6 AST face.

## M4 batch 9: generated interface reflection; `impl I for T` status

- Generated `interface` declarations are visible to `@typeInfo` with Known facts
  (kind=3, method_count from the interface method table). Covered by
  `comptime_generate_interface_reflect`.
- Generated `impl I for T` inside `@comptime:` is parsed, its method FuncInfos
  join the generated-function hidden set, and the checker accepts the impl
  (`check` face green; inactive impl hides the method and a call reports the
  normal diagnostic).
- **Closure**: activating an `EXPR_COMPTIME_IMPL` now records every method
  FuncInfo in an independent materialized set (`g_gen_impl_bits`). `ir_gen`
  bypasses the reference check for those fi, so the whole method group is
  materialized with the activated impl (no reference-scan heuristic). Verified:
  `Box.area@Shape` is present in the IR and the generated
  I/T + impl + runtime method call returns 40.
- Missing interface methods report TF08; duplicate generated methods report
  CT05 (plus the normal duplicate-function diagnostic).

## M4 batch 10: generated declaration export/visibility (task-17 fifth batch)

- `pub` is accepted on generated declarations inside a top-level `@comptime:`
  region: `pub fn`, `pub type`, `pub enum`, `pub interface`, `pub impl`. The
  parser consumes the modifier and reuses the normal pub/export path
  (`g_v6_pending_pub`, `lib_export_add`); generated functions additionally carry
  the usual `fn_node_is_pub` bit.
- Cross-file fixture `tests/m4/fixtures/genpublib` generates a pub function,
  relation type, enum, interface and an impl for the type. A consumer file
  imports it and, in one closed loop, constructs the generated struct, calls
  the generated function and calls the generated impl method (exit 42).
- Cross-module reflection: `@typeInfo(@fields)` on the imported pub generated
  type/enum returns Known facts through the existing import/visibility paths.
- Inactive generated declarations stay hidden and are not registered by
  `collect_decls`, so they never gain export entries.
- **Visibility gap (baseline)**: plain file imports in this harness share the
  library/visibility context, so a non-pub generated declaration is still
  reachable across imported files exactly like a non-pub ordinary function.
  The "unpub = current module only" negative therefore requires a
  project-mode multi-library fixture (Core.toml package layout); that is not
  covered by tests/m4's single-file runner yet and is recorded as a gap rather
  than asserted.
- Runner support: cases may declare `fixture=<dir>`; files from
  `tests/m4/fixtures/<dir>/` are copied next to the case before compilation.

## M4 batch 11: project-mode generation fixtures (task-17 sixth batch)

Runner: a case may declare `// m4: project=<dir>`; the fixture directory from
`tests/m4/fixtures/<dir>/` is copied to `.work/projects/<dir>` and built with
`corec build <dir>` (Core.toml + local import files). This exercises the
project-mode pipeline instead of a single-file compile.

Covered:

- `genproj`: pub generated fn + pub generated type + generated impl across two
  project files; run exits 42.
- `genprojapi`: public API closure shape — `pub fn make(...) -> PubPoint`
  references a pub generated type; consumer calls `make(...).area()` (42).
- `genprojconflict`: two project files generate a pub type with the same name;
  the project is rejected with CT05 (duplicate/conflicting generated name).
- Inactive/pub rules and hidden/activation remain the same in project mode.

**Cross-library visibility limitation (not asserted)**: this compiler's library
model is path-based and fixed (`@core`, `@std`, `@os`, `@user`; see
`lib_manager.cr`). All files of a project — including `pkg/` files and fixtures —
are owned by `@user`, so a "non-pub generated declaration is invisible to
another library" fixture cannot be expressed with the allowed write scope
(tests/m4 + compiler). A true test needs either a synthetic `@std`-rooted
fixture (adds a stdlib file) or a project-defined library model in
`Core.toml`/`lib_manager` (a separate compiler feature). The visibility
machinery used by generated declarations is the same as ordinary declarations
(`fn_node_is_pub`, `lib_export_add`, `func_visible`), so this is a test-fixture
limitation rather than a generation-specific bypass.

## M4 batch 12: region/statement execution-domain rules (task-12)

Statement-leading annotations before a region/statement are no longer dropped:

```core
fn work() -> int:
    @executionDomain(gpu)      // PREFER (advisory)
    loop:
        break
    return 0
```

- Parser: `skip_stmt_at_annotations` now records `@executionDomain` /
  `@preferredDomain` with direction `-` (AVOID), `!` (REQUIRE), `!-` (FORBID)
  as V6 label nodes. The labels are attached to the next region/statement node
  by matching the recorded token start (`g_region_labels` rows: node, labels,
  owning function). Other statement annotations are still consumed as before.
- Checker `ed_validate_region_labels` reuses the deployment registry:
  REQUIRE missing target gives ED01; conflicting REQUIRE or REQUIRE+FORBID gives ED02;
  FORBID covering every available domain gives ED03. Advisory PREFER/AVOID never
  fail.
- Parent/child composition: a region REQUIRE that differs from the owning
  function's REQUIRE, or that hits the function's FORBID set, is ED02; a region
  FORBID that hits the function's REQUIRE is ED02.
- The annotations produce no IR; validation is check-face only.
- Not in this batch: nested region-to-region parent tracking (only function-to-
  region is composed), physical placement/materialization, and checks that a
  PREFER parent/child mismatch is advisory-only beyond not failing.

## M4 batch 13: nested region composition and single-statement regions

- The parser now records region annotations in a **nesting stack** while parsing
  region bodies: each annotated region row keeps its nearest annotated ancestor
  row. The checker composes hard constraints against that nearest ancestor
  (nearest-ancestor-wins); if none exists it composes with the owning function.
- A child REQUIRE that differs from the nearest ancestor's REQUIRE, or hits its
  FORBID set, is ED02; a child FORBID hitting the ancestor REQUIRE is ED02.
  Soft PREFER/AVOID differences are advisory: no migration/placement is
  implemented, so they do not fail (recorded as an explicit gap rather than a
  silent claim of support).
- Single-statement region forms are covered: an annotation before
  `if cond: expr` / `while cond: expr` attaches to that region and is validated
  (e.g. missing REQUIRE gives ED01, forbid-all gives ED03). Inline `return`/`break`
  bodies are not part of the single-line form supported by the build parser.
- Corpus: 84 cases + 5 properties = 89 checks (up from 85 to 89).

## M4 batch 14: syntax(...) cross-import visibility (task-21, resolved)

- Main-first AST parse order is preserved (function/symbol identity and canary
  unchanged; canary 5/5 after the change).
- An independent pre-registration pass scans imported modules before parsing
  starts. It registers only `/@[!syntax(...)]` rule templates (pattern + `=>`
  expansion) and never creates FuncInfo/type/global declarations.
- Rules are deduped by `(owner fileid, source line)`, so the later full parse of
  the imported module does not add a duplicate row.
- Visibility uses the import closure; unimported modules' rules stay invisible.
  Cross-module rules matching one call site still produce SX02.
- Fixtures: `syntaxlib` positive (exit 42), `syntaxmulti` conflict (SX02), two
  unimported negatives (one importing an unrelated module, one with no imports)
  both N01.
- Limitation: file-level import closure only; re-export metadata is not
  modeled.

## Execution placement (task-23)

`MappingPlanNode` now carries the placement result derived from function and
region `@executionDomain` / `@preferredDomain` labels:

    domain=<name|auto> placement=<PLACED|CANDIDATE|UNKNOWN|NON-EXECUTABLE>
    migration_required=0|1 authority=<compiler|deployment|advisory> capability=0|1
    placement_reason=<auto-cpu|required-cpu|migration-unimplemented|
                      prefer-candidate|avoid-advisory|required-unavailable|
                      no-legal-domain|conflict>

Rules (labels are validated by the existing ED01/ED02/ED03 checker pass):

| label | placement result |
|---|---|
| none | PLACED cpu, authority compiler, capability 1 |
| REQUIRE(cpu) | PLACED cpu, authority deployment |
| REQUIRE(x != cpu), x provided | UNKNOWN, migration_required=1 (cross-domain migration not implemented) |
| REQUIRE(x), x not provided | NON-EXECUTABLE, capability 0 (checker already reports ED01) |
| PREFER(x), x provided | CANDIDATE x, migration_required=1, authority advisory |
| PREFER(x), x missing | CANDIDATE cpu (advisory fallback) |
| AVOID(x) | UNKNOWN, authority advisory (advisory only, no conclusion) |
| FORBID(cpu), another domain available | UNKNOWN, migration_required=1 |
| FORBID(cpu), no other domain | NON-EXECUTABLE, capability 0 (checker reports ED03) |

Region labels are attached to the SG region whose AST node the parser recorded
(`sg_ast_node`); the nearest annotated ancestor wins for REQUIRE/PREFER/AVOID,
FORBID is inherited and unioned with the function-level set. Labels on
non-region statements (e.g. before `return`) are outside placement scope and do
not change any region result.

Because the `.cir` snapshot does not carry the SG-to-AST association, sources with
region labels skip the incremental cache (`cir_cache.cr`); cold and warm trace
the same placement. Function labels do not need the association and stay
cacheable.

Still missing: actual cross-domain execution/migration (all non-cpu placements
stay UNKNOWN) and placement as a code-generation input. Placement **is** written
into CSR1 mapping/encoding obligations (task-24, below).

## Placement in CSR1 (task-24)

On the build path (`--emit-csr` / `-s`) the placement of every user mapping
region is written into the CSR1 obligations:

- `PROV` for the `mapping_preservation` (kind 8) row uses
  `origin_kind=mapping_generated (2)`, scope `region (2)`, the region index in
  `region_local_id`, and a generator name that carries the placement:
  `mapping-plan[domain=...;placement=...;migration_required=...;authority=...;capability=...;reason=...]`.
  The `encoding_correctness` (kind 9) row uses
  `origin_kind=encoding_generated (3)` and `encoding-correctness[...]`.
  Global capability rows use `compiler_inferred (1)` / scope `module (0)`.
- A non-final placement (`UNKNOWN`, `CANDIDATE`, `NON-EXECUTABLE`, including
  cross-domain `migration_required=1`) emits one `DIAG` record per affected
  mapping and encoding obligation: stage `vc_generation (3)`, severity warning
  for UNKNOWN/CANDIDATE and error for NON-EXECUTABLE, code
  `PLACE-MIGRATION` / `PLACE-CANDIDATE` / `PLACE-NON-EXECUTABLE` / `PLACE-UNKNOWN`,
  and the same placement text as the message.
- `DIAG` is optional in CSR1: a build whose mappings are all `PLACED cpu` keeps
  the 11-section layout and no DIAG; only a non-final placement adds the
  12th section. The check path (`--csr-out`, no HDFG) remains 11 sections.
- The OBLG result stays `unsupported` with no evidence/CERT; placement never
  promotes an obligation to `proved`/Verified.

Still missing: execution on a non-cpu domain (all non-cpu placements stay
UNKNOWN), and placement is not yet used by code generation.

## Function-level apx labels in mapping (task-25)

`@[apx]` / `@[!apx]` / `@[-apx]` / `@[!-apx]` are read from the owning
function's label group and stored on every `MappingPlanNode`:

    apx=<none|prefer|require|avoid|forbid|conflict>
    apx_values=<number of value/member apx tags in the region>
    apx_authorization=<none|function|value|function+value>
    apx_override=0|1        (1 only when AVOID was overridden and Approximation won)

Effect on Approximation:

| label | effect |
|---|---|
| `@[apx]` | positive suggestion: Approx is authorized; if an Approx candidate exists it is selected ahead of Exact |
| `@[!apx]` | forced approximation: Approx must be selected; with no Approx candidate the plan stays UNKNOWN with `blocking=apx-required-unavailable` |
| `@[-apx]` | advisory avoid: normal Exact-first order; Approx only if Exact/Causalization are unavailable, and then `apx_override=1` |
| `@[!-apx]` | Approx is banned (candidate `eligible=0`, `apx_ban=1`; if only Approx would qualify the plan is UNKNOWN with `blocking=apx-forbidden`) |
| `@[!apx, !-apx]` | conflicting hard labels: plan UNKNOWN with `apx=conflict`, `blocking=apx-conflict` |

Value/member tags (`x : int, apx = 42`) are counted from the region's
`IR_APPROX` nodes and recorded as `apx_authorization=value` (combined with a
function label as `function+value`). They record authorization only; no error
bound, certificate or proof is fabricated.

Still missing: a dedicated compiler diagnostic code for forced-approximation
unavailability (it is an UNKNOWN plan node + blocker today), region/statement
level apx labels, and any McTT obligation/error-bound generation from `apx`.

## M4 batch 15: Core.toml execution-domain configuration (task-26)

Project `Core.toml` may declare an execution section:

```toml
[execution]
default = "cpu"

[execution.domain.gpu]
backend = "cuda"
device = "0"
alias = "fast"
available = true          # quoted "true"/"false" also accepted
```

- Domains with `available != false` join the deployment registry (in addition to
  `cpu` and `CORE_EXECUTION_DOMAINS`); `available = false` leaves the domain
  unprovided, so REQUIRE reports ED01.
- `alias` resolves to the canonical domain for `@executionDomain(...)` labels
  and region annotations. With a config present, an unknown alias/domain is a
  hard ED04; without a config, the env registry path keeps the existing ED01
  behavior (env remains the fallback).
- Configuration validation is fail-closed with ED05: missing/invalid default,
  default not defined (cpu is built-in), missing backend, duplicate domain, alias
  colliding with a domain/another alias, or unknown keys.
- `default` is validated and is the AUTO fallback domain; it does not fabricate
  placement IR in this batch.
- Cache identity: the same Core.toml content hash already appended to the IR
  cache key now includes the execution section. Property
  `execution-config-cache` builds a project, changes the alias in Core.toml, and
  verifies the rebuild is not served from cache and surfaces ED04.
- Fixtures/cases: `exec_alias` (alias REQUIRE, run 42), `exec_unknown`
  (ED04), `exec_unavailable` (ED01), `exec_baddefault` (ED05), `exec_default`
  (AUTO default, run 42). Corpus: 93 cases + 6 properties = 99 checks.

## M4 batch 16: backend/device consumption in placement (task-27)

- Domain backend decides executability: a REQUIRE domain whose Core.toml
  `backend` matches the target backend (`cpu` for the current x86-64 target) is
  placeable (PLACED, reason `backend-match`); a mismatching/unknown backend is
  UNKNOWN/NON-EXECUTABLE (`backend-mismatch`) and the check face reports ED06.
- Placement text (`m4_placement_text`, used by mapping/encoding/special CSR1
  generator strings) now carries `backend=` and `device=` from the resolved
  canonical domain. No device code is generated.
- `exec_bigcpu` fixture (backend "cpu", device "1") runs 42; `exec_cuda`
  (backend "cuda") is rejected with ED06. The alias fixture now uses a
  cpu-backend domain so alias resolution stays an accept case.
- Env fallback remains for single-file builds without Core.toml.

## M4 batch 17: CPU↔CPU fake heterogeneous placement (task-28)

- Two logical domains can share `backend = "cpu"`: the built-in `cpu` and a
  configured remote cpu domain such as `cpu2` (device "0"/"1"). REQUIRING the
  remote domain is PLACED with no device code.
- Parity: the same source/path built with the two cpu-backend domains produces
  **byte-identical ELF and `.ccr`**. Config-only strings (backend/device/alias)
  are stored as raw strings rather than interned names, so they do not pollute
  the `.ccr` STR table; config hash still keys the incremental cache.
- `--emit-csr` output records the placement: CSR strings contain
  `domain=cpu2`, `placement=PLACED`, `backend=cpu`, `device=1`.
- Property `execution-cpu-parity` builds the shared fixture twice (device 0 then
  1), compares ELF/ccr bytes, and checks the CSR placement text.
- Fixtures/cases: `exec_two_cpu_local` (device 0) and `exec_two_cpu_remote`
  (device 1), both run 42. Corpus: 97 cases + 7 properties = 104 checks.

## M4-PC proof-carrying constraint input (task-44)

The `[m4-pc]` channel and `pc.*` self-test lines expose the receipt gate:

- `ConstraintEvidence`, `ProofCarryingConstraint`, `CertifiedClassification`
  are named relation objects in `src/compiler/proof_carrying.cr`;
- the classifier consumes only a `VerifiedProofReceipt` whose
  graph/constraint/solution identities match the current region. No receipt,
  `unproven`, `unsupported`, identity mismatch, or `candidate_only` leaves the
  M1 UNKNOWN values; candidate results are never promoted;
- the synthetic finite 2-element lattice `{0,1}` self-test proves FIXPT
  (monotone operator, least fixed point), a MUTUAL joint relation, and the
  negative cases (non-monotone, one-sided, no receipt, unproven/unsupported,
  identity mismatch, candidate-only);
- a positive receipt upgrades a real cyclic region to FIXPT (and a
  cross-coupled region to MUTUAL) only for the duration of the self-test; the
  normal channel still reports the M1 values because the pipeline has no real
  receipt producer yet;
- CSR1 uses existing kinds `inferred_property` (7) + `fixed_point` (10) /
  `other` (16) with a proof_lemma DEPS edge. External finite-checker receipts
  stay `unsupported` with no CERT; only kernel-checkable proofs may become
  `proved` + CERT.

Certified classifications consume the plan: a verified FIXPT receipt adds a
Causalization candidate; a verified MUTUAL receipt adds Causalization and
Delegation candidates. Without a receipt the plan keeps `pc=none` and the
existing UNKNOWN/blocking result; candidate-only/unproven receipts never
change the plan. The observable plan token is `pc=none|fixpt|mutual`.

CSR1 TRST records the external finite-lattice trust source explicitly:
`authority=pc-finite-lattice-checker`, `version=1`,
`rationale=finite {0,1} lattice exhaustive check`, `policy=pc-selftest`, with
one `trusted_assumption` DEPS edge (edge_kind=2) from every pc-selftest
obligation to TRST[0]. The kernel-checked CERTs remain separate; TRST is a trust
declaration, not a fabricated `proved` result.

The test-only command `corec pc-selftest -o FILE.csr` emits ten CSR1
obligations (FIXPT: carrier/order/operator/monotone/fixpoint; MUTUAL:
arity/joint/unknown/no_direction/coverage) as closed Nat/bool propositions,
runs the normal McTT translation/proof generator/CERT path, and only registers
`VerifiedProofReceipt` when all ten are proved with CERTs. Independent check:
`python3 tests/kernel/csr_check.py --check FILE.csr --require-kernel`
(uses `build/kernel`). Four FIXPT/one MUTUAL aggregate rows use kinds
7/10/16; the remaining eight are kind 7.

## M4-PC `.pc` producer (`corec pc-verify`)

`tests/m4/pc_specs/*.pc` are internal analysis inputs, **not Core source** and
**not CSR1**. A spec declares `graph`, `region`, `kind FIXPT|MUTUAL`, a finite
chain carrier 2..4, the total chain order, the total operator (FIXPT) or the
full joint table (MUTUAL), and an optional identity. The command validates the
finite lattice and identity, then emits n-dependent obligations (n=2: 10 rows;
n=3: 18 rows):

```
./build/corec pc-verify tests/m4/pc_specs/fixpt_identity.pc   -o /tmp/pc.csr --require-kernel
```

`--require-kernel` invokes `tests/kernel/csr_check.py --check ... --require-kernel`;
only when all n-dependent obligations are proved with CERTs does it print
`certified kind=...` and exit 0. Invalid/incomplete/unproved specs print
`classification=UNKNOWN reason=PCxx-...` and exit 1. Positive/negative fixtures
and the format reference are in `tests/m4/pc_specs/README.md`; the standalone
suite is `tests/m4/test_pc_verify.py`.

## M4-PC source producer (`corec pc-verify-source`)

A narrow ordinary-source recogniser turns finite bool fixed-point loops into
the same ten CSR1 obligations:

```
x : bool, mut = ...
loop:
    y := f(x)          # f: x, bool literals, !, &&, ||
    if y == x:
        break
    x = y
```

and the two-variable MUTUAL variant (`na := f(a,b)`, `nb := g(a,b)`,
`if na == a && nb == b: break`, `a = na`, `b = nb`, with any variable names).
`while true:` is accepted wherever `loop:` is, and functions/nested blocks are
scanned in source order until the first recognised loop. The operator/joint
tables are extracted by evaluating the expression over `{0,1}` with the actual
variable names; unsupported expressions or shapes are not recognised.

Source identity is bound to the file content digest plus the function/loop
position: `graph=source:<file>#<sha256>@<fn>:<line>:<col>` and
`region=line*10000+col`; the computed identity is printed in the
CertifiedClassification and must match any declared `.pc` identity on that
path.

```
./build/corec pc-verify-source tests/m4/pc_specs/source_fixpt.cr   -o /tmp/src.csr --require-kernel
```

Only the kernel-verified all-proved path prints `certified kind=...`; ordinary
`corec check` does not emit any CertifiedClassification and leaves the region
UNKNOWN.

### Receipt flow

```
./build/corec pc-verify-source tests/m4/pc_specs/source_fixpt.cr \
  -o /tmp/src.csr --receipt /tmp/src.pcr --require-kernel
./build/corec check --pc-receipt /tmp/src.pcr tests/m4/pc_specs/source_fixpt.cr
```

The `.pcr` receipt binds `graph`, `region`, computed `identity`,
`source_digest`, obligation count, CSR path, `csr_digest` (SHA-256 of the actual
CSR file) and each obligation/evidence digest. `check --pc-receipt` re-derives
the source digest/identity, checks the CSR content digest, verifies the CSR/CERT
path with `csr_check --require-kernel`, locates the loop region, and only then
registers `VerifiedProofReceipt`; output reports
`[pc-receipt] classification=FIXPT|MUTUAL plan=Causalization`. Any mismatch is
fail-closed (rc=1) with `PC10-source-digest`, `PC12-identity`,
`PC15-csr-digest` or `PC11-missing-cert`; normal `check` without a receipt is
unchanged.

Fixtures: `source_fixpt.cr`, `source_fixpt_const.cr`, `source_mutual.cr`,
`source_fixpt_renamed.cr`, `source_mutual_renamed.cr`, `source_nested.cr`
(positive), `source_bad_op.cr`, `source_bad_shape.cr`, `source_while_false.cr`
(negative). Suite: `tests/m4/test_pc_verify_source.py` (includes receipt
positive/negative cases).

Documentation cross-references: T0-10 “M4-PC 证明携带型约束输入” and
`docs/verifier/csr-format.md` §3.1.1.
