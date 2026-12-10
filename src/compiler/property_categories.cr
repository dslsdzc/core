// === property_categories.cr ===
// The remaining PropertyFacts categories. These are conservative facts: the
// static footprint, the pointer types visible in the type facts, and a
// determinism slot that stays Unknown until a rule set can justify a claim.

fn propertyNodeHasDestination(node: DFNode) -> bool:
    return match node.destinationVariable:
        | none => false
        | found => true

fn propertyRegionOwnedBy(hdfg: &Hdfg, subgraph: Subgraph, functionIndex: int) -> bool:
    owner := mappingRegionOwner(hdfg, subgraph.enter)
    return match owner:
        | none => false
        | found => found == functionIndex

fn propertyDirectNondeterministic(state: &CompilerState, functionIndex: int) -> bool:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    position: int, mut = start
    end := start + count
    while position < end && position < sequenceCount(state.hdfg.nodes):
        operation := state.hdfg.nodes[position].operation
        if operation == IROp::Spawn || operation == IROp::Await || operation == IROp::Yield || operation == IROp::HotpatchRoute:
            return true
        position += 1
    return false

fn propertyDirectUnknownDeterminism(state: &CompilerState, functionIndex: int) -> bool:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    position: int, mut = start
    end := start + count
    while position < end && position < sequenceCount(state.hdfg.nodes):
        operation := state.hdfg.nodes[position].operation
        if operation == IROp::CallExtern || operation == IROp::CallInd || operation == IROp::DynDispatch:
            return true
        position += 1
    return false

fn propertyFunctionCallNodeCount(state: &CompilerState, functionIndex: int) -> int:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    position: int, mut = start
    calls: int, mut = 0
    end := start + count
    while position < end && position < sequenceCount(state.hdfg.nodes):
        if state.hdfg.nodes[position].operation == IROp::Call:
            calls += 1
        position += 1
    return calls

fn propertyFunctionCallEdgeCount(graph: &GraphFacts, functionIndex: int) -> int:
    edges: int, mut = 0
    for edge in graph.graphCallEdges:
        if edge.caller == functionIndex:
            edges += 1
    return edges

fn propertyFunctionHasUnresolvedCall(state: &CompilerState, graph: &GraphFacts, functionIndex: int) -> bool:
    return propertyFunctionCallNodeCount(state, functionIndex) > propertyFunctionCallEdgeCount(graph, functionIndex)

fn propertyDeterminismStatusOf(state: &CompilerState, graph: &GraphFacts, statuses: [PropertyDeterminism], functionIndex: int) -> PropertyDeterminism:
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
    if nondeterministic:
        return PropertyDeterminism::Nondeterministic
    if unknown:
        return PropertyDeterminism::Unknown
    return PropertyDeterminism::Deterministic

fn propertyFunctionHasCyclicRegion(state: &CompilerState, graph: &GraphFacts, functionIndex: int) -> bool:
    for profile in graph.regionProfiles:
        match profile.ownerFunction:
            | found =>
                if found == functionIndex && profile.dependency == DependencyStructure::Cyclic:
                    return true
            | none => next
    return false

fn propertyDirectUnknownResource(state: &CompilerState, functionIndex: int) -> bool:
    start := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0
    count := match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0
    position: int, mut = start
    end := start + count
    while position < end && position < sequenceCount(state.hdfg.nodes):
        operation := state.hdfg.nodes[position].operation
        if operation == IROp::Spawn || operation == IROp::Await || operation == IROp::Yield || operation == IROp::HotpatchRoute:
            return true
        if operation == IROp::CallExtern || operation == IROp::CallInd || operation == IROp::DynDispatch:
            return true
        if operation == IROp::Alloc || operation == IROp::AllocStruct || operation == IROp::AllocArray || operation == IROp::AllocAt:
            return true
        if operation == IROp::ArenaNew || operation == IROp::ArenaReset || operation == IROp::ArenaClear:
            return true
        position += 1
    return false

fn propertyResourceBoundStatusOf(state: &CompilerState, graph: &GraphFacts, bounds: [PropertyResourceBound], functionIndex: int) -> PropertyResourceBound:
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
    if unknown:
        return PropertyResourceBound::Unknown
    return PropertyResourceBound::Bounded

