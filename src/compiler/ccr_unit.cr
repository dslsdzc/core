// === ccr_unit.cr ===
// Turning a compiled program into the tables a `.ccr` file carries.
//
// This is the one place that decides which parts of the compiler state have a wire form today. It is deliberately smaller than
// the format: the format can express type rows, signatures, entries and interfaces, and the new front end does not produce all
// of them yet. What is missing is listed here rather than filled with placeholders — a zero type id is a real type, not an
// absence, and a signature padded with invented ids would read back as a program nobody wrote.
//
// Present today:
//
//   strings       the interned text table, which the front end already produces
//   nodes/edges   the dataflow graph, when a pass has built one
//   cases         the dispatch table, when a pass has built one
//   entries       the existence table, when a pass has filled one
//   typeRows/typeTerms   the canonical type space; signatures already populate it
//
// Absent until their producers land:
//   functions            the SYM table is now produced from function records, signatures and parameter entries
//   globals              recorded from top-level bindings; the initializer expression lives in the graph
//   enums                payload types become type ids; the payload kind follows the declaration's shape
//   interfaces/impls     method parameter terms and impl edges come from declaration collection
//   structs              absent by design: a v6 record is relational, not a nominal struct
//   native/shapes        shapes come from named types; native entries are platform atoms, not source declarations
//   metadata             one entry per source file, so a unit says where it came from
//
// An empty table in the file is honest: it says this unit has no functions *in the format's terms*, which is true until the
// signature producers exist.

import @std hashmap
import ccr_emit

// The encoded graph has already materialized argument runs and applied the
// post-graph type terms; the node table is its node list as-is.
fn ccrNodesOf(hdfg: Hdfg) -> [DFNode]:
    return hdfg.nodes

fn emptyCcrUnit() -> CcrUnit:
    return <
        flags: 0
        strings: []
        typeRows: []
        typeTerms: []
        nativeEntries: []
        shapes: []
        interfaces: []
        implEdges: []
        methods: []
        globals: []
        functions: []
        stringConstants: []
        structs: []
        enums: []
        metadata: []
        nodes: []
        entries: []
        cases: []
    >

fn emptyEncodingInput() -> EncodingInput:
    return <
        unit: emptyCcrUnit()
        sourceIdentity: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        mapping: <targetKey: "", propertyKey: "", existenceKey: "", nodes: []>
        mappingReceipt: <planKey: "", targetKey: "", verified: false, problems: []>
        encodingKey: ""
        unitBytes: ""
        unitDigest: ""
    >

fn encodingInputOf(state: &mut CompilerState, source: &SourceManager, sourceIdentity: SourceClosureIdentity, mapping: MappingPlan, receiptInput: MappingReceipt, existence: ExistenceLattice, postGraph: PostGraphTypeFacts) -> EncodingInput:
    // Encoding may materialize a type term that the post-graph table added. Do
    // that work in a workspace so neither the encoding pass nor ccrUnitOf can
    // rewrite the pre-graph type fact.
    working: CompilerState, mut = typeWorkspaceState(state, preGraphTypeFactsWithTables(state.types.preGraph, postGraph.typeRows, postGraph.typeTerms, postGraph.typeItems))
    // Field names and positional payloads are semantic until encoding. Resolve
    // them to the backend's word positions only in this working copy.
    resolveFieldSlotsForBackend(&mut working)
    resolvePayloadAccessesForBackend(&mut working)
    encoded := encodeArgumentGraph(&mut working, postGraph)
    for problem in verifyEncodedGraphShape(&encoded.graph):
        state.diagnostics = [...state.diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::IceUnexpected, "encoded graph verification: " + problem, emptySpan())]
    encodedExistence := encodedExistenceOf(existence, encoded)
    unit := ccrUnitOf(&mut working, source, encodedExistence, encoded.graph)
    serialized := ccrSerializeUnit(&unit)
    unitDigest := serialized.digest
    keyDigest := unitDigest
    if keyDigest == "":
        keyDigest = "unwritable"
    planKey := mappingPlanValueKey(mapping)
    receipt := receiptInput
    if strcmp(receipt.planKey, planKey) != 0:
        receipt = receipt... { verified: false, problems: [...receipt.problems, "mapping receipt does not match the current plan"] }
    key := contentDigest(sourceClosureIdentityKey(sourceIdentity) + "|" + planKey + "|" + mappingReceiptValueKey(receipt) + "|" + keyDigest)
    return <
        unit: unit
        sourceIdentity: sourceIdentity
        mapping: mapping
        mappingReceipt: receipt
        encodingKey: key
        unitBytes: serialized.bytes
        unitDigest: unitDigest
    >

