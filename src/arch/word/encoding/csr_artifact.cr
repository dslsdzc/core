// === csr_artifact.cr ===
// A minimal CSR1 envelope for a source closure with no extracted
// verification obligations. The CSR writer deliberately emits only the
// mandatory sections: META and one module-name string in STRS. Every
// obligation-carrying section is present with record_count 0. This is a valid
// zero-VC CSR1 artifact, not a claim that an unrepresented obligation exists.
//
// SHA-256 comes from stdlib/crypto.cr, whose byte contract is fixed by the
// CSR1 format.

fn csrU32Bytes(value: int) -> string:
    // alloc(n) includes the trailing terminator in its header count, so a
    // buffer observable with strlen == 4 needs five allocated bytes.
    buffer := alloc(5)
    encodeField(buffer, 0, value, littleEndianField(4))
    encodeField(buffer, 4, 0, littleEndianField(1))
    return buffer

fn csrU64Bytes(value: int) -> string:
    buffer := alloc(9)
    encodeField(buffer, 0, value, littleEndianField(8))
    encodeField(buffer, 8, 0, littleEndianField(1))
    return buffer

fn csrZeros(count: int) -> string:
    if count <= 0:
        return ""
    buffer := alloc(count + 1)
    for index in 0..count:
        encodeField(buffer, index, 0, littleEndianField(1))
    encodeField(buffer, count, 0, littleEndianField(1))
    return buffer

fn csrAlign8(value: int) -> int:
    return ((value + 7) / 8) * 8

fn csrDirectoryEntryWithFlags(tag: string, flags: int, offset: int, size: int, recordCount: int) -> string:
    return tag + csrU32Bytes(flags) + csrU64Bytes(offset) + csrU64Bytes(size) + csrU32Bytes(recordCount) + csrU32Bytes(0)

fn csrDirectoryEntry(tag: string, offset: int, size: int, recordCount: int) -> string:
    return csrDirectoryEntryWithFlags(tag, 1, offset, size, recordCount)

fn csrModuleNameOf(identity: SourceClosureIdentity) -> string:
    if sequenceCount(identity.roots) > 0:
        return identity.roots[0]
    return "module"

fn csrHasDirectives(nodes: [DFNode]) -> bool:
    for node in nodes:
        if node.operation == IROp::Directive:
            return true
    return false


fn csrU16Bytes(value: int) -> string:
    buffer := alloc(3)
    encodeField(buffer, 0, value, littleEndianField(2))
    encodeField(buffer, 2, 0, littleEndianField(1))
    return buffer

fn csrByte(value: int) -> string:
    buffer := alloc(2)
    encodeField(buffer, 0, value, littleEndianField(1))
    encodeField(buffer, 1, 0, littleEndianField(1))
    return buffer

fn csrJoinParts(parts: [string], start: int, end: int) -> string:
    if start >= end:
        return ""
    if end - start == 1:
        return parts[start]
    middle := (start + end) / 2
    return csrJoinParts(parts, start, middle) + csrJoinParts(parts, middle, end)

fn csrMergeSortedStrings(left: [string], right: [string]) -> [string]:
    merged: [string], mut = []
    leftIndex: int, mut = 0
    rightIndex: int, mut = 0
    leftCount := sequenceCount(left)
    rightCount := sequenceCount(right)
    while leftIndex < leftCount && rightIndex < rightCount:
        if strcmp(left[leftIndex], right[rightIndex]) <= 0:
            merged = [...merged, left[leftIndex]]
            leftIndex += 1
        else:
            merged = [...merged, right[rightIndex]]
            rightIndex += 1
    while leftIndex < leftCount:
        merged = [...merged, left[leftIndex]]
        leftIndex += 1
    while rightIndex < rightCount:
        merged = [...merged, right[rightIndex]]
        rightIndex += 1
    return merged

fn csrSortStrings(values: [string]) -> [string]:
    count := sequenceCount(values)
    if count <= 1:
        return values
    middle := count / 2
    left: [string], mut = []
    right: [string], mut = []
    index: int, mut = 0
    for value in values:
        if index < middle:
            left = [...left, value]
        else:
            right = [...right, value]
        index += 1
    return csrMergeSortedStrings(csrSortStrings(left), csrSortStrings(right))

