// === encoding.cr ===
// The encoding axis.
//
// The semantic HDFG records argument order on the consuming node and keeps
// argument values as ordinary data dependencies. It does not allocate
// contiguous argument slots and does not create argument Move nodes. This
// pass materializes the wire/backend convention: one contiguous variable run
// per argument list, one Move copy per argument, and encoded existence entries
// for the new variables. The semantic graph is never rewritten.

import @std hashmap

type EncodedArgumentGraph = <
    graph: Hdfg
    oldToNew: [int]
    newToOld: [int?]
    prefixArguments: [int]
    moveVariableAtNode: [int?]
    oldNodeCount: int
>

type ArgumentEdgeAddition = <
    fromOldNode: int
    toNewNode: int
>

fn encodedBoundary(oldBoundary: int, prefixArguments: [int], oldNodeCount: int) -> int:
    if oldBoundary <= 0:
        return 0
    if oldBoundary >= oldNodeCount:
        return oldNodeCount + prefixArguments[oldNodeCount]
    return oldBoundary + prefixArguments[oldBoundary]

fn encodedNodeTarget(oldIndex: int, oldNodeCount: int, oldToNew: [int]) -> int:
    if oldIndex >= 0 && oldIndex < oldNodeCount:
        return oldToNew[oldIndex]
    return oldIndex

fn encodedMappedOptional(position: int?, oldNodeCount: int, oldToNew: [int]) -> int?:
    return match position:
        | none => none
        | found =>
            if found >= 0 && found < oldNodeCount:
                oldToNew[found]
            else:
                found

fn encodedOldNodeTypeTerm(oldNodeTypes: [int?], index: int, fallback: int?) -> int?:
    return match index < sequenceCount(oldNodeTypes):
        | true => oldNodeTypes[index]
        | false => fallback

fn argumentCountsOf(nodeArguments: [[int]]) -> [int]:
    counts: [int], mut = []
    for arguments in nodeArguments:
        counts = [...counts, sequenceCount(arguments)]
    return counts

fn argumentPrefix(counts: [int]) -> [int]:
    prefix: [int], mut = [0]
    for count in counts:
        previous := prefix[sequenceCount(prefix) - 1]
        prefix = [...prefix, previous + count]
    return prefix

fn copyEncodedProducer(source: &IntTable, target: &mut IntTable, index: int, oldNodeCount: int, oldToNew: [int]):
    match intTableGet(source, index):
        | none => return
        | found =>
            mapped := found
            if found >= 0 && found < oldNodeCount:
                mapped = oldToNew[found]
            intTableSet(target, index, mapped)

fn encodedValueTypeTerm(state: &mut CompilerState, semantic: &Hdfg, oldNodeTypes: [int?], variable: int) -> int?:
    producerKnown: bool, mut = false
    producerTerm: int?, mut = none
    match intTableGet(&semantic.varProducers, variable):
        | producer =>
            if producer >= 0 && producer < sequenceCount(oldNodeTypes):
                producerKnown = true
                producerTerm = oldNodeTypes[producer]
        | none => producerKnown = false
    if producerKnown:
        return producerTerm
    return match variable >= 0 && variable < sequenceCount(semantic.variableTypes):
        | true =>
            match semantic.variableTypes[variable]:
                | none => none
                | row =>
                    match row >= 0:
                        | true => typeTermOfRow(state, row)
                        | false => none
        | false => none

fn applyEncodedArgumentOperands(operation: IROp, firstVariable: int, argumentCount: int, operand2: int?, operand3: int?, auxiliary: int?) -> <operand2: int?, operand3: int?, auxiliary: int?>:
    return match operation:
        | IROp::Call | IROp::Spawn | IROp::MakeEnum | IROp::CallExtern =>
            <operand2: firstVariable, operand3: argumentCount, auxiliary: auxiliary>
        | IROp::DynDispatch =>
            <operand2: operand2, operand3: firstVariable, auxiliary: argumentCount>
        | _ => <operand2: operand2, operand3: operand3, auxiliary: auxiliary>

