// === factValues.cr ===
// Canonical value definitions for derived facts. The scheduler's version rule
// compares these values; a kind without a definition still reports `changed`.

fn factOptionalText(value: int?) -> string:
    return match value:
        | none => "n"
        | some => intStr(some)

fn factPositionText(position: Position) -> string:
    return intStr(position.file) + ":" + intStr(position.line) + ":" + intStr(position.column)

fn factSpanText(span: Span) -> string:
    return factPositionText(span.start) + "-" + factPositionText(span.end)

fn attestationComponentStateFactText(state: AttestationComponentState) -> string:
    return match state:
        | AttestationComponentState::Present => "present;"
        | AttestationComponentState::Missing => "missing;"

fn verificationFactsValueKey(facts: VerificationFacts) -> string:
    text: string, mut = "VF1|"
    if facts.mappingReceiptVerified:
        text = text + "mapping:1;"
    else:
        text = text + "mapping:0;"
    if facts.encodingRoundTrip:
        text = text + "roundtrip:1;"
    else:
        text = text + "roundtrip:0;"
    text = text + intStr(sequenceCount(facts.problems)) + "|"
    for problem in facts.problems:
        text = appendIdentityText(text, problem)
    return contentDigest(text)

fn joinFactPieces(parts: [string], start: int, end: int) -> string:
    if start >= end:
        return ""
    if end - start == 1:
        return parts[start]
    middle := (start + end) / 2
    return joinFactPieces(parts, start, middle) + joinFactPieces(parts, middle, end)

fn verificationObligationsValueKey(obligations: VerificationObligations) -> string:
    // Keep each obligation as one small chunk and join the chunks with a
    // balanced tree. Appending every field to one growing string copies the
    // accumulated prefix per fact and makes large obligation sets quadratic.
    parts: [string], mut = ["OV1|" + intStr(sequenceCount(obligations.obligations)) + "|"]
    for obligation in obligations.obligations:
        text: string, mut = intStr(obligation.kind) + ":" + intStr(obligation.origin) + ":" + intStr(obligation.scope) + ":" + intStr(obligation.nodeIndex)
        text = text + ":" + intStr(obligation.sourceStart) + ":" + intStr(obligation.sourceEnd)
        text = text + ":" + intStr(obligation.startLine) + ":" + intStr(obligation.startColumn) + ":" + intStr(obligation.endLine) + ":" + intStr(obligation.endColumn) + "|"
        text = appendIdentityText(text, obligation.text)
        text = appendIdentityText(text, obligation.reason)
        text = appendIdentityText(text, obligation.generator)
        text = appendIdentityText(text, obligation.sourcePath)
        text = appendIdentityText(text, obligation.sourceDigest)
        parts = [...parts, text]
    return contentDigest(joinFactPieces(parts, 0, sequenceCount(parts)))

fn constraintFactsValueKey(facts: ConstraintFacts) -> string:
    text: string, mut = "CF1|" + intStr(sequenceCount(facts.constraints)) + "|"
    for fact in facts.constraints:
        condition := match fact.conditionVariable:
            | none => -1
            | found => found
        functionIndex := match fact.functionIndex:
            | none => -1
            | found => found
        spanFile: int, mut = -1
        spanStartLine: int, mut = 0
        spanStartCol: int, mut = 0
        spanEndLine: int, mut = 0
        spanEndCol: int, mut = 0
        match fact.sourceSpan:
            | none => next
            | found =>
                spanFile = found.start.file
                spanStartLine = found.start.line
                spanStartCol = found.start.column
                spanEndLine = found.end.line
                spanEndCol = found.end.column
        text = text + intStr(fact.nodeIndex) + ":" + intStr(fact.kind) + ":" + intStr(condition) + ":" + intStr(functionIndex)
        text = text + ":" + intStr(spanFile) + ":" + intStr(spanStartLine) + ":" + intStr(spanStartCol) + ":" + intStr(spanEndLine) + ":" + intStr(spanEndCol) + ";"
    return contentDigest(text)

fn attestationStatusName(status: AttestationStatus) -> string:
    return match status:
        | AttestationStatus::Incomplete => "incomplete"
        | AttestationStatus::ComponentsVerified => "components-verified"
        | AttestationStatus::TranslationValidated => "translation-validated"
        | AttestationStatus::FullyVerified => "fully-verified"

fn artifactAttestationValueKey(attestation: ArtifactAttestation) -> string:
    text: string, mut = "AA2|"
    text = appendIdentityText(text, attestation.compilerIdentity)
    text = appendIdentityText(text, attestation.sourceClosureKey)
    text = appendIdentityText(text, attestation.targetKey)
    text = appendIdentityText(text, attestation.mappingPlanKey)
    text = appendIdentityText(text, attestation.mappingReceiptKey)
    text = appendIdentityText(text, attestation.encodingKey)
    text = appendIdentityText(text, attestation.ccrDigest)
    if attestation.complete:
        text = text + "1:"
    else:
        text = text + "0:"
    if attestation.verified:
        text = text + "1:"
    else:
        text = text + "0:"
    text = appendIdentityText(text, attestationStatusName(attestation.status))
    text = text + intStr(sequenceCount(attestation.components)) + ":"
    for component in attestation.components:
        text = text + attestationComponentStateFactText(component.state)
        text = appendIdentityText(text, component.name)
        text = appendIdentityText(text, component.identity)
    text = text + intStr(sequenceCount(attestation.problems)) + ":"
    for problem in attestation.problems:
        text = appendIdentityText(text, problem)
    return contentDigest(text)

fn domainConstraintKindFactText(kind: DomainConstraintKind) -> string:
    return match kind:
        | DomainConstraintKind::Prefer => "prefer;"
        | DomainConstraintKind::Avoid => "avoid;"
        | DomainConstraintKind::Require => "require;"
        | DomainConstraintKind::Forbid => "forbid;"

fn dependencyStructureFactText(value: DependencyStructure) -> string:
    return match value:
        | DependencyStructure::Dag => "dag"
        | DependencyStructure::Cyclic => "cyclic"
        | DependencyStructure::Unknown => "unknown"

fn loopSemanticsFactText(value: LoopSemantics) -> string:
    return match value:
        | LoopSemantics::Iter => "iter"
        | LoopSemantics::Fixpt => "fixpt"
        | LoopSemantics::Unknown => "unknown"
        | LoopSemantics::NotApplicable => "n/a"

fn relationFormFactText(value: RelationForm) -> string:
    return match value:
        | RelationForm::Mutual => "mutual"
        | RelationForm::Nonmutual => "nonmutual"
        | RelationForm::Unknown => "unknown"
        | RelationForm::NotApplicable => "n/a"

fn profileKnowledgeFactText(value: ProfileKnowledge) -> string:
    return match value:
        | ProfileKnowledge::Full => "full"
        | ProfileKnowledge::Partial => "partial"
        | ProfileKnowledge::Unknown => "unknown"

fn dependencyReasonFactText(value: DependencyReason) -> string:
    return match value:
        | DependencyReason::Acyclic => "acyclic"
        | DependencyReason::Cycle => "cycle"
        | DependencyReason::Invalid => "invalid"

fn loopReasonFactText(value: LoopReason) -> string:
    return match value:
        | LoopReason::NoCycle => "no-cycle"
        | LoopReason::Progress => "progress"
        | LoopReason::NoProgress => "no-progress"
        | LoopReason::NotOwned => "not-owned"
        | LoopReason::Invalid => "invalid"
        | LoopReason::FixptProof => "fixpt-proof"

fn relationReasonFactText(value: RelationReason) -> string:
    return match value:
        | RelationReason::NoDependency => "no-dependency"
        | RelationReason::OneWay => "one-way"
        | RelationReason::StateFeedback => "state-feedback"
        | RelationReason::MutualCandidate => "mutual-candidate"
        | RelationReason::Invalid => "invalid"
        | RelationReason::MutualProof => "mutual-proof"

fn graphFactsValueKey(facts: GraphFacts) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "GF3|")
    state = factDigestText(state, intStr(sequenceCount(facts.graphCallEdges)) + "|")
    for edge in facts.graphCallEdges:
        dynamicText := match edge.dynamic:
            | true => "t"
            | false => "f"
        line := intStr(edge.caller) + ":" + factOptionalText(edge.callee) + ":" + factOptionalText(edge.methodName) + ":" + dynamicText + ":" + factOptionalText(edge.node) + ";"
        state = factDigestText(state, line)
    state = factDigestText(state, intStr(sequenceCount(facts.taskValues)) + "|")
    for task in facts.taskValues:
        state = factDigestText(state, intStr(task.taskVariable) + ":" + intStr(task.spawnNode) + ";")
    state = factDigestText(state, intStr(sequenceCount(facts.functionDomains)) + "|")
    for constraint in facts.functionDomains:
        line := intStr(constraint.functionIndex) + ":" + domainConstraintKindFactText(constraint.kind) + intStr(strlen(constraint.domain)) + ":" + constraint.domain
        state = factDigestText(state, line)
    state = factDigestText(state, intStr(sequenceCount(facts.regionProfiles)) + "|")
    for profile in facts.regionProfiles:
        line := intStr(profile.region) + ":" + factOptionalText(profile.ownerFunction) + ":" + hdfgSubgraphKindText(profile.regionKind)
        line = line + ":" + intStr(profile.nodeStart) + ":" + intStr(profile.nodeEnd) + ":" + factOptionalText(profile.parent)
        line = line + ":" + dependencyStructureFactText(profile.dependency)
        line = line + ":" + loopSemanticsFactText(profile.loopSemantics)
        line = line + ":" + relationFormFactText(profile.relationForm)
        line = line + ":" + profileKnowledgeFactText(profile.knowledge)
        line = line + ":" + dependencyReasonFactText(profile.dependencyReason)
        line = line + ":" + loopReasonFactText(profile.loopReason)
        line = line + ":" + relationReasonFactText(profile.relationReason)
        line = line + ":" + intStr(profile.dataEdges) + ":" + intStr(profile.stateEdges) + ":" + intStr(profile.controlEdges)
        line = line + ":" + intStr(profile.stores) + ":" + intStr(profile.feedbackVariables) + ":" + intStr(profile.mutualCandidates)
        line = line + ":" + intStr(profile.controlBackEdges) + ";"
        state = factDigestText(state, line)
    return factDigestKey(state)

