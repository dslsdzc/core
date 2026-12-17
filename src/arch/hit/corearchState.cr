// === corearchState.cr ===
// Mutable state owned by one corearch backend run.
//
// The v13 program is a value. The backend adds only the facts it derives while
// working (currently each entry's runtime home). Keeping this state in one
// record makes the backend's input explicit and avoids process-wide tables.

import ccr_program

enum CorearchEntryError:
    | NoSuchRow(<index: int, count: int>)

type CorearchEntry = <
    entry: Entry
    runtimeHome: int
>

type CorearchGlobal = <
    name: int
    variable: int
    initialValue: int
    typeId: int
>

type CorearchProgram = <
    program: CcrProgram
    entries: [CorearchEntry]
    instructions: [BackendInstruction]
    strings: [string]
    globals: [CorearchGlobal]
>

fn corearchBinaryCode(operator: BinOp) -> int:
    return match operator:
        | BinOp::Implies => OP_IMPLIES
        | BinOp::NullCoalesce => OP_NULL_COALESCE
        | BinOp::Add => OP_ADD
        | BinOp::Sub => OP_SUB
        | BinOp::Mul => OP_MUL
        | BinOp::Div => OP_DIV
        | BinOp::Mod => OP_MOD
        | BinOp::Eq => OP_EQ
        | BinOp::Ne => OP_NE
        | BinOp::Lt => OP_LT
        | BinOp::Gt => OP_GT
        | BinOp::Le => OP_LE
        | BinOp::Ge => OP_GE
        | BinOp::And => OP_AND
        | BinOp::Or => OP_OR
        | BinOp::Assign => OP_ASSIGN
        | BinOp::Shl => OP_SHL
        | BinOp::Shr => OP_SHR
        | BinOp::PtrAdd => OP_PTR_ADD
        | BinOp::PtrSub => OP_PTR_SUB
        | BinOp::PtrDiff => OP_PTR_DIFF
        | BinOp::ByteAdd => OP_BYTE_ADD
        | BinOp::ByteSub => OP_BYTE_SUB
        | BinOp::RawAdd => OP_RAW_ADD

fn corearchUnaryCode(operator: UnOp) -> int:
    return match operator:
        | UnOp::Neg => UOP_NEG
        | UnOp::Not => UOP_NOT
        | UnOp::Ref => UOP_REF
        | UnOp::Deref => UOP_DEREF

