# Core V6 M1/M2 acceptance (2026-12-01)

Status: **M1 and M2 are complete** against the T0 milestone scope and exit
criteria. The items below are explicit scope boundaries (M4/materialization or
deferred optimization), not open M1/M2 work.

## M1 exit evidence

| Criterion | Evidence |
|---|---|
| relation/type corpus | `tests/m1/run.py` **53/53** |
| two frontends same judgement | `test_v6_frontend_parity.py` **35/35** (M0 suite) |
| four-dimensional classification | `test_v6_classification.py` **41/41**; DAG/CYCLIC, ITER/UNKNOWN, mutual-candidate, knowledge FULL/PARTIAL |
| unsupported constructs keep UNKNOWN | classifier emits `FIXPT`/`MUTUAL` only with proofs; M1 has none, so it emits `UNKNOWN` + candidate reasons, never guesses |
| M1 language fixes | enum payload mismatch TM07, generic method/arg TF10/TF07, tuple bool product exhaustiveness |

The M1 corpus is historical and runs under the explicit migration switch
`CORE_LEGACY=1` (see M0 acceptance); the default build/check path is strict V6.

## M2 exit evidence

| Criterion | Evidence |
|---|---|
| high-order/closure corpus | `tests/m1/run.py --include-m2` **57/57**; m2_fnval 8/8 (capture, escape, mutable cell, generic adapter, dynamic candidates) |
| errors | m2_errors 4/4; runtime error channel + main abort |
| pointer/memory probes | `test_pointer_permissions` **18/18**, `test_allocat` **15/15**, `test_alloc_at` **11/11** |
| unrecomputable state representable | `test_ccr_v12_existence` 8/8; `test_existence_producers` 7/7 (anonymous string **and int** entries) |
| concurrency observable | m2_conc 6/6; conc flow 6/6, runtime 14/14, sched 15/15, plan 5/5, plan_v2 17/17, transfer 6/6, channel handle 11/11 |
| full CI | full-bootstrap, suite, canary, all selfhost areas green |

## Scope boundaries (not M1/M2 gaps)

- FIXPT/MUTUAL are **not guessed**. M1 emits ITER/CYCLIC/mutual-candidate and
  keeps FIXPT/MUTUAL `UNKNOWN` unless a lattice/operator/monotonicity proof
  exists. The V6 source surface has no construct that supplies a
  proof-carrying joint-constraint graph, so UNKNOWN is the specification-correct
  result, not an open classifier gap. `test_v6_classification.py` pins that no
  profile emits FIXPT/MUTUAL without a proof.
- The closure environment is arena-allocated with `NONESC` use-set marks. The
  semantic materialization layer now records `eliminated` / `local` / `long`
  decisions with reasons (`CORE_M2_ESCAPE=1` → deterministic `[materialize]`);
  non-escaping environments stay in the creator arena, escaping environments
  carry `blocker=arena-lifetime`. Machine stack/escape placement is **not**
  implemented or claimed; that remains optimization work outside the T0 M2
  exit scope.
- Distributed `authority=unresolved` and entry dedup/cross-entry identity
  belong to M4/materialization. Anonymous ENT now covers string/int constants
  **and non-constant expression-result nodes** (identity kinds 0/1/2).
- Real non-CPU execution/migration is M4 placement work; M2 only requires the
  concurrency semantics and dependency observation, which are tested.
- `await go f(...)` is implemented; `await` of a spawned channel variable is an
  explicit TF07 UNKNOWN. Extended flow multi-yield semantics is covered by the
  conc-flow suite; stronger non-causal flow analysis is M4.

## Evidence run

```
python3 tests/m1/run.py                  # 51/51
python3 tests/m1/run.py --include-m2     # 55/55
CORE_LEGACY=1 python3 tests/selfhost/test_v6_classification.py  # 41/41
CORE_LEGACY=1 python3 tests/selfhost/test_pointer_permissions.py # 18/18
python3 tests/selfhost/test_allocat.py   # 15/15
python3 tests/selfhost/test_alloc_at.py  # 11/11
python3 tests/selfhost/test_ccr_v12_existence.py # 8/8
python3 tests/selfhost/test_existence_producers.py # 7/7
```