fn csrStringSortedUnique(values: [string]) -> [string]:
    sorted := csrSortStrings(values)
    unique: [string], mut = []
    for value in sorted:
        if sequenceCount(unique) == 0 || strcmp(unique[sequenceCount(unique) - 1], value) != 0:
            unique = [...unique, value]
    return unique

fn csrStringIndex(strings: [string], value: string) -> int:
    low: int, mut = 0
    high: int, mut = sequenceCount(strings) - 1
    while low <= high:
        middle := (low + high) / 2
        comparison := strcmp(strings[middle], value)
        if comparison == 0:
            return middle
        if comparison < 0:
            low = middle + 1
        else:
            high = middle - 1
    return -1

fn csrStringData(strings: [string]) -> string:
    parts: [string], mut = []
    for value in strings:
        parts = [...parts, csrU32Bytes(strlen(value)) + value]
    return csrJoinParts(parts, 0, sequenceCount(parts))

fn csrDirectiveCount(nodes: [DFNode]) -> int:
    count: int, mut = 0
    for node in nodes:
        if node.operation == IROp::Directive:
            count += 1
    return count

fn csrDirectiveText(nodeIndex: int, node: DFNode) -> string:
    kind := match node.auxiliary:
        | none => -1
        | found => found
    return "directive:" + intStr(kind) + ":" + intStr(nodeIndex)

fn csrConstraintSourceText(constraint: &ConstraintFact) -> string:
    base := "directive:" + intStr(constraint.kind) + ":" + intStr(constraint.nodeIndex)
    return match constraint.sourceSpan:
        | none => base
        | found => base + "@" + intStr(found.start.line) + ":" + intStr(found.start.column)

fn csrSourceOffsetOfFile(file: ManagedSourceFile, targetLine: int, targetColumn: int) -> int:
    if targetLine <= 0 || targetColumn <= 0:
        return 0
    starts := file.lineStarts
    if targetLine > sequenceCount(starts):
        return 0
    start := starts[targetLine - 1]
    textLength := strlen(file.text)
    if start < 0 || start > textLength:
        return 0
    end := textLength
    if targetLine < sequenceCount(starts):
        end = starts[targetLine]
        if end < start:
            return 0
    lineText := substr(file.text, start, end - start)
    column: int, mut = 1
    offset: int, mut = start
    for character in lineText:
        if column == targetColumn:
            return offset
        offset += strlen(character)
        if character == "\n":
            return 0
        column += 1
    if column == targetColumn:
        return offset
    return 0

fn csrSourcePathOf(source: &SourceManager, span: Span?) -> string:
    path := match span:
        | none => ""
        | found =>
            if found.start.file < 0 || found.start.file >= sequenceCount(source.files):
                ""
            else:
                source.files[found.start.file].path
    // CSR1 requires project-root-relative paths. An absolute host path is
    // deliberately omitted rather than leaking machine-local identity.
    if strlen(path) > 0 && byteLoad(path, 0) == 47:
        return ""
    return path

fn csrSourceDigestOf(source: &SourceManager, span: Span?, path: string, fileDigests: [string]) -> string:
    if strlen(path) == 0:
        return ""
    return match span:
        | none => ""
        | found =>
            file := found.start.file
            if file < 0 || file >= sequenceCount(fileDigests) || file >= sequenceCount(source.files):
                ""
            else:
                fileDigests[file]

fn csrSourceStartOf(source: &SourceManager, span: Span?, path: string) -> int:
    if strlen(path) == 0:
        return 0
    return match span:
        | none => 0
        | found =>
            if found.start.file < 0 || found.start.file >= sequenceCount(source.files):
                0
            else:
                csrSourceOffsetOfFile(source.files[found.start.file], found.start.line, found.start.column)

fn csrSourceEndOf(source: &SourceManager, span: Span?, path: string) -> int:
    if strlen(path) == 0:
        return 0
    return match span:
        | none => 0
        | found =>
            if found.end.file < 0 || found.end.file >= sequenceCount(source.files):
                0
            else:
                csrSourceOffsetOfFile(source.files[found.end.file], found.end.line, found.end.column)

fn csrSpanStartLineOf(span: Span?, path: string) -> int:
    if strlen(path) == 0:
        return 0
    return match span:
        | none => 0
        | found => found.start.line

fn csrSpanStartColumnOf(span: Span?, path: string) -> int:
    if strlen(path) == 0:
        return 0
    return match span:
        | none => 0
        | found => found.start.column

