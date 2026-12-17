import hashmap
// === classification.cr ===
// V6 M1 five-dimension-independent graph classification, now over the typed HDFG.
//
// The profile is derived knowledge: it reads the semantic HDFG and never writes
// it. A region's dependency structure includes data/state edges and the control
// structure (jump targets, match case targets, and fall-through); loop and
// relation dimensions remain conservative and never emit FIXPT/MUTUAL without a
// verification-kernel proof receipt.

fn classificationAppend(values: [int], variable: int?) -> [int]:
    return match variable:
        | none => values
        | found => [...values, found]

fn classificationAppendOperands(values: [int], first: int?, second: int?, third: int?) -> [int]:
    result: [int], mut = values
    result = classificationAppend(result, first)
    result = classificationAppend(result, second)
    result = classificationAppend(result, third)
    return result

fn classificationOptionalValue(value: int?) -> int:
    return match value:
        | none => -1
        | found => found

// Variables read by one HDFG node. Store target operands are writes, not reads;
// call-like nodes read the callee/receiver plus their ordered semantic argument
// values. Operations absent from the active lowering have no read operands.
fn classificationPhiReadVariables(hdfg: &Hdfg, phiNode: int) -> [int]:
    variables: [int], mut = []
    for source in hdfg.nodes:
        for edge in source.edges:
            if edge.toNode != phiNode || edge.kind != DFEdgeKind::Data:
                next
            destination := match source.destinationVariable:
                | none => -1
                | found => found
            if destination >= 0 && containsInt(variables, destination) == false:
                variables = [...variables, destination]
    return variables

fn classificationDirectReadVariables(hdfg: &Hdfg, nodeIndex: int) -> [int]:
    node := hdfg.nodes[nodeIndex]
    arguments := hdfg.nodeArguments[nodeIndex]
    return match node.operation:
        | IROp::Binary =>
            classificationAppendOperands([], node.operand1, node.operand2, none)
        | IROp::Unary =>
            classificationAppend([], node.operand1)
        | IROp::Call | IROp::CallInd | IROp::DynDispatch | IROp::Spawn | IROp::CallExtern =>
            classificationAppendOperands(arguments, node.operand1, none, none)
        | IROp::MakeEnum =>
            classificationAppendOperands(arguments, none, node.operand2, none)
        | IROp::Return =>
            classificationAppend([], node.operand1)
        | IROp::Store =>
            classificationAppend([], node.operand2)
        | IROp::Load | IROp::LoadField | IROp::LoadEnumTag | IROp::Deref | IROp::Ref | IROp::ArenaNew | IROp::ArenaReset | IROp::ArenaClear | IROp::Inline | IROp::DynTag | IROp::DynVal | IROp::DynPack | IROp::LazyThunk | IROp::LazyForce | IROp::Await | IROp::Yield =>
            classificationAppend([], node.operand1)
        | IROp::StoreField =>
            classificationAppendOperands([], node.operand1, node.operand2, none)
        | IROp::LoadIndex | IROp::LoadIndexVar | IROp::LoadKey =>
            classificationAppendOperands([], node.operand1, node.operand2, node.operand3)
        | IROp::StoreIndex | IROp::StoreIndexVar | IROp::StorePtr =>
            classificationAppendOperands([], node.operand1, node.operand2, node.operand3)
        | IROp::Match =>
            classificationAppend([], node.operand1)
        | IROp::BoundsCheck =>
            classificationAppendOperands([], node.operand1, node.operand2, none)
        | IROp::Slice =>
            classificationAppendOperands([], node.operand1, node.operand2, node.operand3)
        | IROp::MakeOutcome =>
            classificationAppend([], node.operand2)
        | IROp::HotpatchRoute =>
            classificationAppend([], node.operand2)
        | IROp::Phi => []
        | _ => []

fn classificationReadVariables(hdfg: &Hdfg, nodeIndex: int) -> [int]:
    if hdfg.nodes[nodeIndex].operation == IROp::Phi:
        return classificationPhiReadVariables(hdfg, nodeIndex)
    return classificationDirectReadVariables(hdfg, nodeIndex)

