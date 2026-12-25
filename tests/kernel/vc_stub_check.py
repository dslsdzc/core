#!/usr/bin/env python3
"""VC envelope checker stub for the V6 M3 `--dump-vcs` channel.

This is **not** the McTT kernel and it does **not** check proofs. It checks the
contract around a VC row so the compiler cannot silently present an unproved
obligation as discharged:

  * schema tag is `core-vc-v1`;
  * `count` matches the number of rows;
  * ids are independent and contiguous in source order (`vc-0`, `vc-1`, ...);
  * every row has a proposition (`expr`), context (`ctx`), assumptions
    (`assumes`), dependencies (`deps`), source location (`source`), graph
    identity (`graph`) and the explicit HDFG state (`hdfg`);
  * state maps to evidence/result without over-claiming:
      yellow -> proof=none, result=open
      green  -> proof=fold, result=discharged
      red    -> proof=none, result=rejected
  * `#ensure` assumptions only name earlier `#check` VCs of the same function;
  * a yellow or red row never carries `proof=fold` / `result=discharged`;
  * loop VCs may use kind=invariant|variant and an optional `site=fn` or
    `site=loop@<line>:<col>` field;
  * the M3 translation fields are consistent: `trans=encoded` rows carry
    `cert=convert expected=<yes|no>` (never yellow, expected derived from
    status); `trans=untranslatable` rows carry a known `reason=` and no cert.

Why a stub: `src/kernel/` speaks the McTT S-expression protocol
(`check|infer|convert|subtype` over `typ/nat/pi/fn/...`). The compiler VC
proposition is a Core spec expression; the M3 translation layer only encodes the
closed Nat fragment (see `dump.cr`). This stub checks the envelope and the
translation-state invariants only, never proof validity: the kernel certificate
check is `tests/kernel/csr_check.py`, which calls `build/kernel`. This stub is
explicitly not a trust root.

Usage: python3 tests/kernel/vc_stub_check.py VC_DUMP_FILE

Exit 0 = contract holds. Exit 1 = contract violation (printed as [stub][FAIL]).
"""

import re
import sys

SCHEMA = "core-vc-v1"

KINDS = {
    "check", "ensure", "invariant", "invariant_init", "invariant_preserve",
    "invariant_exit", "variant", "variant_well_founded", "variant_decrease",
    "precondition_call", "postcondition", "inferred_property",
    "mapping_preservation", "encoding_correctness", "fixed_point",
    "approximation_bound", "induction", "coinduction", "computability",
    "delegation_contract", "other",
}

REASONS = {
    "open-context", "bool-sort", "comparison", "negative-int", "int-unary",
    "int-sub", "int-div", "int-mod", "literal-too-large", "not-a-proposition",
    "unsupported-node", "unexpected-yellow",
}

ROW = re.compile(
    r"^\[vcs\] vc (\d+) "
    r"fn=(\S+) "
    r"kind=([a-z_]+) "
    r"status=(yellow|green|red) "
    r"line=(\d+) "
    r"col=(\d+) "
    r"expr=(.*) "
    r"id=(\S+) "
    r"ctx=(.*?) "
    r"assumes=(\S+) "
    r"deps=(\S+) "
    r"source=(.*?) "
    r"graph=(\S+) "
    r"hdfg=(\S+) "
    r"proof=(\S+) "
    r"result=(\S+) "
    r"trans=(\S+) "
    r"(.*)$"
)

STATE = {
    "yellow": ("none", "open"),
    "green": ("fold", "discharged"),
    "red": ("none", "rejected"),
}

EXPECTED = {"green": "yes", "red": "no"}


def fail(msg):
    print(f"[stub][FAIL] {msg}")


