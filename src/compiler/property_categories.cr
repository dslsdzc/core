// Scratch cache for pointer-fact derivation. One cache belongs to one property
// analysis run and is passed explicitly; there is no compiler-global state and
// no initialization-order dependency between analysis categories.
type PointerAnalysisCache = <
    pointerPointeeCache: MutableIntMap
    pointerPointeeValues: [[int]]
    pointerPointeeInProgress: MutableIntMap
    storeFieldIndex: MutableIntMap
    storeFieldLists: [[int]]
    storeIndexNodes: [int]
    storeNodes: [int]
    callNodes: [int]
    returnCache: MutableIntMap
    returnValues: [[int]]
    returnInProgress: MutableIntMap
    sccCache: MutableIntMap
    sccValues: [IntTable]
    functionTargetCache: MutableIntMap
    functionTargetValues: [[int]]
    functionTargetInProgress: MutableIntMap
    aliasCache: MutableIntMap
    aliasValues: [<variables: [int], complete: bool>]
    aliasInProgress: MutableIntMap
>

fn newPointerAnalysisCache() -> PointerAnalysisCache:
    return <
        pointerPointeeCache: mutableIntMap()
        pointerPointeeValues: []
        pointerPointeeInProgress: mutableIntMap()
        storeFieldIndex: mutableIntMap()
        storeFieldLists: []
        storeIndexNodes: []
        storeNodes: []
        callNodes: []
        returnCache: mutableIntMap()
        returnValues: []
        returnInProgress: mutableIntMap()
        sccCache: mutableIntMap()
        sccValues: []
        functionTargetCache: mutableIntMap()
        functionTargetValues: []
        functionTargetInProgress: mutableIntMap()
        aliasCache: mutableIntMap()
        aliasValues: []
        aliasInProgress: mutableIntMap()
    >

fn newPreparedPointerAnalysisCache(state: &CompilerState) -> PointerAnalysisCache:
    cache: PointerAnalysisCache, mut = newPointerAnalysisCache()
    buildPointerStoreFieldIndex(&mut cache, state)
    return cache


// === property_categories.cr ===
// The remaining PropertyFacts categories. These are conservative facts: the
// static footprint, the pointer types visible in the type facts, and a
// determinism slot that stays Unknown until a rule set can justify a claim.

fn propertyNodeHasDestination(node: DFNode) -> bool:
    return match node.destinationVariable:
        | none => false
        | found => true

fn propertyDirectNondeterministic(state: &CompilerState, functionIndex: int) -> bool:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        operation := state.hdfg.nodes[position].operation
        if operation == IROp::Spawn || operation == IROp::Await || operation == IROp::Yield || operation == IROp::HotpatchRoute:
            return true
    return false

fn propertyDirectUnknownDeterminism(state: &CompilerState, functionIndex: int) -> bool:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        operation := state.hdfg.nodes[position].operation
        if operation == IROp::CallExtern || operation == IROp::CallInd || operation == IROp::DynDispatch:
            return true
    return false

fn propertyFunctionCallNodeCount(state: &CompilerState, functionIndex: int) -> int:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    calls: int, mut = 0
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        if state.hdfg.nodes[position].operation == IROp::Call:
            calls += 1
    return calls

fn propertyFunctionCallEdgeCount(graph: &GraphFacts, functionIndex: int) -> int:
    edges: int, mut = 0
    for edge in graph.graphCallEdges:
        if edge.caller == functionIndex:
            edges += 1
    return edges

fn propertyFunctionHasUnresolvedCall(state: &CompilerState, graph: &GraphFacts, functionIndex: int) -> bool:
    return propertyFunctionCallNodeCount(state, functionIndex) > propertyFunctionCallEdgeCount(graph, functionIndex)

fn propertyDeterminismStatusOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, statuses: [PropertyDeterminism], functionIndex: int) -> PropertyDeterminism:
    if propertyDirectNondeterministic(state, functionIndex):
        return PropertyDeterminism::Nondeterministic
    if state.types.preGraph.functions[functionIndex].bodiless:
        return PropertyDeterminism::Unknown
    unknown: bool, mut = propertyDirectUnknownDeterminism(state, functionIndex)
    if propertyFunctionHasUnresolvedCall(state, graph, functionIndex):
        unknown = true
    nondeterministic: bool, mut = false
    functionCount := sequenceCount(state.types.preGraph.functions)
    for edge in graph.graphCallEdges:
        if edge.caller != functionIndex:
            next
        methodName := match edge.methodName:
            | none => -1
            | found => found
        if methodName < 0:
            next
        if edge.dynamic || edge.callee == none:
            unknown = true
        else:
            callee := match edge.callee:
                | none => -1
                | found => found
            if callee < 0 || callee >= functionCount:
                unknown = true
            else if state.types.preGraph.functions[callee].bodiless:
                unknown = true
            else if statuses[callee] == PropertyDeterminism::Nondeterministic:
                nondeterministic = true
            else if statuses[callee] == PropertyDeterminism::Unknown:
                unknown = true
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        if state.hdfg.nodes[position].operation == IROp::Call:
            callees := propertyCallCalleeFunctionsOf(cache, state, position)
            if sequenceCount(callees) == 0:
                unknown = true
            else:
                for callee in callees:
                    if callee < 0 || callee >= functionCount:
                        unknown = true
                    else if state.types.preGraph.functions[callee].bodiless:
                        unknown = true
                    else if statuses[callee] == PropertyDeterminism::Nondeterministic:
                        nondeterministic = true
                    else if statuses[callee] == PropertyDeterminism::Unknown:
                        unknown = true
    if nondeterministic:
        return PropertyDeterminism::Nondeterministic
    if unknown:
        return PropertyDeterminism::Unknown
    return PropertyDeterminism::Deterministic

fn propertyFunctionHasCyclicRegion(state: &CompilerState, graph: &GraphFacts, functionIndex: int) -> bool:
    for profile in graph.regionProfiles:
        match profile.ownerFunction:
            | none => next
            | found =>
                if found == functionIndex && profile.dependency == DependencyStructure::Cyclic:
                    return true
    return false

fn propertyDirectUnknownResource(state: &CompilerState, functionIndex: int) -> bool:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        operation := state.hdfg.nodes[position].operation
        if operation == IROp::Spawn || operation == IROp::Await || operation == IROp::Yield || operation == IROp::HotpatchRoute:
            return true
        if operation == IROp::CallExtern || operation == IROp::CallInd || operation == IROp::DynDispatch:
            return true
        if operation == IROp::Alloc || operation == IROp::AllocStruct || operation == IROp::AllocArray || operation == IROp::AllocAt:
            return true
        if operation == IROp::ArenaNew || operation == IROp::ArenaReset || operation == IROp::ArenaClear:
            return true
    return false

fn propertyResourceBoundStatusOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, bounds: [PropertyResourceBound], functionIndex: int) -> PropertyResourceBound:
    if propertyFunctionHasCyclicRegion(state, graph, functionIndex):
        return PropertyResourceBound::Unknown
    if propertyDirectUnknownResource(state, functionIndex):
        return PropertyResourceBound::Unknown
    if propertyFunctionHasUnresolvedCall(state, graph, functionIndex):
        return PropertyResourceBound::Unknown
    unknown: bool, mut = false
    functionCount := sequenceCount(state.types.preGraph.functions)
    for edge in graph.graphCallEdges:
        if edge.caller != functionIndex:
            next
        methodName := match edge.methodName:
            | none => -1
            | found => found
        if methodName < 0:
            next
        if edge.dynamic || edge.callee == none:
            unknown = true
        else:
            callee := match edge.callee:
                | none => -1
                | found => found
            if callee < 0 || callee >= functionCount:
                unknown = true
            else if state.types.preGraph.functions[callee].bodiless:
                unknown = true
            else if bounds[callee] == PropertyResourceBound::Unknown:
                unknown = true
            else if bounds[callee] == PropertyResourceBound::Unbounded:
                unknown = true
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        if state.hdfg.nodes[position].operation == IROp::Call:
            callees := propertyCallCalleeFunctionsOf(cache, state, position)
            if sequenceCount(callees) == 0:
                unknown = true
            else:
                for callee in callees:
                    if callee < 0 || callee >= functionCount:
                        unknown = true
                    else if state.types.preGraph.functions[callee].bodiless:
                        unknown = true
                    else if bounds[callee] == PropertyResourceBound::Unknown:
                        unknown = true
                    else if bounds[callee] == PropertyResourceBound::Unbounded:
                        unknown = true
    if unknown:
        return PropertyResourceBound::Unknown
    return PropertyResourceBound::Bounded

fn propertyDeterminismFactsOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts) -> [DeterminismFact]:
    functionCount := sequenceCount(state.types.preGraph.functions)
    statuses: [PropertyDeterminism], mut = []
    for functionIndex in 0..functionCount:
        statuses = [...statuses, PropertyDeterminism::Deterministic]
    changed: bool, mut = true
    round: int, mut = 0
    while changed && round < functionCount + 4:
        changed = false
        for functionIndex in 0..functionCount:
            status := propertyDeterminismStatusOf(cache, state, graph, statuses, functionIndex)
            if status != statuses[functionIndex]:
                statuses[functionIndex] = status
                changed = true
        round += 1
    facts: [DeterminismFact], mut = []
    for functionIndex in 0..functionCount:
        facts = [...facts, <functionIndex: functionIndex, status: statuses[functionIndex]>]
    return facts