fn encodedOperand1(node: DFNode, oldNodeCount: int, oldToNew: [int]) -> int?:
    return match node.operand1:
        | none => none
        | found =>
            if node.operation == IROp::Jump && found >= 0 && found < oldNodeCount:
                oldToNew[found]
            else:
                found

fn buildArgumentRemovals(semantic: &Hdfg, oldNodeCount: int) -> IntMap:
    removals: IntMap, mut = intMap()
    nodeIndex: int, mut = 0
    while nodeIndex < oldNodeCount:
        for argument in semantic.nodeArguments[nodeIndex]:
            match intTableGet(&semantic.varProducers, argument):
                | producer =>
                    key := producer * oldNodeCount + nodeIndex
                    previous: int, mut = 0
                    match intMapGet(&removals, key):
                        | found => previous = found
                        | none => next
                    removals = intMapPut(removals, key, previous + 1)
                | none => next
        nodeIndex += 1
    return removals

fn encodedNodeEdges(nodeIndex: int, sourceNode: DFNode, oldNodeCount: int, oldToNew: [int], removals: IntMap) -> <edges: [DFEdge], removals: IntMap>:
    edges: [DFEdge], mut = []
    remainingMap: IntMap, mut = removals
    for edge in sourceNode.edges:
        skip: bool, mut = false
        if edge.kind == DFEdgeKind::Data:
            key := nodeIndex * oldNodeCount + edge.toNode
            remaining: int, mut = 0
            match intMapGet(&remainingMap, key):
                | found => remaining = found
                | none => remaining = 0
            if remaining > 0:
                remainingMap = intMapPut(remainingMap, key, remaining - 1)
                skip = true
        if skip == false:
            target := encodedNodeTarget(edge.toNode, oldNodeCount, oldToNew)
            edges = [...edges, <toNode: target, kind: edge.kind>]
    return <edges: edges, removals: remainingMap>