@[!pub]
fn ccrUnitOf(state: &mut CompilerState, source: &SourceManager, existence: ExistenceLattice, hdfg: Hdfg) -> CcrUnit:
    return <
        flags: 0
        strings: state.strings
        typeRows: state.types.preGraph.typeRows
        typeTerms: state.types.preGraph.typeTerms
        nativeEntries: []
        shapes: ccrShapes(state)
        interfaces: ccrInterfaces(state)
        implEdges: ccrImplEdges(state)
        methods: ccrMethodEntries(state)
        globals: ccrGlobals(state)
        functions: ccrFunctions(state, existence, hdfg)
        stringConstants: ccrStringConstants(hdfg)
        structs: []
        enums: ccrEnums(state)
        metadata: ccrMetadata(state, source)
        nodes: ccrNodesOf(hdfg)
        entries: existence.entries
        cases: hdfg.cases
    >

// Put a unit's tables back into compiler state.
//
// This is the inverse of `ccrUnitOf` for the tables that have a home in the compilation state: the interned text, the graph, the
// dispatch table and the existence table. The other tables are declaration tables — functions, globals, structs, enums,
// interfaces — and the state does not hold them as tables; they are produced from declarations. Restoring them means rebuilding
// declarations, which is a different job from loading a graph, and pretending otherwise here would give the state two
// half-filled homes for the same facts.
@[!pub]
fn ccrRestoreUnit(state: &mut CompilerState, unit: &CcrUnit, postGraph: &mut PostGraphTypeFacts):
    state.strings = unit.strings
    state.hdfg.nodes = unit.nodes
    nodeTypes: [int?], mut = []
    for node in unit.nodes:
        nodeTypes = [...nodeTypes, node.typeTerm]
    postGraph.nodeTypes = nodeTypes
    postGraph.typeRows = unit.typeRows
    postGraph.typeTerms = unit.typeTerms
    postGraph.typeItems = []
    state.hdfg.cases = unit.cases
    state.types.preGraph.typeRows = unit.typeRows
    state.types.preGraph.typeTerms = unit.typeTerms
    state.typeItemCache = mutableIntMap()
    state.typeRowIndexByHash = mutableIntMap()
    state.typeRowNext = []
    state.typeAliasTypeRowCache = mutableIntMap()
    state.typeAliasTypeRowsReady = false
    state.typedGraphIndexesReady = false
    state.pendingStoredVariables = mutableIntMap()
    state.storeFieldHeadBySubject = mutableIntMap()
    state.storeFieldNextByNode = mutableIntMap()
    state.phiInputHeadByPhi = mutableIntMap()
    state.phiInputVariables = []
    state.phiInputNext = []
    // The loaded file has no source positions: every node's provenance is unknown until a source map is loaded with it.
    sources: [Span?], mut = []
    for nodeIndex in 0..sequenceCount(unit.nodes):
        sources = [...sources, none]
    state.hdfgDerived.nodeSources = sources
    // Call structure is not part of the loaded file, so it must not survive from whatever the state held before.
    state.hdfg.graphCallEdges = []
    state.hdfg.functionParameters = []

// The string constants a unit would write, without repeats and in first-seen order.
//
// The writer deduplicates, so a reader never sees the repeats; a comparison that used the raw list would report a difference
// where the file is right and the input was redundant.
@[!pub]
fn ccrDistinctConstants(indices: [int]) -> [int]:
    seen: IntMap, mut = intMap()
    distinct: [int], mut = []
    for index in indices:
        if intMapHas(&seen, index):
            next
        seen = intMapPut(seen, index, sequenceCount(distinct))
        distinct = [...distinct, index]
    return distinct