fn corearchOperationKind(operation: IROp) -> BackendOpKind:
    return match operation:
        | IROp::Nop => BackendOpKind::Nop
        | IROp::Const => BackendOpKind::Const
        | IROp::Binary => BackendOpKind::Binary
        | IROp::Unary => BackendOpKind::Unary
        | IROp::Call => BackendOpKind::Call
        | IROp::CallExtern => BackendOpKind::CallExtern
        | IROp::Return => BackendOpKind::Return
        | IROp::Alloc => BackendOpKind::Alloc
        | IROp::AllocStruct => BackendOpKind::AllocStruct
        | IROp::AllocArray => BackendOpKind::AllocArray
        | IROp::Store => BackendOpKind::Store
        | IROp::Load => BackendOpKind::Load
        | IROp::LoadField => BackendOpKind::LoadField
        | IROp::StoreField => BackendOpKind::StoreField
        | IROp::LoadIndex => BackendOpKind::LoadIndex
        | IROp::StoreIndex => BackendOpKind::StoreIndex
        | IROp::LoadIndexVar => BackendOpKind::LoadIndexVar
        | IROp::StoreIndexVar => BackendOpKind::StoreIndexVar
        | IROp::MakeEnum => BackendOpKind::MakeEnum
        | IROp::MakeOutcome => BackendOpKind::MakeOutcome
        | IROp::Move => BackendOpKind::Move
        | IROp::Ref => BackendOpKind::Ref
        | IROp::Jump => BackendOpKind::Jump
        | IROp::Label => BackendOpKind::Label
        | IROp::Phi => BackendOpKind::Phi
        | IROp::LoadEnumTag => BackendOpKind::LoadEnumTag
        | IROp::Slice => BackendOpKind::Slice
        | IROp::Deref => BackendOpKind::Deref
        | IROp::StorePtr => BackendOpKind::StorePtr
        | IROp::AddrIndex => BackendOpKind::AddrIndex
        | IROp::Yield => BackendOpKind::Yield
        | IROp::Await => BackendOpKind::Await
        | IROp::LazyThunk => BackendOpKind::LazyThunk
        | IROp::LazyForce => BackendOpKind::LazyForce
        | IROp::Fnaddr => BackendOpKind::FnAddr
        | IROp::CallInd => BackendOpKind::CallInd
        | IROp::ArenaClear => BackendOpKind::ArenaClear
        | IROp::Approx => BackendOpKind::Approx
        | IROp::PtrOf => BackendOpKind::PtrOf
        | IROp::StrOf => BackendOpKind::StrOf
        | IROp::I2f => BackendOpKind::I2F
        | IROp::F2i => BackendOpKind::F2I
        | IROp::BoundsCheck => BackendOpKind::BoundsCheck
        | IROp::ArenaNew => BackendOpKind::ArenaNew
        | IROp::ArenaReset => BackendOpKind::ArenaReset
        | IROp::ConstBig => BackendOpKind::ConstBig
        | IROp::Inline => BackendOpKind::Inline
        | IROp::NoBoundsCheck => BackendOpKind::NoBoundsCheck
        | IROp::Fast => BackendOpKind::Fast
        | IROp::Unroll => BackendOpKind::Unroll
        | IROp::Section => BackendOpKind::Section
        | IROp::HotpatchRoute => BackendOpKind::HotpatchRoute
        | IROp::DynTag => BackendOpKind::DynTag
        | IROp::Match => BackendOpKind::Match
        | IROp::ConstString => BackendOpKind::Const
        | IROp::Directive => BackendOpKind::Nop
        | IROp::Resolved => BackendOpKind::Nop
        | IROp::Unreachable => BackendOpKind::Unreachable
        | _ => BackendOpKind::Unknown

// v13 integers are exact decimal text in the string table. The legacy backend
// carries word constants, so materialize the numeric value here.
fn corearchDecimalValue(program: &CcrProgram, digitsIndex: int) -> int:
    if digitsIndex < 0 || digitsIndex >= sequenceCount(program.strings):
        return digitsIndex
    text := program.strings[digitsIndex]
    length := strlen(text)
    start := 0
    negative := false
    if length > 0 && substr(text, 0, 1) == "-":
        negative = true
        start = 1
    value: int, mut = 0
    sawDigit: int, mut = 0
    for character in substr(text, start, length - start):
        digit := match character:
            | "0" => 0
            | "1" => 1
            | "2" => 2
            | "3" => 3
            | "4" => 4
            | "5" => 5
            | "6" => 6
            | "7" => 7
            | "8" => 8
            | "9" => 9
            | _ => return digitsIndex
        value = value * 10 + digit
        sawDigit = 1
    if sawDigit == 0:
        return digitsIndex
    if negative:
        value = 0 - value
    return value

