// === byte_permission.cr ===
// BytePermission analysis over the typed HDFG.
//
// The domain keeps permission evidence (Unknown / Possible / Proven / Denied)
// per abstract object and byte interval. Program-point states are sparse; path
// predicates are attached to states, summaries are parameterized symbolic
// effects, and the solver is a generic monotone worklist. Unknown never folds
// into read-write.


type BytePermissionEntry = <
    object: int
    interval: AnalysisInterval
    permission: BytePermission
>

// A path value is split into the global-object permission table and the local
// object table. Global tables start as one shared baseline; a state that never
// writes a global keeps sharing it instead of copying every global entry at every
// transfer. The two tables hold disjoint objects: an update routes by the
// object's globalness, and permission lookup merges the matching entries of both.
type BytePermissionState = <
    globals: [BytePermissionEntry]
    locals: [BytePermissionEntry]
    globalsShared: bool
>



type BytePermissionEntryMergeResult = <
    entries: [BytePermissionEntry]
    changed: bool
>


type BytePermissionEffectAccumulator = <
    effects: [BytePermissionSummaryEffect]
    headByHash: MutableIntMap
    nextByEffect: [int]
    headByTopKey: MutableIntMap
    nextByTop: [int]
>

type BytePermissionFactAccumulator = <
    facts: [BytePermissionFact]
    headByVariable: MutableIntMap
    nextByFact: [int]
>

type BytePermissionObligationAccumulator = <
    obligations: [BytePermissionObligation]
    headByNode: MutableIntMap
    nextByObligation: [int]
>


type BytePermissionFunctionAnalysis = <
    nodeStates: [AnalysisNodeState]
    facts: [BytePermissionFact]
>

type BytePermissionScanResult = <
    effects: [BytePermissionSummaryEffect]
    obligations: [BytePermissionObligation]
>

type BytePermissionAnalysis = <
    facts: [BytePermissionFact]
    summaries: [BytePermissionSummary]
    obligations: [BytePermissionObligation]
    diagnostics: [Diagnostic]
>

// ── Permission domain ──

fn byteAccessMerge(left: ByteAccess, right: ByteAccess) -> ByteAccess:
    if left == ByteAccess::Unknown || right == ByteAccess::Unknown:
        return ByteAccess::Unknown
    if left == ByteAccess::Proven && right == ByteAccess::Proven:
        return ByteAccess::Proven
    if left == ByteAccess::Denied && right == ByteAccess::Denied:
        return ByteAccess::Denied
    return ByteAccess::Possible

fn bytePermissionUnknown() -> BytePermission:
    return <
        read: ByteAccess::Unknown
        write: ByteAccess::Unknown
    >

fn bytePermissionReadOnly() -> BytePermission:
    return <
        read: ByteAccess::Proven
        write: ByteAccess::Denied
    >

fn bytePermissionWritable() -> BytePermission:
    return <
        read: ByteAccess::Proven
        write: ByteAccess::Proven
    >

fn bytePermissionEqual(left: BytePermission, right: BytePermission) -> bool:
    return left.read == right.read && left.write == right.write

fn bytePermissionMerge(left: BytePermission, right: BytePermission) -> BytePermission:
    return <
        read: byteAccessMerge(left.read, right.read)
        write: byteAccessMerge(left.write, right.write)
    >

// ── Byte intervals ──

fn bytePermissionIntervalValid(interval: AnalysisInterval) -> bool:
    return interval.high < 0 || interval.low < interval.high

fn bytePermissionConstantIntOfVariable(state: &CompilerState, variable: int) -> int?:
    if variable < 0:
        return none
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => -1
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return none
    node := state.hdfg.nodes[producer]
    if node.operation != IROp::Const:
        return none
    operand := match node.operand1:
        | none => return none
        | found => found
    if operand >= 0 && operand < sequenceCount(state.strings):
        text := state.strings[operand]
        if strlen(text) > 0:
            allDigits: bool, mut = true
            for character in text:
                match character:
                    | "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" => next
                    | _ => allDigits = false
            if allDigits:
                return atoi(text)
    return operand

fn bytePermissionAccessInterval(state: &CompilerState, nodeIndex: int, allocCalls: IntTable) -> AnalysisInterval:
    if nodeIndex < 0 || nodeIndex >= sequenceCount(state.hdfg.nodes):
        return analysisIntervalAll()
    node := state.hdfg.nodes[nodeIndex]
    if node.operation == IROp::StoreIndex || node.operation == IROp::StoreIndexVar || node.operation == IROp::LoadIndex || node.operation == IROp::LoadIndexVar:
        indexVariable := match node.operand2:
            | none => -1
            | found => found
        value := bytePermissionConstantIntOfVariable(state, indexVariable)
        hasConstantIndex := match value:
            | none => false
            | found => true
        if hasConstantIndex:
            indexValue := match value:
                | none => 0
                | found => found
            return analysisIntervalRange(indexValue, indexValue + 1)
        target := match node.operand1:
            | none => -1
            | found => found
        return bytePermissionTargetExtent(state, target, allocCalls)
    return analysisIntervalAll()

fn bytePermissionTargetExtent(state: &CompilerState, target: int, allocCalls: IntTable) -> AnalysisInterval:
    if target < 0:
        return analysisIntervalAll()
    producer := match intTableGet(&state.hdfgDerived.varProducers, target):
        | none => -1
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return analysisIntervalAll()
    producerNode := state.hdfg.nodes[producer]
    if producerNode.operation == IROp::ConstString:
        textIndex := match producerNode.operand1:
            | none => -1
            | found => found
        length := bytePermissionStringLength(state, textIndex)
        return analysisIntervalForLength(length)
    if producerNode.operation == IROp::Call && intTableGet(&allocCalls, producer) != none:
        arguments := state.hdfg.nodeArguments[producer]
        if sequenceCount(arguments) > 0:
            size := bytePermissionConstantIntOfVariable(state, arguments[0])
            hasSize := match size:
                | none => false
                | found => true
            if hasSize:
                sizeValue := match size:
                    | none => 0
                    | found => found
                if sizeValue >= 0:
                    return analysisIntervalRange(0, sizeValue + 1)
    return analysisIntervalAll()

// ── Path predicates ──

// ── Sparse permission entries ──

