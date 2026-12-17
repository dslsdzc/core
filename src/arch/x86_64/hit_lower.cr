// === src/arch/x86_64/hit_lower.cr ===
// Lowering layer for HIT: a straight-line IR subset to a typed event stream and
// a constant pool.
//
// Pipeline in table mode inside corearch: IR, lowering in this file, event
// stream, table projection, bytes.
//
// The lowering result is a value (`HitEncoding`), not a set of globals: the
// caller owns it, passes it to emission, and reads its diagnostics afterwards.
// Nothing in this file is shared between compilations.
//
// An event is a record:
//   instruction  the IR instruction it realizes
//   id           the table event id (sub=1, nand=2, load=3, store=4, jump=5)
//   destination  the result variable, absent for events with no result
//   first        the first operand, absent when the event has none
//   second       the second operand, absent when the event has none
// An operand carries a value and what the value names. A jump's operand names an
// event ordinal; an immediate's operand is the value itself. There is no flag
// word and no unused zero.
//
// Lowering rules for the straight-line subset:
//   BackendOpKind::Const n: load event from a pool slot; the pool value is written to ELF
//     rodata during emission.
//   BackendOpKind::Binary with Sub: one sub event.
//   BackendOpKind::Binary with Add: sub(a, sub(0, b)). Event 1 computes sub(d, pool0, b);
//     event 2 computes sub(d, a, d). The encoder reads before writing, so the
//     intermediate value can live in d. The destination must differ from a;
//     otherwise the instruction is not covered.
//   BackendOpKind::Load and BackendOpKind::Store: load or store event. The encoder rejects globals and
//     unsupported shapes before emission.
//   Other BackendOpKind::Binary operations: not covered by the table.
// An instruction the lowering layer cannot realize is uncovered. Table mode has
// one emitter, so an uncovered instruction is a compile error.
//
// Constant pool: entries are values, deduplicated by value. Values are written
// to .rodata after emission; pool references are recorded in `poolPatches` by
// the encoder and filled by elf.cr.
//
// This file is the x86-64 instance's lowering layer: it reads the x86 table and
// the x86 frame model. The paradigm-independent kernel lives in
// src/arch/hit/hit_kernel.cr and knows nothing about it.
//
// It is part of two builds: the corearch concat list, after the adapter and
// before the architecture files, and the project-mode unit
// src/targets/x86_64/linux/elf/_import.cr. The import lines also let standalone
// `corec check` and project mode resolve symbols; concat builds strip them.

import io
import fmt
import ast
import globals

// ------------------------------------------------------------------
// Event model
// ------------------------------------------------------------------

// What an operand names.
enum HitOperandSource:
    | Variable
    | Scratch
    | PoolSlot
    | EventOrdinal
    | EventLabel
    | Label
    | Literal

type HitOperand = <
    value: int
    source: HitOperandSource
>

type HitLoweredEvent = <
    instruction: int
    id: int
    destination: HitOperand?
    first: HitOperand?
    second: HitOperand?
    third: HitOperand?
>

// A destination is a result variable or a scratch slot. Scratch slots are frame
// storage the lowering layer owns, so an intermediate value has somewhere to
// live without inventing a new IR variable.
fn hitVariableOperand(variable: int) -> HitOperand:
    return <value: variable, source: HitOperandSource::Variable>

fn hitDestination(variable: int) -> HitOperand:
    return hitVariableOperand(variable)

// The half-open event range one instruction owns.
type HitEventRange = <
    start: int
    count: int
>

// Whether the lowering layer handled an instruction. Table mode has one emitter:
// an uncovered instruction is a compile error, not a fallback to the old encoder.
enum HitInstructionCoverage:
    | Uncovered
    | Covered(<range: HitEventRange>)

// What a relocation target names: an event ordinal, an IR label, a function, or
// an external symbol.
enum HitRelocationKind:
    | Event
    | Label
    | Function
    | FunctionAddress
    | External

type HitRelocation = <
    kind: HitRelocationKind
    position: int
    target: int
>

// A constant-pool reference recorded at a byte position.
type HitPoolPatch = <
    position: int
    slot: int
>

// One value case of a lowered MATCH.
type HitMatchCase = <
    value: int
    label: int
>

// A symbolic position inside one event stream. Created before the target is
// emitted and resolved after lowering; no caller adds event ordinals by hand.
type HitEventLabel = <
    id: int
>

// Named synthesis temporaries. The slot number is an encoding detail; callers
// name what the value means.
enum HitTemporary:
    | Accumulator
    | Factor
    | Count
    | Swap
    | Unit

// An IR label and the instruction it marks.
type HitLabel = <
    id: int
    instruction: int
>

// Lowering result and encoder bookkeeping for one emission.
// One instruction a rule could not lower. The rule name and operation travel
// with the instruction index, so the boundary can report why.
type LoweringUncovered = <
    instruction: int
    operation: BackendOpKind
    rule: string
>

type HitEncoding = <
    events: [HitLoweredEvent]
    eventCount: int
    eventsCap: int
    ranges: [HitInstructionCoverage]
    rangeCount: int
    rangesCap: int
    // One entry per instruction the lowering rules classified as uncovered.
    uncovered: [LoweringUncovered]
    uncoveredCount: int
    uncoveredCap: int
    pool: string
    poolCount: int
    poolCap: int
    poolPatches: [HitPoolPatch]
    poolPatchCount: int
    poolPatchesCap: int
    relocations: [HitRelocation]
    relocationCount: int
    relocationsCap: int
    eventPositions: string
    positionCount: int
    positionsCap: int
    labels: [HitLabel]
    labelCount: int
    labelsCap: int
    eventLabels: string
    eventLabelCount: int
    eventLabelsCap: int
    instructionPositions: string
    instructionPositionCount: int
    instructionPositionsCap: int
    tabledCount: int
    scratchBase: int
    program: CorearchProgram
>

fn hitEncodingNew(program: CorearchProgram) -> HitEncoding:
    return <
        events: []
        eventCount: 0
        eventsCap: 0
        ranges: []
        rangeCount: 0
        rangesCap: 0
        uncovered: []
        uncoveredCount: 0
        uncoveredCap: 0
        pool: ""
        poolCount: 0
        poolCap: 0
        poolPatches: []
        poolPatchCount: 0
        poolPatchesCap: 0
        relocations: []
        relocationCount: 0
        relocationsCap: 0
        eventPositions: ""
        positionCount: 0
        positionsCap: 0
        labels: []
        labelCount: 0
        labelsCap: 0
        eventLabels: ""
        eventLabelCount: 0
        eventLabelsCap: 0
        instructionPositions: ""
        instructionPositionCount: 0
        instructionPositionsCap: 0
        tabledCount: 0
        scratchBase: 0
        program: program
    >

fn hitEncodingReset(encoding: &mut HitEncoding):
    encoding.events = []
    encoding.eventCount = 0
    encoding.eventsCap = 0
    encoding.ranges = []
    encoding.rangeCount = 0
    encoding.rangesCap = 0
    encoding.uncovered = []
    encoding.uncoveredCount = 0
    encoding.uncoveredCap = 0
    encoding.pool = ""
    encoding.poolCount = 0
    encoding.poolCap = 0
    encoding.poolPatches = []
    encoding.poolPatchCount = 0
    encoding.poolPatchesCap = 0
    encoding.relocations = []
    encoding.relocationCount = 0
    encoding.relocationsCap = 0
    encoding.eventPositions = ""
    encoding.positionCount = 0
    encoding.positionsCap = 0
    encoding.labels = []
    encoding.labelCount = 0
    encoding.labelsCap = 0
    encoding.eventLabels = ""
    encoding.eventLabelCount = 0
    encoding.eventLabelsCap = 0
    encoding.instructionPositions = ""
    encoding.instructionPositionCount = 0
    encoding.instructionPositionsCap = 0
    encoding.tabledCount = 0
    encoding.scratchBase = 0

fn hitEventAppend(encoding: &mut HitEncoding, event: HitLoweredEvent):
    encoding.events = [...encoding.events, event]
    encoding.eventCount = sequenceCount(encoding.events)
    encoding.eventsCap = encoding.eventCount

fn hitEventAt(encoding: &HitEncoding, index: int) -> HitLoweredEvent:
    return encoding.events[index]

// Diagnostic spelling of an operand source for X86Error payloads.
fn hitOperandSourceName(source: HitOperandSource) -> string:
    return match source:
        | HitOperandSource::Variable => "variable"
        | HitOperandSource::Scratch => "scratch"
        | HitOperandSource::PoolSlot => "pool slot"
        | HitOperandSource::EventOrdinal => "event ordinal"
        | HitOperandSource::EventLabel => "event label"
        | HitOperandSource::Label => "label"
        | HitOperandSource::Literal => "literal"

fn hitRequiredOperand(operand: HitOperand?, slot: string, instruction: int) -> HitOperand:
    return match operand:
        | none => return Err HitLowerError::MissingOperand(<slot: slot, instruction: instruction>)
        | found => found

fn hitRequiredDestination(destination: HitOperand?, slot: string, instruction: int) -> HitOperand:
    return match destination:
        | none => return Err HitLowerError::MissingOperand(<slot: slot, instruction: instruction>)
        | found => found

// The event range of one instruction, or `none` when the instruction has no
// events because it is outside the lowered subset.
fn hitEventRangeOf(range: HitEventRange?, instruction: int) -> HitEventRange:
    return match range:
        | none => return Err X86Error::InstructionUncovered(<instruction: instruction, rule: "unknown">)
        | found => found

fn hitEventsFor(encoding: &HitEncoding, instr: int) -> HitEventRange?:
    if instr < 0 || instr >= encoding.rangeCount:
        return none
    match encoding.ranges[instr]:
        | HitInstructionCoverage::Uncovered => return none
        | HitInstructionCoverage::Covered(<range: range>) => return range

// Derive the per-instruction ranges from the events, which are in instruction
// order. Runs once after lowering or injection; lookups never walk the events.
fn hitEventRangesBuild(encoding: &mut HitEncoding, covered: string):
    count := backendInstructionCount(&encoding.program)
    ranges: [HitInstructionCoverage], mut = []
    cursor: int, mut = 0
    for instr in 0..count:
        start := cursor
        while cursor < encoding.eventCount && encoding.events[cursor].instruction == instr:
            cursor += 1
        handled := decodeField(covered, instr * 8, signedLittleEndianField(8)) != 0
        if handled || start < cursor:
            ranges = [...ranges, HitInstructionCoverage::Covered(<range: <start: start, count: cursor - start>>)]
        else:
            ranges = [...ranges, HitInstructionCoverage::Uncovered]
    encoding.ranges = ranges
    encoding.rangeCount = count
    encoding.rangesCap = count

