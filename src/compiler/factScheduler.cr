// === factScheduler.cr ===
// Fact versions, completeness and the dependency scheduler of the accepted
// compiler organization (docs/maintainer/design/compiler-fact-organization.md).
//
// The scheduler owns only fact identity, version, completeness and dependency
// bookkeeping; the typed values live in the result records of the stages that
// produce them. A stage reports writes with a `changed` flag decided by its own
// value equality, and reports the fact versions it read. The scheduler then
// installs, retracts, bumps versions and invalidates in one place.

enum FactFamily:
    | Source
    | Syntax
    | Binding
    | Type
    | Hdfg
    | Graph
    | Complete
    | Constraint
    | Obligation
    | Property
    | Existence
    | Mapping
    | Receipt
    | Verification
    | Encoding
    | Target
    | Attestation

enum FactCompleteness:
    | Complete
    | Partial
    | Unknown

enum ScopeKind:
    | Any
    | Closure
    | Unit
    | Region
    | Named

enum TaskState:
    | Ready
    | Waiting
    | Done
    | Failed
    | Cancelled
    | Unsatisfiable

type FactScope = <
    kind: ScopeKind
    id: int
>

type FactKey = <
    family: FactFamily
    scope: FactScope
>

type FactRef = <
    key: FactKey
    version: int
>

// The typed value carried by a fact record. Each fact family has its own payload
// shape; NoValue remains for metadata-only scheduler tests and for producers that
// have not yet supplied a value.
enum FactValue:
    | NoValue
    | SourceValue(<identity: SourceClosureIdentity>)
    | TargetValue(<profile: TargetProfile>)
    | SyntaxValue(<facts: SyntaxFacts>)
    | BindingValue(<facts: BindingFacts>)
    | TypePreValue(<facts: PreGraphTypeFacts>)
    | TypePostValue(<facts: PostGraphTypeFacts>)
    | HdfgValue(<graph: Hdfg>)
    | GraphValue(<facts: GraphFacts>)
    | ConstraintValue(<facts: ConstraintFacts>)
    | ObligationValue(<obligations: VerificationObligations>)
    | PropertyValue(<facts: PropertyFacts>)
    | ExistenceValue(<lattice: ExistenceLattice>)
    | MappingValue(<plan: MappingPlan>)
    | ReceiptValue(<receipt: MappingReceipt>)
    | EncodingValue(<input: EncodingInput>)
    | VerificationValue(<facts: VerificationFacts>)
    | CompleteValue(<value: bool>)
    | AttestationValue(<attestation: ArtifactAttestation>)
    // Large facts keep only their canonical identity in the scheduler. Their
    // typed authority lives in the PipelineContext/CompilerState result that
    // produced it; copying a whole Hdfg/Graph/Property into every scheduler
    // report was the dominant memory cost of a large source.
    | DigestValue(<valueKey: string>)

fn factValueKey(value: FactValue) -> string:
    return match value:
        | FactValue::NoValue => ""
        | FactValue::SourceValue(<identity: identity>) => sourceClosureIdentityKey(identity)
        | FactValue::TargetValue(<profile: profile>) => targetProfileKey(profile)
        | FactValue::SyntaxValue(<facts: facts>) => syntaxFactsValueKey(facts)
        | FactValue::BindingValue(<facts: facts>) => bindingFactsValueKey(&facts)
        | FactValue::TypePreValue(<facts: facts>) => preGraphTypeFactsValueKey(facts)
        | FactValue::TypePostValue(<facts: facts>) => postGraphTypeFactsValueKey(facts)
        | FactValue::HdfgValue(<graph: graph>) => hdfgValueKey(graph)
        | FactValue::GraphValue(<facts: facts>) => graphFactsValueKey(facts)
        | FactValue::ConstraintValue(<facts: facts>) => constraintFactsValueKey(facts)
        | FactValue::ObligationValue(<obligations: obligations>) => verificationObligationsValueKey(obligations)
        | FactValue::PropertyValue(<facts: facts>) => propertyFactsValueKey(facts)
        | FactValue::ExistenceValue(<lattice: lattice>) => existenceLatticeValueKey(lattice)
        | FactValue::MappingValue(<plan: plan>) => mappingPlanValueKey(plan)
        | FactValue::ReceiptValue(<receipt: receipt>) => mappingReceiptValueKey(receipt)
        | FactValue::EncodingValue(<input: input>) => input.encodingKey
        | FactValue::VerificationValue(<facts: facts>) => verificationFactsValueKey(facts)
        | FactValue::CompleteValue(<value: holds>) => match holds:
            | true => "complete:true"
            | false => "complete:false"
        | FactValue::AttestationValue(<attestation: attestation>) => artifactAttestationValueKey(attestation)
        | FactValue::DigestValue(<valueKey: key>) => key

type FactEntry = <
    key: FactKey
    version: int
    completeness: FactCompleteness
    producer: int
    derivation: [FactRef]
    // Optional value identity. When a producer supplies one, the scheduler
    // decides change by comparing values instead of trusting a changed flag.
    valueKey: string
    // Typed value owned by the fact record.
    value: FactValue
>

type FactRequirement = <
    family: FactFamily
    scope: FactScope
    needComplete: bool
>

type FactProduction = <
    family: FactFamily
    scope: FactScope
>

enum AnalysisDeterminism:
    | Deterministic
    | OrderFree

type AnalysisSpec = <
    name: string
    requirements: [FactRequirement]
    productions: [FactProduction]
    gates: [FactKey]
    // Members of an explicitly declared coupled analysis unit. Empty for an
    // ordinary analysis. The unit is one scheduler task; its members may depend
    // on one another and are evaluated to a fixpoint internally.
    members: [AnalysisSpec]
    // Plain analyses converge in one run; a declared coupled unit that runs its
    // members internally to a fixpoint declares the bound the scheduler enforces.
    maxIterations: int
    // Extra invalidation requirements are coarser than the actual read set. They
    // are indexed for invalidation but do not block a task from starting.
    invalidation: [FactRequirement]
    determinism: AnalysisDeterminism
>

type FactWrite = <
    key: FactKey
    completeness: FactCompleteness
    changed: bool
    valueKey: string
    value: FactValue
>

type ScopeVersion = <
    family: FactFamily
    scope: FactScope
    version: int
