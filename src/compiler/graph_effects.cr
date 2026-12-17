// === graph_effects.cr ===
// Error sets derived from the graph, not from the syntax tree.
//
// The lowering already records what carries an error: a call to a function that can fail produces an `Outcome`, a failing call's Err
// payload jumps to the current error sink, and every escape reaches a `Return` whose auxiliary slot says "error completion". So the
// graph itself contains the error flow: propagation is materialised as data and control edges. This pass reads that flow back and
// answers, per function record, which error values can escape it.
//
// The analysis is a finite-domain worklist over the call graph: every function starts at the empty row, and a fact only ever grows.
// A recursive function whose component has no reachable error source therefore converges to the empty row; an unresolved target
// (a dynamic call, an `await` whose task cannot be traced, an import without a contract) contributes `Top`, which is the honest
// "unknown", never `All`.

import effects

// One function's error row. `Top` means "something in this function may raise an error this analysis cannot name".
// Compute the graph's own error rows for every function record. This is a pure
// read of the graph and the pre-graph type facts; the caller installs the result.
@[!pub]
fn graphEffectRowsOf(state: &CompilerState, graph: &GraphFacts) -> [EffectRow]:
    functionCount := sequenceCount(state.types.preGraph.functions)
    rows: [EffectRow], mut = []
    for index in 0..functionCount:
        rows = [...rows, emptyEffect()]
    changed: int, mut = 1
    round: int, mut = 0
    while changed == 1 && round < 64:
        changed = 0
        for functionIndex in 0..functionCount:
            row := graphFunctionErrorRow(state, graph, rows, functionIndex)
            previous := rows[functionIndex]
            combined := unionEffects(previous, row).row
            if effectRowsEqual(previous, combined) == false:
                rows[functionIndex] = combined
                changed = 1
        round += 1
    return rows

// The error row a function's own escape sites name. Calls are not added here: a callee's errors reach this function through the
// error-flow edges the lowering emitted, so scanning the function's Returns already includes them.
fn graphFunctionErrorRow(state: &CompilerState, graph: &GraphFacts, rows: [EffectRow], functionIndex: int) -> EffectRow:
    start := graphFunctionStart(state, functionIndex)
    count := graphFunctionCount(state, functionIndex)
    combined: EffectRow, mut = emptyEffect()
    for position in start..start + count:
        if position < sequenceCount(state.hdfg.nodes):
            node := state.hdfg.nodes[position]
            if node.operation == IROp::Return:
                errored := match node.auxiliary:
                    | none => false
                    | found => found != 0
                if errored:
                    combined = unionEffects(combined, graphValueErrorRow(state, graph, rows, node.operand1, 0)).row
    return combined

// The error row a value may carry. Constructor identity and payload domains survive through `MakeOutcome`, `MakeEnum`, `Phi` and the
// payload projection that unwraps an Outcome; anything else is `Top`.
fn graphValueErrorRow(state: &CompilerState, graph: &GraphFacts, rows: [EffectRow], variable: int?, depth: int) -> EffectRow:
    match variable:
        | none => return emptyEffect()
        | found =>
            if depth > 32:
                return topEffect()
            producer := match intTableGet(&state.hdfgDerived.varProducers, found):
                | none => return topEffect()
                | node => node
            node := state.hdfg.nodes[producer]
            if nodeIsPayloadAccess(node):
                return graphOutcomePayloadErrorRow(state, graph, rows, node.operand1, depth + 1)
            return match node.operation:
                | IROp::MakeOutcome =>
                    tag := match node.operand1:
                        | none => 0
                        | found => found
                    match tag:
                        | 0 => emptyEffect()
                        | _ => graphValueErrorRow(state, graph, rows, node.operand2, depth + 1)
                | IROp::MakeEnum =>
                    declaration := match node.auxiliary:
                        | none => return topEffect()
                        | found => found
                    ordinal := match node.operand1:
                        | none => 0
                        | found => found
                    constructor: ConstructorRef = <declaration: declaration, variant: ordinal>
                    return <members: [effectMember(constructor, ValueDomain::Top)], tail: RowTail::Closed>
                | IROp::ConstString =>
                    text := match node.operand1:
                        | none => 0
                        | found => found
                    return <members: [effectValue(ValueDomain::Base(<typeName: text>))], tail: RowTail::Closed>
                | IROp::Const =>
                    value := match node.operand1:
                        | none => 0
                        | found => found
                    return <members: [effectValue(ValueDomain::Finite(<values: [value]>))], tail: RowTail::Closed>
                | IROp::Move =>
                    graphValueErrorRow(state, graph, rows, node.operand1, depth + 1)
                | IROp::Phi =>
                    graphPhiErrorRow(state, graph, rows, producer, depth + 1)
                | IROp::LoadField =>
                    // The payload projection of an Outcome: unwrapping the call's error value is the callee's error set.
                    graphOutcomePayloadErrorRow(state, graph, rows, node.operand1, depth + 1)
                | IROp::Call =>
                    graphCallErrorRow(state, graph, rows, node.operand1, depth + 1)
                | IROp::Await =>
                    graphAwaitErrorRow(state, graph, rows, node.operand1, depth + 1)
                | _ => topEffect()

