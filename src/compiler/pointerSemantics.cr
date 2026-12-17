// === pointerSemantics.cr ===
// Pointer semantics beyond a target address: provenance root, element offset,
// object extent and the access span of a dereference. All quantities are in
// semantic elements, never target bytes. A target layout maps an access to
// bytes and selects a machine instruction; it does not define these rules.

POINTER_SEMANTICS_OFFSET_UNKNOWN : int = -999999999

type PointerSemanticsValue = <
    provenance: [int]
    mode: int
    offset: int
>

fn pointerSemanticsValueEmpty() -> PointerSemanticsValue:
    return <provenance: [], mode: 0, offset: POINTER_SEMANTICS_OFFSET_UNKNOWN>

fn pointerSemanticsIntOrUnknown(value: int?) -> int:
    return match value:
        | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
        | found => found

fn pointerSemanticsDefaultSpan() -> Span:
    return <start: <file: 0, line: 1, column: 1>, end: <file: 0, line: 1, column: 1>>

fn pointerSemanticsNodeSpan(state: &CompilerState, nodeIndex: int) -> Span:
    if nodeIndex >= 0 && nodeIndex < sequenceCount(state.hdfgDerived.nodeSources):
        source := state.hdfgDerived.nodeSources[nodeIndex]
        match source:
            | none => next
            | found => return found
    return pointerSemanticsDefaultSpan()

fn pointerSemanticsNamedFieldCount(state: &CompilerState, nameIndex: int) -> int:
    for info in state.types.preGraph.structs:
        if info.name == nameIndex:
            count := sequenceCount(info.fieldNames)
            if count > 0:
                return count
            return 1
    return 1

// Semantic cell span of a value of a type row. Arrays and tuples are contiguous
// storage, a named relation covers its fields, and a sequence value is the
// two-field record `<data, length>`. Scalar values occupy one cell.
fn pointerSemanticsTypeSpan(state: &CompilerState, rowIndex: int) -> int:
    if rowIndex < 0 || rowIndex >= sequenceCount(state.types.preGraph.typeRows):
        return -1
    row := state.types.preGraph.typeRows[rowIndex]
    if row.kind == TYPE_ROW_ARRAY:
        elementSpan := pointerSemanticsTypeSpan(state, row.data)
        if elementSpan < 0:
            return -1
        if row.extra > 0:
            return elementSpan * row.extra
        return 1
    if row.kind == TYPE_ROW_SLICE:
        return 2
    if row.kind == TYPE_ROW_TUPLE:
        if row.data > 0:
            return row.data
        return 1
    if row.kind == TYPE_ROW_RELATION:
        if row.data > 0:
            return row.data
        return 1
    if row.kind == TYPE_ROW_NAMED:
        return pointerSemanticsNamedFieldCount(state, row.data)
    return 1

// The element type of a sequence/array object. A declared type row can carry
// it directly. A sequence built by the lowering has a uniform element type in
// the stores, so a literal sequence also answers its element type without
// forcing a byte layout or an address calculation.
// Integer constant value of a variable, following constants and constant
// arithmetic. A dynamic value returns none; it is not assumed to be zero.
fn pointerSemanticsConstantValue(state: &mut CompilerState, variable: int, depth: int) -> int?:
    if depth > 8:
        return none
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => return none
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return none
    node := state.hdfg.nodes[producer]
    if node.operation == IROp::Const:
        textIndex := match node.operand1:
            | none => -1
            | found => found
        if textIndex < 0:
            return none
        literal := match decimalLiteralOf(state, textIndex):
            | none => return none
            | found => found
        if literal.scale == 0:
            return literal.unscaled
        return none
    if node.operation == IROp::Move:
        return match node.operand1:
            | none => none
            | source => pointerSemanticsConstantValue(state, source, depth + 1)
    if node.operation == IROp::Binary:
        operator := match node.semanticOperator:
            | none => return none
            | found =>
                match found:
                    | NodeOperator::BinaryOperator(<operator: op>) => op
                    | _ => return none
        if operator != BinOp::Add && operator != BinOp::Sub:
            return none
        left := match node.operand1:
            | none => return none
            | found => pointerSemanticsConstantValue(state, found, depth + 1)
        right := match node.operand2:
            | none => return none
            | found => pointerSemanticsConstantValue(state, found, depth + 1)
        return match left:
            | none => none
            | leftKnown =>
                match right:
                    | none => none
                    | rightKnown =>
                        if operator == BinOp::Add:
                            leftKnown + rightKnown
                        else:
                            leftKnown - rightKnown
    return none

// The sequence length recorded in a sequence record. Only a single constant
// write is treated as the object extent; a later or dynamic write leaves the
// extent unknown and defers to the target's runtime check.
fn pointerSemanticsSequenceLength(state: &mut CompilerState, sequence: int) -> int:
    lengthVariable: mut = -1
    writes: mut = 0
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::StoreField:
            target := match node.operand1:
                | none => -1
                | found => found
            field := match node.auxiliary:
                | none => -1
                | found => found
            if target == sequence && field == state.sequenceLengthName:
                writes += 1
                lengthVariable = match node.operand2:
                    | none => -1
                    | present => present
        nodeIndex += 1
    if writes != 1 || lengthVariable < 0:
        return -1
    return match pointerSemanticsConstantValue(state, lengthVariable, 0):
        | none => -1
        | found => found

// Extent of the object a pointer points into. Mode 1 is an element pointer into
// a sequence: the extent is the sequence length. Mode 0 is an object pointer:
// an allocation's count, otherwise the object's value span.
fn pointerSemanticsObjectExtent(state: &mut CompilerState, object: int, mode: int) -> int:
    if object < 0 || object >= state.hdfg.variableCount:
        return -1
    if mode == 1:
        length := pointerSemanticsSequenceLength(state, object)
        if length >= 0:
            return length
    producer := match intTableGet(&state.hdfgDerived.varProducers, object):
        | none => -1
        | found => found
    if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[producer]
        if node.operation == IROp::AllocArray || node.operation == IROp::AllocStruct:
            return match node.auxiliary:
                | none => -1
                | found => found
        if node.operation == IROp::AllocAt:
            return -1
    if mode == 0:
        rowIndex := match variableTypeRowOf(state, object):
            | none => -1
            | found => found
        if rowIndex >= 0:
            return pointerSemanticsTypeSpan(state, rowIndex)
    return -1