fn csrSpanEndLineOf(span: Span?, path: string) -> int:
    if strlen(path) == 0:
        return 0
    return match span:
        | none => 0
        | found => found.end.line

fn csrSpanEndColumnOf(span: Span?, path: string) -> int:
    if strlen(path) == 0:
        return 0
    return match span:
        | none => 0
        | found => found.end.column

fn csrDirectiveObligationsOf(constraints: &ConstraintFacts, source: &SourceManager, fileDigests: [string]) -> [CsrObligation]:
    obligations: [CsrObligation], mut = []
    for constraint in constraints.constraints:
        sourcePath := csrSourcePathOf(source, constraint.sourceSpan)
        obligations = [...obligations, <
            text: csrConstraintSourceText(&constraint)
            reason: "verification directive lowering is not implemented; recorded as an unsupported obligation"
            kind: 16
            origin: 0
            scope: 3
            nodeIndex: constraint.nodeIndex
            generator: "corec-csr"
            sourcePath: sourcePath
            sourceDigest: csrSourceDigestOf(source, constraint.sourceSpan, sourcePath, fileDigests)
            sourceStart: csrSourceStartOf(source, constraint.sourceSpan, sourcePath)
            sourceEnd: csrSourceEndOf(source, constraint.sourceSpan, sourcePath)
            startLine: csrSpanStartLineOf(constraint.sourceSpan, sourcePath)
            startColumn: csrSpanStartColumnOf(constraint.sourceSpan, sourcePath)
            endLine: csrSpanEndLineOf(constraint.sourceSpan, sourcePath)
            endColumn: csrSpanEndColumnOf(constraint.sourceSpan, sourcePath)
        >]
    return obligations

fn csrJoinInts(values: [int]) -> string:
    text := ""
    index: int, mut = 0
    for value in values:
        if index > 0:
            text = text + ","
        text = text + intStr(value)
        index += 1
    return text

fn csrDeterminismText(status: PropertyDeterminism) -> string:
    return match status:
        | PropertyDeterminism::Deterministic => "deterministic"
        | PropertyDeterminism::Nondeterministic => "nondeterministic"
        | _ => ""

fn csrResourceBoundText(bound: PropertyResourceBound) -> string:
    return match bound:
        | PropertyResourceBound::Bounded => "bounded"
        | PropertyResourceBound::Unbounded => "unbounded"
        | _ => ""

fn csrAliasStateText(state: PropertyAliasState) -> string:
    return match state:
        | PropertyAliasState::Disjoint => "disjoint"
        | PropertyAliasState::MayAlias => "may-alias"
        | PropertyAliasState::MustAlias => "must-alias"
        | _ => ""

fn csrEffectTailText(tail: RowTail) -> string:
    return match tail:
        | RowTail::Closed => "closed"
        | RowTail::Variable(<variable: variable>) => "variable:" + intStr(variable)
        | RowTail::Top => "top"

fn csrInferredObligation(text: string) -> CsrObligation:
    return <
        text: text
        reason: "compiler-inferred property is recorded as an unsupported obligation; no kernel certificate is produced yet"
        kind: 7
        origin: 1
        scope: 0
        nodeIndex: -1
        generator: "corec-property"
        sourcePath: ""
        sourceDigest: ""
        sourceStart: 0
        sourceEnd: 0
        startLine: 0
        startColumn: 0
        endLine: 0
        endColumn: 0
    >

fn csrInferredObligationAt(state: &CompilerState, source: &SourceManager, text: string, functionIndex: int, fileDigests: [string]) -> CsrObligation:
    span: Span?, mut = none
    if functionIndex >= 0 && functionIndex < sequenceCount(state.types.preGraph.functions):
        span = state.types.preGraph.functions[functionIndex].span
    sourcePath := csrSourcePathOf(source, span)
    return <
        text: text
        reason: "compiler-inferred property is recorded as an unsupported obligation; no kernel certificate is produced yet"
        kind: 7
        origin: 1
        scope: 0
        nodeIndex: -1
        generator: "corec-property"
        sourcePath: sourcePath
        sourceDigest: csrSourceDigestOf(source, span, sourcePath, fileDigests)
        sourceStart: csrSourceStartOf(source, span, sourcePath)
        sourceEnd: csrSourceEndOf(source, span, sourcePath)
        startLine: csrSpanStartLineOf(span, sourcePath)
        startColumn: csrSpanStartColumnOf(span, sourcePath)
        endLine: csrSpanEndLineOf(span, sourcePath)
        endColumn: csrSpanEndColumnOf(span, sourcePath)
    >