fn graphPhiErrorRow(state: &CompilerState, graph: &GraphFacts, rows: [EffectRow], phiNode: int, depth: int) -> EffectRow:
    combined: EffectRow, mut = emptyEffect()
    if state.typedGraphIndexesReady:
        head := match mutableIntMapGet(&state.phiInputHeadByPhi, phiNode):
            | none => -1
            | found => found
        entry: int, mut = head
        while entry >= 0:
            combined = unionEffects(combined, graphValueErrorRow(state, graph, rows, state.phiInputVariables[entry], depth + 1)).row
            entry = state.phiInputNext[entry]
        return combined
    for nodeIndex in 0..sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        for edge in node.edges:
            if edge.toNode != phiNode:
                next
            if edge.kind != DFEdgeKind::Data:
                next
            combined = unionEffects(combined, graphValueErrorRow(state, graph, rows, node.destinationVariable, depth + 1)).row
    return combined

fn graphOutcomePayloadErrorRow(state: &CompilerState, graph: &GraphFacts, rows: [EffectRow], outcomeVariable: int?, depth: int) -> EffectRow:
    match outcomeVariable:
        | none => return topEffect()
        | found =>
            producer := match intTableGet(&state.hdfgDerived.varProducers, found):
                | none => return topEffect()
                | node => node
            outcomeNode := state.hdfg.nodes[producer]
            return match outcomeNode.operation:
                | IROp::Call => graphCallErrorRow(state, graph, rows, outcomeNode.operand1, depth + 1)
                | IROp::Await => graphAwaitErrorRow(state, graph, rows, outcomeNode.operand1, depth + 1)
                | _ => topEffect()

// A call's error set. When the callee value names a finite set of function records — a `Fnaddr`, a Phi of function values, a Move —
// the row is the union over those candidates. Only a value with no finite candidate set contributes `Top`.
fn graphCallErrorRow(state: &CompilerState, graph: &GraphFacts, rows: [EffectRow], calleeVariable: int?, depth: int) -> EffectRow:
    candidates := graphCalleeCandidates(state, calleeVariable, depth + 1)
    return match candidates:
        | none => topEffect()
        | found =>
            combined: EffectRow, mut = emptyEffect()
            for candidate in found:
                if candidate < 0 || candidate >= sequenceCount(rows):
                    combined = unionEffects(combined, topEffect()).row
                else if functionHasNoBody(state, candidate):
                    // An extern target is outside the completion convention: whether it raises is not on this graph.
                    combined = unionEffects(combined, topEffect()).row
                else:
                    combined = unionEffects(combined, rows[candidate]).row
            combined