fn pointerSemanticsPointsEqual(left: [int], right: [int]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    index: mut = 0
    while index < sequenceCount(left):
        if left[index] != right[index]:
            return false
        index += 1
    return true

fn pointerSemanticsPointsUnion(left: [int], right: [int]) -> [int]:
    result: [int], mut = left
    for item in right:
        found: bool, mut = false
        for existing in result:
            if existing == item:
                found = true
                break
        if found == false:
            result = [...result, item]
    return result

fn pointerSemanticsFactOf(pointers: [PointerFact], factIndex: [int], variable: int) -> PointerFact?:
    if variable < 0 || variable >= sequenceCount(factIndex):
        return none
    index := factIndex[variable]
    if index < 0 || index >= sequenceCount(pointers):
        return none
    return pointers[index]

fn pointerSemanticsIsPointer(state: &mut CompilerState, variable: int) -> bool:
    return pointerSemanticsIsPointerAt(state, variable, 0)

fn pointerSemanticsIsPointerAt(state: &mut CompilerState, variable: int, depth: int) -> bool:
    if depth > 8:
        return false
    rowIndex := match operandTypeRow(state, variable):
        | none => -1
        | found => found
    if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
        row := state.types.preGraph.typeRows[rowIndex]
        if row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR:
            return true
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => -1
        | found => found
    if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[producer]
        if node.operation == IROp::Ref || node.operation == IROp::AddrIndex:
            return true
        if node.operation == IROp::Move:
            return match node.operand1:
                | none => false
                | source => pointerSemanticsIsPointerAt(state, source, depth + 1)
        if node.operation == IROp::Binary || node.operation == IROp::Phi:
            left := match node.operand1:
                | none => false
                | source => pointerSemanticsIsPointerAt(state, source, depth + 1)
            if left:
                return true
            return match node.operand2:
                | none => false
                | source => pointerSemanticsIsPointerAt(state, source, depth + 1)
    return false

fn pointerSemanticsIsRawPointer(state: &CompilerState, variable: int, depth: int) -> bool:
    if depth > 8:
        return false
    rowIndex := match variableTypeRowOf(state, variable):
        | none => -1
        | found => found
    if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
        row := state.types.preGraph.typeRows[rowIndex]
        if row.kind == TYPE_ROW_PTR:
            return true
        if row.kind == TYPE_ROW_REF:
            return false
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => return false
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return false
    node := state.hdfg.nodes[producer]
    if node.operation == IROp::Ref || node.operation == IROp::AddrIndex:
        return false
    if node.operation == IROp::Move:
        return match node.operand1:
            | none => false
            | source => pointerSemanticsIsRawPointer(state, source, depth + 1)
    if node.operation == IROp::Binary:
        left := match node.operand1:
            | none => false
            | source => pointerSemanticsIsRawPointer(state, source, depth + 1)
        if left:
            return true
        return match node.operand2:
            | none => false
            | source => pointerSemanticsIsRawPointer(state, source, depth + 1)
    return false

fn pointerSemanticsSequenceDataOf(state: &CompilerState, container: int) -> int:
    data: mut = -1
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::StoreField:
            target := match node.operand1:
                | none => -1
                | found => found
            field := match node.auxiliary:
                | none => -1
                | found => found
            if target == container && field == state.sequenceDataName:
                data = match node.operand2:
                    | none => -1
                    | present => present
        nodeIndex += 1
    return data

fn pointerSemanticsSequenceElementTypeRow(state: &mut CompilerState, container: int, depth: int) -> int?:
    if depth > 8:
        return none
    data := pointerSemanticsSequenceDataOf(state, container)
    if data < 0:
        return none
    result: int?, mut = none
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::StoreIndex || node.operation == IROp::StoreIndexVar:
            base := match node.operand1:
                | none => -1
                | found => found
            if base == data:
                value := node.operand3
                valueRow := match operandTypeRow(state, value):
                    | none => -1
                    | found => found
                if valueRow >= 0:
                    existing := match result:
                        | none => -1
                        | found => found
                    if existing < 0:
                        result = valueRow
                    else if existing != valueRow:
                        return none
        nodeIndex += 1
    return result

fn pointerSemanticsFieldValueTypeRow(state: &mut CompilerState, container: int, fieldName: int) -> int?:
    result: int?, mut = none
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::StoreField:
            target := match node.operand1:
                | none => -1
                | found => found
            field := match node.auxiliary:
                | none => -1
                | found => found
            if target == container && field == fieldName:
                value := node.operand2
                valueRow := match operandTypeRow(state, value):
                    | none => -1
                    | found => found
                if valueRow >= 0:
                    existing := match result:
                        | none => -1
                        | found => found
                    if existing < 0:
                        result = valueRow
                    else if existing != valueRow:
                        return none
        nodeIndex += 1
    return result

fn pointerSemanticsNamedFieldName(state: &CompilerState, typeName: int, fieldIndex: int) -> int:
    if fieldIndex < 0:
        return -1
    for info in state.types.preGraph.structs:
        if info.name == typeName:
            if fieldIndex < sequenceCount(info.fieldNames):
                return info.fieldNames[fieldIndex]
            return -1
    return -1

fn pointerSemanticsStoredFieldNameAt(state: &CompilerState, container: int, fieldIndex: int) -> int:
    if fieldIndex < 0:
        return -1
    seen: [int], mut = []
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::StoreField:
            target := match node.operand1:
                | none => -1
                | found => found
            if target == container:
                field := match node.auxiliary:
                    | none => -1
                    | found => found
                if field >= 0:
                    found: bool, mut = false
                    for existing in seen:
                        if existing == field:
                            found = true
                            break
                    if found == false:
                        if sequenceCount(seen) == fieldIndex:
                            return field
                        seen = [...seen, field]
        nodeIndex += 1
    return -1

fn pointerSemanticsFieldOrdinalInRow(state: &CompilerState, rowIndex: int, fieldName: int, depth: int) -> int:
    if depth > 8 || rowIndex < 0 || rowIndex >= sequenceCount(state.types.preGraph.typeRows):
        return -1
    row := state.types.preGraph.typeRows[rowIndex]
    if row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR:
        return pointerSemanticsFieldOrdinalInRow(state, row.data, fieldName, depth + 1)
    if row.kind == TYPE_ROW_RELATION:
        index: mut = 0
        while index < row.data:
            itemIndex := row.extra + index * 2
            if itemIndex >= 0 && itemIndex < sequenceCount(state.types.preGraph.typeItems):
                if state.types.preGraph.typeItems[itemIndex] == fieldName:
                    return index
            index += 1
        return -1
    if row.kind == TYPE_ROW_NAMED:
        for info in state.types.preGraph.structs:
            if info.name == row.data:
                index: mut = 0
                for name in info.fieldNames:
                    if name == fieldName:
                        return index
                    index += 1
        return -1
    return -1

fn pointerSemanticsTypeAtRow(state: &CompilerState, rowIndex: int, index: int, depth: int) -> int?:
    if depth > 8 || rowIndex < 0 || rowIndex >= sequenceCount(state.types.preGraph.typeRows):
        return none
    row := state.types.preGraph.typeRows[rowIndex]
    if row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR:
        return pointerSemanticsTypeAtRow(state, row.data, index, depth + 1)
    if row.kind == TYPE_ROW_ARRAY || row.kind == TYPE_ROW_SLICE:
        if row.data >= 0 && row.data < sequenceCount(state.types.preGraph.typeRows):
            return row.data
        return none
    if row.kind == TYPE_ROW_RELATION:
        if index >= 0 && index < row.data:
            itemIndex := row.extra + index * 2 + 1
            if itemIndex >= 0 && itemIndex < sequenceCount(state.types.preGraph.typeItems):
                return state.types.preGraph.typeItems[itemIndex]
        return none
    if row.kind == TYPE_ROW_TUPLE:
        if index >= 0 && index < row.data:
            itemIndex := row.extra + index
            if itemIndex >= 0 && itemIndex < sequenceCount(state.types.preGraph.typeItems):
                return state.types.preGraph.typeItems[itemIndex]
        return none
    return none

// Type of the field or element selected from `container`. The index is a
// semantic field ordinal for a record and an element index for a sequence.
fn pointerSemanticsContainerTypeAtRow(state: &mut CompilerState, container: int, index: int, depth: int) -> int?:
    if depth > 8:
        return none
    rowIndex := match variableTypeRowOf(state, container):
        | none => -1
        | found => found
    if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
        row := state.types.preGraph.typeRows[rowIndex]
        if row.kind == TYPE_ROW_ARRAY || row.kind == TYPE_ROW_SLICE:
            if row.data >= 0 && row.data < sequenceCount(state.types.preGraph.typeRows):
                element := state.types.preGraph.typeRows[row.data]
                if element.kind != TYPE_ROW_UNKNOWN:
                    return row.data
        else if row.kind == TYPE_ROW_RELATION:
            if index >= 0 && index < row.data:
                itemIndex := row.extra + index * 2 + 1
                nameIndex := row.extra + index * 2
                if itemIndex >= 0 && itemIndex < sequenceCount(state.types.preGraph.typeItems):
                    typeRow := state.types.preGraph.typeItems[itemIndex]
                    if typeRow >= 0 && typeRow < sequenceCount(state.types.preGraph.typeRows):
                        if state.types.preGraph.typeRows[typeRow].kind != TYPE_ROW_UNKNOWN:
                            return typeRow
                    if nameIndex >= 0 && nameIndex < sequenceCount(state.types.preGraph.typeItems):
                        fieldName := state.types.preGraph.typeItems[nameIndex]
                        return pointerSemanticsFieldValueTypeRow(state, container, fieldName)
            return none
        else if row.kind == TYPE_ROW_TUPLE:
            if index >= 0 && index < row.data:
                itemIndex := row.extra + index
                if itemIndex >= 0 && itemIndex < sequenceCount(state.types.preGraph.typeItems):
                    return state.types.preGraph.typeItems[itemIndex]
            return none
        else if row.kind == TYPE_ROW_NAMED:
            fieldName := pointerSemanticsNamedFieldName(state, row.data, index)
            if fieldName >= 0:
                return pointerSemanticsFieldValueTypeRow(state, container, fieldName)
            return none
        else if row.kind != TYPE_ROW_UNKNOWN:
            return none
    data := pointerSemanticsSequenceDataOf(state, container)
    if data >= 0:
        return pointerSemanticsSequenceElementTypeRow(state, container, depth + 1)
    if index >= 0:
        fieldName := pointerSemanticsStoredFieldNameAt(state, container, index)
        if fieldName >= 0:
            return pointerSemanticsFieldValueTypeRow(state, container, fieldName)
    return none

fn pointerSemanticsContainerIsSequence(state: &CompilerState, container: int) -> bool:
    rowIndex := match variableTypeRowOf(state, container):
        | none => -1
        | found => found
    if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
        row := state.types.preGraph.typeRows[rowIndex]
        if row.kind == TYPE_ROW_ARRAY || row.kind == TYPE_ROW_SLICE:
            return true
        if row.kind != TYPE_ROW_UNKNOWN:
            return false
    data := pointerSemanticsSequenceDataOf(state, container)
    if data < 0:
        return false
    hasLength: bool, mut = false
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::StoreField:
            target := match node.operand1:
                | none => -1
                | found => found
            field := match node.auxiliary:
                | none => -1
                | found => found
            if target == container && field == state.sequenceLengthName:
                hasLength = true
        nodeIndex += 1
    return hasLength

fn pointerSemanticsFieldOrdinal(state: &mut CompilerState, container: int, fieldName: int, depth: int) -> int:
    if depth > 8:
        return -1
    rowIndex := match operandTypeRow(state, container):
        | none => -1
        | found => found
    if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
        index := pointerSemanticsFieldOrdinalInRow(state, rowIndex, fieldName, depth + 1)
        if index >= 0:
            return index
        row := state.types.preGraph.typeRows[rowIndex]
        if row.kind != TYPE_ROW_UNKNOWN:
            return -1
    seen: [int], mut = []
    nodeCount := dataflowNodeCount(state)
    nodeIndex: mut = 0
    while nodeIndex < nodeCount:
        node := dataflowNodeAt(state, nodeIndex)
        if node.operation == IROp::StoreField:
            target := match node.operand1:
                | none => -1
                | found => found
            if target == container:
                field := match node.auxiliary:
                    | none => -1
                    | found => found
                if field >= 0:
                    found: bool, mut = false
                    for existing in seen:
                        if existing == field:
                            found = true
                            break
                    if found == false:
                        if field == fieldName:
                            return sequenceCount(seen)
                        seen = [...seen, field]
        nodeIndex += 1
    return -1

fn pointerSemanticsParameterPositionOfVariable(state: &CompilerState, functionIndex: int, variable: int, depth: int) -> int:
    if depth > 8 || functionIndex < 0 || functionIndex >= sequenceCount(state.hdfg.functionParameters):
        return -1
    candidate: mut = variable
    steps: mut = 0
    while steps < 8:
        producer := match intTableGet(&state.hdfgDerived.varProducers, candidate):
            | none => -1
            | found => found
        if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
            break
        node := state.hdfg.nodes[producer]
        if node.operation != IROp::Move:
            break
        candidate = match node.operand1:
            | none => -1
            | found => found
        if candidate < 0:
            return -1
        steps += 1
    position: mut = 0
    for binding in state.hdfg.functionParameters[functionIndex]:
        if binding.variable == candidate:
            return position
        position += 1
    return -1

type PointerReturnSummary = <
    position: int
    delta: int
>

fn pointerSemanticsReturnSummaryNone() -> PointerReturnSummary:
    return <position: -1, delta: 0>

fn pointerSemanticsParameterRelative(state: &mut CompilerState, functionIndex: int, variable: int, depth: int) -> PointerReturnSummary:
    if depth > 8:
        return pointerSemanticsReturnSummaryNone()
    parameter := pointerSemanticsParameterPositionOfVariable(state, functionIndex, variable, 0)
    if parameter >= 0:
        return <position: parameter, delta: 0>
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => -1
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return pointerSemanticsReturnSummaryNone()
    node := state.hdfg.nodes[producer]
    if node.operation == IROp::Move:
        return match node.operand1:
            | none => pointerSemanticsReturnSummaryNone()
            | source => pointerSemanticsParameterRelative(state, functionIndex, source, depth + 1)
    if node.operation == IROp::AddrIndex:
        base := node.operand1
        match base:
            | none => return pointerSemanticsReturnSummaryNone()
            | found =>
                if pointerSemanticsIsPointer(state, found) == false:
                    return pointerSemanticsReturnSummaryNone()
                baseRelative := pointerSemanticsParameterRelative(state, functionIndex, found, depth + 1)
                if baseRelative.position < 0:
                    return pointerSemanticsReturnSummaryNone()
                indexValue := match node.operand2:
                    | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                    | present => pointerSemanticsIntOrUnknown(pointerSemanticsConstantValue(state, present, 0))
                if indexValue == POINTER_SEMANTICS_OFFSET_UNKNOWN:
                    return pointerSemanticsReturnSummaryNone()
                return <position: baseRelative.position, delta: baseRelative.delta + indexValue>
    if node.operation == IROp::Phi:
        leftVariable := match node.operand1:
            | none => -1
            | found => found
        rightVariable := match node.operand2:
            | none => -1
            | found => found
        if leftVariable < 0 || rightVariable < 0:
            return pointerSemanticsReturnSummaryNone()
        left := pointerSemanticsParameterRelative(state, functionIndex, leftVariable, depth + 1)
        right := pointerSemanticsParameterRelative(state, functionIndex, rightVariable, depth + 1)
        if left.position >= 0 && left.position == right.position && left.delta == right.delta:
            return left
        return pointerSemanticsReturnSummaryNone()
    if node.operation == IROp::Binary:
        operator := match node.semanticOperator:
            | none => return pointerSemanticsReturnSummaryNone()
            | found =>
                match found:
                    | NodeOperator::BinaryOperator(<operator: op>) => op
                    | _ => return pointerSemanticsReturnSummaryNone()
        if operator != BinOp::Add && operator != BinOp::Sub:
            return pointerSemanticsReturnSummaryNone()
        leftVariable := match node.operand1:
            | none => -1
            | found => found
        rightVariable := match node.operand2:
            | none => -1
            | found => found
        if leftVariable < 0 || rightVariable < 0:
            return pointerSemanticsReturnSummaryNone()
        left := pointerSemanticsParameterRelative(state, functionIndex, leftVariable, depth + 1)
        right := pointerSemanticsParameterRelative(state, functionIndex, rightVariable, depth + 1)
        if operator == BinOp::Add:
            if left.position >= 0 && right.position < 0:
                deltaValue := match pointerSemanticsConstantValue(state, rightVariable, 0):
                    | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                    | found => found
                if deltaValue == POINTER_SEMANTICS_OFFSET_UNKNOWN:
                    return pointerSemanticsReturnSummaryNone()
                return <position: left.position, delta: left.delta + deltaValue>
            if right.position >= 0 && left.position < 0:
                deltaValue := match pointerSemanticsConstantValue(state, leftVariable, 0):
                    | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                    | found => found
                if deltaValue == POINTER_SEMANTICS_OFFSET_UNKNOWN:
                    return pointerSemanticsReturnSummaryNone()
                return <position: right.position, delta: right.delta + deltaValue>
            return pointerSemanticsReturnSummaryNone()
        if left.position >= 0 && right.position < 0:
            deltaValue := match pointerSemanticsConstantValue(state, rightVariable, 0):
                | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                | found => found
            if deltaValue == POINTER_SEMANTICS_OFFSET_UNKNOWN:
                return pointerSemanticsReturnSummaryNone()
            return <position: left.position, delta: left.delta - deltaValue>
        return pointerSemanticsReturnSummaryNone()
    return pointerSemanticsReturnSummaryNone()

fn pointerSemanticsFunctionReturnSummary(state: &mut CompilerState, functionIndex: int) -> PointerReturnSummary:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.hdfg.dataflowFunctionStarts):
        return pointerSemanticsReturnSummaryNone()
    start := analysisFunctionStart(state, functionIndex)
    count := analysisFunctionCount(state, functionIndex)
    position: mut = -2
    delta: mut = 0
    nodeIndex: mut = start
    while nodeIndex < start + count && nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::Return:
            errored := match node.auxiliary:
                | none => 0
                | found => found
            if errored == 0:
                payload := pointerSemanticsReturnValue(state, nodeIndex)
                if payload >= 0:
                    relative := pointerSemanticsParameterRelative(state, functionIndex, payload, 0)
                    if relative.position < 0:
                        return pointerSemanticsReturnSummaryNone()
                    if position == -2:
                        position = relative.position
                        delta = relative.delta
                    else if position != relative.position || delta != relative.delta:
                        return pointerSemanticsReturnSummaryNone()
        nodeIndex += 1
    if position == -2:
        return pointerSemanticsReturnSummaryNone()
    return <position: position, delta: delta>

