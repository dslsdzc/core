# Crash Diagnostics and Source/CCR Reducer Implementation Plan (Batches 0–1)

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development (recommended) or executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver the first independently useful crash-debugging slice: a Core-native crash diagnostic session that records stage/operation/fault context, plus a standalone program reducer for source and `.ccr` inputs.

**Architecture:** Crash Diagnostics is split into a session/file layer, a compiler trace hook layer, a Fault-mechanism capture hook, and an external supervisor CLI. The reducer is a separate Core executable that treats `corec crash test` as its interestingness oracle. Batches 2–3 of the design (typed HDFG snapshots/replay and the pipeline reducer) are deliberately separate plans.

**Tech Stack:** Core self-hosted compiler (`src/compiler`, `src/os/linux`), `build_selfhost_native.py`, Python selfhost test harness, Linux x86-64.

**Spec:** [2026-12-25-crash-diagnostics-and-reducers-design.md](../specs/2026-12-25-crash-diagnostics-and-reducers-design.md)

## Scope

The design covers three independent subsystems. This plan implements design batches 0–1:

- batch 0: crash records/fingerprints, session store, stage/operation trace, Fault capture, supervisor, `corec crash run/list/show`;
- batch 1: same-failure predicate (`corec crash test`) and the first source/CCR program reducer.

HDFG snapshots/replay (batch 2) and the pipeline reducer (batch 3) get separate plans after this slice is green. Do not add HDFG snapshot formats or a `PipelinePlan` to this plan.

## Global Constraints

- Use `docs/developer/syntax.md` as the V6 authority; do not add language syntax, public `@` builtins, or low-level pointer/word views for diagnostics.
- Version control is `jj` only. Never run `git`. Do not restore, abandon, or roll back files without explicit permission.
- Compile and test with `nice -n 19` (or `cpulimit -l 10`) and bounded timeouts. Do not start a build/test command without a timeout on long runs.
- Use only OS-plan capabilities: process spawn/wait/terminate/timeout, Fault execution-environment handling, and private `NativeStatus`/`DiagnosticRecord`. Do not add `setrlimit`/memory limits, process groups/whole-tree kill, `ptrace`, core-dump parsing, or new public `ExitStatus`/`ExecutionWaitResult` variants. If the Fault carrier needs an OS-plan change, stop and revise the OS plan first.
- `compilerContentIdentity()` is session/replay metadata, never part of the failure fingerprint.
- Normal compilation with no crash session must not write crash files, change exit status, or change compiler artifacts.
- A diagnostic write failure must not turn a normal compile into a failure. A failed checkpoint write must not destroy the last valid checkpoint.
- New Core files must be entered in the correct `build_selfhost_native.py`/`compiler_manifest.py` manifests and in the right order. New Python tests must be registered in `src/ci/run.sh` (`tests/harness/test_ci_hook_coverage.py` checks this).
- Keep the current build/check diagnostic baselines. Any deliberate baseline change must be recorded in the task notes and reviewed; do not hide a new diagnostic.
- The reducer tool is a Core self-hosted executable, not a Python/shell host implementation. It runs outside the compiler process and uses an external oracle.

## Review Focus

1. **Session-off equivalence**: compile results, exit codes, cache files, and `.ccr`/ELF material are identical when `CORE_CRASH_SESSION` is unset.
2. **Diagnostic fault containment**: a crash-store I/O failure, malformed existing session, or partial write cannot abort or corrupt normal compilation.
3. **Failure identity**: different stage/operation/signal/fault-site failures are rejected by the default reducer predicate; timeout and ordinary user diagnostics do not count as interesting.
4. **Validation before acceptance**: source and CCR candidates must re-parse/re-validate and must retain the expected fingerprint; invalid candidates are rejected rather than curated.
5. **Process boundaries**: a backend child crash reaches the parent session; no process-group or tree-kill assumption is introduced.

## File Structure

New compiler-side files:

- `src/compiler/crashModel.cr` — crash record/kind types and fingerprint rules.
- `src/compiler/crashStore.cr` — session directory, event log, failure record persistence.
- `src/compiler/crashFault.cr` — compiler-side Fault capture setup/merge into session records.
- `src/compiler/cli_crash.cr` — `corec crash run/list/show/test`.
- `src/os/linux/stdlib/faultCapture.cr` — Linux execution-environment Fault carrier, a platform extension, not a public `@os` operation.

New reducer-side files (built only into the reducer executable):

