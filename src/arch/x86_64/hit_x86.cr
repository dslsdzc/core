// === hit_x86.cr ===
// The x86-64 projection adapter for the platform-independent HIT kernel.
//
// The kernel stores events, projections and steps as values and never interprets a step field. This file is where the
// x86-64 vocabulary lives: registers, masks, encoding fields and the runtime section. Nothing here assumes an execution
// paradigm; it maps table names to the typed shapes an x86 emitter consumes.

// Encoding limits and field values. These are constants, not mutable state.
byteMax : int = 255
spaceByte : int = 32
minOpcodeBytes : int = 1
maxOpcodeBytes : int = 3
maxPrefixBytes : int = 2
maxRegisterDigit : int = 7
maxSibScale : int = 3
dispSizeAuto : int = 0
dispSizeDisp8 : int = 1
dispSizeDisp32 : int = 4
immSizeByte : int = 1
immSizeWord : int = 2
immSizeDword : int = 4
immSizeQword : int = 8
relocationSize8 : int = 8
relocationSize32 : int = 32

// ModRM mod field: no displacement, [base+disp8], or [base+disp32], or a
// register pair.
modNoDisp : int = 0
modDisp8 : int = 1
modDisp32 : int = 2
modRegister : int = 3
// The register a slot address is relative to: rbp.
basePointerCode : int = 5
// mod=00 rm=101 addresses RIP-relative; a four-byte displacement follows.
ripRelativeCode : int = 5
ripDisplacementBytes : int = 4
// REX's fixed high bits; the four extension bits are added to this.
rexBase : int = 64
// The signed range a 32-bit immediate field carries.
imm32Minimum : int = -2147483648
imm32Maximum : int = 2147483647
// A constant-pool slot holds one 64-bit value; a pool load is the RIP-relative
// mov the encoder writes for it (three head/addressing bytes plus four).
poolSlotBytes : int = 8
poolLoadBytes : int = 7

// Why lowering or injection failed. These are values, not status codes.
enum HitLowerError:
    | MissingOperand(<slot: string, instruction: int>)
    | UncoveredInstruction(<instruction: int, rule: string>)
    | TableMissing
    | MissingLabel(<id: int>)
    | UnplacedEventLabel(<id: int>)
    | DuplicateLabel(<id: int>)
    | ScratchSlotOutOfRange(<slot: int, count: int>)
    | EventPositionOutOfOrder(<ordinal: int, count: int>)
    | InstructionPositionOutOfOrder(<instruction: int, count: int>)
    | MissingTableEvent(<name: string>)
    | MissingEventId(<id: int>)

// Why an x86 table could not be used. Kernel errors propagate through calls and are not wrapped here.
enum X86Error:
    | NoX86Projection(<event: int>)
    | StepInvalid
    | EncodingRuleViolated(<detail: string>)
    | UnknownField(<name: string>)
    | UnknownGlue(<name: string>)
    | RuntimeMalformed
    | RuntimeUnsupported
    | FileUnreadable
    | UnknownRegister(<name: string>)
    | UnsupportedOperand(<slot: string, source: string>)
    | MissingPoolLoadStep(<instruction: int>)
    | RequiredVariableMissing
    | UnknownSyscall(<name: string>)
    | UnsupportedSyscallShape(<name: string, count: int, required: int>)
    | RuntimeBoundMissing(<node: int>)
    | OutputBufferTooSmall(<needed: int, capacity: int>)
    | InstructionUncovered(<instruction: int, rule: string>)

// A space-separated register list as ordered register numbers. Order is part of
// the meaning: the i-th parameter register carries the i-th argument. An unknown
// name is an error; an empty list is an empty sequence.
fn x86RegisterNumberAppend(numbers: [int], name: string) -> [int]:
    code := x86RegisterCode(name)
    match code:
        | none => return Err X86Error::UnknownRegister(<name: name>)
        | register => return [...numbers, register]

