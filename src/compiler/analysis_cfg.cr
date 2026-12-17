// === analysis_cfg.cr ===
// Control-flow queries derived from the HDFG. This is not a second IR: the
// edges live only as a read-only view over the original nodes.

type AnalysisEdge = <
    target: int
    condition: AnalysisPathPredicate
>

fn analysisPathEmpty() -> AnalysisPathPredicate:
    return <atoms: [], unknown: false>

fn analysisPathUnknown() -> AnalysisPathPredicate:
    return <atoms: [], unknown: true>

fn analysisPathEquals(left: AnalysisPathPredicate, right: AnalysisPathPredicate) -> bool:
    if left.unknown != right.unknown:
        return false
    if sequenceCount(left.atoms) != sequenceCount(right.atoms):
        return false
    for index in 0..sequenceCount(left.atoms):
        leftAtom := left.atoms[index]
        rightAtom := right.atoms[index]
        if leftAtom.matchNode != rightAtom.matchNode || leftAtom.row != rightAtom.row || leftAtom.taken != rightAtom.taken:
            return false
    return true

fn analysisPathAppend(path: AnalysisPathPredicate, atom: AnalysisPathAtom) -> AnalysisPathPredicate:
    if path.unknown:
        return path
    return <
        atoms: [...path.atoms, atom]
        unknown: false
    >

fn analysisPathExtend(path: AnalysisPathPredicate, condition: AnalysisPathPredicate) -> AnalysisPathPredicate:
    if condition.unknown:
        return analysisPathUnknown()
    result: AnalysisPathPredicate, mut = path
    for atom in condition.atoms:
        result = analysisPathAppend(result, atom)
    return result

// There is no fixed path-length cap. The solver widens at loop headers, so
// acyclic branch nesting keeps its full branch history and only back-edge
// re-entry collapses the path predicate.


type AnalysisNodeRange = <
    enter: int
    exit: int
>

// Regions are created in DFS order, so their enter positions are nondecreasing.
// Merge the Unsafe regions into disjoint half-open ranges once; repeated node
// membership checks then become a binary search instead of a full region scan.
fn analysisUnsafeRanges(state: &CompilerState) -> [AnalysisNodeRange]:
    ranges: [AnalysisNodeRange], mut = []
    nodeCount := sequenceCount(state.hdfg.nodes)
    for subgraph in state.hdfg.subgraphs:
        if subgraph.kind != SubgraphKind::Unsafe:
            next
        enter := subgraph.enter
        exit := match subgraph.exit:
            | none => nodeCount
            | found => found
        if exit <= enter || enter < 0:
            next
        if sequenceCount(ranges) == 0:
            ranges = [...ranges, <enter: enter, exit: exit>]
        else:
            lastIndex := sequenceCount(ranges) - 1
            last := ranges[lastIndex]
            if enter <= last.exit:
                mergedExit := if exit > last.exit => exit else => last.exit
                ranges = replaceItem(ranges, lastIndex, <enter: last.enter, exit: mergedExit>)
            else:
                ranges = [...ranges, <enter: enter, exit: exit>]
    return ranges

fn analysisNodeInRanges(ranges: [AnalysisNodeRange], node: int) -> bool:
    low: int, mut = 0
    high: int, mut = sequenceCount(ranges) - 1
    while low <= high:
        middle := (low + high) / 2
        range := ranges[middle]
        if node < range.enter:
            high = middle - 1
        else if node >= range.exit:
            low = middle + 1
        else:
            return true
    return false

fn analysisFunctionStart(state: &CompilerState, functionIndex: int) -> int:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.hdfg.dataflowFunctionStarts):
        return -1
    return state.hdfg.dataflowFunctionStarts[functionIndex]

fn analysisFunctionCount(state: &CompilerState, functionIndex: int) -> int:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.hdfg.dataflowFunctionCounts):
        return 0
    return state.hdfg.dataflowFunctionCounts[functionIndex]

fn analysisNodeInSubgraph(state: &CompilerState, node: int, kind: SubgraphKind) -> bool:
    for subgraph in state.hdfg.subgraphs:
        if subgraph.kind != kind:
            next
        exit := match subgraph.exit:
            | none => sequenceCount(state.hdfg.nodes)
            | found => found
        if node >= subgraph.enter && node < exit:
            return true
    return false

fn analysisNodeInUnsafe(state: &CompilerState, node: int) -> bool:
    return analysisNodeInSubgraph(state, node, SubgraphKind::Unsafe)

// A loop header is the join point where a back edge re-enters the region. Path
// predicates are widened only there; acyclic branch nesting is not cut at an
// arbitrary length.
fn analysisLoopHeader(state: &CompilerState, node: int) -> bool:
    for subgraph in state.hdfg.subgraphs:
        if subgraph.kind != SubgraphKind::Loop && subgraph.kind != SubgraphKind::For:
            next
        if subgraph.enter == node:
            return true
    return false

fn analysisSuccessors(state: &CompilerState, functionIndex: int, nodeIndex: int) -> [AnalysisEdge]:
    start := analysisFunctionStart(state, functionIndex)
    count := analysisFunctionCount(state, functionIndex)
    if start < 0 || count <= 0 || nodeIndex < start || nodeIndex >= start + count:
        return []
    node := state.hdfg.nodes[nodeIndex]
    if node.operation == IROp::Jump:
        target := match node.operand1:
            | none => -1
            | found => found
        if target >= start && target < start + count:
            return [<target: target, condition: analysisPathEmpty()>]
        return []
    if node.operation == IROp::Match:
        edges: [AnalysisEdge], mut = []
        firstCase := match node.operand2:
            | none => -1
            | found => found
        rowCount := match node.operand3:
            | none => 0
            | found => found
        for row in 0..rowCount:
            if firstCase < 0 || firstCase + row >= sequenceCount(state.hdfg.cases):
                break
            target := state.hdfg.cases[firstCase + row].target
            if target >= start && target < start + count:
                atom: AnalysisPathAtom = <matchNode: nodeIndex, row: row, taken: true>
                condition: AnalysisPathPredicate = <atoms: [atom], unknown: false>
                edges = [...edges, <target: target, condition: condition>]
        next := nodeIndex + 1
        if next < start + count:
            edges = [...edges, <target: next, condition: analysisPathUnknown()>]
        return edges
    if node.operation == IROp::Return || node.operation == IROp::Unreachable:
        return []
    next := nodeIndex + 1
    if next < start + count:
        return [<target: next, condition: analysisPathEmpty()>]
    return []