- `src/reducer/main.cr`
- `src/reducer/testRunner.cr`
- `src/reducer/chunkReducer.cr`
- `src/reducer/sourceWorkItem.cr`
- `src/reducer/ccrWorkItem.cr`

Modified existing files:

- `src/compiler/main.cr`, `src/compiler/cli_selftests.cr` — command registration and internal selftests.
- `src/compiler/pipeline.cr` — session handle in `PipelineContext`, stage hooks and operation markers.
- compiler/backend entry points — install Fault capture when a session is enabled and record phase boundaries.
- `build_selfhost_native.py`, `compiler_manifest.py` — source manifests and the `corec-reduce` target.
- `src/ci/run.sh` — new selfhost tests.

New tests:

- `tests/selfhost/test_crash_diagnostics.py`
- `tests/selfhost/test_program_reducer.py`

## Task 1: Crash model and fingerprint

**Files:** create `src/compiler/crashModel.cr`; modify `compiler_manifest.py` and `build_selfhost_native.py` manifests; modify `src/compiler/cli_selftests.cr` and `src/compiler/main.cr`; create `tests/selfhost/test_crash_diagnostics.py`.

**Interfaces:**

```text
enum CrashKind:
    | ProcessFailure
    | IceFailure
    | VerifierFailure
    | Timeout
    | ResourceFailure

type CrashRecord = <
    kind: CrashKind
    stage: string
    task: string
    operation: string
    signalNumber: int
    faultInstruction: int
    faultAddress: int
    errorCode: string
    site: string
    compilerIdentity: string
    target: string
>

fn crashFingerprint(record: CrashRecord) -> string
```

`crashFingerprint` uses a deterministic delimiter-separated field encoding. It includes kind, stage, task, operation, signal, fault instruction address, error code, stable site id, and target. It excludes `compilerIdentity`, source line/column, free-form messages, and source node numbers. A missing fault instruction is represented consistently as `0`; validation of which crash class is allowed to have a zero field belongs to the predicate, not the formatter.

**Steps:**

- [ ] Create `tests/selfhost/test_crash_diagnostics.py` with a `test_model_selftest` case that runs `build/corec selftest-crash` and asserts rc=0 plus the required summary line; register the test in `src/ci/run.sh`.
- [ ] Run the test and confirm it fails because the selftest command does not exist.
- [ ] Implement `crashModel.cr` and a `selftest-crash` command in `cli_selftests.cr`/`main.cr` that checks: stage/operation changes change the fingerprint; signal/fault-instruction changes change it; changing `compilerIdentity` does not change it.
- [ ] Add the new file to the compiler manifests in dependency order and run the build; run the new test.
- [ ] Run `timeout 300s nice -n 19 python3 build_selfhost_native.py` and confirm the build remains green with the existing diagnostic baselines.
- [ ] Commit with `jj` (descriptive message; no `git`).

## Task 2: Session store and frontend stage/operation trace

**Files:** create `src/compiler/crashStore.cr`; modify `src/compiler/pipeline.cr` and stage entry functions; add files to manifests; extend `tests/selfhost/test_crash_diagnostics.py`.

**Interfaces:**

```text
type CrashSession = <
    directory: string
    mode: string
    enabled: bool
>

fn crashSessionFromEnvironment() -> CrashSession
fn crashSessionBegin(session: &CrashSession, stage: string, task: string) -> bool
fn crashSessionOperation(session: &CrashSession, operation: string) -> bool
fn crashSessionEnd(session: &CrashSession, stage: string, task: string) -> bool
fn crashSessionWriteFailure(session: &CrashSession, record: CrashRecord) -> bool
```

The environment is the only activation channel: `CORE_CRASH_SESSION=<absolute directory>` and `CORE_CRASH_MODE=trace`. No session means a disabled handle; all hooks return immediately.

`PipelineContext` gets a `diagnostics: CrashSession` field, initialized in the graph-building entry point from the environment rather than in stage code. `runPipelineStage` emits begin/end events with the stage name from `AnalysisSpec` and the task index. Stage functions emit operation markers at their main subpasses and at points already used for verifier boundaries. Events are appended as `seq<TAB>phase<TAB>stage<TAB>task<TAB>operation<TAB>detail` lines; writes are best-effort and may be dropped on I/O failure. The child never creates/truncates an existing valid failure record; a full replacement is write-to-temp-then-rename.

**Steps:**