fn propertyResourceFactsOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts) -> [ResourceFact]:
    facts: [ResourceFact], mut = []
    hdfg := state.hdfg
    functionCount := sequenceCount(state.types.preGraph.functions)
    bounds: [PropertyResourceBound], mut = []
    for functionIndex in 0..functionCount:
        bounds = [...bounds, PropertyResourceBound::Unknown]
    changed: bool, mut = true
    round: int, mut = 0
    while changed && round < functionCount + 4:
        changed = false
        for functionIndex in 0..functionCount:
            status := propertyResourceBoundStatusOf(cache, state, graph, bounds, functionIndex)
            if status != bounds[functionIndex]:
                bounds[functionIndex] = status
                changed = true
        if round < 10 || round % 100 == 0:
        round += 1
    regionCounts: [int], mut = []
    for functionIndex in 0..functionCount:
        regionCounts = [...regionCounts, 0]
    for subgraph in hdfg.subgraphs:
        owner := mappingRegionOwner(&hdfg, subgraph.enter)
        match owner:
            | none => next
            | found =>
                if found >= 0 && found < functionCount:
                    regionCounts[found] = regionCounts[found] + 1
    for functionIndex in 0..functionCount:
        start := match functionIndex < sequenceCount(hdfg.dataflowFunctionStarts):
            | true => hdfg.dataflowFunctionStarts[functionIndex]
            | false => 0
        nodeCount := match functionIndex < sequenceCount(hdfg.dataflowFunctionCounts):
            | true => hdfg.dataflowFunctionCounts[functionIndex]
            | false => 0
        parameterCount := match functionIndex < sequenceCount(state.hdfg.functionParameters):
            | true => sequenceCount(state.hdfg.functionParameters[functionIndex])
            | false => 0
        definitionCount: int, mut = 0
        end := start + nodeCount
        for position in start..end:
            if position >= sequenceCount(hdfg.nodes):
                break
            node := hdfg.nodes[position]
            if propertyNodeHasDestination(node):
                definitionCount += 1
        regionCount := regionCounts[functionIndex]
        facts = [...facts, <
            functionIndex: functionIndex
            nodeCount: nodeCount
            parameterCount: parameterCount
            definitionCount: definitionCount
            regionCount: regionCount
            bound: bounds[functionIndex]
        >]
    return facts

fn propertyParameterFunctionOf(state: &CompilerState, variable: int) -> int?:
    if mutableIntMapSize(&state.parameterFunctionsByVariable) > 0:
        return mutableIntMapGet(&state.parameterFunctionsByVariable, variable)
    functionIndex: int, mut = 0
    while functionIndex < sequenceCount(state.hdfg.functionParameters):
        for binding in state.hdfg.functionParameters[functionIndex]:
            if binding.variable == variable:
                return functionIndex
        functionIndex += 1
    return none

fn propertyPointerFunctionOf(state: &CompilerState, variable: int) -> int?:
    return match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => propertyParameterFunctionOf(state, variable)
        | producer => mappingRegionOwner(&state.hdfg, producer)

fn propertyNodeIsReference(node: DFNode) -> bool:
    if node.operation == IROp::Ref || node.operation == IROp::AddrIndex:
        return true
    return match node.semanticOperator:
        | none => false
        | found =>
            match found:
                | NodeOperator::UnaryOperator(<operator: operator>) =>
                    match operator:
                        | UnOp::Ref => true
                        | _ => false
                | _ => false

fn propertyNodeIsDereference(node: DFNode) -> bool:
    if node.operation == IROp::Deref:
        return true
    return match node.semanticOperator:
        | none => false
        | found =>
            match found:
                | NodeOperator::UnaryOperator(<operator: operator>) =>
                    match operator:
                        | UnOp::Deref => true
                        | _ => false
                | _ => false

// Sequence fields are semantic field names in the HDFG.
fn propertyFieldIsSequenceData(state: &CompilerState, field: int) -> bool:
    if field < 0:
        return false
    return field == state.sequenceDataName

fn propertyTargetIsStable(stable: &IntTable, target: int) -> bool:
    return match intTableGet(stable, target):
        | none => false
        | found => true

fn propertyStableTargetsOf(state: &CompilerState) -> IntTable:
    // Build the table in one pass. `intTableSet` replaces one cell by copying
    // the whole prefix, so setting one entry per variable was O(n^2) in both
    // time and retained memory during pointer-fact derivation.
    stable: IntTable, mut = <values: [], count: 0>
    for variable in 0..sequenceCount(state.hdfgDerived.variableBindingCount):
        value: int? = none
        if state.hdfgDerived.variableBindingCount[variable] == 1:
            value = 1
        stable.values = [...stable.values, value]
        stable.count = variable + 1
    return stable

fn propertyStaticCallersOf(edges: [GraphCallEdge], functionIndex: int) -> [int]:
    callers: [int], mut = []
    for edge in edges:
        if edge.dynamic:
            next
        callee := match edge.callee:
            | none => -1
            | found => found
        if callee == functionIndex && containsInt(callers, edge.caller) == false:
            callers = [...callers, edge.caller]
    return callers

fn propertyDynamicCallMaySupply(state: &CompilerState, edge: GraphCallEdge, position: int) -> bool:
    nodeIndex := match edge.node:
        | none => -1
        | found => found
    if nodeIndex < 0 || nodeIndex >= sequenceCount(state.hdfg.nodes):
        return true
    return sequenceCount(state.hdfg.nodeArguments[nodeIndex]) > position

fn propertyFunctionReturnFunctionTargetsOf(cache: &mut PointerAnalysisCache, state: &CompilerState, functionIndex: int, depth: int) -> [int]:
    if depth > 32 || functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return []
    if state.types.preGraph.functions[functionIndex].bodiless:
        return []
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    reachable := propertyFunctionReachable(state, functionIndex)
    targets: [int], mut = []
    foundReturn: bool, mut = false
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        node := state.hdfg.nodes[position]
        if node.operation == IROp::Return && intTableGet(&reachable, position) != none:
            auxiliary := match node.auxiliary:
                | none => 0
                | found => found
            if auxiliary == 0:
                foundReturn = true
                outcomeVariable := match node.operand1:
                    | none => -1
                    | found => found
                producer := match intTableGet(&state.hdfgDerived.varProducers, outcomeVariable):
                    | none => -1
                    | found => found
                if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
                    return []
                outcomeNode := state.hdfg.nodes[producer]
                if outcomeNode.operation != IROp::MakeOutcome:
                    return []
                tag := match outcomeNode.operand1:
                    | none => -1
                    | found => found
                if tag != 0:
                    return []
                payload := match outcomeNode.operand2:
                    | none => -1
                    | found => found
                if payload < 0:
                    return []
                part := propertyFunctionValueTargetsOf(cache, state, payload, depth + 1)
                if sequenceCount(part) == 0:
                    return []
                for target in part:
                    if containsInt(targets, target) == false:
                        targets = [...targets, target]
    if foundReturn == false:
        return []
    return targets

fn propertyFunctionValueTargetsOf(cache: &mut PointerAnalysisCache, state: &CompilerState, variable: int, depth: int) -> [int]:
    foundIndex := match mutableIntMapGet(&cache.functionTargetCache, variable):
        | none => -1
        | found => found
    if foundIndex >= 0:
        return cache.functionTargetValues[foundIndex]
    if mutableIntMapHas(&cache.functionTargetInProgress, variable):
        return []
    mutableIntMapPut(&mut cache.functionTargetInProgress, variable, 1)
    result := propertyFunctionValueTargetsOfCore(cache, state, variable, depth)
    resultIndex := sequenceCount(cache.functionTargetValues)
    cache.functionTargetValues = [...cache.functionTargetValues, result]
    mutableIntMapPut(&mut cache.functionTargetCache, variable, resultIndex)
    mutableIntMapRemove(&mut cache.functionTargetInProgress, variable)
    return result