@[!pub]
fn x86RegisterNumbers(text: string) -> [int]:
    numbers: [int], mut = []
    name: string, mut = ""
    for character in text:
        if character == " " || character == "\t":
            if name != "":
                numbers = x86RegisterNumberAppend(numbers, name)
                name = ""
        else:
            name = name + character
    if name != "":
        numbers = x86RegisterNumberAppend(numbers, name)
    return numbers

// Register number for a 64-bit general-purpose register, or `none` when the name is not one.
@[!pub]
fn x86RegisterCode(name: string) -> int?:
    return match name:
        | "rax" => 0
        | "rcx" => 1
        | "rdx" => 2
        | "rbx" => 3
        | "rsp" => 4
        | "rbp" => 5
        | "rsi" => 6
        | "rdi" => 7
        | "r8" => 8
        | "r9" => 9
        | "r10" => 10
        | "r11" => 11
        | "r12" => 12
        | "r13" => 13
        | "r14" => 14
        | "r15" => 15
        | _ => none

// The addressing form of the ModRM.rm field.
enum X86RmMode:
    | Register
    | BaseDisplacement
    | Sib

// A semantic operand slot the table may name, or a literal register.
enum X86Role:
    | Destination
    | Source1
    | Source2
    | Source3
    | Address
    | Value
    | Condition
    | Literal
    | Base
    | Index

enum X86Operand:
    | Role(<role: X86Role>)
    | Register(<number: int>)

// One operand field: absent, a valid operand, or present with a value the adapter cannot read.
enum X86OperandField:
    | Absent
    | Present(<operand: X86Operand>)
    | Invalid

// An optional integer field, with absence separated from a present non-integer.
enum X86IntField:
    | Absent
    | Present(<value: int>)
    | Invalid

// An optional text field, with absence separated from a present non-text value.
enum X86TextField:
    | Absent
    | Present(<text: string>)
    | Invalid

// The kind of an immediate that needs a relocation or special materialization.
enum X86ImmediateKind:
    | FunctionAddress

// The kind of a relative field: an event in this stream, a function body, or an external symbol.
enum X86RelocationKind:
    | Event
    | Function
    | External

// The four REX bits of one step.
type X86Rex = <
    wide: bool
    registerExtension: bool
    indexExtension: bool
    baseExtension: bool
>

// Numeric widths used by the addressing and immediate fields.
type X86Sizes = <
    sibScale: int
    dispSize: int
>

// The operand slots of one step. Absent slots are `none`; a present but unreadable slot is a decode error.
type X86Operands = <
    modrmRegRole: X86Operand?
    modrmRmRole: X86Operand?
    modrmBaseRole: X86Operand?
    sibIndexRole: X86Operand?
    sibBaseRole: X86Operand?
    dispSource: X86Operand?
    immRole: X86Operand?
    relRole: X86Operand?
    condRole: X86Operand?
>

// A retained algorithm a step attaches to its template bytes. The kernel does not
// see this: it is a step field, and this adapter is the only reader.
// A backend-recorded variable id that must be present at this point; the guard
// above the call establishes that, so absence is a backend inconsistency.
fn x86RequiredVar(value: int?) -> int:
    return match value:
        | none => return Err X86Error::RequiredVariableMissing
        | found => found

enum X86Glue:
    | Call
    | Extern
    | Return
    | StringConst
    | Ref
    | Alloc
    | Trap

// One decoded x86-64 encoding step.
type X86Step = <
    prefix: [int]
    rex: X86Rex
    opcode: [int]
    modrmRegRole: X86Operand?
    modrmRegDigit: int?
    modrmRmRole: X86Operand?
    rmMode: X86RmMode
    modrmBaseRole: X86Operand?
    sibScale: int
    sibIndexRole: X86Operand?
    sibBaseRole: X86Operand?
    dispSize: int
    dispSource: X86Operand?
    immSize: int?
    immRole: X86Operand?
    immLiteral: int?
    immKind: X86ImmediateKind?
    relRole: X86Operand?
    relKind: X86RelocationKind?
    relSize: int?
    condRole: X86Operand?
    glue: X86Glue?
>