>

type FactReport = <
    writes: [FactWrite]
    reads: [FactRef]
    scopeReads: [ScopeVersion]
    converged: bool
    iterations: int
>

// The dependency index is derived from task declarations and the read-sets tasks
// recorded at run time. It is the query surface for invalidation, not a second
// source of truth for facts.
type FactProducer = <
    production: FactProduction
    taskIndex: int
>

type FactDependent = <
    key: FactKey
    taskIndex: int
>

type ScopeDependent = <
    family: FactFamily
    scope: FactScope
    taskIndex: int
>

type RequirementDependent = <
    requirement: FactRequirement
    taskIndex: int
>

type GateDependent = <
    key: FactKey
    taskIndex: int
>

type TaskRecord = <
    spec: AnalysisSpec
    state: TaskState
    reads: [FactRef]
    scopeReads: [ScopeVersion]
    failure: string?
    // Evidence from the last report: how many internal rounds a coupled unit
    // ran, and whether its values reached a fixpoint.
    iterations: int
    converged: bool
>

type Scheduler = <
    tasks: [TaskRecord]
    facts: [FactEntry]
    scopeVersions: [ScopeVersion]
    revision: int
    producers: [FactProducer]
    factDependents: [FactDependent]
    scopeDependents: [ScopeDependent]
    requirementDependents: [RequirementDependent]
    gateDependents: [GateDependent]
>

fn factScopeEquals(left: FactScope, right: FactScope) -> bool:
    if left.kind != right.kind:
        return false
    return left.id == right.id

fn factKeyEquals(left: FactKey, right: FactKey) -> bool:
    if left.family != right.family:
        return false
    return factScopeEquals(left.scope, right.scope)

// `Any` is the wildcard scope: a requirement for it matches every fact of its
// family, and a production for it can satisfy any scope of that family.
fn factScopeMatches(left: FactScope, right: FactScope) -> bool:
    if left.kind == ScopeKind::Any:
        return true
    if right.kind == ScopeKind::Any:
        return true
    if left.kind != right.kind:
        return false
    return left.id == right.id

fn requirementMatchesKey(requirement: FactRequirement, key: FactKey) -> bool:
    if requirement.family != key.family:
        return false
    return factScopeMatches(requirement.scope, key.scope)

fn productionCovers(production: FactProduction, family: FactFamily, scope: FactScope) -> bool:
    if production.family != family:
        return false
    return factScopeMatches(production.scope, scope)

fn factIndexOf(facts: [FactEntry], key: FactKey) -> int?:
    for index in 0..sequenceCount(facts):
        if factKeyEquals(facts[index].key, key):
            return index
    return none

fn schedulerFactValue(sched: Scheduler, key: FactKey) -> FactValue:
    return match schedulerFact(sched, key):
        | none => FactValue::NoValue
        | entry => entry.value

fn schedulerFact(sched: Scheduler, key: FactKey) -> FactEntry?:
    found := factIndexOf(sched.facts, key)
    return match found:
        | none => none
        | index => sched.facts[index]

fn factsWithoutKey(facts: [FactEntry], key: FactKey) -> [FactEntry]:
    kept: [FactEntry], mut = []
    for entry in facts:
        if factKeyEquals(entry.key, key) == false:
            kept = [...kept, entry]
    return kept

fn requirementSatisfied(sched: Scheduler, requirement: FactRequirement) -> bool:
    matched: int, mut = 0
    complete: bool, mut = true
    for entry in sched.facts:
        if requirementMatchesKey(requirement, entry.key):
            matched += 1
            if entry.completeness != FactCompleteness::Complete:
                complete = false
    if matched == 0:
        return false
    if requirement.needComplete && complete == false:
        return false
    return true

fn gateSatisfied(sched: Scheduler, gate: FactKey) -> bool:
    found := schedulerFact(sched, gate)
    return match found:
        | none => false
        | entry => entry.completeness == FactCompleteness::Complete

fn taskReady(sched: Scheduler, task: TaskRecord) -> bool:
    for requirement in task.spec.requirements:
        if requirementSatisfied(sched, requirement) == false:
            return false
    for gate in task.spec.gates:
        if gateSatisfied(sched, gate) == false:
            return false
    return true

fn scopeVersionIndex(versions: [ScopeVersion], family: FactFamily, scope: FactScope) -> int?:
    for index in 0..sequenceCount(versions):
        if versions[index].family == family && factScopeEquals(versions[index].scope, scope):
            return index
    return none

fn schedulerScopeVersion(sched: Scheduler, family: FactFamily, scope: FactScope) -> int:
    found := scopeVersionIndex(sched.scopeVersions, family, scope)
    return match found:
        | none => 0
        | index => sched.scopeVersions[index].version

fn scopeVersionBumped(versions: [ScopeVersion], family: FactFamily, scope: FactScope) -> [ScopeVersion]:
    found := scopeVersionIndex(versions, family, scope)
    return match found:
        | none => [...versions, <family: family, scope: scope, version: 1>]
        | index =>
            entry := versions[index]
            replaceItem(versions, index, entry... { version: entry.version + 1 })

fn analysisProducesFact(spec: AnalysisSpec, family: FactFamily, scope: FactScope) -> bool:
    for production in spec.productions:
        if productionCovers(production, family, scope):
            return true
    return false

fn hasProducer(specs: [AnalysisSpec], family: FactFamily, scope: FactScope) -> bool:
    for spec in specs:
        if analysisProducesFact(spec, family, scope):
            return true
    return false

fn analysisFeeds(producer: AnalysisSpec, consumer: AnalysisSpec) -> bool:
    for requirement in consumer.requirements:
        if analysisProducesFact(producer, requirement.family, requirement.scope):
            return true
    for gate in consumer.gates:
        if analysisProducesFact(producer, gate.family, gate.scope):
            return true
    return false

// Whether a coupled unit's member requirement is covered by another member's
// output or declared as one of the unit's external inputs.
fn unitMemberRequirementCovered(spec: AnalysisSpec, requirement: FactRequirement) -> bool:
    for member in spec.members:
        for production in member.productions:
            if productionCovers(production, requirement.family, requirement.scope):
                return true
    for unitRequirement in spec.requirements:
        if unitRequirement.family == requirement.family && factScopeMatches(unitRequirement.scope, requirement.scope):
            return true
    return false