fn propertyFunctionValueTargetsOfCore(cache: &mut PointerAnalysisCache, state: &CompilerState, variable: int, depth: int) -> [int]:
    if depth > 32:
        return []
    targets: [int], mut = []
    known: bool, mut = true
    match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => known = false
        | producer =>
            if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
                known = false
            else:
                node := state.hdfg.nodes[producer]
                if node.operation == IROp::Fnaddr:
                    target := match node.operand1:
                        | none => -1
                        | found => found
                    if target >= 0 && target < sequenceCount(state.types.preGraph.functions):
                        if containsInt(targets, target) == false:
                            targets = [...targets, target]
                    else:
                        known = false
                else if node.operation == IROp::Phi:
                    foundSource := false
                    for source in state.hdfg.nodes:
                        for edge in source.edges:
                            if edge.toNode != producer || edge.kind != DFEdgeKind::Data:
                                next
                            foundSource = true
                            sourceVariable := match source.destinationVariable:
                                | none => -1
                                | found => found
                            if sourceVariable < 0:
                                known = false
                            else:
                                part := propertyFunctionValueTargetsOf(cache, state, sourceVariable, depth + 1)
                                if sequenceCount(part) == 0:
                                    known = false
                                else:
                                    for target in part:
                                        if containsInt(targets, target) == false:
                                            targets = [...targets, target]
                    if foundSource == false:
                        known = false
                else if node.operation == IROp::LoadField || nodeIsPayloadAccess(node):
                    fieldName: int, mut = -1
                    if nodeIsPayloadAccess(node) == false:
                        fieldName = match node.auxiliary:
                            | none => -1
                            | found => found
                    fieldObject := match node.operand1:
                        | none => -1
                        | found => found
                    handledReturn := false
                    callNode := propertyCallNodeOfOutcome(state, fieldObject)
                    if callNode >= 0:
                        handledReturn = true
                        callees := propertyCallCalleeFunctionsOf(cache, state, callNode)
                        if sequenceCount(callees) == 0:
                            known = false
                        else:
                            for callee in callees:
                                part := propertyFunctionReturnFunctionTargetsOf(cache, state, callee, depth + 1)
                                if sequenceCount(part) == 0:
                                    known = false
                                else:
                                    for target in part:
                                        if containsInt(targets, target) == false:
                                            targets = [...targets, target]
                    fieldStores := false
                    for candidateIndex in pointerStoreFieldNodes(cache, fieldObject, fieldName):
                        candidate := state.hdfg.nodes[candidateIndex]
                        fieldStores = true
                        valueVariable := match candidate.operand2:
                            | none => -1
                            | found => found
                        if valueVariable < 0:
                            known = false
                        else:
                            part := propertyFunctionValueTargetsOf(cache, state, valueVariable, depth + 1)
                            if sequenceCount(part) == 0:
                                known = false
                            else:
                                for target in part:
                                    if containsInt(targets, target) == false:
                                        targets = [...targets, target]
                    if fieldStores == false && handledReturn == false:
                        aliases := propertyRecordAliasVariablesOf(cache, state, fieldObject, 0)
                        if aliases.complete && sequenceCount(aliases.variables) > 0:
                            for alias in aliases.variables:
                                for candidateIndex in pointerStoreFieldNodes(cache, alias, fieldName):
                                    candidate := state.hdfg.nodes[candidateIndex]
                                    fieldStores = true
                                    valueVariable := match candidate.operand2:
                                        | none => -1
                                        | found => found
                                    if valueVariable < 0:
                                        known = false
                                    else:
                                        part := propertyFunctionValueTargetsOf(cache, state, valueVariable, depth + 1)
                                        if sequenceCount(part) == 0:
                                            known = false
                                        else:
                                            for target in part:
                                                if containsInt(targets, target) == false:
                                                    targets = [...targets, target]
                    if fieldStores == false && handledReturn == false:
                        location := propertyParameterLocationOf(state, fieldObject)
                        if location.functionIndex >= 0 && location.position >= 0:
                            publicFunction := labelsMakePublic(state, state.types.preGraph.functions[location.functionIndex].labels)
                            hasUnknownCall := false
                            for edge in state.hdfg.graphCallEdges:
                                if edge.dynamic || edge.callee == none:
                                    if edge.caller != location.functionIndex && propertyDynamicCallMaySupply(state, edge, location.position):
                                        hasUnknownCall = true
                            callers := propertyStaticCallersOf(state.hdfg.graphCallEdges, location.functionIndex)
                            if containsInt(callers, location.functionIndex):
                                hasUnknownCall = true
                            if publicFunction == false && hasUnknownCall == false:
                                callSites: int, mut = 0
                                callArgumentUnknown := false
                                for callerIndex in callers:
                                    if callerIndex < 0 || callerIndex >= sequenceCount(state.hdfg.dataflowFunctionStarts):
                                        callArgumentUnknown = true
                                        next
                                    callerStart := state.hdfg.dataflowFunctionStarts[callerIndex]
                                    callerCount := match callerIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
                                        | true => state.hdfg.dataflowFunctionCounts[callerIndex]
                                        | false => 0
                                    callerEnd := callerStart + callerCount
                                    for callIndex in callerStart..callerEnd:
                                        if callIndex >= sequenceCount(state.hdfg.nodes):
                                            break
                                        if state.hdfg.nodes[callIndex].operation == IROp::Call && sequenceCount(state.hdfg.nodeArguments[callIndex]) > location.position:
                                            callees := propertyCallCalleeFunctionsOf(cache, state, callIndex)
                                            if containsInt(callees, location.functionIndex):
                                                callSites += 1
                                                arguments := state.hdfg.nodeArguments[callIndex]
                                                if location.position >= sequenceCount(arguments):
                                                    callArgumentUnknown = true
                                                else:
                                                    argumentVariable := arguments[location.position]
                                                    fieldStoresForCall: int, mut = 0
                                                    for candidateIndex in pointerStoreFieldNodes(cache, argumentVariable, fieldName):
                                                        candidate := state.hdfg.nodes[candidateIndex]
                                                        fieldStoresForCall += 1
                                                        valueVariable := match candidate.operand2:
                                                            | none => -1
                                                            | found => found
                                                        if valueVariable < 0:
                                                            known = false
                                                        else:
                                                            part := propertyFunctionValueTargetsOf(cache, state, valueVariable, depth + 1)
                                                            if sequenceCount(part) == 0:
                                                                known = false
                                                            else:
                                                                for target in part:
                                                                    if containsInt(targets, target) == false:
                                                                        targets = [...targets, target]
                                                    if fieldStoresForCall == 0:
                                                        callArgumentUnknown = true
                                if callSites == 0 || callArgumentUnknown:
                                    known = false
                            else:
                                known = false
                        else:
                            known = false
                else if node.operation == IROp::LoadIndex || node.operation == IROp::LoadIndexVar:
                    indexObject := match node.operand1:
                        | none => -1
                        | found => found
                    dataVariables: [int], mut = []
                    sequenceContainer: int, mut = -1
                    sequenceDataField: int, mut = -1
                    if indexObject >= 0:
                        objectProducer := match intTableGet(&state.hdfgDerived.varProducers, indexObject):
                            | none => -1
                            | found => found
                        if objectProducer >= 0 && objectProducer < sequenceCount(state.hdfg.nodes):
                            objectNode := state.hdfg.nodes[objectProducer]
                            if objectNode.operation == IROp::LoadField:
                                sequenceContainer = match objectNode.operand1:
                                    | none => -1
                                    | found => found
                                sequenceDataField = match objectNode.auxiliary:
                                    | none => -1
                                    | found => found
                                if sequenceContainer >= 0 && propertyFieldIsSequenceData(state, sequenceDataField):
                                    containerAliases := propertyRecordAliasVariablesOf(cache, state, sequenceContainer, 0)
                                    if containerAliases.complete:
                                        for alias in containerAliases.variables:
                                            for candidateIndex in pointerStoreFieldNodes(cache, alias, sequenceDataField):
                                                candidate := state.hdfg.nodes[candidateIndex]
                                                dataVariable := match candidate.operand2:
                                                    | none => -1
                                                    | found => found
                                                if dataVariable >= 0 && containsInt(dataVariables, dataVariable) == false:
                                                    dataVariables = [...dataVariables, dataVariable]
                    if sequenceCount(dataVariables) == 0 && sequenceContainer >= 0 && propertyFieldIsSequenceData(state, sequenceDataField):
                        location := propertyParameterLocationOf(state, sequenceContainer)
                        if location.functionIndex >= 0 && location.position >= 0:
                            publicFunction := labelsMakePublic(state, state.types.preGraph.functions[location.functionIndex].labels)
                            hasUnknownCall := false
                            for edge in state.hdfg.graphCallEdges:
                                if edge.dynamic || edge.callee == none:
                                    if edge.caller != location.functionIndex && propertyDynamicCallMaySupply(state, edge, location.position):
                                        hasUnknownCall = true
                            callers := propertyStaticCallersOf(state.hdfg.graphCallEdges, location.functionIndex)
                            if containsInt(callers, location.functionIndex):
                                hasUnknownCall = true
                            if publicFunction == false && hasUnknownCall == false:
                                callSites: int, mut = 0
                                callArgumentUnknown := false
                                for callerIndex in callers:
                                    if callerIndex < 0 || callerIndex >= sequenceCount(state.hdfg.dataflowFunctionStarts):
                                        callArgumentUnknown = true
                                        next
                                    callerStart := state.hdfg.dataflowFunctionStarts[callerIndex]
                                    callerCount := match callerIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
                                        | true => state.hdfg.dataflowFunctionCounts[callerIndex]
                                        | false => 0
                                    callerEnd := callerStart + callerCount
                                    for callIndex in callerStart..callerEnd:
                                        if callIndex >= sequenceCount(state.hdfg.nodes):
                                            break
                                        if state.hdfg.nodes[callIndex].operation == IROp::Call && sequenceCount(state.hdfg.nodeArguments[callIndex]) > location.position:
                                            callees := propertyCallCalleeFunctionsOf(cache, state, callIndex)
                                            if containsInt(callees, location.functionIndex):
                                                callSites += 1
                                                arguments := state.hdfg.nodeArguments[callIndex]
                                                if location.position >= sequenceCount(arguments):
                                                    callArgumentUnknown = true
                                                else:
                                                    argumentVariable := arguments[location.position]
                                                    dataStores := 0
                                                    for candidateIndex in pointerStoreFieldNodes(cache, argumentVariable, sequenceDataField):
                                                        candidate := state.hdfg.nodes[candidateIndex]
                                                        dataStores += 1
                                                        dataVariable := match candidate.operand2:
                                                            | none => -1
                                                            | found => found
                                                        if dataVariable >= 0 && containsInt(dataVariables, dataVariable) == false:
                                                            dataVariables = [...dataVariables, dataVariable]
                                                    if dataStores == 0:
                                                        callArgumentUnknown = true
                                if callSites == 0 || callArgumentUnknown:
                                    dataVariables = []
                            else:
                                dataVariables = []
                        else:
                            dataVariables = []
                    indexStores := false
                    if sequenceCount(dataVariables) > 0:
                        for candidateIndex in cache.storeIndexNodes:
                            candidate := state.hdfg.nodes[candidateIndex]
                            candidateObject := match candidate.operand1:
                                | none => -1
                                | found => found
                            if containsInt(dataVariables, candidateObject) == false:
                                next
                            indexStores = true
                            valueVariable := match candidate.operand3:
                                | none => -1
                                | found => found
                            if valueVariable < 0:
                                known = false
                            else:
                                part := propertyFunctionValueTargetsOf(cache, state, valueVariable, depth + 1)
                                if sequenceCount(part) == 0:
                                    known = false
                                else:
                                    for target in part:
                                        if containsInt(targets, target) == false:
                                            targets = [...targets, target]
                    if indexStores == false:
                        known = false
                else:
                    known = false
    for candidateIndex in cache.storeNodes:
        node := state.hdfg.nodes[candidateIndex]
        targetVariable := match node.operand1:
            | none => -1
            | found => found
        if targetVariable == variable:
            valueVariable := match node.operand2:
                | none => -1
                | found => found
            if valueVariable < 0:
                known = false
            else:
                part := propertyFunctionValueTargetsOf(cache, state, valueVariable, depth + 1)
                if sequenceCount(part) == 0:
                    known = false
                else:
                    for target in part:
                        if containsInt(targets, target) == false:
                            targets = [...targets, target]
    if known == false:
        return []
    return targets

fn propertyCallCalleeFunctionOf(cache: &mut PointerAnalysisCache, state: &CompilerState, callNode: int) -> int?:
    targets := propertyCallCalleeFunctionsOf(cache, state, callNode)
    if sequenceCount(targets) == 1:
        return targets[0]
    return none

fn propertyCallCalleeFunctionsOf(cache: &mut PointerAnalysisCache, state: &CompilerState, callNode: int) -> [int]:
    if callNode < 0 || callNode >= sequenceCount(state.hdfg.nodes):
        return []
    callee := match state.hdfg.nodes[callNode].operand1:
        | none => return []
        | found => found
    return propertyFunctionValueTargetsOf(cache, state, callee, 0)