fn encodeArgumentGraph(state: &mut CompilerState) -> EncodedArgumentGraph:
    semantic := state.hdfg
    oldNodeCount := sequenceCount(semantic.nodes)
    counts := argumentCountsOf(semantic.nodeArguments)
    prefix := argumentPrefix(counts)
    totalArguments := prefix[oldNodeCount]
    newNodeCount := oldNodeCount + totalArguments

    oldToNew: [int], mut = []
    index: int, mut = 0
    while index < oldNodeCount:
        oldToNew = [...oldToNew, index + prefix[index] + counts[index]]
        index += 1

    newToOld: [int?], mut = []
    index = 0
    while index < newNodeCount:
        newToOld = [...newToOld, none]
        index += 1
    index = 0
    while index < oldNodeCount:
        newToOld = replaceItem(newToOld, oldToNew[index], index)
        index += 1

    moveVariableAtNode: [int?], mut = []
    index = 0
    while index < newNodeCount:
        moveVariableAtNode = [...moveVariableAtNode, none]
        index += 1

    oldNodeTypes := state.types.postGraph.nodeTypes
    removals: IntMap, mut = buildArgumentRemovals(&semantic, oldNodeCount)
    additions: [ArgumentEdgeAddition], mut = []
    oldVariableCount := semantic.variableCount
    newVariableCount := oldVariableCount + totalArguments
    variableTypes: [int?], mut = semantic.variableTypes
    variableMutable: [int], mut = semantic.variableMutable
    variableBindingCount: [int], mut = semantic.variableBindingCount
    while sequenceCount(variableTypes) < oldVariableCount:
        variableTypes = [...variableTypes, none]
    while sequenceCount(variableMutable) < oldVariableCount:
        variableMutable = [...variableMutable, 0]
    while sequenceCount(variableBindingCount) < newVariableCount:
        variableBindingCount = [...variableBindingCount, 0]

    varProducers: IntTable, mut = newIntTable()
    index = 0
    while index < intTableCount(&semantic.varProducers):
        copyEncodedProducer(&semantic.varProducers, &mut varProducers, index, oldNodeCount, oldToNew)
        index += 1

    nodes: [DFNode], mut = []
    nodeRegions: [int?], mut = []
    nodeSources: [Span?], mut = []
    nodeArguments: [[int]], mut = []
    nextVariable := oldVariableCount
    index = 0
    while index < oldNodeCount:
        arguments := semantic.nodeArguments[index]
        argumentCount := sequenceCount(arguments)
        firstArgumentVariable := nextVariable
        consumerNewIndex := oldToNew[index]

        for argumentVariable in arguments:
            moveIndex := sequenceCount(nodes)
            term := encodedValueTypeTerm(state, &semantic, oldNodeTypes, argumentVariable)
            moveNode: DFNode = <
                operation: IROp::Move
                destinationVariable: nextVariable
                operand1: argumentVariable
                operand2: none
                operand3: none
                semanticOperator: none
                format: none
                typeTerm: term
                auxiliary: none
                edges: [<toNode: consumerNewIndex, kind: DFEdgeKind::Data>]
            >
            nodes = [...nodes, moveNode]
            nodeRegions = [...nodeRegions, semantic.nodeRegions[index]]
            nodeSources = [...nodeSources, semantic.nodeSources[index]]
            nodeArguments = [...nodeArguments, []]
            moveVariableAtNode = replaceItem(moveVariableAtNode, moveIndex, nextVariable)
            intTableSet(&mut varProducers, nextVariable, moveIndex)
            sourceRow: int? = match argumentVariable >= 0 && argumentVariable < sequenceCount(semantic.variableTypes):
                | true => semantic.variableTypes[argumentVariable]
                | false => none
            variableTypes = [...variableTypes, sourceRow]
            variableMutable = [...variableMutable, 0]
            match intTableGet(&semantic.varProducers, argumentVariable):
                | producer =>
                    if producer >= 0 && producer < oldNodeCount:
                        additions = [...additions, <fromOldNode: producer, toNewNode: moveIndex>]
                | none => next
            nextVariable += 1

        sourceNode := semantic.nodes[index]
        edgeResult := encodedNodeEdges(index, sourceNode, oldNodeCount, oldToNew, removals)
        removals = edgeResult.removals
        operand2 := sourceNode.operand2
        operand3 := sourceNode.operand3
        auxiliary := sourceNode.auxiliary
        if argumentCount > 0:
            adjusted := applyEncodedArgumentOperands(sourceNode.operation, firstArgumentVariable, argumentCount, operand2, operand3, auxiliary)
            operand2 = adjusted.operand2
            operand3 = adjusted.operand3
            auxiliary = adjusted.auxiliary
        copiedNode: DFNode = <
            operation: sourceNode.operation
            destinationVariable: sourceNode.destinationVariable
            operand1: encodedOperand1(sourceNode, oldNodeCount, oldToNew)
            operand2: operand2
            operand3: operand3
            semanticOperator: sourceNode.semanticOperator
            format: sourceNode.format
            typeTerm: encodedOldNodeTypeTerm(oldNodeTypes, index, sourceNode.typeTerm)
            auxiliary: auxiliary
            edges: edgeResult.edges
        >
        nodes = [...nodes, copiedNode]
        nodeRegions = [...nodeRegions, semantic.nodeRegions[index]]
        nodeSources = [...nodeSources, semantic.nodeSources[index]]
        nodeArguments = [...nodeArguments, arguments]
        index += 1

    for addition in additions:
        sourceNew := oldToNew[addition.fromOldNode]
        source := nodes[sourceNew]
        nodes = replaceItem(nodes, sourceNew, source... { edges: [...source.edges, <toNode: addition.toNewNode, kind: DFEdgeKind::Data>] })

    starts: [int], mut = []
    functionCounts: [int], mut = []
    functionIndex: int, mut = 0
    while functionIndex < sequenceCount(semantic.dataflowFunctionStarts):
        oldStart := semantic.dataflowFunctionStarts[functionIndex]
        oldCount := match functionIndex < sequenceCount(semantic.dataflowFunctionCounts):
            | true => semantic.dataflowFunctionCounts[functionIndex]
            | false => 0
        newStart := encodedBoundary(oldStart, prefix, oldNodeCount)
        newEnd := encodedBoundary(oldStart + oldCount, prefix, oldNodeCount)
        starts = [...starts, newStart]
        functionCounts = [...functionCounts, newEnd - newStart]
        functionIndex += 1

    subgraphs: [Subgraph], mut = []
    for subgraph in semantic.subgraphs:
        newExit := match subgraph.exit:
            | none => none
            | found => encodedBoundary(found, prefix, oldNodeCount)
        subgraphs = [...subgraphs, <
            kind: subgraph.kind
            enter: encodedBoundary(subgraph.enter, prefix, oldNodeCount)
            exit: newExit
            parent: subgraph.parent
        >]

    cases: [DFMatchCase], mut = []
    for caseRow in semantic.cases:
        cases = [...cases, caseRow... { target: encodedNodeTarget(caseRow.target, oldNodeCount, oldToNew) }]

    callEdges: [GraphCallEdge], mut = []
    for edge in semantic.graphCallEdges:
        callEdges = [...callEdges, edge... { node: encodedMappedOptional(edge.node, oldNodeCount, oldToNew) }]

    graph: Hdfg = <
        nodes: nodes
        nodeRegions: nodeRegions
        nodeSources: nodeSources
        nodeArguments: nodeArguments
        subgraphs: subgraphs
        graphCallEdges: callEdges
        cases: cases
        varProducers: varProducers
        variableCount: newVariableCount
        variableTypes: variableTypes
        variableMutable: variableMutable
        variableBindingCount: variableBindingCount
        globalVariables: semantic.globalVariables
        dataflowFunctionStarts: starts
        dataflowFunctionCounts: functionCounts
    >
    return <
        graph: graph
        oldToNew: oldToNew
        newToOld: newToOld
        prefixArguments: prefix
        moveVariableAtNode: moveVariableAtNode
        oldNodeCount: oldNodeCount
    >