// Precompute every node's read variables once. Phi reads are gathered from the
// edge list in one pass instead of scanning the entire graph for each Phi.
fn classificationReadTablesOf(hdfg: &Hdfg) -> [[int]]:
    tables: [[int]], mut = []
    for index in 0..sequenceCount(hdfg.nodes):
        if hdfg.nodes[index].operation == IROp::Phi:
            tables = [...tables, []]
        else:
            tables = [...tables, classificationDirectReadVariables(hdfg, index)]
    for sourceIndex in 0..sequenceCount(hdfg.nodes):
        source := hdfg.nodes[sourceIndex]
        destination := match source.destinationVariable:
            | none => -1
            | found => found
        if destination >= 0:
            for edge in source.edges:
                if edge.kind == DFEdgeKind::Data && edge.toNode >= 0 && edge.toNode < sequenceCount(tables) && hdfg.nodes[edge.toNode].operation == IROp::Phi:
                    current := tables[edge.toNode]
                    if containsInt(current, destination) == false:
                        tables[edge.toNode] = [...current, destination]
    return tables

// Control successors used only by the classification pass. Jump targets already
// name the target Label node; match cases name their target node indices. Every
// other non-terminating node has the linear fall-through successor.
fn classificationControlTargets(hdfg: &Hdfg, nodeIndex: int) -> [int]:
    node := hdfg.nodes[nodeIndex]
    return match node.operation:
        | IROp::Jump =>
            match node.operand1:
                | none => []
                | found => [found]
        | IROp::Match =>
            base := classificationOptionalValue(node.operand2)
            count := classificationOptionalValue(node.operand3)
            targets: [int], mut = []
            for offset in 0..count:
                caseIndex := base + offset
                if base >= 0 && caseIndex >= 0 && caseIndex < sequenceCount(hdfg.cases):
                    targets = [...targets, hdfg.cases[caseIndex].target]
            targets
        | IROp::Return | IROp::Unreachable => []
        | _ => [nodeIndex + 1]

type ClassificationRegionShape = <
    cyclic: bool
    dataEdges: int
    stateEdges: int
    controlEdges: int
    controlBackEdges: int
>

fn classificationIncrement(table: &mut MutableIntMap, key: int):
    current := match mutableIntMapGet(table, key):
        | none => 0
        | found => found
    mutableIntMapPut(table, key, current + 1)

fn classificationDecrement(table: &mut MutableIntMap, key: int) -> int:
    current := match mutableIntMapGet(table, key):
        | none => 0
        | found => found
    next := current - 1
    mutableIntMapPut(table, key, next)
    return next

fn classificationRegionShape(hdfg: &Hdfg, start: int, end: int) -> ClassificationRegionShape:
    nr := end - start
    if nr <= 0:
        return <cyclic: false, dataEdges: 0, stateEdges: 0, controlEdges: 0, controlBackEdges: 0>
    indegree: MutableIntMap, mut = mutableIntMap()
    dataEdges: int, mut = 0
    stateEdges: int, mut = 0
    controlEdges: int, mut = 0
    controlBackEdges: int, mut = 0

    for index in start..end:
        node := hdfg.nodes[index]
        for edge in node.edges:
            target := edge.toNode
            if target >= start && target < end:
                if edge.kind == DFEdgeKind::Data:
                    dataEdges += 1
                else:
                    stateEdges += 1
                classificationIncrement(&mut indegree, target)
        for target in classificationControlTargets(hdfg, index):
            if target >= start && target < end:
                controlEdges += 1
                if target <= index:
                    controlBackEdges += 1
                classificationIncrement(&mut indegree, target)

    queue: [int], mut = []
    for index in start..end:
        degree := match mutableIntMapGet(&indegree, index):
            | none => 0
            | found => found
        if degree == 0:
            queue = [...queue, index]

    head: int, mut = 0
    while head < sequenceCount(queue):
        nodeIndex := queue[head]
        head += 1
        node := hdfg.nodes[nodeIndex]
        for edge in node.edges:
            target := edge.toNode
            if target >= start && target < end:
                if classificationDecrement(&mut indegree, target) == 0:
                    queue = [...queue, target]
        for target in classificationControlTargets(hdfg, nodeIndex):
            if target >= start && target < end:
                if classificationDecrement(&mut indegree, target) == 0:
                    queue = [...queue, target]

    return <
        cyclic: sequenceCount(queue) < nr
        dataEdges: dataEdges
        stateEdges: stateEdges
        controlEdges: controlEdges
        controlBackEdges: controlBackEdges
    >

fn classificationStoreReadsVariable(hdfg: &Hdfg, derived: &HdfgDerived, readTables: [[int]], start: int, end: int, valueVariable: int, targetVariable: int) -> bool:
    if valueVariable == targetVariable:
        return true
    return match intTableGet(&derived.varProducers, valueVariable):
        | none => false
        | producer =>
            if producer >= start && producer < end:
                containsInt(readTables[producer], targetVariable)
            else:
                false