fn corearchInstructionOf(program: &CcrProgram, node: DFNode, nodeIndex: int) -> BackendInstruction:
    destination := match node.destinationVariable:
        | none => -1
        | found => found
    first := match node.operand1:
        | none => -1
        | found => found
    second := match node.operand2:
        | none => -1
        | found => found
    third := match node.operand3:
        | none => -1
        | found => found
    match node.semanticOperator:
        | none => next
        | found =>
            match found:
                | NodeOperator::BinaryOperator(<operator: operator>) =>
                    third = corearchBinaryCode(operator)
                | NodeOperator::UnaryOperator(<operator: operator>) =>
                    third = corearchUnaryCode(operator)
    operation := corearchOperationKind(node.operation)
    if node.operation == IROp::Label:
        first = nodeIndex
    if node.operation == IROp::Fnaddr:
        match node.operand1:
            | none => next
            | found =>
                if found >= 0 && found < sequenceCount(program.symbols.functions):
                    first = program.symbols.functions[found].record.name
    if node.operation == IROp::MakeEnum && node.auxiliary == none:
        operation = BackendOpKind::MakeOutcome
    if node.operation == IROp::Concat:
        calleeName := -1
        for functionRecord in program.symbols.functions:
            nameCode := functionRecord.record.name
            if nameCode >= 0 && nameCode < sequenceCount(program.strings) && streq(program.strings[nameCode], "core_arr_concat2") != 0:
                calleeName = nameCode
        if calleeName >= 0:
            argumentStart := second
            argumentCount := third
            operation = BackendOpKind::Call
            first = argumentStart
            second = argumentCount
            third = calleeName
    if node.operation == IROp::Call:
        calleeVariable := first
        argumentStart := second
        argumentCount := third
        calleeName: int, mut = -1
        for producerIndex in 0..sequenceCount(program.nodes):
            candidate := program.nodes[producerIndex]
            if candidate.destinationVariable != none:
                producerVariable := match candidate.destinationVariable:
                    | none => -1
                    | found => found
                if producerVariable == calleeVariable && candidate.operation == IROp::Fnaddr:
                    if candidate.operand1 != none:
                        functionIndex := match candidate.operand1:
                            | none => -1
                            | found => found
                        if functionIndex >= 0 && functionIndex < sequenceCount(program.symbols.functions):
                            calleeName = program.symbols.functions[functionIndex].record.name
        if calleeName >= 0:
            operation = BackendOpKind::Call
            first = argumentStart
            second = argumentCount
            third = calleeName
        else:
            operation = BackendOpKind::CallInd
    if node.operation == IROp::LoadField || node.operation == IROp::StoreField:
        aux := match node.auxiliary:
            | none => 0
            | found => found
        // Sequence fields use interned names, while enum/optional payload
        // access uses a numeric slot. The payload of an enum is one word after
        // its tag; a sequence's two fields start at word zero.
        fieldIndex := aux + 1
        if aux < -1:
            fieldIndex = -aux - 2
        else if aux < sequenceCount(program.strings):
            fieldName := program.strings[aux]
            if streq(fieldName, "data") != 0:
                fieldIndex = 0
            else if streq(fieldName, "length") != 0:
                fieldIndex = 1
        if node.operation == IROp::LoadField:
            second = 0
            third = fieldIndex
        else:
            destination = 0
            third = fieldIndex
    if node.operation == IROp::AllocArray:
        count := match node.auxiliary:
            | none => 0
            | found => found
        first = count
        second = 8
    if node.operation == IROp::AllocStruct:
        count := match node.auxiliary:
            | none => 0
            | found => found
        second = count * 8
    if node.operation == IROp::LoadIndex:
        operation = BackendOpKind::LoadIndexVar
        third = 8
    if node.operation == IROp::StoreIndex:
        operation = BackendOpKind::StoreIndexVar
        destination = third
        first = match node.operand1:
            | none => -1
            | found => found
        second = match node.operand2:
            | none => -1
            | found => found
        third = 8
    if node.operation == IROp::LoadIndexVar:
        third = 8
    if node.operation == IROp::StoreIndexVar:
        third = 8
    if node.operation == IROp::Const:
        first = corearchDecimalValue(program, first)
    typeKind := match node.typeTerm:
        | none => -1
        | found =>
            match corearchTypeTermRowOf(program, found):
                | none => -1
                | known =>
                    row := program.types.rows[known]
                    if row.kind == TYPE_ROW_BASE => row.data else => -1
    return <
        op: operation
        destination: destination
        first: first
        second: second
        third: third
        typeKind: typeKind
    >