// The finite set of function records a callee value may name, or `none` when the graph does not bound it. A Phi merges the candidate
// sets of its producers; one unknown producer makes the whole set unknown.
fn graphCalleeCandidates(state: &CompilerState, calleeVariable: int?, depth: int) -> [int]?:
    match calleeVariable:
        | none => return none
        | found =>
            if depth > 32:
                return none
            producer := match intTableGet(&state.hdfgDerived.varProducers, found):
                | none => return none
                | node => node
            node := state.hdfg.nodes[producer]
            return match node.operation:
                | IROp::Fnaddr => match node.operand1 :
                    | none => none
                    | direct => [direct]
                | IROp::Move => graphCalleeCandidates(state, node.operand1, depth + 1)
                | IROp::Phi =>
                    collected: [int], mut = []
                    for source in graphPhiInputVariables(state, producer):
                        match graphCalleeCandidates(state, source, depth + 1):
                            | none => return none
                            | found => collected = [...collected, ...found]
                    collected
                | _ => none

// The variables feeding a Phi, one entry per data edge. A data edge whose source has no variable makes the result unknown (`none`).
fn graphPhiInputVariables(state: &CompilerState, phiNode: int) -> [int?]:
    inputs: [int?], mut = []
    for nodeIndex in 0..sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        for edge in node.edges:
            if edge.toNode != phiNode:
                next
            if edge.kind != DFEdgeKind::Data:
                next
            inputs = [...inputs, node.destinationVariable]
    if sequenceCount(inputs) == 0:
        return [none]
    return inputs

// `await task`: the task value names its spawn, and the spawn names the call whose completion the task observes. A task that went
// through a Phi or a Move is followed to its candidates.
fn graphAwaitErrorRow(state: &CompilerState, graph: &GraphFacts, rows: [EffectRow], taskVariable: int?, depth: int) -> EffectRow:
    match taskVariable:
        | none => return topEffect()
        | found =>
            if depth > 32:
                return topEffect()
            for origin in graph.taskValues:
                if origin.taskVariable == found:
                    spawn := state.hdfg.nodes[origin.spawnNode]
                    return graphCallErrorRow(state, graph, rows, spawn.operand1, depth + 1)
            producer := match intTableGet(&state.hdfgDerived.varProducers, found):
                | none => return topEffect()
                | node => node
            node := state.hdfg.nodes[producer]
            return match node.operation:
                | IROp::Move => graphAwaitErrorRow(state, graph, rows, node.operand1, depth + 1)
                | IROp::Phi =>
                    combined: EffectRow, mut = emptyEffect()
                    for source in graphPhiInputVariables(state, producer):
                        combined = unionEffects(combined, graphAwaitErrorRow(state, graph, rows, source, depth + 1)).row
                    combined
                | _ => topEffect()