// The SYM function table: one record per function record, with the parameter entries and types the graph already has, and the
// node range the function's region covers.
fn ccrFunctions(state: &CompilerState, existence: ExistenceLattice, hdfg: Hdfg) -> [CcrFunction]:
    functions: [CcrFunction], mut = []
    functionIndex: int, mut = 0
    for record in state.types.preGraph.functions:
        signature := signatureAt(state, functionIndex)
        bindings := parametersAt(state, functionIndex)
        parameterEntries: [int], mut = []
        parameterTypes: [int], mut = []
        variables: [VariableDecl], mut = []
        position: int, mut = 0
        for binding in bindings:
            parameterEntries = [...parameterEntries, entryIdForVariable(existence.entries, binding.variable)]
            parameterTypes = [...parameterTypes, typeIdAt(signature.parameterTypes, position)]
            variables = [...variables, <name: binding.name, typeId: typeIdAt(signature.parameterTypes, position)>]
            position += 1
        instructionStart := dataflowStartOf(hdfg, functionIndex)
        instructionCount := dataflowCountOf(hdfg, functionIndex)
        // An external declaration has no code in this unit. Mark it with a
        // negative start so the backend does not assign it a local function
        // offset; calls and address references resolve as symbols instead.
        if record.bodiless:
            instructionStart = 4294967295
            instructionCount = 0
        range := entryRange(existence.entries, instructionStart, instructionCount, parameterEntries)
        functions = [...functions, <
            record: <
                name: record.name
                paramCount: position
                returnType: signature.resultType
                instructionStart: instructionStart
                instructionCount: instructionCount
                firstEntry: range.firstEntry
                lastEntry: range.lastEntry
            >
            parameterEntries: parameterEntries
            parameterTypes: parameterTypes
            variables: variables
        >]
        functionIndex += 1
    return functions

fn signatureAt(state: &CompilerState, functionIndex: int) -> Signature:
    return match functionIndex < sequenceCount(state.types.preGraph.signatureOfFunction):
        | true => state.types.preGraph.signatureOfFunction[functionIndex]
        | false => <parameterTypes: [], resultType: 0, genericTypes: []>

fn parametersAt(state: &CompilerState, functionIndex: int) -> [ParameterBinding]:
    return match functionIndex < sequenceCount(state.hdfg.functionParameters):
        | true => state.hdfg.functionParameters[functionIndex]
        | false => []

fn typeIdAt(types: [int], position: int) -> int:
    return match position < sequenceCount(types):
        | true => types[position]
        | false => 0

type EntryRange = <
    firstEntry: int
    lastEntry: int
>

// The entries a function owns: its parameters' entries, plus the entries whose definition falls in its node range.
fn entryRange(entries: [Entry], start: int, count: int, parameterEntries: [int]) -> EntryRange:
    firstEntry: int?, mut = none
    lastEntry: int, mut = 0
    for parameterEntry in parameterEntries:
        firstEntry = match firstEntry:
            | none => parameterEntry
            | existing => existing
        lastEntry = parameterEntry + 1
    index: int, mut = 0
    for entry in entries:
        match entry.definition:
            | none => next
            | definition =>
                if definition >= start && definition < start + count:
                    firstEntry = match firstEntry:
                        | none => index
                        | existing => existing
                    lastEntry = index + 1
        index += 1
    match firstEntry:
        | none => <firstEntry: 0, lastEntry: 0>
        | found => <firstEntry: found, lastEntry: lastEntry>

fn entryIdForVariable(entries: [Entry], variable: int) -> int:
    index: int, mut = 0
    for entry in entries:
        matched := match entry.identity:
            | ExistenceIdentity::Variable(<variable: found>) =>
                match found == variable:
                    | true => true
                    | false => false
            | _ => false
        if matched && entry.version == 0:
            return index
        index += 1
    return 0