fn existenceIdentityFactText(identity: ExistenceIdentity) -> string:
    return match identity:
        | ExistenceIdentity::Variable(<variable: variable>) => "v" + intStr(variable)
        | ExistenceIdentity::ConstantNode(<node: node>) => "c" + intStr(node)
        | ExistenceIdentity::ExpressionNode(<node: node>) => "e" + intStr(node)

fn existenceRecipeFactText(recipe: ExistenceRecipe) -> string:
    return match recipe:
        | ExistenceRecipe::Recomputable => "recomputable"
        | ExistenceRecipe::Unrecomputable => "unrecomputable"

fn existenceAuthorityFactText(authority: ExistenceAuthority) -> string:
    return match authority:
        | ExistenceAuthority::Single => "single"
        | ExistenceAuthority::SharedReadonly => "shared-readonly"
        | ExistenceAuthority::Unresolved => "unresolved"

fn existenceLocationFactText(location: ExistenceLocation) -> string:
    return match location:
        | ExistenceLocation::Unassigned => "unassigned"
        | ExistenceLocation::Frame => "frame"
        | ExistenceLocation::RegisterClass => "register-class"
        | ExistenceLocation::SharedCell => "shared-cell"
        | ExistenceLocation::DeviceEndpoint => "device-endpoint"
        | ExistenceLocation::ExternalEndpoint => "external-endpoint"

fn existencePersistenceFactText(persistence: ExistencePersistence) -> string:
    return match persistence:
        | ExistencePersistence::Free => "free"
        | ExistencePersistence::TransferRequired => "transfer-required"
        | ExistencePersistence::ExternallyOwned => "externally-owned"

fn existenceReplicabilityFactText(replicability: ExistenceReplicability) -> string:
    return match replicability:
        | ExistenceReplicability::Free => "free"
        | ExistenceReplicability::ReadonlyShare => "readonly-share"
        | ExistenceReplicability::Forbidden => "forbidden"

// A streaming digest for facts whose canonical text would be too large to build
// by repeated string concatenation. It uses the same two polynomial bases as
// `contentDigest`; each piece is fed in a delimited, canonical order.
type FactDigestState = <
    first: int
    second: int
    length: int
>

fn factDigestSeed() -> FactDigestState:
    return <first: 1469598103, second: 1099511628, length: 0>

fn factDigestIntTerminated(state: FactDigestState, value: int, terminator: int) -> FactDigestState:
    modulus := 2305843009213693951
    first: int, mut = state.first
    second: int, mut = state.second
    length: int, mut = state.length
    text := intStr(value)
    for index in 0..strlen(text):
        byte := textByte(text, index)
        first = (first * 131 + byte) % modulus
        second = (second * 1000003 + byte) % modulus
        length += 1
    first = (first * 131 + terminator) % modulus
    second = (second * 1000003 + terminator) % modulus
    return <first: first, second: second, length: length + 1>

fn factDigestText(state: FactDigestState, text: string) -> FactDigestState:
    modulus := 2305843009213693951
    first: int, mut = state.first
    second: int, mut = state.second
    length: int, mut = state.length
    for index in 0..strlen(text):
        byte := textByte(text, index)
        first = (first * 131 + byte) % modulus
        second = (second * 1000003 + byte) % modulus
        length += 1
    return <first: first, second: second, length: length>

fn factDigestInt(state: FactDigestState, value: int) -> FactDigestState:
    return factDigestIntTerminated(state, value, 44)

fn factDigestOptional(state: FactDigestState, value: int?) -> FactDigestState:
    return match value:
        | none => factDigestText(state, "n;")
        | some => factDigestIntTerminated(state, some, 59)

fn factDigestKey(state: FactDigestState) -> string:
    return intStr(state.first) + "-" + intStr(state.second) + "-" + intStr(state.length)

fn existenceLatticeValueKey(lattice: ExistenceLattice) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "EL1|")
    state = factDigestInt(state, sequenceCount(lattice.entries))
    for entry in lattice.entries:
        state = factDigestOptional(state, entry.variable)
        state = factDigestInt(state, entry.version)
        state = factDigestOptional(state, entry.definition)
        state = factDigestInt(state, entry.liveStart)
        state = factDigestInt(state, entry.liveEnd)
        state = factDigestInt(state, entry.flags)
        state = factDigestText(state, existenceIdentityFactText(entry.identity))
        state = factDigestText(state, ";")
        state = factDigestText(state, existenceRecipeFactText(entry.recipe))
        state = factDigestText(state, ";")
        state = factDigestText(state, existenceAuthorityFactText(entry.authority))
        state = factDigestText(state, ";")
        state = factDigestText(state, existenceLocationFactText(entry.location))
        state = factDigestText(state, ";")
        state = factDigestOptional(state, entry.locationRef)
        state = factDigestText(state, existencePersistenceFactText(entry.persistence))
        state = factDigestText(state, ";")
        state = factDigestText(state, existenceReplicabilityFactText(entry.replicability))
        state = factDigestText(state, ";")
    return factDigestKey(state)

fn factDigestConstructorRef(state: FactDigestState, constructor: ConstructorRef) -> FactDigestState:
    rolling := state
    rolling = factDigestInt(rolling, constructor.declaration)
    rolling = factDigestInt(rolling, constructor.variant)
    return rolling

fn factDigestValueDomain(state: FactDigestState, domain: ValueDomain) -> FactDigestState:
    match domain:
        | ValueDomain::Finite(<values: values>) =>
            rolling := state
            rolling = factDigestText(rolling, "finite;")
            rolling = factDigestInt(rolling, sequenceCount(values))
            for value in values:
                rolling = factDigestInt(rolling, value)
            return rolling
        | ValueDomain::Enum(<variants: variants>) =>
            rolling := state
            rolling = factDigestText(rolling, "enum;")
            rolling = factDigestInt(rolling, sequenceCount(variants))
            for variant in variants:
                rolling = factDigestInt(rolling, variant.declaration)
                rolling = factDigestInt(rolling, variant.name)
                rolling = factDigestInt(rolling, sequenceCount(variant.payload))
                for payload in variant.payload:
                    rolling = factDigestValueDomain(rolling, payload)
            return rolling
        | ValueDomain::Base(<typeName: typeName>) =>
            rolling := state
            rolling = factDigestText(rolling, "base;")
            rolling = factDigestInt(rolling, typeName)
            return rolling
        | ValueDomain::Top => return factDigestText(state, "top;")
        | ValueDomain::All => return factDigestText(state, "all;")

fn factDigestEffectMember(state: FactDigestState, member: EffectMember) -> FactDigestState:
    rolling := state
    match member.constructor:
        | none => rolling = factDigestText(rolling, "member:none;")
        | some =>
            rolling = factDigestText(rolling, "member:")
            rolling = factDigestConstructorRef(rolling, some)
            rolling = factDigestText(rolling, ";")
    rolling = factDigestValueDomain(rolling, member.payload)
    return rolling

fn factDigestEffectRow(state: FactDigestState, row: EffectRow) -> FactDigestState:
    rolling := state
    rolling = factDigestText(rolling, "row;")
    rolling = factDigestInt(rolling, sequenceCount(row.members))
    for member in row.members:
        rolling = factDigestEffectMember(rolling, member)
    match row.tail:
        | RowTail::Closed => rolling = factDigestText(rolling, "closed;")
        | RowTail::Variable(<variable: variable>) =>
            rolling = factDigestText(rolling, "var;")
            rolling = factDigestInt(rolling, variable)
        | RowTail::Top => rolling = factDigestText(rolling, "top;")
    return rolling

fn factDigestRowConstraint(state: FactDigestState, constraint: RowConstraint) -> FactDigestState:
    match constraint:
        | RowConstraint::Lacks(<variable: variable, constructor: constructor>) =>
            rolling := state
            rolling = factDigestText(rolling, "lacks;")
            rolling = factDigestInt(rolling, variable)
            rolling = factDigestConstructorRef(rolling, constructor)
            return rolling
        | RowConstraint::LacksValue(<variable: variable, domain: domain>) =>
            rolling := state
            rolling = factDigestText(rolling, "lacks-value;")
            rolling = factDigestInt(rolling, variable)
            rolling = factDigestValueDomain(rolling, domain)
            return rolling