fn unitMemberGateCovered(spec: AnalysisSpec, gate: FactKey) -> bool:
    for member in spec.members:
        for production in member.productions:
            if productionCovers(production, gate.family, gate.scope):
                return true
    for unitGate in spec.gates:
        if factKeyEquals(unitGate, gate):
            return true
    for unitRequirement in spec.requirements:
        if unitRequirement.family == gate.family && factScopeMatches(unitRequirement.scope, gate.scope):
            return true
    return false

// Static validation: every requirement and gate must have a producer, and the
// analysis-level dependency graph (including completeness gates) must be acyclic.
// Cycles inside an explicitly declared coupled unit are allowed; its members' own
// requirements must resolve to another member's output or a declared unit input.
fn productionOverlaps(left: FactProduction, right: FactProduction) -> bool:
    if left.family != right.family:
        return false
    return factScopeMatches(left.scope, right.scope)

// A coupled unit's declared member graph may be acyclic even though the unit
// is named as one task. In that case dependency order already makes one pass a
// value-stable result; only a member cycle requires repeated snapshots.
fn memberGraphHasCycle(members: [AnalysisSpec]) -> bool:
    count := sequenceCount(members)
    if count < 2:
        return false
    reach: [int], mut = []
    while sequenceCount(reach) < count * count:
        reach = [...reach, 0]
    for index in 0..count:
        for consumer in 0..count:
            if analysisFeeds(members[index], members[consumer]):
                reach = replaceItem(reach, index * count + consumer, 1)
    for middle in 0..count:
        for start in 0..count:
            if reach[start * count + middle] == 1:
                for finish in 0..count:
                    if reach[middle * count + finish] == 1:
                        reach = replaceItem(reach, start * count + finish, 1)
    for index in 0..count:
        if reach[index * count + index] == 1:
            return true
    return false

fn schedulerValidate(specs: [AnalysisSpec]) -> [string]:
    messages: [string], mut = []
    // Two analyses may not both assert the same output scope: a fact has one
    // producer, and overlapping coverage declarations would race on retraction.
    for leftIndex in 0..sequenceCount(specs):
        for rightIndex in leftIndex + 1..sequenceCount(specs):
            leftSpec := specs[leftIndex]
            rightSpec := specs[rightIndex]
            for leftProduction in leftSpec.productions:
                for rightProduction in rightSpec.productions:
                    if productionOverlaps(leftProduction, rightProduction):
                        messages = [...messages, leftSpec.name + " and " + rightSpec.name + ": overlapping production declarations"]
    for spec in specs:
        for requirement in spec.requirements:
            if hasProducer(specs, requirement.family, requirement.scope) == false:
                messages = [...messages, spec.name + ": no analysis produces a required fact"]
        for requirement in spec.invalidation:
            if hasProducer(specs, requirement.family, requirement.scope) == false:
                messages = [...messages, spec.name + ": no analysis produces an invalidation fact"]
        for gate in spec.gates:
            if hasProducer(specs, gate.family, gate.scope) == false:
                messages = [...messages, spec.name + ": no analysis produces a required completeness fact"]
        for member in spec.members:
            for memberRequirement in member.requirements:
                if unitMemberRequirementCovered(spec, memberRequirement) == false:
                    messages = [...messages, spec.name + "/" + member.name + ": member requires a fact not produced inside the unit or declared as an input"]
            for memberRequirement in member.invalidation:
                if unitMemberRequirementCovered(spec, memberRequirement) == false:
                    messages = [...messages, spec.name + "/" + member.name + ": member invalidation requires a fact not produced inside the unit or declared as an input"]
            for memberGate in member.gates:
                if unitMemberGateCovered(spec, memberGate) == false:
                    messages = [...messages, spec.name + "/" + member.name + ": member waits on a completeness fact not produced inside the unit or declared as an input"]
    count := sequenceCount(specs)
    reach: [int], mut = []
    while sequenceCount(reach) < count * count:
        reach = [...reach, 0]
    for producerIndex in 0..count:
        for consumerIndex in 0..count:
            if analysisFeeds(specs[producerIndex], specs[consumerIndex]):
                reach = replaceItem(reach, producerIndex * count + consumerIndex, 1)
    for middle in 0..count:
        for start in 0..count:
            if reach[start * count + middle] == 1:
                for finish in 0..count:
                    if reach[middle * count + finish] == 1:
                        reach = replaceItem(reach, start * count + finish, 1)
    for index in 0..count:
        if reach[index * count + index] == 1:
            messages = [...messages, specs[index].name + ": analysis dependency cycle"]
    return messages

// Whether some task that has not terminally failed or been cancelled could still
// produce a fact of this family/scope.
fn productionStillViable(sched: Scheduler, family: FactFamily, scope: FactScope) -> bool:
    for producer in sched.producers:
        if productionCovers(producer.production, family, scope):
            if producer.taskIndex >= 0 && producer.taskIndex < sequenceCount(sched.tasks):
                state := sched.tasks[producer.taskIndex].state
                if state != TaskState::Failed && state != TaskState::Cancelled && state != TaskState::Unsatisfiable:
                    return true
    return false

fn requirementPossible(sched: Scheduler, requirement: FactRequirement) -> bool:
    if requirementSatisfied(sched, requirement):
        return true
    if productionStillViable(sched, requirement.family, requirement.scope):
        return true
    return false

fn taskPossible(sched: Scheduler, task: TaskRecord) -> bool:
    for requirement in task.spec.requirements:
        if requirementPossible(sched, requirement) == false:
            return false
    for gate in task.spec.gates:
        if gateSatisfied(sched, gate):
            none
        else if productionStillViable(sched, gate.family, gate.scope) == false:
            return false
    return true

fn schedulerRefreshed(sched: Scheduler) -> Scheduler:
    tasks: [TaskRecord], mut = sched.tasks
    for index in 0..sequenceCount(tasks):
        task := tasks[index]
        if task.state == TaskState::Ready || task.state == TaskState::Waiting:
            if taskReady(sched, task):
                tasks = replaceItem(tasks, index, task... { state: TaskState::Ready })
            else if taskPossible(sched, task):
                tasks = replaceItem(tasks, index, task... { state: TaskState::Waiting })
            else:
                unsatisfied: TaskRecord = task... {
                    state: TaskState::Unsatisfiable
                    failure: task.spec.name + ": no viable producer for a required fact"
                }
                tasks = replaceItem(tasks, index, unsatisfied)
    return sched... { tasks: tasks }

