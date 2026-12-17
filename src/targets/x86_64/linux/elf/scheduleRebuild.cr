// === scheduleRebuild.cr ===
// x86-64 target facts derived from the typed v13 graph.
//
// v13 carries semantic nodes, not target widths or allocation extents. These
// helpers read the typed program and its x86 layout mapping when a backend needs
// the physical size of a pointer access or allocation. They are pure functions
// of the explicit program state.

fn corearchPtrPointee(state: &CorearchProgram, variable: int) -> int:
    if variable < 0:
        return backendIntType()
    ti := corearchVariableTypeRow(state, variable)
    typeId := match ti:
        | none => return backendIntType()
        | found => found
    row := match corearchTypeRowAt(state, typeId):
        | none => return backendIntType()
        | found => found
    if row.kind == TYP_PTR || row.kind == TYP_REF:
        return row.data
    return backendIntType()

fn corearchNodAccessWidth(state: &CorearchProgram, nodeIndex: int) -> int:
    tid := corearchNodeTypeRow(state, nodeIndex)
    if tid != none:
        found := match tid:
            | none => -1
            | found => found
        width := corearchMpSize(state, found)
        if width > 0:
            return width
    node := match corearchNodeAt(state, nodeIndex):
        | none => return corearchMpStride(state, backendIntType())
        | found => found
    first := match node.operand1:
        | none => -1
        | found => found
    width := corearchMpSize(state, corearchPtrPointee(state, first))
    if width <= 0:
        return corearchMpStride(state, backendIntType())
    return width

fn corearchNodAllocStride(state: &CorearchProgram, nodeIndex: int, destination: int) -> int:
    tid := corearchNodeTypeRow(state, nodeIndex)
    if tid != none:
        typeId := match tid:
            | none => -1
            | found => found
        rowOpt := corearchTypeRowAt(state, typeId)
        if rowOpt != none:
            row := match rowOpt:
                | none => <kind: 0, data: 0, extra: 0>
                | found => found
            if row.kind == TYP_ARRAY || row.kind == TYP_SLICE:
                return corearchMpStride(state, row.data)
    variableType := corearchVariableTypeRow(state, destination)
    if variableType != none:
        typeId := match variableType:
            | none => -1
            | found => found
        rowOpt := corearchTypeRowAt(state, typeId)
        if rowOpt != none:
            row := match rowOpt:
                | none => <kind: 0, data: 0, extra: 0>
                | found => found
            if row.kind == TYP_ARRAY || row.kind == TYP_SLICE:
                return corearchMpStride(state, row.data)
    return corearchMpStride(state, backendIntType())

fn corearchAllocSizeOfVar(state: &CorearchProgram, variable: int) -> int:
    if variable < 0:
        return 0
    for nodeIndex in 0..sequenceCount(state.program.nodes):
        node := state.program.nodes[nodeIndex]
        destination := match node.destinationVariable:
            | none => next
            | found => found
        if destination != variable:
            next
        if node.operation == IROp::AllocArray:
            count := match node.auxiliary:
                | none => 0
                | found => found
            if count <= 0:
                return 0
            return count * corearchNodAllocStride(state, nodeIndex, variable)
        if node.operation == IROp::AllocStruct:
            count := match node.auxiliary:
                | none => 0
                | found => found
            if count <= 0:
                return 0
            return count * corearchMpStride(state, backendIntType())
    return 0

fn corearchNodRuntimeBoundSize(state: &CorearchProgram, nodeIndex: int) -> int?:
    // v13 does not serialize the old runtime-bound feature word. A backend that
    // needs a bound derives it from the typed allocation graph instead.
    return 0