fn csrFunctionIsBuiltin(state: &CompilerState, functionIndex: int) -> bool:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return false
    info := state.types.preGraph.functions[functionIndex]
    // Bodiless functions are contracts (prelude/runtime/extern), not
    // compiler-inferred bodies; their properties come from declarations.
    return info.builtin || info.bodiless

fn csrPointerOwnerFunctionOf(property: &PropertyFacts, variable: int) -> int?:
    // Property pointer facts are emitted in variable order and have one row per
    // variable. A binary search avoids scanning all pointers for every alias.
    low: int, mut = 0
    high: int, mut = sequenceCount(property.pointers) - 1
    while low <= high:
        middle := (low + high) / 2
        pointer := property.pointers[middle]
        if variable < pointer.variable:
            high = middle - 1
        else if variable > pointer.variable:
            low = middle + 1
        else:
            return pointer.functionIndex
    return none

fn csrInferredPropertyObligationsOf(state: &CompilerState, property: &PropertyFacts, source: &SourceManager, fileDigests: [string]) -> [CsrObligation]:
    obligations: [CsrObligation], mut = []
    for fact in property.determinism:
        if csrFunctionIsBuiltin(state, fact.functionIndex):
            next
        status := csrDeterminismText(fact.status)
        if strlen(status) > 0:
            obligations = [...obligations, csrInferredObligationAt(state, source, "inferred:determinism:function=" + intStr(fact.functionIndex) + ":" + status, fact.functionIndex, fileDigests)]
    for fact in property.resources:
        if csrFunctionIsBuiltin(state, fact.functionIndex):
            next
        bound := csrResourceBoundText(fact.bound)
        if strlen(bound) > 0:
            obligations = [...obligations, csrInferredObligationAt(state, source, "inferred:resource:function=" + intStr(fact.functionIndex) + ":" + bound, fact.functionIndex, fileDigests)]
    index: int, mut = 0
    for pure in property.functionPurity:
        if csrFunctionIsBuiltin(state, index) == false:
            status := match pure:
                | true => "pure"
                | false => "impure"
            obligations = [...obligations, csrInferredObligationAt(state, source, "inferred:purity:function=" + intStr(index) + ":" + status, index, fileDigests)]
        index += 1
    effectIndex: int, mut = 0
    for row in property.graphFunctionEffects:
        tailText := csrEffectTailText(row.tail)
        if csrFunctionIsBuiltin(state, effectIndex) == false && (sequenceCount(row.members) > 0 || strcmp(tailText, "closed") != 0):
            effectText := "inferred:effects:function=" + intStr(effectIndex)
            effectText = effectText + ":members=" + intStr(sequenceCount(row.members)) + ":tail=" + tailText
            obligations = [...obligations, csrInferredObligationAt(state, source, effectText, effectIndex, fileDigests)]
        effectIndex += 1
    for pointer in property.pointers:
        ownedByBuiltin := match pointer.functionIndex:
            | none => false
            | found => csrFunctionIsBuiltin(state, found)
        if ownedByBuiltin == false && sequenceCount(pointer.pointsTo) > 0:
            pointerText := "inferred:points-to:variable=" + intStr(pointer.variable) + ":targets=" + csrJoinInts(pointer.pointsTo)
            pointerObligation := match pointer.functionIndex:
                | none => csrInferredObligation(pointerText)
                | found => csrInferredObligationAt(state, source, pointerText, found, fileDigests)
            obligations = [...obligations, pointerObligation]
    for alias in property.pointerAliases:
        aliasState := csrAliasStateText(alias.state)
        if strlen(aliasState) > 0:
            aliasText := "inferred:alias:left=" + intStr(alias.left) + ":right=" + intStr(alias.right) + ":" + aliasState
            aliasFunction := csrPointerOwnerFunctionOf(property, alias.left)
            if aliasFunction == none:
                aliasFunction = csrPointerOwnerFunctionOf(property, alias.right)
            aliasObligation := match aliasFunction:
                | none => csrInferredObligation(aliasText)
                | found => csrInferredObligationAt(state, source, aliasText, found, fileDigests)
            obligations = [...obligations, aliasObligation]
    for space in property.solutionSpaces:
        owner := match space.ownerFunction:
            | none => -1
            | found => found
        ownedByBuiltin := false
        match space.ownerFunction:
            | none => ownedByBuiltin = false
            | found => ownedByBuiltin = csrFunctionIsBuiltin(state, found)
        if ownedByBuiltin == false:
            text := "inferred:solution-space:region=" + intStr(space.region) + ":owner=" + intStr(owner)
            text = text + ":unknown=" + intStr(space.unknownValueCount) + ":constraints=" + intStr(space.constraints)
            spaceObligation := match space.ownerFunction:
                | none => csrInferredObligation(text)
                | found => csrInferredObligationAt(state, source, text, found, fileDigests)
            obligations = [...obligations, spaceObligation]
    return obligations