fn propertyParameterLocationOf(state: &CompilerState, variable: int) -> <functionIndex: int, position: int>:
    match mutableIntMapGet(&state.parameterFunctionsByVariable, variable):
        | found =>
            position: int, mut = -1
            match mutableIntMapGet(&state.parameterPositionsByVariable, variable):
                | none => next
                | value => position = value
            return <functionIndex: found, position: position>
        | none =>
            if mutableIntMapSize(&state.parameterFunctionsByVariable) > 0:
                return <functionIndex: -1, position: -1>
    // Fallback for states built without the materialized index (test fixtures).
    functionIndex: int, mut = 0
    for parameters in state.hdfg.functionParameters:
        position: int, mut = 0
        for binding in parameters:
            if binding.variable == variable:
                return <functionIndex: functionIndex, position: position>
            position += 1
        functionIndex += 1
    return <functionIndex: -1, position: -1>

fn propertyPointerParameterPointeesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, functionIndex: int, position: int, stable: &IntTable, depth: int, excluded: &IntTable) -> [int]:
    if depth > 32:
        return []
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return []
    // A public function may be called from outside this source closure; its
    // internal call sites are not a complete argument set.
    if labelsMakePublic(state, state.types.preGraph.functions[functionIndex].labels):
        return []
    // A dynamic or unresolved call could supply any parameter. A function-value
    // call whose node is recorded can still be resolved from its known targets;
    // anything else keeps the conservative empty result.
    for edge in graph.graphCallEdges:
        if edge.dynamic || edge.callee == none:
            nodeIndex := match edge.node:
                | none => -1
                | found => found
            if nodeIndex < 0 || nodeIndex >= sequenceCount(state.hdfg.nodes) || state.hdfg.nodes[nodeIndex].operation != IROp::Call:
                return []
            callees := propertyCallCalleeFunctionsOf(cache, state, nodeIndex)
            if sequenceCount(callees) == 0:
                return []
    parameters := state.hdfg.functionParameters[functionIndex]
    if position >= sequenceCount(parameters):
        return []
    targets: [int], mut = []
    foundCall := false
    for nodeIndex in cache.callNodes:
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::Call:
            callees := propertyCallCalleeFunctionsOf(cache, state, nodeIndex)
            if sequenceCount(callees) == 0:
                return []
            if containsInt(callees, functionIndex):
                foundCall = true
                arguments := state.hdfg.nodeArguments[nodeIndex]
                if sequenceCount(arguments) != sequenceCount(parameters) || position >= sequenceCount(arguments):
                    return []
                part := propertyPointerPointeesOf(cache, state, graph, arguments[position], stable, depth + 1, excluded)
                if sequenceCount(part) == 0:
                    return []
                for target in part:
                    if containsInt(targets, target) == false:
                        targets = [...targets, target]
    if foundCall == false:
        return []
    return targets

fn propertyControlTargets(state: &CompilerState, start: int, end: int, nodeIndex: int) -> [int]:
    if nodeIndex < start || nodeIndex >= end:
        return []
    operation := state.hdfg.nodes[nodeIndex].operation
    if operation == IROp::Return || operation == IROp::Unreachable:
        return []
    if operation == IROp::Jump:
        target := match state.hdfg.nodes[nodeIndex].operand1:
            | none => -1
            | found => found
        if target >= start && target < end:
            return [target]
        return []
    if operation == IROp::Match:
        targets: [int], mut = []
        for target in classificationControlTargets(&state.hdfg, nodeIndex):
            if target >= start && target < end && containsInt(targets, target) == false:
                targets = [...targets, target]
        // A match may also fall through when its case table does not cover
        // a runtime situation; keep the successor as an over-approximation.
        if nodeIndex + 1 < end && containsInt(targets, nodeIndex + 1) == false:
            targets = [...targets, nodeIndex + 1]
        return targets
    if nodeIndex + 1 < end:
        return [nodeIndex + 1]
    return []

fn propertyFunctionReachable(state: &CompilerState, functionIndex: int) -> IntTable:
    reachable: IntTable, mut = newIntTable()
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    end := start + count
    if count <= 0 || start < 0 || end > sequenceCount(state.hdfg.nodes):
        return reachable
    queue: [int], mut = [start]
    intTableSet(&mut reachable, start, 1)
    position: int, mut = 0
    while position < sequenceCount(queue):
        nodeIndex := queue[position]
        position += 1
        for target in propertyControlTargets(state, start, end, nodeIndex):
            if intTableGet(&reachable, target) == none:
                intTableSet(&mut reachable, target, 1)
                queue = [...queue, target]
    return reachable

fn propertyCallNodeOfOutcome(state: &CompilerState, outcomeVariable: int) -> int:
    producer := match intTableGet(&state.hdfgDerived.varProducers, outcomeVariable):
        | none => return -1
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return -1
    if state.hdfg.nodes[producer].operation != IROp::Call:
        return -1
    return producer

fn propertyCallResultCalleesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, variable: int) -> [int]:
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => return []
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return []
    node := state.hdfg.nodes[producer]
    if node.operation != IROp::LoadField && nodeIsPayloadAccess(node) == false:
        return []
    outcomeVariable := match node.operand1:
        | none => -1
        | found => found
    if outcomeVariable < 0:
        return []
    callNode := propertyCallNodeOfOutcome(state, outcomeVariable)
    if callNode < 0:
        return []
    return propertyCallCalleeFunctionsOf(cache, state, callNode)

fn propertyFunctionCallSccOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, functionIndex: int) -> IntTable:
    foundIndex := match mutableIntMapGet(&cache.sccCache, functionIndex):
        | none => -1
        | found => found
    if foundIndex >= 0:
        return cache.sccValues[foundIndex]
    result := propertyFunctionCallSccOfCore(state, graph, functionIndex)
    resultIndex := sequenceCount(cache.sccValues)
    cache.sccValues = [...cache.sccValues, result]
    mutableIntMapPut(&mut cache.sccCache, functionIndex, resultIndex)
    return result

fn propertyFunctionCallSccOfCore(state: &CompilerState, graph: &GraphFacts, functionIndex: int) -> IntTable:
    functionCount := sequenceCount(state.types.preGraph.functions)
    forward: IntTable, mut = newIntTable()
    intTableSet(&mut forward, functionIndex, 1)
    queue: [int], mut = [functionIndex]
    cursor: int, mut = 0
    while cursor < sequenceCount(queue):
        current := queue[cursor]
        cursor += 1
        for edge in graph.graphCallEdges:
            if edge.caller != current:
                next
            callee := match edge.callee:
                | none => -1
                | found => found
            if callee >= 0 && callee < functionCount && intTableGet(&forward, callee) == none:
                intTableSet(&mut forward, callee, 1)
                queue = [...queue, callee]
    backward: IntTable, mut = newIntTable()
    intTableSet(&mut backward, functionIndex, 1)
    reverseQueue: [int], mut = [functionIndex]
    reverseCursor: int, mut = 0
    while reverseCursor < sequenceCount(reverseQueue):
        current := reverseQueue[reverseCursor]
        reverseCursor += 1
        for edge in graph.graphCallEdges:
            callee := match edge.callee:
                | none => -1
                | found => found
            if callee != current || edge.caller < 0 || edge.caller >= functionCount:
                next
            if intTableGet(&backward, edge.caller) == none:
                intTableSet(&mut backward, edge.caller, 1)
                reverseQueue = [...reverseQueue, edge.caller]
    scc: IntTable, mut = newIntTable()
    for index in 0..functionCount:
        if intTableGet(&forward, index) != none && intTableGet(&backward, index) != none:
            intTableSet(&mut scc, index, 1)
    return scc

fn propertyFunctionReturnBasePointeesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, functionIndex: int, stable: &IntTable, depth: int, excluded: &IntTable) -> <targets: [int], complete: bool>:
    if depth > 32:
        return <targets: [], complete: false>
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return <targets: [], complete: false>
    if state.types.preGraph.functions[functionIndex].bodiless:
        return <targets: [], complete: false>
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    targets: [int], mut = []
    foundReturn: bool, mut = false
    reachable := propertyFunctionReachable(state, functionIndex)
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        node := state.hdfg.nodes[position]
        if node.operation == IROp::Return && intTableGet(&reachable, position) != none:
            auxiliary := match node.auxiliary:
                | none => 0
                | found => found
            if auxiliary == 0:
                foundReturn = true
                outcomeVariable := match node.operand1:
                    | none => -1
                    | found => found
                producer := match intTableGet(&state.hdfgDerived.varProducers, outcomeVariable):
                    | none => -1
                    | found => found
                if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
                    return <targets: [], complete: false>
                outcomeNode := state.hdfg.nodes[producer]
                if outcomeNode.operation != IROp::MakeOutcome:
                    return <targets: [], complete: false>
                tag := match outcomeNode.operand1:
                    | none => -1
                    | found => found
                if tag != 0:
                    return <targets: [], complete: false>
                payload := match outcomeNode.operand2:
                    | none => -1
                    | found => found
                if payload < 0:
                    return <targets: [], complete: false>
                recursiveCallees := propertyCallResultCalleesOf(cache, state, payload)
                recursiveOnly := sequenceCount(recursiveCallees) > 0
                for recursiveCallee in recursiveCallees:
                    if intTableGet(excluded, recursiveCallee) == none:
                        recursiveOnly = false
                if recursiveOnly:
                    next
                part := propertyPointerPointeesOf(cache, state, graph, payload, stable, depth + 1, excluded)
                if sequenceCount(part) == 0:
                    return <targets: [], complete: false>
                for target in part:
                    if containsInt(targets, target) == false:
                        targets = [...targets, target]
    if foundReturn == false:
        return <targets: [], complete: false>
    return <targets: targets, complete: true>

fn propertyFunctionReturnPointeesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, functionIndex: int, stable: &IntTable, depth: int) -> [int]:
    foundIndex := match mutableIntMapGet(&cache.returnCache, functionIndex):
        | none => -1
        | found => found
    if foundIndex >= 0:
        return cache.returnValues[foundIndex]
    if mutableIntMapHas(&cache.returnInProgress, functionIndex):
        return []
    mutableIntMapPut(&mut cache.returnInProgress, functionIndex, 1)
    result := propertyFunctionReturnPointeesOfCore(cache, state, graph, functionIndex, stable, depth)
    resultIndex := sequenceCount(cache.returnValues)
    cache.returnValues = [...cache.returnValues, result]
    mutableIntMapPut(&mut cache.returnCache, functionIndex, resultIndex)
    mutableIntMapRemove(&cache.returnInProgress, functionIndex)
    return result

fn propertyFunctionReturnPointeesOfCore(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, functionIndex: int, stable: &IntTable, depth: int) -> [int]:
    if depth > 32 || functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return []
    if state.types.preGraph.functions[functionIndex].bodiless:
        return []
    scc := propertyFunctionCallSccOf(cache, state, graph, functionIndex)
    targets: [int], mut = []
    for member in 0..sequenceCount(state.types.preGraph.functions):
        if intTableGet(&scc, member) != none:
            base := propertyFunctionReturnBasePointeesOf(cache, state, graph, member, stable, depth, &scc)
            if base.complete == false:
                return []
            for target in base.targets:
                if containsInt(targets, target) == false:
                    targets = [...targets, target]
    return targets

fn propertyPointerWithStores(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, variable: int, base: [int], stable: &IntTable, depth: int, excluded: &IntTable) -> [int]:
    if sequenceCount(base) == 0:
        return []
    stores: [int], mut = []
    for candidateIndex in cache.storeNodes:
        node := state.hdfg.nodes[candidateIndex]
        target := match node.operand1:
            | none => -1
            | found => found
        if target == variable:
            value := match node.operand2:
                | none => -1
                | found => found
            if value < 0:
                return []
            stores = [...stores, value]
    if sequenceCount(stores) == 0:
        return base
    targets: [int], mut = base
    for value in stores:
        part := propertyPointerPointeesOf(cache, state, graph, value, stable, depth + 1, excluded)
        if sequenceCount(part) == 0:
            return []
        for target in part:
            if containsInt(targets, target) == false:
                targets = [...targets, target]
    return targets

// A direct reference yields a points-to target only when that target is a
// parameter, global, or uniquely-bound local. A Phi of references contributes
// the union of its incoming sets only when every incoming value has a complete
// non-empty set; otherwise the result stays unknown. Temporaries from
// array/field/call expressions are not proven storage.
fn propertyRefTargetVariablesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, variable: int, depth: int) -> <variables: [int], complete: bool>:
    if depth > 32:
        return <variables: [], complete: false>
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => -1
        | found => found
    if producer < 0:
        location := propertyParameterLocationOf(state, variable)
        if location.functionIndex < 0 || location.position < 0:
            return <variables: [], complete: false>
        if labelsMakePublic(state, state.types.preGraph.functions[location.functionIndex].labels):
            return <variables: [], complete: false>
        parameters := state.hdfg.functionParameters[location.functionIndex]
        if location.position >= sequenceCount(parameters):
            return <variables: [], complete: false>
        variables: [int], mut = []
        complete: bool, mut = true
        callSites: int, mut = 0
        for callIndex in cache.callNodes:
            if state.hdfg.nodes[callIndex].operation == IROp::Call && sequenceCount(state.hdfg.nodeArguments[callIndex]) > location.position:
                arguments := state.hdfg.nodeArguments[callIndex]
                if sequenceCount(arguments) > location.position:
                    callees := propertyCallCalleeFunctionsOf(cache, state, callIndex)
                    if containsInt(callees, location.functionIndex):
                        callSites += 1
                        part := propertyRefTargetVariablesOf(cache, state, arguments[location.position], depth + 1)
                        if part.complete == false || sequenceCount(part.variables) == 0:
                            complete = false
                        else:
                            for target in part.variables:
                                if containsInt(variables, target) == false:
                                    variables = [...variables, target]
                    else if sequenceCount(callees) == 0:
                        complete = false
        if callSites == 0:
            return <variables: [], complete: false>
        return <variables: variables, complete: complete>
    if producer >= sequenceCount(state.hdfg.nodes):
        return <variables: [], complete: false>
    node := state.hdfg.nodes[producer]
    if propertyNodeIsReference(node):
        target := match node.operand1:
            | none => -1
            | found => found
        if target < 0:
            return <variables: [], complete: false>
        return <variables: [target], complete: true>
    if node.operation == IROp::Phi:
        variables: [int], mut = []
        complete: bool, mut = true
        foundSource: bool, mut = false
        for source in state.hdfg.nodes:
            for edge in source.edges:
                if edge.toNode != producer || edge.kind != DFEdgeKind::Data:
                    next
                foundSource = true
                sourceVariable := match source.destinationVariable:
                    | none => -1
                    | found => found
                if sourceVariable < 0:
                    complete = false
                else:
                    part := propertyRefTargetVariablesOf(cache, state, sourceVariable, depth + 1)
                    if part.complete == false:
                        complete = false
                    for candidate in part.variables:
                        if containsInt(variables, candidate) == false:
                            variables = [...variables, candidate]
        if foundSource == false:
            return <variables: [], complete: false>
        return <variables: variables, complete: complete>
    variables: [int], mut = []
    complete: bool, mut = true
    foundStore: bool, mut = false
    for candidateIndex in cache.storeNodes:
        candidate := state.hdfg.nodes[candidateIndex]
        targetVariable := match candidate.operand1:
            | none => -1
            | found => found
        if targetVariable != variable:
            next
        foundStore = true
        valueVariable := match candidate.operand2:
            | none => -1
            | found => found
        if valueVariable < 0:
            complete = false
        else:
            part := propertyRefTargetVariablesOf(cache, state, valueVariable, depth + 1)
            if part.complete == false:
                complete = false
            for target in part.variables:
                if containsInt(variables, target) == false:
                    variables = [...variables, target]
    if foundStore == false:
        return <variables: [], complete: false>
    return <variables: variables, complete: complete>

fn propertyFunctionReturnRecordAliasesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, functionIndex: int, depth: int) -> <variables: [int], complete: bool>:
    if depth > 32 || functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return <variables: [], complete: false>
    if state.types.preGraph.functions[functionIndex].bodiless:
        return <variables: [], complete: false>
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    reachable := propertyFunctionReachable(state, functionIndex)
    variables: [int], mut = []
    complete: bool, mut = true
    foundReturn: bool, mut = false
    end := start + count
    for position in start..end:
        if position >= sequenceCount(state.hdfg.nodes):
            break
        node := state.hdfg.nodes[position]
        if node.operation == IROp::Return && intTableGet(&reachable, position) != none:
            auxiliary := match node.auxiliary:
                | none => 0
                | found => found
            if auxiliary == 0:
                foundReturn = true
                outcomeVariable := match node.operand1:
                    | none => -1
                    | found => found
                producer := match intTableGet(&state.hdfgDerived.varProducers, outcomeVariable):
                    | none => -1
                    | found => found
                if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
                    return <variables: [], complete: false>
                outcomeNode := state.hdfg.nodes[producer]
                if outcomeNode.operation != IROp::MakeOutcome:
                    return <variables: [], complete: false>
                tag := match outcomeNode.operand1:
                    | none => -1
                    | found => found
                if tag != 0:
                    return <variables: [], complete: false>
                payload := match outcomeNode.operand2:
                    | none => -1
                    | found => found
                if payload < 0:
                    return <variables: [], complete: false>
                part := propertyRecordAliasVariablesOf(cache, state, payload, depth + 1)
                if part.complete == false || sequenceCount(part.variables) == 0:
                    complete = false
                else:
                    for target in part.variables:
                        if containsInt(variables, target) == false:
                            variables = [...variables, target]
    if foundReturn == false:
        return <variables: [], complete: false>
    return <variables: variables, complete: complete>

fn propertyRecordAliasVariablesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, variable: int, depth: int) -> <variables: [int], complete: bool>:
    foundIndex := match mutableIntMapGet(&cache.aliasCache, variable):
        | none => -1
        | found => found
    if foundIndex >= 0:
        return cache.aliasValues[foundIndex]
    if mutableIntMapHas(&cache.aliasInProgress, variable):
        return <variables: [], complete: false>
    mutableIntMapPut(&mut cache.aliasInProgress, variable, 1)
    result := propertyRecordAliasVariablesOfCore(cache, state, variable, depth)
    resultIndex := sequenceCount(cache.aliasValues)
    cache.aliasValues = [...cache.aliasValues, result]
    mutableIntMapPut(&mut cache.aliasCache, variable, resultIndex)
    mutableIntMapRemove(&cache.aliasInProgress, variable)
    return result