fn schedulerStaticIndexes(sched: Scheduler) -> Scheduler:
    producers: [FactProducer], mut = []
    requirementDependents: [RequirementDependent], mut = []
    gateDependents: [GateDependent], mut = []
    taskIndex: int, mut = 0
    for task in sched.tasks:
        for production in task.spec.productions:
            producers = [...producers, <production: production, taskIndex: taskIndex>]
        for requirement in task.spec.requirements:
            requirementDependents = [...requirementDependents, <requirement: requirement, taskIndex: taskIndex>]
        for requirement in task.spec.invalidation:
            requirementDependents = [...requirementDependents, <requirement: requirement, taskIndex: taskIndex>]
        for gate in task.spec.gates:
            gateDependents = [...gateDependents, <key: gate, taskIndex: taskIndex>]
        taskIndex += 1
    return sched... {producers: producers, requirementDependents: requirementDependents, gateDependents: gateDependents}

fn schedulerDynamicIndexes(sched: Scheduler) -> Scheduler:
    factDependents: [FactDependent], mut = []
    scopeDependents: [ScopeDependent], mut = []
    taskIndex: int, mut = 0
    for task in sched.tasks:
        for reference in task.reads:
            factDependents = [...factDependents, <key: reference.key, taskIndex: taskIndex>]
        for scopeRead in task.scopeReads:
            scopeDependents = [...scopeDependents, <family: scopeRead.family, scope: scopeRead.scope, taskIndex: taskIndex>]
        taskIndex += 1
    return sched... {factDependents: factDependents, scopeDependents: scopeDependents}

fn addAffectedTask(affected: [int], taskIndex: int) -> [int]:
    if containsInt(affected, taskIndex):
        return affected
    return [...affected, taskIndex]

fn schedulerInvalidateByChangedKeys(sched: Scheduler, changedKeys: [FactKey]) -> Scheduler:
    affected: [int], mut = []
    for key in changedKeys:
        for entry in sched.factDependents:
            if factKeyEquals(entry.key, key):
                affected = addAffectedTask(affected, entry.taskIndex)
        for entry in sched.scopeDependents:
            if entry.family == key.family && factScopeMatches(entry.scope, key.scope):
                affected = addAffectedTask(affected, entry.taskIndex)
        for entry in sched.requirementDependents:
            if requirementMatchesKey(entry.requirement, key):
                affected = addAffectedTask(affected, entry.taskIndex)
        for entry in sched.gateDependents:
            if factKeyEquals(entry.key, key):
                affected = addAffectedTask(affected, entry.taskIndex)
    tasks: [TaskRecord], mut = sched.tasks
    for taskIndex in affected:
        if taskIndex >= 0 && taskIndex < sequenceCount(tasks):
            if tasks[taskIndex].state == TaskState::Done:
                tasks = replaceItem(tasks, taskIndex, tasks[taskIndex]... { state: TaskState::Waiting })
    return sched... { tasks: tasks }

fn schedulerCreate(specs: [AnalysisSpec]) -> Scheduler:
    tasks: [TaskRecord], mut = []
    for spec in specs:
        tasks = [...tasks, <spec: spec, state: TaskState::Waiting, reads: [], scopeReads: [], failure: none, iterations: 0, converged: false>]
    empty: Scheduler = <
        tasks: tasks
        facts: []
        scopeVersions: []
        revision: 0
        producers: []
        factDependents: []
        scopeDependents: []
        requirementDependents: []
        gateDependents: []
    >
    return schedulerRefreshed(schedulerDynamicIndexes(schedulerStaticIndexes(empty)))

fn schedulerNextReady(sched: Scheduler) -> int?:
    for index in 0..sequenceCount(sched.tasks):
        if sched.tasks[index].state == TaskState::Ready:
            return index
    return none

fn taskDependenciesChanged(sched: Scheduler, task: TaskRecord, changedKeys: [FactKey]) -> bool:
    for reference in task.reads:
        current := schedulerFact(sched, reference.key)
        match current:
            | none => return true
            | entry =>
                if entry.version != reference.version:
                    return true
    for scopeRead in task.scopeReads:
        if schedulerScopeVersion(sched, scopeRead.family, scopeRead.scope) != scopeRead.version:
            return true
    for requirement in task.spec.requirements:
        for key in changedKeys:
            if requirementMatchesKey(requirement, key):
                return true
    for gate in task.spec.gates:
        for key in changedKeys:
            if factKeyEquals(gate, key):
                return true
    return false

// A result is installed only when every fact and scope version it read is still
// the current one; otherwise the result is stale and is discarded.
fn reportSnapshotValid(sched: Scheduler, report: FactReport) -> bool:
    for reference in report.reads:
        current := schedulerFact(sched, reference.key)
        match current:
            | none => return false
            | entry =>
                if entry.version != reference.version:
                    return false
    for scopeRead in report.scopeReads:
        if schedulerScopeVersion(sched, scopeRead.family, scopeRead.scope) != scopeRead.version:
            return false
    return true

fn schedulerWithoutTaskOutputs(sched: Scheduler, taskIndex: int) -> Scheduler:
    removedKeys: [FactKey], mut = []
    facts: [FactEntry], mut = []
    for entry in sched.facts:
        if entry.producer == taskIndex:
            removedKeys = [...removedKeys, entry.key]
        else:
            facts = [...facts, entry]
    if sequenceCount(removedKeys) == 0:
        return sched
    versions: [ScopeVersion], mut = sched.scopeVersions
    for key in removedKeys:
        versions = scopeVersionBumped(versions, key.family, key.scope)
        versions = scopeVersionBumped(versions, key.family, <kind: ScopeKind::Any, id: 0>)
    updated := sched... { facts: facts, scopeVersions: versions, revision: sched.revision + 1 }
    invalidated := schedulerInvalidateByChangedKeys(updated, removedKeys)
    return schedulerRefreshed(schedulerDynamicIndexes(invalidated))

