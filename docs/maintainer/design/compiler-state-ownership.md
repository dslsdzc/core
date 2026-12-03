# Compiler Driver, Session and State Ownership

Status: accepted architecture direction (2026-12-03). This document defines the
target organization for the Core compiler driver and the migration rules away
from the current global-mutable-state implementation. It does not claim the
migration is complete.

## 1. Decision summary

Core uses a **Compiler Driver + Compilation Session + in-process compiler
services** architecture:

- One Driver owns CLI intent, workspace loading, build planning, stage
  scheduling and the artifact gate.
- One `CompilationSession` owns one compilation task's mutable state. Sessions
  are isolated and may run concurrently in one process.
- Compiler services (frontend, checks, HDFG, derivation, analysis, mapping,
  validation, encoding) are in-process modules with explicit inputs/outputs.
- The McTT kernel remains an independent verification trust boundary.
- The target backend remains a separate process behind the existing `.ccr`
  contract (ADR-0004), invoked through a structured BackendRunner, not shell
  string concatenation.
- External SMT solvers are separate processes; solver success is not trusted
  without a McTT-checkable certificate.

Macros and per-stage sub-compilers are not used to organize the pipeline.

## 2. Hard state rules

1. No global mutable variable may hold project, compilation, AST, IR, HDFG,
   analysis, mapping or backend state.
2. Every mutable value belongs to a `Workspace`, `CompilationSession`,
   `ModuleContext` or another object with an explicit lifetime.
3. Stages exchange data through explicit typed inputs and outputs; no implicit
   global side channels.
4. Contexts are split by responsibility and lifetime; no single giant context.
5. Analyses, caches and derivation evidence have an owner, dependencies and
   invalidation rules.
6. Independent `CompilationSession`s are isolated and may run concurrently.
7. Failure, cancellation and repeated compilation must not contaminate other
   sessions.
8. Immutable constants and proven process-wide read-only data may be shared.
9. Wrapping the old globals in a “session” object is not an implementation of
   this architecture.
10. The design must preserve Core V6 semantics and the existing verification
    boundaries.

## 3. Target object graph

```
Driver
 ├─ CliIntent
 ├─ WorkspaceLoader ──> Workspace
 ├─ BuildPlanner    ──> BuildPlan
 ├─ Scheduler      ──> CompilationSession
 └─ ArtifactGate

CompilationSession
 ├─ WorkspaceRef
 ├─ Diagnostics
 ├─ FrontendContext      tokens, AST, symbols, types
 ├─ GraphContext         HDFG nodes/edges/regions
 ├─ DerivationContext    graph facts, classification evidence
 ├─ AnalysisContext      solution space, existence lattice, pointer/region facts
 ├─ MappingContext       mapping plan tree, capabilities, obligations
 ├─ ValidationContext    VCs, certificates, receipts
 ├─ EncodingContext      .ccr construction, layout decisions
 └─ CacheContext         query keys and invalidation records
```

Contexts are owned by the session. A stage receives only the contexts it needs;
it does not reach into a global table.

## 4. Pipeline and scheduler

The Driver builds a `BuildPlan` from the requested operation and output kind.
A plan names required stages, stage dependencies and output requirements. The
scheduler executes the dependency graph, not a fixed pass queue.

Two graph-check windows remain distinct:

- construction/closure checks, run as soon as their declared completeness
  condition holds;
- deferred checks, run after complete graph derivation.

Complete graph derivation is a mandatory barrier. Local queries cannot replace
it. Analysis results may be incremental, cached-full or freshly recomputed;
incrementality is not an architecture goal by itself.

## 5. Query and analysis rules

- HDFG is the authoritative semantic graph; the query dependency graph is a
  separate compiler-internal computation graph.
- Analyses are objects with input scope, dependencies, result, completeness,
  invalidation rules and cache policy.
- A Transform declares input/output representation, preconditions, preserved
  analyses, invalidated analyses and verification obligations.
- Missing dependencies force conservative invalidation or recomputation.

## 6. Migration phases

| Phase | Work | Exit |
|---|---|---|
| S0 | Inventory mutable globals; enforce an exact baseline allowlist | audit test green, list checked in |
| S1 | Session skeleton and lifecycle; no behavior change | one session owns empty contexts; multi-session creation test |
| S2 | Diagnostics + SourceManager/Workspace ownership | diagnostics and files no longer global; failure isolation test |
| S3 | Frontend contexts (tokens, AST, symbols, types) | two frontends in two sessions do not interfere |
| S4 | HDFG, derivation and analysis contexts | graph/analysis state session-owned; concurrent tests |
| S5 | Mapping, validation, encoding, backend runner | mapping and encoding state session-owned |
| S6 | Delete the global table, remove allowlist, full bootstrap + concurrent/failure/cancel tests | audit list empty, all acceptance tests pass |

Each phase is a separate reviewable change. No phase may “wrap” old globals to
claim completion.

## 7. Acceptance

- Source audit shows no hidden mutable compiler state outside the approved
  immutable/read-only set.
- Two independent `CompilationSession`s compile concurrently without
  interference.
- Repeated compilation in one session is deterministic; failure and
  cancellation leave no state that contaminates a later task.
- Full self-host bootstrap remains byte-identical where required, and the
  existing M0–M4 corpora stay green.
- Backend invocation uses structured argv and checks the backend contract.
- McTT remains the only final proof trust root.

## 8. Current baseline

The audit baseline is `tests/harness/compiler_state_baseline.txt`. The initial
inventory is 1110 mutable globals across `src/compiler/*.cr` (617 in `globals.cr`). The baseline is
an exact allowlist: adding a mutable global fails the audit, and removing one
requires deleting its baseline line in the same change.
