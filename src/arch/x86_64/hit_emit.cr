// === hit_emit.cr ===
// The x86 emitter's view of a HIT event: a semantic class plus the typed steps the encoder will project. This replaces
// the old pair "classify by integer event id" and "copy the first raw 108-byte step into a buffer".

// Spill slots kept in every frame beyond the lowering layer's named
// temporaries. The named slots come from hitScratchOrder; this reserve keeps
// frame sizes stable when a rule needs an unnamed slot.
// Reserved scratch slots are derived from the named temporaries only; there is
// no separate spill reserve to keep in sync.

// Semantic class of an event. The class selects the emitter shape; the step
// bytes still come from the table.
enum X86EventClass:
    | Arithmetic
    | Branch
    | Call
    | Extern
    | Return
    | PoolLoad
    | Memory
    | Jump
    | Immediate
    | StringConst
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
    | IndirectLoad
    | IndirectStore

// One event ready for emission. `class` selects the projection shape; `steps` is the sequence the encoder projects.
type X86EventPlan = <
    id: int
    name: string
    class: X86EventClass
    steps: [X86Step]
    poolLoadStep: X86Step?
>

// Plan one event. `poolLoad` is the caller's fact about a load whose source is the constant pool. An event outside the
// supported classes, or one with no steps, is absent and the instruction is not covered.
@[!pub]
fn x86EventPlanOf(table: &X86Table, id: int, poolLoad: bool) -> X86EventPlan?:
    found := x86RequiredEvent(x86EventLookup(table, id), id)
    class := match x86EventClassOf(found.name, poolLoad):
        | none => return none
        | value => value
    steps := match x86EventSteps(table, id):
        | none => return none
        | value => value
    poolLoadStep := if poolLoad => x86PoolLoadStep(table) else => none
    return <id: found.id, name: found.name, class: class, steps: steps, poolLoadStep: poolLoadStep>

// The projection a constant-pool move uses: the table's load event. The event
// being emitted may be an arithmetic event whose source is a pool slot; mixing
// its own opcode into the pool move would encode the wrong instruction.
@[!pub]
fn x86PoolLoadStep(table: &X86Table) -> X86Step?:
    id := match x86EventKindId(table, X86EventKind::Load):
        | none => return none
        | found => found
    steps := match x86EventSteps(table, id):
        | none => return none
        | found => found
    if sequenceCount(steps) == 0:
        return none
    return steps[0]

// The number of steps the plan projects.
@[!pub]
fn x86PlanStepCount(plan: &X86EventPlan) -> int:
    return sequenceCount(plan.steps)

// The first projected step, or `none` when the plan has no steps.
@[!pub]
fn x86PlanStep(plan: &X86EventPlan, index: int) -> X86Step:
    if index < 0 || index >= sequenceCount(plan.steps):
        return Err X86Error::StepInvalid
    return plan.steps[index]

// The single step of a single-step plan.
@[!pub]
fn x86SingleStep(plan: &X86EventPlan) -> X86Step:
    if x86PlanStepCount(plan) != 1:
        return Err X86Error::StepInvalid
    return x86PlanStep(plan, 0)
