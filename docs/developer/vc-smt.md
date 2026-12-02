# `corec vc-smt` — SMT-LIB 2.7 export (stage 1)

`vc-smt` exports the faithfully expressible subset of existing spec VCs to
SMT-LIB 2.7. It is a **read-only producer**: it does not call an SMT solver, does
not change checking/status/CSR1/IR, and writes only the requested output
directory (or the single aggregate file).

## Usage

```bash
# 默认：目录输出，每个可导出 VC 一个自包含文件 + manifest.tsv
./build/corec vc-smt FILE.cr -o OUTDIR

# 兼容的聚合模式：所有 VC 写进一个文件
./build/corec vc-smt FILE.cr --single OUT.smt2
```

- Missing `-o` (and no `--single`) is an error (`rc=1`).
- A frontend diagnostic aborts before writing any output (`rc=1`).
- `rc=0` means the frontend was clean; unsupported VCs are reported in the
  manifest (or as comments in `--single` mode) and do not make the command fail.

## Default directory mode

```text
OUTDIR/
  manifest.tsv
  vc-0.smt2
  vc-1.smt2
  vc-3.smt2
```

`manifest.tsv` has exactly one row per VC, including unsupported ones:

```text
vc	fn	kind	theory	file	status
0	f	check	LIA	vc-0.smt2	exported
1	f	check	EUF	vc-1.smt2	exported
2	f	check	LRA	-	unsupported
3	f	ensure	LIA	vc-3.smt2	exported
```

- `exported`: `file` exists and contains exactly that VC.
- `unsupported`: `file` is `-`, **no file is created**; the VC is not faked.
- Each `vc-<i>.smt2` is self-contained: its own `(set-logic ALL)`, its
  function's parameter declarations, one named assert and one `(check-sat)`.
  There are no cross-VC includes or dependencies.
- Rerunning the command removes old `vc-*.smt2` and the old manifest first, so a
  shorter source cannot leave stale files.

Each file has the shape:

```smt2
; core-vc-smt v1 (SMT-LIB 2.7 subset)
; vc 0 fn=f kind=check theory=LIA
(set-logic ALL)
(declare-const v_f_x Int)
(assert (! (not (>= (+ v_f_x 1) 0)) :named vc0))
(check-sat)
```

## Aggregate `--single` mode

```smt2
; core-vc-smt v1 (SMT-LIB 2.7 subset)
; Prop/EUF/LIA/quantifier exported; LRA/BV/array reported unsupported
(set-logic ALL)
; fn f
(declare-const v_f_x Int)
(declare-const v_f_y Int)
(declare-const v_f_b Bool)
; vc 0 fn=f kind=check theory=LIA
(assert (! (not (=> (and (>= (+ v_f_x 1) v_f_y) v_f_b) v_f_b)) :named vc0))
(check-sat)
; vc 1 fn=f kind=check theory=quantifier
(assert (! (not (forall ((q_i Int)) (=> (>= q_i 0) (> (+ q_i 1) q_i)))) :named vc1))
(check-sat)
; unsupported vc 2 fn=f kind=check theory=LRA reason=theory-not-exported
; unsupported vc 3 fn=f kind=check theory=LIA reason=not-exportable
; vcs=4 exported=2 unsupported=2
```

Each exported VC is an independent named assertion:

```smt2
(assert (! (not <vc>) :named vc<N>))
(check-sat)
```

so `(check-sat)` after each assertion can be observed separately. Function
parameters are declared as SMT constants named `v_<fn>_<param>`; quantifier
binders are renamed `q_<name>` to avoid collisions.

## Supported subset (stage 1)

| Theory | Supported |
|---|---|
| `Prop` | bool literals, `and`/`or`/`not`, `=>` |
| `EUF` | equality (`=`), disequality (`distinct`) over declared constants |
| `LIA` | `+`, `-`, comparison, **linear** `*` (at least one literal factor) |
| `quantifier` | `forall`/`exists` over `int`/`bool`/`dex` binders, body in the subset |

Declared parameter sorts: `int -> Int`, `bool -> Bool`, `dex -> Real`.

## Explicitly unsupported

These appear as `status=unsupported` rows in `manifest.tsv` (and as
`; unsupported vc ... reason=...` comments in `--single` mode), never as
asserts or `.smt2` files:

- `LRA` (`dex` arithmetic) — theory-not-exported at this stage;
- `BV` (shifts / bit-vector-shaped ops);
- `array` (index/array expressions);
- non-linear `LIA` (`x * y`) — encoder refuses even though the census labels it
  `LIA`;
- calls, struct fields, `old(...)`, unexpanded `match result`, strings/chars,
  enum payloads, pointer/byte operations;
- any expression with an unknown identifier or unsupported parameter sort.

Unsupported VCs are not “proved” or “disproved”; the output only records their
existence and reason.

## Guarantees

- No solver process is started; the output contains no `(get-model)`/`(echo ...)`.
- Default mode writes only `OUTDIR/manifest.tsv` + `vc-<i>.smt2` for exported
  VCs; unsupported VCs produce no file.
- No CSR1, `.ccr`, ELF, IR, VC status or diagnostics are modified.
- Existing `corec check` behavior is unchanged.
- Output is deterministic for the same source and compiler.

## Limits

- One theory label per VC; mixed VCs are exported only if the encoder handles the
  whole expression (otherwise `not-exportable`).
- Linear multiplication is accepted only with a literal factor; no algebraic
  normalization.
- `LRA`/`BV`/`array` are deliberately deferred (stage 1 scope).
- The file is syntactically shaped for SMT-LIB 2.7 but the test suite does not
  ship or invoke a solver; external validation is future work.

## Test

`tests/selfhost/test_vc_smt.py` covers declarations, named asserts/check-sat,
quantifier export, unsupported comments/counts, no-VC input, missing `-o`,
diagnostics, determinism and the read-only guarantee.