fn pointerSemanticsOfVariable(state: &mut CompilerState, pointers: [PointerFact], factIndex: [int], variable: int, depth: int) -> PointerSemanticsValue:
    empty := pointerSemanticsValueEmpty()
    if depth > 16:
        return empty
    producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
        | none => -1
        | found => found
    if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[producer]
        if node.operation == IROp::Ref:
            target := match node.operand1:
                | none => -1
                | found => found
            if target >= 0:
                return <provenance: [target], mode: 0, offset: 0>
        if node.operation == IROp::AddrIndex:
            object := match node.operand1:
                | none => -1
                | found => found
            if object >= 0:
                indexValue := match node.operand2:
                    | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                    | found => pointerSemanticsIntOrUnknown(pointerSemanticsConstantValue(state, found, 0))
                if pointerSemanticsIsPointer(state, object):
                    base := pointerSemanticsOfVariable(state, pointers, factIndex, object, depth + 1)
                    offset := POINTER_SEMANTICS_OFFSET_UNKNOWN
                    if base.offset != POINTER_SEMANTICS_OFFSET_UNKNOWN && indexValue != POINTER_SEMANTICS_OFFSET_UNKNOWN:
                        offset = base.offset + indexValue
                    mode := 1
                    targetRow := pointerTargetTypeRow(state, object, 0)
                    match targetRow:
                        | none => next
                        | found =>
                            target := state.types.preGraph.typeRows[found]
                            if target.kind != TYPE_ROW_ARRAY && target.kind != TYPE_ROW_SLICE:
                                mode = 0
                    return <provenance: base.provenance, mode: mode, offset: offset>
                offset := POINTER_SEMANTICS_OFFSET_UNKNOWN
                if indexValue != POINTER_SEMANTICS_OFFSET_UNKNOWN:
                    offset = indexValue
                mode := 0
                if pointerSemanticsContainerIsSequence(state, object):
                    mode = 1
                return <provenance: [object], mode: mode, offset: offset>
        if node.operation == IROp::Move:
            return match node.operand1:
                | none => empty
                | source => pointerSemanticsOfVariable(state, pointers, factIndex, source, depth + 1)
        if node.operation == IROp::Phi:
            left := match node.operand1:
                | none => empty
                | source => pointerSemanticsOfVariable(state, pointers, factIndex, source, depth + 1)
            right := match node.operand2:
                | none => empty
                | source => pointerSemanticsOfVariable(state, pointers, factIndex, source, depth + 1)
            provenance := pointerSemanticsPointsUnion(left.provenance, right.provenance)
            mode := if left.mode == right.mode => left.mode else => -1
            offset := POINTER_SEMANTICS_OFFSET_UNKNOWN
            if left.offset == right.offset && left.offset != POINTER_SEMANTICS_OFFSET_UNKNOWN:
                offset = left.offset
            return <provenance: provenance, mode: mode, offset: offset>
        if node.operation == IROp::Binary:
            operator := match node.semanticOperator:
                | none => return empty
                | found =>
                    match found:
                        | NodeOperator::BinaryOperator(<operator: op>) => op
                        | _ => return empty
            if operator == BinOp::Add || operator == BinOp::Sub:
                leftVariable := match node.operand1:
                    | none => -1
                    | found => found
                rightVariable := match node.operand2:
                    | none => -1
                    | found => found
                leftIsPointer := leftVariable >= 0 && pointerSemanticsIsPointer(state, leftVariable)
                rightIsPointer := rightVariable >= 0 && pointerSemanticsIsPointer(state, rightVariable)
                if leftIsPointer && rightIsPointer == false:
                    base := pointerSemanticsOfVariable(state, pointers, factIndex, leftVariable, depth + 1)
                    deltaValue := match pointerSemanticsConstantValue(state, rightVariable, 0):
                        | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                        | found => found
                    offset := POINTER_SEMANTICS_OFFSET_UNKNOWN
                    if base.offset != POINTER_SEMANTICS_OFFSET_UNKNOWN && deltaValue != POINTER_SEMANTICS_OFFSET_UNKNOWN:
                        if operator == BinOp::Add:
                            offset = base.offset + deltaValue
                        else:
                            offset = base.offset - deltaValue
                    return <provenance: base.provenance, mode: base.mode, offset: offset>
                if rightIsPointer && leftIsPointer == false && operator == BinOp::Add:
                    base := pointerSemanticsOfVariable(state, pointers, factIndex, rightVariable, depth + 1)
                    deltaValue := match pointerSemanticsConstantValue(state, leftVariable, 0):
                        | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                        | found => found
                    offset := POINTER_SEMANTICS_OFFSET_UNKNOWN
                    if base.offset != POINTER_SEMANTICS_OFFSET_UNKNOWN && deltaValue != POINTER_SEMANTICS_OFFSET_UNKNOWN:
                        offset = base.offset + deltaValue
                    return <provenance: base.provenance, mode: base.mode, offset: offset>
            return empty
        if node.operation == IROp::LoadIndex || node.operation == IROp::LoadField:
            source := match node.operand1:
                | none => -1
                | found => found
            if source >= 0:
                sourceProducer := match intTableGet(&state.hdfgDerived.varProducers, source):
                    | none => -1
                    | found => found
                if sourceProducer >= 0 && sourceProducer < sequenceCount(state.hdfg.nodes):
                    sourceNode := state.hdfg.nodes[sourceProducer]
                    if sourceNode.operation == IROp::Call:
                        return pointerSemanticsOfVariable(state, pointers, factIndex, source, depth + 1)
        if node.operation == IROp::Call:
            calleeVariable := node.operand1
            calleeIndex := match staticCalleeIndex(state, calleeVariable):
                | none => -1
                | found => found
            if calleeIndex >= 0:
                summary := pointerSemanticsFunctionReturnSummary(state, calleeIndex)
                if summary.position >= 0 && producer < sequenceCount(state.hdfg.nodeArguments):
                    arguments := state.hdfg.nodeArguments[producer]
                    if summary.position < sequenceCount(arguments):
                        actualValue := pointerSemanticsOfVariable(state, pointers, factIndex, arguments[summary.position], depth + 1)
                        offset := POINTER_SEMANTICS_OFFSET_UNKNOWN
                        if actualValue.offset != POINTER_SEMANTICS_OFFSET_UNKNOWN:
                            offset = actualValue.offset + summary.delta
                        return <provenance: actualValue.provenance, mode: actualValue.mode, offset: offset>
    fact := match pointerSemanticsFactOf(pointers, factIndex, variable):
        | none => return empty
        | found => found
    return <provenance: fact.pointsTo, mode: 0, offset: POINTER_SEMANTICS_OFFSET_UNKNOWN>