fn bytePermissionEntryStrongUpdate(entries: [BytePermissionEntry], object: int, interval: AnalysisInterval, permission: BytePermission) -> [BytePermissionEntry]:
    result: [BytePermissionEntry], mut = []
    for entry in entries:
        if entry.object != object || analysisIntervalOverlaps(entry.interval, interval) == false:
            result = [...result, entry]
        else:
            if entry.interval.low < interval.low:
                leftInterval := analysisIntervalRange(entry.interval.low, interval.low)
                result = [...result, <
                    object: object
                    interval: leftInterval
                    permission: entry.permission
                >]
            if interval.high >= 0:
                if entry.interval.high < 0 || entry.interval.high > interval.high:
                    if entry.interval.high < 0 || interval.high < entry.interval.high:
                        rightInterval := analysisIntervalRange(interval.high, entry.interval.high)
                        result = [...result, <
                            object: object
                            interval: rightInterval
                            permission: entry.permission
                        >]
    result = [...result, <
        object: object
        interval: interval
        permission: permission
    >]
    return result

fn bytePermissionEntriesRemoveObject(entries: [BytePermissionEntry], object: int) -> [BytePermissionEntry]:
    kept: [BytePermissionEntry], mut = []
    for entry in entries:
        if entry.object != object:
            kept = [...kept, entry]
    return kept

fn bytePermissionEntriesMerge(left: [BytePermissionEntry], right: [BytePermissionEntry]) -> BytePermissionEntryMergeResult:
    entries: [BytePermissionEntry], mut = left
    changed: bool, mut = false
    for incoming in right:
        found: bool, mut = false
        for index in 0..sequenceCount(entries):
            existing := entries[index]
            if existing.object == incoming.object && analysisIntervalEqual(existing.interval, incoming.interval):
                merged := bytePermissionMerge(existing.permission, incoming.permission)
                if bytePermissionEqual(merged, existing.permission) == false:
                    replacement: BytePermissionEntry = <
                        object: existing.object
                        interval: existing.interval
                        permission: merged
                    >
                    entries = replaceItem(entries, index, replacement)
                    changed = true
                found = true
                break
        if found == false:
            entries = [...entries, incoming]
            changed = true
    return <entries: entries, changed: changed>