fn corearchRuntimeGlobalName(index: int) -> string:
    return match index:
        | 0 => "g_alloc_fail_request"
        | 1 => "g_alloc_fail_class"
        | 2 => "g_alloc_fail_cursor"
        | 3 => "g_alloc_fail_limit"
        | 4 => "g_heap_ptr"
        | 5 => "g_heap_end"
        | 6 => "g_rt_argc"
        | 7 => "g_rt_argv_ptr"
        | 8 => "g_current_arena"
        | _ => ""

fn corearchRuntimeGlobalCount() -> int:
    return 9

fn corearchOptionalInt(value: int?) -> int:
    return match value:
        | none => -1
        | found => found

fn corearchProgramFromBytes(bytes: string) -> CorearchProgram:
    program := ccrReadProgram(bytes)
    entries: [CorearchEntry], mut = []
    instructions: [BackendInstruction], mut = []
    for item in program.entries:
        entries = [...entries, <entry: item, runtimeHome: -1>]
    for node in program.nodes:
        instructions = [...instructions, corearchInstructionOf(&program, node, sequenceCount(instructions))]
    strings: [string], mut = program.strings
    globals: [CorearchGlobal], mut = []
    maximumVariable: int, mut = -1
    for row in entries:
        if row.entry.variable != none:
            found := corearchOptionalInt(row.entry.variable)
            if found > maximumVariable:
                maximumVariable = found
    for node in program.nodes:
        if node.destinationVariable != none:
            found := corearchOptionalInt(node.destinationVariable)
            if found > maximumVariable:
                maximumVariable = found
    globalOrdinal: int, mut = 0
    for decl in program.symbols.globals:
        globals = [...globals, <
            name: decl.name
            variable: globalOrdinal
            initialValue: decl.initialValue
            typeId: decl.typeId
        >]
        if globalOrdinal > maximumVariable:
            maximumVariable = globalOrdinal
        globalOrdinal = globalOrdinal + 1
    for runtimeIndex in 0..corearchRuntimeGlobalCount():
        name := corearchRuntimeGlobalName(runtimeIndex)
        nameIndex: int, mut = -1
        for stringIndex in 0..sequenceCount(strings):
            if streq(strings[stringIndex], name) != 0:
                nameIndex = stringIndex
                break
        if nameIndex < 0:
            nameIndex = sequenceCount(strings)
            strings = [...strings, name]
        present: bool, mut = false
        for decl in globals:
            if decl.name == nameIndex:
                present = true
        if present == false:
            maximumVariable = maximumVariable + 1
            globals = [...globals, <
                name: nameIndex
                variable: maximumVariable
                initialValue: 0
                typeId: TI_INT
            >]
    return <
        program: program
        entries: entries
        instructions: instructions
        strings: strings
        globals: globals
    >

fn corearchEntryTotal(state: &CorearchProgram) -> int:
    return sequenceCount(state.entries)

fn corearchEntryAt(state: &CorearchProgram, index: int) -> CorearchEntry?:
    if index < 0 || index >= sequenceCount(state.entries):
        return none
    return state.entries[index]

fn corearchTypeRowAt(state: &CorearchProgram, typeId: int) -> TypeRow?:
    if typeId < 0 || typeId >= sequenceCount(state.program.types.rows):
        return none
    return state.program.types.rows[typeId]

// The legacy backend encodes layouts by the old base-type code. v13 stores a
// type row id, so translate only the base rows and let compound types fall back
// to the backend's generic word representation.
fn corearchLegacyTypeCode(state: &CorearchProgram, rowId: int) -> int:
    rowOpt := corearchTypeRowAt(state, rowId)
    return match rowOpt:
        | none => -1
        | row =>
            if row.kind == TYPE_ROW_BASE => row.data else => -1

// A node's type is a term. The backend's layout decisions need a row; an atom
// term names exactly one row, while a compound term has no single layout row.
fn corearchTypeTermRow(state: &CorearchProgram, term: int) -> int?:
    return corearchTypeTermRowOf(&state.program, term)