fn pointerSemanticsBinaryValueKnownSingle(value: PointerSemanticsValue) -> bool:
    return sequenceCount(value.provenance) == 1

fn pointerSemanticsCheckBinaryNode(state: &mut CompilerState, pointers: [PointerFact], factIndex: [int], nodeIndex: int, diagnostics: [Diagnostic]) -> [Diagnostic]:
    node := state.hdfg.nodes[nodeIndex]
    operator := match node.semanticOperator:
        | none => return diagnostics
        | found =>
            match found:
                | NodeOperator::BinaryOperator(<operator: op>) => op
                | _ => return diagnostics
    leftVariable := match node.operand1:
        | none => -1
        | found => found
    rightVariable := match node.operand2:
        | none => -1
        | found => found
    if leftVariable < 0 || rightVariable < 0:
        return diagnostics
    if pointerSemanticsIsPointer(state, leftVariable) == false || pointerSemanticsIsPointer(state, rightVariable) == false:
        return diagnostics
    left := pointerSemanticsOfVariable(state, pointers, factIndex, leftVariable, 0)
    right := pointerSemanticsOfVariable(state, pointers, factIndex, rightVariable, 0)
    sameObject := false
    comparable := false
    if pointerSemanticsBinaryValueKnownSingle(left) && pointerSemanticsBinaryValueKnownSingle(right):
        comparable = true
        if left.provenance[0] == right.provenance[0]:
            sameObject = true
    span := pointerSemanticsNodeSpan(state, nodeIndex)
    if operator == BinOp::Add:
        return [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TbAdd, "pointer addition requires an integer offset", span)]
    if operator == BinOp::Sub:
        if comparable && sameObject == false:
            return [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TbSub, "pointer difference requires both pointers to belong to the same object", span)]
        return diagnostics
    if operator == BinOp::Lt || operator == BinOp::Gt || operator == BinOp::Le || operator == BinOp::Ge:
        if comparable && sameObject == false:
            return [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TbOrder, "pointer ordering requires both pointers to belong to the same object", span)]
    return diagnostics