def main(argv):
    if len(argv) != 2:
        print("usage: vc_stub_check.py VC_DUMP_FILE", file=sys.stderr)
        return 2
    try:
        with open(argv[1], "r", encoding="utf-8") as fh:
            lines = [ln.rstrip("\n") for ln in fh if ln.startswith("[vcs]")]
    except OSError as exc:
        print(f"[stub][FAIL] cannot read {argv[1]}: {exc}")
        return 2

    errors = []
    count = None
    schema_seen = 0
    rows = []
    for ln in lines:
        m = re.match(r"^\[vcs\] count=(\d+)$", ln)
        if m:
            if count is not None:
                errors.append("duplicate count header")
            count = int(m.group(1))
            continue
        m = re.match(r"^\[vcs\] schema=(\S+)$", ln)
        if m:
            schema_seen += 1
            if m.group(1) != SCHEMA:
                errors.append(f"unknown schema {m.group(1)!r} (expected {SCHEMA!r})")
            continue
        site = ""
        m_site = re.search(r"\ssite=(\S+)", ln)
        if m_site:
            site = m_site.group(1)
            if site != "fn" and not re.match(r"^loop@\d+:\d+$", site):
                errors.append(f"malformed site field: {site!r}")
        ln = re.sub(r"\ssite=\S+", "", ln)
        m = ROW.match(ln)
        if not m:
            errors.append(f"malformed VC row: {ln!r}")
            continue
        rows.append(m.groups())

    if schema_seen != 1:
        errors.append(f"schema header count {schema_seen} (expected 1)")
    if count is None:
        errors.append("missing count header")
    elif count != len(rows):
        errors.append(f"count={count} but {len(rows)} rows")

    seen = set()
    for groups in rows:
        (num, fn, kind, status, line, col, expr, vid, ctx, assumes,
         deps, source, graph, hdfg, proof, result, trans, tail) = groups
        num = int(num)
        where = f"vc {num}"
        if kind not in KINDS:
            errors.append(f"{where}: unknown obligation kind {kind!r}")
        if vid != f"vc-{num}":
            errors.append(f"{where}: id={vid!r} (expected 'vc-{num}')")
        if vid in seen:
            errors.append(f"{where}: duplicate id {vid}")
        seen.add(vid)
        if num != len(seen) - 1:
            errors.append(f"{where}: id not contiguous in source order")
        if not expr or expr == "(?)":
            errors.append(f"{where}: empty/unsupported proposition {expr!r}")
        if not (ctx.startswith("(") and ctx.endswith(")")):
            errors.append(f"{where}: ctx is not a parenthesised list: {ctx!r}")
        if not source or not re.search(r":\d+:\d+$", source):
            errors.append(f"{where}: source lacks :line:col: {source!r}")
        if not re.match(r"^fn#\d+/fi#-?\d+$", graph):
            errors.append(f"{where}: graph identity malformed: {graph!r}")
        if hdfg != "pending":
            errors.append(f"{where}: hdfg={hdfg!r} (expected 'pending' in the check phase)")
        want_proof, want_result = STATE[status]
        if proof != want_proof or result != want_result:
            errors.append(
                f"{where}: status={status} but proof={proof} result={result} "
                f"(expected proof={want_proof} result={want_result})"
            )
        if status != "green" and (proof != "none" or result == "discharged"):
            errors.append(f"{where}: unproved obligation presented as discharged")
        if trans == "encoded":
            m = re.match(r"^cert=convert expected=(yes|no)$", tail)
            if not m:
                errors.append(f"{where}: malformed encoded certificate {tail!r}")
            elif status not in EXPECTED:
                errors.append(f"{where}: yellow VC must not be encoded")
            elif m.group(1) != EXPECTED[status]:
                errors.append(
                    f"{where}: status={status} requires expected={EXPECTED[status]} "
                    f"(got {m.group(1)})")
        elif trans == "untranslatable":
            m = re.match(r"^reason=(\S+)$", tail)
            if not m:
                errors.append(f"{where}: malformed untranslatable reason {tail!r}")
            elif m.group(1) not in REASONS:
                errors.append(f"{where}: unknown untranslatable reason {m.group(1)!r}")
        else:
            errors.append(f"{where}: unknown translation state {trans!r}")
        if assumes != "-":
            for a in assumes.split(","):
                if not re.match(r"^vc-\d+$", a):
                    errors.append(f"{where}: assumption {a!r} is not a VC id")
                    continue
                ai = int(a[3:])
                if ai >= num:
                    errors.append(f"{where}: assumption {a} is not earlier")
                elif ai < len(rows) and rows[ai][0] != str(ai):
                    errors.append(f"{where}: assumption {a} has no matching row")
                elif ai < len(rows):
                    if rows[ai][1] != fn:
                        errors.append(f"{where}: assumption {a} belongs to fn={rows[ai][1]}")
                    if rows[ai][2] != "check":
                        errors.append(f"{where}: assumption {a} is not a #check")

    if errors:
        for e in errors:
            fail(e)
        print(f"[stub] schema={SCHEMA} vcs={len(rows)} errors={len(errors)}")
        return 1

    opened = sum(1 for r in rows if r[3] == "yellow")
    discharged = sum(1 for r in rows if r[3] == "green")
    rejected = sum(1 for r in rows if r[3] == "red")
    print(
        f"[stub] schema={SCHEMA} vcs={len(rows)} open={opened} "
        f"discharged={discharged} rejected={rejected} ok"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