// Decode one kernel step into the x86-64 fields the adapter owns. Absent optional fields are `none`; any present field
// of the wrong type makes the step unusable.
// Every key a step may carry. A key outside this set is a schema error, not an
// ignored field.
// The runtime policy the x86-64 table declares. The backend implements exactly
// one contract; other values are rejected by x86ValidateRuntimePolicy.
enum X86CallMechanism:
    | Stack

enum X86ReturnAddressPlacement:
    | Pushed

enum X86StackGrowth:
    | Down

enum X86ParameterMode:
    | Registers

enum X86ExternEntry:
    | CallRelative32

enum X86ExternResolution:
    | ExternalRelocation

type X86Runtime = <
    callMechanism: X86CallMechanism
    returnAddressPlacement: X86ReturnAddressPlacement
    stackGrowth: X86StackGrowth
    parameterMode: X86ParameterMode
    parameterRegisters: [int]
    saveRegisters: [int]
    externEntry: X86ExternEntry
    externResolution: X86ExternResolution
>

// The retained call sequences implement exactly one runtime contract. A table
// that declares another one is rejected instead of being run under SysV by
// accident. Parameterizing the sequences themselves is the remaining M2d step.
// Two register lists are the same set only when they list the same registers in
// the same order: parameter order is meaningful.
fn x86RegistersEqual(left: [int], right: [int]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    index: int, mut = 0
    for register in left:
        if register != right[index]:
            return false
        index += 1
    return true

fn x86ValidateRuntimePolicy(runtime: X86Runtime?):
    if runtime == none:
        return
    match runtime:
        | none => return
        | found =>
            expectedParameters := x86RegisterNumbers("rdi rsi rdx rcx r8 r9")
            expectedSave := x86RegisterNumbers("rbx r12 r13 r14 r15")
            if x86RegistersEqual(found.parameterRegisters, expectedParameters) == false || x86RegistersEqual(found.saveRegisters, expectedSave) == false:
                return Err X86Error::RuntimeUnsupported
            if found.parameterMode != X86ParameterMode::Registers:
                return Err X86Error::RuntimeUnsupported

fn x86RmModeIsRegister(mode: X86RmMode) -> bool:
    return match mode:
        | X86RmMode::Register => true
        | X86RmMode::BaseDisplacement => false
        | X86RmMode::Sib => false

fn x86RmModeIsSib(mode: X86RmMode) -> bool:
    return match mode:
        | X86RmMode::Sib => true
        | X86RmMode::Register => false
        | X86RmMode::BaseDisplacement => false

// The /digit value of a step. A digit field that is absent is a broken contract.
fn x86StepRegisterDigit(step: &X86Step) -> int:
    return match step.modrmRegDigit:
        | none => return Err X86Error::EncodingRuleViolated(<detail: "x86StepRegisterDigit">)
        | digit => digit

fn x86LiteralNegative(literal: int?) -> bool:
    return match literal:
        | none => false
        | value => value < 0

fn x86ImmSizeInvalid(step: &X86Step) -> bool:
    return match step.immSize:
        | none => false
        | size =>
            if size != immSizeByte && size != immSizeWord && size != immSizeDword && size != immSizeQword:
                true
            else:
                step.immRole == none && step.immKind == none

fn x86RelocationPresent(step: &X86Step) -> bool:
    return match step.relRole:
        | none =>
            match step.relKind:
                | none => step.relSize != none
                | found => true
        | found => true

// Encoding constraints that are not types: byte ranges, field group completeness and the ModRM/SIB/disp combinations.
@[!pub]
fn x86ValidateStep(step: &X86Step):
    opcodeCount := sequenceCount(step.opcode)
    if opcodeCount < minOpcodeBytes || opcodeCount > maxOpcodeBytes:
        return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    if sequenceCount(step.prefix) > maxPrefixBytes:
        return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    for byte in step.prefix:
        if byte < 0 || byte > byteMax:
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    for byte in step.opcode:
        if byte < 0 || byte > byteMax:
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    if step.sibScale < 0 || step.sibScale > maxSibScale:
        return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    if step.dispSize != dispSizeAuto && step.dispSize != dispSizeDisp8 && step.dispSize != dispSizeDisp32:
        return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    if x86ImmSizeInvalid(step):
        return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    if step.immKind != none && step.immSize != immSizeQword:
        return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    if x86LiteralNegative(step.immLiteral):
        return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    relocationPresent := x86RelocationPresent(step)
    if relocationPresent:
        if step.relRole == none || step.relKind == none || step.relSize == none:
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        match step.relSize:
            | none => return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
            | size =>
                if size != relocationSize8 && size != relocationSize32:
                    return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
    modrmPresent := step.modrmRegRole != none || step.modrmRegDigit != none || step.modrmRmRole != none || step.modrmBaseRole != none || step.sibIndexRole != none || step.sibBaseRole != none || step.dispSource != none || step.dispSize != dispSizeAuto || x86RmModeIsRegister(step.rmMode) == false
    if modrmPresent:
        if step.modrmRegRole != none && step.modrmRegDigit != none:
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        if step.modrmRegRole == none && step.modrmRegDigit == none:
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        if step.modrmRegDigit != none:
            digit := x86StepRegisterDigit(step)
            if digit < 0 || digit > maxRegisterDigit:
                return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        if step.modrmRmRole == none:
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        if step.modrmBaseRole != none && x86RmModeIsRegister(step.rmMode):
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        sibPresent := step.sibIndexRole != none || step.sibBaseRole != none || step.sibScale != 0
        if sibPresent && x86RmModeIsSib(step.rmMode) == false:
            return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        if x86RmModeIsSib(step.rmMode):
            if step.sibBaseRole == none:
                return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)
        if x86RmModeIsRegister(step.rmMode):
            if step.dispSource != none || step.dispSize != dispSizeAuto:
                return Err X86Error::EncodingRuleViolated(<detail: "x86ValidateStep">)