fn factDigestEffectScheme(state: FactDigestState, scheme: EffectScheme) -> FactDigestState:
    rolling := factDigestEffectRow(state, scheme.row)
    rolling = factDigestInt(rolling, sequenceCount(scheme.constraints))
    for constraint in scheme.constraints:
        rolling = factDigestRowConstraint(rolling, constraint)
    return rolling

fn propertyDomainStateText(value: PropertyDomainState) -> string:
    return match value:
        | PropertyDomainState::Unknown => "unknown;"
        | PropertyDomainState::Partial => "partial;"
        | PropertyDomainState::Typed => "typed;"

fn propertySatisfactionText(value: PropertySatisfaction) -> string:
    return match value:
        | PropertySatisfaction::Unknown => "unknown;"
        | PropertySatisfaction::Satisfied => "satisfied;"
        | PropertySatisfaction::Unsatisfied => "unsatisfied;"

fn propertyCardinalityText(value: PropertyCardinality) -> string:
    return match value:
        | PropertyCardinality::Unknown => "unknown;"
        | PropertyCardinality::Empty => "empty;"
        | PropertyCardinality::Unique => "unique;"
        | PropertyCardinality::Finite => "finite;"
        | PropertyCardinality::Infinite => "infinite;"

fn propertyOrderTopologyText(value: PropertyOrderTopology) -> string:
    return match value:
        | PropertyOrderTopology::Unknown => "unknown;"
        | PropertyOrderTopology::None => "none;"
        | PropertyOrderTopology::Partial => "partial;"
        | PropertyOrderTopology::Lattice => "lattice;"

fn propertyComputabilityText(value: PropertyComputability) -> string:
    return match value:
        | PropertyComputability::Unknown => "unknown;"
        | PropertyComputability::Computable => "computable;"
        | PropertyComputability::Uncomputable => "uncomputable;"
        | PropertyComputability::Undecidable => "undecidable;"

fn propertyMaterializabilityText(value: PropertyMaterializability) -> string:
    return match value:
        | PropertyMaterializability::Unknown => "unknown;"
        | PropertyMaterializability::Materializable => "materializable;"
        | PropertyMaterializability::NotMaterializable => "not-materializable;"

fn propertyDeterminismText(value: PropertyDeterminism) -> string:
    return match value:
        | PropertyDeterminism::Unknown => "unknown;"
        | PropertyDeterminism::Deterministic => "deterministic;"
        | PropertyDeterminism::Nondeterministic => "nondeterministic;"

fn propertyResourceBoundText(value: PropertyResourceBound) -> string:
    return match value:
        | PropertyResourceBound::Unknown => "unknown;"
        | PropertyResourceBound::Bounded => "bounded;"
        | PropertyResourceBound::Unbounded => "unbounded;"

fn propertyPointerKindText(value: PropertyPointerKind) -> string:
    return match value:
        | PropertyPointerKind::Unknown => "unknown;"
        | PropertyPointerKind::Reference => "reference;"
        | PropertyPointerKind::Pointer => "pointer;"
        | PropertyPointerKind::Slice => "slice;"

fn propertyAliasStateText(value: PropertyAliasState) -> string:
    return match value:
        | PropertyAliasState::Unknown => "unknown;"
        | PropertyAliasState::Disjoint => "disjoint;"
        | PropertyAliasState::MayAlias => "may-alias;"
        | PropertyAliasState::MustAlias => "must-alias;"

fn factDigestSolutionSpace(state: FactDigestState, space: SolutionSpaceFact) -> FactDigestState:
    rolling := factDigestInt(state, space.region)
    rolling = factDigestOptional(rolling, space.ownerFunction)
    rolling = factDigestText(rolling, hdfgSubgraphKindText(space.regionKind))
    rolling = factDigestInt(rolling, space.nodeStart)
    rolling = factDigestInt(rolling, space.nodeEnd)
    rolling = factDigestOptional(rolling, space.parent)
    rolling = factDigestText(rolling, space.sourceFingerprint)
    rolling = factDigestInt(rolling, space.unknownValueCount)
    rolling = factDigestText(rolling, propertyDomainStateText(space.typeDomain))
    rolling = factDigestInt(rolling, space.constraints)
    rolling = factDigestText(rolling, propertySatisfactionText(space.satisfaction))
    rolling = factDigestText(rolling, propertyCardinalityText(space.cardinality))
    rolling = factDigestText(rolling, propertyOrderTopologyText(space.orderTopology))
    rolling = factDigestText(rolling, propertyComputabilityText(space.computability))
    rolling = factDigestText(rolling, propertyMaterializabilityText(space.materializability))
    return rolling

fn propertyFactsValueKey(facts: PropertyFacts) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "PF4|")
    state = factDigestInt(state, sequenceCount(facts.functionEffects))
    for scheme in facts.functionEffects:
        state = factDigestEffectScheme(state, scheme)
    state = factDigestInt(state, sequenceCount(facts.graphFunctionEffects))
    for row in facts.graphFunctionEffects:
        state = factDigestEffectRow(state, row)
    state = factDigestInt(state, sequenceCount(facts.functionPurity))
    for pure in facts.functionPurity:
        flagText := match pure:
            | true => "1;"
            | false => "0;"
        state = factDigestText(state, flagText)
    state = factDigestInt(state, sequenceCount(facts.solutionSpaces))
    for space in facts.solutionSpaces:
        state = factDigestSolutionSpace(state, space)
    state = factDigestInt(state, sequenceCount(facts.determinism))
    for fact in facts.determinism:
        state = factDigestInt(state, fact.functionIndex)
        state = factDigestText(state, propertyDeterminismText(fact.status))
    state = factDigestInt(state, sequenceCount(facts.resources))
    for resource in facts.resources:
        state = factDigestInt(state, resource.functionIndex)
        state = factDigestInt(state, resource.nodeCount)
        state = factDigestInt(state, resource.parameterCount)
        state = factDigestInt(state, resource.definitionCount)
        state = factDigestInt(state, resource.regionCount)
        state = factDigestText(state, propertyResourceBoundText(resource.bound))
    state = factDigestInt(state, sequenceCount(facts.pointers))
    for pointer in facts.pointers:
        state = factDigestInt(state, pointer.variable)
        state = factDigestOptional(state, pointer.functionIndex)
        state = factDigestText(state, propertyPointerKindText(pointer.kind))
        state = factDigestOptional(state, pointer.pointeeTypeRow)
        state = factDigestInt(state, sequenceCount(pointer.pointsTo))
        for target in pointer.pointsTo:
            state = factDigestInt(state, target)
        state = factDigestText(state, propertyAliasStateText(pointer.aliasState))
    state = factDigestInt(state, sequenceCount(facts.pointerAliases))
    for alias in facts.pointerAliases:
        state = factDigestInt(state, alias.left)
        state = factDigestInt(state, alias.right)
        state = factDigestText(state, propertyAliasStateText(alias.state))
    state = factDigestInt(state, sequenceCount(facts.bytePermissions))
    for permission in facts.bytePermissions:
        state = factDigestInt(state, permission.variable)
        state = factDigestOptional(state, permission.functionIndex)
        state = factDigestInt(state, permission.interval.low)
        state = factDigestInt(state, permission.interval.high)
        state = factDigestText(state, byteAccessText(permission.permission.read))
        state = factDigestText(state, byteAccessText(permission.permission.write))
    state = factDigestInt(state, sequenceCount(facts.bytePermissionSummaries))
    for summary in facts.bytePermissionSummaries:
        state = factDigestInt(state, summary.functionIndex)
        state = factDigestInt(state, sequenceCount(summary.effects))
        for effect in summary.effects:
            state = factDigestOptional(state, effect.parameter)
            state = factDigestInt(state, effect.interval.low)
            state = factDigestInt(state, effect.interval.high)
            state = factDigestText(state, byteAccessText(effect.read))
            state = factDigestText(state, byteAccessText(effect.write))
            state = factDigestInt(state, sequenceCount(effect.path.atoms))
            for atom in effect.path.atoms:
                state = factDigestInt(state, atom.matchNode)
                state = factDigestInt(state, atom.row)
                state = factDigestText(state, bytePermissionBoolText(atom.taken))
            state = factDigestText(state, bytePermissionBoolText(effect.path.unknown))
    state = factDigestInt(state, sequenceCount(facts.bytePermissionObligations))
    for obligation in facts.bytePermissionObligations:
        state = factDigestInt(state, obligation.detail.node)
        state = factDigestInt(state, obligation.detail.subject)
        state = factDigestInt(state, obligation.detail.interval.low)
        state = factDigestInt(state, obligation.detail.interval.high)
        state = factDigestText(state, byteAccessText(obligation.access))
        state = factDigestText(state, obligation.detail.reason)
    return factDigestKey(state)

fn byteAccessText(access: ByteAccess) -> string:
    return match access:
        | ByteAccess::Unknown => "u;"
        | ByteAccess::Possible => "p;"
        | ByteAccess::Proven => "v;"
        | ByteAccess::Denied => "d;"

fn bytePermissionBoolText(value: bool) -> string:
    return match value:
        | true => "1;"
        | false => "0;"