fn dataflowStartOf(hdfg: Hdfg, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(hdfg.dataflowFunctionStarts):
        | true => hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0

fn dataflowCountOf(hdfg: Hdfg, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(hdfg.dataflowFunctionCounts):
        | true => hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0

// ── enums, globals, interfaces, impls ──

fn ccrEnums(state: &mut CompilerState) -> [EnumTableEntry]:
    entries: [EnumTableEntry], mut = []
    for info in state.types.preGraph.enums:
        variants: [EnumVariant], mut = []
        for declaration in info.variants:
            payloadTypes: [int], mut = []
            payloadKind := enumPayloadKindOf(declaration)
            match payloadKind:
                | EnumPayloadKind::Record =>
                    for field in relationFieldsOf(declaration):
                        payloadTypes = [...payloadTypes, typeIdOfTypeNode(state, field, state.lowering.currentProject)]
                | EnumPayloadKind::Value =>
                    if sequenceCount(declaration.payload) == 1:
                        payloadTypes = [...payloadTypes, typeIdOfTypeNode(state, declaration.payload[0], state.lowering.currentProject)]
                | EnumPayloadKind::None => next
            variants = [...variants, <name: declaration.name, payloadKind: payloadKind, payloadTypes: payloadTypes>]
        entries = [...entries, <name: info.name, variants: variants>]
    return entries

// `V()` has no payload, `V(<x: int, ...>)` is a record payload (one slot per field), and a single non-relation type is a value
// payload. The kind and the type list must agree, which is what the writer checks.
fn enumPayloadKindOf(declaration: VariantDecl) -> EnumPayloadKind:
    return match sequenceCount(declaration.payload):
        | 0 => EnumPayloadKind::None
        | 1 =>
            match declaration.payload[0]:
                | TypeNode::Relation(<span: span, fields: fields>) => EnumPayloadKind::Record
                | _ => EnumPayloadKind::Value
        | _ => EnumPayloadKind::Record

fn relationFieldsOf(declaration: VariantDecl) -> [TypeNode]:
    fields: [TypeNode], mut = []
    if sequenceCount(declaration.payload) != 1:
        return fields
    match declaration.payload[0]:
        | TypeNode::Relation(<span: span, fields: relationFields>) =>
            for field in relationFields:
                fields = [...fields, field.type]
        | _ =>
            next
    return fields

fn ccrGlobals(state: &mut CompilerState) -> [GlobalDecl]:
    declarations: [GlobalDecl], mut = []
    for info in state.bindings.globalInfos:
        typeId := typeIdOfTypeNode(state, info.declaredType, state.lowering.currentProject)
        declarations = [...declarations, <name: info.name, typeId: typeId, initialValue: 0>]
    return declarations

fn ccrInterfaces(state: &mut CompilerState) -> [InterfaceEntry]:
    entries: [InterfaceEntry], mut = []
    for info in state.types.preGraph.interfaces:
        methods: [MethodRecord], mut = []
        for method in info.methods:
            parameterCount := sequenceCount(method.parameterTerms)
            returnTerm := match method.returnTerm:
                | none => typeTermOfRow(state, dynamicTypeRow(state))
                | found => found
            codes: [int], mut = []
            for position in 0..parameterCount:
                codes = [...codes, 0]
            methods = [...methods, <
                name: method.name
                parameterCount: parameterCount
                selfMode: method.selfMode
                returnTerm: returnTerm
                parameterTerms: method.parameterTerms
                parameterCodes: codes
            >]
        entries = [...entries, <name: info.name, genericCount: sequenceCount(info.genericNames), methods: methods>]
    return entries

fn ccrImplEdges(state: &mut CompilerState) -> [ImplEdge]:
    edges: [ImplEdge], mut = []
    for info in state.types.preGraph.implInfos:
        traitName := match info.traitName:
            | none => next
            | found => found
        typeName := match info.typeName:
            | none => next
            | found => found
        edges = [...edges, <traitName: traitName, typeName: typeName>]
    return edges

// One method-table row per impl method: the type it belongs to, the method name, and the mangled name the dispatch uses. The
// mangling is `<Type>.<method>` interned as its own string, so two impls of the same method name never collide.
fn ccrMethodEntries(state: &mut CompilerState) -> [MethodTableEntry]:
    entries: [MethodTableEntry], mut = []
    for info in state.types.preGraph.implInfos:
        typeName := match info.typeName:
            | none => next
            | found => found
        for methodName in info.methodNames:
            mangledText := internedString(state, typeName) + "." + internedString(state, methodName)
            mangledName := internString(state, mangledText)
            entries = [...entries, <typeName: typeName, methodName: methodName, mangledName: mangledName>]
    return entries

// Named types get a shape entry: the name and the term of its named row. Native entries are platform atoms (an int's atom class,
// a string's operations), so they are not produced from source.
fn ccrShapes(state: &mut CompilerState) -> [ShapeEntry]:
    entries: [ShapeEntry], mut = []
    for info in state.types.preGraph.enums:
        row := namedTypeRow(state, info.name, state.lowering.currentProject)
        entries = [...entries, <name: info.name, term: typeTermOfRow(state, row)>]
    for alias in state.types.preGraph.typeAliases:
        row := typeIdOfTypeNode(state, alias.value, alias.project)
        entries = [...entries, <name: alias.name, term: typeTermOfRow(state, row)>]
    return entries

// One metadata entry per source file: the unit records where its text came from. The value is the path as the loader knows it.
fn ccrMetadata(state: &mut CompilerState, source: &SourceManager) -> [OptionalMetadata]:
    key := internString(state, "source")
    entries: [OptionalMetadata], mut = []
    for file in source.files:
        entries = [...entries, <key: key, data: file.path>]
    return entries

// Every interned text a string constant names, in first-seen order. The writer deduplicates again, so the list here may repeat.
fn ccrStringConstants(hdfg: Hdfg) -> [int]:
    constants: [int], mut = []
    for node in hdfg.nodes:
        matched := match node.operation:
            | IROp::ConstString => true
            | _ => false
        if matched == false:
            next
        match node.operand1:
            | none => next
            | found => constants = [...constants, found]
    return ccrDistinctConstants(constants)

fn ccrSerializeUnit(unit: &CcrUnit) -> <bytes: string, digest: string>:
    writer: CcrWriter, mut = newCcrWriter()
    ccrWriteFile(&mut writer, unit)
    catch:
        | _ => return <bytes: "", digest: "">
    bytes := ccrFinish(&writer)
    return <bytes: bytes, digest: contentDigest(bytes)>

fn ccrUnitContentDigest(unit: &CcrUnit) -> string:
    return ccrSerializeUnit(&unit).digest

fn attestationComponentOf(name: string, identity: string) -> AttestationComponent:
    state := match strlen(identity) > 0:
        | true => AttestationComponentState::Present
        | false => AttestationComponentState::Missing
    return <name: name, identity: identity, state: state>

fn attestationBoolText(value: bool) -> string:
    return match value:
        | true => "true"
        | false => "false"

fn artifactAttestationText(attestation: ArtifactAttestation) -> string:
    text: string, mut = "CORE_ARTIFACT_ATTEST_V1\n"
    text = text + "compiler " + attestation.compilerIdentity + "\n"
    text = text + "source-closure " + attestation.sourceClosureKey + "\n"
    text = text + "target-profile " + attestation.targetKey + "\n"
    text = text + "mapping-plan " + attestation.mappingPlanKey + "\n"
    text = text + "mapping-receipt " + attestation.mappingReceiptKey + "\n"
    text = text + "encoding " + attestation.encodingKey + "\n"
    text = text + "ccr " + attestation.ccrDigest + "\n"
    text = text + "complete " + attestationBoolText(attestation.complete) + "\n"
    text = text + "verified " + attestationBoolText(attestation.verified) + "\n"
    text = text + "status " + attestationStatusName(attestation.status) + "\n"
    for component in attestation.components:
        componentState := match component.state:
            | AttestationComponentState::Present => "present"
            | AttestationComponentState::Missing => "missing"
        text = text + "component " + component.name + " " + componentState + " " + component.identity + "\n"
    for problem in attestation.problems:
        text = text + "problem " + problem + "\n"
    return text

fn attestationComponentNamed(attestation: &ArtifactAttestation, name: string) -> AttestationComponent?:
    for component in attestation.components:
        if strcmp(component.name, name) == 0:
            return component
    return none

fn artifactAttestationOf(compilerIdentity: string, closureIdentity: SourceClosureIdentity, target: TargetProfile, mapping: MappingPlan, receipt: MappingReceipt, encoding: EncodingInput, verification: VerificationFacts, obligations: [CsrObligation], hdfgKey: string, cirDigest: string) -> ArtifactAttestation:
    return artifactAttestationOfWithEvidence(compilerIdentity, closureIdentity, target, mapping, receipt, encoding, verification, obligations, hdfgKey, cirDigest, <targetArtifact: "", translationValidation: "", verificationKernel: "">)

fn artifactAttestationOfWithEvidence(compilerIdentity: string, closureIdentity: SourceClosureIdentity, target: TargetProfile, mapping: MappingPlan, receipt: MappingReceipt, encoding: EncodingInput, verification: VerificationFacts, obligations: [CsrObligation], hdfgKey: string, cirDigest: string, evidence: AttestationEvidence) -> ArtifactAttestation:
    sourceKey := sourceClosureIdentityKey(closureIdentity)
    targetKey := targetProfileKey(target)
    planKey := mappingPlanValueKey(mapping)
    receiptKey := mappingReceiptValueKey(receipt)
    ccrDigest := encoding.unitDigest
    csrDigest := ""
    csrValid := false
    if strlen(compilerIdentity) > 0:
        csrBytes := csrArtifactBytesFor(closureIdentity, hdfgKey, compilerIdentity, obligations)
        csrDigest = sha256Hex(csrBytes)
        csrValid = csrArtifactEnvelopeValid(csrBytes)
    components: [AttestationComponent] = [
        attestationComponentOf("compiler", compilerIdentity),
        attestationComponentOf("source-closure", sourceKey),
        attestationComponentOf("target-profile", targetKey),
        attestationComponentOf("mapping-plan", planKey),
        attestationComponentOf("mapping-receipt", receiptKey),
        attestationComponentOf("encoding", encoding.encodingKey),
        attestationComponentOf("hdfg", hdfgKey),
        attestationComponentOf("ccr", ccrDigest),
        attestationComponentOf(".cir", cirDigest),
        attestationComponentOf(".csr", csrDigest),
        attestationComponentOf("target-artifact", evidence.targetArtifact),
        attestationComponentOf("translation-validation", evidence.translationValidation),
        attestationComponentOf("verification-kernel", evidence.verificationKernel)
    ]
    problems: [string], mut = []
    complete: bool, mut = true
    for component in components:
        if component.state == AttestationComponentState::Missing:
            incomplete := "missing " + component.name
            problems = [...problems, incomplete]
            complete = false
    verified := receipt.verified && verification.mappingReceiptVerified && verification.encodingRoundTrip && sequenceCount(verification.problems) == 0 && strlen(ccrDigest) > 0 && strlen(encoding.encodingKey) > 0 && strlen(compilerIdentity) > 0 && strlen(cirDigest) > 0 && csrValid
    targetArtifactPresent := false
    translationValidationPresent := false
    verificationKernelPresent := false
    for component in components:
        if component.state == AttestationComponentState::Present:
            if strcmp(component.name, "target-artifact") == 0:
                targetArtifactPresent = true
            else if strcmp(component.name, "translation-validation") == 0:
                translationValidationPresent = true
            else if strcmp(component.name, "verification-kernel") == 0:
                verificationKernelPresent = true
    status: AttestationStatus, mut = AttestationStatus::Incomplete
    if verified:
        status = AttestationStatus::ComponentsVerified
        if targetArtifactPresent && translationValidationPresent:
            status = AttestationStatus::TranslationValidated
            if complete && verificationKernelPresent:
                status = AttestationStatus::FullyVerified
    return <
        compilerIdentity: compilerIdentity
        sourceClosureKey: sourceKey
        targetKey: targetKey
        mappingPlanKey: planKey
        mappingReceiptKey: receiptKey
        encodingKey: encoding.encodingKey
        ccrDigest: ccrDigest
        components: components
        status: status
        complete: complete
        verified: verified
        problems: problems
    >