- [ ] Add a test case: create a temporary session directory, set `CORE_CRASH_SESSION` to it, run `corec ccr` on a small source fixture, and assert `events.log` contains at least `SourceLoad`, `Syntax`, and one operation marker. Add a second case with no environment variable and assert no session directory/file is created.
- [ ] Run the test; confirm it fails before the session field/hooks exist.
- [ ] Implement the store, add the `PipelineContext` field, initialize it once, and hook `runPipelineStage` plus the stage entry points. Keep all writes guarded by `session.enabled`.
- [ ] Run the new test and the existing `tests/selfhost/test_compile.py`.
- [ ] Build with the bounded command and confirm no new compiler diagnostics; commit with `jj`.

## Task 3: Crash supervisor CLI

**Files:** create `src/compiler/cli_crash.cr`; modify `src/compiler/main.cr`; extend `tests/selfhost/test_crash_diagnostics.py`.

**Interfaces:**

```text
corec crash run [--store DIR] [--timeout-ms N] [--] <command...>
corec crash list [--store DIR]
corec crash show <id> [--store DIR]
```

- `crash run` creates a session directory under the store (default `.core/crash`), writes `session.toml` metadata (command, mode, compiler identity, target, parent/child ids), sets the session env for the child, spawns the child through the existing `@os execution` path, waits with the timeout, and mirrors the child result.
- It uses only spawn/wait/terminate/timeout from the OS plan. No process-group or tree kill is added. A timeout is a normal `Timeout` result, not a crash; timeout tests must not be accepted as interesting.
- If no child failure record is produced, a normal non-zero compile result is left as a normal result (no fake ICE). If a Fault/failure record exists, the supervisor merges its process context and writes the final failure record.
- `crash list` and `crash show` are read-only; malformed/partial sessions are reported without panicking.
- `crash run` must not require the child to be `corec`; tests may use a small long-running executable for timeout coverage.

**Steps:**

- [ ] Add Python tests for: successful child (rc mirrored, no failure record), ordinary failing child command (no failure.toml, rc mirrored), and timeout (failure kind `Timeout`, not crash). Add an unknown-session `crash show` case that exits non-zero without a compiler ICE.
- [ ] Run the tests and confirm they fail because the command is unavailable.
- [ ] Implement session creation, child environment propagation, spawn/wait/timeout, list, and show using existing OS execution operations. Do not edit public OS types.
- [ ] Run the tests plus `tests/selfhost/test_os_io_runtime.py`.
- [ ] Build and run the selfhost diagnostic baseline check; commit with `jj`.

## Task 4: Fault capture through the planned Fault mechanism

**Files:** create `src/os/linux/stdlib/faultCapture.cr` and `src/compiler/crashFault.cr`; add the platform carrier to the appropriate manifests; modify compiler/backend entry points to arm it when a session is active; extend tests.

**Purpose:** Satisfy the A requirement for signal crashes: the record must carry failure kind + signal + fault instruction/site + stage/operation, and the external driver must still be able to save a process-level result when the handler could not write.

**Interfaces and constraints:**

- Implement a minimal execution-environment Fault Handler for fatal faults. It writes a fixed-size record to a pre-opened session file/descriptor and then follows the platform terminate policy. It must not allocate, lock, format variable-length text, or call into diagnostics that allocate.
- The handler is installed only when a crash session is active. No session means no handler installation. It is a Linux platform-extension implementation of the planned Fault mechanism; it must not add public `@os` operations, `ExitStatus` variants, or V6 language builtins.
- The existing `rt_sigreturn_stub`/runtime platform code is the integration point. If the chosen carrier needs a capability the OS design does not already allow, stop and send the gap back for an OS-plan revision instead of adding it here.
- Add a test-only fault trigger selected by `CORE_CRASH_TEST_FAULT=corec|corearch`; it must trigger a controlled fault in the named binary at a known point only when a crash session is active. It must be inert when the session is absent, must not be a documented CLI option, and must not change fingerprints of real failures. Test-only injection is separate from the production handler.
- Arm the handler at both compiler entry points (`corec` and `corearch`) and propagate the session through the existing environment. A backend child crash must be visible in the parent session.

**Steps:**

- [ ] Add a test that runs `corec crash run -- corec <command>` with `CORE_CRASH_TEST_FAULT=corec` and asserts `failure.toml` has kind `ProcessFailure`, a nonzero signal, a nonzero fault-instruction field, and a fingerprint that changes when an injected fault-site offset changes. Add a no-session injection test asserting the handler is not armed.
- [ ] Make the test fail before the carrier exists; implement the platform extension/handler and the minimal record merge.
- [ ] Add a nested `corec build` test with `CORE_CRASH_TEST_FAULT=corearch`; ensure the build path propagates the session and test env to `corearch` and assert the child's failure reaches the parent session.
- [ ] Run the new tests, `tests/selfhost/test_compile.py`, and `tests/selfhost/test_os_io_runtime.py`.
- [ ] Build with the bounded command; verify no public OS type/API changes; commit with `jj`.