fn classificationCrossCoupled(hdfg: &Hdfg, derived: &HdfgDerived, readTables: [[int]], start: int, end: int, a: int, b: int) -> bool:
    aReadsB: bool, mut = false
    bReadsA: bool, mut = false
    for index in start..end:
        node := hdfg.nodes[index]
        if node.operation == IROp::Store:
            target := classificationOptionalValue(node.operand1)
            value := classificationOptionalValue(node.operand2)
            if target == a && classificationStoreReadsVariable(hdfg, derived, readTables, start, end, value, b):
                aReadsB = true
            if target == b && classificationStoreReadsVariable(hdfg, derived, readTables, start, end, value, a):
                bReadsA = true
    return aReadsB && bReadsA

type ClassificationFeedback = <
    stores: int
    feedbackVariables: int
    mutualCandidates: int
>

fn classificationFeedbackOf(hdfg: &Hdfg, derived: &HdfgDerived, readTables: [[int]], start: int, end: int) -> ClassificationFeedback:
    readVariables: [int], mut = []
    storedVariables: [int], mut = []
    stores: int, mut = 0
    for index in start..end:
        node := hdfg.nodes[index]
        if node.operation == IROp::Store:
            target := classificationOptionalValue(node.operand1)
            if target >= 0:
                stores += 1
                if containsInt(storedVariables, target) == false:
                    storedVariables = [...storedVariables, target]
        for variable in readTables[index]:
            if variable >= 0:
                if containsInt(readVariables, variable) == false:
                    readVariables = [...readVariables, variable]

    feedback: int, mut = 0
    for variable in storedVariables:
        if containsInt(readVariables, variable):
            feedback += 1

    mutualCandidates: int, mut = 0
    if feedback >= 2:
        for left in 0..sequenceCount(storedVariables):
            a := storedVariables[left]
            if containsInt(readVariables, a):
                for right in left + 1..sequenceCount(storedVariables):
                    b := storedVariables[right]
                    if a != b && containsInt(readVariables, b):
                        if classificationCrossCoupled(hdfg, derived, readTables, start, end, a, b):
                            mutualCandidates = 1

    return <stores: stores, feedbackVariables: feedback, mutualCandidates: mutualCandidates>

fn profileKnowledgeRank(value: ProfileKnowledge) -> int:
    return match value:
        | ProfileKnowledge::Full => 0
        | ProfileKnowledge::Partial => 1
        | ProfileKnowledge::Unknown => 2

fn classificationInvalidProfile(regionIndex: int, subgraph: Subgraph, nodeCount: int) -> GraphRegionProfile:
    end := match subgraph.exit:
        | none => nodeCount
        | found => found
    return <
        region: regionIndex
        ownerFunction: none
        regionKind: subgraph.kind
        nodeStart: subgraph.enter
        nodeEnd: end
        parent: subgraph.parent
        dependency: DependencyStructure::Unknown
        loopSemantics: LoopSemantics::Unknown
        relationForm: RelationForm::Unknown
        knowledge: ProfileKnowledge::Unknown
        dependencyReason: DependencyReason::Invalid
        loopReason: LoopReason::Invalid
        relationReason: RelationReason::Invalid
        dataEdges: 0
        stateEdges: 0
        controlEdges: 0
        stores: 0
        feedbackVariables: 0
        mutualCandidates: 0
        controlBackEdges: 0
    >