fn hdfgNodeOperatorText(operator: NodeOperator?) -> string:
    return match operator:
        | none => "n;"
        | found =>
            match found:
                | NodeOperator::BinaryOperator(<operator: value>) => "b:" + intStr(binOpWire(value)) + ";"
                | NodeOperator::UnaryOperator(<operator: value>) => "u:" + intStr(unOpWire(value)) + ";"

fn hdfgFormatText(format: FormatSpec?) -> string:
    return intStr(formatWire(format)) + ":" + factOptionalText(formatAmount(format)) + ";"

fn hdfgEdgeKindText(kind: DFEdgeKind) -> string:
    return match kind:
        | DFEdgeKind::Data => "data;"
        | DFEdgeKind::State => "state;"

fn hdfgSubgraphKindText(kind: SubgraphKind) -> string:
    return match kind:
        | SubgraphKind::Func => "func;"
        | SubgraphKind::Loop => "loop;"
        | SubgraphKind::For => "for;"
        | SubgraphKind::Flow => "flow;"
        | SubgraphKind::Unsafe => "unsafe;"
        | SubgraphKind::If => "if;"

fn hdfgMatchCaseKindText(kind: MatchCaseKind) -> string:
    return match kind:
        | MatchCaseKind::Value => "value;"
        | MatchCaseKind::Enum => "enum;"
        | MatchCaseKind::String => "string;"
        | MatchCaseKind::Default => "default;"
        | MatchCaseKind::Predicate => "predicate;"

fn factDigestOptionalSpan(state: FactDigestState, span: Span?) -> FactDigestState:
    return match span:
        | none => factDigestText(state, "n;")
        | some => factDigestText(state, factSpanText(some))

fn factDigestIntTable(state: FactDigestState, table: IntTable) -> FactDigestState:
    rolling := state
    rolling = factDigestInt(rolling, table.count)
    rolling = factDigestInt(rolling, sequenceCount(table.values))
    for value in table.values:
        rolling = factDigestOptional(rolling, value)
    return rolling

fn factDigestGraphCallEdge(state: FactDigestState, edge: GraphCallEdge) -> FactDigestState:
    rolling := state
    rolling = factDigestInt(rolling, edge.caller)
    rolling = factDigestOptional(rolling, edge.callee)
    rolling = factDigestOptional(rolling, edge.methodName)
    dynamicText := match edge.dynamic:
        | true => "t;"
        | false => "f;"
    rolling = factDigestText(rolling, dynamicText)
    rolling = factDigestOptional(rolling, edge.node)
    return rolling

fn factDigestNode(state: FactDigestState, node: DFNode) -> FactDigestState:
    rolling := state
    rolling = factDigestInt(rolling, ccrOpcodeOf(node.operation))
    rolling = factDigestOptional(rolling, node.destinationVariable)
    rolling = factDigestOptional(rolling, node.operand1)
    rolling = factDigestOptional(rolling, node.operand2)
    rolling = factDigestOptional(rolling, node.operand3)
    rolling = factDigestText(rolling, hdfgNodeOperatorText(node.semanticOperator))
    rolling = factDigestText(rolling, hdfgFormatText(node.format))
    rolling = factDigestOptional(rolling, node.typeTerm)
    rolling = factDigestOptional(rolling, node.auxiliary)
    rolling = factDigestInt(rolling, sequenceCount(node.edges))
    for edge in node.edges:
        rolling = factDigestInt(rolling, edge.toNode)
        rolling = factDigestText(rolling, hdfgEdgeKindText(edge.kind))
    return rolling

fn factDigestSubgraph(state: FactDigestState, subgraph: Subgraph) -> FactDigestState:
    rolling := state
    rolling = factDigestText(rolling, hdfgSubgraphKindText(subgraph.kind))
    rolling = factDigestInt(rolling, subgraph.enter)
    rolling = factDigestOptional(rolling, subgraph.exit)
    rolling = factDigestOptional(rolling, subgraph.parent)
    return rolling

fn factDigestMatchCase(state: FactDigestState, matchCase: DFMatchCase) -> FactDigestState:
    rolling := state
    rolling = factDigestInt(rolling, matchCase.value)
    rolling = factDigestText(rolling, hdfgMatchCaseKindText(matchCase.kind))
    rolling = factDigestOptional(rolling, matchCase.stringIndex)
    rolling = factDigestInt(rolling, matchCase.target)
    rolling = factDigestInt(rolling, matchCase.flags)
    return rolling

fn hdfgValueKey(hdfg: Hdfg) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "HG3|")
    state = factDigestInt(state, sequenceCount(hdfg.nodes))
    for node in hdfg.nodes:
        state = factDigestNode(state, node)
    state = factDigestInt(state, sequenceCount(hdfg.nodeRegions))
    for region in hdfg.nodeRegions:
        state = factDigestOptional(state, region)
    // Source spans are provenance, not HDFG semantics; they must not change the
    // graph's identity or invalidate every HDFG consumer when a line moves.
    state = factDigestInt(state, sequenceCount(hdfg.nodeArguments))
    for arguments in hdfg.nodeArguments:
        state = factDigestInt(state, sequenceCount(arguments))
        for argument in arguments:
            state = factDigestInt(state, argument)
    state = factDigestInt(state, sequenceCount(hdfg.subgraphs))
    for subgraph in hdfg.subgraphs:
        state = factDigestSubgraph(state, subgraph)
    state = factDigestInt(state, sequenceCount(hdfg.graphCallEdges))
    for edge in hdfg.graphCallEdges:
        state = factDigestGraphCallEdge(state, edge)
    state = factDigestInt(state, sequenceCount(hdfg.cases))
    for matchCase in hdfg.cases:
        state = factDigestMatchCase(state, matchCase)
    state = factDigestInt(state, hdfg.variableCount)
    state = factDigestInt(state, sequenceCount(hdfg.variableTypes))
    for typeSlot in hdfg.variableTypes:
        state = factDigestOptional(state, typeSlot)
    state = factDigestInt(state, sequenceCount(hdfg.variableMutable))
    for mutableSlot in hdfg.variableMutable:
        state = factDigestInt(state, mutableSlot)
    // variableBindingCount is a frontend-derived binding fact, not graph semantics.
    state = factDigestInt(state, sequenceCount(hdfg.functionParameters))
    for bindings in hdfg.functionParameters:
        state = factDigestInt(state, sequenceCount(bindings))
        for binding in bindings:
            state = factDigestInt(state, binding.name)
            state = factDigestInt(state, binding.variable)
    state = factDigestIntTable(state, hdfg.globalVariables)
    state = factDigestInt(state, sequenceCount(hdfg.dataflowFunctionStarts))
    for start in hdfg.dataflowFunctionStarts:
        state = factDigestInt(state, start)
    state = factDigestInt(state, sequenceCount(hdfg.dataflowFunctionCounts))
    for count in hdfg.dataflowFunctionCounts:
        state = factDigestInt(state, count)
    return factDigestKey(state)

fn postGraphTypeFactsValueKey(postGraph: PostGraphTypeFacts) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "TPG2|")
    state = factDigestInt(state, sequenceCount(postGraph.nodeTypes))
    for typeSlot in postGraph.nodeTypes:
        state = factDigestOptional(state, typeSlot)
    state = factDigestInt(state, sequenceCount(postGraph.typeRows))
    for row in postGraph.typeRows:
        state = factDigestInt(state, row.kind)
        state = factDigestInt(state, row.data)
        state = factDigestInt(state, row.extra)
    state = factDigestInt(state, sequenceCount(postGraph.typeTerms))
    for term in postGraph.typeTerms:
        state = factDigestInt(state, term.tag)
        state = factDigestInt(state, term.a)
        state = factDigestInt(state, term.b)
        state = factDigestInt(state, term.c)
        state = factDigestInt(state, term.d)
    state = factDigestInt(state, sequenceCount(postGraph.typeItems))
    for item in postGraph.typeItems:
        state = factDigestInt(state, item)
    return factDigestKey(state)

fn mappingStatusFactText(status: MappingStatus) -> string:
    return match status:
        | MappingStatus::Automatic => "automatic;"
        | MappingStatus::Preferred => "preferred;"
        | MappingStatus::Required => "required;"
        | MappingStatus::NonExecutable => "nonexecutable;"
        | MappingStatus::Unknown => "unknown;"

fn mappingPlanValueKey(plan: MappingPlan) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "MP2|")
    state = factDigestText(state, plan.targetKey)
    state = factDigestText(state, "|")
    state = factDigestText(state, plan.propertyKey)
    state = factDigestText(state, "|")
    state = factDigestText(state, plan.existenceKey)
    state = factDigestText(state, "|")
    state = factDigestInt(state, sequenceCount(plan.nodes))
    for node in plan.nodes:
        state = factDigestInt(state, node.region)
        state = factDigestOptional(state, node.ownerFunction)
        state = factDigestText(state, hdfgSubgraphKindText(node.regionKind))
        state = factDigestOptional(state, node.parent)
        state = factDigestText(state, node.domain)
        state = factDigestText(state, ";")
        state = factDigestText(state, mappingStatusFactText(node.status))
        migrationText := match node.migrationRequired:
            | true => "migration;"
            | false => "stable;"
        state = factDigestText(state, migrationText)
        capabilityText := match node.capability:
            | true => "capable;"
            | false => "incapable;"
        state = factDigestText(state, capabilityText)
    return factDigestKey(state)