fn graphFunctionStart(state: &CompilerState, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0

fn graphFunctionCount(state: &CompilerState, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0

fn effectRowsEqual(left: EffectRow, right: EffectRow) -> bool:
    return streq(effectFingerprint(left), effectFingerprint(right)) != 0

// Stable effect-row renderings used by the HDFG dump and the effects side file.
// They live with the graph analysis now that the old AST-level summary module is
// no longer part of the fact pipeline.
fn effectFingerprint(row: EffectRow) -> string:
    pieces: [string], mut = []
    for member in row.members:
        pieces = [...pieces, memberFingerprint(member)]
    pieces = [...pieces, tailFingerprint(row.tail)]
    return joinPieces(pieces)

fn memberFingerprint(member: EffectMember) -> string:
    constructor := match member.constructor:
        | none => "value"
        | found => "c" + intStr(found.declaration) + "." + intStr(found.variant)
    return constructor + ":" + domainFingerprint(member.payload) + ";"

fn tailFingerprint(tail: RowTail) -> string:
    return match tail:
        | RowTail::Closed => "|"
        | RowTail::Top => "|top"
        | RowTail::Variable(<variable: identifier>) => "|v" + intStr(identifier)

fn domainFingerprint(domain: ValueDomain) -> string:
    return match domain:
        | ValueDomain::Top => "top"
        | ValueDomain::All => "all"
        | ValueDomain::Base(<typeName: name>) => "base" + intStr(name)
        | ValueDomain::Finite(<values: values>) => "fin" + intStr(sequenceCount(values))
        | ValueDomain::Enum(<variants: variants>) => "enum" + variantFingerprint(variants)

fn variantFingerprint(variants: [VariantDomain]) -> string:
    pieces: [string], mut = []
    for variant in variants:
        pieces = [...pieces, intStr(variant.declaration) + "." + intStr(variant.name) + "/" + intStr(sequenceCount(variant.payload))]
    return joinPieces(pieces)


// SolutionSpace category: one conservative record per semantic HDFG region.
// The graph carries no joint constraint predicate yet, so every derived property
// stays Unknown; this records the region identity, source fingerprint and the
// four independent property groups without inventing a solver conclusion.
fn solutionSpaceVariablesOf(hdfg: &Hdfg, readTables: [[int]], start: int, end: int, seen: &mut MutableIntMap, token: int) -> [int]:
    variables: [int], mut = []
    for position in start..end:
        if position >= sequenceCount(hdfg.nodes):
            break
        variable := match hdfg.nodes[position].destinationVariable:
            | none => -1
            | found => found
        if variable >= 0:
            previous := match mutableIntMapGet(seen, variable):
                | none => -1
                | found => found
            if previous != token:
                mutableIntMapPut(seen, variable, token)
                variables = [...variables, variable]
        for read in readTables[position]:
            previous := match mutableIntMapGet(seen, read):
                | none => -1
                | found => found
            if previous != token:
                mutableIntMapPut(seen, read, token)
                variables = [...variables, read]
    return variables

fn solutionSpaceTypeDomainOf(state: &CompilerState, hdfg: &Hdfg, variables: [int]) -> PropertyDomainState:
    if sequenceCount(variables) == 0:
        return PropertyDomainState::Unknown
    typed: int, mut = 0
    untyped: int, mut = 0
    for variable in variables:
        variableType := match variable < sequenceCount(hdfg.variableTypes):
            | true => hdfg.variableTypes[variable]
            | false => none
        match variableType:
            | none => untyped += 1
            | row =>
                if row >= 0 && row < sequenceCount(state.types.preGraph.typeRows) && state.types.preGraph.typeRows[row].kind != TYPE_ROW_UNKNOWN:
                    typed += 1
                else:
                    untyped += 1
    if typed == 0:
        return PropertyDomainState::Unknown
    if untyped == 0:
        return PropertyDomainState::Typed
    return PropertyDomainState::Partial

fn solutionSpaceConstraintsOf(graph: &GraphFacts, region: int) -> int:
    // regionProfiles are emitted in hdfg.subgraphs order and carry that same
    // index in region; a per-region scan of the whole profile list is quadratic.
    if region < 0 || region >= sequenceCount(graph.regionProfiles):
        return 0
    profile := graph.regionProfiles[region]
    return profile.dataEdges + profile.stateEdges + profile.controlEdges

fn solutionSpacesOf(state: &CompilerState, sourceFingerprint: string, graph: &GraphFacts) -> [SolutionSpaceFact]:
    spaces: [SolutionSpaceFact], mut = []
    hdfg := state.hdfg
    nodeCount := sequenceCount(hdfg.nodes)
    readTables := classificationReadTablesOf(&hdfg)
    seen: MutableIntMap, mut = mutableIntMap()
    regionIndex: int, mut = 0
    for subgraph in hdfg.subgraphs:
        nodeEnd := match subgraph.exit:
            | none => nodeCount
            | exit => exit
        owner := mappingRegionOwner(&hdfg, subgraph.enter)
        variables := solutionSpaceVariablesOf(&hdfg, readTables, subgraph.enter, nodeEnd, &mut seen, regionIndex + 1)
        spaces = [...spaces, <
            region: regionIndex
            ownerFunction: owner
            regionKind: subgraph.kind
            nodeStart: subgraph.enter
            nodeEnd: nodeEnd
            parent: subgraph.parent
            sourceFingerprint: sourceFingerprint
            unknownValueCount: sequenceCount(variables)
            typeDomain: solutionSpaceTypeDomainOf(state, &hdfg, variables)
            constraints: solutionSpaceConstraintsOf(graph, regionIndex)
            satisfaction: PropertySatisfaction::Unknown
            cardinality: PropertyCardinality::Unknown
            orderTopology: PropertyOrderTopology::Unknown
            computability: PropertyComputability::Unknown
            materializability: PropertyMaterializability::Unknown
        >]
        regionIndex += 1
    return spaces