// One event after projection and step decoding.
type X86Event = <
    id: int
    name: string
    inputs: int
    outputs: int
    sideEffect: string
    steps: [X86Step]
>

// A fully decoded x86-64 table.
type X86Table = <
    name: string
    events: [X86Event]
    runtime: X86Runtime?
>

// One event of the typed table by id.
fn x86EventLookup(table: &X86Table, id: int) -> X86Event?:
    for event in table.events:
        if event.id == id:
            return event
    return none

// An event that must exist, identified by its table id.
fn x86RequiredEvent(event: X86Event?, id: int) -> X86Event:
    return match event:
        | none => return Err HitLowerError::MissingEventId(<id: id>)
        | found => found

// The decoded steps of one event.
@[!pub]
fn x86EventSteps(table: &X86Table, id: int) -> [X86Step]?:
    for event in table.events:
        if event.id == id:
            return event.steps
    return none

// The events the lowering and emission code names. The mapping to the table's
// event names lives here, at the table boundary, not at each call site.
enum X86EventKind:
    | Sub
    | Nand
    | Load
    | Store
    | Jump
    | Branch
    | BranchEq
    | BranchLt
    | BranchLe
    | BranchGt
    | BranchGe
    | Call
    | Ret
    | Extern
    | CstStr
    | Ref
    | Alloc
    | Trap
    | FnAddr
    | CallInd
    | I2F
    | F2I
    | DexAdd
    | DexSub
    | DexMul
    | DexDiv
    | DexCompare
    | LoadIndirect
    | StoreIndirect