fn mappingReceiptValueKey(receipt: MappingReceipt) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "MR1|")
    state = factDigestText(state, receipt.planKey)
    state = factDigestText(state, "|")
    state = factDigestText(state, receipt.targetKey)
    state = factDigestText(state, "|")
    verifiedText := match receipt.verified:
        | true => "verified;"
        | false => "unverified;"
    state = factDigestText(state, verifiedText)
    state = factDigestInt(state, sequenceCount(receipt.problems))
    for problem in receipt.problems:
        state = factDigestText(state, problem)
        state = factDigestText(state, "|")
    return factDigestKey(state)

// Binding facts describe name bindings, scopes and declaration attributes. The
// declaration AST and the declared type node are references to the Syntax and
// Type facts, not binding values themselves; the remaining fields define the
// binding relation.
fn symKindFactText(kind: SymKind) -> string:
    return match kind:
        | SymKind::Fn => "fn;"
        | SymKind::Type => "type;"
        | SymKind::Enum => "enum;"
        | SymKind::Interface => "interface;"
        | SymKind::Local => "local;"
        | SymKind::Param => "param;"
        | SymKind::Global => "global;"
        | SymKind::Module => "module;"
        | SymKind::SoFn => "sofn;"
        | SymKind::FnAlias => "fnalias;"

fn bindingFactsValueKey(facts: &BindingFacts) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "BF3|")
    state = factDigestInt(state, sequenceCount(facts.symbols))
    for symbol in facts.symbols:
        state = factDigestInt(state, symbol.name)
        state = factDigestText(state, symKindFactText(symbol.kind))
        state = factDigestInt(state, symbol.typeValue)
        state = factDigestInt(state, symbol.owner)
        publicText := match symbol.isPublic:
            | true => "public;"
            | false => "private;"
        state = factDigestText(state, publicText)
        mutableText := match symbol.isMutable:
            | true => "mutable;"
            | false => "immutable;"
        state = factDigestText(state, mutableText)
        state = factDigestOptionalSpan(state, symbol.span)
    state = factDigestInt(state, sequenceCount(facts.scopeSymbols))
    for scopeSymbols in facts.scopeSymbols:
        state = factDigestInt(state, sequenceCount(scopeSymbols))
        for symbolIndex in scopeSymbols:
            state = factDigestInt(state, symbolIndex)
    state = factDigestInt(state, sequenceCount(facts.moduleScopes))
    for moduleScope in facts.moduleScopes:
        state = factDigestInt(state, moduleScope.project)
        state = factDigestInt(state, sequenceCount(moduleScope.modulePath))
        for segment in moduleScope.modulePath:
            state = factDigestInt(state, segment)
        state = factDigestInt(state, moduleScope.scope)
    state = factDigestInt(state, sequenceCount(facts.globalInfos))
    for globalInfo in facts.globalInfos:
        state = factDigestInt(state, globalInfo.name)
        mutableText := match globalInfo.mutable:
            | true => "mutable;"
            | false => "immutable;"
        state = factDigestText(state, mutableText)
        state = factDigestText(state, factSpanText(globalInfo.span))
    state = factDigestInt(state, sequenceCount(facts.callEdges))
    for edge in facts.callEdges:
        state = factDigestInt(state, edge.caller)
        state = factDigestOptional(state, edge.callee)
        state = factDigestInt(state, edge.name)
        state = factDigestText(state, factSpanText(edge.span))
    state = factDigestInt(state, sequenceCount(facts.functionScopes))
    for scope in facts.functionScopes:
        state = factDigestInt(state, scope.symbol)
        state = factDigestInt(state, scope.moduleScope)
        state = factDigestInt(state, scope.scope)
    return factDigestKey(state)

fn typeKindFactText(kind: TypeKind) -> string:
    return match kind:
        | TypeKind::Base => "base;"
        | TypeKind::Named => "named;"
        | TypeKind::Array => "array;"
        | TypeKind::Ref => "ref;"
        | TypeKind::Ptr => "ptr;"
        | TypeKind::GenericParam => "generic-param;"
        | TypeKind::GenericApply => "generic-apply;"
        | TypeKind::Slice => "slice;"
        | TypeKind::Tuple => "tuple;"
        | TypeKind::Dyn => "dyn;"
        | TypeKind::Optional => "optional;"
        | TypeKind::Null => "null;"

fn factDigestTypeKindList(state: FactDigestState, kinds: [TypeKind]) -> FactDigestState:
    rolling := state
    rolling = factDigestInt(rolling, sequenceCount(kinds))
    for kind in kinds:
        rolling = factDigestText(rolling, typeKindFactText(kind))
    return rolling

fn factDigestTypeNode(state: FactDigestState, node: TypeNode) -> FactDigestState:
    match node:
        | TypeNode::Named(<span: span, name: name>) =>
            rolling := factDigestText(state, "named;")
            return factDigestInt(rolling, name)
        | TypeNode::Optional(<span: span, inner: inner>) =>
            rolling := factDigestText(state, "optional;")
            return factDigestTypeNode(rolling, inner)
        | TypeNode::Sequence(<span: span, element: element>) =>
            rolling := factDigestText(state, "sequence;")
            return factDigestTypeNode(rolling, element)
        | TypeNode::Reference(<span: span, inner: inner, mutable: mutable>) =>
            rolling := factDigestText(state, "reference;")
            mutableText := match mutable:
                | true => "mutable;"
                | false => "immutable;"
            rolling = factDigestText(rolling, mutableText)
            return factDigestTypeNode(rolling, inner)
        | TypeNode::RawPointer(<span: span, target: target, mutable: mutable>) =>
            rolling := factDigestText(state, "raw-pointer;")
            mutableText := match mutable:
                | true => "mutable;"
                | false => "immutable;"
            rolling = factDigestText(rolling, mutableText)
            return factDigestTypeNode(rolling, target)
        | TypeNode::Tuple(<span: span, elements: elements>) =>
            rolling := factDigestText(state, "tuple;")
            rolling = factDigestInt(rolling, sequenceCount(elements))
            for element in elements:
                rolling = factDigestTypeNode(rolling, element)
            return rolling
        | TypeNode::Relation(<span: span, fields: fields>) =>
            rolling := factDigestText(state, "relation;")
            rolling = factDigestInt(rolling, sequenceCount(fields))
            for field in fields:
                rolling = factDigestInt(rolling, field.name)
                rolling = factDigestTypeNode(rolling, field.type)
            return rolling
        | TypeNode::Inferred(<span: span>) => return factDigestText(state, "inferred;")
        | TypeNode::FunctionType(<span: span, parameters: parameters, result: result, external: external>) =>
            rolling := factDigestText(state, if external => "extern-function;" else => "function;")
            rolling = factDigestInt(rolling, sequenceCount(parameters))
            for parameter in parameters:
                rolling = factDigestTypeNode(rolling, parameter)
            return factDigestTypeNode(rolling, result)
        | TypeNode::FixedSequence(<span: span, element: element, length: length>) =>
            rolling := factDigestText(state, "fixed-sequence;")
            rolling = factDigestTypeNode(rolling, element)
            return factDigestInt(rolling, fixedLengthOf(length))

