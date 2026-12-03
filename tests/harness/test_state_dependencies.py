#!/usr/bin/env python3
"""S1 state-dependency and logical-boundary audit.

Every mutable compiler global must have exactly one logical owner in
compiler_state_owners.tsv, and the declared result dependency graph must be
acyclic. `LegacyGlobals` is the explicit migration bucket for the 617 central
declarations in globals.cr; it is counted and must shrink in S2-S5.
"""

from __future__ import annotations

from collections import Counter, defaultdict
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
BASELINE = HERE / "compiler_state_baseline.txt"
OWNERS = HERE / "compiler_state_owners.tsv"
GRAPH = HERE / "compiler_state_graph.tsv"
VALID = {
    "Workspace", "FrontendResult", "HDFG", "DerivationResult",
    "AnalysisResult", "MappingResult", "ValidationResult", "EncodingResult",
    "CacheFacts", "Diagnostics", "Driver", "LegacyGlobals", "Artifact",
}


def read_baseline() -> set[str]:
    return {
        line.split("\t", 1)[0]
        for line in BASELINE.read_text().splitlines()
        if line and not line.startswith("#")
    }


def read_owners() -> dict[str, str]:
    owners: dict[str, str] = {}
    for line in OWNERS.read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        name, owner, _file = line.split("\t")
        if name in owners:
            raise SystemExit(f"duplicate owner for {name}")
        owners[name] = owner
    return owners


def read_edges() -> list[tuple[str, str]]:
    edges = []
    for line in GRAPH.read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        a, b, _contract = line.split("\t")
        edges.append((a, b))
    return edges


def topo(edges: list[tuple[str, str]]) -> bool:
    nodes = {a for a, _ in edges} | {b for _, b in edges}
    indeg = {n: 0 for n in nodes}
    adj = defaultdict(list)
    for a, b in edges:
        adj[a].append(b)
        indeg[b] += 1
    q = [n for n, d in indeg.items() if d == 0]
    seen = 0
    while q:
        n = q.pop()
        seen += 1
        for m in adj[n]:
            indeg[m] -= 1
            if indeg[m] == 0:
                q.append(m)
    return seen == len(nodes)


def main() -> int:
    baseline = read_baseline()
    owners = read_owners()
    edges = read_edges()
    failed = False
    missing = baseline - set(owners)
    extra = set(owners) - baseline
    if missing:
        print(f"FAIL: {len(missing)} baseline globals have no logical owner")
        for n in sorted(missing)[:20]:
            print("  ", n)
        failed = True
    if extra:
        print(f"FAIL: {len(extra)} owners have no matching baseline global")
        for n in sorted(extra)[:20]:
            print("  ", n)
        failed = True
    bad = sorted({o for o in owners.values() if o not in VALID})
    if bad:
        print("FAIL: unknown owner(s):", bad)
        failed = True
    if not topo(edges):
        print("FAIL: result dependency graph has a cycle")
        failed = True
    counts = Counter(owners.values())
    print("S1 owners:", " ".join(f"{k}={v}" for k, v in sorted(counts.items())))
    print(f"S1 graph: {len(edges)} edges, acyclic={topo(edges)}")
    if failed:
        print("S1 audit: FAIL")
        return 1
    print(f"S1 audit: PASS · {len(owners)} globals owned, legacy bucket={counts.get('LegacyGlobals',0)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