fn pointerSemanticsFormationCheck(state: &mut CompilerState, nodeIndex: int, variable: int, value: PointerSemanticsValue, diagnostics: [Diagnostic]) -> [Diagnostic]:
    if sequenceCount(value.provenance) != 1 || value.offset == POINTER_SEMANTICS_OFFSET_UNKNOWN:
        return diagnostics
    object := value.provenance[0]
    extent := pointerSemanticsObjectExtent(state, object, value.mode)
    if extent < 0:
        return diagnostics
    if value.offset >= 0 && value.offset <= extent:
        return diagnostics
    span := pointerSemanticsNodeSpan(state, nodeIndex)
    return [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TkIndex, "pointer arithmetic leaves the object and its one-past position", span)]

fn pointerSemanticsAccessCheck(state: &mut CompilerState, nodeIndex: int, pointer: int, value: PointerSemanticsValue, diagnostics: [Diagnostic]) -> [Diagnostic]:
    span := pointerSemanticsNodeSpan(state, nodeIndex)
    if state.hdfg.nodes[nodeIndex].operation == IROp::StorePtr:
        rowIndex := match variableTypeRowOf(state, pointer):
            | none => -1
            | found => found
        if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
            row := state.types.preGraph.typeRows[rowIndex]
            if (row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR) && row.extra == 0:
                return [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TuDeref, "cannot write through a read-only pointer", span)]
    if sequenceCount(value.provenance) == 0:
        if pointerSemanticsIsRawPointer(state, pointer, 0) && analysisNodeInUnsafe(state, nodeIndex) == false:
            return [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TuDeref, "external pointer dereference requires unsafe", span)]
        return diagnostics
    if value.offset == POINTER_SEMANTICS_OFFSET_UNKNOWN:
        return diagnostics
    targetRow := match pointerTargetTypeRow(state, pointer, 0):
        | none => return diagnostics
        | found => found
    accessSpan := pointerSemanticsTypeSpan(state, targetRow)
    if accessSpan < 0:
        return diagnostics
    for object in value.provenance:
        extent := pointerSemanticsObjectExtent(state, object, value.mode)
        if extent < 0:
            next
        if value.offset >= 0 && value.offset + accessSpan <= extent:
            next
        return [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TkIndex, "pointer access exceeds the object boundary", span)]
    return diagnostics

