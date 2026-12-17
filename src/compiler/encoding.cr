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
    match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => producerKnown = false
        | producer =>
            if producer >= 0 && producer < sequenceCount(oldNodeTypes):
                producerKnown = true
                producerTerm = oldNodeTypes[producer]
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
        | IROp::Call | IROp::Spawn | IROp::MakeEnum | IROp::CallExtern | IROp::Concat =>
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

fn buildArgumentRemovals(semantic: &Hdfg, derived: &HdfgDerived, oldNodeCount: int) -> IntMap:
    removals: IntMap, mut = intMap()
    for nodeIndex in 0..oldNodeCount:
        for argument in semantic.nodeArguments[nodeIndex]:
            match intTableGet(&derived.varProducers, argument):
                | none => next
                | producer =>
                    key := producer * oldNodeCount + nodeIndex
                    previous: int, mut = 0
                    match intMapGet(&removals, key):
                        | none => next
                        | found => previous = found
                    removals = intMapPut(removals, key, previous + 1)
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
                | none => remaining = 0
                | found => remaining = found
            if remaining > 0:
                remainingMap = intMapPut(remainingMap, key, remaining - 1)
                skip = true
        if skip == false:
            target := encodedNodeTarget(edge.toNode, oldNodeCount, oldToNew)
            edges = [...edges, <toNode: target, kind: edge.kind>]
    return <edges: edges, removals: remainingMap>