fn preGraphTypeFactsValueKey(types: PreGraphTypeFacts) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "TPG1|")
    state = factDigestInt(state, sequenceCount(types.structs))
    for info in types.structs:
        state = factDigestInt(state, info.name)
        state = factDigestInt(state, sequenceCount(info.fieldNames))
        for fieldName in info.fieldNames:
            state = factDigestInt(state, fieldName)
        state = factDigestTypeKindList(state, info.fieldTypes)
        state = factDigestInt(state, sequenceCount(info.genericNames))
        for genericName in info.genericNames:
            state = factDigestInt(state, genericName)
    state = factDigestInt(state, sequenceCount(types.enums))
    for info in types.enums:
        state = factDigestInt(state, info.name)
        state = factDigestInt(state, sequenceCount(info.genericNames))
        for genericName in info.genericNames:
            state = factDigestInt(state, genericName)
        state = factDigestInt(state, sequenceCount(info.variants))
        for variant in info.variants:
            state = factDigestInt(state, variant.name)
            state = factDigestInt(state, sequenceCount(variant.payload))
            for payload in variant.payload:
                state = factDigestTypeNode(state, payload)
    state = factDigestInt(state, sequenceCount(types.typeAliases))
    for alias in types.typeAliases:
        state = factDigestInt(state, alias.name)
        state = factDigestInt(state, alias.project)
        state = factDigestInt(state, alias.typeRow)
        state = factDigestTypeNode(state, alias.value)
    state = factDigestInt(state, sequenceCount(types.interfaces))
    for info in types.interfaces:
        state = factDigestInt(state, info.name)
        state = factDigestInt(state, sequenceCount(info.genericNames))
        for genericName in info.genericNames:
            state = factDigestInt(state, genericName)
        state = factDigestInt(state, sequenceCount(info.methods))
        for method in info.methods:
            state = factDigestInt(state, method.name)
            state = factDigestTypeKindList(state, method.parameterTypes)
            state = factDigestText(state, typeKindFactText(method.returnType))
            state = factDigestInt(state, method.selfMode)
            state = factDigestInt(state, sequenceCount(method.parameterTerms))
            for term in method.parameterTerms:
                state = factDigestInt(state, term)
            state = factDigestOptional(state, method.returnTerm)
    state = factDigestInt(state, sequenceCount(types.implInfos))
    for info in types.implInfos:
        state = factDigestOptional(state, info.traitName)
        state = factDigestOptional(state, info.typeName)
        state = factDigestInt(state, sequenceCount(info.methodNames))
        for methodName in info.methodNames:
            state = factDigestInt(state, methodName)
        state = factDigestInt(state, info.project)
    state = factDigestInt(state, sequenceCount(types.typeRows))
    for row in types.typeRows:
        state = factDigestInt(state, row.kind)
        state = factDigestInt(state, row.data)
        state = factDigestInt(state, row.extra)
    state = factDigestInt(state, sequenceCount(types.typeTerms))
    for term in types.typeTerms:
        state = factDigestInt(state, term.tag)
        state = factDigestInt(state, term.a)
        state = factDigestInt(state, term.b)
        state = factDigestInt(state, term.c)
        state = factDigestInt(state, term.d)
    state = factDigestInt(state, sequenceCount(types.typeItems))
    for item in types.typeItems:
        state = factDigestInt(state, item)
    state = factDigestInt(state, sequenceCount(types.signatureOfFunction))
    for signature in types.signatureOfFunction:
        state = factDigestInt(state, sequenceCount(signature.parameterTypes))
        for parameterType in signature.parameterTypes:
            state = factDigestInt(state, parameterType)
        state = factDigestInt(state, signature.resultType)
        state = factDigestInt(state, sequenceCount(signature.genericTypes))
        for genericType in signature.genericTypes:
            state = factDigestInt(state, genericType)
    state = factDigestInt(state, sequenceCount(types.symbolType))
    for symbolType in types.symbolType:
        state = factDigestOptional(state, symbolType)
    state = factDigestInt(state, sequenceCount(types.functions))
    for info in types.functions:
        state = factDigestInt(state, info.name)
        state = factDigestTypeKindList(state, info.parameterTypes)
        state = factDigestText(state, typeKindFactText(info.returnType))
        state = factDigestInt(state, sequenceCount(info.genericNames))
        for genericName in info.genericNames:
            state = factDigestInt(state, genericName)
        builtinText := match info.builtin:
            | true => "builtin;"
            | false => "source;"
        state = factDigestText(state, builtinText)
        bodilessText := match info.bodiless:
            | true => "bodiless;"
            | false => "body;"
        state = factDigestText(state, bodilessText)
    return factDigestKey(state)

fn directiveKindFactText(kind: DirectiveKind) -> string:
    return match kind:
        | DirectiveKind::Check => "check;"
        | DirectiveKind::Ensure => "ensure;"
        | DirectiveKind::Invariant => "invariant;"
        | DirectiveKind::Variant => "variant;"
        | DirectiveKind::Smt => "smt;"
        | DirectiveKind::Induct => "induct;"
        | DirectiveKind::Simp => "simp;"

fn primitiveKindFactText(kind: PrimitiveKind) -> string:
    return match kind:
        | PrimitiveKind::SizeOf => "size-of;"
        | PrimitiveKind::AlignOf => "align-of;"
        | PrimitiveKind::Fields => "fields;"
        | PrimitiveKind::Field => "field;"
        | PrimitiveKind::HasField => "has-field;"
        | PrimitiveKind::TypeInfo => "type-info;"
        | PrimitiveKind::Decls => "decls;"
        | PrimitiveKind::GraphInfo => "graph-info;"
        | PrimitiveKind::ExistenceInfo => "existence-info;"
        | PrimitiveKind::AnnotationsOf => "annotations-of;"
        | PrimitiveKind::ObligationsOf => "obligations-of;"
        | PrimitiveKind::Comptime => "comptime;"

fn receiverKindFactText(kind: ReceiverKind) -> string:
    return match kind:
        | ReceiverKind::Value => "value;"
        | ReceiverKind::Shared => "shared;"
        | ReceiverKind::Mutable => "mutable;"

fn binOpFactText(operator: BinOp) -> string:
    return match operator:
        | BinOp::Implies => "implies;"
        | BinOp::NullCoalesce => "null-coalesce;"
        | BinOp::Add => "add;"
        | BinOp::Sub => "sub;"
        | BinOp::Mul => "mul;"
        | BinOp::Div => "div;"
        | BinOp::Mod => "mod;"
        | BinOp::Eq => "eq;"
        | BinOp::Ne => "ne;"
        | BinOp::Lt => "lt;"
        | BinOp::Gt => "gt;"
        | BinOp::Le => "le;"
        | BinOp::Ge => "ge;"
        | BinOp::And => "and;"
        | BinOp::Or => "or;"
        | BinOp::Assign => "assign;"
        | BinOp::Shl => "shl;"
        | BinOp::Shr => "shr;"
        | BinOp::PtrAdd => "ptr-add;"
        | BinOp::PtrSub => "ptr-sub;"
        | BinOp::PtrDiff => "ptr-diff;"
        | BinOp::ByteAdd => "byte-add;"
        | BinOp::ByteSub => "byte-sub;"
        | BinOp::RawAdd => "raw-add;"

fn unOpFactText(operator: UnOp) -> string:
    return match operator:
        | UnOp::Neg => "neg;"
        | UnOp::Not => "not;"
        | UnOp::Ref => "ref;"
        | UnOp::Deref => "deref;"

fn factDigestOptionalAst(state: FactDigestState, node: AstNode?) -> FactDigestState:
    return match node:
        | none => factDigestText(state, "none;")
        | some => astNodeFactDigest(state, some)

fn factDigestOptionalType(state: FactDigestState, node: TypeNode?) -> FactDigestState:
    return match node:
        | none => factDigestText(state, "none;")
        | some => factDigestTypeNode(state, some)

fn factDigestFormat(state: FactDigestState, format: FormatSpec?) -> FactDigestState:
    rolling := factDigestInt(state, formatWire(format))
    return factDigestOptional(rolling, formatAmount(format))

fn factDigestIntList(state: FactDigestState, values: [int]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(values))
    for value in values:
        rolling = factDigestInt(rolling, value)
    return rolling

fn factDigestAstList(state: FactDigestState, nodes: [AstNode]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(nodes))
    for node in nodes:
        rolling = astNodeFactDigest(rolling, node)
    return rolling

fn factDigestTypeList(state: FactDigestState, nodes: [TypeNode]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(nodes))
    for node in nodes:
        rolling = factDigestTypeNode(rolling, node)
    return rolling

fn factDigestPatternList(state: FactDigestState, nodes: [PatternNode]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(nodes))
    for node in nodes:
        rolling = factDigestPattern(rolling, node)
    return rolling

fn factDigestUpdateKey(state: FactDigestState, key: UpdateKey) -> FactDigestState:
    match key:
        | UpdateKey::Field(<name: name>) =>
            rolling := factDigestText(state, "field;")
            return factDigestInt(rolling, name)
        | UpdateKey::StaticKey(<text: text>) =>
            rolling := factDigestText(state, "static-key;")
            return factDigestInt(rolling, text)
        | UpdateKey::DynamicKey(<expr: expr>) =>
            rolling := factDigestText(state, "dynamic-key;")
            return astNodeFactDigest(rolling, expr)

fn factDigestUpdateEntry(state: FactDigestState, entry: UpdateEntry) -> FactDigestState:
    rolling := factDigestUpdateKey(state, entry.key)
    return astNodeFactDigest(rolling, entry.value)

fn factDigestUpdateEntries(state: FactDigestState, entries: [UpdateEntry]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(entries))
    for entry in entries:
        rolling = factDigestUpdateEntry(rolling, entry)
    return rolling

fn factDigestOptionalRest(state: FactDigestState, rest: RestBinding?) -> FactDigestState:
    return match rest:
        | none => factDigestText(state, "none;")
        | some =>
            rolling := factDigestText(state, "rest;")
            return factDigestInt(rolling, some.name)