fn propertyRecordAliasVariablesOfCore(cache: &mut PointerAnalysisCache, state: &CompilerState, variable: int, depth: int) -> <variables: [int], complete: bool>:
    if depth > 32:
        return <variables: [], complete: false>
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => return <variables: [variable], complete: true>
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return <variables: [], complete: false>
    node := state.hdfg.nodes[producer]
    if node.operation == IROp::LoadField || nodeIsPayloadAccess(node):
        parentObject := match node.operand1:
            | none => -1
            | found => found
        parentField: int, mut = -1
        if nodeIsPayloadAccess(node) == false:
            parentField = match node.auxiliary:
                | none => -1
                | found => found
        if parentObject < 0 || (parentField < 0 && nodeIsPayloadAccess(node) == false):
            return <variables: [], complete: false>
        parentAliases: <variables: [int], complete: bool> = <variables: [], complete: false>
        outcomeCall := propertyCallNodeOfOutcome(state, parentObject)
        if outcomeCall >= 0:
            callees := propertyCallCalleeFunctionsOf(cache, state, outcomeCall)
            if sequenceCount(callees) > 0:
                aliasVariables: [int], mut = []
                aliasComplete: bool, mut = true
                for callee in callees:
                    part := propertyFunctionReturnRecordAliasesOf(cache, state, callee, depth + 1)
                    if part.complete == false || sequenceCount(part.variables) == 0:
                        aliasComplete = false
                    else:
                        for target in part.variables:
                            if containsInt(aliasVariables, target) == false:
                                aliasVariables = [...aliasVariables, target]
                parentAliases = <variables: aliasVariables, complete: aliasComplete>
        if parentAliases.complete == false:
            parentAliases = propertyRecordAliasVariablesOf(cache, state, parentObject, depth + 1)
        if parentAliases.complete == false:
            return <variables: [], complete: false>
        variables: [int], mut = []
        foundStore := false
        for alias in parentAliases.variables:
            for candidateIndex in pointerStoreFieldNodes(cache, alias, parentField):
                candidate := state.hdfg.nodes[candidateIndex]
                foundStore = true
                valueVariable := match candidate.operand2:
                    | none => -1
                    | found => found
                if valueVariable >= 0 && containsInt(variables, valueVariable) == false:
                    variables = [...variables, valueVariable]
        if foundStore == false:
            location := propertyParameterLocationOf(state, parentObject)
            if location.functionIndex >= 0 && location.position >= 0:
                publicFunction := labelsMakePublic(state, state.types.preGraph.functions[location.functionIndex].labels)
                hasUnknownCall := false
                for edge in state.hdfg.graphCallEdges:
                    if edge.dynamic || edge.callee == none:
                        if edge.caller != location.functionIndex && propertyDynamicCallMaySupply(state, edge, location.position):
                            hasUnknownCall = true
                callers := propertyStaticCallersOf(state.hdfg.graphCallEdges, location.functionIndex)
                if containsInt(callers, location.functionIndex):
                    hasUnknownCall = true
                if publicFunction == false && hasUnknownCall == false:
                    for callerIndex in callers:
                        if callerIndex < 0 || callerIndex >= sequenceCount(state.hdfg.dataflowFunctionStarts):
                            next
                        callerStart := state.hdfg.dataflowFunctionStarts[callerIndex]
                        callerCount := match callerIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
                            | true => state.hdfg.dataflowFunctionCounts[callerIndex]
                            | false => 0
                        callerEnd := callerStart + callerCount
                        for callIndex in callerStart..callerEnd:
                            if callIndex >= sequenceCount(state.hdfg.nodes):
                                break
                            if state.hdfg.nodes[callIndex].operation == IROp::Call && sequenceCount(state.hdfg.nodeArguments[callIndex]) > location.position:
                                callees := propertyCallCalleeFunctionsOf(cache, state, callIndex)
                                if containsInt(callees, location.functionIndex):
                                    arguments := state.hdfg.nodeArguments[callIndex]
                                    if location.position < sequenceCount(arguments):
                                        argumentVariable := arguments[location.position]
                                        for candidateIndex in pointerStoreFieldNodes(cache, argumentVariable, parentField):
                                            candidate := state.hdfg.nodes[candidateIndex]
                                            foundStore = true
                                            valueVariable := match candidate.operand2:
                                                | none => -1
                                                | found => found
                                            if valueVariable >= 0 && containsInt(variables, valueVariable) == false:
                                                variables = [...variables, valueVariable]
        if foundStore == false:
            return <variables: [], complete: false>
        return <variables: variables, complete: true>
    if node.operation == IROp::LoadIndex || node.operation == IROp::LoadIndexVar:
        indexObject := match node.operand1:
            | none => -1
            | found => found
        if indexObject < 0:
            return <variables: [], complete: false>
        objectProducer := match intTableGet(&state.hdfgDerived.varProducers, indexObject):
            | none => -1
            | found => found
        if objectProducer < 0 || objectProducer >= sequenceCount(state.hdfg.nodes):
            return <variables: [], complete: false>
        objectNode := state.hdfg.nodes[objectProducer]
        if objectNode.operation != IROp::LoadField:
            return <variables: [], complete: false>
        container := match objectNode.operand1:
            | none => -1
            | found => found
        dataField := match objectNode.auxiliary:
            | none => -1
            | found => found
        if container < 0 || propertyFieldIsSequenceData(state, dataField) == false:
            return <variables: [], complete: false>
        containerAliases := propertyRecordAliasVariablesOf(cache, state, container, depth + 1)
        if containerAliases.complete == false:
            return <variables: [], complete: false>
        dataVariables: [int], mut = []
        for alias in containerAliases.variables:
            for candidateIndex in pointerStoreFieldNodes(cache, alias, dataField):
                candidate := state.hdfg.nodes[candidateIndex]
                dataVariable := match candidate.operand2:
                    | none => -1
                    | found => found
                if dataVariable >= 0 && containsInt(dataVariables, dataVariable) == false:
                    dataVariables = [...dataVariables, dataVariable]
        if sequenceCount(dataVariables) == 0:
            location := propertyParameterLocationOf(state, container)
            if location.functionIndex >= 0 && location.position >= 0:
                publicFunction := labelsMakePublic(state, state.types.preGraph.functions[location.functionIndex].labels)
                hasUnknownCall := false
                for edge in state.hdfg.graphCallEdges:
                    if edge.dynamic || edge.callee == none:
                        if edge.caller != location.functionIndex && propertyDynamicCallMaySupply(state, edge, location.position):
                            hasUnknownCall = true
                callers := propertyStaticCallersOf(state.hdfg.graphCallEdges, location.functionIndex)
                if containsInt(callers, location.functionIndex):
                    hasUnknownCall = true
                if publicFunction == false && hasUnknownCall == false:
                    for callerIndex in callers:
                        if callerIndex < 0 || callerIndex >= sequenceCount(state.hdfg.dataflowFunctionStarts):
                            next
                        callerStart := state.hdfg.dataflowFunctionStarts[callerIndex]
                        callerCount := match callerIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
                            | true => state.hdfg.dataflowFunctionCounts[callerIndex]
                            | false => 0
                        callerEnd := callerStart + callerCount
                        for callIndex in callerStart..callerEnd:
                            if callIndex >= sequenceCount(state.hdfg.nodes):
                                break
                            if state.hdfg.nodes[callIndex].operation == IROp::Call && sequenceCount(state.hdfg.nodeArguments[callIndex]) > location.position:
                                callees := propertyCallCalleeFunctionsOf(cache, state, callIndex)
                                if containsInt(callees, location.functionIndex):
                                    arguments := state.hdfg.nodeArguments[callIndex]
                                    if location.position < sequenceCount(arguments):
                                        argumentVariable := arguments[location.position]
                                        for candidateIndex in pointerStoreFieldNodes(cache, argumentVariable, dataField):
                                            candidate := state.hdfg.nodes[candidateIndex]
                                            dataVariable := match candidate.operand2:
                                                | none => -1
                                                | found => found
                                            if dataVariable >= 0 && containsInt(dataVariables, dataVariable) == false:
                                                dataVariables = [...dataVariables, dataVariable]
        variables: [int], mut = []
        foundStore := false
        for dataVariable in dataVariables:
            for candidateIndex in cache.storeIndexNodes:
                candidate := state.hdfg.nodes[candidateIndex]
                candidateObject := match candidate.operand1:
                    | none => -1
                    | found => found
                if candidateObject != dataVariable:
                    next
                foundStore = true
                valueVariable := match candidate.operand3:
                    | none => -1
                    | found => found
                if valueVariable >= 0 && containsInt(variables, valueVariable) == false:
                    variables = [...variables, valueVariable]
        if foundStore == false:
            return <variables: [], complete: false>
        return <variables: variables, complete: true>
    if propertyNodeIsDereference(node):
        pointerVariable := match node.operand1:
            | none => -1
            | found => found
        if pointerVariable < 0:
            return <variables: [], complete: false>
        return propertyRefTargetVariablesOf(cache, state, pointerVariable, depth + 1)
    if node.operation == IROp::Phi:
        variables: [int], mut = []
        complete: bool, mut = true
        foundSource: bool, mut = false
        for source in state.hdfg.nodes:
            for edge in source.edges:
                if edge.toNode != producer || edge.kind != DFEdgeKind::Data:
                    next
                foundSource = true
                sourceVariable := match source.destinationVariable:
                    | none => -1
                    | found => found
                if sourceVariable < 0:
                    complete = false
                else:
                    part := propertyRecordAliasVariablesOf(cache, state, sourceVariable, depth + 1)
                    if part.complete == false:
                        complete = false
                    for candidate in part.variables:
                        if containsInt(variables, candidate) == false:
                            variables = [...variables, candidate]
        if foundSource == false:
            return <variables: [], complete: false>
        return <variables: variables, complete: complete>
    return <variables: [variable], complete: true>

fn propertyPointerPointeesOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, variable: int, stable: &IntTable, depth: int, excluded: &IntTable) -> [int]:
    cacheable := intTableCount(excluded) == 0 && depth <= 32
    if cacheable:
        foundIndex := match mutableIntMapGet(&cache.pointerPointeeCache, variable):
            | none => -1
            | found => found
        if foundIndex >= 0:
            return cache.pointerPointeeValues[foundIndex]
        if mutableIntMapHas(&cache.pointerPointeeInProgress, variable):
            return []
        mutableIntMapPut(&mut cache.pointerPointeeInProgress, variable, 1)
    result := propertyPointerPointeesOfCore(cache, state, graph, variable, stable, depth, excluded)
    if cacheable:
        resultIndex := sequenceCount(cache.pointerPointeeValues)
        cache.pointerPointeeValues = [...cache.pointerPointeeValues, result]
        mutableIntMapPut(&mut cache.pointerPointeeCache, variable, resultIndex)
        mutableIntMapRemove(&cache.pointerPointeeInProgress, variable)
    return result