// Record the emission byte position of an event ordinal. Ordinals are set in
// order as the encoder walks the stream.
fn hitEventPositionSet(encoding: &mut HitEncoding, ordinal: int, position: int):
    if ordinal == encoding.positionCount:
        if encoding.positionCount >= encoding.positionsCap:
            newCap := if encoding.positionsCap > 0 => encoding.positionsCap * 2 else => 16
            grown := alloc(newCap * 8)
            if encoding.positionCount > 0:
                byteCopy(encoding.eventPositions, 0, grown, 0, encoding.positionCount * 8)
            encoding.eventPositions = grown
            encoding.positionsCap = newCap
        encodeField(encoding.eventPositions, encoding.positionCount * 8, position, littleEndianField(8))
        encoding.positionCount += 1
        return
    if ordinal > encoding.positionCount:
        return Err HitLowerError::EventPositionOutOfOrder(<ordinal: ordinal, count: encoding.positionCount>)
    positions := alloc(encoding.positionCount * 8)
    for index in 0..encoding.positionCount:
        existing := decodeField(encoding.eventPositions, index * 8, signedLittleEndianField(8))
        updated := if index == ordinal => position else => existing
        encodeField(positions, index * 8, updated, littleEndianField(8))
    encoding.eventPositions = positions
    encoding.positionCount = encoding.positionCount
    encoding.positionsCap = encoding.positionCount

// The byte position an event ordinal was emitted at, or `none` when the ordinal
// was never emitted.
fn hitEventPosition(encoding: &HitEncoding, ordinal: int) -> int?:
    if ordinal < 0 || ordinal >= encoding.positionCount:
        return none
    return decodeField(encoding.eventPositions, ordinal * 8, signedLittleEndianField(8))

// A new symbolic event position: created now, placed later.
fn hitNewEventLabel(encoding: &mut HitEncoding) -> HitEventLabel:
    id := encoding.eventLabelCount
    if encoding.eventLabelCount >= encoding.eventLabelsCap:
        newCap := if encoding.eventLabelsCap > 0 => encoding.eventLabelsCap * 2 else => 16
        grown := alloc(newCap * 8)
        if encoding.eventLabelCount > 0:
            byteCopy(encoding.eventLabels, 0, grown, 0, encoding.eventLabelCount * 8)
        encoding.eventLabels = grown
        encoding.eventLabelsCap = newCap
    encodeField(encoding.eventLabels, encoding.eventLabelCount * 8, -1, littleEndianField(8))
    encoding.eventLabelCount += 1
    return <id: id>

// Place a symbolic event position at the current end of the stream.
fn hitPlaceEventLabel(encoding: &mut HitEncoding, label: HitEventLabel):
    if label.id < 0 || label.id >= encoding.eventLabelCount:
        return Err HitLowerError::MissingEventLabel(<id: label.id>)
    encodeField(encoding.eventLabels, label.id * 8, encoding.eventCount, littleEndianField(8))

fn hitEventLabelOrdinal(encoding: &HitEncoding, id: int) -> int?:
    if id < 0 || id >= encoding.eventLabelCount:
        return none
    ordinal := decodeField(encoding.eventLabels, id * 8, signedLittleEndianField(8))
    if ordinal < 0:
        return none
    return ordinal

// Replace every symbolic event position with its ordinal. Runs once after
// lowering; the emitter only ever sees ordinals.
fn hitResolveEventLabels(encoding: &mut HitEncoding):
    count := encoding.eventCount
    resolved: [HitLoweredEvent], mut = []
    for index in 0..count:
        event := encoding.events[index]
        first := hitResolveEventLabelOperand(encoding, event.first)
        second := hitResolveEventLabelOperand(encoding, event.second)
        third := hitResolveEventLabelOperand(encoding, event.third)
        resolved = [...resolved, <instruction: event.instruction, id: event.id, destination: event.destination, first: first, second: second, third: third>]
    encoding.events = resolved
    encoding.eventCount = count
    encoding.eventsCap = count

fn hitResolveEventLabelOperand(encoding: &HitEncoding, operand: HitOperand?) -> HitOperand?:
    match operand:
        | none => return none
        | found =>
            if x86SourceId(found.source) != 4:
                return found
            ordinal := match hitEventLabelOrdinal(encoding, found.value):
                | none => return Err HitLowerError::UnplacedEventLabel(<id: found.value>)
                | value => value
            return <value: ordinal, source: HitOperandSource::EventOrdinal>

// Operand slots are present when their ids are non-negative. A rule states the
// slots it needs once instead of repeating the comparison chain.
fn hitOperandsPresent2(a: int, b: int) -> bool:
    return a >= 0 && b >= 0

fn hitOperandsPresent3(a: int, b: int, c: int) -> bool:
    return a >= 0 && b >= 0 && c >= 0

// The scratch frame is an ordered list of names; a temporary's storage index is
// its position in that list, so the rules carry names and the layout is one
// declaration.
fn hitScratchOrder() -> [HitTemporary]:
    return [HitTemporary::Accumulator, HitTemporary::Factor, HitTemporary::Count, HitTemporary::Swap, HitTemporary::Unit]

// Frame slots reserved for lowering: exactly the named temporaries. The count is
// derived from the order list, so adding a temporary grows the frame by one slot
// without a second capacity constant.
fn scratchSlotCount() -> int:
    return sequenceCount(hitScratchOrder())

fn hitTemporary(temporary: HitTemporary) -> HitOperand:
    index: int, mut = 0
    for item in hitScratchOrder():
        if item == temporary:
            break
        index += 1
    return <value: index, source: HitOperandSource::Scratch>

// One event a synthesis rule describes before it is placed in the stream. It has
// no instruction index and no ordinals: the combinators below assign those.
type HitSynthesisEvent = <
    id: int
    destination: HitOperand?
    first: HitOperand?
    second: HitOperand?
    third: HitOperand?
>

fn hitEmitSynthesisEvent(encoding: &mut HitEncoding, instr: int, event: HitSynthesisEvent):
    lowered := <instruction: instr, id: event.id, destination: event.destination, first: event.first, second: event.second, third: event.third>
    hitEventAppend(encoding, lowered)

// Structured conditional: run the body when the condition does not match the
// value. A synthesis rule states the condition, never the skip label.
fn hitSynthesizeIf(encoding: &mut HitEncoding, instr: int, branchId: int, condition: HitOperand, value: int, body: [HitSynthesisEvent]):
    skip := hitNewEventLabel(encoding)
    branchEvent := <id: branchId, destination: none, first: condition, second: <value: value, source: HitOperandSource::Literal>, third: <value: skip.id, source: HitOperandSource::EventLabel>>
    hitEmitSynthesisEvent(encoding, instr, branchEvent)
    for event in body:
        hitEmitSynthesisEvent(encoding, instr, event)
    hitPlaceEventLabel(encoding, skip)

// Structured repetition: leave when the condition matches the value, otherwise run the
// body once and come back. The body is a data value, so it carries no control
// flow and no event ordinals.
fn hitSynthesizeWhile(encoding: &mut HitEncoding, instr: int, branchId: int, jumpId: int, condition: HitOperand, value: int, body: [HitSynthesisEvent]):
    top := hitNewEventLabel(encoding)
    done := hitNewEventLabel(encoding)
    hitPlaceEventLabel(encoding, top)
    branchEvent := <id: branchId, destination: none, first: condition, second: <value: value, source: HitOperandSource::Literal>, third: <value: done.id, source: HitOperandSource::EventLabel>>
    hitEmitSynthesisEvent(encoding, instr, branchEvent)
    for event in body:
        hitEmitSynthesisEvent(encoding, instr, event)
    backEvent := <id: jumpId, destination: none, first: <value: top.id, source: HitOperandSource::EventLabel>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, backEvent)
    hitPlaceEventLabel(encoding, done)

// Structured conditional with two arms: the branch jumps to the false arm when
// the condition matches the value, so the true arm falls through.
fn hitSynthesizeIfElse(encoding: &mut HitEncoding, instr: int, branchId: int, jumpId: int, condition: HitOperand, value: int, trueBody: [HitSynthesisEvent], falseBody: [HitSynthesisEvent]):
    falseLabel := hitNewEventLabel(encoding)
    endLabel := hitNewEventLabel(encoding)
    branchEvent := <id: branchId, destination: none, first: condition, second: <value: value, source: HitOperandSource::Literal>, third: <value: falseLabel.id, source: HitOperandSource::EventLabel>>
    hitEmitSynthesisEvent(encoding, instr, branchEvent)
    for event in trueBody:
        hitEmitSynthesisEvent(encoding, instr, event)
    endEvent := <id: jumpId, destination: none, first: <value: endLabel.id, source: HitOperandSource::EventLabel>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, endEvent)
    hitPlaceEventLabel(encoding, falseLabel)
    for event in falseBody:
        hitEmitSynthesisEvent(encoding, instr, event)
    hitPlaceEventLabel(encoding, endLabel)

// The instruction an IR label marks, or `none` when the label was never seen.
fn hitLabelInstruction(encoding: &HitEncoding, id: int) -> int?:
    for index in 0..encoding.labelCount:
        label := encoding.labels[index]
        if label.id == id:
            return label.instruction
    return none

// Record the byte position where an instruction starts. Every instruction is
// recorded, including one the table does not cover: a label after it must still
// resolve to a real position even when neighboring instructions are uncovered.
fn hitInstructionPositionSet(encoding: &mut HitEncoding, instruction: int, position: int):
    if instruction == encoding.instructionPositionCount:
        if encoding.instructionPositionCount >= encoding.instructionPositionsCap:
            newCap := if encoding.instructionPositionsCap > 0 => encoding.instructionPositionsCap * 2 else => 16
            grown := alloc(newCap * 8)
            if encoding.instructionPositionCount > 0:
                byteCopy(encoding.instructionPositions, 0, grown, 0, encoding.instructionPositionCount * 8)
            encoding.instructionPositions = grown
            encoding.instructionPositionsCap = newCap
        encodeField(encoding.instructionPositions, encoding.instructionPositionCount * 8, position, littleEndianField(8))
        encoding.instructionPositionCount += 1
        return
    if instruction > encoding.instructionPositionCount:
        return Err HitLowerError::InstructionPositionOutOfOrder(<instruction: instruction, count: encoding.instructionPositionCount>)
    positions := alloc(encoding.instructionPositionCount * 8)
    for index in 0..encoding.instructionPositionCount:
        existing := decodeField(encoding.instructionPositions, index * 8, signedLittleEndianField(8))
        updated := if index == instruction => position else => existing
        encodeField(positions, index * 8, updated, littleEndianField(8))
    encoding.instructionPositions = positions
    encoding.instructionPositionCount = encoding.instructionPositionCount
    encoding.instructionPositionsCap = encoding.instructionPositionCount

fn hitInstructionPosition(encoding: &HitEncoding, instruction: int) -> int?:
    if instruction < 0 || instruction >= encoding.instructionPositionCount:
        return none
    return decodeField(encoding.instructionPositions, instruction * 8, signedLittleEndianField(8))

// ------------------------------------------------------------------
// Constant pool
// ------------------------------------------------------------------

// Intern a pool value by value and return its slot.
fn hitPoolIntern(encoding: &mut HitEncoding, value: int) -> int:
    for index in 0..encoding.poolCount:
        if decodeField(encoding.pool, index * 8, signedLittleEndianField(8)) == value:
            return index
    slot := encoding.poolCount
    if encoding.poolCount >= encoding.poolCap:
        newCap := if encoding.poolCap > 0 => encoding.poolCap * 2 else => 16
        grown := alloc(newCap * 8)
        if encoding.poolCount > 0:
            byteCopy(encoding.pool, 0, grown, 0, encoding.poolCount * 8)
        encoding.pool = grown
        encoding.poolCap = newCap
    encodeField(encoding.pool, slot * 8, value, littleEndianField(8))
    encoding.poolCount += 1
    return slot

