# S2 inventory: diagnostics and SourceManager state

Status: migration inventory. Same-process `Compilation` isolation cannot be
claimed until this state is explicit.

## Counts

- Diagnostic/error globals: `g_diag_*`, `g_error*` and severity/counter state.
- SourceManager globals: `g_sm_*`, `g_source*`, `g_src_*`, line/file tables.
- S2-target globals: **27** top-level mutable declarations.
- Diagnostic references across `src/compiler`: **183** (including lexer/parser
  `g_errors` writes and checker `check_error` calls).
- SourceManager API call sites: **132**.

## Why this blocks S1b

A second in-process `Compilation` would share `g_diags`, `g_errors`,
`g_sm_files`, `g_sm_line_starts`, and the line/file maps. A reset between
sequential tasks is not isolation, and a single global “current session”
pointer would be the forbidden wrapper.

## Migration order

1. Introduce explicit `SourceState` and `Diagnostics` handles passed through
   front-end entry points.
2. Convert `sm_*` functions to operate on the passed `SourceState`; propagate
   the handle through lexer/parser/module/diag call sites.
3. Convert `check_error`/lexer `add_error` to the passed `Diagnostics`; remove
   the global vectors and counters.
4. Add a same-process two-compilation test that compiles two independent files
   in one process and checks diagnostics/files do not cross.

## Acceptance

- No `g_sm_*`/`g_diag_*` references remain in compiler sources.
- Two `Compilation` values can check two files in one process, with isolated
  diagnostics and source maps.
- Failure/cancel of one compilation leaves the other unaffected.