fn propertyDeterminismFactsOf(state: &CompilerState, graph: &GraphFacts) -> [DeterminismFact]:
    functionCount := sequenceCount(state.types.preGraph.functions)
    statuses: [PropertyDeterminism], mut = []
    functionIndex: int, mut = 0
    while functionIndex < functionCount:
        statuses = [...statuses, PropertyDeterminism::Deterministic]
        functionIndex += 1
    changed: bool, mut = true
    round: int, mut = 0
    while changed && round < functionCount + 4:
        changed = false
        functionIndex = 0
        while functionIndex < functionCount:
            status := propertyDeterminismStatusOf(state, graph, statuses, functionIndex)
            if status != statuses[functionIndex]:
                statuses = replaceItem(statuses, functionIndex, status)
                changed = true
            functionIndex += 1
        round += 1
    facts: [DeterminismFact], mut = []
    functionIndex = 0
    while functionIndex < functionCount:
        facts = [...facts, <functionIndex: functionIndex, status: statuses[functionIndex]>]
        functionIndex += 1
    return facts

fn propertyResourceFactsOf(state: &CompilerState, graph: &GraphFacts) -> [ResourceFact]:
    facts: [ResourceFact], mut = []
    hdfg := state.hdfg
    functionCount := sequenceCount(state.types.preGraph.functions)
    bounds: [PropertyResourceBound], mut = []
    functionIndex: int, mut = 0
    while functionIndex < functionCount:
        bounds = [...bounds, PropertyResourceBound::Unknown]
        functionIndex += 1
    changed: bool, mut = true
    round: int, mut = 0
    while changed && round < functionCount + 4:
        changed = false
        functionIndex = 0
        while functionIndex < functionCount:
            status := propertyResourceBoundStatusOf(state, graph, bounds, functionIndex)
            if status != bounds[functionIndex]:
                bounds = replaceItem(bounds, functionIndex, status)
                changed = true
            functionIndex += 1
        round += 1
    functionIndex = 0
    while functionIndex < functionCount:
        start := match functionIndex < sequenceCount(hdfg.dataflowFunctionStarts):
            | true => hdfg.dataflowFunctionStarts[functionIndex]
            | false => 0
        nodeCount := match functionIndex < sequenceCount(hdfg.dataflowFunctionCounts):
            | true => hdfg.dataflowFunctionCounts[functionIndex]
            | false => 0
        parameterCount := match functionIndex < sequenceCount(state.types.preGraph.functionParameters):
            | true => sequenceCount(state.types.preGraph.functionParameters[functionIndex])
            | false => 0
        definitionCount: int, mut = 0
        position: int, mut = start
        end := start + nodeCount
        while position < end && position < sequenceCount(hdfg.nodes):
            node := hdfg.nodes[position]
            if propertyNodeHasDestination(node):
                definitionCount += 1
            position += 1
        regionCount: int, mut = 0
        for subgraph in hdfg.subgraphs:
            if propertyRegionOwnedBy(&hdfg, subgraph, functionIndex):
                regionCount += 1
        facts = [...facts, <
            functionIndex: functionIndex
            nodeCount: nodeCount
            parameterCount: parameterCount
            definitionCount: definitionCount
            regionCount: regionCount
            bound: bounds[functionIndex]
        >]
        functionIndex += 1
    return facts

fn propertyPointerFunctionOf(state: &CompilerState, variable: int) -> int?:
    functionIndex: int, mut = 0
    match intTableGet(&state.hdfg.varProducers, variable):
        | producer => return mappingRegionOwner(&state.hdfg, producer)
        | none => functionIndex = 0
    while functionIndex < sequenceCount(state.types.preGraph.functionParameters):
        for binding in state.types.preGraph.functionParameters[functionIndex]:
            if binding.variable == variable:
                return functionIndex
        functionIndex += 1
    return none

fn propertyNodeIsReference(node: DFNode) -> bool:
    if node.operation == IROp::Ref:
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

fn propertyTargetIsStable(stable: &IntTable, target: int) -> bool:
    return match intTableGet(stable, target):
        | none => false
        | found => true

fn propertyStableTargetsOf(state: &CompilerState) -> IntTable:
    stable: IntTable, mut = newIntTable()
    variable: int, mut = 0
    while variable < sequenceCount(state.hdfg.variableBindingCount):
        if state.hdfg.variableBindingCount[variable] == 1:
            intTableSet(&mut stable, variable, 1)
        variable += 1
    return stable

fn propertyCallCalleeFunctionOf(state: &CompilerState, callNode: int) -> int?:
    callee := match state.hdfg.nodes[callNode].operand1:
        | none => return none
        | found => found
    producer := match intTableGet(&state.hdfg.varProducers, callee):
        | none => return none
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return none
    fnNode := state.hdfg.nodes[producer]
    if fnNode.operation != IROp::Fnaddr:
        return none
    target := match fnNode.operand1:
        | none => -1
        | found => found
    if target < 0 || target >= sequenceCount(state.types.preGraph.functions):
        return none
    return target

fn propertyParameterLocationOf(state: &CompilerState, variable: int) -> <functionIndex: int, position: int>:
    functionIndex: int, mut = 0
    for parameters in state.types.preGraph.functionParameters:
        position: int, mut = 0
        for binding in parameters:
            if binding.variable == variable:
                return <functionIndex: functionIndex, position: position>
            position += 1
        functionIndex += 1
    return <functionIndex: -1, position: -1>