fn encodeArgumentGraph(state: &mut CompilerState, postGraph: PostGraphTypeFacts) -> EncodedArgumentGraph:
    semantic := state.hdfg
    oldNodeCount := sequenceCount(semantic.nodes)
    counts := argumentCountsOf(semantic.nodeArguments)
    prefix := argumentPrefix(counts)
    totalArguments := prefix[oldNodeCount]
    newNodeCount := oldNodeCount + totalArguments

    oldToNew: [int], mut = []
    for index in 0..oldNodeCount:
        oldToNew = [...oldToNew, index + prefix[index] + counts[index]]

    newToOld: [int?], mut = []
    for index in 0..newNodeCount:
        newToOld = [...newToOld, none]
    for index in 0..oldNodeCount:
        newToOld[oldToNew[index]] = index

    moveVariableAtNode: [int?], mut = []
    for index in 0..newNodeCount:
        moveVariableAtNode = [...moveVariableAtNode, none]

    oldNodeTypes := postGraph.nodeTypes
    removals: IntMap, mut = buildArgumentRemovals(&semantic, &state.hdfgDerived, oldNodeCount)
    additions: [ArgumentEdgeAddition], mut = []
    oldVariableCount := semantic.variableCount
    newVariableCount := oldVariableCount + totalArguments
    variableTypes: [int?], mut = semantic.variableTypes
    variableMutable: [int], mut = semantic.variableMutable
    variableBindingCount: [int], mut = state.hdfgDerived.variableBindingCount
    while sequenceCount(variableTypes) < oldVariableCount:
        variableTypes = [...variableTypes, none]
    while sequenceCount(variableMutable) < oldVariableCount:
        variableMutable = [...variableMutable, 0]
    while sequenceCount(variableBindingCount) < newVariableCount:
        variableBindingCount = [...variableBindingCount, 0]

    varProducers: IntTable, mut = newIntTable()
    for index in 0..intTableCount(&state.hdfgDerived.varProducers):
        copyEncodedProducer(&state.hdfgDerived.varProducers, &mut varProducers, index, oldNodeCount, oldToNew)

    nodes: [DFNode], mut = []
    nodeRegions: [int?], mut = []
    nodeSources: [Span?], mut = []
    nodeArguments: [[int]], mut = []
    nextVariable := oldVariableCount
    for index in 0..oldNodeCount:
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
            nodeSources = [...nodeSources, state.hdfgDerived.nodeSources[index]]
            nodeArguments = [...nodeArguments, []]
            moveVariableAtNode[moveIndex] = nextVariable
            intTableSet(&mut varProducers, nextVariable, moveIndex)
            sourceRow: int? = match argumentVariable >= 0 && argumentVariable < sequenceCount(semantic.variableTypes):
                | true => semantic.variableTypes[argumentVariable]
                | false => none
            variableTypes = [...variableTypes, sourceRow]
            variableMutable = [...variableMutable, 0]
            match intTableGet(&state.hdfgDerived.varProducers, argumentVariable):
                | none => next
                | producer =>
                    if producer >= 0 && producer < oldNodeCount:
                        additions = [...additions, <fromOldNode: producer, toNewNode: moveIndex>]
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
        nodeSources = [...nodeSources, state.hdfgDerived.nodeSources[index]]
        nodeArguments = [...nodeArguments, arguments]

    for addition in additions:
        sourceNew := oldToNew[addition.fromOldNode]
        source := nodes[sourceNew]
        nodes[sourceNew] = source... { edges: [...source.edges, <toNode: addition.toNewNode, kind: DFEdgeKind::Data>] }

    starts: [int], mut = []
    functionCounts: [int], mut = []
    for functionIndex in 0..sequenceCount(semantic.dataflowFunctionStarts):
        oldStart := semantic.dataflowFunctionStarts[functionIndex]
        oldCount := match functionIndex < sequenceCount(semantic.dataflowFunctionCounts):
            | true => semantic.dataflowFunctionCounts[functionIndex]
            | false => 0
        newStart := encodedBoundary(oldStart, prefix, oldNodeCount)
        newEnd := encodedBoundary(oldStart + oldCount, prefix, oldNodeCount)
        starts = [...starts, newStart]
        functionCounts = [...functionCounts, newEnd - newStart]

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
        nodeArguments: nodeArguments
        subgraphs: subgraphs
        graphCallEdges: callEdges
        cases: cases
        variableCount: newVariableCount
        variableTypes: variableTypes
        variableMutable: variableMutable
        functionParameters: semantic.functionParameters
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
    for index in 0..oldCount:
        entryByOld = [...entryByOld, none]

    for entry in semantic.entries:
        match entry.definition:
            | none =>
                entries = [...entries, entry... {
                    liveStart: encodedBoundary(entry.liveStart, encoded.prefixArguments, oldCount)
                    liveEnd: encodedBoundary(entry.liveEnd, encoded.prefixArguments, oldCount)
                }]
            | found =>
                if found >= 0 && found < oldCount:
                    entryByOld[found] = entry

    for newIndex in 0..newCount:
        candidate: Entry?, mut = none
        match encoded.moveVariableAtNode[newIndex]:
            | none =>
                oldIndex := match encoded.newToOld[newIndex]:
                    | none => -1
                    | found => found
                if oldIndex >= 0:
                    match entryByOld[oldIndex]:
                        | none => candidate = none
                        | oldEntry => candidate = encodedOldEntry(newIndex, oldIndex, oldEntry, encoded.prefixArguments, oldCount)
            | variable => candidate = encodedMoveEntry(newIndex, newCount, variable)
        match candidate:
            | none => candidate = none
            | entry => entries = [...entries, entry]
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
    for index in 0..nodeCount:
        node := hdfg.nodes[index]
        jumpProblem := encodedJumpProblem(index, node, hdfg)
        if strlen(jumpProblem) > 0:
            problems = [...problems, jumpProblem]
        for edge in node.edges:
            edgeProblem := encodedEdgeTargetProblem(index, edge, nodeCount)
            if strlen(edgeProblem) > 0:
                problems = [...problems, edgeProblem]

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

    for functionIndex in 0..sequenceCount(hdfg.dataflowFunctionStarts):
        start := hdfg.dataflowFunctionStarts[functionIndex]
        count := match functionIndex < sequenceCount(hdfg.dataflowFunctionCounts):
            | true => hdfg.dataflowFunctionCounts[functionIndex]
            | false => 0
        if start < 0 || start > nodeCount || count < 0 || start + count > nodeCount:
            problems = [...problems, "encoded function range " + intStr(functionIndex) + " is out of range"]
    return problems

// ── Field word positions (encoding only) ──
// The semantic HDFG keeps field names. These helpers run on the encoding
// working copy and turn names into the word positions the backend consumes.