fn x86EventKindName(kind: X86EventKind) -> string:
    return match kind:
        | X86EventKind::Sub => "sub"
        | X86EventKind::Nand => "nand"
        | X86EventKind::Load => "load"
        | X86EventKind::Store => "store"
        | X86EventKind::Jump => "jump"
        | X86EventKind::Branch => "branch"
        | X86EventKind::BranchEq => "branchEq"
        | X86EventKind::BranchLt => "branchLt"
        | X86EventKind::BranchLe => "branchLe"
        | X86EventKind::BranchGt => "branchGt"
        | X86EventKind::BranchGe => "branchGe"
        | X86EventKind::Call => "call"
        | X86EventKind::Ret => "ret"
        | X86EventKind::Extern => "extern"
        | X86EventKind::CstStr => "cstStr"
        | X86EventKind::Ref => "ref"
        | X86EventKind::Alloc => "alloc"
        | X86EventKind::Trap => "trap"
        | X86EventKind::FnAddr => "fnaddr"
        | X86EventKind::CallInd => "callind"
        | X86EventKind::I2F => "i2f"
        | X86EventKind::F2I => "f2i"
        | X86EventKind::DexAdd => "dadd"
        | X86EventKind::DexSub => "dsub"
        | X86EventKind::DexMul => "dmul"
        | X86EventKind::DexDiv => "ddiv"
        | X86EventKind::DexCompare => "dcmp"
        | X86EventKind::LoadIndirect => "loadIndirect"
        | X86EventKind::StoreIndirect => "storeIndirect"

fn x86EventKindId(table: &X86Table, kind: X86EventKind) -> int?:
    return x86EventId(table, x86EventKindName(kind))

// An event id that must exist. A table without a required event is malformed,
// not an instruction the lowering rules chose not to cover.
fn x86RequiredEventId(table: &X86Table, kind: X86EventKind) -> int:
    return match x86EventKindId(table, kind):
        | none => return Err HitLowerError::MissingTableEvent(<name: x86EventKindName(kind)>)
        | found => found

// The id of an event name, or `none` when the table has no such event.
@[!pub]
fn x86EventId(table: &X86Table, name: string) -> int?:
    for event in table.events:
        if event.name == name:
            return event.id
    return none

// The name of an event id, or `none` when the table has no such event.
@[!pub]
fn x86ValidateTable(table: &X86Table):
    // Identity and projection shape are kernel rules; here only the x86 field
    // values the adapter owns are checked.
    for event in table.events:
        for step in event.steps:
            x86ValidateStep(step)
    return

// Load a table from a path. An unreadable file is an error; so is a malformed table.
@[!pub]
fn x86EventClassOf(name: string, poolLoad: bool) -> X86EventClass?:
    return match name:
        | "sub" => X86EventClass::Arithmetic
        | "nand" => X86EventClass::Arithmetic
        | "branch" => X86EventClass::Branch
        | "branchEq" => X86EventClass::Branch
        | "branchLt" => X86EventClass::Branch
        | "branchLe" => X86EventClass::Branch
        | "branchGt" => X86EventClass::Branch
        | "branchGe" => X86EventClass::Branch
        | "load" =>
            if poolLoad:
                X86EventClass::PoolLoad
            else:
                X86EventClass::Memory
        | "store" => X86EventClass::Memory
        | "loadIndirect" => X86EventClass::IndirectLoad
        | "storeIndirect" => X86EventClass::IndirectStore
        | "jump" => X86EventClass::Jump
        | "call" => X86EventClass::Call
        | "extern" => X86EventClass::Extern
        | "ret" => X86EventClass::Return
        | "imm" => X86EventClass::Immediate
        | "cst" => X86EventClass::Immediate
        | "cstStr" => X86EventClass::StringConst
        | "ref" => X86EventClass::Ref
        | "alloc" => X86EventClass::Alloc
        | "trap" => X86EventClass::Trap
        | "fnaddr" => X86EventClass::FnAddr
        | "callind" => X86EventClass::CallInd
        | "i2f" => X86EventClass::I2F
        | "f2i" => X86EventClass::F2I
        | "dadd" => X86EventClass::DexAdd
        | "dsub" => X86EventClass::DexSub
        | "dmul" => X86EventClass::DexMul
        | "ddiv" => X86EventClass::DexDiv
        | "dcmp" => X86EventClass::DexCompare
        | _ => none