fn pointerSemanticsTypeRowIsPointer(state: &CompilerState, rowIndex: int?) -> bool:
    found := match rowIndex:
        | none => -1
        | present => present
    if found < 0 || found >= sequenceCount(state.types.preGraph.typeRows):
        return false
    row := state.types.preGraph.typeRows[found]
    return row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR

fn pointerSemanticsBinaryResultRow(state: &mut CompilerState, operator: BinOp, leftVariable: int, rightVariable: int) -> int?:
    leftRow := operandTypeRow(state, leftVariable)
    rightRow := operandTypeRow(state, rightVariable)
    leftPointer := pointerSemanticsTypeRowIsPointer(state, leftRow)
    rightPointer := pointerSemanticsTypeRowIsPointer(state, rightRow)
    if operator == BinOp::Add:
        if leftPointer && rightPointer == false:
            return leftRow
        if rightPointer && leftPointer == false:
            return rightRow
        return none
    if operator == BinOp::Sub:
        if leftPointer && rightPointer:
            return baseTypeRow(state, BaseTypeKind::Int)
        if leftPointer && rightPointer == false:
            return leftRow
        return none
    return none

fn pointerSemanticsLowerOffset(state: &mut CompilerState, pointerVariable: int, offsetVariable: int, operator: BinOp) -> int:
    result := newVariable(state)
    node := addDataflowNode(state, IROp::Binary, result, pointerVariable, offsetVariable, none, none, none, none)
    setDataflowNode(state, node, dataflowNodeAt(state, node)... {semanticOperator: NodeOperator::BinaryOperator(<operator: operator>)})
    connectOperand(state, pointerVariable, node)
    connectOperand(state, offsetVariable, node)
    recordDefinition(state, result, node)
    resultRow := pointerSemanticsBinaryResultRow(state, operator, pointerVariable, offsetVariable)
    match resultRow:
        | none => next
        | found => setVariableType(state, result, found)
    return result

fn pointerSemanticsProducerAccess(state: &CompilerState, node: DFNode, depth: int) -> ByteAccess:
    if depth > 8:
        return ByteAccess::Unknown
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

fn pointerSemanticsRowsCompatible(state: &CompilerState, left: int, right: int, depth: int) -> bool:
    if left == right:
        return true
    if depth > 8:
        return true
    if left < 0 || right < 0 || left >= sequenceCount(state.types.preGraph.typeRows) || right >= sequenceCount(state.types.preGraph.typeRows):
        return true
    a := state.types.preGraph.typeRows[left]
    b := state.types.preGraph.typeRows[right]
    if a.kind == TYPE_ROW_BASE && b.kind == TYPE_ROW_BASE:
        return a.data == b.data
    if a.kind == TYPE_ROW_NAMED && b.kind == TYPE_ROW_NAMED:
        return a.data == b.data
    if (a.kind == TYPE_ROW_REF || a.kind == TYPE_ROW_PTR) && (b.kind == TYPE_ROW_REF || b.kind == TYPE_ROW_PTR):
        if a.kind != b.kind:
            return false
        return pointerSemanticsRowsCompatible(state, a.data, b.data, depth + 1)
    if (a.kind == TYPE_ROW_ARRAY || a.kind == TYPE_ROW_SLICE) && (b.kind == TYPE_ROW_ARRAY || b.kind == TYPE_ROW_SLICE):
        return pointerSemanticsRowsCompatible(state, a.data, b.data, depth + 1)
    return true

