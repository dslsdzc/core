// === cli_selftests.cr ===
// Diagnostic-registry and hash-map selftest commands.

fn runDiagnosticSelftest() -> ExitStatus:
    problems := validateDiagnosticCodes()
    for problem in problems:
        writeErr("diagnostic registry: " + problem + "\n")
    state: CompilerState, mut = emptyCompilerState()
    file := 0
    span: Span = <start: <file: file, line: 2, column: 1>, end: <file: file, line: 2, column: 7>>
    sample := diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpected, "expected an expression", span)
    source: SourceManager, mut = <files: [], main: none, prelude: none>
    sourceAddFile(&mut source, "selftest_diagnostic.cr", "fn main() -> int:\n    return 0\n", 0)
    rendered := renderDiagnostic(&source, sample)
    writeOut(rendered)
    if sequenceCount(problems) == 0:
        return ExitStatus::Success
    return ExitStatus::Failure

fn hashmapIntIs(value: int?, expected: int) -> bool:
    return match value:
        | none => false
        | found => found == expected

fn hashmapIntAbsent(value: int?) -> bool:
    return match value:
        | none => true
        | found => false

fn runHashmapSelftest() -> ExitStatus:
    failures := hashmapSelftestFailures()
    if sequenceCount(failures) == 0:
        writeOut("hashmap: ok\n")
        return ExitStatus::Success
    for failure in failures:
        writeErr("hashmap: " + failure + "\n")
    return ExitStatus::Failure

fn hashmapSelftestFailures() -> [string]:
    failures: [string], mut = []
    if strcmp(sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad") != 0:
        failures = [...failures, "SHA-256 known-answer vector mismatch"]
    // Persistent value semantics: inserting into a derived map must not change
    // the original map.
    original := intMap()
    derived := intMapPut(original, 1, 10)
    if hashmapIntAbsent(intMapGet(&original, 1)) == false:
        failures = [...failures, "IntMap mutated the original map"]
    if hashmapIntIs(intMapGet(&derived, 1), 10) == false:
        failures = [...failures, "IntMap did not return the inserted value"]
    current: IntMap, mut = intMap()
    for i in 0..100:
        current = intMapPut(current, i, i * 2)
    if intMapSize(&current) != 100:
        failures = [...failures, "IntMap size after 100 inserts"]
    if hashmapIntIs(intMapGet(&current, 99), 198) == false:
        failures = [...failures, "IntMap lookup after growth"]
    current = intMapRemove(current, 50)
    if intMapHas(&current, 50):
        failures = [...failures, "IntMap remove"]
    if intMapSize(&current) != 99:
        failures = [...failures, "IntMap size after remove"]

    linear: MutableIntMap, mut = linearProbingIntMap()
    for i in 0..64:
        linearProbingIntMapPut(&mut linear, i, i * 3)
    for i in 0..64:
        if hashmapIntIs(linearProbingIntMapGet(&linear, i), i * 3) == false:
            failures = [...failures, "linear probing lookup"]
    linearProbingIntMapRemove(&mut linear, 7)
    if linearProbingIntMapHas(&linear, 7):
        failures = [...failures, "linear probing remove"]

    robin: RobinHoodIntMap, mut = robinHoodIntMap()
    for i in 0..64:
        robinHoodIntMapPut(&mut robin, i, i * 5)
    for i in 0..64:
        if hashmapIntIs(robinHoodIntMapGet(&robin, i), i * 5) == false:
            failures = [...failures, "robin hood lookup"]
    robinHoodIntMapRemove(&mut robin, 5)
    if robinHoodIntMapHas(&robin, 5):
        failures = [...failures, "robin hood remove"]
    if hashmapIntIs(robinHoodIntMapGet(&robin, 6), 30) == false:
        failures = [...failures, "robin hood backward shift"]

    cuckoo: CuckooIntMap, mut = cuckooIntMap()
    for i in 0..64:
        cuckooIntMapPut(&mut cuckoo, i, i * 7)
    for i in 0..64:
        if hashmapIntIs(cuckooIntMapGet(&cuckoo, i), i * 7) == false:
            failures = [...failures, "cuckoo lookup"]
    cuckooIntMapRemove(&mut cuckoo, 9)
    if cuckooIntMapHas(&cuckoo, 9):
        failures = [...failures, "cuckoo remove"]

    hop: HopscotchIntMap, mut = hopscotchIntMap()
    for i in 0..64:
        hopscotchIntMapPut(&mut hop, i, i * 11)
    for i in 0..64:
        if hashmapIntIs(hopscotchIntMapGet(&hop, i), i * 11) == false:
            failures = [...failures, "hopscotch lookup"]
    hopscotchIntMapRemove(&mut hop, 12)
    if hopscotchIntMapHas(&hop, 12):
        failures = [...failures, "hopscotch remove"]

    chained: ChainingIntMap, mut = chainingIntMap()
    for i in 0..64:
        chainingIntMapPut(&mut chained, i, i * 13)
    for i in 0..64:
        if hashmapIntIs(chainingIntMapGet(&chained, i), i * 13) == false:
            failures = [...failures, "chaining lookup"]
    chainingIntMapRemove(&mut chained, 3)
    if chainingIntMapHas(&chained, 3):
        failures = [...failures, "chaining remove"]

    perfectKeys: [int], mut = []
    perfectValues: [int], mut = []
    for i in 0..32:
        perfectKeys = [...perfectKeys, i]
        perfectValues = [...perfectValues, i * 17]
    perfect := perfectIntMapBuild(perfectKeys, perfectValues)
    if perfectIntMapSize(&perfect) != 32:
        failures = [...failures, "perfect hash size"]
    for i in 0..32:
        if hashmapIntIs(perfectIntMapGet(&perfect, i), i * 17) == false:
            failures = [...failures, "perfect hash lookup"]
    if hashmapIntAbsent(perfectIntMapGet(&perfect, 1000)) == false:
        failures = [...failures, "perfect hash missing key"]
    return failures
