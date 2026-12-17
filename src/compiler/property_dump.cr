// === property_dump.cr ===
// Optional pointer-property dumps used by the cir and completeness-selftest debug flags.

fn pointerKindText(kind: PropertyPointerKind) -> string:
    return match kind:
        | PropertyPointerKind::Unknown => "unknown"
        | PropertyPointerKind::Reference => "reference"
        | PropertyPointerKind::Pointer => "pointer"
        | PropertyPointerKind::Slice => "slice"

fn propertyIntText(value: int?) -> string:
    return match value:
        | none => "-"
        | found => intStr(found)

fn dumpPointerFacts(state: &CompilerState, property: &PropertyFacts):
    for pointer in property.pointers:
        line: mut = "property pointer v" + intStr(pointer.variable) + " kind=" + pointerKindText(pointer.kind) + " points="
        for target in pointer.pointsTo:
            line = line + " " + intStr(target)
        writeOut(line + "\n")
    for variable in 0..state.hdfg.variableCount:
        typeRow: int?, mut = none
        if variable < sequenceCount(state.hdfg.variableTypes):
            typeRow = state.hdfg.variableTypes[variable]
        typeKind: int, mut = -1
        typeRowIndex: int, mut = -1
        typeData: int, mut = -1
        match typeRow:
            | none => next
            | row =>
                typeRowIndex = row
                if row >= 0 && row < sequenceCount(state.types.preGraph.typeRows):
                    typeKind = state.types.preGraph.typeRows[row].kind
                    typeData = state.types.preGraph.typeRows[row].data
        producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
            | none => -1
            | found => found
        bindingCount := 0
        if variable < sequenceCount(state.hdfgDerived.variableBindingCount):
            bindingCount = state.hdfgDerived.variableBindingCount[variable]
        writeOut("property variable v" + intStr(variable) + " typeRow=" + intStr(typeRowIndex) + " typeKind=" + intStr(typeKind) + " typeData=" + intStr(typeData) + " producer=" + intStr(producer) + " binding=" + intStr(bindingCount) + "\n")
    for nodeIndex in 0..sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        writeOut("property node n" + intStr(nodeIndex) + " dest=" + propertyIntText(node.destinationVariable) + " op1=" + propertyIntText(node.operand1) + " op2=" + propertyIntText(node.operand2) + " op3=" + propertyIntText(node.operand3) + " aux=" + propertyIntText(node.auxiliary) + "\n")