fn encodedMoveEntry(newIndex: int, newCount: int, variable: int) -> Entry:
    return <
        variable: variable
        version: 0
        definition: newIndex
        liveStart: newIndex
        liveEnd: newCount
        flags: 0
        identity: ExistenceIdentity::Variable(<variable: variable>)
        recipe: ExistenceRecipe::Unrecomputable
        authority: ExistenceAuthority::Single
        location: ExistenceLocation::Unassigned
        locationRef: none
        persistence: ExistencePersistence::Free
        replicability: ExistenceReplicability::Free
    >

fn encodedOldEntry(newIndex: int, oldIndex: int, entry: Entry, prefixArguments: [int], oldNodeCount: int) -> Entry:
    liveStart := match entry.liveStart == oldIndex:
        | true => newIndex
        | false => encodedBoundary(entry.liveStart, prefixArguments, oldNodeCount)
    return entry... {
        definition: newIndex
        liveStart: liveStart
        liveEnd: encodedBoundary(entry.liveEnd, prefixArguments, oldNodeCount)
    }

fn encodedExistenceOf(semantic: ExistenceLattice, encoded: EncodedArgumentGraph) -> ExistenceLattice:
    oldCount := encoded.oldNodeCount
    newCount := sequenceCount(encoded.graph.nodes)
    entries: [Entry], mut = []
    entryByOld: [Entry?], mut = []
    index: int, mut = 0
    while index < oldCount:
        entryByOld = [...entryByOld, none]
        index += 1

    for entry in semantic.entries:
        match entry.definition:
            | none =>
                entries = [...entries, entry... {
                    liveStart: encodedBoundary(entry.liveStart, encoded.prefixArguments, oldCount)
                    liveEnd: encodedBoundary(entry.liveEnd, encoded.prefixArguments, oldCount)
                }]
            | found =>
                if found >= 0 && found < oldCount:
                    entryByOld = replaceItem(entryByOld, found, entry)

    newIndex: int, mut = 0
    while newIndex < newCount:
        candidate: Entry?, mut = none
        match encoded.moveVariableAtNode[newIndex]:
            | variable => candidate = encodedMoveEntry(newIndex, newCount, variable)
            | none =>
                oldIndex := match encoded.newToOld[newIndex]:
                    | found => found
                    | none => -1
                if oldIndex >= 0:
                    match entryByOld[oldIndex]:
                        | oldEntry => candidate = encodedOldEntry(newIndex, oldIndex, oldEntry, encoded.prefixArguments, oldCount)
                        | none => candidate = none
        match candidate:
            | entry => entries = [...entries, entry]
            | none => candidate = none
        newIndex += 1
    return <entries: entries>