// Cancelling a task retracts its outputs, invalidates its dependents and leaves
// no success conclusion for that task.
fn schedulerCancel(sched: Scheduler, taskIndex: int) -> Scheduler:
    dropped := schedulerWithoutTaskOutputs(sched, taskIndex)
    tasks: [TaskRecord], mut = dropped.tasks
    cancelled: TaskRecord = dropped.tasks[taskIndex]... {
        state: TaskState::Cancelled
        failure: none
    }
    tasks = replaceItem(tasks, taskIndex, cancelled)
    return schedulerRefreshed(dropped... { tasks: tasks })

// An execution may only assert facts in the scopes its declared productions
// cover; a write outside them is an analysis bug, not a fact to install.
fn reportWithinProductions(spec: AnalysisSpec, report: FactReport) -> bool:
    for write in report.writes:
        covered := false
        for production in spec.productions:
            if productionCovers(production, write.key.family, write.key.scope):
                covered = true
        if covered == false:
            return false
    return true

fn schedulerReport(sched: Scheduler, taskIndex: int, report: FactReport) -> Scheduler:
    task := sched.tasks[taskIndex]
    if reportSnapshotValid(sched, report) == false:
        tasks: [TaskRecord], mut = sched.tasks
        tasks = replaceItem(tasks, taskIndex, task... { state: TaskState::Waiting })
        return schedulerRefreshed(sched... { tasks: tasks })
    if reportWithinProductions(task.spec, report) == false:
        reason := task.spec.name + ": wrote a fact outside its declared productions"
        dropped := schedulerWithoutTaskOutputs(sched, taskIndex)
        tasks: [TaskRecord], mut = dropped.tasks
        failed: TaskRecord = task... {
            state: TaskState::Failed
            failure: reason
            reads: report.reads
            scopeReads: report.scopeReads
            iterations: report.iterations
            converged: report.converged
        }
        tasks = replaceItem(tasks, taskIndex, failed)
        return schedulerRefreshed(dropped... { tasks: tasks })
    if report.converged == false || report.iterations > task.spec.maxIterations:
        reason := match report.converged:
            | false => task.spec.name + ": iteration did not converge after " + intStr(report.iterations) + " of " + intStr(task.spec.maxIterations) + " rounds"
            | true => task.spec.name + ": iteration limit exceeded: ran " + intStr(report.iterations) + " rounds (limit " + intStr(task.spec.maxIterations) + ")"
        dropped := schedulerWithoutTaskOutputs(sched, taskIndex)
        tasks: [TaskRecord], mut = dropped.tasks
        failed: TaskRecord = task... {
            state: TaskState::Failed
            failure: reason
            reads: report.reads
            scopeReads: report.scopeReads
            iterations: report.iterations
            converged: report.converged
        }
        tasks = replaceItem(tasks, taskIndex, failed)
        return schedulerRefreshed(dropped... { tasks: tasks })
    oldKeys: [FactKey], mut = []
    for entry in sched.facts:
        if entry.producer == taskIndex:
            oldKeys = [...oldKeys, entry.key]
    facts: [FactEntry], mut = sched.facts
    changedKeys: [FactKey], mut = []
    for write in report.writes:
        existing := factIndexOf(facts, write.key)
        match existing:
            | none =>
                facts = [...facts, <
                    key: write.key
                    version: 1
                    completeness: write.completeness
                    producer: taskIndex
                    derivation: report.reads
                    valueKey: write.valueKey
                    value: write.value
                >]
                changedKeys = [...changedKeys, write.key]
            | index =>
                entry := facts[index]
                version := entry.version
                completeness := entry.completeness
                versionChanged := write.changed
                if write.valueKey != "" || entry.valueKey != "":
                    versionChanged = write.valueKey != entry.valueKey
                if write.completeness != entry.completeness:
                    versionChanged = true
                if versionChanged:
                    version = entry.version + 1
                    completeness = write.completeness
                    changedKeys = [...changedKeys, write.key]
                updatedEntry: FactEntry = <
                    key: entry.key
                    version: version
                    completeness: completeness
                    producer: taskIndex
                    derivation: report.reads
                    valueKey: write.valueKey
                    value: write.value
                >
                facts = replaceItem(facts, index, updatedEntry)
    for oldKey in oldKeys:
        stillPresent := false
        for write in report.writes:
            if factKeyEquals(oldKey, write.key):
                stillPresent = true
        if stillPresent == false:
            facts = factsWithoutKey(facts, oldKey)
            changedKeys = [...changedKeys, oldKey]
    versions: [ScopeVersion], mut = sched.scopeVersions
    for key in changedKeys:
        versions = scopeVersionBumped(versions, key.family, key.scope)
        versions = scopeVersionBumped(versions, key.family, <kind: ScopeKind::Any, id: 0>)
    tasks: [TaskRecord], mut = sched.tasks
    finished: TaskRecord = task... {
        state: TaskState::Done
        reads: report.reads
        scopeReads: report.scopeReads
        iterations: report.iterations
        converged: report.converged
    }
    tasks = replaceItem(tasks, taskIndex, finished)
    updated := sched... { tasks: tasks, facts: facts, scopeVersions: versions, revision: sched.revision + 1 }
    invalidated := schedulerInvalidateByChangedKeys(updated, changedKeys)
    return schedulerRefreshed(schedulerDynamicIndexes(invalidated))

// The deterministic result when no task can run but unfinished tasks remain:
// either some task waits on facts that no run can produce, or the remaining
// work is stuck. An empty result means either all tasks are done or some task
// is runnable.
fn schedulerStuck(sched: Scheduler) -> [string]:
    messages: [string], mut = []
    for task in sched.tasks:
        if task.state == TaskState::Failed:
            reason := match task.failure:
                | none => task.spec.name + ": failed"
                | found => found
            messages = [...messages, reason]
        if task.state == TaskState::Cancelled:
            messages = [...messages, task.spec.name + ": cancelled"]
        if task.state == TaskState::Unsatisfiable:
            reason := match task.failure:
                | none => task.spec.name + ": unsatisfiable"
                | found => found
            messages = [...messages, reason]
    ready := schedulerNextReady(sched)
    match ready:
        | none => none
        | found =>
            return []
    unfinished := false
    for task in sched.tasks:
        if task.state == TaskState::Waiting:
            unfinished = true
            messages = [...messages, task.spec.name + ": waiting for required facts"]
        else if task.state != TaskState::Done && task.state != TaskState::Failed && task.state != TaskState::Cancelled && task.state != TaskState::Unsatisfiable:
            unfinished = true
    if sequenceCount(messages) == 0 && unfinished:
        messages = [...messages, "no task is runnable and work remains"]
    return messages