// Record a pool reference at a byte position. elf.cr fills it after rodata is
// final.
fn hitPoolPatchAdd(encoding: &mut HitEncoding, position: int, slot: int):
    encoding.poolPatches = [...encoding.poolPatches, <position: position, slot: slot>]
    encoding.poolPatchCount = sequenceCount(encoding.poolPatches)
    encoding.poolPatchesCap = encoding.poolPatchCount

// ------------------------------------------------------------------
// Relocations
// ------------------------------------------------------------------

fn hitRelocationAdd(encoding: &mut HitEncoding, kind: HitRelocationKind, position: int, target: int):
    encoding.relocations = [...encoding.relocations, <kind: kind, position: position, target: target>]
    encoding.relocationCount = sequenceCount(encoding.relocations)
    encoding.relocationsCap = encoding.relocationCount

// ------------------------------------------------------------------
// Lowering rules: straight-line IR to event stream
// ------------------------------------------------------------------

enum LoweringOutcome:
    | Covered
    | Uncovered(<detail: LoweringUncovered>)

fn hitUncovered(instr: int, operation: BackendOpKind, rule: string) -> LoweringOutcome:
    return LoweringOutcome::Uncovered(<detail: <instruction: instr, operation: operation, rule: rule>>)

fn hitRuleOutcomeOfBoolean(covered: bool, instr: int, operation: BackendOpKind, rule: string) -> LoweringOutcome:
    return match covered:
        | true => LoweringOutcome::Covered
        | false => hitUncovered(instr, operation, rule)

