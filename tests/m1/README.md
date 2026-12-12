# V6 M1 independent corpus

Status: baseline corpus for M1 (type/relation/control-flow semantics).  The
runner is intentionally red while M1 is unimplemented; it is registered in
`tests/harness/ci_hook_allowlist.txt` instead of `selfhost-tests` until the
baseline passes.

Snapshot 2026-11-30:

- first 30 cases (compiler 08:18): 12 pass / 18 fail;
- B5/B6 residual batch (compiler 09:00, new groups only): 13 cases, 6 pass /
  7 fail (B5 2/7, B6 4/6);
- total footprint 43 cases; arithmetic 18 pass / 25 fail.  The first 30 were
  not rerun on the 09:00 compiler (the task asked to run only the new groups).

Failures are classified by the runner (`build-parse-gap`, `build-reject`,
`code-mismatch`, `reject-missing`, `forbidden-diagnostic`, `run-exit`); the
per-item record is in
`docs/superpowers/implementation/2026-11-29-v6-gap-register.md`
(section "M1 首版测试基线").

## Run

```bash
python3 tests/m1/run.py
python3 tests/m1/run.py --case binding
python3 tests/m1/run.py --group B1
python3 tests/m1/run.py --list
```

The runner calls `./build/corec parse-v6`, `check --v6`, `check` and
`build` + process execution (in that order, as required by each case).  It
limits CPU with `nice -n 19`, runs `clean-cache` before each case (the same
isolation the suite runner uses), and writes temporary artifacts only under
`tests/m1/.work/`.

## Case header

```text
// m1: feature=B1.expected-type/binding
// m1: expect=accept
// m1: judge=run
// m1: exit=0
```

Reject cases use `expect=reject`, `code=<primary diagnostic>` and
`judge=check|v6|both`; `forbid=CODE1,CODE2` rejects unexpected extra
diagnostics.  `feature` is a stable label, not a test id.

The specification source is `docs/developer/syntax.md` (sections 3, 5, 6, 10,
11, 17.7) plus the T0 M1 scope and decisions S2-S9/S14/S16/S23.  The groups
map to `b1_expected_type`, `b2_structural`, `b3_payload_generic`,
`b4_patterns`, `b5_errors` and `b6_tuple_generic`.

## Not in this batch

The M1 HDFG four-dimension classification (`§17.7`, S16/S23) has no stable
observation command yet (`@graphInfo` / profile output), so it is not asserted
here.  `dyn` (S14), fixed-length sequences `[T; N]` (S4) and user `Iterable`
(S9) also remain for a later corpus batch; the current 43 cases cover the
type/relation/payload/exhaustiveness/error surfaces listed in the M1 test
task, including the B5/B6 residual closure batch.