## Task 5: Same-failure predicate (`corec crash test`)

**Files:** extend `src/compiler/cli_crash.cr`, `src/compiler/pipeline.cr`, and the compiler/backend entry points for the test-only injection hook; extend tests.

**Interface:**

```text
corec crash test --expect <fingerprint> [--store DIR] -- <command...>
```

Return code contract:

- `0` — the child produced a crash record whose fingerprint equals `--expect`;
- non-zero — ordinary success, ordinary diagnostics, a different fingerprint, timeout, resource failure, or infrastructure failure;
- infrastructure failure must be distinguishable in the output/session from a candidate that merely failed differently. Do not treat “tool could not run” as interesting.

Use the same session/supervisor path as `crash run`; do not duplicate process logic.

Also add the deterministic test-only injection hook needed by the reducer tasks: when
`CORE_CRASH_TEST_ICE=<stage>` is set, the compiler writes an `IceFailure` record at the end of that pipeline stage
(or at the named backend phase), with error code `TestInjectedIce` and stable site
`test.injected.<stage>/<phase>`, then exits non-zero. It is active only when a crash session is enabled.
It is not a documented CLI option and must be inert when the environment variable is unset. This is test
infrastructure, not a semantic compiler mode; do not use it to synthesize production diagnostics.

**Steps:**

- [ ] Add tests that capture a known injected fingerprint through `crash run`, assert `crash test` returns 0 for the matching value and non-zero for a changed stage/signal/operation; assert timeout and ordinary compile failure are rejected.
- [ ] Add tests for the injection hook: unset env → no synthetic failure; set env for a frontend stage and a backend phase → exactly one synthetic ICE with the stable site; no help/CLI surface exposes it.
- [ ] Run tests; confirm failure before the command exists.
- [ ] Implement the predicate by comparing only the fingerprint fields defined in Task 1. Missing/unreadable records are not matches.
- [ ] Implement the injection hook in the pipeline/backend stage boundary and verify it cannot fire without a session.
- [ ] Run the tests and `tests/selfhost/test_byte_permission.py` (the existing subprocess-path regression).
- [ ] Commit with `jj`.

## Task 6: Reducer executable and chunk engine

**Files:** create `src/reducer/main.cr`, `src/reducer/testRunner.cr`, `src/reducer/chunkReducer.cr`; modify `build_selfhost_native.py` to add the `corec-reduce` target; create `tests/selfhost/test_program_reducer.py`; register the test.

**Target:** a Core self-hosted `corec-reduce` executable that uses compiler source/CCR libraries but is not linked into the compiler's execution path. Build it from the corec frontend file set minus `src/compiler/main.cr`, plus the reducer files, with wrapper `reducerMain`.

**Interfaces:**

```text
corec-reduce program --input <source-or-ccr> --expect <fingerprint> [--layer source|ccr] [--store DIR] [--output DIR]

type ReducerWorkItem = <
    name: string
    layer: string
    original: string
    current: string
    workDirectory: string
>

type ReduceResult = <
    succeeded: bool
    outputPath: string
    candidateCount: int
    acceptedCount: int
    fingerprint: string
>
```

The chunk engine enumerates pass targets, tests deletion chunks in a stable order, adopts a passing chunk, and increases granularity until no improvement. Each candidate is tested through an external predicate; the reducer does not embed compiler failure logic. Start sequentially; expose `--jobs N` only after the sequential path is proven deterministic, and isolate every worker in its own session directory when added.

**Steps:**

- [ ] Add a reducer test that invokes `corec-reduce program --help`/`selftest` only after the target builds; then add an in-process fake-predicate selftest for stable chunk contract and sequence ordering. (Use the selftest for algorithm coverage; do not require a real crash or add a separate host-oracle protocol for this step.)
- [ ] Add the build target and compile it; make the test fail before the target is wired.
- [ ] Implement the test runner (spawning `corec crash test`), chunk enumeration, acceptance/rejection, and result reporting. Do not accept a candidate when the oracle is infrastructure-erroring.
- [ ] Run the new test and the target build; check that existing build outputs/exit codes are unchanged.
- [ ] Commit with `jj`.

## Task 7: Source work item and source delta passes

