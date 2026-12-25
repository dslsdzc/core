# Core V6 M4-PC acceptance (2026-12-02)

Status: **M4-PC is complete for the supported finite-boolean constraint
subset**: internal `.pc` input, a narrow ordinary-source fixed-point producer,
kernel-checked receipts, certified classification, TRST and mapping
consumption. Out-of-pattern ordinary source still classifies as `UNKNOWN`; this
is the specification-correct result, not a fabricated FIXPT/MUTUAL.

## Delivered interfaces

- `ConstraintEvidence`
- `ProofCarryingConstraint`
- `VerifiedProofReceipt`
- `CertifiedClassification`

`pc_certify_region` is the only upgrade gate:
- `VERIFIED` receipt required;
- graph / constraint / solution-space identities must match;
- `candidate_only`, `unproven`, `unsupported`, identity mismatch → `UNKNOWN`;
- FIXPT requires cyclic dependency structure; MUTUAL requires `feedback >= 2`;
- candidate evidence never upgrades by itself.

## FIXPT/MUTUAL proof path

Finite two-element lattice (`{0,1}`) obligations are generated as closed
Nat/bool propositions and written through the existing CSR1 path:

| Side | Obligation | CSR1 kind |
|---|---|---|
| FIXPT | carrier/order/operator/monotone | 7 `inferred_property` |
| FIXPT | fixed-point aggregate | 10 `fixed_point` |
| MUTUAL | arity/joint/unknown/no-direction/coverage | 7 `inferred_property` |
| MUTUAL | aggregate | 16 `other` |

- 10 obligations; each proof row linked to its aggregate by `DEPS.edge_kind=0`;
- `corec pc-verify SPEC.pc -o FILE.csr [--require-kernel]` parses the internal
  `.pc` format, validates the finite lattice/identity, emits them and runs the
  normal translation/CERT path; `pc-selftest` remains the synthetic self-test;
- `csr_check.py --check FILE.csr --require-kernel` independently checks:
  `vcs=10 proved=10 certs=10 kernel=mctt-core-v1 trust=kernel ok`;
- only after that check does the test path register
  `verified_receipts=fixpt,mutual` and allow FIXPT/MUTUAL classification.

## Evidence

```
./build/corec pc-selftest -o /tmp/pc.csr
python3 tests/kernel/csr_check.py --check /tmp/pc.csr --require-kernel
python3 tests/m4/test_pc_verify.py            # 52/52
python3 tests/m4/test_pc_verify_source.py     # 87/87
python3 tests/kernel/test_pc_selftest.py      # 13/13
python3 tests/m4/test_noncausal.py            # 189/189
python3 tests/kernel/test_vc_translate.py     # 40/40
```

`test_v6_classification.py` still pins that without a proof receipt no profile
emits FIXPT/MUTUAL.

## Boundaries

- `.pc` is an internal constraint input (not Core source syntax, not CSR1);
  `pc-verify-source` recognizes any variable names and both `loop`/`while true`
  for the fixed-point shape `v: bool; { y := f(v); if y == v: break; v = y }`
  (f over v/boolean literals/!/&&/||), plus the two-variable mutual form.
- Carrier is currently `{0,1}`. Source identity is a 64-hex SHA-256 of the file
  content plus function/loop position; live HDFG/CSR1 module digest binding is
  still separate.
- The closed arithmetic propositions are translation-validated; McTT checks the
  encoded propositions, not the entire lattice semantics. This translation
  boundary is recorded, not hidden.
- `pc-verify-source ... --receipt OUT.pcr` writes a receipt;
  `corec check --pc-receipt OUT.pcr FILE.cr` revalidates the source digest and
  the CSR certificates, then classifies FIXPT/MUTUAL and enters mapping. A
  stale/tampered receipt yields PC10/PC11/PC12/PC15/PC20 diagnostics and rc=1
  (fail-closed); the `.pcr` also carries a `csr_digest` over the actual CSR file.
- Normal `corec check` without `--pc-receipt` still does not classify every
  source file; the analyzer is intentionally narrow.
- `TRST` for external finite-lattice provers and CSR1 region-identity binding
  are follow-up work.

## Milestone effect

M4-PC-01 (objects), M4-PC-03 (kernel-checked finite-lattice receipts) and
M4-PC-04 (classifier gate) are complete for the certified finite-lattice input.
M4-PC-02/05 are wired; M4-PC-06 has 52 `pc-verify` + 87 `pc-verify-source`
tests plus kernel verification. Live HDFG/CSR1 digest binding and a broader
constraint language remain open.