fn bytePermissionEntriesEqual(left: [BytePermissionEntry], right: [BytePermissionEntry]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    for one in left:
        found: bool, mut = false
        for other in right:
            if one.object == other.object && analysisIntervalEqual(one.interval, other.interval) && bytePermissionEqual(one.permission, other.permission):
                found = true
                break
        if found == false:
            return false
    return true

fn bytePermissionEntriesShared(left: [BytePermissionEntry], right: [BytePermissionEntry]) -> [BytePermissionEntry]:
    // Equal layers are reused rather than merged into a fresh full copy; global
    // permissions are usually unchanged and shared by every path state.
    if bytePermissionEntriesEqual(left, right):
        return left
    return bytePermissionEntriesMerge(left, right).entries

fn bytePermissionStatesMergeValue(left: BytePermissionState, right: BytePermissionState) -> BytePermissionState:
    globals: [BytePermissionEntry], mut = left.globals
    globalsShared: bool, mut = left.globalsShared && right.globalsShared
    if globalsShared == false:
        if bytePermissionEntriesEqual(left.globals, right.globals):
            globalsShared = left.globalsShared || right.globalsShared
        else:
            globals = bytePermissionEntriesMerge(left.globals, right.globals).entries
            globalsShared = false
    return <
        globals: globals
        locals: bytePermissionEntriesShared(left.locals, right.locals)
        globalsShared: globalsShared
    >

fn bytePermissionStatesEqual(left: BytePermissionState, right: BytePermissionState) -> bool:
    if left.globalsShared == false || right.globalsShared == false:
        if bytePermissionEntriesEqual(left.globals, right.globals) == false:
            return false
    return bytePermissionEntriesEqual(left.locals, right.locals)

fn bytePermissionFrameState(frame: AnalysisPathFrame) -> BytePermissionState:
    value: BytePermissionState = frame.value
    return value

fn bytePermissionStateEntryStrongUpdate(state: BytePermissionState, globals: &MutableIntMap, object: int, interval: AnalysisInterval, permission: BytePermission) -> BytePermissionState:
    if mutableIntMapHas(globals, object):
        return <
            globals: bytePermissionEntryStrongUpdate(state.globals, object, interval, permission)
            locals: state.locals
            globalsShared: false
        >
    return <
        globals: state.globals
        locals: bytePermissionEntryStrongUpdate(state.locals, object, interval, permission)
        globalsShared: state.globalsShared
    >

fn bytePermissionStateStrongUpdateFromSources(state: BytePermissionState, globals: &MutableIntMap, sources: [int], target: int) -> BytePermissionState:
    copied: [BytePermissionEntry], mut = []
    for source in sources:
        if mutableIntMapHas(globals, source):
            for entry in state.globals:
                if entry.object == source:
                    copied = [...copied, <object: target, interval: entry.interval, permission: entry.permission>]
        else:
            for entry in state.locals:
                if entry.object == source:
                    copied = [...copied, <object: target, interval: entry.interval, permission: entry.permission>]
    if sequenceCount(copied) == 0:
        copied = [<object: target, interval: analysisIntervalAll(), permission: bytePermissionUnknown()>]
    if mutableIntMapHas(globals, target):
        return <
            globals: [...bytePermissionEntriesRemoveObject(state.globals, target), ...copied]
            locals: state.locals
            globalsShared: false
        >
    return <
        globals: state.globals
        locals: [...bytePermissionEntriesRemoveObject(state.locals, target), ...copied]
        globalsShared: state.globalsShared
    >

fn bytePermissionStateObjectPermission(state: BytePermissionState, object: int, interval: AnalysisInterval, globals: &MutableIntMap) -> BytePermission:
    found: bool, mut = false
    permission: BytePermission, mut = bytePermissionUnknown()
    if mutableIntMapHas(globals, object):
        for entry in state.globals:
            if entry.object == object && analysisIntervalOverlaps(entry.interval, interval):
                if found:
                    permission = bytePermissionMerge(permission, entry.permission)
                else:
                    permission = entry.permission
                    found = true
    else:
        for entry in state.locals:
            if entry.object == object && analysisIntervalOverlaps(entry.interval, interval):
                if found:
                    permission = bytePermissionMerge(permission, entry.permission)
                else:
                    permission = entry.permission
                    found = true
    return permission

fn bytePermissionPointerAccess(state: &CompilerState, variable: int, depth: int) -> ByteAccess:
    if depth > 8:
        return ByteAccess::Unknown
    rowIndex := match variableTypeRowOf(state, variable):
        | none => -1
        | found => found
    if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
        row := state.types.preGraph.typeRows[rowIndex]
        if row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR:
            if row.extra != 0:
                return ByteAccess::Proven
            return ByteAccess::Denied
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => return ByteAccess::Unknown
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return ByteAccess::Unknown
    node := state.hdfg.nodes[producer]
    if node.operation == IROp::Ref || node.operation == IROp::AddrIndex:
        return match node.auxiliary:
            | none => ByteAccess::Denied
            | value => if value != 0 => ByteAccess::Proven else => ByteAccess::Denied
    if node.operation == IROp::Move:
        return match node.operand1:
            | none => ByteAccess::Unknown
            | source => bytePermissionPointerAccess(state, source, depth + 1)
    if node.operation == IROp::Binary:
        left := match node.operand1:
            | none => ByteAccess::Unknown
            | source => bytePermissionPointerAccess(state, source, depth + 1)
        if left != ByteAccess::Unknown:
            return left
        return match node.operand2:
            | none => ByteAccess::Unknown
            | source => bytePermissionPointerAccess(state, source, depth + 1)
    if node.operation == IROp::Phi:
        left := match node.operand1:
            | none => ByteAccess::Unknown
            | source => bytePermissionPointerAccess(state, source, depth + 1)
        right := match node.operand2:
            | none => ByteAccess::Unknown
            | source => bytePermissionPointerAccess(state, source, depth + 1)
        if left == ByteAccess::Proven && right == ByteAccess::Proven:
            return ByteAccess::Proven
        if left == ByteAccess::Denied || right == ByteAccess::Denied:
            return ByteAccess::Denied
        return ByteAccess::Unknown
    return ByteAccess::Unknown

fn bytePermissionVariablePermission(state: BytePermissionState, pointers: [PointerFact], pointerIndex: &PointerObjectIndex, variable: int, interval: AnalysisInterval, globals: &MutableIntMap) -> BytePermission:
    objects := analysisResolveObjectsIndexed(pointers, pointerIndex, variable, 0)
    found: bool, mut = false
    permission: BytePermission, mut = bytePermissionUnknown()
    for object in objects:
        part := bytePermissionStateObjectPermission(state, object, interval, globals)
        if found:
            permission = bytePermissionMerge(permission, part)
        else:
            permission = part
            found = true
    return permission

// ── Global and value metadata ──

fn bytePermissionIsString(state: &CompilerState, variable: int) -> bool:
    if variable < 0 || variable >= state.hdfg.variableCount:
        return false
    if variable >= sequenceCount(state.hdfg.variableTypes):
        return false
    rowIndex := match state.hdfg.variableTypes[variable]:
        | none => return false
        | found => found
    if rowIndex < 0 || rowIndex >= sequenceCount(state.types.preGraph.typeRows):
        return false
    typeRow := state.types.preGraph.typeRows[rowIndex]
    return typeRow.kind == TYPE_ROW_BASE && typeRow.data == baseTypeWire(BaseTypeKind::String)

fn bytePermissionStringLength(state: &CompilerState, textIndex: int) -> int:
    if textIndex < 0 || textIndex >= sequenceCount(state.strings):
        return 0
    return strlen(state.strings[textIndex])

fn bytePermissionGlobalObjectSet(state: &CompilerState) -> MutableIntMap:
    objects: MutableIntMap, mut = mutableIntMap()
    for value in state.hdfg.globalVariables.values:
        match value:
            | none => next
            | found => mutableIntMapPut(&mut objects, found, 1)
    return objects

fn bytePermissionGlobalEntries(state: &CompilerState) -> [BytePermissionEntry]:
    entries: [BytePermissionEntry], mut = []
    for value in state.hdfg.globalVariables.values:
        match value:
            | none => next
            | found =>
                mutableFlag := 0
                if found >= 0 && found < sequenceCount(state.hdfg.variableMutable):
                    mutableFlag = state.hdfg.variableMutable[found]
                permission := bytePermissionWritable()
                if bytePermissionIsString(state, found):
                    producer := match intTableGet(&state.hdfgDerived.varProducers, found):
                        | none => -1
                        | present => present
                    producerReadOnly := false
                    if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
                        producerNode := state.hdfg.nodes[producer]
                        if producerNode.operation == IROp::ConstString:
                            producerReadOnly = true
                        else if producerNode.operation != IROp::Alloc && producerNode.operation != IROp::AllocStruct && producerNode.operation != IROp::AllocArray && producerNode.operation != IROp::AllocAt:
                            producerReadOnly = mutableFlag == 0
                    else:
                        producerReadOnly = mutableFlag == 0
                    if producerReadOnly:
                        permission = bytePermissionReadOnly()
                    else if mutableFlag != 0:
                        permission = bytePermissionUnknown()
                entries = bytePermissionEntryStrongUpdate(entries, found, analysisIntervalAll(), permission)
    return entries

// ── Control flow ──

fn bytePermissionPhiSources(state: &CompilerState, phiNode: int) -> [int]:
    sources: [int], mut = []
    if state.typedGraphIndexesReady:
        head := match mutableIntMapGet(&state.phiInputHeadByPhi, phiNode):
            | none => -1
            | found => found
        entry: int, mut = head
        while entry >= 0:
            variable := state.phiInputVariables[entry]
            present := match variable:
                | none => false
                | found => true
            if present:
                source := match variable:
                    | none => 0
                    | found => found
                sources = [...sources, source]
            entry = state.phiInputNext[entry]
        return sources
    for candidate in state.hdfg.nodes:
        for edge in candidate.edges:
            if edge.kind != DFEdgeKind::Data || edge.toNode != phiNode:
                next
            destination := match candidate.destinationVariable:
                | none => -1
                | found => found
            if destination >= 0:
                sources = [...sources, destination]
    return sources

fn bytePermissionTransfer(state: &CompilerState, nodeIndex: int, initialState: BytePermissionState, pointers: [PointerFact], pointerIndex: &PointerObjectIndex, globals: &MutableIntMap, allocCalls: IntTable) -> BytePermissionState:
    node := state.hdfg.nodes[nodeIndex]
    current: BytePermissionState, mut = initialState
    destination := match node.destinationVariable:
        | none => -1
        | found => found
    if node.operation == IROp::ConstString:
        if destination >= 0:
            textIndex := match node.operand1:
                | none => -1
                | found => found
            length := bytePermissionStringLength(state, textIndex)
            interval := analysisIntervalForLength(length)
            current = bytePermissionStateEntryStrongUpdate(current, globals, destination, interval, bytePermissionReadOnly())
    if node.operation == IROp::Alloc || node.operation == IROp::AllocStruct || node.operation == IROp::AllocArray || node.operation == IROp::AllocAt:
        if destination >= 0:
            current = bytePermissionStateEntryStrongUpdate(current, globals, destination, analysisIntervalAll(), bytePermissionWritable())
    if node.operation == IROp::Store:
        target := match node.operand1:
            | none => -1
            | found => found
        source := match node.operand2:
            | none => -1
            | found => found
        if target >= 0 && source >= 0 && bytePermissionIsString(state, target):
            current = bytePermissionStateStrongUpdateFromSources(current, globals, [source], target)
    if node.operation == IROp::Phi:
        if destination >= 0 && bytePermissionIsString(state, destination):
            sources := bytePermissionPhiSources(state, nodeIndex)
            current = bytePermissionStateStrongUpdateFromSources(current, globals, sources, destination)
    if node.operation == IROp::Move:
        if destination >= 0 && bytePermissionIsString(state, destination):
            source := match node.operand1:
                | none => -1
                | found => found
            if source >= 0:
                current = bytePermissionStateStrongUpdateFromSources(current, globals, [source], destination)
    if node.operation == IROp::Call:
        if destination >= 0:
            allocCall := intTableGet(&allocCalls, nodeIndex) != none
            if allocCall:
                current = bytePermissionStateEntryStrongUpdate(current, globals, destination, analysisIntervalAll(), bytePermissionWritable())
            else if bytePermissionIsString(state, destination):
                current = bytePermissionStateEntryStrongUpdate(current, globals, destination, analysisIntervalAll(), bytePermissionUnknown())
    if node.operation != IROp::ConstString && node.operation != IROp::Alloc && node.operation != IROp::AllocStruct && node.operation != IROp::AllocArray && node.operation != IROp::AllocAt && node.operation != IROp::Store && node.operation != IROp::Phi && node.operation != IROp::Move && node.operation != IROp::Call:
        if destination >= 0 && bytePermissionIsString(state, destination):
            current = bytePermissionStateEntryStrongUpdate(current, globals, destination, analysisIntervalAll(), bytePermissionUnknown())
    return current

// ── Summary construction ──

fn bytePermissionEffectEqual(left: BytePermissionSummaryEffect, right: BytePermissionSummaryEffect) -> bool:
    leftParameter := match left.parameter:
        | none => -1
        | found => found
    rightParameter := match right.parameter:
        | none => -1
        | found => found
    return leftParameter == rightParameter && analysisIntervalEqual(left.interval, right.interval) && left.read == right.read && left.write == right.write && analysisPathEquals(left.path, right.path)

fn bytePermissionAccessHashCode(value: ByteAccess) -> int:
    return match value:
        | ByteAccess::Unknown => 0
        | ByteAccess::Possible => 1
        | ByteAccess::Proven => 2
        | ByteAccess::Denied => 3

fn bytePermissionEffectKeyHash(effect: BytePermissionSummaryEffect) -> int:
    modulus : int = 1000000007
    hash: int, mut = 17
    parameter := match effect.parameter:
        | none => -1
        | found => found
    hash = (hash * 31 + parameter) % modulus
    hash = (hash * 31 + effect.interval.low) % modulus
    hash = (hash * 31 + effect.interval.high) % modulus
    hash = (hash * 31 + bytePermissionAccessHashCode(effect.read)) % modulus
    hash = (hash * 31 + bytePermissionAccessHashCode(effect.write)) % modulus
    return hash

fn bytePermissionEffectKeyEqual(left: BytePermissionSummaryEffect, right: BytePermissionSummaryEffect) -> bool:
    leftParameter := match left.parameter:
        | none => -1
        | found => found
    rightParameter := match right.parameter:
        | none => -1
        | found => found
    return leftParameter == rightParameter && analysisIntervalEqual(left.interval, right.interval) && left.read == right.read && left.write == right.write

// Both an explicit unknown path and an empty path (no branch conditions) are
// the top of the path predicate lattice for an effect key: the effect is not
// restricted to any subset of paths. Concrete path refinements for that key
// add no semantic information once a top entry exists.
fn bytePermissionEffectPathTop(effect: BytePermissionSummaryEffect) -> bool:
    return effect.path.unknown || sequenceCount(effect.path.atoms) == 0

fn bytePermissionEffectAccumulatorHasTop(accumulator: &BytePermissionEffectAccumulator, effect: BytePermissionSummaryEffect) -> bool:
    keyHash := bytePermissionEffectKeyHash(effect)
    entry := match mutableIntMapGet(&accumulator.headByTopKey, keyHash):
        | none => -1
        | found => found
    while entry >= 0:
        if bytePermissionEffectKeyEqual(accumulator.effects[entry], effect):
            return true
        entry = accumulator.nextByTop[entry]
    return false

fn bytePermissionEffectHash(effect: BytePermissionSummaryEffect) -> int:
    modulus : int = 1000000007
    hash: int, mut = 17
    parameter := match effect.parameter:
        | none => -1
        | found => found
    hash = (hash * 31 + parameter) % modulus
    hash = (hash * 31 + effect.interval.low) % modulus
    hash = (hash * 31 + effect.interval.high) % modulus
    hash = (hash * 31 + bytePermissionAccessHashCode(effect.read)) % modulus
    hash = (hash * 31 + bytePermissionAccessHashCode(effect.write)) % modulus
    if effect.path.unknown:
        hash = (hash * 31 + 1) % modulus
    else:
        hash = (hash * 31 + 2) % modulus
        hash = (hash * 31 + sequenceCount(effect.path.atoms)) % modulus
        for atom in effect.path.atoms:
            hash = (hash * 31 + atom.matchNode) % modulus
            hash = (hash * 31 + atom.row) % modulus
            if atom.taken:
                hash = (hash * 31 + 1) % modulus
            else:
                hash = (hash * 31) % modulus
    return hash

fn bytePermissionEffectAccumulatorOf(effects: [BytePermissionSummaryEffect]) -> BytePermissionEffectAccumulator:
    copied: [BytePermissionSummaryEffect], mut = [...[], ...effects]
    head: MutableIntMap, mut = mutableIntMap()
    next: [int], mut = []
    topHead: MutableIntMap, mut = mutableIntMap()
    topNext: [int], mut = []
    for index in 0..sequenceCount(copied):
        hash := bytePermissionEffectHash(copied[index])
        previous := match mutableIntMapGet(&head, hash):
            | none => -1
            | found => found
        next = [...next, previous]
        mutableIntMapPut(&mut head, hash, index)
        topNext = [...topNext, -1]
        if bytePermissionEffectPathTop(copied[index]):
            keyHash := bytePermissionEffectKeyHash(copied[index])
            previousTop := match mutableIntMapGet(&topHead, keyHash):
                | none => -1
                | found => found
            topNext[index] = previousTop
            mutableIntMapPut(&mut topHead, keyHash, index)
    return <effects: copied, headByHash: head, nextByEffect: next, headByTopKey: topHead, nextByTop: topNext>

fn bytePermissionEffectAccumulatorAdd(accumulator: &mut BytePermissionEffectAccumulator, effect: BytePermissionSummaryEffect) -> bool:
    if bytePermissionEffectAccumulatorHasTop(accumulator, effect):
        return false
    hash := bytePermissionEffectHash(effect)
    entry := match mutableIntMapGet(&accumulator.headByHash, hash):
        | none => -1
        | found => found
    while entry >= 0:
        existing := accumulator.effects[entry]
        if bytePermissionEffectEqual(existing, effect):
            merged: BytePermissionSummaryEffect = <
                parameter: existing.parameter
                interval: existing.interval
                read: byteAccessMerge(existing.read, effect.read)
                write: byteAccessMerge(existing.write, effect.write)
                path: existing.path
            >
            if bytePermissionEffectEqual(merged, existing) == false:
                accumulator.effects[entry] = merged
                return true
            return false
        entry = accumulator.nextByEffect[entry]
    index := sequenceCount(accumulator.effects)
    accumulator.effects = [...accumulator.effects, effect]
    accumulator.nextByEffect = [...accumulator.nextByEffect, entry]
    accumulator.nextByTop = [...accumulator.nextByTop, -1]
    if bytePermissionEffectPathTop(effect):
        keyHash := bytePermissionEffectKeyHash(effect)
        previousTop := match mutableIntMapGet(&accumulator.headByTopKey, keyHash):
            | none => -1
            | found => found
        accumulator.nextByTop[index] = previousTop
        mutableIntMapPut(&mut accumulator.headByTopKey, keyHash, index)
    mutableIntMapPut(&mut accumulator.headByHash, hash, index)
    return true

fn bytePermissionSummaryCompactTop(accumulator: &BytePermissionEffectAccumulator) -> [BytePermissionSummaryEffect]:
    result: [BytePermissionSummaryEffect], mut = []
    for index in 0..sequenceCount(accumulator.effects):
        effect := accumulator.effects[index]
        if bytePermissionEffectPathTop(effect) || bytePermissionEffectAccumulatorHasTop(accumulator, effect) == false:
            result = [...result, effect]
    return result

fn bytePermissionEmptySummaries(state: &CompilerState) -> [BytePermissionSummary]:
    count := sequenceCount(state.hdfg.dataflowFunctionStarts)
    summaries: [BytePermissionSummary], mut = []
    for index in 0..count:
        summaries = [...summaries, <functionIndex: index, effects: []>]
    return summaries

fn bytePermissionSummaryDirectEffectsOfFunction(state: &CompilerState, nodeStates: [AnalysisNodeState], pointers: [PointerFact], pointerIndex: &PointerObjectIndex, functionIndex: int, allocCalls: IntTable, globals: &MutableIntMap, unsafeRanges: [AnalysisNodeRange]) -> BytePermissionScanResult:
    effects: [BytePermissionSummaryEffect], mut = []
    obligations: [BytePermissionObligation], mut = []
    start := analysisFunctionStart(state, functionIndex)
    count := analysisFunctionCount(state, functionIndex)
    for position in start..start + count:
        if position < 0 || position >= sequenceCount(state.hdfg.nodes):
            break
        node := state.hdfg.nodes[position]
        if analysisNodeInRanges(unsafeRanges, position) == false:
            isWrite: bool, mut = false
            if node.operation == IROp::StorePtr || node.operation == IROp::StoreIndex || node.operation == IROp::StoreIndexVar || node.operation == IROp::StoreField:
                isWrite = true
            if isWrite:
                target := match node.operand1:
                    | none => -1
                    | found => found
                if target >= 0:
                    accessInterval := bytePermissionAccessInterval(state, position, allocCalls)
                    pointerAccess: ByteAccess, mut = ByteAccess::Proven
                    if node.operation == IROp::StorePtr:
                        pointerAccess = bytePermissionPointerAccess(state, target, 0)
                        if pointerAccess != ByteAccess::Proven:
                            for pathState in nodeStates[position - start].paths:
                                obligations = bytePermissionObligationAdd(obligations, position, target, accessInterval, pointerAccess, bytePermissionWriteMessage(pointerAccess))
                    objects := analysisResolveObjectsIndexed(pointers, pointerIndex, target, 0)
                    hasParameter: bool, mut = false
                    for object in objects:
                        parameter := analysisParameterPosition(state, functionIndex, object)
                        match parameter:
                            | none => next
                            | found =>
                                hasParameter = true
                                for pathState in nodeStates[position - start].paths:
                                    effects = [...effects, <
                                        parameter: found
                                        interval: accessInterval
                                        read: ByteAccess::Denied
                                        write: ByteAccess::Proven
                                        path: pathState.path
                                    >]
                    if hasParameter == false:
                        for pathState in nodeStates[position - start].paths:
                            permission := bytePermissionVariablePermission(bytePermissionFrameState(pathState), pointers, pointerIndex, target, accessInterval, globals)
                            denied := permission.write != ByteAccess::Proven
                            if node.operation == IROp::StorePtr:
                                if pointerAccess == ByteAccess::Proven:
                                    denied = permission.write == ByteAccess::Denied
                                else:
                                    denied = false
                            if denied:
                                obligations = bytePermissionObligationAdd(obligations, position, target, accessInterval, permission.write, bytePermissionWriteMessage(permission.write))
            isRead: bool, mut = false
            if node.operation == IROp::Deref || node.operation == IROp::LoadField || node.operation == IROp::LoadIndex || node.operation == IROp::LoadIndexVar:
                isRead = true
            if isRead:
                target := match node.operand1:
                    | none => -1
                    | found => found
                if target >= 0:
                    objects := analysisResolveObjectsIndexed(pointers, pointerIndex, target, 0)
                    accessInterval := bytePermissionAccessInterval(state, position, allocCalls)
                    for object in objects:
                        parameter := analysisParameterPosition(state, functionIndex, object)
                        match parameter:
                            | none => next
                            | found =>
                                for pathState in nodeStates[position - start].paths:
                                    effects = [...effects, <
                                        parameter: found
                                        interval: accessInterval
                                        read: ByteAccess::Proven
                                        write: ByteAccess::Denied
                                        path: pathState.path
                                    >]
    return <effects: effects, obligations: obligations>

fn bytePermissionSummaryCallEffectsOfFunction(cache: &mut PointerAnalysisCache, state: &CompilerState, nodeStates: [AnalysisNodeState], summaries: [BytePermissionSummary], functionIndex: int, unsafeRanges: [AnalysisNodeRange]) -> [BytePermissionSummaryEffect]:
    effects: [BytePermissionSummaryEffect], mut = []
    start := analysisFunctionStart(state, functionIndex)
    count := analysisFunctionCount(state, functionIndex)
    for position in start..start + count:
        if position < 0 || position >= sequenceCount(state.hdfg.nodes):
            break
        node := state.hdfg.nodes[position]
        if analysisNodeInRanges(unsafeRanges, position) == false && node.operation == IROp::Call:
            callees := propertyCallCalleeFunctionsOf(cache, state, position)
            for callee in callees:
                if callee < 0 || callee >= sequenceCount(summaries):
                    next
                for calleeEffect in summaries[callee].effects:
                    parameter := match calleeEffect.parameter:
                        | none => -1
                        | found => found
                    if parameter < 0:
                        next
                    arguments := state.hdfg.nodeArguments[position]
                    if parameter >= sequenceCount(arguments):
                        next
                    actual := arguments[parameter]
                    callerParameter := analysisParameterPosition(state, functionIndex, actual)
                    match callerParameter:
                        | none => next
                        | found =>
                            for pathState in nodeStates[position - start].paths:
                                effectPath := analysisPathExtend(pathState.path, calleeEffect.path)
                                if sequenceCount(effectPath.atoms) > 16:
                                    effectPath = analysisPathUnknown()
                                effects = [...effects, <
                                    parameter: found
                                    interval: calleeEffect.interval
                                    read: calleeEffect.read
                                    write: calleeEffect.write
                                    path: effectPath
                                >]
    return effects

// ── Solver and obligations ──

fn bytePermissionWriteMessage(access: ByteAccess) -> string:
    return match access:
        | ByteAccess::Denied => "byte permission: write to read-only memory"
        | ByteAccess::Unknown => "byte permission: write permission is unknown"
        | ByteAccess::Possible => "byte permission: write permission is only possible"
        | ByteAccess::Proven => "byte permission: write permission is proven"

fn bytePermissionObligationAdd(obligations: [BytePermissionObligation], node: int, object: int, interval: AnalysisInterval, access: ByteAccess, reason: string) -> [BytePermissionObligation]:
    detail: AnalysisObligation = <
        node: node
        subject: object
        interval: interval
        reason: reason
    >
    for existing in obligations:
        if analysisObligationEqual(existing.detail, detail) && existing.access == access:
            return obligations
    return [...obligations, <
        detail: detail
        access: access
    >]

fn bytePermissionTargetIsParameter(state: &CompilerState, functionIndex: int, pointers: [PointerFact], pointerIndex: &PointerObjectIndex, variable: int) -> bool:
    objects := analysisResolveObjectsIndexed(pointers, pointerIndex, variable, 0)
    for object in objects:
        parameter := analysisParameterPosition(state, functionIndex, object)
        match parameter:
            | none => next
            | found => return true
    return false

fn bytePermissionCallObligations(cache: &mut PointerAnalysisCache, state: &CompilerState, nodeStates: [AnalysisNodeState], pointers: [PointerFact], pointerIndex: &PointerObjectIndex, summaries: [BytePermissionSummary], functionIndex: int, globals: &MutableIntMap, unsafeRanges: [AnalysisNodeRange]) -> [BytePermissionObligation]:
    obligations: [BytePermissionObligation], mut = []
    start := analysisFunctionStart(state, functionIndex)
    count := analysisFunctionCount(state, functionIndex)
    for position in start..start + count:
        if position < 0 || position >= sequenceCount(state.hdfg.nodes):
            break
        node := state.hdfg.nodes[position]
        if node.operation == IROp::Call && analysisNodeInRanges(unsafeRanges, position) == false:
            callees := propertyCallCalleeFunctionsOf(cache, state, position)
            for callee in callees:
                if callee < 0 || callee >= sequenceCount(summaries):
                    next
                arguments := state.hdfg.nodeArguments[position]
                for effect in summaries[callee].effects:
                    parameter := match effect.parameter:
                        | none => -1
                        | found => found
                    if parameter < 0 || parameter >= sequenceCount(arguments):
                        next
                    actual := arguments[parameter]
                    if bytePermissionTargetIsParameter(state, functionIndex, pointers, pointerIndex, actual):
                        next
                    for pathState in nodeStates[position - start].paths:
                        permission := bytePermissionVariablePermission(bytePermissionFrameState(pathState), pointers, pointerIndex, actual, effect.interval, globals)
                        if effect.write != ByteAccess::Denied && permission.write != ByteAccess::Proven:
                            obligations = bytePermissionObligationAdd(obligations, position, actual, effect.interval, permission.write, "call may write parameter")
                        if effect.read == ByteAccess::Proven && permission.read != ByteAccess::Proven:
                            obligations = bytePermissionObligationAdd(obligations, position, actual, effect.interval, permission.read, "call may read parameter")
    return obligations

fn bytePermissionFactsOfNodeStates(state: &CompilerState, nodeStates: [AnalysisNodeState], functionIndex: int) -> [BytePermissionFact]:
    accumulator: BytePermissionFactAccumulator, mut = <facts: [], headByVariable: mutableIntMap(), nextByFact: []>
    sharedGlobals: [BytePermissionEntry], mut = []
    sawShared := false
    start := analysisFunctionStart(state, functionIndex)
    count := analysisFunctionCount(state, functionIndex)
    for position in start..start + count:
        if position < 0 || position >= sequenceCount(state.hdfg.nodes):
            break
        for pathState in nodeStates[position - start].paths:
            frameState := bytePermissionFrameState(pathState)
            if frameState.globalsShared:
                if sawShared == false:
                    sharedGlobals = frameState.globals
                    sawShared = true
            else:
                for entry in frameState.globals:
                    bytePermissionFactAccumulatorAddEntry(&mut accumulator, state, entry)
            for entry in frameState.locals:
                bytePermissionFactAccumulatorAddEntry(&mut accumulator, state, entry)
    if sawShared:
        for entry in sharedGlobals:
            bytePermissionFactAccumulatorAddEntry(&mut accumulator, state, entry)
    return accumulator.facts

fn bytePermissionFunctionIndex(state: &CompilerState, variable: int) -> int?:
    return propertyPointerFunctionOf(state, variable)

fn bytePermissionSpan(state: &CompilerState, node: int) -> Span:
    if node >= 0 && node < sequenceCount(state.hdfgDerived.nodeSources):
        match state.hdfgDerived.nodeSources[node]:
            | none => none
            | found => return found
    return emptySpan()

fn bytePermissionFunctionNamed(state: &CompilerState, functionIndex: int, name: string) -> bool:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return false
    nameIndex := state.types.preGraph.functions[functionIndex].name
    if nameIndex < 0 || nameIndex >= sequenceCount(state.strings):
        return false
    return strcmp(state.strings[nameIndex], name) == 0

fn bytePermissionCallTargetsNamed(cache: &mut PointerAnalysisCache, state: &CompilerState, nodeIndex: int, name: string) -> bool:
    if nodeIndex < 0 || nodeIndex >= sequenceCount(state.hdfg.nodes):
        return false
    for callee in propertyCallCalleeFunctionsOf(cache, state, nodeIndex):
        if bytePermissionFunctionNamed(state, callee, name):
            return true
    calleeVariable := match state.hdfg.nodes[nodeIndex].operand1:
        | none => -1
        | found => found
    if calleeVariable < 0:
        return false
    producer := match intTableGet(&state.hdfgDerived.varProducers, calleeVariable):
        | none => -1
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return false
    producerNode := state.hdfg.nodes[producer]
    if producerNode.operation != IROp::Fnaddr:
        return false
    functionIndex := match producerNode.operand1:
        | none => -1
        | found => found
    return bytePermissionFunctionNamed(state, functionIndex, name)

type BytePermissionSolverContext = <
    state: &CompilerState
    functionIndex: int
    pointers: [PointerFact]
    pointerIndex: &PointerObjectIndex
    globals: &MutableIntMap
    allocCalls: IntTable
    loopHeaders: MutableIntMap
>

fn bytePermissionSolverTransfer(nodeIndex: int, value: BytePermissionState, context: BytePermissionSolverContext) -> BytePermissionState:
    return bytePermissionTransfer(context.state, nodeIndex, value, context.pointers, context.pointerIndex, context.globals, context.allocCalls)

fn bytePermissionSolverSuccessors(nodeIndex: int, context: BytePermissionSolverContext) -> [AnalysisEdge]:
    return analysisSuccessors(context.state, context.functionIndex, nodeIndex)

fn bytePermissionSolverWidenPath(nodeIndex: int, context: BytePermissionSolverContext) -> bool:
    return mutableIntMapHas(&context.loopHeaders, nodeIndex)

fn bytePermissionAnalyzeFunction(state: &CompilerState, pointers: [PointerFact], pointerIndex: &PointerObjectIndex, functionIndex: int, globalEntries: [BytePermissionEntry], globals: &MutableIntMap, allocCalls: IntTable, loopHeaders: MutableIntMap) -> BytePermissionFunctionAnalysis:
    start := analysisFunctionStart(state, functionIndex)
    count := analysisFunctionCount(state, functionIndex)
    if start < 0 || count <= 0:
        return <
            nodeStates: []
            facts: []
        >
    states: [AnalysisNodeState], mut = analysisEmptyNodeStates(count)
    initial: BytePermissionState = <globals: globalEntries, locals: [], globalsShared: true>
    context: BytePermissionSolverContext = <
        state: state
        functionIndex: functionIndex
        pointers: pointers
        pointerIndex: pointerIndex
        globals: globals
        allocCalls: allocCalls
        loopHeaders: loopHeaders
    >
    callbacks: AnalysisSolverCallbacks = <
        transfer: bytePermissionSolverTransfer
        successors: bytePermissionSolverSuccessors
        widenPath: bytePermissionSolverWidenPath
        merge: bytePermissionStatesMergeValue
        equal: bytePermissionStatesEqual
    >
    states = analysisSolveNodeStates(states, [start], start, initial, callbacks, context)
    return <
        nodeStates: states
        facts: bytePermissionFactsOfNodeStates(state, states, functionIndex)
    >

@[!pub]
fn bytePermissionAllocCallsOf(cache: &mut PointerAnalysisCache, state: &CompilerState) -> IntTable:
    allocCalls: IntTable, mut = newIntTable()
    for nodeIndex in 0..sequenceCount(state.hdfg.nodes):
        if state.hdfg.nodes[nodeIndex].operation == IROp::Call && bytePermissionCallTargetsNamed(cache, state, nodeIndex, "alloc"):
            intTableSet(&mut allocCalls, nodeIndex, 1)
    return allocCalls

fn bytePermissionAnalyze(cache: &mut PointerAnalysisCache, state: &CompilerState, pointers: [PointerFact]) -> BytePermissionAnalysis:
    functionCount := sequenceCount(state.hdfg.dataflowFunctionStarts)
    allocCalls := bytePermissionAllocCallsOf(cache, state)
    pointerIndex := pointerObjectIndexOf(pointers)
    loopHeaders := mutableIntMap()
    for subgraph in state.hdfg.subgraphs:
        if subgraph.kind == SubgraphKind::Loop || subgraph.kind == SubgraphKind::For:
            mutableIntMapPut(&mut loopHeaders, subgraph.enter, 1)
    globalEntries := bytePermissionGlobalEntries(state)
    globals := bytePermissionGlobalObjectSet(state)
    results: [BytePermissionFunctionAnalysis], mut = []
    for functionIndex in 0..functionCount:
        result := bytePermissionAnalyzeFunction(state, pointers, &pointerIndex, functionIndex, globalEntries, &globals, allocCalls, loopHeaders)
        results = [...results, result]
    summaries := bytePermissionEmptySummaries(state)
    scanResults: [BytePermissionScanResult], mut = []
    for functionIndex in 0..functionCount:
        scanResults = [...scanResults, <effects: [], obligations: []>]
    callerIndex := analysisCallerIndexBuild(cache, state)
    unsafeRanges := analysisUnsafeRanges(state)
    for functionIndex in 0..functionCount:
        direct := bytePermissionSummaryDirectEffectsOfFunction(state, results[functionIndex].nodeStates, pointers, &pointerIndex, functionIndex, allocCalls, &globals, unsafeRanges)
        scanResults = replaceItem(scanResults, functionIndex, <effects: [], obligations: direct.obligations>)
        directAccumulator: BytePermissionEffectAccumulator, mut = bytePermissionEffectAccumulatorOf(summaries[functionIndex].effects)
        directChanged: bool, mut = false
        for effect in direct.effects:
            if bytePermissionEffectAccumulatorAdd(&mut directAccumulator, effect):
                directChanged = true
        compactedDirect: [BytePermissionSummaryEffect] = bytePermissionSummaryCompactTop(&directAccumulator)
        if sequenceCount(compactedDirect) != sequenceCount(directAccumulator.effects):
            directAccumulator.effects = compactedDirect
            directChanged = true
        if directChanged:
            summaries = replaceItem(summaries, functionIndex, <functionIndex: functionIndex, effects: directAccumulator.effects>)
    worklist: AnalysisWorklist, mut = analysisWorklistNew()
    for functionIndex in callerIndex.callFunctions:
        analysisWorklistPush(&mut worklist, functionIndex)
    while analysisWorklistEmpty(&worklist) == false:
        popped := match analysisWorklistPop(&mut worklist):
            | none => -1
            | found => found
        if popped >= 0 && popped < sequenceCount(results):
            callEffects := bytePermissionSummaryCallEffectsOfFunction(cache, state, results[popped].nodeStates, summaries, popped, unsafeRanges)
            callAccumulator: BytePermissionEffectAccumulator, mut = bytePermissionEffectAccumulatorOf(summaries[popped].effects)
            summaryChanged: bool, mut = false
            for effect in callEffects:
                if bytePermissionEffectAccumulatorAdd(&mut callAccumulator, effect):
                    summaryChanged = true
            compactedCall: [BytePermissionSummaryEffect] = bytePermissionSummaryCompactTop(&callAccumulator)
            if sequenceCount(compactedCall) != sequenceCount(callAccumulator.effects):
                callAccumulator.effects = compactedCall
                summaryChanged = true
            if summaryChanged:
                summaries = replaceItem(summaries, popped, <functionIndex: popped, effects: callAccumulator.effects>)
                for caller in analysisCallerIndexCallersOf(&callerIndex, popped):
                    analysisWorklistPush(&mut worklist, caller)
    factAccumulator: BytePermissionFactAccumulator, mut = <facts: [], headByVariable: mutableIntMap(), nextByFact: []>
    obligationAccumulator: BytePermissionObligationAccumulator, mut = <obligations: [], headByNode: mutableIntMap(), nextByObligation: []>
    for resultIndex in 0..sequenceCount(results):
        result := results[resultIndex]
        for fact in result.facts:
            bytePermissionFactAccumulatorAdd(&mut factAccumulator, fact)
        for obligation in scanResults[resultIndex].obligations:
            bytePermissionObligationAccumulatorAdd(&mut obligationAccumulator, obligation)
        callObligations := bytePermissionCallObligations(cache, state, result.nodeStates, pointers, &pointerIndex, summaries, resultIndex, &globals, unsafeRanges)
        for obligation in callObligations:
            bytePermissionObligationAccumulatorAdd(&mut obligationAccumulator, obligation)
    facts := factAccumulator.facts
    obligations := obligationAccumulator.obligations
    diagnostics: [Diagnostic], mut = []
    for obligation in obligations:
        span := bytePermissionSpan(state, obligation.detail.node)
        diagnostic := diagnosticOf(DiagnosticSeverity::Error, ErrorCode::BPermission, obligation.detail.reason, span)
        diagnostics = [...diagnostics, diagnostic]
    return <
        facts: facts
        summaries: summaries
        obligations: obligations
        diagnostics: diagnostics
    >

fn bytePermissionFactAccumulatorAddEntry(accumulator: &mut BytePermissionFactAccumulator, state: &CompilerState, entry: BytePermissionEntry):
    object := entry.object
    found := match mutableIntMapGet(&accumulator.headByVariable, object):
        | none => -1
        | value => value
    while found >= 0:
        existing := accumulator.facts[found]
        if analysisIntervalEqual(existing.interval, entry.interval):
            merged := bytePermissionMerge(existing.permission, entry.permission)
            if bytePermissionEqual(merged, existing.permission) == false:
                accumulator.facts[found] = <
                    variable: existing.variable
                    functionIndex: existing.functionIndex
                    interval: existing.interval
                    permission: merged
                >
            return
        found = accumulator.nextByFact[found]
    index := sequenceCount(accumulator.facts)
    accumulator.facts = [...accumulator.facts, <
        variable: object
        functionIndex: bytePermissionFunctionIndex(state, object)
        interval: entry.interval
        permission: entry.permission
    >]
    accumulator.nextByFact = [...accumulator.nextByFact, found]
    mutableIntMapPut(&mut accumulator.headByVariable, object, index)

fn bytePermissionFactAccumulatorAdd(accumulator: &mut BytePermissionFactAccumulator, fact: BytePermissionFact):
    entry := match mutableIntMapGet(&accumulator.headByVariable, fact.variable):
        | none => -1
        | found => found
    while entry >= 0:
        existing := accumulator.facts[entry]
        if analysisIntervalEqual(existing.interval, fact.interval):
            merged := bytePermissionMerge(existing.permission, fact.permission)
            if bytePermissionEqual(merged, existing.permission) == false:
                accumulator.facts[entry] = <
                    variable: existing.variable
                    functionIndex: existing.functionIndex
                    interval: existing.interval
                    permission: merged
                >
            return
        entry = accumulator.nextByFact[entry]
    index := sequenceCount(accumulator.facts)
    accumulator.facts = [...accumulator.facts, fact]
    accumulator.nextByFact = [...accumulator.nextByFact, entry]
    mutableIntMapPut(&mut accumulator.headByVariable, fact.variable, index)

fn bytePermissionObligationAccumulatorAdd(accumulator: &mut BytePermissionObligationAccumulator, obligation: BytePermissionObligation):
    node := obligation.detail.node
    entry := match mutableIntMapGet(&accumulator.headByNode, node):
        | none => -1
        | found => found
    while entry >= 0:
        existing := accumulator.obligations[entry]
        if analysisObligationEqual(existing.detail, obligation.detail) && existing.access == obligation.access:
            return
        entry = accumulator.nextByObligation[entry]
    index := sequenceCount(accumulator.obligations)
    accumulator.obligations = [...accumulator.obligations, obligation]
    accumulator.nextByObligation = [...accumulator.nextByObligation, entry]
    mutableIntMapPut(&mut accumulator.headByNode, node, index)
