# M4-PC internal `.pc` specs

`.pc` is an **internal analysis input**: not Core source syntax, not a `.csr`
file. It describes a finite 2-element lattice and a FIXPT operator or a MUTUAL
joint relation for `corec pc-verify`.

```
pc-spec 1
graph <identity-token>
region <nat>
kind FIXPT|MUTUAL
carrier 0 1 2   # finite chain 0<1<...; 2..4 elements
leq 0 0         # total chain order; declare every pair i<=j
leq 0 1
leq 0 2
leq 1 1
leq 1 2
leq 2 2
op 0 0          # FIXPT: total operator table (n rows)
op 1 1
op 2 2
joint 0 0       # MUTUAL: full joint table (n*n rows)
joint 0 1
...
identity <int>  # optional; must match the computed identity
```

Obligations are n-dependent: FIXPT = 1 fixpoint + 1 order + n operator +
C(n,2) monotone rows; MUTUAL = 1 coverage + n*n joint rows. n=2 is the original
10 rows; n=3 is 18 rows. All rows are closed Nat/bool propositions and must be
proved by the kernel. The MUTUAL joint table must be complete. The carrier is a
chain; the order must be total and all pairs i<=j declared.

`corec pc-verify tests/m4/pc_specs/fixpt_identity.pc \
  -o /tmp/pc.csr --require-kernel`

Positive: `fixpt_identity.pc`, `fixpt_const0.pc`, `mutual_equality.pc`,
`fixpt_identity_checked.pc` (explicit identity).
Negative: `bad_header.pc`, `bad_missing_op.pc`, `bad_nonmonotone.pc`,
`bad_onesided.pc`, `bad_identity.pc`, `bad_kind.pc` — all must exit 1 with
`classification=UNKNOWN` and no certified output.


## Source fixtures

`chain3_fixpt.pc` and `chain3_mutual.pc` are 3-element chain positives;
`chain3_bad_nonmono.pc` / `chain3_missing_op.pc` are negatives.

`source_fixpt.cr`, `source_fixpt_const.cr`, `source_mutual.cr` are ordinary Core
V6 source files used by `corec pc-verify-source` (not `.pc` inputs).
`source_bad_op.cr` uses an unsupported expression; `source_bad_shape.cr` omits
the `x = y` update. Both normal-check cleanly but are not recognised.