fn pointerSemanticsQuickTargetRow(state: &mut CompilerState, variable: int?, depth: int) -> int?:
    if depth > 8:
        return none
    row := match operandTypeRow(state, variable):
        | none => -1
        | found => found
    if row >= 0 && row < sequenceCount(state.types.preGraph.typeRows):
        candidate := state.types.preGraph.typeRows[row]
        if candidate.kind == TYPE_ROW_REF || candidate.kind == TYPE_ROW_PTR:
            data := candidate.data
            if data >= 0 && data < sequenceCount(state.types.preGraph.typeRows):
                target := state.types.preGraph.typeRows[data]
                if target.kind != TYPE_ROW_UNKNOWN:
                    return data
    source := match variable:
        | none => return none
        | found => found
    producer := match intTableGet(&state.hdfgDerived.varProducers, source):
        | none => return none
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return none
    node := state.hdfg.nodes[producer]
    if node.operation == IROp::Ref:
        return operandTypeRow(state, node.operand1)
    if node.operation == IROp::Move:
        return pointerSemanticsQuickTargetRow(state, node.operand1, depth + 1)
    if node.operation == IROp::Binary || node.operation == IROp::Phi:
        left := pointerSemanticsQuickTargetRow(state, node.operand1, depth + 1)
        match left:
            | none => next
            | found => return found
        return pointerSemanticsQuickTargetRow(state, node.operand2, depth + 1)
    if node.operation == IROp::AddrIndex:
        base := node.operand1
        match base:
            | none => return none
            | found =>
                indexValue := match node.operand2:
                    | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                    | present => pointerSemanticsIntOrUnknown(pointerSemanticsConstantValue(state, present, 0))
                if pointerSemanticsIsPointer(state, found):
                    baseTarget := pointerSemanticsQuickTargetRow(state, found, depth + 1)
                    match baseTarget:
                        | none => return none
                        | present => return pointerSemanticsTypeAtRow(state, present, indexValue, depth + 1)
                containerRow := match operandTypeRow(state, found):
                    | none => -1
                    | present => present
                if containerRow >= 0:
                    fieldTarget := pointerSemanticsTypeAtRow(state, containerRow, indexValue, depth + 1)
                    match fieldTarget:
                        | none => return none
                        | present =>
                            if present >= 0 && present < sequenceCount(state.types.preGraph.typeRows):
                                if state.types.preGraph.typeRows[present].kind != TYPE_ROW_UNKNOWN:
                                    return present
                return none
    if node.operation == IROp::Call:
        calleeVariable := node.operand1
        calleeIndex := match staticCalleeIndex(state, calleeVariable):
            | none => -1
            | found => found
        if calleeIndex >= 0 && calleeIndex < sequenceCount(state.types.preGraph.signatureOfFunction):
            signature := state.types.preGraph.signatureOfFunction[calleeIndex]
            resultRowIndex := signature.resultType
            if resultRowIndex >= 0 && resultRowIndex < sequenceCount(state.types.preGraph.typeRows):
                resultRow := state.types.preGraph.typeRows[resultRowIndex]
                if resultRow.kind == TYPE_ROW_REF || resultRow.kind == TYPE_ROW_PTR:
                    target := resultRow.data
                    if target >= 0 && target < sequenceCount(state.types.preGraph.typeRows):
                        if state.types.preGraph.typeRows[target].kind != TYPE_ROW_UNKNOWN:
                            return target
        return none
    return none

fn pointerSemanticsInitializerTargetRow(state: &mut CompilerState, producerIndex: int) -> int?:
    if producerIndex < 0 || producerIndex >= sequenceCount(state.hdfg.nodes):
        return none
    node := state.hdfg.nodes[producerIndex]
    if node.operation == IROp::Ref:
        return operandTypeRow(state, node.operand1)
    if node.operation == IROp::AddrIndex:
        base := node.operand1
        match base:
            | none => return none
            | found =>
                indexValue := match node.operand2:
                    | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
                    | present => pointerSemanticsIntOrUnknown(pointerSemanticsConstantValue(state, present, 0))
                if pointerSemanticsIsPointer(state, found):
                    baseTarget := pointerSemanticsQuickTargetRow(state, found, 0)
                    match baseTarget:
                        | none => return none
                        | present => return pointerSemanticsTypeAtRow(state, present, indexValue, 0)
                containerRow := match operandTypeRow(state, found):
                    | none => -1
                    | present => present
                if containerRow >= 0:
                    fieldTarget := pointerSemanticsTypeAtRow(state, containerRow, indexValue, 0)
                    match fieldTarget:
                        | none => return none
                        | present =>
                            if present >= 0 && present < sequenceCount(state.types.preGraph.typeRows):
                                if state.types.preGraph.typeRows[present].kind != TYPE_ROW_UNKNOWN:
                                    return present
                return none
    if node.operation == IROp::Binary || node.operation == IROp::Phi:
        left := pointerSemanticsQuickTargetRow(state, node.operand1, 0)
        match left:
            | none => next
            | found => return found
        return pointerSemanticsQuickTargetRow(state, node.operand2, 0)
    if node.operation == IROp::Move:
        return pointerSemanticsQuickTargetRow(state, node.operand1, 0)
    return none

fn pointerSemanticsCheckBindingPermissions(state: &mut CompilerState, diagnostics: [Diagnostic]) -> [Diagnostic]:
    result: [Diagnostic], mut = diagnostics
    variable: mut = 0
    while variable < state.hdfg.variableCount:
        rowIndex := match variableTypeRowOf(state, variable):
            | none => -1
            | found => found
        if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
            row := state.types.preGraph.typeRows[rowIndex]
            if row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR:
                producer := match intTableGet(&state.hdfgDerived.varProducers, variable):
                    | none => -1
                    | found => found
                if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
                    if row.extra != 0:
                        access := pointerSemanticsProducerAccess(state, state.hdfg.nodes[producer], 0)
                        if access == ByteAccess::Denied:
                            result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaDecl, "a read-only reference cannot initialize a writable pointer binding", pointerSemanticsNodeSpan(state, producer))]
                    initializerTarget := match pointerSemanticsInitializerTargetRow(state, producer):
                        | none => -1
                        | found => found
                    if initializerTarget >= 0 && row.data >= 0 && pointerSemanticsRowsCompatible(state, row.data, initializerTarget, 0) == false:
                        result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaDecl, "pointer initializer target type does not match the binding", pointerSemanticsNodeSpan(state, producer))]
        variable += 1
    return result

fn pointerSemanticsCheckStores(state: &mut CompilerState, diagnostics: [Diagnostic]) -> [Diagnostic]:
    result: [Diagnostic], mut = diagnostics
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::Store:
            target := match node.operand1:
                | none => -1
                | found => found
            value := match node.operand2:
                | none => -1
                | found => found
            if target >= 0 && value >= 0:
                rowIndex := match variableTypeRowOf(state, target):
                    | none => -1
                    | found => found
                if rowIndex >= 0 && rowIndex < sequenceCount(state.types.preGraph.typeRows):
                    row := state.types.preGraph.typeRows[rowIndex]
                    if row.kind == TYPE_ROW_REF || row.kind == TYPE_ROW_PTR:
                        if row.extra != 0:
                            access := bytePermissionPointerAccess(state, value, 0)
                            if access == ByteAccess::Denied:
                                result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "a read-only reference cannot be assigned to a writable pointer binding", pointerSemanticsNodeSpan(state, nodeIndex))]
                        sourceTarget := match pointerSemanticsQuickTargetRow(state, value, 0):
                            | none => -1
                            | found => found
                        if sourceTarget >= 0 && row.data >= 0 && pointerSemanticsRowsCompatible(state, row.data, sourceTarget, 0) == false:
                            result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "pointer assignment target type does not match the binding", pointerSemanticsNodeSpan(state, nodeIndex))]
        nodeIndex += 1
    return result

fn pointerSemanticsFunctionRequiresUnsafe(state: &CompilerState, functionIndex: int) -> bool:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return false
    for label in state.types.preGraph.functions[functionIndex].labels:
        match label:
            | AstNode::Label(<name: nameIndex, forced: forced, negative: negative, ..>) =>
                if forced && negative == false && internedString(state, nameIndex) == "unsafe":
                    return true
            | _ => next
    return false