// Whether the event's first operand is a constant-pool slot. Expressed as an
// exhaustive match: enum equality compares raw enum handles, which is not a
// stable contract across construction sites.
// Stable numeric identity for operand sources. Enum equality compares raw
// handles, so boundary checks compare these ids instead.
fn x86SourceId(source: HitOperandSource) -> int:
    return match source:
        | HitOperandSource::Variable => 0
        | HitOperandSource::Scratch => 1
        | HitOperandSource::PoolSlot => 2
        | HitOperandSource::EventOrdinal => 3
        | HitOperandSource::EventLabel => 4
        | HitOperandSource::Label => 5
        | HitOperandSource::Literal => 6

fn x86EventPoolFirst(event: HitLoweredEvent) -> bool:
    return match event.first:
        | none => false
        | found =>
            return match found.source:
                | HitOperandSource::PoolSlot => true
                | HitOperandSource::Variable => false
                | HitOperandSource::Scratch => false
                | HitOperandSource::EventOrdinal => false
                | HitOperandSource::EventLabel => false
                | HitOperandSource::Label => false
                | HitOperandSource::Literal => false

// The first step of an event's projection, or `none` when the event is absent or has no steps.
@[!pub]
fn x86OperandIs(operand: X86Operand?, role: X86Role) -> bool:
    return match operand:
        | none => false
        | found =>
            match found:
                | X86Operand::Role(<role: present>) => x86RoleIs(present, role)
                | X86Operand::Register(<number: _>) => false

fn x86RoleIs(present: X86Role, expected: X86Role) -> bool:
    return present == expected

// Whether an operand field names a concrete register rather than a semantic role.
@[!pub]
fn x86OperandIsRegister(operand: X86Operand?) -> bool:
    return match operand:
        | none => false
        | found =>
            match found:
                | X86Operand::Register(<number: _>) => true
                | X86Operand::Role(<role: _>) => false

// Whether a step needs SIB addressing: an explicit SIB mode or any SIB operand.
@[!pub]
fn x86StepUsesSib(step: &X86Step) -> bool:
    if step.rmMode == X86RmMode::Sib:
        return true
    if step.sibIndexRole != none:
        return true
    return step.sibBaseRole != none

// The register the emitter assigns to a semantic role. The accumulator holds
// the destination, first source and value roles; the second source uses its own
// register. Address, condition, literal, base and index roles name no register.
@[!pub]
fn x86RoleRegister(role: X86Role) -> int:
    return match role:
        | X86Role::Destination => 10
        | X86Role::Source1 => 10
        | X86Role::Source2 => 11
        | X86Role::Source3 => 11
        | X86Role::Value => 10
        | X86Role::Address => return Err X86Error::EncodingRuleViolated(<detail: "x86RoleRegister">)
        | X86Role::Condition => return Err X86Error::EncodingRuleViolated(<detail: "x86RoleRegister">)
        | X86Role::Literal => return Err X86Error::EncodingRuleViolated(<detail: "x86RoleRegister">)
        | X86Role::Base => return Err X86Error::EncodingRuleViolated(<detail: "x86RoleRegister">)
        | X86Role::Index => return Err X86Error::EncodingRuleViolated(<detail: "x86RoleRegister">)

// The register an operand field names: a literal register is itself, a semantic
// role resolves through the emitter's convention. An absent operand is a broken
// contract, not absence.
@[!pub]
fn x86EventRegister(operand: X86Operand?, slot: string) -> int:
    return match operand:
        | none => return Err X86Error::EncodingRuleViolated(<detail: slot + " register missing">)
        | X86Operand::Register(<number: number>) => number
        | X86Operand::Role(<role: role>) => x86RoleRegister(role)

// The REX byte a step declares, or 0 when it declares no extension bits.
@[!pub]
fn x86RexByte(step: &X86Step) -> int:
    rex := step.rex
    if rex.wide == false && rex.registerExtension == false && rex.indexExtension == false && rex.baseExtension == false:
        return 0
    byte: int, mut = rexBase
    if rex.wide:
        byte += 8
    if rex.registerExtension:
        byte += 4
    if rex.indexExtension:
        byte += 2
    if rex.baseExtension:
        byte += 1
    return byte