fn classificationProfileOf(hdfg: &Hdfg, derived: &HdfgDerived, readTables: [[int]], regionIndex: int, subgraph: Subgraph) -> GraphRegionProfile:
    nodeCount := sequenceCount(hdfg.nodes)
    start := subgraph.enter
    end := match subgraph.exit:
        | none => nodeCount
        | found => found
    if start < 0 || end < start || end > nodeCount:
        return classificationInvalidProfile(regionIndex, subgraph, nodeCount)

    shape := classificationRegionShape(hdfg, start, end)
    feedback := classificationFeedbackOf(hdfg, derived, readTables, start, end)
    owner := mappingRegionOwner(hdfg, start)

    dependency: DependencyStructure, mut = DependencyStructure::Dag
    dependencyReason: DependencyReason, mut = DependencyReason::Acyclic
    if shape.cyclic:
        dependency = DependencyStructure::Cyclic
        dependencyReason = DependencyReason::Cycle

    loopSemantics: LoopSemantics, mut = LoopSemantics::NotApplicable
    loopReason: LoopReason, mut = LoopReason::NoCycle
    if dependency != DependencyStructure::Dag:
        if subgraph.kind == SubgraphKind::Loop || subgraph.kind == SubgraphKind::For:
            if feedback.feedbackVariables > 0:
                loopSemantics = LoopSemantics::Iter
                loopReason = LoopReason::Progress
            else:
                loopSemantics = LoopSemantics::Unknown
                loopReason = LoopReason::NoProgress
        else:
            loopSemantics = LoopSemantics::Unknown
            loopReason = LoopReason::NotOwned

    relation: RelationForm, mut = RelationForm::Unknown
    relationReason: RelationReason, mut = RelationReason::StateFeedback
    if feedback.feedbackVariables >= 2:
        relation = RelationForm::Unknown
        relationReason = RelationReason::StateFeedback
        if feedback.mutualCandidates > 0:
            relationReason = RelationReason::MutualCandidate
    else if feedback.feedbackVariables == 1:
        relation = RelationForm::Unknown
        relationReason = RelationReason::StateFeedback
    else if shape.dataEdges == 0:
        relation = RelationForm::NotApplicable
        relationReason = RelationReason::NoDependency
    else:
        relation = RelationForm::Nonmutual
        relationReason = RelationReason::OneWay

    knowledge: ProfileKnowledge, mut = ProfileKnowledge::Full
    if dependency == DependencyStructure::Unknown || loopSemantics == LoopSemantics::Unknown || relation == RelationForm::Unknown:
        knowledge = ProfileKnowledge::Partial

    return <
        region: regionIndex
        ownerFunction: owner
        regionKind: subgraph.kind
        nodeStart: start
        nodeEnd: end
        parent: subgraph.parent
        dependency: dependency
        loopSemantics: loopSemantics
        relationForm: relation
        knowledge: knowledge
        dependencyReason: dependencyReason
        loopReason: loopReason
        relationReason: relationReason
        dataEdges: shape.dataEdges
        stateEdges: shape.stateEdges
        controlEdges: shape.controlEdges
        stores: feedback.stores
        feedbackVariables: feedback.feedbackVariables
        mutualCandidates: feedback.mutualCandidates
        controlBackEdges: shape.controlBackEdges
    >

fn classificationProfilesOf(hdfg: &Hdfg, derived: &HdfgDerived) -> [GraphRegionProfile]:
    readTables := classificationReadTablesOf(hdfg)
    profiles: [GraphRegionProfile], mut = []
    index: int, mut = 0
    for subgraph in hdfg.subgraphs:
        profiles = [...profiles, classificationProfileOf(hdfg, derived, readTables, index, subgraph)]
        index += 1
    index = sequenceCount(profiles) - 1
    while index >= 0:
        profile := profiles[index]
        parent := classificationOptionalValue(profile.parent)
        if parent >= 0 && parent < sequenceCount(profiles):
            parentProfile := profiles[parent]
            if profileKnowledgeRank(profile.knowledge) > profileKnowledgeRank(parentProfile.knowledge):
                profiles[parent] = parentProfile... { knowledge: profile.knowledge }
        index -= 1
    return profiles

fn classificationDependencyLabel(value: DependencyStructure) -> string:
    return match value:
        | DependencyStructure::Dag => "DAG"
        | DependencyStructure::Cyclic => "CYCLIC"
        | DependencyStructure::Unknown => "UNKNOWN"

fn classificationLoopLabel(value: LoopSemantics) -> string:
    return match value:
        | LoopSemantics::Iter => "ITER"
        | LoopSemantics::Fixpt => "FIXPT"
        | LoopSemantics::Unknown => "UNKNOWN"
        | LoopSemantics::NotApplicable => "N/A"

fn classificationRelationLabel(value: RelationForm) -> string:
    return match value:
        | RelationForm::Mutual => "MUTUAL"
        | RelationForm::Nonmutual => "NONMUTUAL"
        | RelationForm::Unknown => "UNKNOWN"
        | RelationForm::NotApplicable => "N/A"

fn classificationKnowledgeLabel(value: ProfileKnowledge) -> string:
    return match value:
        | ProfileKnowledge::Full => "FULL"
        | ProfileKnowledge::Partial => "PARTIAL"
        | ProfileKnowledge::Unknown => "UNKNOWN"

