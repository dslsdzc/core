#!/usr/bin/env python3
"""V6 M4 non-causal batch-2 regression: candidate generation and selection.

The observation channel is `corec cir FILE --dump-classification`, which now
appends these M4 sections (distinct prefixes; M1 consumers are unaffected):

    [solution-space]    S24 typed-assignment model, one row per SG region
    [mapping-class]     the seven S25 result classes and their components
    [mapping-policy]    S25 candidate policy: applicability, evidence,
                        authorization/capability prerequisites, selection rule
    [mapping-candidate] structurally applicable candidates (with prerequisites)
    [mapping-plan]      S25 plan tree: selected class, open evidence, blocking
                        reason, and subtree aggregate
    [special-semantics] S27 capability registry and forbidden shortcuts
    [special-binding]   region -> special-semantics bindings (none by default)
    [special-obligation] instantiated certificate obligations
    [m4-selftest]       fixed-case checks of the pure rules and APIs

What this suite checks (docs/developer/syntax.md §17.7; architecture doc
"非因果处理流程" / "图分类的维度" / "特殊计算语义"; S24/S25/S27):

  * a clean causal region (DAG, non-mutual, complete classification) selects
    Exact with an OPEN semantics-preservation obligation; it is executable but
    never Verified;
  * a region whose classification is partial (e.g. a feedback loop without a
    joint constraint predicate) has no candidate and stays UNKNOWN; its ancestor
    does not lift it to executable (S25 UNKNOWN priority);
  * the policy table exposes the evidence/authorization/capability prerequisites
    of all five executable classes, Non-executable, and UNKNOWN;
  * Approximation/Degradation require a region-scoped authorization, Delegation
    requires a registered executor, and a region bound to a special semantics
    requires that semantics' registered capability; all of these are exercised
    by the self-test channel (no real source-level authorization/capability
    exists yet);
  * no plan node claims a discharged obligation, Verified, or Non-executable;
  * the channel is absent without the flag and is byte-stable cold vs warm.

This is still not a finished mapping: there is no joint constraint predicate,
so FIXPT/MUTUAL are never emitted (hence no real Causalization candidate), no
mapping certificate is checked (every evidence state is `open`), no impossibility
proof producer exists, and no automatic special-semantics detection or platform
capability registration runs in the real pipeline.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
COREC = os.path.join(BASE, "build", "corec")
CSR_CHECK = os.path.join(BASE, "tests", "kernel", "csr_check.py")

passed = 0
failed = 0

ROW_RE = re.compile(
    r"^\[(solution-space|mapping-class|mapping-policy|mapping-candidate|mapping-plan|"
    r"special-semantics|special-binding|special-obligation|m4-pc|m4-selftest)\] (.*)$",
    re.MULTILINE,
)
CLS_RE = re.compile(r"^\[classification\] sg=(\d+) ", re.MULTILINE)


def ok(name, cond, detail=""):
    global passed, failed
    if cond:
        passed += 1
        print(f"[PASS] {name}")
    else:
        failed += 1
        print(f"[FAIL] {name}")
        if detail:
            print(detail)


def run_cir(source, dump_classification=True, path=None, out=None, env=None):
    if path is None:
        path = os.path.join(tempfile.mkdtemp(prefix="m4nc_"), "case.cr")
        with open(path, "w", encoding="utf-8") as f:
            f.write(source)
    if out is None:
        out = os.path.splitext(path)[0] + ".cir"
    args = ["nice", "-n", "19", COREC, "cir", path, "-o", out]
    if dump_classification:
        args.append("--dump-classification")
    r = subprocess.run(args, cwd=BASE, capture_output=True, text=True, timeout=180, env=env)
    return r.stdout, r.stderr, r.returncode


def dump(source, dump_classification=True, env=None):
    td = tempfile.mkdtemp(prefix="m4nc_")
    try:
        path = os.path.join(td, "case.cr")
        out_path = os.path.join(td, "case.cir")
        with open(path, "w", encoding="utf-8") as f:
            f.write(source)
        stdout, stderr, rc = run_cir(
            "", dump_classification=dump_classification, path=path, out=out_path, env=env
        )
        assert rc == 0, f"cir failed rc={rc}\nstdout={stdout}\nstderr={stderr}"
        return stdout
    finally:
        shutil.rmtree(td, ignore_errors=True)


def parse_rows(text):
    rows = {}
    for m in ROW_RE.finditer(text):
        section = m.group(1)
        row = {}
        for token in m.group(2).split():
            if "=" not in token:
                continue
            key, value = token.split("=", 1)
            row[key] = value
        rows.setdefault(section, []).append(row)
    return rows


def rows_of(rows, section, row_key):
    return [r for r in rows.get(section, []) if row_key in r]


def find_solution(rows, fn=None, kind=None):
    for r in rows_of(rows, "solution-space", "sg"):
        if fn is not None and r.get("fn") != fn:
            continue
        if kind is not None and r.get("kind") != kind:
            continue
        return r
    return None


def find_plan(rows, sg):
    for r in rows_of(rows, "mapping-plan", "sg"):
        if r.get("sg") == str(sg):
            return r
    return None


def test_objects_present():
    src = (
        "fn main() -> int:\n"
        "    s : ., mut = 0\n"
        "    for i in 0..3:\n"
        "        s = s + i\n"
        "    return s\n"
    )
    text = dump(src)
    rows = parse_rows(text)
    regions = CLS_RE.findall(text)
    sol = rows_of(rows, "solution-space", "sg")
    plan = rows_of(rows, "mapping-plan", "sg")
    ok("objects.classification_present", len(regions) >= 2, text)
    ok("objects.solution_rows_match_regions", len(sol) == len(regions), f"regions={len(regions)} sol={len(sol)}")
    ok("objects.plan_rows_match_regions", len(plan) == len(regions), f"regions={len(regions)} plan={len(plan)}")
    ok("objects.policy_rows", len(rows_of(rows, "mapping-policy", "class")) == 7, text)
    ok("objects.class_table", len(rows_of(rows, "mapping-class", "class")) == 7, text)
    ok("objects.special_rows", len(rows_of(rows, "special-semantics", "kind")) == 6, text)
    binding_header = [r for r in rows.get("special-binding", []) if "bindings" in r]
    obligation_header = [r for r in rows.get("special-obligation", []) if "active" in r]
    ok("objects.binding_header", len(binding_header) == 1 and binding_header[0].get("bindings") == "0", str(binding_header))
    ok("objects.obligation_header", len(obligation_header) == 1 and obligation_header[0].get("active") == "0", str(obligation_header))


def test_solution_space_honest():
    src = (
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "fn main() -> int:\n"
        "    x : ., mut = 0\n"
        "    y : ., mut = 0\n"
        "    x = y + 1\n"
        "    y = x + 1\n"
        "    return add(x, y)\n"
    )
    text = dump(src)
    rows = parse_rows(text)
    sol = rows_of(rows, "solution-space", "sg")
    ok("sol.rows", len(sol) >= 3, text)
    bad = []
    for r in sol:
        if r.get("typedomain") != "UNKNOWN":
            bad.append(f"typedomain={r.get('typedomain')}")
        if r.get("constraints") != "0":
            bad.append(f"constraints={r.get('constraints')}")
        if r.get("satisfaction") != "UNKNOWN":
            bad.append(f"satisfaction={r.get('satisfaction')}")
        if r.get("cardinality") != "UNKNOWN":
            bad.append(f"cardinality={r.get('cardinality')}")
        if r.get("order") != "UNKNOWN":
            bad.append(f"order={r.get('order')}")
        if r.get("computability") != "UNKNOWN":
            bad.append(f"computability={r.get('computability')}")
        if r.get("materializability") != "UNKNOWN":
            bad.append(f"materializability={r.get('materializability')}")
        if r.get("reason") != "no-constraint-model":
            bad.append(f"reason={r.get('reason')}")
        if not r.get("fingerprint", "").isdigit():
            bad.append(f"fingerprint={r.get('fingerprint')}")
    ok("sol.no_fabricated_property", not bad, "\n".join(bad))


def test_mapping_classes():
    text = dump("fn main() -> int:\n    return 0\n")
    rows = parse_rows(text)
    class_rows = rows_of(rows, "mapping-class", "class")
    by_name = {r["class"]: r for r in class_rows}
    expected = {
        "Exact": ("PRESERVE", "DIRECT", "EXECUTABLE"),
        "Causalization": ("PRESERVE", "CAUSALIZATION", "EXECUTABLE"),
        "Approximation": ("WEAKEN", "APPROXIMATION", "EXECUTABLE"),
        "Degradation": ("WEAKEN", "DEGRADATION", "EXECUTABLE"),
        "Delegation": ("DELEGATED", "DELEGATION", "EXECUTABLE"),
        "Non-executable": ("N/A", "NONE", "NON-EXECUTABLE"),
        "UNKNOWN": ("N/A", "NONE", "UNKNOWN"),
    }
    ok("classes.seven", len(class_rows) == 7, text)
    ok("classes.names", set(by_name) == set(expected), f"got={sorted(by_name)}")
    bad = []
    for name, triple in expected.items():
        r = by_name.get(name)
        if r is None:
            bad.append(f"missing {name}")
            continue
        got = (r.get("preservation"), r.get("strategy"), r.get("status"))
        if got != triple:
            bad.append(f"{name}: {got} != {triple}")
    ok("classes.components", not bad, "\n".join(bad))


def test_mapping_policy():
    text = dump("fn main() -> int:\n    return 0\n")
    rows = parse_rows(text)
    policy = rows_of(rows, "mapping-policy", "class")
    by_name = {r["class"]: r for r in policy}
    expected = {
        "Exact": ("structural-exact", "semantics-preservation", "NONE", "special-when-bound", "open-obligation"),
        "Causalization": ("non-causal-evidence", "observation-equivalence", "NONE", "special-when-bound", "open-obligation"),
        "Approximation": ("non-causal-evidence", "error-bound", "SCOPED", "special-when-bound", "authorized"),
        "Degradation": ("non-causal-evidence", "loss-declaration", "SCOPED", "special-when-bound", "authorized"),
        "Delegation": ("non-causal-or-special", "trust-boundary", "CONTRACT", "required", "capability"),
        "Non-executable": ("impossibility-proof", "impossibility-proof", "NONE", "none", "never-without-proof"),
        "UNKNOWN": ("default", "none", "NONE", "none", "default"),
    }
    ok("policy.seven", len(policy) == 7, text)
    ok("policy.names", set(by_name) == set(expected), f"got={sorted(by_name)}")
    bad = []
    for name, quint in expected.items():
        r = by_name.get(name)
        if r is None:
            bad.append(f"missing {name}")
            continue
        got = (
            r.get("applies"),
            r.get("evidence"),
            r.get("authorization"),
            r.get("capability"),
            r.get("selection"),
        )
        if got != quint:
            bad.append(f"{name}: {got} != {quint}")
    ok("policy.components", not bad, "\n".join(bad))


def test_exact_selection_clean_region():
    src = (
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "fn main() -> int:\n"
        "    return add(1, 2)\n"
    )
    text = dump(src)
    rows = parse_rows(text)
    add = find_plan(rows, (find_solution(rows, fn="add", kind="func") or {}).get("sg", "-1"))
    ok("exact.add_plan", add is not None, text)
    if add is not None:
        ok("exact.class", add.get("class") == "Exact", str(add))
        ok("exact.preservation", add.get("preservation") == "PRESERVE", str(add))
        ok("exact.strategy", add.get("strategy") == "DIRECT", str(add))
        ok("exact.status", add.get("status") == "EXECUTABLE", str(add))
        ok("exact.authorization", add.get("authorization") == "NONE", str(add))
        ok("exact.evidence", add.get("evidence") == "semantics-preservation", str(add))
        ok("exact.evidence_open", add.get("state") == "open", str(add))
        ok("exact.special_none", add.get("special") == "none", str(add))
        ok("exact.candidates", int(add.get("candidates", "0")) >= 1, str(add))
        ok("exact.aggregate", add.get("aggregate") == "EXECUTABLE", str(add))
    main_sol = find_solution(rows, fn="main", kind="func")
    main = find_plan(rows, (main_sol or {}).get("sg", "-1"))
    ok("exact.main_plan", main is not None, text)
    if main is not None:
        ok("exact.main_class", main.get("class") == "Exact", str(main))


def test_unknown_loop_region():
    src = (
        "fn main() -> int:\n"
        "    s : ., mut = 0\n"
        "    for i in 0..3:\n"
        "        s = s + i\n"
        "    return s\n"
    )
    text = dump(src)
    rows = parse_rows(text)
    loop_sol = find_solution(rows, fn="main", kind="for")
    loop = find_plan(rows, (loop_sol or {}).get("sg", "-1"))
    ok("unknown.loop_plan", loop is not None, text)
    if loop is not None:
        ok("unknown.loop_class", loop.get("class") == "UNKNOWN", str(loop))
        ok("unknown.loop_status", loop.get("status") == "UNKNOWN", str(loop))
        ok("unknown.loop_blocking", loop.get("blocking") == "classification-partial", str(loop))
        ok("unknown.loop_candidates", loop.get("candidates") == "0", str(loop))
        ok("unknown.loop_aggregate", loop.get("aggregate") == "UNKNOWN", str(loop))
    main_sol = find_solution(rows, fn="main", kind="func")
    main = find_plan(rows, (main_sol or {}).get("sg", "-1"))
    ok("unknown.parent_plan", main is not None, text)
    if main is not None:
        ok("unknown.parent_class", main.get("class") == "UNKNOWN", str(main))
        ok("unknown.parent_aggregate", main.get("aggregate") == "UNKNOWN", str(main))
    # The loop region must not have a candidate row at all.
    loop_sg = (loop_sol or {}).get("sg")
    cand = [r for r in rows_of(rows, "mapping-candidate", "sg") if r.get("sg") == loop_sg]
    ok("unknown.loop_no_candidate", loop_sg is not None and not cand, str(cand))


def test_mapping_candidates():
    src = (
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "fn main() -> int:\n"
        "    return add(1, 2)\n"
    )
    text = dump(src)
    rows = parse_rows(text)
    cands = rows_of(rows, "mapping-candidate", "sg")
    ok("cand.present", len(cands) >= 1, text)
    allowed = {"Exact", "Causalization", "Approximation", "Degradation", "Delegation"}
    bad = []
    for r in cands:
        if r.get("class") not in allowed:
            bad.append(f"class={r.get('class')}")
        if r.get("state") != "open":
            bad.append(f"state={r.get('state')}")
        if r.get("eligible") not in ("0", "1"):
            bad.append(f"eligible={r.get('eligible')}")
    ok("cand.only_executable_classes", not bad, "\n".join(bad))
    add_sol = find_solution(rows, fn="add", kind="func")
    add_sg = (add_sol or {}).get("sg")
    add_cands = [r for r in cands if r.get("sg") == add_sg]
    ok("cand.add_exact", len(add_cands) == 1 and add_cands[0].get("class") == "Exact", str(add_cands))
    if add_cands:
        ok("cand.add_eligible", add_cands[0].get("eligible") == "1", str(add_cands[0]))
        ok("cand.add_evidence", add_cands[0].get("evidence") == "semantics-preservation", str(add_cands[0]))


def test_special_semantics():
    text = dump("fn main() -> int:\n    return 0\n")
    rows = parse_rows(text)
    special = rows_of(rows, "special-semantics", "kind")
    header = [r for r in rows.get("special-semantics", []) if "kinds" in r]
    ok("special.header", len(header) == 1, text)
    if header:
        ok("special.kinds_six", header[0].get("kinds") == "6", str(header[0]))
        ok("special.none_registered", header[0].get("registered") == "0", str(header[0]))
    ok("special.rows_six", len(special) == 6, text)
    kinds = {r["kind"] for r in special}
    expected_kinds = {"oracle", "bss", "fuzzy", "nu", "transfinite-loop", "unrecomputable"}
    ok("special.kinds", kinds == expected_kinds, f"got={sorted(kinds)}")
    bad = []
    for r in special:
        if r.get("capability") != "none":
            bad.append(f"{r.get('kind')} capability={r.get('capability')}")
        if r.get("default") != "UNKNOWN":
            bad.append(f"{r.get('kind')} default={r.get('default')}")
        if r.get("certificate") != "required":
            bad.append(f"{r.get('kind')} certificate={r.get('certificate')}")
    ok("special.defaults_unknown", not bad, "\n".join(bad))

    by_kind = {r["kind"]: r for r in special}
    forbidden = {
        "oracle": "claim-verified",
        "bss": "to-float",
        "fuzzy": "to-bool",
        "nu": "to-mu",
        "transfinite-loop": "finite-unroll",
        "unrecomputable": "ordinary-evict",
    }
    bad = []
    for kind, sink in forbidden.items():
        r = by_kind.get(kind)
        if r is None or sink not in r.get("forbidden", ""):
            bad.append(f"{kind}: expected forbidden {sink}, got {r}")
    ok("special.forbidden_shortcuts", not bad, "\n".join(bad))

    obligations = {
        "oracle": "exception-channel",
        "bss": "exact-arithmetic",
        "fuzzy": "graded-implication",
        "nu": "coinduction-observation-equivalence",
        "transfinite-loop": "limit-boundary",
        "unrecomputable": "preserve-required-state",
    }
    bad = []
    for kind, obligation in obligations.items():
        r = by_kind.get(kind)
        if r is None or r.get("obligation") != obligation:
            bad.append(f"{kind}: expected {obligation}, got {r}")
    ok("special.obligations", not bad, "\n".join(bad))


def test_selftest():
    text = dump("fn main() -> int:\n    return 0\n")
    rows = parse_rows(text)
    checks = rows_of(rows, "m4-selftest", "check")
    summary = [r for r in rows.get("m4-selftest", []) if "checks" in r]
    ok("selftest.per_check", len(checks) >= 40, text)
    bad = [r for r in checks if r.get("pass") != "1"]
    ok("selftest.all_pass", not bad, "\n".join(str(r) for r in bad))
    names = {r.get("check") for r in checks}
    required = {
        "plan.no_verified",
        "plan.selected_admissible",
        "plan.aggregate_consistent",
        "candidate.causalization.fixpt",
        "candidate.approx.needs_auth",
        "candidate.degrad.needs_auth",
        "candidate.delegation.needs_cap",
        "select.preference.exact",
        "policy.matches",
        "auth.scope.roundtrip",
        "special.bind.roundtrip",
        "special.obligation.code",
        "special.capability.gating",
        "external.cap.roundtrip",
        "select.plan.clean",
        "select.plan.causal",
        "select.plan.partial",
        "select.plan.bss_delegate",
        "select.plan.bss_approx",
        "select.plan.transfinite",
        "apx.select.require",
        "apx.select.require_unavailable",
        "apx.select.forbid",
        "apx.select.prefer",
        "apx.select.avoid",
        "apx.select.conflict",
        "apx.plan_consistent",
    }
    ok("selftest.required_checks", required.issubset(names), f"missing={sorted(required - names)}")
    ok("selftest.summary", len(summary) == 1, text)
    if summary:
        ok("selftest.fail_zero", summary[0].get("fail") == "0", str(summary[0]))
        try:
            ok(
                "selftest.count_match",
                int(summary[0].get("checks", "0")) == int(summary[0].get("pass", "-1"))
                + int(summary[0].get("fail", "-2")),
                str(summary[0]),
            )
        except ValueError:
            ok("selftest.count_match", False, str(summary[0]))


def test_no_verified_or_nonexecutable():
    src = (
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "fn main() -> int:\n"
        "    s : ., mut = 0\n"
        "    for i in 0..3:\n"
        "        s = s + i\n"
        "    return add(s, 1)\n"
    )
    text = dump(src)
    rows = parse_rows(text)
    plan = rows_of(rows, "mapping-plan", "sg")
    bad = []
    for r in plan:
        if r.get("state") == "discharged":
            bad.append(f"sg={r.get('sg')} discharged")
        if r.get("class") == "Non-executable":
            bad.append(f"sg={r.get('sg')} Non-executable")
        if r.get("aggregate") == "NON-EXECUTABLE":
            bad.append(f"sg={r.get('sg')} aggregate NON-EXECUTABLE")
    ok("no_verified.plan", not bad, "\n".join(bad))
    m4_lines = [
        ln
        for ln in text.splitlines()
        if ln.startswith(
            (
                "[mapping-candidate]",
                "[mapping-plan]",
                "[special-binding]",
                "[special-obligation]",
            )
        )
    ]
    ok("no_verified.no_discharge_token", not any("state=discharged" in ln for ln in m4_lines), "\n".join(m4_lines))
    ok("no_verified.no_verified_token", not any("Verified" in ln for ln in m4_lines), "\n".join(m4_lines))


def test_flag_off_has_no_channel():
    text = dump("fn main() -> int:\n    return 0\n", dump_classification=False)
    for prefix in (
        "[classification]",
        "[solution-space]",
        "[mapping-class]",
        "[mapping-policy]",
        "[mapping-candidate]",
        "[mapping-plan]",
        "[special-semantics]",
        "[special-binding]",
        "[special-obligation]",
        "[m4-selftest]",
    ):
        ok(f"flag_off.no_{prefix.strip('[]').replace('-', '_')}", prefix not in text, text)


def run_csr_check(args):
    return subprocess.run(
        [sys.executable, CSR_CHECK] + args, cwd=BASE, capture_output=True, text=True, timeout=180
    )


def build_with_csr(source, env=None):
    """Build with --emit-csr; returns (tmpdir, elf_path, csr_path, result)."""
    td = tempfile.mkdtemp(prefix="m4csr_")
    path = os.path.join(td, "case.cr")
    out = os.path.join(td, "case.bin")
    with open(path, "w", encoding="utf-8") as f:
        f.write(source)
    r = subprocess.run(
        ["nice", "-n", "19", COREC, "build", path, "-o", out, "--static", "--emit-csr"],
        cwd=BASE,
        capture_output=True,
        text=True,
        timeout=240,
        env=env,
    )
    return td, out, out + ".csr", r


def test_csr_mapping_obligations():
    """M4 mapping/special obligations reach CSR1 on the build path only."""
    src = (
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "fn main() -> int:\n"
        "    return add(1, 2)\n"
    )
    td, elf, csr, build = build_with_csr(src)
    try:
        ok("csr.build_rc", build.returncode == 0, build.stdout + build.stderr)
        ok("csr.file", os.path.exists(csr), csr)
        if not os.path.exists(csr):
            return
        stub = run_csr_check(["--check", csr, "--stub"])
        ok("csr.envelope", stub.returncode == 0 and "verified=0" in stub.stdout, stub.stdout + stub.stderr)
        canon = run_csr_check(["--canonical", csr])
        ok("csr.canonical", canon.returncode == 0, canon.stdout + canon.stderr)

        dump = run_csr_check(["--dump", csr])
        ok("csr.dump", dump.returncode == 0, dump.stderr)
        rows = [ln for ln in dump.stdout.splitlines() if ln.startswith("vc ")]
        m8 = [ln for ln in rows if " kind=8 " in ln]
        m9 = [ln for ln in rows if " kind=9 " in ln]
        ok("csr.mapping_preservation", len(m8) >= 2, "\n".join(rows))
        ok("csr.encoding_correctness", len(m8) == len(m9) and len(m9) >= 2, f"k8={len(m8)} k9={len(m9)}")
        bad = [ln for ln in m8 + m9 if "result=unsupported" not in ln or "encoding=unsupported" not in ln]
        ok("csr.mapping_unsupported", not bad, "\n".join(bad))
        ok("csr.no_proved_mapping", all("result=proved" not in ln for ln in m8 + m9), "\n".join(m8 + m9))

        special = [ln for ln in rows if re.search(r" kind=(10|11|13|15|16) ", ln)]
        kinds = set(int(re.search(r" kind=(\d+) ", ln).group(1)) for ln in special)
        ok("csr.special_kinds", {10, 11, 13, 15, 16}.issubset(kinds), f"kinds={sorted(kinds)}")

        # Cross-check: every selected plan node produced one kind-8 row.
        sel = re.findall(
            r"^\[mapping-plan\] sg=\d+ fn=(?:add|main) .* "
            r"class=(?:Exact|Causalization|Approximation|Degradation|Delegation) ",
            dump_m4_channel(src),
            re.MULTILINE,
        )
        ok("csr.selected_matches_plan", len(sel) == len(m8), f"selected={len(sel)} kind8={len(m8)}")

        # Source / graph / deps are carried by PROV/CTXT/DEPS and validated here.
        sys.path.insert(0, os.path.join(BASE, "tests", "kernel"))
        import csr_check as csr_mod

        model = csr_mod.parse(open(csr, "rb").read())
        ok("csr.no_certificates", len(model["certs"]) == 0, f"certs={len(model['certs'])}")
        provs = model["provs"]
        deps = model["deps"]
        bad = []
        for i, o in enumerate(model["obligs"]):
            if o["kind"] != 8:
                continue
            p = provs[o["provenance"]]
            if not any(p["graph_digest"]):
                bad.append(f"vc {i} graph digest zero")
            if p["source_path_idx"] == 0xFFFFFFFF:
                bad.append(f"vc {i} source path missing")
            src_deps = [d for d in deps if d["source"] == i]
            if len(src_deps) != 1 or src_deps[0]["edge_kind"] != 5:
                bad.append(f"vc {i} deps {src_deps}")
            else:
                target = src_deps[0]["target"]
                if model["obligs"][target]["kind"] != 9:
                    bad.append(f"vc {i} dep target kind {model['obligs'][target]['kind']}")
        ok("csr.provenance_and_deps", not bad, "\n".join(bad))
    finally:
        shutil.rmtree(td, ignore_errors=True)


def dump_m4_channel(src):
    """The cir --dump-classification channel for the same source."""
    return dump(src)


def test_csr_placement():
    """Placement result lands in PROV; UNKNOWN cross-domain gets a DIAG blocker."""
    src = (
        "@[!executionDomain(gpu)]\n"
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "fn main() -> int:\n"
        "    return add(1, 2)\n"
    )
    td, elf, csr, build = build_with_csr(src, env=placement_env("gpu"))
    try:
        ok("csrplace.build_rc", build.returncode == 0, build.stdout + build.stderr)
        ok("csrplace.file", os.path.exists(csr), csr)
        if not os.path.exists(csr):
            return
        stub = run_csr_check(["--check", csr, "--stub"])
        ok("csrplace.envelope", stub.returncode == 0 and "verified=0" in stub.stdout, stub.stdout + stub.stderr)
        canon = run_csr_check(["--canonical", csr])
        ok("csrplace.canonical", canon.returncode == 0, canon.stdout + canon.stderr)
        sys.path.insert(0, os.path.join(BASE, "tests", "kernel"))
        import csr_check as csr_mod

        model = csr_mod.parse(open(csr, "rb").read())
        ok("csrplace.diag_section", b"DIAG" in model["entries"], f"sections={sorted(model['entries'])}")
        ok("csrplace.diag_count", len(model["diags"]) >= 2, f"diags={len(model['diags'])}")
        ok("csrplace.no_certs", len(model["certs"]) == 0, f"certs={len(model['certs'])}")
        m_rows = []
        e_rows = []
        for i, o in enumerate(model["obligs"]):
            if o["kind"] == 8:
                m_rows.append(i)
            if o["kind"] == 9:
                e_rows.append(i)
        ok("csrplace.rows", len(m_rows) >= 1 and len(m_rows) == len(e_rows), f"m={m_rows} e={e_rows}")
        diag_obligs = {d["obligation"] for d in model["diags"]}
        bad = []
        seen_gpu = False
        for i in m_rows + e_rows:
            p = model["provs"][model["obligs"][i]["provenance"]]
            gen = model["strs"][p["generator_name_idx"]]
            if "domain=gpu" in gen:
                seen_gpu = True
            if i not in diag_obligs:
                continue
            if "placement=UNKNOWN" not in gen or "migration_required=1" not in gen:
                bad.append(f"vc {i} gen={gen}")
            want_origin = 3 if model["obligs"][i]["kind"] == 9 else 2
            if p["origin"] != want_origin:
                bad.append(f"vc {i} origin={p['origin']}")
            if p["scope"] != 2 or p["region_local_id"] == 0xFFFFFFFFFFFFFFFF:
                bad.append(f"vc {i} scope={p['scope']} region={p['region_local_id']}")
            if model["obligs"][i]["result"] != 3:
                bad.append(f"vc {i} result={model['obligs'][i]['result']}")
        ok("csrplace.prov", seen_gpu and not bad, "\n".join(bad))
        bad = []
        for d in model["diags"]:
            oi = d["obligation"]
            if oi not in m_rows and oi not in e_rows:
                continue
            if model["strs"][d["code"]] not in ("PLACE-MIGRATION", "PLACE-BACKEND"):
                bad.append(f"oblig {oi} code={model['strs'][d['code']]}")
            if d["stage"] != 3 or d["severity"] != 1:
                bad.append(f"oblig {oi} stage={d['stage']} sev={d['severity']}")
            if "migration_required=1" not in model["strs"][d["message"]]:
                bad.append(f"oblig {oi} msg={model['strs'][d['message']]}")
        ok("csrplace.diag", not bad, "\n".join(bad))
    finally:
        shutil.rmtree(td, ignore_errors=True)


def test_csr_placement_clean():
    """A clean cpu placement has no DIAG and stays 11 sections."""
    td, elf, csr, build = build_with_csr(
        "fn add(a: int, b: int) -> int:\n    return a + b\n"
        "fn main() -> int:\n    return add(1, 2)\n",
        env=placement_env(None),
    )
    try:
        ok("csrclean.build_rc", build.returncode == 0, build.stdout + build.stderr)
        if not os.path.exists(csr):
            ok("csrclean.file", False, csr)
            return
        sys.path.insert(0, os.path.join(BASE, "tests", "kernel"))
        import csr_check as csr_mod

        model = csr_mod.parse(open(csr, "rb").read())
        ok("csrclean.sections", len(model["entries"]) == 11 and b"DIAG" not in model["entries"],
           f"sections={sorted(model['entries'])}")
        ok("csrclean.diag_empty", len(model["diags"]) == 0, f"diags={len(model['diags'])}")
        bad = []
        for i, o in enumerate(model["obligs"]):
            if o["kind"] in (8, 9):
                p = model["provs"][o["provenance"]]
                gen = model["strs"][p["generator_name_idx"]]
                if "placement=PLACED" not in gen or "domain=cpu" not in gen:
                    bad.append(f"vc {i} gen={gen}")
        ok("csrclean.prov_placed", not bad, "\n".join(bad))
    finally:
        shutil.rmtree(td, ignore_errors=True)


def test_csr_check_path_unchanged():
    """The check path has no HDFG, so it must not grow M4 obligations."""
    td = tempfile.mkdtemp(prefix="m4csrcheck_")
    try:
        path = os.path.join(td, "case.cr")
        csr = os.path.join(td, "case.csr")
        with open(path, "w", encoding="utf-8") as f:
            f.write("fn main() -> int:\n    return 0\n")
        r = subprocess.run(
            ["nice", "-n", "19", COREC, "check", path, "--csr-out", csr],
            cwd=BASE,
            capture_output=True,
            text=True,
            timeout=120,
        )
        ok("csrcheck.rc", r.returncode == 0, r.stdout + r.stderr)
        if not os.path.exists(csr):
            ok("csrcheck.file", False, r.stdout + r.stderr)
            return
        dump = run_csr_check(["--dump", csr])
        rows = [ln for ln in dump.stdout.splitlines() if ln.startswith("vc ")]
        m4 = [ln for ln in rows if re.search(r" kind=(8|9|10|11|13|15) ", ln)]
        ok("csrcheck.no_m4_kinds", not m4, "\n".join(m4))
        stub = run_csr_check(["--check", csr, "--stub"])
        ok("csrcheck.envelope", stub.returncode == 0, stub.stdout + stub.stderr)
    finally:
        shutil.rmtree(td, ignore_errors=True)


def placement_env(domains):
    env = dict(os.environ)
    if domains is None:
        env.pop("CORE_EXECUTION_DOMAINS", None)
    else:
        env["CORE_EXECUTION_DOMAINS"] = domains
    return env


def plan_for_fn(rows, fn, kind="func"):
    sol = find_solution(rows, fn=fn, kind=kind)
    if sol is None:
        return None
    return find_plan(rows, sol.get("sg"))


def test_proof_carrying_interface():
    src = (
        "fn main() -> int:\n"
        "    x : ., mut = 0\n"
        "    y : ., mut = 0\n"
        "    x = y + 1\n"
        "    y = x + 1\n"
        "    for i in 0..3:\n"
        "        x = x + i\n"
        "    return x + y\n"
    )
    text = dump(src)
    rows = parse_rows(text)
    pc = rows_of(rows, "m4-pc", "schema")
    ok("pc.section", len(pc) >= 1, text)
    plan_rows = [ln for ln in text.splitlines() if ln.startswith("[mapping-plan] sg=")]
    ok("pc.plan_no_receipt", all(" pc=none" in ln for ln in plan_rows),
       "\n".join(plan_rows))
    lines = [ln for ln in text.splitlines() if ln.startswith("[m4-pc]")]
    blob = "\n".join(lines)
    ok("pc.fixpt_verified", "fixpt op=identity" in blob and "result=verified" in blob, blob)
    ok("pc.fixpt_nonmonotone", "op=nonmonotone" in blob and "result=rejected" in blob, blob)
    ok("pc.mutual_verified", "rel=equality" in blob and "result=verified" in blob, blob)
    ok("pc.mutual_onesided", "rel=onesided" in blob and "result=rejected" in blob, blob)
    ok("pc.csr_kinds", "inferred_property:7+fixed_point:10" in blob
       and "7+other:16" in blob, blob)
    ok("pc.gate_defaults", "no_receipt=UNKNOWN" in blob and "candidate_only=UNKNOWN" in blob, blob)
    # Classification channel itself must not upgrade without receipts.
    cls_lines = [ln for ln in text.splitlines()
                 if ln.startswith("[classification] sg=")]
    ok("pc.no_unreceipted_upgrade",
       all("loop=FIXPT" not in ln and "relation=MUTUAL" not in ln for ln in cls_lines),
       "\n".join(cls_lines))
    # Receipt gate self-tests are part of the same channel.
    checks = {r.get("check"): r for r in rows_of(rows, "m4-selftest", "check")}
    required = [
        "pc.lattice.fixpt.identity",
        "pc.lattice.fixpt.nonmonotone",
        "pc.lattice.mutual.eq",
        "pc.lattice.mutual.onesided",
        "pc.gate.verified_fixpt",
        "pc.receipt.object",
        "pc.gate.no_receipt",
        "pc.gate.unproven",
        "pc.gate.unsupported",
        "pc.gate.candidate_only",
        "pc.gate.identity_mismatch",
        "pc.gate.structural_mismatch",
        "pc.gate.verified_mutual",
        "pc.gate.mutual_unproven",
        "pc.classifier.fixpt",
        "pc.classifier.mutual",
        "pc.plan.fixpt",
        "pc.plan.mutual",
        "pc.plan.mutual_candidates",
        "pc.csr.kinds",
    ]
    missing = [n for n in required if n not in checks]
    bad = [n for n in required if n in checks and checks[n].get("pass") != "1"]
    ok("pc.selftest_checks", not missing and not bad,
       f"missing={missing} failed={bad}")
    ok("pc.selftest_fail_zero", "[m4-selftest] checks=" in text
       and all(" fail=0" in ln for ln in text.splitlines()
               if ln.startswith("[m4-selftest] checks=")), text[-500:])


def test_pc_selftest_command():
    """`corec pc-selftest` emits kind 7/10/16 obligations with CSR1 CERT."""
    # The receipt path requires the independently built McTT kernel. The m4
    # area does not build it (the kernel job owns that), so skip the receipt
    # assertions there instead of turning a missing optional tool into a red.
    if not os.path.exists(os.path.join(BASE, "build", "kernel")):
        ok("pccmd.skip_no_kernel", True)
        return
    td = tempfile.mkdtemp(prefix="m4pccmd_")
    csr = os.path.join(td, "pc.csr")
    try:
        r = subprocess.run(
            ["nice", "-n", "19", COREC, "pc-selftest", "-o", csr],
            cwd=BASE, capture_output=True, text=True, timeout=180
        )
        out = r.stdout + r.stderr
        ok("pccmd.rc", r.returncode == 0, out[-400:])
        ok("pccmd.file", os.path.exists(csr), csr)
        if not os.path.exists(csr):
            return
        ok("pccmd.counts", "total=10 proved=10 certs=10" in out
           and "kernel=checked" in out, out[-400:])
        ok("pccmd.receipts", "verified_receipts=fixpt,mutual" in out, out[-300:])
        obl = [ln for ln in out.splitlines() if ln.startswith("[pc-selftest] obligation=")]
        ok("pccmd.obligations", len(obl) == 10, "\n".join(obl))
        ok("pccmd.kinds",
           sum(1 for ln in obl if "kind=7 " in ln) == 8
           and sum(1 for ln in obl if "kind=10 " in ln) == 1
           and sum(1 for ln in obl if "kind=16 " in ln) == 1,
           "\n".join(obl))
        dump = run_csr_check(["--dump", csr])
        rows = [ln for ln in dump.stdout.splitlines() if ln.startswith("vc ")]
        ok("pccmd.csr_rows", len(rows) == 10
           and all("result=proved" in ln for ln in rows), "\n".join(rows))
        stub = run_csr_check(["--check", csr, "--stub"])
        ok("pccmd.envelope", stub.returncode == 0, stub.stdout + stub.stderr)
        can = run_csr_check(["--canonical", csr])
        ok("pccmd.canonical", can.returncode == 0, can.stdout + can.stderr)
    finally:
        shutil.rmtree(td, ignore_errors=True)


def test_apx_function_labels():
    base = "fn add(a: int, b: int) -> int:\n    return a + b\nfn main() -> int:\n    return add(1, 2)\n"
    # REQUIRE approximation: no Approx candidate exists for a clean DAG, so the
    # plan must stay UNKNOWN with an explicit blocker.
    cases = [
        ("@[!apx]\n", "require", "UNKNOWN", "apx-required-unavailable", "function"),
        ("@[!-apx]\n", "forbid", "Exact", "none", "none"),
        ("@[-apx]\n", "avoid", "Exact", "none", "none"),
        ("@[apx]\n", "prefer", "Exact", "none", "function"),
    ]
    for prefix, mode, cls, blocking, auth in cases:
        text = dump(prefix + base)
        row = plan_for_fn(parse_rows(text), "add")
        ok(f"apx.{mode}_plan", row is not None, text)
        if row is None:
            continue
        ok(f"apx.{mode}_class", row.get("class") == cls, str(row))
        ok(f"apx.{mode}_mode", row.get("apx") == mode, str(row))
        ok(f"apx.{mode}_blocking", row.get("blocking") == blocking, str(row))
        ok(f"apx.{mode}_auth", row.get("apx_authorization") == auth, str(row))
    # Conflicting hard labels are never resolved silently.
    text = dump("@[!apx, !-apx]\n" + base)
    row = plan_for_fn(parse_rows(text), "add")
    ok("apx.conflict_plan", row is not None, text)
    if row is not None:
        ok("apx.conflict_class", row.get("class") == "UNKNOWN", str(row))
        ok("apx.conflict_mode", row.get("apx") == "conflict", str(row))
        ok("apx.conflict_blocking", row.get("blocking") == "apx-conflict", str(row))


def test_apx_value_authorization():
    src = (
        "fn main() -> int:\n"
        "    x : int, apx = 42\n"
        "    y : int = 1\n"
        "    return x + y\n"
    )
    text = dump(src)
    row = plan_for_fn(parse_rows(text), "main")
    ok("apx.value_plan", row is not None, text)
    if row is not None:
        ok("apx.value_values", int(row.get("apx_values", "0")) >= 1, str(row))
        ok("apx.value_auth", "value" in row.get("apx_authorization", ""), str(row))


def test_placement_default_cpu():
    text = dump("fn add(a: int, b: int) -> int:\n    return a + b\n"
                "fn main() -> int:\n    return add(1, 2)\n")
    rows = parse_rows(text)
    add = plan_for_fn(rows, "add")
    ok("place.default_plan", add is not None, text)
    if add is not None:
        ok("place.default_domain", add.get("domain") == "cpu", str(add))
        ok("place.default_status", add.get("placement") == "PLACED", str(add))
        ok("place.default_migration", add.get("migration_required") == "0", str(add))
        ok("place.default_authority", add.get("authority") == "compiler", str(add))
        ok("place.default_capability", add.get("capability") == "1", str(add))
        ok("place.default_reason", add.get("placement_reason") == "auto-cpu", str(add))


def test_placement_function_labels():
    env = placement_env("gpu,fpgaA")
    base = "fn add(a: int, b: int) -> int:\n    return a + b\nfn main() -> int:\n    return add(1, 2)\n"
    # REQUIRE(cpu): a real placement.
    text = dump("@[!executionDomain(cpu)]\n" + base, env=env)
    add = plan_for_fn(parse_rows(text), "add")
    ok("place.req_cpu_plan", add is not None, text)
    if add is not None:
        ok("place.req_cpu_status", add.get("placement") == "PLACED", str(add))
        ok("place.req_cpu_domain", add.get("domain") == "cpu", str(add))
        ok("place.req_cpu_authority", add.get("authority") == "deployment", str(add))
        ok("place.req_cpu_reason", add.get("placement_reason") == "required-cpu", str(add))
        ok("place.req_cpu_migration", add.get("migration_required") == "0", str(add))
    # REQUIRE(gpu): available, but cross-domain migration is not implemented.
    text = dump("@[!executionDomain(gpu)]\n" + base, env=env)
    add = plan_for_fn(parse_rows(text), "add")
    ok("place.req_remote_plan", add is not None, text)
    if add is not None:
        ok("place.req_remote_status", add.get("placement") == "UNKNOWN", str(add))
        ok("place.req_remote_domain", add.get("domain") == "gpu", str(add))
        ok("place.req_remote_migration", add.get("migration_required") == "1", str(add))
        ok("place.req_remote_capability", add.get("capability") == "1", str(add))
        ok("place.req_remote_reason", add.get("placement_reason") in ("migration-unimplemented", "backend-mismatch"), str(add))
    # PREFER(gpu): advisory candidate only.
    text = dump("@[executionDomain(gpu)]\n" + base, env=env)
    add = plan_for_fn(parse_rows(text), "add")
    ok("place.prefer_plan", add is not None, text)
    if add is not None:
        ok("place.prefer_status", add.get("placement") == "CANDIDATE", str(add))
        ok("place.prefer_domain", add.get("domain") == "gpu", str(add))
        ok("place.prefer_migration", add.get("migration_required") == "1", str(add))
        ok("place.prefer_authority", add.get("authority") == "advisory", str(add))
        ok("place.prefer_reason", add.get("placement_reason") == "prefer-candidate", str(add))
    # AVOID(gpu): advisory only, no placement conclusion.
    text = dump("@[-executionDomain(gpu)]\n" + base, env=env)
    add = plan_for_fn(parse_rows(text), "add")
    ok("place.avoid_plan", add is not None, text)
    if add is not None:
        ok("place.avoid_status", add.get("placement") == "UNKNOWN", str(add))
        ok("place.avoid_authority", add.get("authority") == "advisory", str(add))
        ok("place.avoid_reason", add.get("placement_reason") == "avoid-advisory", str(add))


def test_placement_region_labels():
    src = (
        "fn work() -> int:\n"
        "    s : ., mut = 0\n"
        "    @!executionDomain(gpu)\n"
        "    for i in 0..3:\n"
        "        s = s + i\n"
        "    return s\n"
        "fn main() -> int:\n"
        "    return work()\n"
    )
    text = dump(src, env=placement_env("gpu"))
    rows = parse_rows(text)
    fnrow = plan_for_fn(rows, "work")
    loop = plan_for_fn(rows, "work", kind="for")
    ok("place.region_fn", fnrow is not None and loop is not None, text)
    if fnrow is not None:
        ok("place.region_fn_auto", fnrow.get("placement") == "PLACED" and fnrow.get("domain") == "cpu", str(fnrow))
    if loop is not None:
        ok("place.region_loop_unknown", loop.get("placement") == "UNKNOWN", str(loop))
        ok("place.region_loop_domain", loop.get("domain") == "gpu", str(loop))
        ok("place.region_loop_migration", loop.get("migration_required") == "1", str(loop))
        ok("place.region_loop_reason", loop.get("placement_reason") in ("migration-unimplemented", "backend-mismatch"), str(loop))


def run_corec(args, env=None):
    return subprocess.run(
        ["nice", "-n", "19", COREC] + args,
        cwd=BASE,
        capture_output=True,
        text=True,
        timeout=180,
        env=env,
    )


def test_placement_missing_domain_rejected():
    src = (
        "@[!executionDomain(gpu)]\n"
        "fn add(a: int, b: int) -> int:\n    return a + b\n"
        "fn main() -> int:\n    return add(1, 2)\n"
    )
    td = tempfile.mkdtemp(prefix="m4place_")
    try:
        path = os.path.join(td, "case.cr")
        with open(path, "w", encoding="utf-8") as f:
            f.write(src)
        r = run_corec(["check", path], env=placement_env(None))
        ok("place.missing_req_rejected", r.returncode != 0 and "ED01" in (r.stdout + r.stderr),
           r.stdout + r.stderr)
        # FORBID(cpu) with no alternative domain is ED03, not a fabricated placement.
        src2 = (
            "@[!-executionDomain(cpu)]\n"
            "fn add(a: int, b: int) -> int:\n    return a + b\n"
            "fn main() -> int:\n    return add(1, 2)\n"
        )
        with open(path, "w", encoding="utf-8") as f:
            f.write(src2)
        r2 = run_corec(["check", path], env=placement_env(None))
        ok("place.forbid_all_rejected", r2.returncode != 0 and "ED03" in (r2.stdout + r2.stderr),
           r2.stdout + r2.stderr)
        # With gpu available, FORBID(cpu) is legal but needs migration -> UNKNOWN.
        r3 = run_corec(["cir", path], env=placement_env("gpu"))
        ok("place.forbid_cpu_env", r3.returncode == 0, r3.stdout + r3.stderr)
    finally:
        shutil.rmtree(td, ignore_errors=True)


def test_placement_no_fabricated():
    text = dump("fn add(a: int, b: int) -> int:\n    return a + b\n"
                "fn main() -> int:\n    return add(1, 2)\n")
    rows = parse_rows(text)
    bad = []
    for r in rows_of(rows, "mapping-plan", "sg"):
        st = r.get("placement")
        dom = r.get("domain")
        mig = r.get("migration_required")
        cap = r.get("capability")
        if st == "PLACED" and (dom != "cpu" or mig != "0" or cap != "1"):
            bad.append(f"sg={r.get('sg')} PLACED domain={dom} mig={mig} cap={cap}")
        if st == "CANDIDATE" and (cap != "1" or dom is None):
            bad.append(f"sg={r.get('sg')} CANDIDATE domain={dom} cap={cap}")
        if st == "NON-EXECUTABLE" and cap != "0":
            bad.append(f"sg={r.get('sg')} NON-EXECUTABLE cap={cap}")
    ok("place.no_fabricated_scan", not bad, "\n".join(bad))


def test_cold_warm_stable():
    src = (
        "fn main() -> int:\n"
        "    s : ., mut = 0\n"
        "    for i in 0..3:\n"
        "        s = s + i\n"
        "    return s\n"
    )
    td = tempfile.mkdtemp(prefix="m4nc_warm_")
    try:
        path = os.path.join(td, "warm.cr")
        out_path = os.path.join(td, "warm.cir")
        with open(path, "w", encoding="utf-8") as f:
            f.write(src)
        first, _, rc1 = run_cir("", path=path, out=out_path)
        second, _, rc2 = run_cir("", path=path, out=out_path)
        ok("warm.rc", rc1 == 0 and rc2 == 0, f"rc1={rc1} rc2={rc2}")
        prefix = (
            "[solution-space]",
            "[mapping-class]",
            "[mapping-policy]",
            "[mapping-candidate]",
            "[mapping-plan]",
            "[special-semantics]",
            "[special-binding]",
            "[special-obligation]",
            "[m4-selftest]",
        )
        lines1 = [ln for ln in first.splitlines() if ln.startswith(prefix)]
        lines2 = [ln for ln in second.splitlines() if ln.startswith(prefix)]
        ok("warm.sections_present", len(lines1) > 10, first)
        ok("warm.stable", lines1 == lines2, "cold:\n" + "\n".join(lines1) + "\nwarm:\n" + "\n".join(lines2))
    finally:
        shutil.rmtree(td, ignore_errors=True)


def main():
    if not os.path.exists(COREC):
        print(f"[FAIL] missing native compiler: {COREC}")
        return 1
    test_objects_present()
    test_solution_space_honest()
    test_mapping_classes()
    test_mapping_policy()
    test_exact_selection_clean_region()
    test_unknown_loop_region()
    test_mapping_candidates()
    test_special_semantics()
    test_selftest()
    test_no_verified_or_nonexecutable()
    test_flag_off_has_no_channel()
    test_csr_mapping_obligations()
    test_csr_placement()
    test_csr_placement_clean()
    test_csr_check_path_unchanged()
    test_proof_carrying_interface()
    test_pc_selftest_command()
    test_apx_function_labels()
    test_apx_value_authorization()
    test_placement_default_cpu()
    test_placement_function_labels()
    test_placement_region_labels()
    test_placement_missing_domain_rejected()
    test_placement_no_fabricated()
    test_cold_warm_stable()
    print(f"\n{passed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