fn pointerSemanticsCheckCalls(cache: &mut PointerAnalysisCache, state: &mut CompilerState, diagnostics: [Diagnostic]) -> [Diagnostic]:
    result: [Diagnostic], mut = diagnostics
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::Call:
            arguments := state.hdfg.nodeArguments[nodeIndex]
            hasPointerArgument: bool, mut = false
            for argument in arguments:
                if pointerSemanticsIsPointer(state, argument):
                    hasPointerArgument = true
            callees: [int], mut = []
            calleeVariable := node.operand1
            directCallee := match staticCalleeIndex(state, calleeVariable):
                | none => -1
                | found => found
            if directCallee >= 0:
                callees = [directCallee]
            else if hasPointerArgument:
                callees = propertyCallCalleeFunctionsOf(cache, state, nodeIndex)
            for callee in callees:
                if callee >= 0 && callee < sequenceCount(state.types.preGraph.signatureOfFunction):
                    if pointerSemanticsFunctionRequiresUnsafe(state, callee) && analysisNodeInUnsafe(state, nodeIndex) == false:
                        result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::BPermission, "call to an unsafe function requires an unsafe region", pointerSemanticsNodeSpan(state, nodeIndex))]
                    if hasPointerArgument:
                        signature := state.types.preGraph.signatureOfFunction[callee]
                        position: mut = 0
                        while position < sequenceCount(arguments) && position < sequenceCount(signature.parameterTypes):
                            formalRowIndex := signature.parameterTypes[position]
                            if formalRowIndex >= 0 && formalRowIndex < sequenceCount(state.types.preGraph.typeRows):
                                formalRow := state.types.preGraph.typeRows[formalRowIndex]
                                if formalRow.kind == TYPE_ROW_REF || formalRow.kind == TYPE_ROW_PTR:
                                    actual := arguments[position]
                                    actualAccess := bytePermissionPointerAccess(state, actual, 0)
                                    if formalRow.extra != 0 && actualAccess == ByteAccess::Denied:
                                        result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TfArgType, "read-only pointer passed to a writable parameter", pointerSemanticsNodeSpan(state, nodeIndex))]
                                    actualTarget := match pointerSemanticsQuickTargetRow(state, actual, 0):
                                        | none => -1
                                        | found => found
                                    if actualTarget >= 0 && pointerSemanticsRowsCompatible(state, formalRow.data, actualTarget, 0) == false:
                                        result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TfArgType, "pointer argument target type does not match the parameter", pointerSemanticsNodeSpan(state, nodeIndex))]
                            position += 1
        nodeIndex += 1
    return result

fn pointerSemanticsReturnValue(state: &CompilerState, returnNodeIndex: int) -> int:
    node := state.hdfg.nodes[returnNodeIndex]
    value := match node.operand1:
        | none => -1
        | found => found
    if value < 0:
        return -1
    producer := match intTableGet(&state.hdfgDerived.varProducers, value):
        | none => -1
        | found => found
    if producer >= 0 && producer < sequenceCount(state.hdfg.nodes):
        producerNode := state.hdfg.nodes[producer]
        if producerNode.operation == IROp::MakeOutcome:
            return match producerNode.operand2:
                | none => -1
                | found => found
    return value

fn pointerSemanticsCheckReturns(state: &mut CompilerState, diagnostics: [Diagnostic]) -> [Diagnostic]:
    result: [Diagnostic], mut = diagnostics
    functionCount := sequenceCount(state.hdfg.dataflowFunctionStarts)
    functionIndex: mut = 0
    while functionIndex < functionCount:
        if functionIndex < sequenceCount(state.types.preGraph.signatureOfFunction):
            signature := state.types.preGraph.signatureOfFunction[functionIndex]
            resultRowIndex := signature.resultType
            if resultRowIndex >= 0 && resultRowIndex < sequenceCount(state.types.preGraph.typeRows):
                resultRow := state.types.preGraph.typeRows[resultRowIndex]
                if (resultRow.kind == TYPE_ROW_REF || resultRow.kind == TYPE_ROW_PTR) && resultRow.extra != 0:
                    start := analysisFunctionStart(state, functionIndex)
                    count := analysisFunctionCount(state, functionIndex)
                    position: mut = start
                    while position < start + count && position < sequenceCount(state.hdfg.nodes):
                        node := state.hdfg.nodes[position]
                        if node.operation == IROp::Return:
                            errored := match node.auxiliary:
                                | none => 0
                                | found => found
                            returned := -1
                            if errored == 0:
                                returned = pointerSemanticsReturnValue(state, position)
                            if returned >= 0:
                                access := bytePermissionPointerAccess(state, returned, 0)
                                if access == ByteAccess::Denied:
                                    result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TfReturn, "a read-only pointer cannot be returned as writable", pointerSemanticsNodeSpan(state, position))]
                                target := match pointerSemanticsQuickTargetRow(state, returned, 0):
                                    | none => -1
                                    | found => found
                                if target >= 0 && pointerSemanticsRowsCompatible(state, resultRow.data, target, 0) == false:
                                    result = [...result, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TfReturn, "returned pointer target type does not match the function result", pointerSemanticsNodeSpan(state, position))]
                        position += 1
        functionIndex += 1
    return result

fn pointerSemanticsAnalyze(cache: &mut PointerAnalysisCache, state: &mut CompilerState, pointers: [PointerFact]) -> [Diagnostic]:
    variableCount := state.hdfg.variableCount
    factIndex: [int], mut = []
    index: mut = 0
    while index < variableCount:
        factIndex = [...factIndex, -1]
        index += 1
    factPosition: mut = 0
    while factPosition < sequenceCount(pointers):
        fact := pointers[factPosition]
        if fact.variable >= 0 && fact.variable < variableCount:
            factIndex[fact.variable] = factPosition
        factPosition += 1
    diagnostics: [Diagnostic], mut = []
    nodeIndex: mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[nodeIndex]
        destination := match node.destinationVariable:
            | none => -1
            | found => found
        if destination >= 0 && (node.operation == IROp::AddrIndex || node.operation == IROp::Binary):
            value := pointerSemanticsOfVariable(state, pointers, factIndex, destination, 0)
            if sequenceCount(value.provenance) > 0:
                diagnostics = pointerSemanticsFormationCheck(state, nodeIndex, destination, value, diagnostics)
        if node.operation == IROp::Binary:
            diagnostics = pointerSemanticsCheckBinaryNode(state, pointers, factIndex, nodeIndex, diagnostics)
        if node.operation == IROp::Deref || node.operation == IROp::StorePtr:
            pointer := match node.operand1:
                | none => -1
                | found => found
            if pointer >= 0:
                value := pointerSemanticsOfVariable(state, pointers, factIndex, pointer, 0)
                diagnostics = pointerSemanticsAccessCheck(state, nodeIndex, pointer, value, diagnostics)
        nodeIndex += 1
    diagnostics = pointerSemanticsCheckBindingPermissions(state, diagnostics)
    diagnostics = pointerSemanticsCheckStores(state, diagnostics)
    diagnostics = pointerSemanticsCheckCalls(cache, state, diagnostics)
    diagnostics = pointerSemanticsCheckReturns(state, diagnostics)
    return diagnostics