fn classificationDependencyReasonLabel(value: DependencyReason) -> string:
    return match value:
        | DependencyReason::Acyclic => "acyclic"
        | DependencyReason::Cycle => "cycle"
        | DependencyReason::Invalid => "invalid-bounds"

fn classificationLoopReasonLabel(value: LoopReason) -> string:
    return match value:
        | LoopReason::NoCycle => "no-cycle"
        | LoopReason::Progress => "state-progression"
        | LoopReason::NoProgress => "cycle-without-state-progression"
        | LoopReason::NotOwned => "cycle-not-owned-by-region"
        | LoopReason::Invalid => "invalid-bounds"
        | LoopReason::FixptProof => "verified-fixpoint-receipt"

fn classificationRelationReasonLabel(value: RelationReason) -> string:
    return match value:
        | RelationReason::NoDependency => "no-dependence"
        | RelationReason::OneWay => "one-way-def-use"
        | RelationReason::StateFeedback => "state-feedback-no-joint-predicate"
        | RelationReason::MutualCandidate => "cross-coupled-candidate-no-joint-predicate"
        | RelationReason::Invalid => "invalid-bounds"
        | RelationReason::MutualProof => "verified-joint-receipt"

fn classificationKindLabel(value: SubgraphKind) -> string:
    return match value:
        | SubgraphKind::Func => "func"
        | SubgraphKind::If => "if"
        | SubgraphKind::Loop => "loop"
        | SubgraphKind::For => "for"
        | SubgraphKind::Flow => "flow"
        | SubgraphKind::Unsafe => "unsafe"

fn classificationOptionalNumber(value: int?) -> string:
    return match value:
        | none => "-1"
        | found => intStr(found)

fn classificationOwnerLabel(state: &CompilerState, owner: int?) -> string:
    return match owner:
        | none => "-"
        | found =>
            if found >= 0 && found < sequenceCount(state.types.preGraph.functions):
                internedString(state, state.types.preGraph.functions[found].name)
            else:
                "-"

// Read-only text channel used by `corec cir --dump-classification`. This is
// the compatibility surface for the V6 M1 graph-fact classification tests.
fn classificationDumpText(state: &CompilerState, graph: &GraphFacts) -> string:
    hdfg := state.hdfg
    profiles := graph.regionProfiles
    edgeCount: int, mut = 0
    for node in hdfg.nodes:
        edgeCount += sequenceCount(node.edges)
    text := "[classification] schema=1 regions=" + intStr(sequenceCount(profiles))
    text = text + " funcs=" + intStr(sequenceCount(state.types.preGraph.functions))
    text = text + " nodes=" + intStr(sequenceCount(hdfg.nodes))
    text = text + " edges=" + intStr(edgeCount) + " scope=m1-graph-facts\n"
    text = text + "[classification] values dep=DAG|CYCLIC|UNKNOWN loop=ITER|FIXPT|UNKNOWN|N/A relation=MUTUAL|NONMUTUAL|UNKNOWN|N/A knowledge=FULL|PARTIAL|UNKNOWN\n"
    for profile in profiles:
        text = text + "[classification] sg=" + intStr(profile.region)
        text = text + " fn=" + classificationOwnerLabel(state, profile.ownerFunction)
        text = text + " kind=" + classificationKindLabel(profile.regionKind)
        text = text + " nodes=" + intStr(profile.nodeStart) + ".." + intStr(profile.nodeEnd)
        text = text + " parent=" + classificationOptionalNumber(profile.parent)
        text = text + " dep=" + classificationDependencyLabel(profile.dependency)
        text = text + " loop=" + classificationLoopLabel(profile.loopSemantics)
        text = text + " relation=" + classificationRelationLabel(profile.relationForm)
        text = text + " knowledge=" + classificationKnowledgeLabel(profile.knowledge)
        text = text + " data_edges=" + intStr(profile.dataEdges)
        text = text + " state_edges=" + intStr(profile.stateEdges)
        text = text + " control_edges=" + intStr(profile.controlEdges)
        text = text + " stores=" + intStr(profile.stores)
        text = text + " feedback_vars=" + intStr(profile.feedbackVariables)
        text = text + " mutual_candidates=" + intStr(profile.mutualCandidates)
        text = text + " control_back_edges=" + intStr(profile.controlBackEdges)
        text = text + " reason=dep:" + classificationDependencyReasonLabel(profile.dependencyReason)
        text = text + ",loop:" + classificationLoopReasonLabel(profile.loopReason)
        text = text + ",relation:" + classificationRelationReasonLabel(profile.relationReason) + "\n"
    return text
