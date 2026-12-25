# Core V6 M0 acceptance (2026-12-01)

Status: **M0 front-end and syntax system accepted**. Migration-only compatibility
remains behind an explicit `CORE_LEGACY=1` switch; the default build/check path
is strict V6.

## Exit criteria

| Criterion | Evidence |
|---|---|
| Λ0 build green | `nice -n 19 python3 build_selfhost_native.py` BUILD SUCCESS; `full-bootstrap` CI job green |
| old syntax rejected | `tests/selfhost/test_m0_strict.py` 17/17: strict default rejects `struct`, `pub fn`, `&self/self`, `continue`, `auto`, `cast`, struct literals, `, pub`; `CORE_LEGACY=1` is the explicit migration opt-in |
| consistency suite | `tests/selfhost/test_v6_frontend_parity.py` 35/35: 25 positive, 1 acceptance-only, 9 negative with rc/code/position, 0 known divergence |
| full-bootstrap | CI `full bootstrap` green (corec2 == corec3) |
| syntax docs / grammar | `grammar/core.ebnf` V6 rewrite; `test_v6_syntax.py` 54/54 and `test_m0_strict.py` strict negatives |
| V6 syntax face | `corec check --v6` over `src/**/*.cr` 127/127, 0 error |
| source migration | no v4 `struct`/`pub fn`/`&self`/`continue`/`auto`/`cast`/`, pub` code remains in `src/`; `src/stdlib/internal` imports replaced by `byte_ops`/`word_ops`; conc constants exposed through `@[!pub]` accessors |

## Migration switch

`CORE_LEGACY=1` is a **temporary, explicit** opt-in used by historical test
corpora and old fixture strings. It is set by the CI test runner
(`src/ci/run_tests.py` and the relevant `src/ci/run.sh` jobs), never by the
default user build/check path. Removing the legacy reader branches is a
follow-up cleanup, not an M0 exit requirement: the default path already rejects
the old syntax.

`0x/0o/0b` literals are rejected in both modes by the V6 lexer (decimal-only);
they are not a legacy-compatibility form.

## M0 test inventory

| Suite | Result |
|---|---|
| bootstrap V6 lexer | 64/64 |
| bootstrap V6 parser | 69/69 |
| bootstrap V6 labels | 13/13 |
| bootstrap V6 expr | 3/3 |
| bootstrap V6 modules | 8/8 |
| bootstrap V6 named | 9/9 |
| migration harness | 44/44 |
| selfhost V6 syntax | 54/54 |
| selfhost V6 frontend parity | 35/35 |
| selfhost M0 strict | 17/17 |

## Known boundaries (M1+, not M0 blockers)

- Dynamic map runtime representation, dynamic-length spread, dynamic slices:
  M1/M2 lowering.
- `check --v6` and the strict build path are two syntax readers; parity is tested
  at acceptance/position level rather than normalized-AST byte equality.
- Legacy reader branches remain for `CORE_LEGACY=1` compatibility; cleanup is
  tracked in the gap register.