fn csrObligationsOf(state: &CompilerState, property: &PropertyFacts, constraints: &ConstraintFacts, source: &SourceManager) -> [CsrObligation]:
    fileDigests: [string], mut = []
    for file in source.files:
        fileDigests = [...fileDigests, sha256(file.text)]
    return [...csrDirectiveObligationsOf(constraints, source, fileDigests), ...csrInferredPropertyObligationsOf(state, property, source, fileDigests)]

fn csrArtifactBytesOf(moduleName: string, sourceKey: string, graphKey: string, compilerIdentity: string, obligations: [CsrObligation]) -> string:
    name := moduleName
    if strlen(name) == 0:
        name = "module"
    package := sha256("CORE-ADHOC-PACKAGE-1" + name)
    moduleId := sha256("CORE-MODULE-1" + package + csrU32Bytes(strlen(name)) + name)
    sourceDigest := sha256(sourceKey)
    graphDigest := sha256(graphKey)
    compilerDigest := sha256(compilerIdentity)
    vcGeneratorId := sha256(compilerIdentity + "|corec-csr-obligation-generator-v1")
    zero32 := csrZeros(32)
    stringsInput: [string], mut = [name]
    for obligation in obligations:
        stringsInput = [...stringsInput, obligation.text, obligation.reason, obligation.generator]
        if strlen(obligation.sourcePath) > 0:
            stringsInput = [...stringsInput, obligation.sourcePath]
    if sequenceCount(obligations) > 0:
        stringsInput = [...stringsInput, "unsupported-obligation"]
    strings := csrStringSortedUnique(stringsInput)
    moduleNameIdx := csrStringIndex(strings, name)
    meta := moduleId + sourceDigest + graphDigest + compilerDigest
    meta = meta + vcGeneratorId + zero32 + zero32
    meta = meta + csrU32Bytes(6) + csrU32Bytes(13) + csrU32Bytes(1) + csrU32Bytes(1)
    meta = meta + csrU32Bytes(moduleNameIdx) + csrU32Bytes(0) + csrU64Bytes(0)
    strsData := csrStringData(strings)
    typeData := ""
    ctxtData := ""
    termParts: [string], mut = []
    provParts: [string], mut = []
    oblgParts: [string], mut = []
    diagParts: [string], mut = []
    diagnosticCodeIdx := csrStringIndex(strings, "unsupported-obligation")
    ctxDigest := sha256("CORE-CSR-CTX-1" + "ctx()")
    for obligationIndex in 0..sequenceCount(obligations):
        obligation := obligations[obligationIndex]
        sourceIdx := csrStringIndex(strings, obligation.text)
        reasonIdx := csrStringIndex(strings, obligation.reason)
        generatorIdx := csrStringIndex(strings, obligation.generator)
        payload := csrU32Bytes(sourceIdx) + csrU32Bytes(reasonIdx)
        termChunk: string, mut = csrU32Bytes(32)
        termChunk = termChunk + csrU32Bytes(obligationIndex) + csrU16Bytes(40) + csrU16Bytes(0)
        termChunk = termChunk + csrU32Bytes(0) + csrU32Bytes(0) + csrU32Bytes(8) + payload
        termParts = [...termParts, termChunk]
        sourcePathIdx := match strlen(obligation.sourcePath) > 0:
            | true => csrStringIndex(strings, obligation.sourcePath)
            | false => 4294967295
        sourceDigestBytes := match strlen(obligation.sourceDigest) == 32:
            | true => obligation.sourceDigest
            | false => zero32
        propDigest := sha256("CORE-CSR-PROP-1" + "opaque:bool:" + hexEncode(payload))
        obligationId := sha256("CORE-CSR-VC-1" + moduleId + graphDigest + csrU16Bytes(obligation.kind) + propDigest + ctxDigest + csrU32Bytes(0) + csrU32Bytes(0) + zero32 + vcGeneratorId)
        provChunk: string, mut = csrU32Bytes(140) + csrU32Bytes(obligationIndex)
        provChunk = provChunk + csrU16Bytes(obligation.origin) + csrU16Bytes(obligation.scope)
        provChunk = provChunk + csrU32Bytes(sourcePathIdx) + csrU32Bytes(generatorIdx)
        provChunk = provChunk + sourceDigestBytes + csrU64Bytes(obligation.sourceStart) + csrU64Bytes(obligation.sourceEnd)
        provChunk = provChunk + csrU32Bytes(obligation.startLine) + csrU32Bytes(obligation.startColumn) + csrU32Bytes(obligation.endLine) + csrU32Bytes(obligation.endColumn)
        provChunk = provChunk + graphDigest + csrU32Bytes(4294967295)
        nodeLocalId := match obligation.nodeIndex >= 0:
            | true => obligation.nodeIndex
            | false => 4294967295
        provChunk = provChunk + csrU64Bytes(4294967295) + csrU64Bytes(nodeLocalId)
        provChunk = provChunk + csrU32Bytes(0)
        provParts = [...provParts, provChunk]
        oblgChunk: string, mut = csrU32Bytes(112) + obligationId
        oblgChunk = oblgChunk + csrU16Bytes(obligation.kind) + csrByte(3) + csrByte(3) + csrByte(1) + csrByte(0)
        oblgChunk = oblgChunk + csrU16Bytes(0)
        oblgChunk = oblgChunk + csrU32Bytes(obligationIndex) + csrU32Bytes(0) + csrU32Bytes(obligationIndex)
        oblgChunk = oblgChunk + csrU32Bytes(0) + csrU32Bytes(0) + csrU32Bytes(4294967295)
        oblgChunk = oblgChunk + zero32 + csrZeros(12)
        oblgParts = [...oblgParts, oblgChunk]
        diagChunk: string, mut = csrU32Bytes(28) + csrU32Bytes(obligationIndex)
        diagChunk = diagChunk + csrU16Bytes(3) + csrU16Bytes(1)
        diagChunk = diagChunk + csrU32Bytes(diagnosticCodeIdx) + csrU32Bytes(reasonIdx)
        diagChunk = diagChunk + csrU32Bytes(4294967295) + csrU32Bytes(0)
        diagParts = [...diagParts, diagChunk]
    termData := csrJoinParts(termParts, 0, sequenceCount(termParts))
    provData := csrJoinParts(provParts, 0, sequenceCount(provParts))
    oblgData := csrJoinParts(oblgParts, 0, sequenceCount(oblgParts))
    diagData := csrJoinParts(diagParts, 0, sequenceCount(diagParts))
    if sequenceCount(obligations) > 0:
        typeData = csrU32Bytes(20) + csrU32Bytes(0) + csrU16Bytes(0) + csrU16Bytes(0) + csrU32Bytes(0) + csrU32Bytes(0)
        ctxtData = csrU32Bytes(16) + csrU32Bytes(0) + csrU32Bytes(0) + csrU32Bytes(0)
    contextCount := match sequenceCount(obligations) > 0:
        | true => 1
        | false => 0
    offset := 464
    certOffset := offset
    certData := ""
    ctxtOffset := offset
    offset += strlen(ctxtData)
    offset = csrAlign8(offset)
    depsOffset := offset
    diagOffset := offset
    offset += strlen(diagData)
    offset = csrAlign8(offset)
    metaOffset := offset
    offset += strlen(meta)
    oblgOffset := offset
    offset += strlen(oblgData)
    offset = csrAlign8(offset)
    provOffset := offset
    offset += strlen(provData)
    offset = csrAlign8(offset)
    strsOffset := offset
    offset += strlen(strsData)
    offset = csrAlign8(offset)
    symbOffset := offset
    termOffset := offset
    offset += strlen(termData)
    offset = csrAlign8(offset)
    trstOffset := offset
    typeOffset := offset
    offset += strlen(typeData)
    fileSize := offset
    directory := ""
    directory = directory + csrDirectoryEntry("CERT", certOffset, strlen(certData), 0)
    directory = directory + csrDirectoryEntry("CTXT", ctxtOffset, strlen(ctxtData), contextCount)
    directory = directory + csrDirectoryEntry("DEPS", depsOffset, 0, 0)
    directory = directory + csrDirectoryEntryWithFlags("DIAG", 0, diagOffset, strlen(diagData), sequenceCount(obligations))
    directory = directory + csrDirectoryEntry("META", metaOffset, 256, 1)
    directory = directory + csrDirectoryEntry("OBLG", oblgOffset, strlen(oblgData), sequenceCount(obligations))
    directory = directory + csrDirectoryEntry("PROV", provOffset, strlen(provData), sequenceCount(obligations))
    directory = directory + csrDirectoryEntry("STRS", strsOffset, strlen(strsData), sequenceCount(strings))
    directory = directory + csrDirectoryEntry("SYMB", symbOffset, 0, 0)
    directory = directory + csrDirectoryEntry("TERM", termOffset, strlen(termData), sequenceCount(obligations))
    directory = directory + csrDirectoryEntry("TRST", trstOffset, 0, 0)
    directory = directory + csrDirectoryEntry("TYPE", typeOffset, strlen(typeData), contextCount)
    body := ""
    body = body + certData
    body = body + csrZeros(ctxtOffset - 464 - strlen(body)) + ctxtData
    body = body + csrZeros(depsOffset - 464 - strlen(body))
    body = body + csrZeros(diagOffset - 464 - strlen(body)) + diagData
    body = body + csrZeros(metaOffset - 464 - strlen(body)) + meta
    body = body + csrZeros(oblgOffset - 464 - strlen(body)) + oblgData
    body = body + csrZeros(provOffset - 464 - strlen(body)) + provData
    body = body + csrZeros(strsOffset - 464 - strlen(body)) + strsData
    body = body + csrZeros(termOffset - 464 - strlen(body)) + termData
    body = body + csrZeros(typeOffset - 464 - strlen(body)) + typeData
    body = body + csrZeros(fileSize - 464 - strlen(body))
    bodyDigest := sha256(directory + body)
    header := "CSR1" + csrU32Bytes(65536) + csrU32Bytes(80) + csrU32Bytes(12)
    header = header + csrU32Bytes(0) + csrU32Bytes(0)
    header = header + csrU64Bytes(fileSize) + csrU64Bytes(80) + csrU64Bytes(384) + bodyDigest
    return header + directory + body