fn corearchTypeTermRowOf(program: &CcrProgram, term: int) -> int?:
    if term < 0 || term >= sequenceCount(program.types.terms):
        return none
    row := program.types.terms[term]
    if row.tag != TYPE_TERM_ATOM:
        return none
    if row.a < 0 || row.a >= sequenceCount(program.types.rows):
        return none
    return row.a

fn corearchNodeTypeRow(state: &CorearchProgram, nodeIndex: int) -> int?:
    node := match corearchNodeAt(state, nodeIndex):
        | none => return none
        | found => found
    term := match node.typeTerm:
        | none => return none
        | found => found
    return corearchTypeTermRow(state, term)

// Variables are not a table of their own in v13. Parameters are named by the
// function record; every other variable is named by an entry and its defining
// node. This lookup removes the need for a process-wide variable table.
fn corearchVariableTypeRow(state: &CorearchProgram, variable: int) -> int?:
    for function in state.program.symbols.functions:
        for position in 0..sequenceCount(function.parameterEntries):
            entryIndex := function.parameterEntries[position]
            if entryIndex >= 0 && entryIndex < sequenceCount(state.program.entries):
                entry := state.program.entries[entryIndex]
                if entry.variable != none:
                    found := match entry.variable:
                        | none => -1
                        | found => found
                    if found == variable && position < sequenceCount(function.parameterTypes):
                        return function.parameterTypes[position]
    for entry in state.program.entries:
        match entry.variable:
            | none => next
            | found =>
                if found != variable:
                    next
                definition := match entry.definition:
                    | none => return none
                    | found => found
                return corearchNodeTypeRow(state, definition)
    for nodeIndex in 0..sequenceCount(state.program.nodes):
        node := state.program.nodes[nodeIndex]
        match node.destinationVariable:
            | none => next
            | found =>
                if found == variable:
                    return corearchNodeTypeRow(state, nodeIndex)
    for global in state.globals:
        if global.variable == variable:
            return global.typeId
    return none

fn corearchVariableCount(state: &CorearchProgram) -> int:
    maximum: int, mut = -1
    for entry in state.program.entries:
        match entry.variable:
            | none => next
            | found =>
                if found > maximum:
                    maximum = found
    for node in state.program.nodes:
        match node.destinationVariable:
            | none => next
            | found =>
                if found > maximum:
                    maximum = found
    for global in state.globals:
        if global.variable > maximum:
            maximum = global.variable
    return maximum + 1

fn corearchSetEntryRuntimeHome(state: &mut CorearchProgram, index: int, value: int):
    if index < 0 || index >= sequenceCount(state.entries):
        return Err CorearchEntryError::NoSuchRow(<index: index, count: sequenceCount(state.entries)>)
    updated: [CorearchEntry], mut = []
    for i in 0..sequenceCount(state.entries):
        row := state.entries[i]
        if i == index:
            updated = [...updated, <entry: row.entry, runtimeHome: value>]
        else:
            updated = [...updated, row]
    state.entries = updated

fn corearchSetEntryLiveEnd(state: &mut CorearchProgram, index: int, value: int):
    if index < 0 || index >= sequenceCount(state.entries):
        return Err CorearchEntryError::NoSuchRow(<index: index, count: sequenceCount(state.entries)>)
    updated: [CorearchEntry], mut = []
    for i in 0..sequenceCount(state.entries):
        row := state.entries[i]
        if i == index:
            old := row.entry
            changed := <
                entry: <
                    variable: old.variable
                    version: old.version
                    definition: old.definition
                    liveStart: old.liveStart
                    liveEnd: value
                    flags: old.flags
                    identity: old.identity
                    recipe: old.recipe
                    authority: old.authority
                    location: old.location
                    locationRef: old.locationRef
                    persistence: old.persistence
                    replicability: old.replicability
                >
                runtimeHome: row.runtimeHome
            >
            updated = [...updated, changed]
        else:
            updated = [...updated, row]
    state.entries = updated