fn propertyPointerParameterPointeesOf(state: &CompilerState, graph: &GraphFacts, functionIndex: int, position: int, stable: &IntTable, depth: int) -> [int]:
    if depth > 32:
        return []
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return []
    // A public function may be called from outside this source closure; its
    // internal call sites are not a complete argument set.
    if labelsMakePublic(state, state.types.preGraph.functions[functionIndex].labels):
        return []
    // A dynamic or unresolved call could supply any parameter; do not claim a
    // complete call-site union in that case.
    for edge in graph.graphCallEdges:
        if edge.dynamic || edge.callee == none:
            return []
    parameters := state.types.preGraph.functionParameters[functionIndex]
    if position >= sequenceCount(parameters):
        return []
    targets: [int], mut = []
    foundCall := false
    nodeIndex: int, mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::Call:
            callee := match propertyCallCalleeFunctionOf(state, nodeIndex):
                | none => return []
                | found => found
            if callee == functionIndex:
                foundCall = true
                arguments := state.hdfg.nodeArguments[nodeIndex]
                if sequenceCount(arguments) != sequenceCount(parameters) || position >= sequenceCount(arguments):
                    return []
                part := propertyPointerPointeesOf(state, graph, arguments[position], stable, depth + 1)
                if sequenceCount(part) == 0:
                    return []
                for target in part:
                    if containsInt(targets, target) == false:
                        targets = [...targets, target]
        nodeIndex += 1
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
    producer := match intTableGet(&state.hdfg.varProducers, outcomeVariable):
        | none => return -1
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return -1
    if state.hdfg.nodes[producer].operation != IROp::Call:
        return -1
    return producer

fn propertyFunctionReturnPointeesOf(state: &CompilerState, graph: &GraphFacts, functionIndex: int, stable: &IntTable, depth: int) -> [int]:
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
    targets: [int], mut = []
    foundReturn: bool, mut = false
    reachable := propertyFunctionReachable(state, functionIndex)
    position: int, mut = start
    end := start + count
    while position < end && position < sequenceCount(state.hdfg.nodes):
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
                producer := match intTableGet(&state.hdfg.varProducers, outcomeVariable):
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
                // Only reachable normal returns may supply a value. A reachable
                // return without a payload makes the return value unknown; an
                // unreachable implicit unit completion is ignored.
                if payload < 0:
                    return []
                part := propertyPointerPointeesOf(state, graph, payload, stable, depth + 1)
                if sequenceCount(part) == 0:
                    return []
                for target in part:
                    if containsInt(targets, target) == false:
                        targets = [...targets, target]
        position += 1
    if foundReturn == false:
        return []
    return targets

fn propertyPointerWithStores(state: &CompilerState, graph: &GraphFacts, variable: int, base: [int], stable: &IntTable, depth: int) -> [int]:
    if sequenceCount(base) == 0:
        return []
    stores: [int], mut = []
    for node in state.hdfg.nodes:
        if node.operation == IROp::Store:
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
        part := propertyPointerPointeesOf(state, graph, value, stable, depth + 1)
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
fn propertyPointerPointeesOf(state: &CompilerState, graph: &GraphFacts, variable: int, stable: &IntTable, depth: int) -> [int]:
    if depth > 32:
        return []
    location := propertyParameterLocationOf(state, variable)
    if location.functionIndex >= 0:
        base := propertyPointerParameterPointeesOf(state, graph, location.functionIndex, location.position, stable, depth)
        return propertyPointerWithStores(state, graph, variable, base, stable, depth)
    match intTableGet(&state.hdfg.varProducers, variable):
        | none => return []
        | producer =>
            if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
                node := state.hdfg.nodes[producer]
                if propertyNodeIsReference(node):
                    base := match node.operand1:
                        | none => []
                        | target =>
                            if propertyTargetIsStable(stable, target):
                                [target]
                            else:
                                []
                    return propertyPointerWithStores(state, graph, variable, base, stable, depth)
                if node.operation == IROp::LoadField:
                    outcomeVariable := match node.operand1:
                        | none => -1
                        | found => found
                    callNode := propertyCallNodeOfOutcome(state, outcomeVariable)
                    if callNode >= 0:
                        callee := match propertyCallCalleeFunctionOf(state, callNode):
                            | none => -1
                            | found => found
                        if callee >= 0:
                            base := propertyFunctionReturnPointeesOf(state, graph, callee, stable, depth + 1)
                            return propertyPointerWithStores(state, graph, variable, base, stable, depth)
                if propertyNodeIsDereference(node):
                    pointerVariable := match node.operand1:
                        | none => -1
                        | found => found
                    if pointerVariable < 0:
                        return []
                    pointees := propertyPointerPointeesOf(state, graph, pointerVariable, stable, depth + 1)
                    if sequenceCount(pointees) == 0:
                        return []
                    targets: [int], mut = []
                    for pointee in pointees:
                        part := propertyPointerPointeesOf(state, graph, pointee, stable, depth + 2)
                        if sequenceCount(part) == 0:
                            return []
                        for target in part:
                            if containsInt(targets, target) == false:
                                targets = [...targets, target]
                    return propertyPointerWithStores(state, graph, variable, targets, stable, depth)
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
                        part := propertyPointerPointeesOf(state, graph, sourceVariable, stable, depth + 1)
                        if sequenceCount(part) == 0:
                            return []
                        for target in part:
                            if containsInt(targets, target) == false:
                                targets = [...targets, target]
                    return propertyPointerWithStores(state, graph, variable, targets, stable, depth)
            return []
    return []