fn csrArtifactEnvelopeValid(bytes: string) -> bool:
    if strlen(bytes) < 464:
        return false
    if strcmp(substr(bytes, 0, 4), "CSR1") != 0:
        return false
    version := decodeField(bytes, 4, littleEndianField(4))
    headerSize := decodeField(bytes, 8, littleEndianField(4))
    sectionCount := decodeField(bytes, 12, littleEndianField(4))
    fileSize := decodeField(bytes, 24, littleEndianField(8))
    directoryOffset := decodeField(bytes, 32, littleEndianField(8))
    directorySize := decodeField(bytes, 40, littleEndianField(8))
    if version != 65536 || headerSize != 80 || sectionCount != 12:
        return false
    if fileSize != strlen(bytes) || directoryOffset != 80 || directorySize != 384:
        return false
    storedDigest := hexEncode(substr(bytes, 48, 32))
    actualDigest := sha256Hex(substr(bytes, 80, strlen(bytes) - 80))
    return strcmp(storedDigest, actualDigest) == 0

fn csrArtifactBytesFor(identity: SourceClosureIdentity, hdfgKey: string, compilerIdentity: string, obligations: [CsrObligation]) -> string:
    return csrArtifactBytesOf(csrModuleNameOf(identity), sourceClosureIdentityKey(identity), hdfgKey, compilerIdentity, obligations)

fn csrArtifactDigestFor(identity: SourceClosureIdentity, hdfgKey: string, compilerIdentity: string, obligations: [CsrObligation]) -> string:
    return sha256Hex(csrArtifactBytesFor(identity, hdfgKey, compilerIdentity, obligations))