// Resolve a field name to the word position its owner stores it at. The
// encoding pass records a word position as -(position + 2); non-negative
// auxiliaries remain semantic field names or positional payload slots.
fn resolveFieldSlotForBackend(state: &CompilerState, variable: int, name: int) -> int?:
    if variable >= 0 && variable < state.hdfg.variableCount:
        match state.hdfg.variableTypes[variable]:
            | none => next
            | found =>
                resolved := relationRowOfTypeRow(state, found, 0)
                match resolved:
                    | none => next
                    | relationRow =>
                        position := relationFieldPosition(state, relationRow, name)
                        match position:
                            | none => next
                            | foundPosition => return -(foundPosition + 2)
    if name == state.sequenceDataName:
        return -2
    if name == state.sequenceLengthName:
        return -3
    return none

type FieldLayouts = <
    fields: [[int]]
    elements: [[int]]
>

fn relationFieldNamesOfRow(state: &CompilerState, relationRow: int) -> [int]:
    names: [int], mut = []
    if relationRow < 0 || relationRow >= sequenceCount(state.types.preGraph.typeRows):
        return names
    row := state.types.preGraph.typeRows[relationRow]
    for index in 0..row.data:
        nameAt := row.extra + index * 2
        if nameAt >= 0 && nameAt < sequenceCount(state.types.preGraph.typeItems):
            names = [...names, state.types.preGraph.typeItems[nameAt]]
    return names

fn variableRecordFieldNames(state: &CompilerState, variable: int) -> [int]:
    return match variableTypeRowOf(state, variable):
        | none => []
        | found =>
            match relationRowOfTypeRow(state, found, 0):
                | none => []
                | relationRow => relationFieldNamesOfRow(state, relationRow)

fn variableElementFieldNames(state: &CompilerState, variable: int) -> [int]:
    match variableTypeRowOf(state, variable):
        | none => return []
        | found =>
            if found < 0 || found >= sequenceCount(state.types.preGraph.typeRows):
                return []
            row := state.types.preGraph.typeRows[found]
            if row.kind == TYPE_ROW_ARRAY || row.kind == TYPE_ROW_SLICE:
                match relationRowOfTypeRow(state, row.data, 0):
                    | none => return []
                    | relationRow => return relationFieldNamesOfRow(state, relationRow)
    return []