// ── selftest ──

fn fsScope(kind: ScopeKind, id: int) -> FactScope:
    return <kind: kind, id: id>

fn fsKey(family: FactFamily, kind: ScopeKind, id: int) -> FactKey:
    return <family: family, scope: fsScope(kind, id)>

fn fsRequirement(family: FactFamily, kind: ScopeKind, id: int, needComplete: bool) -> FactRequirement:
    return <family: family, scope: fsScope(kind, id), needComplete: needComplete>

fn fsProduction(family: FactFamily, kind: ScopeKind, id: int) -> FactProduction:
    return <family: family, scope: fsScope(kind, id)>

fn fsWrite(key: FactKey, completeness: FactCompleteness, changed: bool) -> FactWrite:
    return <key: key, completeness: completeness, changed: changed, valueKey: "", value: FactValue::NoValue>

fn fsWriteKeyed(key: FactKey, completeness: FactCompleteness, valueKey: string) -> FactWrite:
    return <key: key, completeness: completeness, changed: true, valueKey: valueKey, value: FactValue::NoValue>

fn runFactSchedulerSelftest() -> ExitStatus:
    failures := factSchedulerSelftestFailures()
    if sequenceCount(failures) == 0:
        writeOut("fact scheduler: ok\n")
        return ExitStatus::Success
    for failure in failures:
        writeErr("fact scheduler: " + failure + "\n")
    return ExitStatus::Failure