fn propertyPointerSetsOverlap(left: [int], right: [int]) -> bool:
    for target in left:
        if containsInt(right, target):
            return true
    return false

fn propertyPointerAliasFactsOf(state: &CompilerState, pointers: [PointerFact]) -> [PointerAliasFact]:
    facts: [PointerAliasFact], mut = []
    left: int, mut = 0
    while left < sequenceCount(pointers):
        leftPointer := pointers[left]
        if sequenceCount(leftPointer.pointsTo) > 0:
            right: int, mut = left + 1
            while right < sequenceCount(pointers):
                rightPointer := pointers[right]
                if sequenceCount(rightPointer.pointsTo) > 0:
                    if sequenceCount(leftPointer.pointsTo) == 1 && sequenceCount(rightPointer.pointsTo) == 1 && leftPointer.pointsTo[0] == rightPointer.pointsTo[0]:
                        facts = [...facts, <left: leftPointer.variable, right: rightPointer.variable, state: PropertyAliasState::MustAlias>]
                    else if propertyPointerSetsOverlap(leftPointer.pointsTo, rightPointer.pointsTo):
                        facts = [...facts, <left: leftPointer.variable, right: rightPointer.variable, state: PropertyAliasState::MayAlias>]
                    else:
                        facts = [...facts, <left: leftPointer.variable, right: rightPointer.variable, state: PropertyAliasState::Disjoint>]
                right += 1
        left += 1
    return facts

fn propertyPointerKindOfRow(kind: int) -> PropertyPointerKind:
    return match kind:
        | TYPE_ROW_REF => PropertyPointerKind::Reference
        | TYPE_ROW_PTR => PropertyPointerKind::Pointer
        | TYPE_ROW_SLICE => PropertyPointerKind::Slice
        | _ => PropertyPointerKind::Unknown

fn propertyPointerFactsOf(state: &CompilerState, graph: &GraphFacts) -> [PointerFact]:
    facts: [PointerFact], mut = []
    hdfg := state.hdfg
    stable := propertyStableTargetsOf(state)
    typeRows := state.types.preGraph.typeRows
    variable: int, mut = 0
    while variable < hdfg.variableCount:
        variableTypeRow := match variable < sequenceCount(hdfg.variableTypes):
            | true => hdfg.variableTypes[variable]
            | false => none
        kind: PropertyPointerKind, mut = PropertyPointerKind::Unknown
        pointeeTypeRow: int?, mut = none
        match variableTypeRow:
            | row =>
                if row >= 0 && row < sequenceCount(typeRows):
                    typeRow := typeRows[row]
                    kind = propertyPointerKindOfRow(typeRow.kind)
                    if kind != PropertyPointerKind::Unknown:
                        pointeeTypeRow = typeRow.data
            | none => kind = PropertyPointerKind::Unknown
        pointsTo := propertyPointerPointeesOf(state, graph, variable, &stable, 0)
        if kind == PropertyPointerKind::Unknown:
            match intTableGet(&hdfg.varProducers, variable):
                | producer =>
                    if producer >= 0 && producer < sequenceCount(hdfg.nodes) && propertyNodeIsReference(hdfg.nodes[producer]):
                        kind = PropertyPointerKind::Reference
                    else if sequenceCount(pointsTo) > 0:
                        kind = PropertyPointerKind::Reference
                | none => kind = PropertyPointerKind::Unknown
        if kind != PropertyPointerKind::Unknown:
            facts = [...facts, <
                variable: variable
                functionIndex: propertyPointerFunctionOf(state, variable)
                kind: kind
                pointeeTypeRow: pointeeTypeRow
                pointsTo: pointsTo
                aliasState: PropertyAliasState::Unknown
            >]
        variable += 1
    return facts
