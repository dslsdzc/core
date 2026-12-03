#!/usr/bin/env python3
"""V6 M1 HDFG four-dimensional classification (graph-fact subset) regression.

The observation channel is `corec cir FILE --dump-classification`, which prints
one `[classification] sg=...` line per SG region after the normal `cir` text
dump. The channel is read-only and adds no artifact beyond the usual `.cir`
DOT file.

What this suite checks (see docs/developer/syntax.md §17.7.1/§17.7.2 and the
architecture document "图分类的维度" plus S16/S23):

  * acyclic pure computation -> dep=DAG, loop=N/A, relation=NONMUTUAL, and the
    profile can be complete for the M1 graph-fact subset;
  * a `for`/`while` region with a back edge and state progression -> dep=CYCLIC,
    loop=ITER (candidate evidence, not FIXPT); the enclosing function region
    keeps its own UNKNOWN loop value instead of copying the child;
  * a looping region with a reachable back edge but no state progression
    (`loop: continue`) -> loop=UNKNOWN. UNKNOWN is
    not rewritten to DAG and is not a negative conclusion;
  * two cross-coupled mutable updates -> relation=UNKNOWN with
    mutual_candidates=1. M1 has no joint constraint predicate node, so the form
    must not be upgraded to MUTUAL;
  * no profile ever emits FIXPT or MUTUAL in M1;
  * the channel is absent without the flag and is byte-stable across a cold and
    a warm `.cir` cache run.

The suite is intentionally small: it verifies the classification framework and
the judgement boundaries, not the full V6 relationship/validation semantics.
"""

import os
import re
import shutil
import subprocess
import tempfile

BASE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
COREC = os.path.join(BASE, "build", "corec")

passed = 0
failed = 0

REGION_RE = re.compile(r"^\[classification\] sg=(\d+) (.*)$", re.MULTILINE)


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


def run_cir(source, dump_classification=True, path=None, out=None):
    """Run `corec cir`; returns (stdout, stderr, returncode)."""
    if path is None:
        path = os.path.join(tempfile.mkdtemp(prefix="v6cls_"), "case.cr")
        with open(path, "w", encoding="utf-8") as f:
            f.write(source)
    if out is None:
        out = os.path.splitext(path)[0] + ".cir"
    args = [COREC, "cir", path, "-o", out]
    if dump_classification:
        args.append("--dump-classification")
    r = subprocess.run(args, cwd=BASE, capture_output=True, text=True, timeout=120)
    return r.stdout, r.stderr, r.returncode, path, out


def cir_dump(source, dump_classification=True):
    td = tempfile.mkdtemp(prefix="v6cls_")
    try:
        path = os.path.join(td, "case.cr")
        out_path = os.path.join(td, "case.cir")
        with open(path, "w", encoding="utf-8") as f:
            f.write(source)
        out, err, rc, _, _ = run_cir(
            "", dump_classification=dump_classification, path=path, out=out_path
        )
        assert rc == 0, f"cir failed rc={rc}\nstdout={out}\nstderr={err}"
        return out
    finally:
        shutil.rmtree(td, ignore_errors=True)


def parse_regions(text):
    regions = []
    for m in REGION_RE.finditer(text):
        row = {"sg": int(m.group(1))}
        for token in m.group(2).split():
            if "=" not in token:
                continue
            key, value = token.split("=", 1)
            row[key] = value
        regions.append(row)
    return regions


def find_region(regions, fn=None, kind=None):
    for row in regions:
        if fn is not None and row.get("fn") != fn:
            continue
        if kind is not None and row.get("kind") != kind:
            continue
        return row
    return None


def no_unproved_values(regions):
    bad = []
    for row in regions:
        if row.get("loop") == "FIXPT":
            bad.append(f"sg={row['sg']} loop=FIXPT")
        if row.get("relation") == "MUTUAL":
            bad.append(f"sg={row['sg']} relation=MUTUAL")
    return bad


def test_dag_pure():
    src = (
        "fn add(a: int, b: int) -> int:\n"
        "    return a + b\n"
        "fn main() -> int:\n"
        "    return add(1, 2)\n"
    )
    out = cir_dump(src)
    regions = parse_regions(out)
    ok("dag.parse", len(regions) >= 2, out)
    add = find_region(regions, fn="add", kind="func")
    ok("dag.add_present", add is not None, out)
    if add is not None:
        ok("dag.add_dep", add.get("dep") == "DAG", str(add))
        ok("dag.add_loop_na", add.get("loop") == "N/A", str(add))
        ok("dag.add_relation_nonmutual", add.get("relation") == "NONMUTUAL", str(add))
        ok("dag.add_knowledge_full", add.get("knowledge") == "FULL", str(add))
    main = find_region(regions, fn="main", kind="func")
    ok("dag.main_dep", main is not None and main.get("dep") == "DAG", str(main))
    bad = no_unproved_values(regions)
    ok("dag.no_unproved_values", not bad, "\n".join(bad) if bad else out)