fn factSchedulerSelftestFailures() -> [string]:
    failures: [string], mut = []

    // Validation: a requirement without any producer is reported.
    missingSpecs: [AnalysisSpec] = [
        <name: "A", requirements: [], productions: [fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "B", requirements: [fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)], productions: [], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    if sequenceCount(schedulerValidate(missingSpecs)) == 0:
        failures = [...failures, "missing producer not reported"]

    // Validation: an analysis dependency cycle is reported.
    cycleSpecs: [AnalysisSpec] = [
        <name: "A", requirements: [fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true)], productions: [fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "B", requirements: [fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true)], productions: [fsProduction(FactFamily::Binding, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    if sequenceCount(schedulerValidate(cycleSpecs)) == 0:
        failures = [...failures, "analysis cycle not reported"]

    // Basic run: A produces a fact, B waits for it, B then runs.
    basicSpecs: [AnalysisSpec] = [
        <name: "A", requirements: [], productions: [fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "B", requirements: [fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true)], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    syntaxKey := fsKey(FactFamily::Syntax, ScopeKind::Closure, 0)
    typeKey := fsKey(FactFamily::Type, ScopeKind::Closure, 0)
    sched: Scheduler, mut = schedulerCreate(basicSpecs)
    first := schedulerNextReady(sched)
    if first == none:
        failures = [...failures, "initial task not ready"]
    firstReport: FactReport = <
        writes: [fsWrite(syntaxKey, FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    sched = schedulerReport(sched, 0, firstReport)
    second := schedulerNextReady(sched)
    if second == none:
        failures = [...failures, "dependent task not ready after producer ran"]
    secondReport: FactReport = <
        writes: [fsWrite(typeKey, FactCompleteness::Complete, true)]
        reads: [<key: syntaxKey, version: 1>]
        scopeReads: []
        converged: true
        iterations: 1
    >
    sched = schedulerReport(sched, 1, secondReport)
    if sequenceCount(schedulerStuck(sched)) != 0:
        failures = [...failures, "finished scheduler reported stuck"]

    // Unchanged output: no version bump, dependent stays done.
    unchangedReport: FactReport = <
        writes: [fsWrite(syntaxKey, FactCompleteness::Complete, false)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    sched = schedulerReport(sched, 0, unchangedReport)
    syntaxEntry: FactEntry?, mut = schedulerFact(sched, syntaxKey)
    match syntaxEntry:
        | none => failures = [...failures, "syntax fact disappeared"]
        | entry =>
            if entry.version != 1:
                failures = [...failures, "unchanged output bumped the version"]
    if sched.tasks[1].state != TaskState::Done:
        failures = [...failures, "dependent invalidated by unchanged output"]

    // Changed output: version bump, dependent invalidated and ready again.
    changedReport: FactReport = <
        writes: [fsWrite(syntaxKey, FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    sched = schedulerReport(sched, 0, changedReport)
    syntaxEntry = schedulerFact(sched, syntaxKey)
    match syntaxEntry:
        | none => failures = [...failures, "syntax fact disappeared on change"]
        | entry =>
            if entry.version != 2:
                failures = [...failures, "changed output did not bump the version"]
    if sched.tasks[1].state == TaskState::Done:
        failures = [...failures, "dependent not invalidated by changed output"]

    // A result read against an old version is discarded.
    staleReport: FactReport = <
        writes: [fsWrite(typeKey, FactCompleteness::Complete, true)]
        reads: [<key: syntaxKey, version: 1>]
        scopeReads: []
        converged: true
        iterations: 1
    >
    sched = schedulerReport(sched, 1, staleReport)
    staleEntry := schedulerFact(sched, typeKey)
    match staleEntry:
        | none => failures = [...failures, "type fact lost"]
        | entry =>
            if entry.version != 1:
                failures = [...failures, "stale result was installed"]
    if sched.tasks[1].state == TaskState::Done:
        failures = [...failures, "stale result marked the task done"]

    // Retraction: an output no longer written disappears, and its consumer waits.
    emptyReport: FactReport = <
        writes: []
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    sched = schedulerReport(sched, 0, emptyReport)
    if schedulerFact(sched, syntaxKey) != none:
        failures = [...failures, "retracted fact still present"]
    if sched.tasks[1].state == TaskState::Done:
        failures = [...failures, "dependent not invalidated by retraction"]

    // Gate: a task waits for a completeness fact produced by another analysis.
    gateKey := fsKey(FactFamily::Complete, ScopeKind::Named, 7)
    gateSpecs: [AnalysisSpec] = [
        <name: "G", requirements: [], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [gateKey], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "P", requirements: [], productions: [fsProduction(FactFamily::Complete, ScopeKind::Named, 7)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    gateSched: Scheduler, mut = schedulerCreate(gateSpecs)
    if gateSched.tasks[0].state != TaskState::Waiting:
        failures = [...failures, "gate task ran before its gate fact"]
    gateReport: FactReport = <
        writes: [fsWrite(gateKey, FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    gateSched = schedulerReport(gateSched, 1, gateReport)
    if gateSched.tasks[0].state != TaskState::Ready:
        failures = [...failures, "gate task not released after gate fact"]

    // Negative dependency: a scope read is invalidated when that scope changes.
    scopeSpecs: [AnalysisSpec] = [
        <name: "N", requirements: [], productions: [fsProduction(FactFamily::Property, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "P", requirements: [], productions: [fsProduction(FactFamily::Syntax, ScopeKind::Unit, 5)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    scopeSched: Scheduler, mut = schedulerCreate(scopeSpecs)
    negativeReport: FactReport = <
        writes: [fsWrite(fsKey(FactFamily::Property, ScopeKind::Closure, 0), FactCompleteness::Complete, true)]
        reads: []
        scopeReads: [<family: FactFamily::Syntax, scope: fsScope(ScopeKind::Unit, 5), version: 0>]
        converged: true
        iterations: 1
    >
    scopeSched = schedulerReport(scopeSched, 0, negativeReport)
    if sequenceCount(scopeSched.scopeDependents) != 1:
        failures = [...failures, "scope dependency index not built"]
    scopeReport: FactReport = <
        writes: [fsWrite(fsKey(FactFamily::Syntax, ScopeKind::Unit, 5), FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    scopeSched = schedulerReport(scopeSched, 1, scopeReport)
    if scopeSched.tasks[0].state == TaskState::Done:
        failures = [...failures, "negative scope dependency not invalidated"]

    // Convergence failure: a coupled task that reports non-convergence fails with
    // a diagnostic and its outputs are not retained.
    unitSpecs: [AnalysisSpec] = [
        <name: "U", requirements: [], productions: [fsProduction(FactFamily::Graph, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 2, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "D", requirements: [fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true)], productions: [], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    unitSched: Scheduler, mut = schedulerCreate(unitSpecs)
    unitReport: FactReport = <
        writes: [fsWrite(fsKey(FactFamily::Graph, ScopeKind::Closure, 0), FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: false
        iterations: 2
    >
    unitSched = schedulerReport(unitSched, 0, unitReport)
    if unitSched.tasks[0].state != TaskState::Failed:
        failures = [...failures, "non-converged coupled task was not failed"]
    if schedulerFact(unitSched, fsKey(FactFamily::Graph, ScopeKind::Closure, 0)) != none:
        failures = [...failures, "failed coupled task retained its outputs"]
    if unitSched.tasks[1].state != TaskState::Unsatisfiable:
        failures = [...failures, "dependent of failed task not unsatisfiable"]
    if sequenceCount(schedulerStuck(unitSched)) == 0:
        failures = [...failures, "failed task produced no diagnostic"]
    if unitSched.tasks[0].iterations != 2 || unitSched.tasks[0].converged:
        failures = [...failures, "failed coupled task lost its report evidence"]
    match unitSched.tasks[0].failure:
        | none => failures = [...failures, "failed coupled task has no failure reason"]
        | reason =>
            if strcmp(reason, "U: iteration did not converge after 2 of 2 rounds") != 0:
                failures = [...failures, "coupled failure reason does not name the iteration counts"]

    // Coupled-unit membership: a member requirement is covered by the unit's
    // declared input; an undeclared member input is reported.
    memberSpec: AnalysisSpec = <
        name: "M"
        requirements: [fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true)]
        productions: [fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)]
        gates: []
        members: []
        maxIterations: 1
        invalidation: []
        determinism: AnalysisDeterminism::Deterministic
    >
    goodUnit: AnalysisSpec = <
        name: "U"
        requirements: [fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true)]
        productions: [fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)]
        gates: []
        members: [memberSpec]
        maxIterations: 4
        invalidation: []
        determinism: AnalysisDeterminism::Deterministic
    >
    bindingProducer: AnalysisSpec = <
        name: "E"
        requirements: []
        productions: [fsProduction(FactFamily::Binding, ScopeKind::Closure, 0)]
        gates: []
        members: []
        maxIterations: 1
        invalidation: []
        determinism: AnalysisDeterminism::Deterministic
    >
    unitSpecsCheck: [AnalysisSpec] = [goodUnit, bindingProducer]
    if sequenceCount(schedulerValidate(unitSpecsCheck)) != 0:
        failures = [...failures, "valid coupled unit rejected"]
    badMember: AnalysisSpec = <
        name: "M"
        requirements: [fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)]
        productions: []
        gates: []
        members: []
        maxIterations: 1
        invalidation: []
        determinism: AnalysisDeterminism::Deterministic
    >
    badUnit: AnalysisSpec = <
        name: "U"
        requirements: []
        productions: []
        gates: []
        members: [badMember]
        maxIterations: 4
        invalidation: []
        determinism: AnalysisDeterminism::Deterministic
    >
    if sequenceCount(schedulerValidate([badUnit])) == 0:
        failures = [...failures, "undeclared member input not reported"]

    // Cancellation: outputs are retracted and the dependent waits.
    cancelSpecs: [AnalysisSpec] = [
        <name: "A", requirements: [], productions: [fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "B", requirements: [fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true)], productions: [], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    cancelSched: Scheduler, mut = schedulerCreate(cancelSpecs)
    cancelReport: FactReport = <
        writes: [fsWrite(syntaxKey, FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    cancelSched = schedulerReport(cancelSched, 0, cancelReport)
    cancelSched = schedulerCancel(cancelSched, 0)
    if cancelSched.tasks[0].state != TaskState::Cancelled:
        failures = [...failures, "cancelled task not marked cancelled"]
    if schedulerFact(cancelSched, syntaxKey) != none:
        failures = [...failures, "cancelled task retained its outputs"]
    if cancelSched.tasks[1].state != TaskState::Unsatisfiable:
        failures = [...failures, "dependent of cancelled task not unsatisfiable"]
    if sequenceCount(schedulerStuck(cancelSched)) == 0:
        failures = [...failures, "cancelled task produced no diagnostic"]

    // Declared output scope: a write outside the task's productions fails the
    // task and is not installed.
    undeclaredSpecs: [AnalysisSpec] = [
        <name: "U", requirements: [], productions: [], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    undeclaredSched: Scheduler, mut = schedulerCreate(undeclaredSpecs)
    undeclaredReport: FactReport = <
        writes: [fsWrite(fsKey(FactFamily::Type, ScopeKind::Closure, 0), FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    undeclaredSched = schedulerReport(undeclaredSched, 0, undeclaredReport)
    if undeclaredSched.tasks[0].state != TaskState::Failed:
        failures = [...failures, "undeclared output did not fail the task"]
    if schedulerFact(undeclaredSched, fsKey(FactFamily::Type, ScopeKind::Closure, 0)) != none:
        failures = [...failures, "undeclared output was installed"]
    if sequenceCount(schedulerStuck(undeclaredSched)) == 0:
        failures = [...failures, "undeclared output produced no diagnostic"]

    // Overlapping output scopes are rejected at registration.
    overlapSpecs: [AnalysisSpec] = [
        <name: "O1", requirements: [], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "O2", requirements: [], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    if sequenceCount(schedulerValidate(overlapSpecs)) == 0:
        failures = [...failures, "overlapping productions not reported"]

    // Value-key versioning: the same value does not bump even if the producer
    // says changed; a different value does.
    keyedSpecs: [AnalysisSpec] = [
        <name: "V", requirements: [], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    keyedSched: Scheduler, mut = schedulerCreate(keyedSpecs)
    keyedKey := fsKey(FactFamily::Type, ScopeKind::Closure, 0)
    firstKeyed: FactReport = <
        writes: [fsWriteKeyed(keyedKey, FactCompleteness::Complete, "one")]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    keyedSched = schedulerReport(keyedSched, 0, firstKeyed)
    sameValueReport: FactReport = <
        writes: [fsWriteKeyed(keyedKey, FactCompleteness::Complete, "one")]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    keyedSched = schedulerReport(keyedSched, 0, sameValueReport)
    keyedEntry := schedulerFact(keyedSched, keyedKey)
    match keyedEntry:
        | none => failures = [...failures, "value-keyed fact missing"]
        | entry =>
            if entry.version != 1:
                failures = [...failures, "same value key bumped the fact version"]
    changedValueReport: FactReport = <
        writes: [fsWriteKeyed(keyedKey, FactCompleteness::Complete, "two")]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    keyedSched = schedulerReport(keyedSched, 0, changedValueReport)
    keyedEntry = schedulerFact(keyedSched, keyedKey)
    match keyedEntry:
        | none => failures = [...failures, "value-keyed fact disappeared"]
        | entry =>
            if entry.version != 2:
                failures = [...failures, "changed value key did not bump the fact version"]

    // Coupled units: an acyclic member graph completes in dependency order with
    // one value-stable pass, while a member cycle needs fixpoint iteration.
    acyclicMemberA: AnalysisSpec = <name: "A", requirements: [], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    acyclicMemberB: AnalysisSpec = <name: "B", requirements: [fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)], productions: [fsProduction(FactFamily::Graph, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    if memberGraphHasCycle([acyclicMemberA, acyclicMemberB]):
        failures = [...failures, "acyclic coupled members reported as cyclic"]
    cyclicMemberA: AnalysisSpec = <name: "C1", requirements: [fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true)], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    cyclicMemberB: AnalysisSpec = <name: "C2", requirements: [fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)], productions: [fsProduction(FactFamily::Graph, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    if memberGraphHasCycle([cyclicMemberA, cyclicMemberB]) == false:
        failures = [...failures, "cyclic coupled members not detected"]

    // Dependency index: static producers/requirements are indexed and runtime
    // reads populate the dynamic dependents index.
    indexSpecs: [AnalysisSpec] = [
        <name: "I1", requirements: [], productions: [fsProduction(FactFamily::Type, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "I2", requirements: [fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)], productions: [], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]
    indexSched: Scheduler, mut = schedulerCreate(indexSpecs)
    if sequenceCount(indexSched.producers) != 1:
        failures = [...failures, "producer index not built"]
    if sequenceCount(indexSched.requirementDependents) != 1:
        failures = [...failures, "requirement dependent index not built"]
    indexWriteReport: FactReport = <
        writes: [fsWrite(fsKey(FactFamily::Type, ScopeKind::Closure, 0), FactCompleteness::Complete, true)]
        reads: []
        scopeReads: []
        converged: true
        iterations: 1
    >
    indexSched = schedulerReport(indexSched, 0, indexWriteReport)
    typeReference: FactRef = <key: fsKey(FactFamily::Type, ScopeKind::Closure, 0), version: 1>
    indexReadReport: FactReport = <
        writes: []
        reads: [typeReference]
        scopeReads: []
        converged: true
        iterations: 1
    >
    indexSched = schedulerReport(indexSched, 1, indexReadReport)
    if sequenceCount(indexSched.factDependents) != 1:
        failures = [...failures, "fact dependent index not built"]
    invalidationSpecs: [AnalysisSpec] = [
        <name: "V1", requirements: [], productions: [fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "V2", requirements: [], productions: [], gates: [], members: [], maxIterations: 1, invalidation: [fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true)], determinism: AnalysisDeterminism::Deterministic>
    ]
    invalidationSched := schedulerCreate(invalidationSpecs)
    if sequenceCount(invalidationSched.requirementDependents) != 1:
        failures = [...failures, "invalidation declaration was not indexed"]
    missingInvalidationSpecs: [AnalysisSpec] = [
        <name: "V3", requirements: [], productions: [], gates: [], members: [], maxIterations: 1, invalidation: [fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true)], determinism: AnalysisDeterminism::Deterministic>
    ]
    if sequenceCount(schedulerValidate(missingInvalidationSpecs)) == 0:
        failures = [...failures, "dangling invalidation requirement not reported"]

    return failures