fn propertyPointerPointeesOfCore(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, variable: int, stable: &IntTable, depth: int, excluded: &IntTable) -> [int]:
    if depth > 32:
        return []
    location := propertyParameterLocationOf(state, variable)
    if location.functionIndex >= 0:
        base := propertyPointerParameterPointeesOf(cache, state, graph, location.functionIndex, location.position, stable, depth, excluded)
        return propertyPointerWithStores(cache, state, graph, variable, base, stable, depth, excluded)
    match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => return []
        | producer =>
            if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
                node := state.hdfg.nodes[producer]
                if node.operation == IROp::Call:
                    callees := propertyCallCalleeFunctionsOf(cache, state, producer)
                    if sequenceCount(callees) == 0:
                        return []
                    targets: [int], mut = []
                    for callee in callees:
                        part := propertyFunctionReturnPointeesOf(cache, state, graph, callee, stable, depth + 1)
                        if sequenceCount(part) == 0:
                            return []
                        for target in part:
                            if containsInt(targets, target) == false:
                                targets = [...targets, target]
                    return propertyPointerWithStores(cache, state, graph, variable, targets, stable, depth, excluded)
                if propertyNodeIsReference(node):
                    base := match node.operand1:
                        | none => []
                        | target =>
                            if propertyTargetIsStable(stable, target):
                                [target]
                            else:
                                []
                    return propertyPointerWithStores(cache, state, graph, variable, base, stable, depth, excluded)
                if node.operation == IROp::LoadField || nodeIsPayloadAccess(node):
                    outcomeVariable := match node.operand1:
                        | none => -1
                        | found => found
                    callNode := propertyCallNodeOfOutcome(state, outcomeVariable)
                    if callNode >= 0:
                        callees := propertyCallCalleeFunctionsOf(cache, state, callNode)
                        if sequenceCount(callees) > 0:
                            base: [int], mut = []
                            unknown := false
                            for callee in callees:
                                if intTableGet(excluded, callee) != none:
                                    next
                                part := propertyFunctionReturnPointeesOf(cache, state, graph, callee, stable, depth + 1)
                                if sequenceCount(part) == 0:
                                    unknown = true
                                else:
                                    for target in part:
                                        if containsInt(base, target) == false:
                                            base = [...base, target]
                            if unknown:
                                return propertyPointerWithStores(cache, state, graph, variable, [], stable, depth, excluded)
                            return propertyPointerWithStores(cache, state, graph, variable, base, stable, depth, excluded)
                    fieldName: int, mut = -1
                    if nodeIsPayloadAccess(node) == false:
                        fieldName = match node.auxiliary:
                            | none => -1
                            | found => found
                    fieldObject := match node.operand1:
                        | none => -1
                        | found => found
                    if fieldName >= 0 && fieldObject >= 0:
                        fieldTargets: [int], mut = []
                        fieldStores: int, mut = 0
                        unknownField := false
                        for candidateIndex in pointerStoreFieldNodes(cache, fieldObject, fieldName):
                            candidate := state.hdfg.nodes[candidateIndex]
                            fieldStores += 1
                            valueVariable := match candidate.operand2:
                                | none => -1
                                | found => found
                            if valueVariable < 0:
                                unknownField = true
                            else:
                                part := propertyPointerPointeesOf(cache, state, graph, valueVariable, stable, depth + 1, excluded)
                                if sequenceCount(part) == 0:
                                    unknownField = true
                                else:
                                    for target in part:
                                        if containsInt(fieldTargets, target) == false:
                                            fieldTargets = [...fieldTargets, target]
                        if fieldStores > 0:
                            if unknownField:
                                return propertyPointerWithStores(cache, state, graph, variable, [], stable, depth, excluded)
                            return propertyPointerWithStores(cache, state, graph, variable, fieldTargets, stable, depth, excluded)
                        if fieldStores == 0:
                            aliases := propertyRecordAliasVariablesOf(cache, state, fieldObject, 0)
                            if aliases.complete && sequenceCount(aliases.variables) > 0:
                                for alias in aliases.variables:
                                    for candidateIndex in pointerStoreFieldNodes(cache, alias, fieldName):
                                        candidate := state.hdfg.nodes[candidateIndex]
                                        fieldStores += 1
                                        valueVariable := match candidate.operand2:
                                            | none => -1
                                            | found => found
                                        if valueVariable < 0:
                                            unknownField = true
                                        else:
                                            part := propertyPointerPointeesOf(cache, state, graph, valueVariable, stable, depth + 1, excluded)
                                            if sequenceCount(part) == 0:
                                                unknownField = true
                                            else:
                                                for target in part:
                                                    if containsInt(fieldTargets, target) == false:
                                                        fieldTargets = [...fieldTargets, target]
                            if fieldStores > 0:
                                if unknownField:
                                    return propertyPointerWithStores(cache, state, graph, variable, [], stable, depth, excluded)
                                return propertyPointerWithStores(cache, state, graph, variable, fieldTargets, stable, depth, excluded)
                        if fieldStores == 0:
                            location := propertyParameterLocationOf(state, fieldObject)
                            if location.functionIndex >= 0 && location.position >= 0:
                                hasUnknownCall := false
                                for edge in graph.graphCallEdges:
                                    if edge.dynamic || edge.callee == none:
                                        if propertyDynamicCallMaySupply(state, edge, location.position):
                                            hasUnknownCall = true
                                parameters := state.hdfg.functionParameters[location.functionIndex]
                                publicFunction := labelsMakePublic(state, state.types.preGraph.functions[location.functionIndex].labels)
                                if hasUnknownCall == false && publicFunction == false && location.position < sequenceCount(parameters):
                                    callSites: int, mut = 0
                                    parameterStores: int, mut = 0
                                    for callIndex in cache.callNodes:
                                        if state.hdfg.nodes[callIndex].operation == IROp::Call && sequenceCount(state.hdfg.nodeArguments[callIndex]) > location.position:
                                            callees := propertyCallCalleeFunctionsOf(cache, state, callIndex)
                                            if containsInt(callees, location.functionIndex):
                                                callSites += 1
                                                arguments := state.hdfg.nodeArguments[callIndex]
                                                if location.position >= sequenceCount(arguments):
                                                    unknownField = true
                                                else:
                                                    argumentVariable := arguments[location.position]
                                                    for candidateIndex in pointerStoreFieldNodes(cache, argumentVariable, fieldName):
                                                        candidate := state.hdfg.nodes[candidateIndex]
                                                        parameterStores += 1
                                                        valueVariable := match candidate.operand2:
                                                            | none => -1
                                                            | found => found
                                                        if valueVariable < 0:
                                                            unknownField = true
                                                        else:
                                                            part := propertyPointerPointeesOf(cache, state, graph, valueVariable, stable, depth + 1, excluded)
                                                            if sequenceCount(part) == 0:
                                                                unknownField = true
                                                            else:
                                                                for target in part:
                                                                    if containsInt(fieldTargets, target) == false:
                                                                        fieldTargets = [...fieldTargets, target]
                                    if callSites > 0 && parameterStores > 0:
                                        if unknownField:
                                            return propertyPointerWithStores(cache, state, graph, variable, [], stable, depth, excluded)
                                        return propertyPointerWithStores(cache, state, graph, variable, fieldTargets, stable, depth, excluded)
                if node.operation == IROp::LoadIndex || node.operation == IROp::LoadIndexVar:
                    indexObject := match node.operand1:
                        | none => -1
                        | found => found
                    dataVariables: [int], mut = []
                    sequenceContainer: int, mut = -1
                    sequenceDataField: int, mut = -1
                    if indexObject >= 0:
                        objectProducer := match intTableGet(&state.hdfgDerived.varProducers, indexObject):
                            | none => -1
                            | found => found
                        if objectProducer >= 0 && objectProducer < sequenceCount(state.hdfg.nodes):
                            objectNode := state.hdfg.nodes[objectProducer]
                            if objectNode.operation == IROp::LoadField:
                                sequenceContainer = match objectNode.operand1:
                                    | none => -1
                                    | found => found
                                sequenceDataField = match objectNode.auxiliary:
                                    | none => -1
                                    | found => found
                                if sequenceContainer >= 0 && propertyFieldIsSequenceData(state, sequenceDataField):
                                    containerAliases := propertyRecordAliasVariablesOf(cache, state, sequenceContainer, 0)
                                    if containerAliases.complete:
                                        for alias in containerAliases.variables:
                                            for candidateIndex in pointerStoreFieldNodes(cache, alias, sequenceDataField):
                                                candidate := state.hdfg.nodes[candidateIndex]
                                                dataVariable := match candidate.operand2:
                                                    | none => -1
                                                    | found => found
                                                if dataVariable >= 0 && containsInt(dataVariables, dataVariable) == false:
                                                    dataVariables = [...dataVariables, dataVariable]
                    if sequenceCount(dataVariables) == 0 && sequenceContainer >= 0 && propertyFieldIsSequenceData(state, sequenceDataField):
                        location := propertyParameterLocationOf(state, sequenceContainer)
                        if location.functionIndex >= 0 && location.position >= 0:
                            hasUnknownCall := false
                            for edge in graph.graphCallEdges:
                                if edge.dynamic || edge.callee == none:
                                    if propertyDynamicCallMaySupply(state, edge, location.position):
                                        hasUnknownCall = true
                            parameters := state.hdfg.functionParameters[location.functionIndex]
                            publicFunction := labelsMakePublic(state, state.types.preGraph.functions[location.functionIndex].labels)
                            if hasUnknownCall == false && publicFunction == false && location.position < sequenceCount(parameters):
                                callArgumentUnknown := false
                                for callIndex in cache.callNodes:
                                    if state.hdfg.nodes[callIndex].operation == IROp::Call && sequenceCount(state.hdfg.nodeArguments[callIndex]) > location.position:
                                        callees := propertyCallCalleeFunctionsOf(cache, state, callIndex)
                                        if containsInt(callees, location.functionIndex):
                                            arguments := state.hdfg.nodeArguments[callIndex]
                                            if location.position >= sequenceCount(arguments):
                                                callArgumentUnknown = true
                                            else:
                                                argumentVariable := arguments[location.position]
                                                storeCount := 0
                                                for candidateIndex in pointerStoreFieldNodes(cache, argumentVariable, sequenceDataField):
                                                    candidate := state.hdfg.nodes[candidateIndex]
                                                    storeCount += 1
                                                    dataVariable := match candidate.operand2:
                                                        | none => -1
                                                        | found => found
                                                    if dataVariable >= 0 && containsInt(dataVariables, dataVariable) == false:
                                                        dataVariables = [...dataVariables, dataVariable]
                                                if storeCount == 0:
                                                    callArgumentUnknown = true
                                if callArgumentUnknown:
                                    dataVariables = []
                    if sequenceCount(dataVariables) > 0:
                        indexTargets: [int], mut = []
                        indexStores: int, mut = 0
                        unknownIndex := false
                        for candidateIndex in cache.storeIndexNodes:
                            candidate := state.hdfg.nodes[candidateIndex]
                            candidateObject := match candidate.operand1:
                                | none => -1
                                | found => found
                            if containsInt(dataVariables, candidateObject) == false:
                                next
                            indexStores += 1
                            valueVariable := match candidate.operand3:
                                | none => -1
                                | found => found
                            if valueVariable < 0:
                                unknownIndex = true
                            else:
                                part := propertyPointerPointeesOf(cache, state, graph, valueVariable, stable, depth + 1, excluded)
                                if sequenceCount(part) == 0:
                                    unknownIndex = true
                                else:
                                    for target in part:
                                        if containsInt(indexTargets, target) == false:
                                            indexTargets = [...indexTargets, target]
                        if indexStores > 0:
                            if unknownIndex:
                                return propertyPointerWithStores(cache, state, graph, variable, [], stable, depth, excluded)
                            return propertyPointerWithStores(cache, state, graph, variable, indexTargets, stable, depth, excluded)
                if propertyNodeIsDereference(node):
                    pointerVariable := match node.operand1:
                        | none => -1
                        | found => found
                    if pointerVariable < 0:
                        return []
                    pointees := propertyPointerPointeesOf(cache, state, graph, pointerVariable, stable, depth + 1, excluded)
                    if sequenceCount(pointees) == 0:
                        return []
                    targets: [int], mut = []
                    for pointee in pointees:
                        part := propertyPointerPointeesOf(cache, state, graph, pointee, stable, depth + 2, excluded)
                        if sequenceCount(part) == 0:
                            return []
                        for target in part:
                            if containsInt(targets, target) == false:
                                targets = [...targets, target]
                    return propertyPointerWithStores(cache, state, graph, variable, targets, stable, depth, excluded)
                if node.operation == IROp::Phi:
                    sources: [int], mut = []
                    for source in state.hdfg.nodes:
                        for edge in source.edges:
                            if edge.toNode != producer || edge.kind != DFEdgeKind::Data:
                                next
                            sourceVariable := match source.destinationVariable:
                                | none => -1
                                | found => found
                            if sourceVariable < 0:
                                return []
                            if containsInt(sources, sourceVariable) == false:
                                sources = [...sources, sourceVariable]
                    if sequenceCount(sources) == 0:
                        return []
                    targets: [int], mut = []
                    for sourceVariable in sources:
                        part := propertyPointerPointeesOf(cache, state, graph, sourceVariable, stable, depth + 1, excluded)
                        if sequenceCount(part) == 0:
                            return []
                        for target in part:
                            if containsInt(targets, target) == false:
                                targets = [...targets, target]
                    return propertyPointerWithStores(cache, state, graph, variable, targets, stable, depth, excluded)
            return []
    return []