def test_iter_candidate():
    src = (
        "fn main() -> int:\n"
        "    s : ., mut = 0\n"
        "    for i in 0..3:\n"
        "        s = s + i\n"
        "    return s\n"
    )
    out = cir_dump(src)
    regions = parse_regions(out)
    loop = find_region(regions, fn="main", kind="for")
    ok("iter.loop_present", loop is not None, out)
    if loop is not None:
        ok("iter.dep_cyclic", loop.get("dep") == "CYCLIC", str(loop))
        ok("iter.loop_iter", loop.get("loop") == "ITER", str(loop))
        ok(
            "iter.loop_reason",
            "state-progression" in loop.get("reason", ""),
            str(loop),
        )
        try:
            ok("iter.feedback_var", int(loop.get("feedback_vars", "0")) >= 1, str(loop))
        except ValueError:
            ok("iter.feedback_var", False, str(loop))
    parent = find_region(regions, fn="main", kind="func")
    ok("iter.parent_present", parent is not None, out)
    if parent is not None:
        ok("iter.parent_dep_cyclic", parent.get("dep") == "CYCLIC", str(parent))
        # Rule 5/6: the child's ITER does not overwrite the parent region.
        ok("iter.parent_not_iter", parent.get("loop") != "ITER", str(parent))
        ok("iter.parent_loop_unknown", parent.get("loop") == "UNKNOWN", str(parent))
    bad = no_unproved_values(regions)
    ok("iter.no_unproved_values", not bad, "\n".join(bad) if bad else out)


def test_while_candidate():
    src = (
        "fn main() -> int:\n"
        "    i : ., mut = 0\n"
        "    while i < 3:\n"
        "        i = i + 1\n"
        "    return i\n"
    )
    out = cir_dump(src)
    regions = parse_regions(out)
    loop = find_region(regions, fn="main", kind="loop")
    ok("while.loop_present", loop is not None, out)
    if loop is not None:
        ok("while.dep_cyclic", loop.get("dep") == "CYCLIC", str(loop))
        ok("while.loop_iter", loop.get("loop") == "ITER", str(loop))
    bad = no_unproved_values(regions)
    ok("while.no_unproved_values", not bad, "\n".join(bad) if bad else out)


def test_unknown_cycle():
    src = "fn main() -> int:\n    loop:\n        continue\n    return 0\n"
    out = cir_dump(src)
    regions = parse_regions(out)
    loop = find_region(regions, fn="main", kind="loop")
    ok("unknown.loop_present", loop is not None, out)
    if loop is not None:
        ok("unknown.dep_cyclic", loop.get("dep") == "CYCLIC", str(loop))
        ok("unknown.loop_unknown", loop.get("loop") == "UNKNOWN", str(loop))
        ok(
            "unknown.loop_reason",
            "cycle-without-state-progression" in loop.get("reason", ""),
            str(loop),
        )
        # UNKNOWN is not a negative conclusion: the same profile must not claim
        # DAG (no cycle) or FIXPT (proved fixpoint).
        ok("unknown.not_dag", loop.get("dep") != "DAG", str(loop))
        ok("unknown.not_fixpt", loop.get("loop") != "FIXPT", str(loop))
        ok("unknown.knowledge_partial", loop.get("knowledge") == "PARTIAL", str(loop))
    bad = no_unproved_values(regions)
    ok("unknown.no_unproved_values", not bad, "\n".join(bad) if bad else out)


def test_mutual_candidate():
    src = (
        "fn main() -> int:\n"
        "    x : ., mut = 0\n"
        "    y : ., mut = 0\n"
        "    x = y + 1\n"
        "    y = x + 1\n"
        "    return x + y\n"
    )
    out = cir_dump(src)
    regions = parse_regions(out)
    fn = find_region(regions, fn="main", kind="func")
    ok("mutual.region_present", fn is not None, out)
    if fn is not None:
        ok("mutual.candidate", fn.get("mutual_candidates") == "1", str(fn))
        ok("mutual.relation_unknown", fn.get("relation") == "UNKNOWN", str(fn))
        ok("mutual.reason", "cross-coupled-candidate" in fn.get("reason", ""), str(fn))
        # Candidate is not a conclusion: M1 has no joint predicate node.
        ok("mutual.not_claimed", fn.get("relation") != "MUTUAL", str(fn))
        try:
            ok("mutual.feedback_vars", int(fn.get("feedback_vars", "0")) >= 2, str(fn))
        except ValueError:
            ok("mutual.feedback_vars", False, str(fn))
    bad = no_unproved_values(regions)
    ok("mutual.no_unproved_values", not bad, "\n".join(bad) if bad else out)


def test_flag_off_has_no_channel():
    src = "fn main() -> int:\n    return 0\n"
    out = cir_dump(src, dump_classification=False)
    ok("flag_off.no_channel", "[classification]" not in out, out)


def test_cold_warm_stable():
    src = (
        "fn main() -> int:\n"
        "    s : ., mut = 0\n"
        "    for i in 0..3:\n"
        "        s = s + i\n"
        "    return s\n"
    )
    td = tempfile.mkdtemp(prefix="v6cls_warm_")
    try:
        path = os.path.join(td, "warm.cr")
        out_path = os.path.join(td, "warm.cir")
        with open(path, "w", encoding="utf-8") as f:
            f.write(src)
        first, _, rc1, _, _ = run_cir("", dump_classification=True, path=path, out=out_path)
        second, _, rc2, _, _ = run_cir("", dump_classification=True, path=path, out=out_path)
        ok("warm.rc", rc1 == 0 and rc2 == 0, f"rc1={rc1} rc2={rc2}")
        cls1 = [ln for ln in first.splitlines() if ln.startswith("[classification]")]
        cls2 = [ln for ln in second.splitlines() if ln.startswith("[classification]")]
        ok("warm.region_lines", len(cls1) > 2, first)
        ok("warm.stable", cls1 == cls2, "cold:\n" + "\n".join(cls1) + "\nwarm:\n" + "\n".join(cls2))
    finally:
        shutil.rmtree(td, ignore_errors=True)


def main():
    if not os.path.exists(COREC):
        print(f"[FAIL] missing native compiler: {COREC}")
        return 1
    test_dag_pure()
    test_iter_candidate()
    test_while_candidate()
    test_unknown_cycle()
    test_mutual_candidate()
    test_flag_off_has_no_channel()
    test_cold_warm_stable()
    print(f"\n{passed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