fn factDigestPattern(state: FactDigestState, pattern: PatternNode) -> FactDigestState:
    match pattern:
        | PatternNode::Wildcard(<span: span>) => return factDigestText(state, "wildcard;")
        | PatternNode::Bind(<span: span, name: name>) =>
            rolling := factDigestText(state, "bind;")
            return factDigestInt(rolling, name)
        | PatternNode::Bool(<span: span, value: value>) =>
            rolling := factDigestText(state, "bool;")
            valueText := match value:
                | true => "true;"
                | false => "false;"
            return factDigestText(rolling, valueText)
        | PatternNode::None(<span: span>) => return factDigestText(state, "none;")
        | PatternNode::Int(<span: span, digits: digits>) =>
            rolling := factDigestText(state, "int;")
            return factDigestInt(rolling, digits)
        | PatternNode::Dex(<span: span, text: text>) =>
            rolling := factDigestText(state, "dex;")
            return factDigestInt(rolling, text)
        | PatternNode::String(<span: span, text: text>) =>
            rolling := factDigestText(state, "string;")
            return factDigestInt(rolling, text)
        | PatternNode::Variant(<span: span, qualifier: qualifier, name: name, payload: payload>) =>
            rolling := factDigestText(state, "variant;")
            rolling = factDigestInt(rolling, qualifier)
            rolling = factDigestInt(rolling, name)
            return factDigestPatternList(rolling, payload)
        | PatternNode::Tuple(<span: span, elements: elements>) =>
            rolling := factDigestText(state, "tuple;")
            return factDigestPatternList(rolling, elements)
        | PatternNode::Sequence(<span: span, elements: elements, rest: rest>) =>
            rolling := factDigestText(state, "sequence;")
            rolling = factDigestPatternList(rolling, elements)
            return factDigestOptionalRest(rolling, rest)
        | PatternNode::Relation(<span: span, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) =>
            rolling := factDigestText(state, "relation;")
            rolling = factDigestIntList(rolling, fieldNames)
            rolling = factDigestPatternList(rolling, fieldPatterns)
            return factDigestOptionalRest(rolling, rest)
        | PatternNode::Mapping(<span: span, entries: entries, rest: rest>) =>
            rolling := factDigestText(state, "mapping;")
            rolling = factDigestInt(rolling, sequenceCount(entries))
            for entry in entries:
                rolling = factDigestUpdateKey(rolling, entry.key)
                rolling = factDigestPattern(rolling, entry.pattern)
            return factDigestOptionalRest(rolling, rest)
        | PatternNode::Range(<span: span, start: start, end: end, inclusive: inclusive>) =>
            rolling := factDigestText(state, "range;")
            rolling = factDigestPattern(rolling, start)
            rolling = factDigestPattern(rolling, end)
            inclusiveText := match inclusive:
                | true => "inclusive;"
                | false => "exclusive;"
            return factDigestText(rolling, inclusiveText)
        | PatternNode::Or(<span: span, alternatives: alternatives>) =>
            rolling := factDigestText(state, "or;")
            return factDigestPatternList(rolling, alternatives)
        | PatternNode::Typed(<span: span, pattern: inner, type: typeNode>) =>
            rolling := factDigestText(state, "typed;")
            rolling = factDigestPattern(rolling, inner)
            return factDigestTypeNode(rolling, typeNode)
        | PatternNode::Rest(<span: span, name: name>) =>
            rolling := factDigestText(state, "rest;")
            return factDigestInt(rolling, name)
        | PatternNode::Alias(<span: span, pattern: inner, name: name>) =>
            rolling := factDigestText(state, "alias;")
            rolling = factDigestPattern(rolling, inner)
            return factDigestInt(rolling, name)

fn factDigestParameters(state: FactDigestState, parameters: [Parameter]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(parameters))
    for parameter in parameters:
        rolling = factDigestInt(rolling, parameter.name)
        rolling = factDigestOptionalType(rolling, parameter.type)
    return rolling

fn factDigestReceivers(state: FactDigestState, receiver: Receiver?) -> FactDigestState:
    return match receiver:
        | none => factDigestText(state, "none;")
        | some =>
            rolling := factDigestText(state, "receiver;")
            return factDigestText(rolling, receiverKindFactText(some.kind))

fn factDigestInterpParts(state: FactDigestState, parts: [InterpPart]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(parts))
    for part in parts:
        rolling = astNodeFactDigest(rolling, part.expression)
        rolling = factDigestFormat(rolling, part.format)
    return rolling

fn factDigestMatchArms(state: FactDigestState, arms: [MatchArm]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(arms))
    for arm in arms:
        rolling = factDigestPattern(rolling, arm.pattern)
        rolling = factDigestOptionalAst(rolling, arm.guard)
        rolling = astNodeFactDigest(rolling, arm.body)
    return rolling

fn factDigestGuardArms(state: FactDigestState, arms: [GuardArm]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(arms))
    for arm in arms:
        rolling = astNodeFactDigest(rolling, arm.condition)
        rolling = astNodeFactDigest(rolling, arm.body)
    return rolling

fn factDigestCatchArms(state: FactDigestState, arms: [CatchArm]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(arms))
    for arm in arms:
        rolling = factDigestPattern(rolling, arm.pattern)
        rolling = astNodeFactDigest(rolling, arm.body)
    return rolling

fn factDigestVariants(state: FactDigestState, variants: [VariantDecl]) -> FactDigestState:
    rolling := factDigestInt(state, sequenceCount(variants))
    for variant in variants:
        rolling = factDigestInt(rolling, variant.name)
        rolling = factDigestTypeList(rolling, variant.payload)
    return rolling