**Files:** create `src/reducer/sourceWorkItem.cr`; extend tests.

**Pass scope for the first slice:** remove top-level functions/declarations that are not required for the expected failure, remove non-mandatory statements from function bodies via source-span deletion, and remove unused source statements/imports only when reparsing, name resolution, and type checking still succeed. Preserve imported standard-library files; reduce only the input project’s root source fixture. Candidate source is rebuilt from the original text by non-overlapping span edits, then re-parsed and re-checked before the oracle.

For deterministic real-compiler tests, use the Test-only ICE injection from Task 5 (explicit env), not a fabricated failure record. The reducer must pass through only the environment/paths needed by the child; do not persist secrets or the entire process environment into the candidate artifact.

**Steps:**

- [ ] Add a fixture with several functions/statements that triggers the injected frontend failure; capture its fingerprint and assert a first source reducer run produces a shorter valid source with the same fingerprint and preserving the triggering site. Add a negative case where a transformation produces a different fingerprint/invalid source and is rejected.
- [ ] Write the failing test before implementing the source work item.
- [ ] Implement span-based candidate generation and validation. Reject overlapping edits and overlapping removals rather than guessing.
- [ ] Run the reducer tests and compile the reduced fixture manually with the injected crash to confirm replay.
- [ ] Commit with `jj`.

## Task 8: CCR work item and CCR delta pass

**Files:** create `src/reducer/ccrWorkItem.cr`; extend tests.

Use the existing `ccrRoundTripBytes`/reader/writer as the authority. The first CCR pass may remove entire unreferenced functions only when the candidate still passes the existing CCR round-trip/verifier checks and the backend oracle still produces the expected fingerprint. Do not invent a second serialization format. If a function removal needs cross-table repair beyond what the existing CCR helpers expose, stop the pass at the safe boundary and report the limitation instead of emitting an unverified unit.

**Steps:**

- [ ] Add a fixture `.ccr` produced by `corec ccr` with an injected backend failure (Task 5 env injection); add a failing test that expects an unreferenced helper function to be removed while the fingerprint and valid CCR round-trip remain.
- [ ] Implement the CCR work item, validation, and the conservative function-removal pass.
- [ ] Run the test, then run `corec-reduce program --layer ccr` against the fixture and verify the reduced `.ccr` still reaches the expected failure.
- [ ] Commit with `jj`.

## Task 9: Integration, CI registration, and final verification

**Files:** `src/ci/run.sh`, test files, build-script output/summary text, and any manifest selections.

- [ ] Register both new selfhost test files in the `selfhost-tests` job and make `test_ci_hook_coverage.py` pass.
- [ ] Add the `corec-reduce` target to the build script's valid target set/default set, output summary, and documentation comment. Confirm `--targets` selection still works for existing targets.
- [ ] Run the bounded build and the relevant test suites:
  - `timeout 300s nice -n 19 python3 build_selfhost_native.py`
  - `timeout 600s nice -n 19 python3 tests/selfhost/test_crash_diagnostics.py`
  - `timeout 600s nice -n 19 python3 tests/selfhost/test_program_reducer.py`
  - `timeout 600s nice -n 19 python3 tests/selfhost/test_compile.py`
  - `timeout 600s nice -n 19 python3 tests/harness/test_ci_hook_coverage.py`
- [ ] Because `src/compiler` and the build target change, run the required larger gates before merging: `selfhost-tests` and `full-bootstrap`, with CPU limits and timeouts. Record pass/fail and any pre-existing failures separately; do not call a partially covered run complete.
- [ ] Verify the review-focus cases with concrete test names, including session-off equivalence, malformed store handling, different-crash rejection, timeout rejection, and invalid-candidate rejection.
- [ ] Final `jj` commit with a message that says what shipped and which design batches remain (HDFG snapshots/replay and pipeline reducer). No merge, push, or PR update is implied by this plan.

## Completion Criteria

- `corec crash run/list/show` writes/reads a usable session and never changes a normal compile path when the session is unset.
- A signal fault has a stable kind/signal/fault-site identity captured through the planned Fault mechanism; timeout and ordinary diagnostics are not crash records.
- `corec crash test` implements the same-failure predicate and rejects infrastructure failure as non-interesting.
- `corec-reduce program` reduces source and CCR fixtures while preserving the expected fingerprint and validation; its behavior is covered by deterministic fault-injection tests and negative cases.
- Build and required gates pass, with uncovered limitations (especially unhandled signal carriers and later HDFG/pipeline work) reported explicitly.