// A value's record layout is known from its declared relation row, from its
// record-literal stores, or from the value it was loaded from. Propagate the
// last case through field and index loads so nested access resolves its field
// slots the same way as the first level.
fn collectFieldLayouts(state: &CompilerState) -> FieldLayouts:
    fields: [[int]], mut = []
    elements: [[int]], mut = []
    for variable in 0..state.hdfg.variableCount:
        fields = [...fields, variableRecordFieldNames(state, variable)]
        elements = [...elements, variableElementFieldNames(state, variable)]
    for node in state.hdfg.nodes:
        if node.operation == IROp::StoreField:
            subject := match node.operand1:
                | none => -1
                | found => found
            name := match node.auxiliary:
                | none => -1
                | found => found
            if subject >= 0 && subject < sequenceCount(fields) && name >= 0:
                existing := fields[subject]
                if containsName(existing, name) == false:
                    fields[subject] = [...existing, name]
    // Index store-field values by (object, field) so propagation stays linear.
    fieldLists: [[int]], mut = []
    fieldIndex: MutableIntMap, mut = mutableIntMap()
    for node in state.hdfg.nodes:
        if node.operation == IROp::StoreField:
            subject := match node.operand1:
                | none => -1
                | found => found
            name := match node.auxiliary:
                | none => -1
                | found => found
            value := match node.operand2:
                | none => -1
                | found => found
            if subject >= 0 && name >= 0 && value >= 0:
                key := subject * 1000003 + name
                listIndex := match mutableIntMapGet(&fieldIndex, key):
                    | none => -1
                    | found => found
                if listIndex < 0:
                    listIndex = sequenceCount(fieldLists)
                    fieldLists = [...fieldLists, [value]]
                    mutableIntMapPut(&mut fieldIndex, key, listIndex)
                else:
                    fieldLists[listIndex] = [...fieldLists[listIndex], value]
    for round in 0..8:
        changed: bool, mut = false
        for node in state.hdfg.nodes:
            if node.operation == IROp::StoreIndex || node.operation == IROp::StoreIndexVar:
                subject := match node.operand1:
                    | none => -1
                    | found => found
                value := match node.operand3:
                    | none => -1
                    | found => found
                if subject >= 0 && subject < sequenceCount(elements) && value >= 0 && value < sequenceCount(fields):
                    if sequenceCount(elements[subject]) == 0 && sequenceCount(fields[value]) > 0:
                        elements[subject] = fields[value]
                        changed = true
                next
            if node.operation == IROp::StoreField:
                subject := match node.operand1:
                    | none => -1
                    | found => found
                name := match node.auxiliary:
                    | none => -1
                    | found => found
                value := match node.operand2:
                    | none => -1
                    | found => found
                if subject >= 0 && subject < sequenceCount(elements) && value >= 0 && value < sequenceCount(elements):
                    if name == state.sequenceDataName:
                        if sequenceCount(elements[subject]) == 0 && sequenceCount(elements[value]) > 0:
                            elements[subject] = elements[value]
                            changed = true
                next
            if node.operation == IROp::LoadField:
                subject := match node.operand1:
                    | none => -1
                    | found => found
                name := match node.auxiliary:
                    | none => -1
                    | found => found
                destination := match node.destinationVariable:
                    | none => -1
                    | found => found
                if subject >= 0 && subject < sequenceCount(fields) && name >= 0 && destination >= 0 && destination < sequenceCount(fields):
                    if name == state.sequenceDataName:
                        if sequenceCount(elements[destination]) == 0 && sequenceCount(elements[subject]) > 0:
                            elements[destination] = elements[subject]
                            changed = true
                    listIndex := match mutableIntMapGet(&fieldIndex, subject * 1000003 + name):
                        | none => -1
                        | found => found
                    if listIndex >= 0:
                        for value in fieldLists[listIndex]:
                            if sequenceCount(fields[destination]) == 0 && sequenceCount(fields[value]) > 0:
                                fields[destination] = fields[value]
                                changed = true
                            if sequenceCount(elements[destination]) == 0 && sequenceCount(elements[value]) > 0:
                                elements[destination] = elements[value]
                                changed = true
                next
            if node.operation == IROp::LoadIndex || node.operation == IROp::LoadIndexVar:
                subject := match node.operand1:
                    | none => -1
                    | found => found
                destination := match node.destinationVariable:
                    | none => -1
                    | found => found
                if subject >= 0 && subject < sequenceCount(elements) && destination >= 0 && destination < sequenceCount(fields):
                    if sequenceCount(fields[destination]) == 0 && sequenceCount(elements[subject]) > 0:
                        fields[destination] = elements[subject]
                        changed = true
        if changed == false:
            break
    return <fields: fields, elements: elements>

// Rewrite field node auxiliaries from semantic names to word positions on the
// encoding working copy, once the type space and record-literal store orders are
// available.
fn resolveFieldSlotsForBackend(state: &mut CompilerState):
    layouts := collectFieldLayouts(state)
    orders := layouts.fields
    nodes: [DFNode], mut = []
    for node in state.hdfg.nodes:
        replacement := node
        if node.operation == IROp::LoadField || node.operation == IROp::StoreField:
            name := match node.auxiliary:
                | none => -1
                | found => found
            if name >= 0:
                subject := match node.operand1:
                    | none => -1
                    | found => found
                foundSlot: int?, mut = resolveFieldSlotForBackend(state, subject, name)
                if foundSlot == none && subject >= 0 && subject < sequenceCount(orders):
                    position := fieldPositionInList(orders[subject], name)
                    foundSlot = match position:
                        | none => none
                        | found => -(found + 2)
                replacement = match foundSlot:
                    | none => node
                    | found => node... { auxiliary: found }
        nodes = [...nodes, replacement]
    state.hdfg.nodes = nodes

fn fieldPositionInList(names: [int], name: int) -> int?:
    for index in 0..sequenceCount(names):
        if names[index] == name:
            return index
    return none

// Semantic payload extracts are positional projections of tagged aggregates.
// Encoding turns their semantic position into the target's field word offset.
fn resolvePayloadAccessesForBackend(state: &mut CompilerState):
    nodes: [DFNode], mut = []
    for node in state.hdfg.nodes:
        replacement := node
        if nodeIsPayloadAccess(node):
            position := match node.auxiliary:
                | none => -1
                | found => found
            if position >= 0:
                replacement = node... { operation: IROp::LoadField, operand2: none, auxiliary: -(position + 3) }
        nodes = [...nodes, replacement]
    state.hdfg.nodes = nodes