fn propertyPointerSetsOverlap(left: [int], right: [int]) -> bool:
    for target in left:
        if containsInt(right, target):
            return true
    return false

fn propertyFunctionIndexForSymbol(state: &CompilerState, symbol: int) -> int:
    if symbol < 0 || symbol >= sequenceCount(state.bindings.symbols):
        return -1
    symbolSpan := match state.bindings.symbols[symbol].span:
        | none => return -1
        | found => found
    index: int, mut = 0
    for record in state.types.preGraph.functions:
        match record.span:
            | none => next
            | found =>
                if found.start.file == symbolSpan.start.file && found.start.line == symbolSpan.start.line && found.start.column == symbolSpan.start.column:
                    return index
        index += 1
    return -1

fn propertyPointerAliasFactsOf(state: &CompilerState, pointers: [PointerFact]) -> [PointerAliasFact]:
    facts: [PointerAliasFact], mut = []
    for left in 0..sequenceCount(pointers):
        leftPointer := pointers[left]
        if sequenceCount(leftPointer.pointsTo) > 0:
            for right in left + 1..sequenceCount(pointers):
                rightPointer := pointers[right]
                if sequenceCount(rightPointer.pointsTo) > 0:
                    if sequenceCount(leftPointer.pointsTo) == 1 && sequenceCount(rightPointer.pointsTo) == 1 && leftPointer.pointsTo[0] == rightPointer.pointsTo[0]:
                        facts = [...facts, <left: leftPointer.variable, right: rightPointer.variable, state: PropertyAliasState::MustAlias>]
                    else if propertyPointerSetsOverlap(leftPointer.pointsTo, rightPointer.pointsTo):
                        facts = [...facts, <left: leftPointer.variable, right: rightPointer.variable, state: PropertyAliasState::MayAlias>]
                    else:
                        facts = [...facts, <left: leftPointer.variable, right: rightPointer.variable, state: PropertyAliasState::Disjoint>]
    return facts

fn propertyPointerKindOfRow(kind: int) -> PropertyPointerKind:
    return match kind:
        | TYPE_ROW_REF => PropertyPointerKind::Reference
        | TYPE_ROW_PTR => PropertyPointerKind::Pointer
        | TYPE_ROW_SLICE => PropertyPointerKind::Slice
        | _ => PropertyPointerKind::Unknown

fn pointerStoreFieldKey(object: int, field: int) -> int:
    return object * 1000003 + field

fn pointerStoreFieldNodes(cache: &mut PointerAnalysisCache, object: int, field: int) -> [int]:
    key := pointerStoreFieldKey(object, field)
    match mutableIntMapGet(&cache.storeFieldIndex, key):
        | none => return []
        | found => return cache.storeFieldLists[found]

fn buildPointerStoreFieldIndex(cache: &mut PointerAnalysisCache, state: &CompilerState):
    cache.storeFieldIndex = mutableIntMap()
    cache.storeFieldLists = []
    cache.storeIndexNodes = []
    cache.storeNodes = []
    cache.callNodes = []
    nodeIndex: int, mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        nodeIndex += 1
        match node.operation:
            | IROp::StoreField =>
                object := match node.operand1:
                    | none => -1
                    | found => found
                field := match node.auxiliary:
                    | none => -1
                    | found => found
                if object >= 0 && field >= 0:
                    key := pointerStoreFieldKey(object, field)
                    listIndex := match mutableIntMapGet(&cache.storeFieldIndex, key):
                        | none => -1
                        | found => found
                    if listIndex < 0:
                        listIndex = sequenceCount(cache.storeFieldLists)
                        cache.storeFieldLists = [...cache.storeFieldLists, [nodeIndex - 1]]
                        mutableIntMapPut(&mut cache.storeFieldIndex, key, listIndex)
                    else:
                        entries := cache.storeFieldLists[listIndex]
                        cache.storeFieldLists = replaceItem(cache.storeFieldLists, listIndex, [...entries, nodeIndex - 1])
            | IROp::StoreIndex => cache.storeIndexNodes = [...cache.storeIndexNodes, nodeIndex - 1]
            | IROp::StoreIndexVar => cache.storeIndexNodes = [...cache.storeIndexNodes, nodeIndex - 1]
            | IROp::Store => cache.storeNodes = [...cache.storeNodes, nodeIndex - 1]
            | IROp::Call => cache.callNodes = [...cache.callNodes, nodeIndex - 1]
            | _ => next

fn propertyPointerFactsOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts) -> [PointerFact]:
    facts: [PointerFact], mut = []
    hdfg := state.hdfg
    emptyExcluded: IntTable, mut = newIntTable()
    stable := propertyStableTargetsOf(state)
    typeRows := state.types.preGraph.typeRows
    for variable in 0..hdfg.variableCount:
        variableTypeRow := match variable < sequenceCount(hdfg.variableTypes):
            | true => hdfg.variableTypes[variable]
            | false => none
        kind: PropertyPointerKind, mut = PropertyPointerKind::Unknown
        pointeeTypeRow: int?, mut = none
        match variableTypeRow:
            | none => kind = PropertyPointerKind::Unknown
            | row =>
                if row >= 0 && row < sequenceCount(typeRows):
                    typeRow := typeRows[row]
                    kind = propertyPointerKindOfRow(typeRow.kind)
                    if kind != PropertyPointerKind::Unknown:
                        pointeeTypeRow = typeRow.data
        pointsTo: [int], mut = []
        // Match exactly the node kinds the callee can produce pointees for,
        // including Unary nodes whose semanticOperator marks Ref/Deref.
        analyzePointees: bool, mut = false
        if kind != PropertyPointerKind::Unknown:
            analyzePointees = true
        else:
            match intTableGet(&state.hdfgDerived.varProducers, variable):
                | none =>
                    location := propertyParameterLocationOf(state, variable)
                    if location.functionIndex >= 0:
                        analyzePointees = true
                | producer =>
                    if producer >= 0 && producer < sequenceCount(hdfg.nodes):
                        producerNode := hdfg.nodes[producer]
                        analyzePointees = propertyNodeIsReference(producerNode) || propertyNodeIsDereference(producerNode)
                        if producerNode.operation == IROp::LoadField || producerNode.operation == IROp::LoadIndex || producerNode.operation == IROp::LoadIndexVar || producerNode.operation == IROp::Phi || producerNode.operation == IROp::Call:
                            analyzePointees = true
        if analyzePointees:
            pointsTo = propertyPointerPointeesOf(cache, state, graph, variable, &stable, 0, &emptyExcluded)
        if kind == PropertyPointerKind::Unknown:
            match intTableGet(&state.hdfgDerived.varProducers, variable):
                | none => kind = PropertyPointerKind::Unknown
                | producer =>
                    if producer >= 0 && producer < sequenceCount(hdfg.nodes) && propertyNodeIsReference(hdfg.nodes[producer]):
                        kind = PropertyPointerKind::Reference
                    else if sequenceCount(pointsTo) > 0:
                        kind = PropertyPointerKind::Reference
        if kind != PropertyPointerKind::Unknown:
            facts = [...facts, <
                variable: variable
                functionIndex: propertyPointerFunctionOf(state, variable)
                kind: kind
                pointeeTypeRow: pointeeTypeRow
                pointsTo: pointsTo
                aliasState: PropertyAliasState::Unknown
            >]
    return facts