fn astNodeFactDigest(state: FactDigestState, node: AstNode) -> FactDigestState:
    match node:
        | AstNode::Bool(<span: span, value: value>) =>
            rolling := factDigestText(state, "bool;")
            valueText := match value:
                | true => "true;"
                | false => "false;"
            return factDigestText(rolling, valueText)
        | AstNode::None(<span: span>) => return factDigestText(state, "none;")
        | AstNode::Int(<span: span, digits: digits>) =>
            rolling := factDigestText(state, "int;")
            return factDigestInt(rolling, digits)
        | AstNode::Dex(<span: span, text: text>) =>
            rolling := factDigestText(state, "dex;")
            return factDigestInt(rolling, text)
        | AstNode::String(<span: span, text: text>) =>
            rolling := factDigestText(state, "string;")
            return factDigestInt(rolling, text)
        | AstNode::Interp(<span: span, parts: parts>) =>
            rolling := factDigestText(state, "interp;")
            return factDigestInterpParts(rolling, parts)
        | AstNode::Ident(<span: span, name: name>) =>
            rolling := factDigestText(state, "ident;")
            return factDigestInt(rolling, name)
        | AstNode::Path(<span: span, segments: segments>) =>
            rolling := factDigestText(state, "path;")
            return factDigestIntList(rolling, segments)
        | AstNode::RelativeVariant(<span: span, name: name>) =>
            rolling := factDigestText(state, "relative-variant;")
            return factDigestInt(rolling, name)
        | AstNode::FunctionRef(<span: span, name: name>) =>
            rolling := factDigestText(state, "function-ref;")
            return factDigestInt(rolling, name)
        | AstNode::Field(<span: span, object: object, name: name, optional: optional>) =>
            rolling := factDigestText(state, "field;")
            rolling = astNodeFactDigest(rolling, object)
            rolling = factDigestInt(rolling, name)
            optionalText := match optional:
                | true => "optional;"
                | false => "required;"
            return factDigestText(rolling, optionalText)
        | AstNode::Index(<span: span, object: object, index: index, optional: optional>) =>
            rolling := factDigestText(state, "index;")
            rolling = astNodeFactDigest(rolling, object)
            rolling = astNodeFactDigest(rolling, index)
            optionalText := match optional:
                | true => "optional;"
                | false => "required;"
            return factDigestText(rolling, optionalText)
        | AstNode::Call(<span: span, callee: callee, arguments: arguments>) =>
            rolling := factDigestText(state, "call;")
            rolling = astNodeFactDigest(rolling, callee)
            return factDigestAstList(rolling, arguments)
        | AstNode::Tuple(<span: span, elements: elements>) =>
            rolling := factDigestText(state, "tuple;")
            return factDigestAstList(rolling, elements)
        | AstNode::Sequence(<span: span, elements: elements>) =>
            rolling := factDigestText(state, "sequence;")
            return factDigestAstList(rolling, elements)
        | AstNode::Spread(<span: span, value: value>) =>
            rolling := factDigestText(state, "spread;")
            return astNodeFactDigest(rolling, value)
        | AstNode::Unary(<span: span, operator: operator, operand: operand, mutable: mutable>) =>
            rolling := factDigestText(state, "unary;")
            rolling = factDigestText(rolling, unOpFactText(operator))
            rolling = astNodeFactDigest(rolling, operand)
            mutableText := match mutable:
                | true => "mutable;"
                | false => "immutable;"
            return factDigestText(rolling, mutableText)
        | AstNode::Binary(<span: span, left: left, right: right, operator: operator>) =>
            rolling := factDigestText(state, "binary;")
            rolling = factDigestText(rolling, binOpFactText(operator))
            rolling = astNodeFactDigest(rolling, left)
            return astNodeFactDigest(rolling, right)
        | AstNode::Assign(<span: span, target: target, value: value>) =>
            rolling := factDigestText(state, "assign;")
            rolling = astNodeFactDigest(rolling, target)
            return astNodeFactDigest(rolling, value)
        | AstNode::Compose(<span: span, left: left, right: right>) =>
            rolling := factDigestText(state, "compose;")
            rolling = astNodeFactDigest(rolling, left)
            return astNodeFactDigest(rolling, right)
        | AstNode::Return(<span: span, value: value, errored: errored>) =>
            rolling := factDigestText(state, "return;")
            rolling = factDigestOptionalAst(rolling, value)
            erroredText := match errored:
                | true => "errored;"
                | false => "normal;"
            return factDigestText(rolling, erroredText)
        | AstNode::Break(<span: span>) => return factDigestText(state, "break;")
        | AstNode::Next(<span: span>) => return factDigestText(state, "next;")
        | AstNode::Block(<span: span, statements: statements>) =>
            rolling := factDigestText(state, "block;")
            return factDigestAstList(rolling, statements)
        | AstNode::Label(<span: span, name: name, forced: forced, negative: negative, arguments: arguments>) =>
            rolling := factDigestText(state, "label;")
            rolling = factDigestInt(rolling, name)
            forcedText := match forced:
                | true => "forced;"
                | false => "plain;"
            rolling = factDigestText(rolling, forcedText)
            negativeText := match negative:
                | true => "negative;"
                | false => "positive;"
            rolling = factDigestText(rolling, negativeText)
            return factDigestIntList(rolling, arguments)
        | AstNode::Primitive(<span: span, kind: kind, arguments: arguments>) =>
            rolling := factDigestText(state, "primitive;")
            rolling = factDigestText(rolling, primitiveKindFactText(kind))
            return factDigestAstList(rolling, arguments)
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            rolling := factDigestText(state, "function;")
            rolling = factDigestAstList(rolling, labels)
            rolling = factDigestInt(rolling, name)
            rolling = factDigestReceivers(rolling, receiver)
            rolling = factDigestParameters(rolling, parameters)
            rolling = factDigestOptionalType(rolling, result)
            return factDigestOptionalAst(rolling, body)
        | AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: methods>) =>
            rolling := factDigestText(state, "impl;")
            rolling = factDigestTypeNode(rolling, target)
            rolling = factDigestOptionalType(rolling, contract)
            return factDigestAstList(rolling, methods)
        | AstNode::TypeAlias(<span: span, name: name, value: value>) =>
            rolling := factDigestText(state, "type-alias;")
            rolling = factDigestInt(rolling, name)
            return factDigestTypeNode(rolling, value)
        | AstNode::EnumDecl(<span: span, name: name, variants: variants>) =>
            rolling := factDigestText(state, "enum;")
            rolling = factDigestInt(rolling, name)
            return factDigestVariants(rolling, variants)
        | AstNode::Match(<span: span, scrutinee: scrutinee, arms: arms, exhaustive: exhaustive>) =>
            rolling := factDigestText(state, "match;")
            rolling = astNodeFactDigest(rolling, scrutinee)
            rolling = factDigestMatchArms(rolling, arms)
            exhaustiveText := match exhaustive:
                | true => "exhaustive;"
                | false => "partial;"
            return factDigestText(rolling, exhaustiveText)
        | AstNode::If(<span: span, condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch>) =>
            rolling := factDigestText(state, "if;")
            rolling = astNodeFactDigest(rolling, condition)
            rolling = match binding:
                | none => factDigestText(rolling, "none;")
                | some => factDigestPattern(rolling, some)
            rolling = astNodeFactDigest(rolling, thenBranch)
            return factDigestOptionalAst(rolling, elseBranch)
        | AstNode::Loop(<span: span, body: body>) =>
            rolling := factDigestText(state, "loop;")
            return astNodeFactDigest(rolling, body)
        | AstNode::While(<span: span, condition: condition, body: body>) =>
            rolling := factDigestText(state, "while;")
            rolling = astNodeFactDigest(rolling, condition)
            return astNodeFactDigest(rolling, body)
        | AstNode::For(<span: span, pattern: pattern, source: source, body: body>) =>
            rolling := factDigestText(state, "for;")
            rolling = factDigestPattern(rolling, pattern)
            rolling = astNodeFactDigest(rolling, source)
            return astNodeFactDigest(rolling, body)
        | AstNode::Unsafe(<span: span, body: body>) =>
            rolling := factDigestText(state, "unsafe;")
            return astNodeFactDigest(rolling, body)
        | AstNode::Range(<span: span, start: start, end: end, inclusive: inclusive>) =>
            rolling := factDigestText(state, "range;")
            rolling = astNodeFactDigest(rolling, start)
            rolling = astNodeFactDigest(rolling, end)
            inclusiveText := match inclusive:
                | true => "inclusive;"
                | false => "exclusive;"
            return factDigestText(rolling, inclusiveText)
        | AstNode::Update(<span: span, base: base, entries: entries>) =>
            rolling := factDigestText(state, "update;")
            rolling = astNodeFactDigest(rolling, base)
            return factDigestUpdateEntries(rolling, entries)
        | AstNode::Coalesce(<span: span, left: left, right: right>) =>
            rolling := factDigestText(state, "coalesce;")
            rolling = astNodeFactDigest(rolling, left)
            return astNodeFactDigest(rolling, right)
        | AstNode::Go(<span: span, body: body>) =>
            rolling := factDigestText(state, "go;")
            return astNodeFactDigest(rolling, body)
        | AstNode::Await(<span: span, value: value>) =>
            rolling := factDigestText(state, "await;")
            return astNodeFactDigest(rolling, value)
        | AstNode::Yield(<span: span, value: value>) =>
            rolling := factDigestText(state, "yield;")
            return factDigestOptionalAst(rolling, value)
        | AstNode::Pipeline(<span: span, left: left, right: right>) =>
            rolling := factDigestText(state, "pipeline;")
            rolling = astNodeFactDigest(rolling, left)
            return astNodeFactDigest(rolling, right)
        | AstNode::Lambda(<span: span, parameters: parameters, result: result, body: body>) =>
            rolling := factDigestText(state, "lambda;")
            rolling = factDigestParameters(rolling, parameters)
            rolling = factDigestOptionalType(rolling, result)
            return astNodeFactDigest(rolling, body)
        | AstNode::GuardGroup(<span: span, arms: arms>) =>
            rolling := factDigestText(state, "guard-group;")
            return factDigestGuardArms(rolling, arms)
        | AstNode::Mapping(<span: span, entries: entries>) =>
            rolling := factDigestText(state, "mapping;")
            return factDigestUpdateEntries(rolling, entries)
        | AstNode::Projection(<span: span, base: base, members: members>) =>
            rolling := factDigestText(state, "projection;")
            rolling = astNodeFactDigest(rolling, base)
            return factDigestIntList(rolling, members)
        | AstNode::Catch(<span: span, body: body, arms: arms>) =>
            rolling := factDigestText(state, "catch;")
            rolling = astNodeFactDigest(rolling, body)
            return factDigestCatchArms(rolling, arms)
        | AstNode::ComptimeBlock(<span: span, body: body>) =>
            rolling := factDigestText(state, "comptime-block;")
            return astNodeFactDigest(rolling, body)
        | AstNode::ComptimeDecl(<span: span, body: body>) =>
            rolling := factDigestText(state, "comptime-decl;")
            return astNodeFactDigest(rolling, body)
        | AstNode::DeclarationItem(<span: span, declaration: declaration>) =>
            rolling := factDigestText(state, "declaration-item;")
            return astNodeFactDigest(rolling, declaration)
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
            rolling := factDigestText(state, "let;")
            rolling = factDigestPattern(rolling, binding)
            rolling = factDigestOptionalType(rolling, declaredType)
            mutableText := match mutable:
                | true => "mutable;"
                | false => "immutable;"
            rolling = factDigestText(rolling, mutableText)
            rolling = factDigestIntList(rolling, tags)
            return astNodeFactDigest(rolling, value)
        | AstNode::Import(<span: span, project: project, path: path, alias: alias>) =>
            rolling := factDigestText(state, "import;")
            rolling = factDigestOptional(rolling, project)
            rolling = factDigestIntList(rolling, path)
            return factDigestOptional(rolling, alias)
        | AstNode::ModuleDecl(<span: span, path: path>) =>
            rolling := factDigestText(state, "module;")
            return factDigestIntList(rolling, path)
        | AstNode::FileId(<span: span, identifier: identifier>) =>
            rolling := factDigestText(state, "file-id;")
            return factDigestInt(rolling, identifier)
        | AstNode::Directive(<span: span, kind: kind, argument: argument>) =>
            rolling := factDigestText(state, "directive;")
            rolling = factDigestText(rolling, directiveKindFactText(kind))
            return astNodeFactDigest(rolling, argument)
        | AstNode::Quantified(<span: span, universal: universal, name: name, nameSpan: nameSpan, type: typeNode, body: body>) =>
            rolling := factDigestText(state, "quantified;")
            universalText := match universal:
                | true => "universal;"
                | false => "existential;"
            rolling = factDigestText(rolling, universalText)
            rolling = factDigestInt(rolling, name)
            rolling = factDigestTypeNode(rolling, typeNode)
            return astNodeFactDigest(rolling, body)
        | AstNode::Imply(<span: span, left: left, right: right>) =>
            rolling := factDigestText(state, "imply;")
            rolling = astNodeFactDigest(rolling, left)
            return astNodeFactDigest(rolling, right)
        | AstNode::RelationValue(<span: span, entries: entries>) =>
            rolling := factDigestText(state, "relation-value;")
            return factDigestUpdateEntries(rolling, entries)
        | AstNode::InterfaceDecl(<span: span, name: name, methods: methods>) =>
            rolling := factDigestText(state, "interface;")
            rolling = factDigestInt(rolling, name)
            return factDigestAstList(rolling, methods)

fn syntaxFactsValueKey(facts: SyntaxFacts) -> string:
    state := factDigestSeed()
    state = factDigestText(state, "SF1|")
    state = factDigestAstList(state, facts.declarations)
    state = factDigestIntList(state, facts.moduleSegments)
    return factDigestKey(state)