// Lower one IR instruction. The answer says whether this instruction has a
// table realization. An uncovered instruction is an error in table mode; there
// is no second emitter to fall back to.
// Annotation opcodes carry no runtime code. They are covered with an empty
// event span, not rejected as unsupported.
fn hitLowerInstruction(encoding: &mut HitEncoding, instr: int, table: &X86Table, taggedInts: bool) -> bool:
    instruction := backendInstructionAt(&encoding.program, instr)
    outcome := match instruction.op:
        | BackendOpKind::Nop | BackendOpKind::Inline | BackendOpKind::NoBoundsCheck => LoweringOutcome::Covered
        | BackendOpKind::Fast | BackendOpKind::Unroll | BackendOpKind::Section => LoweringOutcome::Covered
        | BackendOpKind::Const => hitRuleConst(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Binary => hitRuleBinary(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Unary => hitRuleUnary(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Call => hitRuleCall(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::CallExtern => hitRuleCallExtern(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Return => hitRuleReturn(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Alloc => hitRuleAlloc(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::AllocStruct => hitRuleAllocStruct(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::AllocArray => hitRuleAllocArray(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Store => hitRuleStore(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Load => hitRuleLoad(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::LoadField => hitRuleLoadField(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::StoreField => hitRuleStoreField(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::LoadIndex => hitRuleLoadIndex(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::StoreIndex => hitRuleStoreIndex(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::LoadIndexVar => hitRuleLoadIndexVar(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::StoreIndexVar => hitRuleStoreIndexVar(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::MakeEnum => hitRuleMakeEnum(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::MakeOutcome => hitRuleMakeOutcome(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Move => hitRuleMove(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Ref => hitRuleRef(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Jump => hitRuleJump(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Label => hitRuleLabel(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::LoadEnumTag => hitRuleLoadEnumTag(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Slice => hitRuleSlice(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Deref => hitRuleDeref(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::StorePtr => hitRuleStorePtr(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::AddrIndex => hitRuleAddrIndex(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::BoundsCheck => hitRuleBoundsCheck(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Match => hitRuleMatch(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::Unreachable => hitRuleUnreachable(encoding, instr, table, instruction)
        | BackendOpKind::LazyThunk => hitRuleLazyThunk(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::LazyForce => hitRuleLazyForce(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::FnAddr => hitRuleFnAddr(encoding, instr, table, instruction, taggedInts)
        | BackendOpKind::CallInd => hitRuleCallInd(encoding, instr, table, instruction, taggedInts)
        // ArenaNew/ArenaReset carry region-planning metadata, not machine work:
        // the stack backend has no arena object, so they are covered by
        // definition and emit nothing.
        | BackendOpKind::ArenaNew | BackendOpKind::ArenaReset | BackendOpKind::ArenaClear => LoweringOutcome::Covered
        // Approx is a semantic-permission annotation on a variable declaration;
        // it carries no runtime work.
        | BackendOpKind::Approx => LoweringOutcome::Covered
        | BackendOpKind::PtrOf => hitRuleViewConvert(encoding, instr, table, instruction, "PtrOf")
        | BackendOpKind::StrOf => hitRuleViewConvert(encoding, instr, table, instruction, "StrOf")
        | BackendOpKind::I2F => hitRuleI2F(encoding, instr, table, instruction)
        | BackendOpKind::F2I => hitRuleF2I(encoding, instr, table, instruction)
        // IR_YIELD is the eager value pass: the yielded value already lives in
        // its IR variable, and the activation switch (when the program uses the
        // conc mapping) is the following IR_CALL to conc_flow_yield/conc_yield.
        // The stack backend has no separate send object, so the annotation
        // itself emits nothing.
        | BackendOpKind::Yield => LoweringOutcome::Covered
        | BackendOpKind::Phi =>
            LoweringOutcome::Covered
        | BackendOpKind::Await =>
            hitUncovered(instr, instruction.op, "notCovered")
        | BackendOpKind::ConstBig | BackendOpKind::HotpatchRoute | BackendOpKind::DynTag | BackendOpKind::Unknown =>
            hitUncovered(instr, instruction.op, "notCovered")
    return match outcome:
        | LoweringOutcome::Covered => true
        | LoweringOutcome::Uncovered(<detail: detail>) =>
            encoding.uncovered = [...encoding.uncovered, detail]
            encoding.uncoveredCount = sequenceCount(encoding.uncovered)
            encoding.uncoveredCap = encoding.uncoveredCount
            false

// Synthesize base + offset into a scratch slot: load the constant offset, negate
// it, subtract from the base. A table without the events is malformed.
fn hitSynthesizeAddress(encoding: &mut HitEncoding, instr: int, table: &X86Table, base: int, offset: int) -> HitOperand:
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    zero := hitPoolIntern(encoding, 0)
    offsetSlot := hitPoolIntern(encoding, offset)
    unit := hitTemporary(HitTemporary::Unit)
    swap := hitTemporary(HitTemporary::Swap)
    address := hitTemporary(HitTemporary::Accumulator)
    offsetEvent := <instruction: instr, id: loadId, destination: unit, first: <value: offsetSlot, source: HitOperandSource::PoolSlot>, second: none, third: none>
    hitEventAppend(encoding, offsetEvent)
    negEvent := <instruction: instr, id: subId, destination: swap, first: <value: zero, source: HitOperandSource::PoolSlot>, second: unit, third: none>
    hitEventAppend(encoding, negEvent)
    addEvent := <instruction: instr, id: subId, destination: address, first: <value: base, source: HitOperandSource::Variable>, second: swap, third: none>
    hitEventAppend(encoding, addEvent)
    return address

// Add two operands into a scratch destination. add(a,b) = a - (0 - b); the
// temporary lives in the Swap slot, so callers must not pass Swap as an input.
fn hitSynthesizeAdd(encoding: &mut HitEncoding, instr: int, table: &X86Table, destination: HitOperand, first: HitOperand, second: HitOperand):
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    zero := hitPoolIntern(encoding, 0)
    swap := hitTemporary(HitTemporary::Swap)
    negEvent := <instruction: instr, id: subId, destination: swap, first: <value: zero, source: HitOperandSource::PoolSlot>, second: second, third: none>
    hitEventAppend(encoding, negEvent)
    addEvent := <instruction: instr, id: subId, destination: destination, first: first, second: swap, third: none>
    hitEventAppend(encoding, addEvent)

// base + index*8 for a variable index: three doublings (index + index), then add
// the base. Factor, Count and Unit hold the three stage results; Swap is the
// scratch used inside each add.
fn hitSynthesizeWordIndex(encoding: &mut HitEncoding, instr: int, table: &X86Table, base: int, index: int, address: HitOperand, taggedInts: bool):
    // Three doublings scale a raw index by 8. A tagged index is already
    // scaled by 2, so it needs only two doublings to reach the byte offset.
    stages := if taggedInts => [HitTemporary::Factor, HitTemporary::Count] else => [HitTemporary::Factor, HitTemporary::Count, HitTemporary::Unit]
    source: mut = hitVariableOperand(index)
    for stage in stages:
        doubled := hitTemporary(stage)
        hitSynthesizeAdd(encoding, instr, table, doubled, source, source)
        source = doubled
    hitSynthesizeAdd(encoding, instr, table, address, hitVariableOperand(base), source)

fn hitRuleConst(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // A string constant loads its rodata address; the offset is interned by
    // the emitter and resolved after rodata layout.
    if backendTypeKind(typeKind) == BackendTypeKind::Str:
        if hitOperandsPresent2(destination, first) == false:
            return hitUncovered(instr, instruction.op, "Const")
        stringId := x86RequiredEventId(table, X86EventKind::CstStr)
        stringEvent := <instruction: instr, id: stringId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Literal>, second: none, third: none>
        hitEventAppend(encoding, stringEvent)
        return LoweringOutcome::Covered
    if destination < 0:
        return hitUncovered(instr, instruction.op, "Const")
    if taggedInts && backendTypeKind(typeKind) == BackendTypeKind::Int:
        first = first * 2
    id := x86RequiredEventId(table, X86EventKind::Load)
    slot := hitPoolIntern(encoding, first)
    poolEvent := <instruction: instr, id: id, destination: hitDestination(destination), first: <value: slot, source: HitOperandSource::PoolSlot>, second: none, third: none>
    hitEventAppend(encoding, poolEvent)
    return LoweringOutcome::Covered
fn hitRuleBinary(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    // The legacy operand type is the operands' type. v13's node type is the
    // result type, which is Bool for every comparison, so take the kind from the
    // first operand instead of the v13 result row.
    effective := instruction
    operatorKind := backendBinaryOp(instruction.third)
    comparisonOrLogical := operatorKind == BackendBinaryOp::Eq || operatorKind == BackendBinaryOp::Ne || operatorKind == BackendBinaryOp::Lt || operatorKind == BackendBinaryOp::Le || operatorKind == BackendBinaryOp::Gt || operatorKind == BackendBinaryOp::Ge || operatorKind == BackendBinaryOp::And || operatorKind == BackendBinaryOp::Or
    operandKind := BackendTypeKind::Other
    if instruction.first >= 0:
        operandKind = backendVarTypeKind(&encoding.program, instruction.first)
    if operandKind == BackendTypeKind::Other && instruction.second >= 0:
        operandKind = backendVarTypeKind(&encoding.program, instruction.second)
    if operandKind == BackendTypeKind::Other:
        operandKind = BackendTypeKind::Int
    if (comparisonOrLogical || backendTypeKind(instruction.typeKind) == BackendTypeKind::Other) && operandKind != BackendTypeKind::Other:
        effective = instruction... { typeKind: backendTypeKindCode(operandKind) }
    if backendTypeKind(effective.typeKind) == BackendTypeKind::Other:
        effective = effective... { typeKind: backendTypeKindCode(BackendTypeKind::Int) }
    if backendTypeKindIsDecimal(backendTypeKind(effective.typeKind)):
        return hitRuleDecimal(encoding, instr, table, effective)
    // Exhaustive operator dispatch: enum equality compares raw handles, so the
    // family is selected by match, not by a chain of `==` tests.
    return match backendBinaryOp(effective.third):
        | BackendBinaryOp::Sub => hitRuleBinarySub(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Mul => hitRuleBinaryMul(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Add => hitRuleBinaryAdd(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Eq => hitRuleBinaryComparison(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Ne => hitRuleBinaryComparison(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Lt => hitRuleBinaryComparison(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Le => hitRuleBinaryComparison(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Gt => hitRuleBinaryComparison(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Ge => hitRuleBinaryComparison(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Div => hitRuleBinaryDiv(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Mod => hitRuleBinaryMod(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::And => hitRuleBinaryAnd(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Or => hitRuleBinaryOr(encoding, instr, table, effective, taggedInts)
        | BackendBinaryOp::Shl => hitUncovered(instr, effective.op, "Shift")
        | BackendBinaryOp::Shr => hitUncovered(instr, effective.op, "Shift")
        | BackendBinaryOp::Unknown => hitUncovered(instr, effective.op, "Binary")

// Decimal arithmetic and comparison. The value is a binary64 bit pattern; the
// emitter selects addsd/subsd/mulsd/divsd or ucomisd+setcc.
fn dexCompareCode(op: BackendBinaryOp) -> int:
    return match op:
        | BackendBinaryOp::Eq => 0
        | BackendBinaryOp::Ne => 1
        | BackendBinaryOp::Lt => 2
        | BackendBinaryOp::Le => 3
        | BackendBinaryOp::Gt => 4
        | BackendBinaryOp::Ge => 5
        | BackendBinaryOp::Add => -1
        | BackendBinaryOp::Sub => -1
        | BackendBinaryOp::Mul => -1
        | BackendBinaryOp::Div => -1
        | BackendBinaryOp::Mod => -1
        | BackendBinaryOp::And => -1
        | BackendBinaryOp::Or => -1
        | BackendBinaryOp::Shl => -1
        | BackendBinaryOp::Shr => -1
        | BackendBinaryOp::Unknown => -1

fn hitRuleDecimal(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    op := backendBinaryOp(instruction.third)
    kindCode := dexCompareCode(op)
    if kindCode >= 0:
        if hitOperandsPresent3(destination, first, second) == false:
            return hitUncovered(instr, instruction.op, "Binary")
        id := x86RequiredEventId(table, X86EventKind::DexCompare)
        event := <instruction: instr, id: id, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: <value: kindCode, source: HitOperandSource::Literal>>
        hitEventAppend(encoding, event)
        return LoweringOutcome::Covered
    kind := match op:
        | BackendBinaryOp::Add => X86EventKind::DexAdd
        | BackendBinaryOp::Sub => X86EventKind::DexSub
        | BackendBinaryOp::Mul => X86EventKind::DexMul
        | BackendBinaryOp::Div => X86EventKind::DexDiv
        | BackendBinaryOp::Eq => X86EventKind::DexCompare
        | BackendBinaryOp::Ne => X86EventKind::DexCompare
        | BackendBinaryOp::Lt => X86EventKind::DexCompare
        | BackendBinaryOp::Le => X86EventKind::DexCompare
        | BackendBinaryOp::Gt => X86EventKind::DexCompare
        | BackendBinaryOp::Ge => X86EventKind::DexCompare
        | BackendBinaryOp::Mod => return hitUncovered(instr, instruction.op, "DexArithmetic")
        | BackendBinaryOp::And => return hitUncovered(instr, instruction.op, "DexArithmetic")
        | BackendBinaryOp::Or => return hitUncovered(instr, instruction.op, "DexArithmetic")
        | BackendBinaryOp::Shl => return hitUncovered(instr, instruction.op, "DexArithmetic")
        | BackendBinaryOp::Shr => return hitUncovered(instr, instruction.op, "DexArithmetic")
        | BackendBinaryOp::Unknown => return hitUncovered(instr, instruction.op, "DexArithmetic")
    if hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "Binary")
    id := x86RequiredEventId(table, kind)
    event := <instruction: instr, id: id, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, event)
    return LoweringOutcome::Covered

// Bitwise and: the table's nand event// Bitwise and: the table's nand event is a single `and` step; the lowering is
// where the logical reading of the event name is refined.
fn hitRuleBinaryAnd(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    kind := backendTypeKind(instruction.typeKind)
    if kind != BackendTypeKind::Int && kind != BackendTypeKind::Bool:
        return hitUncovered(instr, instruction.op, "ArithmeticType")
    if (taggedInts && kind == BackendTypeKind::Int) || hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "Binary")
    andId := x86RequiredEventId(table, X86EventKind::Nand)
    andEvent := <instruction: instr, id: andId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, andEvent)
    return LoweringOutcome::Covered

// Bitwise or from the arithmetic identity a|b = a + b - (a&b).
fn hitRuleBinaryOr(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    kind := backendTypeKind(instruction.typeKind)
    if kind != BackendTypeKind::Int && kind != BackendTypeKind::Bool:
        return hitUncovered(instr, instruction.op, "ArithmeticType")
    if (taggedInts && kind == BackendTypeKind::Int) || hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "Binary")
    andId := x86RequiredEventId(table, X86EventKind::Nand)
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    andResult := hitTemporary(HitTemporary::Accumulator)
    sum := hitTemporary(HitTemporary::Count)
    andEvent := <instruction: instr, id: andId, destination: andResult, first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, andEvent)
    hitSynthesizeAdd(encoding, instr, table, sum, <value: first, source: HitOperandSource::Variable>, <value: second, source: HitOperandSource::Variable>)
    resultEvent := <instruction: instr, id: subId, destination: hitDestination(destination), first: sum, second: andResult, third: none>
    hitEventAppend(encoding, resultEvent)
    return LoweringOutcome::Covered

fn hitRuleBinarySub(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    if backendTypeKindIsInt(backendTypeKind(instruction.typeKind)) == false:
        return hitUncovered(instr, instruction.op, "ArithmeticType")
    if hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "Binary")
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    subEvent := <instruction: instr, id: subId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, subEvent)
    return LoweringOutcome::Covered

fn hitRuleBinaryMul(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    if backendTypeKindIsInt(backendTypeKind(instruction.typeKind)) == false:
        return hitUncovered(instr, instruction.op, "ArithmeticType")
    return hitRuleOutcomeOfBoolean(hitLowerMul(encoding, table, instr, instruction.destination, instruction.first, instruction.second, taggedInts), instr, instruction.op, "Binary")

fn hitRuleBinaryComparison(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    typeKind := backendTypeKind(instruction.typeKind)
    if backendTypeKindIsDecimal(typeKind):
        return hitUncovered(instr, instruction.op, "DexComparison")
    return match backendBinaryOp(instruction.third):
        | BackendBinaryOp::Eq => hitRuleBinaryEquality(encoding, instr, table, instruction, taggedInts, typeKind)
        | BackendBinaryOp::Ne => hitRuleBinaryEquality(encoding, instr, table, instruction, taggedInts, typeKind)
        | BackendBinaryOp::Lt => hitRuleBinaryOrder(encoding, instr, table, instruction, taggedInts, typeKind)
        | BackendBinaryOp::Le => hitRuleBinaryOrder(encoding, instr, table, instruction, taggedInts, typeKind)
        | BackendBinaryOp::Gt => hitRuleBinaryOrder(encoding, instr, table, instruction, taggedInts, typeKind)
        | BackendBinaryOp::Ge => hitRuleBinaryOrder(encoding, instr, table, instruction, taggedInts, typeKind)
        | BackendBinaryOp::Add => hitUncovered(instr, instruction.op, "Binary")
        | BackendBinaryOp::Sub => hitUncovered(instr, instruction.op, "Binary")
        | BackendBinaryOp::Mul => hitUncovered(instr, instruction.op, "Binary")
        | BackendBinaryOp::Div => hitRuleBinaryDiv(encoding, instr, table, instruction, taggedInts)
        | BackendBinaryOp::Mod => hitRuleBinaryMod(encoding, instr, table, instruction, taggedInts)
        | BackendBinaryOp::And => hitUncovered(instr, instruction.op, "Binary")
        | BackendBinaryOp::Or => hitUncovered(instr, instruction.op, "Binary")
        | BackendBinaryOp::Shl => hitUncovered(instr, instruction.op, "Binary")
        | BackendBinaryOp::Shr => hitUncovered(instr, instruction.op, "Binary")
        | BackendBinaryOp::Unknown => hitUncovered(instr, instruction.op, "Binary")

fn hitRuleBinaryEquality(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool, typeKind: BackendTypeKind) -> LoweringOutcome:
    return match typeKind:
        | BackendTypeKind::Int => hitRuleOutcomeOfBoolean(hitLowerComparison(encoding, table, instr, instruction.destination, instruction.first, instruction.second, instruction.third, taggedInts), instr, instruction.op, "Binary")
        | BackendTypeKind::Bool => hitRuleOutcomeOfBoolean(hitLowerComparison(encoding, table, instr, instruction.destination, instruction.first, instruction.second, instruction.third, taggedInts), instr, instruction.op, "Binary")
        | BackendTypeKind::Char => hitRuleOutcomeOfBoolean(hitLowerComparison(encoding, table, instr, instruction.destination, instruction.first, instruction.second, instruction.third, taggedInts), instr, instruction.op, "Binary")
        | BackendTypeKind::Dex => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::DexS => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Str => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Dyn => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Unit => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Other => hitUncovered(instr, instruction.op, "Binary")

fn hitRuleBinaryOrder(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool, typeKind: BackendTypeKind) -> LoweringOutcome:
    return match typeKind:
        | BackendTypeKind::Int => hitRuleOutcomeOfBoolean(hitLowerComparison(encoding, table, instr, instruction.destination, instruction.first, instruction.second, instruction.third, taggedInts), instr, instruction.op, "Binary")
        | BackendTypeKind::Bool => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Char => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Dex => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::DexS => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Str => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Dyn => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Unit => hitUncovered(instr, instruction.op, "Binary")
        | BackendTypeKind::Other => hitUncovered(instr, instruction.op, "Binary")

fn hitRuleBinaryAdd(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    if backendTypeKindIsInt(backendTypeKind(instruction.typeKind)) == false:
        return hitUncovered(instr, instruction.op, "ArithmeticType")
    if hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "Binary")
    // add(a, b) = sub(a, sub(0, b)). The destination must differ from a;
    // event 1 writes 0-b to d, event 2 writes a-d to d.
    if destination == first:
        return hitUncovered(instr, instruction.op, "Binary")
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    zero := hitPoolIntern(encoding, 0)
    firstEvent := <instruction: instr, id: subId, destination: hitDestination(destination), first: <value: zero, source: HitOperandSource::PoolSlot>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, firstEvent)
    secondEvent := <instruction: instr, id: subId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: <value: destination, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, secondEvent)
    return LoweringOutcome::Covered

// A lazy thunk is a value wrapper: the backend moves the wrapped value into the
// thunk variable. There is no suspension object in the native representation.
fn hitRuleMove(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "Move")
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    moveEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, moveEvent)
    return LoweringOutcome::Covered

fn hitRuleLazyThunk(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "LazyThunk")
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    loadEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, loadEvent)
    return LoweringOutcome::Covered

// Forcing a lazy thunk yields the wrapped value; in the native representation it
// is the same move the thunk performed.
fn hitRuleLazyForce(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "LazyForce")
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    loadEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, loadEvent)
    return LoweringOutcome::Covered

fn hitRuleBinaryDiv(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    if backendTypeKindIsInt(backendTypeKind(instruction.typeKind)) == false:
        return hitUncovered(instr, instruction.op, "ArithmeticType")
    return hitRuleOutcomeOfBoolean(hitLowerDivision(encoding, table, instr, instruction.destination, instruction.first, instruction.second, taggedInts, false), instr, instruction.op, "Binary")

fn hitRuleBinaryMod(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    if backendTypeKindIsInt(backendTypeKind(instruction.typeKind)) == false:
        return hitUncovered(instr, instruction.op, "ArithmeticType")
    return hitRuleOutcomeOfBoolean(hitLowerDivision(encoding, table, instr, instruction.destination, instruction.first, instruction.second, taggedInts, true), instr, instruction.op, "Binary")

// Trap when `condition == value`, then continue.
fn hitSynthesizeTrapIfEqual(encoding: &mut HitEncoding, instr: int, table: &X86Table, branchEqId: int, jumpId: int, trapId: int, condition: HitOperand, value: int):
    trapLabel := hitNewEventLabel(encoding)
    skipLabel := hitNewEventLabel(encoding)
    branchEvent := <id: branchEqId, destination: none, first: condition, second: <value: value, source: HitOperandSource::Literal>, third: <value: trapLabel.id, source: HitOperandSource::EventLabel>>
    hitEmitSynthesisEvent(encoding, instr, branchEvent)
    jumpEvent := <id: jumpId, destination: none, first: <value: skipLabel.id, source: HitOperandSource::EventLabel>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, jumpEvent)
    hitPlaceEventLabel(encoding, trapLabel)
    trapEvent := <id: trapId, destination: none, first: none, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, trapEvent)
    hitPlaceEventLabel(encoding, skipLabel)

// Trap when `condition < value`, then continue.
fn hitSynthesizeTrapIfLess(encoding: &mut HitEncoding, instr: int, table: &X86Table, branchLtId: int, jumpId: int, trapId: int, condition: HitOperand, value: int):
    trapLabel := hitNewEventLabel(encoding)
    skipLabel := hitNewEventLabel(encoding)
    branchEvent := <id: branchLtId, destination: none, first: condition, second: <value: value, source: HitOperandSource::Literal>, third: <value: trapLabel.id, source: HitOperandSource::EventLabel>>
    hitEmitSynthesisEvent(encoding, instr, branchEvent)
    jumpEvent := <id: jumpId, destination: none, first: <value: skipLabel.id, source: HitOperandSource::EventLabel>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, jumpEvent)
    hitPlaceEventLabel(encoding, trapLabel)
    trapEvent := <id: trapId, destination: none, first: none, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, trapEvent)
    hitPlaceEventLabel(encoding, skipLabel)

// Division by repeated subtraction, quotient in Count and remainder in
// Accumulator. Only a positive divisor with a non-negative dividend is covered;
// the violating cases trap instead of producing a wrong value.
fn hitLowerDivision(encoding: &mut HitEncoding, table: &X86Table, instr: int, destination: int, first: int, second: int, taggedInts: bool, remainder: bool) -> bool:
    if hitOperandsPresent3(destination, first, second) == false:
        return false
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    jumpId := x86RequiredEventId(table, X86EventKind::Jump)
    branchEqId := x86RequiredEventId(table, X86EventKind::BranchEq)
    branchLtId := x86RequiredEventId(table, X86EventKind::BranchLt)
    trapId := x86RequiredEventId(table, X86EventKind::Trap)
    zeroSlot := hitPoolIntern(encoding, 0)
    oneSlot := hitPoolIntern(encoding, if taggedInts => 2 else => 1)
    zero := <value: zeroSlot, source: HitOperandSource::PoolSlot>
    one := <value: oneSlot, source: HitOperandSource::PoolSlot>
    dividend := hitTemporary(HitTemporary::Accumulator)
    divisor := hitTemporary(HitTemporary::Factor)
    quotient := hitTemporary(HitTemporary::Count)
    unit := hitTemporary(HitTemporary::Unit)
    difference := hitTemporary(HitTemporary::Swap)
    dividendEvent := <id: loadId, destination: dividend, first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, dividendEvent)
    divisorEvent := <id: loadId, destination: divisor, first: <value: second, source: HitOperandSource::Variable>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, divisorEvent)
    quotientEvent := <id: loadId, destination: quotient, first: zero, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, quotientEvent)
    unitEvent := <id: loadId, destination: unit, first: one, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, unitEvent)
    // dividend < 0 or divisor <= 0 is outside this refinement.
    hitSynthesizeTrapIfLess(encoding, instr, table, branchLtId, jumpId, trapId, dividend, 0)
    hitSynthesizeTrapIfLess(encoding, instr, table, branchLtId, jumpId, trapId, divisor, 0)
    hitSynthesizeTrapIfEqual(encoding, instr, table, branchEqId, jumpId, trapId, divisor, 0)
    initialDifference := <id: subId, destination: difference, first: dividend, second: divisor, third: none>
    hitEmitSynthesisEvent(encoding, instr, initialDifference)
    // while difference >= 0: dividend = difference; difference -= divisor; quotient += 1
    loopBody := [
        <id: loadId, destination: dividend, first: difference, second: none, third: none>
        <id: subId, destination: difference, first: zero, second: unit, third: none>
        <id: subId, destination: quotient, first: quotient, second: difference, third: none>
        <id: subId, destination: difference, first: dividend, second: divisor, third: none>
    ]
    hitSynthesizeWhile(encoding, instr, branchLtId, jumpId, difference, 0, loopBody)
    resultSource := if remainder => dividend else => quotient
    resultEvent := <id: loadId, destination: hitDestination(destination), first: resultSource, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, resultEvent)
    return true

// Function address: the operand carries the interned function name index.
fn hitRuleFnAddr(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "FnAddr")
    fnAddrId := x86RequiredEventId(table, X86EventKind::FnAddr)
    fnAddrEvent := <instruction: instr, id: fnAddrId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Literal>, second: none, third: none>
    hitEventAppend(encoding, fnAddrEvent)
    return LoweringOutcome::Covered

// Indirect call: the first operand is the code-pointer variable.
fn hitRuleCallInd(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    callee := instruction.first
    firstArgument := instruction.second
    argumentCount := instruction.third
    if callee < 0 || argumentCount < 0:
        return hitUncovered(instr, instruction.op, "CallInd")
    if argumentCount > 0 && (firstArgument < 0 || firstArgument + argumentCount > backendVarCount(&encoding.program)):
        return hitUncovered(instr, instruction.op, "CallInd")
    callIndId := x86RequiredEventId(table, X86EventKind::CallInd)
    destinationValue: HitOperand?, mut = none
    if destination >= 0:
        destinationValue = hitDestination(destination)
    argumentOperand: HitOperand?, mut = none
    if argumentCount > 0:
        argumentOperand = <value: firstArgument, source: HitOperandSource::Variable>
    callIndEvent := <instruction: instr, id: callIndId, destination: destinationValue, first: <value: callee, source: HitOperandSource::Variable>, second: argumentOperand, third: <value: argumentCount, source: HitOperandSource::Literal>>
    hitEventAppend(encoding, callIndEvent)
    return LoweringOutcome::Covered

// ptr_of/str_of are address-view conversions: both sides name the same word, so
// the backend moves the value.
fn hitRuleViewConvert(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, rule: string) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, rule)
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    loadEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, loadEvent)
    return LoweringOutcome::Covered

fn hitRuleI2F(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "I2F")
    id := x86RequiredEventId(table, X86EventKind::I2F)
    event := <instruction: instr, id: id, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, event)
    return LoweringOutcome::Covered

fn hitRuleF2I(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "F2I")
    id := x86RequiredEventId(table, X86EventKind::F2I)
    event := <instruction: instr, id: id, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, event)
    return LoweringOutcome::Covered

fn hitRuleRef(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "Ref")
    refId := x86RequiredEventId(table, X86EventKind::Ref)
    refEvent := <instruction: instr, id: refId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, refEvent)
    return LoweringOutcome::Covered
fn hitRuleLoadField(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // Field projection: address = base + byteOffset, then load through it.
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "LoadField")
    if second > 0 && second != 8:
        return hitUncovered(instr, instruction.op, "LoadField")
    offset := if second > 0 => operationKind else => operationKind * 8
    address := hitSynthesizeAddress(encoding, instr, table, first, offset)
    fieldEvent := <instruction: instr, id: x86RequiredEventId(table, X86EventKind::LoadIndirect), destination: hitDestination(destination), first: address, second: none, third: none>
    hitEventAppend(encoding, fieldEvent)
    return LoweringOutcome::Covered
fn hitRuleStoreField(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // Field projection store: address = base + field*8, value from src2.
    if hitOperandsPresent2(first, second) == false:
        return hitUncovered(instr, instruction.op, "StoreField")
    if destination > 0 && destination != 8:
        return hitUncovered(instr, instruction.op, "StoreField")
    offset := if destination > 0 => operationKind else => operationKind * 8
    address := hitSynthesizeAddress(encoding, instr, table, first, offset)
    fieldEvent := <instruction: instr, id: x86RequiredEventId(table, X86EventKind::StoreIndirect), destination: none, first: address, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, fieldEvent)
    return LoweringOutcome::Covered
// BoundsCheck typeKind: the limit is a second variable when typeKind is 1,
// otherwise it is a literal immediate.
BOUNDS_LIMIT_VARIABLE : int = 1

// Index rules share one validation surface: the base must be a variable, not a
// string (element addressing is word-based), and the stride must be the full
// word width.
fn hitIndexBaseOk(program: &CorearchProgram, first: int, typeKind: int) -> bool:
    if first < 0:
        return false
    return backendVarTypeKind(program, first) != BackendTypeKind::Str

fn hitConstantLoadStride(second: int) -> int?:
    if second < 0:
        return none
    if second > 0 && second < 8:
        return none
    return if second > 0 => second else => 8

fn hitConstantStoreStride(destination: int) -> int?:
    stride := if destination > 0 => destination else => 8
    return match stride >= 8:
        | true => stride
        | false => none

fn hitWordStride(operationKind: int) -> int?:
    stride := if operationKind > 0 => operationKind else => 8
    return match stride == 8:
        | true => stride
        | false => none

fn hitRuleLoadIndex(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // Constant-index element load: address = base + index*stride. Only the
    // full-word element width is covered; byte-sized elements need a
    // width-specific load and stay uncovered.
    if hitOperandsPresent2(destination, first) == false || operationKind < 0:
        return hitUncovered(instr, instruction.op, "LoadIndex")
    if hitIndexBaseOk(&encoding.program, first, typeKind) == false:
        return hitUncovered(instr, instruction.op, "LoadIndex")
    stride := match hitConstantLoadStride(second):
        | none => return hitUncovered(instr, instruction.op, "LoadIndex")
        | found => found
    offset := checkedMul(operationKind, stride)
    address := hitSynthesizeAddress(encoding, instr, table, first, offset)
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    indexEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: address, second: none, third: none>
    hitEventAppend(encoding, indexEvent)
    return LoweringOutcome::Covered
fn hitRuleStoreIndex(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // Constant-index element store. The stride rides in the destination
    // operand; -1 means the default word width.
    if hitOperandsPresent2(first, second) == false || operationKind < 0:
        return hitUncovered(instr, instruction.op, "StoreIndex")
    if hitIndexBaseOk(&encoding.program, first, typeKind) == false:
        return hitUncovered(instr, instruction.op, "StoreIndex")
    stride := match hitConstantStoreStride(destination):
        | none => return hitUncovered(instr, instruction.op, "StoreIndex")
        | found => found
    offset := checkedMul(operationKind, stride)
    address := hitSynthesizeAddress(encoding, instr, table, first, offset)
    storeId := x86RequiredEventId(table, X86EventKind::Store)
    indexEvent := <instruction: instr, id: storeId, destination: none, first: address, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, indexEvent)
    return LoweringOutcome::Covered
fn hitRuleLoadIndexVar(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "LoadIndexVar")
    if hitIndexBaseOk(&encoding.program, first, typeKind) == false:
        return hitUncovered(instr, instruction.op, "LoadIndexVar")
    if hitWordStride(operationKind) == none:
        return hitUncovered(instr, instruction.op, "LoadIndexVar")
    address := hitTemporary(HitTemporary::Accumulator)
    hitSynthesizeWordIndex(encoding, instr, table, first, second, address, taggedInts)
    loadId := x86RequiredEventId(table, X86EventKind::LoadIndirect)
    indexEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: address, second: none, third: none>
    hitEventAppend(encoding, indexEvent)
    return LoweringOutcome::Covered
fn hitRuleStoreIndexVar(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // The value rides in the destination operand; s2 is the index and s3
    // the stride.
    if hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "StoreIndexVar")
    if hitIndexBaseOk(&encoding.program, first, typeKind) == false:
        return hitUncovered(instr, instruction.op, "StoreIndexVar")
    if hitWordStride(operationKind) == none:
        return hitUncovered(instr, instruction.op, "StoreIndexVar")
    address := hitTemporary(HitTemporary::Accumulator)
    hitSynthesizeWordIndex(encoding, instr, table, first, second, address, taggedInts)
    storeId := x86RequiredEventId(table, X86EventKind::StoreIndirect)
    indexEvent := <instruction: instr, id: storeId, destination: none, first: address, second: <value: destination, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, indexEvent)
    return LoweringOutcome::Covered
fn hitRuleAlloc(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // The generic allocation is a null pointer by definition.
    if destination < 0:
        return LoweringOutcome::Covered
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    zero := hitPoolIntern(encoding, 0)
    nullEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: zero, source: HitOperandSource::PoolSlot>, second: none, third: none>
    hitEventAppend(encoding, nullEvent)
    return LoweringOutcome::Covered
fn hitRuleAllocStruct(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // s2 is the baked allocation extent.
    if destination < 0 || second <= 0:
        return hitUncovered(instr, instruction.op, "AllocStruct")
    allocId := x86RequiredEventId(table, X86EventKind::Alloc)
    structEvent := <instruction: instr, id: allocId, destination: hitDestination(destination), first: <value: second, source: HitOperandSource::Literal>, second: none, third: none>
    hitEventAppend(encoding, structEvent)
    return LoweringOutcome::Covered
fn hitRuleAllocArray(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // s1 is the element count, s2 the element stride (0 means word).
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "AllocArray")
    elementSize := if second > 0 => second else => 8
    total := checkedAdd(checkedMul(first, elementSize), 8)
    if total <= 0:
        return hitUncovered(instr, instruction.op, "AllocArray")
    allocId := x86RequiredEventId(table, X86EventKind::Alloc)
    arrayEvent := <instruction: instr, id: allocId, destination: hitDestination(destination), first: <value: total, source: HitOperandSource::Literal>, second: none, third: none>
    hitEventAppend(encoding, arrayEvent)
    return LoweringOutcome::Covered
fn hitRuleMakeEnum(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // Allocate the tag word plus fields, then write the tag.
    if taggedInts || hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "MakeEnum")
    allocId := x86RequiredEventId(table, X86EventKind::Alloc)
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    storeId := x86RequiredEventId(table, X86EventKind::StoreIndirect)
    total := 8 + second * 8
    allocEvent := <instruction: instr, id: allocId, destination: hitDestination(destination), first: <value: total, source: HitOperandSource::Literal>, second: none, third: none>
    hitEventAppend(encoding, allocEvent)
    tagSlot := hitPoolIntern(encoding, first)
    tagTemp := hitTemporary(HitTemporary::Unit)
    tagEvent := <instruction: instr, id: loadId, destination: tagTemp, first: <value: tagSlot, source: HitOperandSource::PoolSlot>, second: none, third: none>
    hitEventAppend(encoding, tagEvent)
    storeEvent := <instruction: instr, id: storeId, destination: none, first: hitDestination(destination), second: tagTemp, third: none>
    hitEventAppend(encoding, storeEvent)
    return LoweringOutcome::Covered
// Outcome is an enum object: a tag word followed by its optional payload. The
// v13 graph materializes the tag and payload in one node, so write both here.
fn hitRuleMakeOutcome(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    tag := instruction.first
    payload := instruction.second
    if destination < 0 || tag < 0:
        return hitUncovered(instr, instruction.op, "MakeOutcome")
    // The entry stub reads both the tag and the payload slot, so keep the
    // payload word present even for an outcome with no payload.
    total := 16
    allocId := x86RequiredEventId(table, X86EventKind::Alloc)
    allocEvent := <instruction: instr, id: allocId, destination: hitDestination(destination), first: <value: total, source: HitOperandSource::Literal>, second: none, third: none>
    hitEventAppend(encoding, allocEvent)
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    tagSlot := hitPoolIntern(encoding, tag)
    tagTemp := hitTemporary(HitTemporary::Unit)
    loadTag := <instruction: instr, id: loadId, destination: tagTemp, first: <value: tagSlot, source: HitOperandSource::PoolSlot>, second: none, third: none>
    hitEventAppend(encoding, loadTag)
    storeId := x86RequiredEventId(table, X86EventKind::StoreIndirect)
    storeTag := <instruction: instr, id: storeId, destination: none, first: hitDestination(destination), second: tagTemp, third: none>
    hitEventAppend(encoding, storeTag)
    if payload >= 0:
        address := hitSynthesizeAddress(encoding, instr, table, destination, 8)
        storePayload := <instruction: instr, id: storeId, destination: none, first: address, second: <value: payload, source: HitOperandSource::Variable>, third: none>
        hitEventAppend(encoding, storePayload)
    else:
        address := hitSynthesizeAddress(encoding, instr, table, destination, 8)
        zeroSlot := hitPoolIntern(encoding, 0)
        zeroTemp := hitTemporary(HitTemporary::Factor)
        zeroLoad := <instruction: instr, id: loadId, destination: zeroTemp, first: <value: zeroSlot, source: HitOperandSource::PoolSlot>, second: none, third: none>
        hitEventAppend(encoding, zeroLoad)
        zeroStore := <instruction: instr, id: storeId, destination: none, first: address, second: zeroTemp, third: none>
        hitEventAppend(encoding, zeroStore)
    return LoweringOutcome::Covered

fn hitRuleLoadEnumTag(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "LoadEnumTag")
    loadId := x86RequiredEventId(table, X86EventKind::LoadIndirect)
    tagEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, tagEvent)
    return LoweringOutcome::Covered
fn hitRuleDeref(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if taggedInts || hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "Deref")
    loadId := x86RequiredEventId(table, X86EventKind::LoadIndirect)
    derefEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, derefEvent)
    return LoweringOutcome::Covered
fn hitRuleStorePtr(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if taggedInts || hitOperandsPresent2(first, second) == false:
        return hitUncovered(instr, instruction.op, "StorePtr")
    storeId := x86RequiredEventId(table, X86EventKind::StoreIndirect)
    storeEvent := <instruction: instr, id: storeId, destination: none, first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, storeEvent)
    return LoweringOutcome::Covered
fn hitRuleSlice(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if taggedInts || hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "Slice")
    destinationOperand := hitDestination(destination)
    hitSynthesizeAdd(encoding, instr, table, destinationOperand, hitVariableOperand(first), hitVariableOperand(second))
    return LoweringOutcome::Covered
fn hitRuleAddrIndex(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if taggedInts || hitOperandsPresent3(destination, first, second) == false:
        return hitUncovered(instr, instruction.op, "AddrIndex")
    stride := operationKind
    if stride > 0 && stride != 8:
        return hitUncovered(instr, instruction.op, "AddrIndex")
    destinationOperand := hitDestination(destination)
    hitSynthesizeWordIndex(encoding, instr, table, first, second, destinationOperand, taggedInts)
    return LoweringOutcome::Covered
fn hitRuleBoundsCheck(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    // Index must satisfy 0 <= index < limit. Violations jump to a ud2 trap.
    // All operand checks happen before the first append: an uncovered
    // instruction must not leave a partial event sequence behind.
    if first < 0:
        return hitUncovered(instr, instruction.op, "BoundsCheck")
    dynamicLimit := typeKind == BOUNDS_LIMIT_VARIABLE
    if dynamicLimit:
        if second < 0:
            return hitUncovered(instr, instruction.op, "BoundsCheck")
    else:
        if second < 0 || second > imm32Maximum:
            return hitUncovered(instr, instruction.op, "BoundsCheck")
    branchLtId := x86RequiredEventId(table, X86EventKind::BranchLt)
    branchGeId := x86RequiredEventId(table, X86EventKind::BranchGe)
    jumpId := x86RequiredEventId(table, X86EventKind::Jump)
    trapId := x86RequiredEventId(table, X86EventKind::Trap)
    trapLabel := hitNewEventLabel(encoding)
    overLabel := hitNewEventLabel(encoding)
    negativeEvent := <instruction: instr, id: branchLtId, destination: none, first: <value: first, source: HitOperandSource::Variable>, second: <value: 0, source: HitOperandSource::Literal>, third: <value: trapLabel.id, source: HitOperandSource::EventLabel>>
    hitEventAppend(encoding, negativeEvent)
    if dynamicLimit:
        subId := x86RequiredEventId(table, X86EventKind::Sub)
        swap := hitTemporary(HitTemporary::Swap)
        subEvent := <instruction: instr, id: subId, destination: swap, first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
        hitEventAppend(encoding, subEvent)
        limitEvent := <instruction: instr, id: branchGeId, destination: none, first: swap, second: <value: 0, source: HitOperandSource::Literal>, third: <value: trapLabel.id, source: HitOperandSource::EventLabel>>
        hitEventAppend(encoding, limitEvent)
    else:
        limitEvent := <instruction: instr, id: branchGeId, destination: none, first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Literal>, third: <value: trapLabel.id, source: HitOperandSource::EventLabel>>
        hitEventAppend(encoding, limitEvent)
    overEvent := <instruction: instr, id: jumpId, destination: none, first: <value: overLabel.id, source: HitOperandSource::EventLabel>, second: none, third: none>
    hitEventAppend(encoding, overEvent)
    hitPlaceEventLabel(encoding, trapLabel)
    trapEvent := <instruction: instr, id: trapId, destination: none, first: none, second: none, third: none>
    hitEventAppend(encoding, trapEvent)
    hitPlaceEventLabel(encoding, overLabel)
    return LoweringOutcome::Covered
fn hitRuleLoad(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if hitOperandsPresent2(destination, first) == false:
        return hitUncovered(instr, instruction.op, "Load")
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    loadEvent := <instruction: instr, id: loadId, destination: hitDestination(destination), first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEventAppend(encoding, loadEvent)
    return LoweringOutcome::Covered
fn hitRuleStore(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    if hitOperandsPresent2(first, second) == false:
        return hitUncovered(instr, instruction.op, "Store")
    storeId := x86RequiredEventId(table, X86EventKind::Store)
    storeEvent := <instruction: instr, id: storeId, destination: none, first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEventAppend(encoding, storeEvent)
    return LoweringOutcome::Covered
// IR label ids are function-local. Qualify them with the owning function so a
// label id reused in another function cannot collide in the global label table.
fn hitQualifiedLabel(program: &CorearchProgram, instr: int, label: int) -> int:
    functionIndex: mut = 0
    for index in 0..backendFunctionCount(program):
        start := backendFunctionInstrStart(program, index)
        count := backendFunctionInstrCount(program, index)
        if instr >= start && instr < start + count:
            functionIndex = index
            break
    return functionIndex * 1048576 + label

fn hitRuleLabel(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    label := first
    if label >= 0:
        qualified := hitQualifiedLabel(&encoding.program, instr, label)
        if hitLabelInstruction(encoding, qualified) != none:
            return Err HitLowerError::DuplicateLabel(<id: label>)
        encoding.labels = [...encoding.labels, <id: qualified, instruction: instr>]
        encoding.labelCount = sequenceCount(encoding.labels)
        encoding.labelsCap = encoding.labelCount
    return LoweringOutcome::Covered
fn hitRuleJump(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    label := first
    if label < 0:
        return hitUncovered(instr, instruction.op, "Jump")
    jumpId := x86RequiredEventId(table, X86EventKind::Jump)
    jumpEvent := <instruction: instr, id: jumpId, destination: none, first: <value: hitQualifiedLabel(&encoding.program, instr, label), source: HitOperandSource::Label>, second: none, third: none>
    hitEventAppend(encoding, jumpEvent)
    return LoweringOutcome::Covered
fn hitRuleCallExtern(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    symbol := first
    firstArgument := second
    argumentCount := operationKind
    if symbol < 0 || argumentCount < 0:
        return hitUncovered(instr, instruction.op, "CallExtern")
    if argumentCount > 6:
        // More than six integer arguments need stack arguments; the extern
        // glue has no such sequence, so the instruction is not covered.
        return hitUncovered(instr, instruction.op, "CallExtern")
    if firstArgument < 0 && argumentCount > 0:
        return hitUncovered(instr, instruction.op, "CallExtern")
    if firstArgument >= 0 && firstArgument + argumentCount > backendVarCount(&encoding.program):
        return hitUncovered(instr, instruction.op, "CallExtern")
    externId := x86RequiredEventId(table, X86EventKind::Extern)
    destinationValue: HitOperand?, mut = none
    if destination >= 0:
        destinationValue = hitDestination(destination)
    argumentOperand: HitOperand?, mut = none
    if argumentCount > 0:
        argumentOperand = <value: firstArgument, source: HitOperandSource::Variable>
    externEvent := <instruction: instr, id: externId, destination: destinationValue, first: <value: symbol, source: HitOperandSource::Literal>, second: argumentOperand, third: <value: argumentCount, source: HitOperandSource::Literal>>
    hitEventAppend(encoding, externEvent)
    return LoweringOutcome::Covered
fn hitRuleUnary(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    return hitRuleOutcomeOfBoolean(hitLowerUnary(encoding, table, instr, destination, first, operationKind, taggedInts), instr, instruction.op, "Unary")
fn hitRuleUnreachable(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction) -> LoweringOutcome:
    trapId := x86RequiredEventId(table, X86EventKind::Trap)
    trapEvent := <instruction: instr, id: trapId, destination: none, first: none, second: none, third: none>
    hitEventAppend(encoding, trapEvent)
    return LoweringOutcome::Covered

fn hitRuleMatch(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    branchId := x86RequiredEventId(table, X86EventKind::BranchEq)
    jumpId := x86RequiredEventId(table, X86EventKind::Jump)
    return hitRuleOutcomeOfBoolean(hitLowerMatch(encoding, instr, table, taggedInts, branchId, jumpId), instr, instruction.op, "Match")
fn hitRuleReturn(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    retId := x86RequiredEventId(table, X86EventKind::Ret)
    valueOperand: HitOperand?, mut = none
    if first >= 0:
        valueOperand = <value: first, source: HitOperandSource::Variable>
    retEvent := <instruction: instr, id: retId, destination: none, first: valueOperand, second: none, third: none>
    hitEventAppend(encoding, retEvent)
    return LoweringOutcome::Covered
fn hitRuleCall(encoding: &mut HitEncoding, instr: int, table: &X86Table, instruction: BackendInstruction, taggedInts: bool) -> LoweringOutcome:
    destination := instruction.destination
    first := instruction.first
    second := instruction.second
    operationKind := instruction.third
    typeKind := instruction.typeKind
    callee := operationKind
    if callee < 0 || second < 0:
        return hitUncovered(instr, instruction.op, "Call")
    if first < 0 && second > 0:
        return hitUncovered(instr, instruction.op, "Call")
    if taggedInts && corearchStringIs(&encoding.program, callee, "alloc"):
        return hitUncovered(instr, instruction.op, "Call")
    if first >= 0 && first + second > backendVarCount(&encoding.program):
        return hitUncovered(instr, instruction.op, "Call")
    callId := x86RequiredEventId(table, X86EventKind::Call)
    destinationValue: HitOperand?, mut = none
    if destination >= 0:
        destinationValue = hitDestination(destination)
    argumentOperand: HitOperand?, mut = none
    if second > 0:
        argumentOperand = <value: first, source: HitOperandSource::Variable>
    callEvent := <instruction: instr, id: callId, destination: destinationValue, first: <value: callee, source: HitOperandSource::Literal>, second: argumentOperand, third: <value: second, source: HitOperandSource::Literal>>
    hitEventAppend(encoding, callEvent)
    return LoweringOutcome::Covered

// Unary negation and logical not. Negation is one subtraction from zero; logical
// not is a zero test whose result is the boolean 0/1.
// Unary negation and logical not. Negation is one subtraction from zero; logical
// not is a zero test whose result is the boolean 0/1.
fn hitLowerUnary(encoding: &mut HitEncoding, table: &X86Table, instr: int, destination: int, operand: int, operationKind: int, taggedInts: bool) -> bool:
    if hitOperandsPresent2(destination, operand) == false:
        return false
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    jumpId := x86RequiredEventId(table, X86EventKind::Jump)
    zeroSlot := hitPoolIntern(encoding, 0)
    oneSlot := hitPoolIntern(encoding, 1)
    zero := <value: zeroSlot, source: HitOperandSource::PoolSlot>
    one := <value: oneSlot, source: HitOperandSource::PoolSlot>
    return match backendUnaryOp(operationKind):
        | BackendUnaryOp::Neg =>
            negEvent := <id: subId, destination: hitDestination(destination), first: zero, second: <value: operand, source: HitOperandSource::Variable>, third: none>
            hitEmitSynthesisEvent(encoding, instr, negEvent)
            return true
        | BackendUnaryOp::Not =>
            branchId := x86RequiredEventId(table, X86EventKind::BranchEq)
            trueBody := [
                <id: loadId, destination: hitDestination(destination), first: one, second: none, third: none>
            ]
            falseBody := [
                <id: loadId, destination: hitDestination(destination), first: zero, second: none, third: none>
            ]
            hitSynthesizeIfElse(encoding, instr, branchId, jumpId, <value: operand, source: HitOperandSource::Variable>, 0, trueBody, falseBody)
            return true
        | BackendUnaryOp::Ref => return false
        | BackendUnaryOp::Deref => return false
        | BackendUnaryOp::Unknown => return false

// The branch that sends a failed comparison to the false arm: it jumps when the
// difference does NOT satisfy the relation.
fn hitComparisonBranch(table: &X86Table, operation: BackendBinaryOp) -> int?:
    // Exhaustive enum dispatch: comparing enum handles with `==` is not a
    // stable contract in the bootstrap lowering.
    return match operation:
        | BackendBinaryOp::Eq => x86EventKindId(table, X86EventKind::BranchEq)
        | BackendBinaryOp::Ne => x86EventKindId(table, X86EventKind::BranchEq)
        | BackendBinaryOp::Lt => x86EventKindId(table, X86EventKind::BranchGe)
        | BackendBinaryOp::Le => x86EventKindId(table, X86EventKind::BranchGt)
        | BackendBinaryOp::Gt => x86EventKindId(table, X86EventKind::BranchLe)
        | BackendBinaryOp::Ge => x86EventKindId(table, X86EventKind::BranchLt)
        | BackendBinaryOp::Add => none
        | BackendBinaryOp::Sub => none
        | BackendBinaryOp::Mul => none
        | BackendBinaryOp::Div => none
        | BackendBinaryOp::Mod => none
        | BackendBinaryOp::And => none
        | BackendBinaryOp::Or => none
        | BackendBinaryOp::Shl => none
        | BackendBinaryOp::Shr => none
        | BackendBinaryOp::Unknown => none

// comparison: one subtraction, then one branch on its sign or zero. The result
// is 0 or 1 in the destination. Only raw integers are covered; tagged integers
// need the tag-aware rules.
fn hitLowerComparison(encoding: &mut HitEncoding, table: &X86Table, instr: int, destination: int, first: int, second: int, operationKind: int, taggedInts: bool) -> bool:
    if hitOperandsPresent3(destination, first, second) == false:
        return false
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    jumpId := x86RequiredEventId(table, X86EventKind::Jump)
    branchId := match hitComparisonBranch(table, backendBinaryOp(operationKind)):
        | none => return false
        | found => found
    zeroSlot := hitPoolIntern(encoding, 0)
    oneSlot := hitPoolIntern(encoding, 1)
    swap := hitTemporary(HitTemporary::Swap)
    zero := <value: zeroSlot, source: HitOperandSource::PoolSlot>
    one := <value: oneSlot, source: HitOperandSource::PoolSlot>
    differenceEvent := <id: subId, destination: swap, first: <value: first, source: HitOperandSource::Variable>, second: <value: second, source: HitOperandSource::Variable>, third: none>
    hitEmitSynthesisEvent(encoding, instr, differenceEvent)
    trueBody := [
        <id: loadId, destination: hitDestination(destination), first: one, second: none, third: none>
    ]
    falseBody := [
        <id: loadId, destination: hitDestination(destination), first: zero, second: none, third: none>
    ]
    // The synthesis branches to the false label when the branch event is
    // true. For equality that would make the equality result the inverse of
    // what it should be, so swap the two bodies for Eq.
    if backendBinaryOp(operationKind) == BackendBinaryOp::Eq:
        hitSynthesizeIfElse(encoding, instr, branchId, jumpId, swap, 0, falseBody, trueBody)
    else:
        hitSynthesizeIfElse(encoding, instr, branchId, jumpId, swap, 0, trueBody, falseBody)
    return true

// mul: repeated addition with a sign split. The rule states the loop and the
// sign case; the combinators place labels and assign ordinals. The raw integer
// representation is handled; tagged integers are not covered yet.
fn hitLowerMul(encoding: &mut HitEncoding, table: &X86Table, instr: int, destination: int, first: int, second: int, taggedInts: bool) -> bool:
    if hitOperandsPresent3(destination, first, second) == false:
        return false
    loadId := x86RequiredEventId(table, X86EventKind::Load)
    subId := x86RequiredEventId(table, X86EventKind::Sub)
    branchEqId := x86RequiredEventId(table, X86EventKind::BranchEq)
    branchGeId := x86RequiredEventId(table, X86EventKind::BranchGe)
    jumpId := x86RequiredEventId(table, X86EventKind::Jump)
    zeroSlot := hitPoolIntern(encoding, 0)
    oneSlot := hitPoolIntern(encoding, if taggedInts => 2 else => 1)
    accumulator := hitTemporary(HitTemporary::Accumulator)
    factor := hitTemporary(HitTemporary::Factor)
    count := hitTemporary(HitTemporary::Count)
    swap := hitTemporary(HitTemporary::Swap)
    unit := hitTemporary(HitTemporary::Unit)
    zero := <value: zeroSlot, source: HitOperandSource::PoolSlot>
    one := <value: oneSlot, source: HitOperandSource::PoolSlot>
    accumulatorEvent := <id: loadId, destination: accumulator, first: <value: first, source: HitOperandSource::Variable>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, accumulatorEvent)
    factorEvent := <id: loadId, destination: factor, first: <value: second, source: HitOperandSource::Variable>, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, factorEvent)
    countEvent := <id: loadId, destination: count, first: zero, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, countEvent)
    unitEvent := <id: loadId, destination: unit, first: one, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, unitEvent)
    // b < 0: negate both operands so the loop runs on |b|
    negationBody := [
        <id: subId, destination: swap, first: zero, second: accumulator, third: none>
        <id: loadId, destination: accumulator, first: swap, second: none, third: none>
        <id: subId, destination: factor, first: zero, second: factor, third: none>
    ]
    hitSynthesizeIf(encoding, instr, branchGeId, factor, 0, negationBody)
    // while factor != 0: count += accumulator; factor -= 1
    loopBody := [
        <id: subId, destination: swap, first: zero, second: accumulator, third: none>
        <id: subId, destination: count, first: count, second: swap, third: none>
        <id: subId, destination: factor, first: factor, second: unit, third: none>
    ]
    hitSynthesizeWhile(encoding, instr, branchEqId, jumpId, factor, 0, loopBody)
    resultEvent := <id: loadId, destination: hitDestination(destination), first: count, second: none, third: none>
    hitEmitSynthesisEvent(encoding, instr, resultEvent)
    return true

// The label an BackendOpKind::Match case targets: its target node must be an BackendOpKind::Label.
fn hitMatchTargetLabel(program: &CorearchProgram, targetInstruction: int) -> int?:
    if targetInstruction < 0 || targetInstruction >= backendInstructionCount(program):
        return none
    target := backendInstructionAt(program, targetInstruction)
    if backendOpIsLabel(target.op) == false:
        return none
    return target.first

// Total predicate over the opcode enum: a match target must be a label.
fn backendOpIsLabel(op: BackendOpKind) -> bool:
    return match op:
        | BackendOpKind::Label => true
        | _ => false

// A MATCH lowers to a linear equality chain: jump to the arm label when the
// scrutinee equals the case value. Enum cases load the tag word from the enum
// pointer once, then compare that tag. Guarded cases and string cases are not
// covered; the whole instruction is rejected, never half of it.
fn hitLowerMatch(encoding: &mut HitEncoding, instr: int, table: &X86Table, taggedInts: bool, branchId: int, jumpId: int) -> bool:
    instruction := backendInstructionAt(&encoding.program, instr)
    scrutinee := instruction.first
    caseStart := instruction.second
    caseCount := instruction.third
    if scrutinee < 0 || caseStart < 0 || caseCount <= 0:
        return false
    // A loop condition can reach encoding without a surviving value-type
    // entry. Its cases are still the boolean 1/0 pair produced by the lowering;
    // treating the unknown kind as Bool keeps the raw equality chain usable.
    typeKind := match backendVarTypeKind(&encoding.program, scrutinee):
        | BackendTypeKind::Other => BackendTypeKind::Bool
        | BackendTypeKind::Int => BackendTypeKind::Int
        | BackendTypeKind::Bool => BackendTypeKind::Bool
        | BackendTypeKind::Char => BackendTypeKind::Char
        | BackendTypeKind::Str => BackendTypeKind::Str
        | BackendTypeKind::Dex => BackendTypeKind::Dex
        | BackendTypeKind::DexS => BackendTypeKind::DexS
        | BackendTypeKind::Dyn => BackendTypeKind::Dyn
        | BackendTypeKind::Unit => BackendTypeKind::Unit
    tagged := taggedInts && backendTypeKindIsInt(typeKind)
    defaultLabel: int, mut = 0
    haveDefault: bool, mut = false
    cases: [HitMatchCase], mut = []
    caseKindCode: int, mut = -1
    for index in 0..caseCount:
        caseIndex := caseStart + index
        flags := backendCaseFlagsAt(&encoding.program, caseIndex)
        // Compare the raw CASE kind code: enum identity is not stable in the
        // bootstrap lowering.
        kindCode := corearchCaseKindCode(&encoding.program, caseIndex)
        if kindCode == CCR_CASE_KIND_DEFAULT:
            if haveDefault:
                return false
            target := backendCaseTargetAt(&encoding.program, caseIndex)
            resolved := match hitMatchTargetLabel(&encoding.program, target):
                | none => return false
                | found => found
            defaultLabel = resolved
            haveDefault = true
            next
        if kindCode != CCR_CASE_KIND_VALUE && kindCode != CCR_CASE_KIND_ENUM:
            return false
        if caseKindCode < 0:
            caseKindCode = kindCode
        else if caseKindCode != kindCode:
            return false
        target := backendCaseTargetAt(&encoding.program, caseIndex)
        label := match hitMatchTargetLabel(&encoding.program, target):
            | none => return false
            | found => found
        value := backendCaseValueAt(&encoding.program, caseIndex)
        if kindCode == CCR_CASE_KIND_VALUE && backendTypeKindIsInt(typeKind):
            value = corearchDecimalValue(&encoding.program.program, value)
        encoded := if tagged && kindCode == CCR_CASE_KIND_VALUE => value * 2 else => value
        if encoded < imm32Minimum || encoded > imm32Maximum:
            return false
        cases = [...cases, <value: encoded, label: label>]
    if caseKindCode < 0:
        return false
    condition: HitOperand, mut = <value: scrutinee, source: HitOperandSource::Variable>
    if caseKindCode == CCR_CASE_KIND_VALUE:
        if backendTypeKindIsScalarValue(typeKind) == false:
            return false
    else if caseKindCode == CCR_CASE_KIND_ENUM:
        loadId := x86RequiredEventId(table, X86EventKind::Load)
        tag := hitTemporary(HitTemporary::Unit)
        tagEvent := <instruction: instr, id: loadId, destination: tag, first: <value: scrutinee, source: HitOperandSource::Variable>, second: none, third: none>
        hitEventAppend(encoding, tagEvent)
        condition = tag
    else:
        return false
    for matchCase in cases:
        branchEvent := <instruction: instr, id: branchId, destination: none, first: condition, second: <value: matchCase.value, source: HitOperandSource::Literal>, third: <value: hitQualifiedLabel(&encoding.program, instr, matchCase.label), source: HitOperandSource::Label>>
        hitEventAppend(encoding, branchEvent)
    if haveDefault == false:
        return true
    defaultEvent := <instruction: instr, id: jumpId, destination: none, first: <value: hitQualifiedLabel(&encoding.program, instr, defaultLabel), source: HitOperandSource::Label>, second: none, third: none>
    hitEventAppend(encoding, defaultEvent)
    return true// The rule that classified an instruction as uncovered, if lowering ran for it.
fn hitUncoveredRule(encoding: &HitEncoding, instruction: int) -> string?:
    for index in 0..encoding.uncoveredCount:
        detail := encoding.uncovered[index]
        if detail.instruction == instruction:
            return detail.rule
    return none

// Report one lowering failure. The variants carry the identifiers a useful
// message needs; the boundary only chooses wording, never re-derives context.
fn hitLowerErrorReport(problem: HitLowerError):
    match problem:
        | HitLowerError::MissingOperand(<slot: slot, instruction: instruction>) =>
            println("error: lowering: instruction ${instruction} is missing its " + slot + " operand")
        | HitLowerError::UncoveredInstruction(<instruction: instruction, rule: rule>) =>
            println("error: lowering: instruction ${instruction} is not covered by the table (rule ${rule})")
        | HitLowerError::TableMissing =>
            println("error: lowering: the HIT table is missing")
        | HitLowerError::MissingTableEvent(<name: name>) =>
            println("error: lowering: the HIT table has no event '${name}'")
        | HitLowerError::MissingEventId(<id: id>) =>
            println("error: lowering: the HIT table has no event id ${id}")
        | HitLowerError::MissingLabel(<id: label>) =>
            println("error: lowering: label ${label} has no instruction")
        | HitLowerError::UnplacedEventLabel(<id: label>) =>
            println("error: lowering: event label ${label} has no position")
        | HitLowerError::DuplicateLabel(<id: label>) =>
            println("error: lowering: duplicate label ${label}")
        | HitLowerError::ScratchSlotOutOfRange(<slot: slot, count: count>) =>
            println("error: lowering: scratch slot ${slot} outside 0..${count}")
        | HitLowerError::EventPositionOutOfOrder(<ordinal: ordinal, count: count>) =>
            println("error: lowering: event position ${ordinal} out of order (${count} events)")
        | HitLowerError::InstructionPositionOutOfOrder(<instruction: instruction, count: count>) =>
            println("error: lowering: instruction position ${instruction} out of order (${count} instructions)")

// Lower the whole program in table mode before emission. Every instruction
// records whether the table can realize it; table mode has one emitter, so an
// uncovered instruction is rejected at emission.
fn hitLowerProgram(encoding: &mut HitEncoding, table: &X86Table, taggedInts: bool):
    hitEncodingReset(encoding)
    count := backendInstructionCount(&encoding.program)
    covered := alloc(count * 8)
    for instr in 0..count:
        handed := hitLowerInstruction(encoding, instr, table, taggedInts)
        encodeField(covered, instr * 8, if handed => 1 else => 0, littleEndianField(8))
    hitResolveEventLabels(encoding)
    hitEventRangesBuild(encoding, covered)
    hitValidateLabels(encoding)

// Every label operand must have been seen while lowering the same function.
// Jumps carry the label first; branch chains carry it third.
fn hitValidateLabels(encoding: &HitEncoding):
    for index in 0..encoding.eventCount:
        event := encoding.events[index]
        hitValidateLabelOperand(encoding, event.first)
        hitValidateLabelOperand(encoding, event.second)
        hitValidateLabelOperand(encoding, event.third)

fn hitValidateLabelOperand(encoding: &HitEncoding, operand: HitOperand?):
    if operand == none:
        return
    match operand:
        | none => return
        | found =>
            if x86SourceId(found.source) == 5:
                if hitLabelInstruction(encoding, found.value) == none:
                    return Err HitLowerError::MissingLabel(<id: found.value>)