// Structural checks for an encoded graph. The encoding pass changes node and
// edge indices, so this verifies the invariants a backend consumes before the
// selftest accepts the result.
fn encodedJumpProblem(index: int, node: DFNode, hdfg: &Hdfg) -> string:
    if node.operation != IROp::Jump:
        return ""
    return match node.operand1:
        | none => "encoded jump at node " + intStr(index) + " has no target"
        | target =>
            if target < 0 || target >= sequenceCount(hdfg.nodes):
                "encoded jump at node " + intStr(index) + " is out of range"
            else if hdfg.nodes[target].operation != IROp::Label:
                "encoded jump at node " + intStr(index) + " does not target a label"
            else:
                ""

fn encodedEdgeTargetProblem(index: int, edge: DFEdge, nodeCount: int) -> string:
    if edge.toNode < 0 || edge.toNode >= nodeCount:
        return "encoded edge from node " + intStr(index) + " has an out-of-range target"
    return ""

fn encodedCaseTargetProblem(index: int, caseRow: DFMatchCase, nodeCount: int) -> string:
    if caseRow.target < 0 || caseRow.target >= nodeCount:
        return "encoded case " + intStr(index) + " has an out-of-range target"
    return ""

fn encodedSubgraphProblem(index: int, subgraph: Subgraph, nodeCount: int) -> string:
    if subgraph.enter < 0 || subgraph.enter > nodeCount:
        return "encoded subgraph " + intStr(index) + " has an out-of-range enter"
    return match subgraph.exit:
        | none => ""
        | exit =>
            if exit < subgraph.enter || exit > nodeCount:
                "encoded subgraph " + intStr(index) + " has an out-of-range exit"
            else:
                ""

fn verifyEncodedGraphShape(hdfg: &Hdfg) -> [string]:
    problems: [string], mut = []
    nodeCount := sequenceCount(hdfg.nodes)
    index: int, mut = 0
    while index < nodeCount:
        node := hdfg.nodes[index]
        jumpProblem := encodedJumpProblem(index, node, hdfg)
        if strlen(jumpProblem) > 0:
            problems = [...problems, jumpProblem]
        for edge in node.edges:
            edgeProblem := encodedEdgeTargetProblem(index, edge, nodeCount)
            if strlen(edgeProblem) > 0:
                problems = [...problems, edgeProblem]
        index += 1

    caseIndex: int, mut = 0
    for caseRow in hdfg.cases:
        caseProblem := encodedCaseTargetProblem(caseIndex, caseRow, nodeCount)
        if strlen(caseProblem) > 0:
            problems = [...problems, caseProblem]
        caseIndex += 1

    subgraphIndex: int, mut = 0
    for subgraph in hdfg.subgraphs:
        subgraphProblem := encodedSubgraphProblem(subgraphIndex, subgraph, nodeCount)
        if strlen(subgraphProblem) > 0:
            problems = [...problems, subgraphProblem]
        subgraphIndex += 1

    functionIndex: int, mut = 0
    while functionIndex < sequenceCount(hdfg.dataflowFunctionStarts):
        start := hdfg.dataflowFunctionStarts[functionIndex]
        count := match functionIndex < sequenceCount(hdfg.dataflowFunctionCounts):
            | true => hdfg.dataflowFunctionCounts[functionIndex]
            | false => 0
        if start < 0 || start > nodeCount || count < 0 || start + count > nodeCount:
            problems = [...problems, "encoded function range " + intStr(functionIndex) + " is out of range"]
        functionIndex += 1
    return problems
