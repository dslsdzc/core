// === pipeline.cr ===
// The frontend as one callable path: sources in, a resolved project out.
//
// Each stage below is already written; this file only decides the order and what state flows between the stages. The
// order is the model's own: a file is parsed before its module path is known, its module path is known before
// declarations can be registered in a scope, scopes exist before bodies are resolved, and bodies are resolved before
// their error summaries mean anything.
//
// State is threaded by value. `CompilerState` is a record of sequences and interned strings, so passing it costs a copy of
// the record, not of the data; returning it keeps the "one owner, no globals" rule that the rest of the frontend uses.

import @std fmt
import @std os
import @std clock
import @os osStorage
import imports
import lexer
import lower
import parse
import project_graph
import resolution
import source

// One source file to compile.
type ProjectFile = <
    path: string
    text: string
>

// The outcome of one project: its graphs, and every diagnostic produced on the way.
type ProjectBuild = <
    state: CompilerState
    source: SourceManager
    syntax: SyntaxFacts
    graph: GraphFacts
    // Verification constraints extracted from HDFG directives.
    constraints: ConstraintFacts
    // Verification obligations derived from constraints and properties.
    obligations: VerificationObligations
    // Post-graph type facts; owned by the build, not CompilerState.
    typePost: PostGraphTypeFacts
    graphs: Graphs
    diagnostics: [Diagnostic]
    // The source closure and its identity (R3 SourceClosure typed result).
    closure: SourceClosure
    closureIdentity: SourceClosureIdentity
    // The fact/dependency scheduler state for the stage plan that built this result.
    scheduler: Scheduler
    // The target profile supplied by the driver for this compilation.
    targetProfile: TargetProfile
    // The mapping authorities (empty when the mapping stages did not run).
    mapping: MappingPlan
    mappingReceipt: MappingReceipt
    // The existence lattice authority (empty when Settlement did not run).
    existence: ExistenceLattice
    // Effect/purity facts derived from the graph.
    property: PropertyFacts
    // Stage/scope completeness barriers produced by the pipeline.
    completeness: CompletenessFacts
    // The encoding result; an empty value when the Encoding stage was not requested.
    encodingInput: EncodingInput
    // Compiler-internal verification of the encoded unit and mapping receipt.
    verification: VerificationFacts
    // The independent manifest of the artifacts this build can attest. It is an
    // empty value when the Attestation stage is not part of the plan.
    attestation: ArtifactAttestation
    // The canonical .cir text computed once by Attestation; CLI artifact writes
    // consume this instead of rebuilding the same large text.
    cirText: string
>

type MaterializedFact = <
    key: FactKey
    valueKey: string
>

// The mutable pieces shared by the stage tasks: the working state, the projected
// inputs, and the frontend's per-project unit ranges.
type PipelineContext = <
    state: CompilerState
    source: SourceManager
    syntax: SyntaxFacts
    graph: GraphFacts
    // Verification constraints extracted from HDFG directives.
    constraints: ConstraintFacts
    // Verification obligations derived from constraints and properties.
    obligations: VerificationObligations
    // Post-graph type facts; owned by the build, not CompilerState.
    typePost: PostGraphTypeFacts
    projects: [ProjectInput]
    projectUnits: [[ParsedUnit]]
    graphs: Graphs
    unitStarts: [[int]]
    closure: SourceClosure
    closureIdentity: SourceClosureIdentity
    // File ids of the closure, grouped by project in load order. Syntax parses
    // these after SourceLoad has fixed the closure.
    sourceFileIds: [[int]]
    // True when the context already carries a completed SourceLoad result.
    sourceLoaded: bool
    // Driver-provided target input (not part of the source closure).
    target: TargetProfile
    // Mapping-layer authorities; these are stage results, not CompilerState scratch.
    mapping: MappingPlan
    mappingReceipt: MappingReceipt
    // The existence-lattice authority produced by Settlement.
    existence: ExistenceLattice
    // Effect/purity facts derived from the graph.
    property: PropertyFacts
    // Stage/scope completeness barriers; facts the scheduler also gates on.
    completeness: CompletenessFacts
    // The running compiler's identity, supplied by the driver for attestation.
    compilerIdentity: string
    // The encoding result, when the Encoding stage is part of the plan.
    encoding: EncodingInput
    // Compiler-internal verification results for the encoding stage.
    verification: VerificationFacts
    // The artifact manifest, when the Attestation stage is part of the plan.
    attestation: ArtifactAttestation
    // The canonical .cir text computed by Attestation for later artifact writes.
    cirText: string
    // Facts actually materialized or directly fetched during the current stage.
    runtimeReads: [FactRef]
    // The valueKey each required fact already has in the context. A stage that
    // reports a fact updates this entry; a later stage with the same key skips
    // copying the typed value again. The typed Hdfg/Graph/Property values are
    // large enough that repeated copies dominate memory on large sources.
    materializedFacts: [MaterializedFact]
    // Cached canonical identities for the two largest non-HDFG facts; they are
    // consumed by both mapping construction and verification.
    propertyKey: string
    existenceKey: string
>

// The directory a source file sits in, with its trailing separator: the root an
// import is resolved against.
fn sourceDirectoryOf(path: string) -> string:
    return directoryOf(path)

// Where a module path `a::b` may live, in the order the module loader tries them
// (§2.3): the importing file's directory, the target's source roots, then the
// current directory. The first candidate that names a non-empty file wins.
fn moduleFileCandidates(root: string, stem: string) -> [string]:
    return [
        root + stem + ".cr",
        "src/os/linux/arch/x86_64/" + stem + ".cr",
        "src/os/linux/stdlib/" + stem + ".cr",
        "src/stdlib/os/" + stem + ".cr",
        "src/stdlib/cli/" + stem + ".cr",
        "src/stdlib/" + stem + ".cr",
        "src/kernel/" + stem + ".cr",
        "src/format/elf/" + stem + ".cr",
        "src/arch/x86_64/" + stem + ".cr",
        "src/arch/word/" + stem + ".cr",
        "src/arch/word/encoding/" + stem + ".cr",
        "src/os/linux/" + stem + ".cr",
        "src/os/linux/runtime/" + stem + ".cr",
        "src/compiler/" + stem + ".cr",
        "src/arch/hit/" + stem + ".cr",
        "src/lattice/" + stem + ".cr",
        "src/targets/x86_64/linux/elf/" + stem + ".cr",
        stem + ".cr",
    ]

fn pipelineCloseHandle(handle: &FileHandle):
    result := close(handle)
    catch:
        | _ => return
    return

// Whether a candidate path names a non-empty regular file. This probe must not
// read the whole file: SourceLoad asks it for every candidate of every import,
// and reading each candidate into the bump allocator made a whole-project
// check allocate gigabytes before parsing began.
fn moduleFileHasText(path: string) -> bool:
    handle := openExisting(path, FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ => return false
    result := metadata(&handle)
    catch:
        | _ =>
            pipelineCloseHandle(&handle)
            return false
    info := match result:
        | StorageMetadataResult::Metadata(<metadata: found>) => found
    pipelineCloseHandle(&handle)
    if info.size <= 0:
        return false
    return match info.kind:
        | EntryKind::File => true
        | _ => false

// The file a module path names, or `none` when no search root has it.
fn findModuleFile(root: string, stem: string) -> string?:
    for path in moduleFileCandidates(root, stem):
        if moduleFileHasText(path):
            return path
    return none

// A lightweight scan of a file's top-level module/import spellings. It is used
// before parsing to fix the SourceClosure; the full parser reads the same
// declarations later, and malformed lines are skipped here (they are still
// diagnosed there).
type SourceScan = <
    imports: [string]
    modulePath: string
>

fn scanTokenKind(tokens: [Token], position: int) -> TokenKind:
    if position < 0 || position >= sequenceCount(tokens):
        return TokenKind::Eof
    return tokens[position].kind

fn scanTokenLexeme(tokens: [Token], position: int) -> string:
    if position < 0 || position >= sequenceCount(tokens):
        return ""
    return tokens[position].lexeme

fn scanLineEndKind(kind: TokenKind) -> bool:
    return kind == TokenKind::Newline || kind == TokenKind::Dedent || kind == TokenKind::Eof

fn scanHeaderTokens(tokens: [Token], imports: [string], modulePath: string) -> <imports: [string], modulePath: string>:
    for index in 0..sequenceCount(tokens):
        current := index
        kind := tokens[current].kind
        if kind == TokenKind::Import:
            cursor := current + 1
            if scanTokenKind(tokens, cursor) == TokenKind::At:
                next
            if scanTokenKind(tokens, cursor) != TokenKind::Ident:
                next
            stem: string, mut = scanTokenLexeme(tokens, cursor)
            cursor += 1
            valid: bool, mut = true
            scanning: bool, mut = true
            while scanning:
                if scanTokenKind(tokens, cursor) == TokenKind::PathSep:
                    if scanTokenKind(tokens, cursor + 1) != TokenKind::Ident:
                        valid = false
                        scanning = false
                    else:
                        stem = stem + "/" + scanTokenLexeme(tokens, cursor + 1)
                        cursor += 2
                else:
                    scanning = false
            if valid && scanTokenKind(tokens, cursor) == TokenKind::ColonDecl:
                if scanTokenKind(tokens, cursor + 1) == TokenKind::Ident:
                    cursor += 2
                else:
                    valid = false
            if valid && scanLineEndKind(scanTokenKind(tokens, cursor)):
                imports = [...imports, stem]
        if kind == TokenKind::Mod:
            cursor := current + 1
            if scanTokenKind(tokens, cursor) == TokenKind::Ident:
                declared: string, mut = scanTokenLexeme(tokens, cursor)
                cursor += 1
                valid: bool, mut = true
                scanning: bool, mut = true
                while scanning:
                    if scanTokenKind(tokens, cursor) == TokenKind::PathSep:
                        if scanTokenKind(tokens, cursor + 1) != TokenKind::Ident:
                            valid = false
                            scanning = false
                        else:
                            declared = declared + "::" + scanTokenLexeme(tokens, cursor + 1)
                            cursor += 2
                    else:
                        scanning = false
                if valid && scanLineEndKind(scanTokenKind(tokens, cursor)):
                    modulePath = declared
    return <imports: imports, modulePath: modulePath>

fn lineHasBlockClose(line: string) -> bool:
    previous: string, mut = ""
    for character in line:
        if previous == "*" && character == "/":
            return true
        previous = character
    return false

fn lineStartsWithWord(line: string, word: string) -> bool:
    if strlen(line) < strlen(word):
        return false
    if strcmp(substr(line, 0, strlen(word)), word) != 0:
        return false
    if strlen(line) == strlen(word):
        return true
    following := substr(line, strlen(word), 1)
    for character in "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_":
        if following == character:
            return false
    return true

// One header line and the scanner state it carries to the next line.
type HeaderScan = <
    imports: [string]
    modulePath: string
    inBlockComment: bool
    headerDone: bool
>

fn lineWithoutTrailingCarriageReturn(line: string) -> string:
    if strlen(line) > 0 && substr(line, strlen(line) - 1, 1) == "\r":
        return substr(line, 0, strlen(line) - 1)
    return line

fn scanHeaderLine(line: string, imports: [string], modulePath: string, inBlockComment: bool) -> HeaderScan:
    text := lineWithoutTrailingCarriageReturn(line)
    if inBlockComment:
        return <
            imports: imports
            modulePath: modulePath
            inBlockComment: lineHasBlockClose(text) == false
            headerDone: false
        >
    rest: string, mut = ""
    started: bool, mut = false
    for character in text:
        if started || (character != " " && character != "\t"):
            started = true
            rest = rest + character
    if rest == "":
        return <imports: imports, modulePath: modulePath, inBlockComment: false, headerDone: false>
    if strlen(rest) >= 2 && substr(rest, 0, 2) == "//":
        return <imports: imports, modulePath: modulePath, inBlockComment: false, headerDone: false>
    if strlen(rest) >= 2 && substr(rest, 0, 2) == "/*":
        return <imports: imports, modulePath: modulePath, inBlockComment: lineHasBlockClose(rest) == false, headerDone: false>
    if lineStartsWithWord(rest, "import") || lineStartsWithWord(rest, "mod"):
        scanned := lexFile(rest, 0, Dialect::V6)
        updated := scanHeaderTokens(scanned.tokens, imports, modulePath)
        return <imports: updated.imports, modulePath: updated.modulePath, inBlockComment: false, headerDone: false>
    if lineStartsWithWord(rest, "fileid") || (strlen(rest) > 0 && substr(rest, 0, 1) == "#"):
        return <imports: imports, modulePath: modulePath, inBlockComment: false, headerDone: false>
    return <imports: imports, modulePath: modulePath, inBlockComment: false, headerDone: true>

// SourceLoad only needs the file-header imports and module path. Running the
// full lexer over every file for that scan allocated a token stream and a fresh
// scanner-state record per input character, most of it immediately dead. Scan
// header lines directly and invoke the lexer only for import/mod lines.
fn scanSourceText(path: string, text: string) -> SourceScan:
    imports: [string], mut = []
    modulePath: string, mut = fileStem(path)
    inBlockComment: bool, mut = false
    headerDone: bool, mut = false
    line: string, mut = ""
    for character in text:
        if headerDone:
            break
        match character:
            | "\n" =>
                scanned := scanHeaderLine(line, imports, modulePath, inBlockComment)
                imports = scanned.imports
                modulePath = scanned.modulePath
                inBlockComment = scanned.inBlockComment
                headerDone = scanned.headerDone
                line = ""
            | _ => line = line + character
    if headerDone == false:
        scanned := scanHeaderLine(line, imports, modulePath, inBlockComment)
        imports = scanned.imports
        modulePath = scanned.modulePath
    return <imports: imports, modulePath: modulePath>

fn sourcePathLoaded(source: &SourceManager, fileIds: [int], path: string) -> bool:
    for fileId in fileIds:
        if source.files[fileId].path == path:
            return true
    return false

// Resolve one unit's imports and report the ones that did not resolve. The result is dropped on purpose: resolution only
// needs the import bindings to exist in the module scope, which `collectProject` already registered; this call is the
// check that every import has a target at all.
@[!pub]
fn resolveUnit(state: &mut CompilerState, syntax: &SyntaxFacts, graphs: &Graphs, project: int, units: [ParsedUnit], index: int) -> [Diagnostic]:
    imports := resolveUnitImports(syntax, state, graphs, project, units, index)
    return importDiagnostics(state, imports.results, imports.segments)

// One project to compile: its name, its files, and the graphs it may import from (as graph indices).
type ProjectInput = <
    name: int
    files: [ProjectFile]
    references: [int]
>

// Compile one project from its files. A single-project build is the common case and a thin wrapper over the multi-graph entry.
@[!pub]
fn buildProject(state: CompilerState, name: int, files: [ProjectFile], references: [int]) -> ProjectBuild:
    return buildProjects(state, [<name: name, files: files, references: references>])

fn buildProjectFromSourceProbe(state: CompilerState, name: int, files: [ProjectFile], references: [int], probe: SourceProbe) -> ProjectBuild:
    return buildProjectsWithEncodingTargetProbe(state, [<name: name, files: files, references: references>], false, "", defaultTargetProfile(), probe, true)

fn buildProjectForEncoding(state: CompilerState, name: int, files: [ProjectFile], references: [int], compilerIdentity: string) -> ProjectBuild:
    return buildProjectsWithEncoding(state, [<name: name, files: files, references: references>], true, compilerIdentity)

fn buildProjectWithTarget(state: CompilerState, name: int, files: [ProjectFile], references: [int], target: TargetProfile) -> ProjectBuild:
    return buildProjectsWithTarget(state, [<name: name, files: files, references: references>], target)

fn buildProjectsWithTarget(state: CompilerState, projects: [ProjectInput], target: TargetProfile) -> ProjectBuild:
    return buildProjectsWithEncodingTarget(state, projects, false, "", target)

// Compile several graphs in one build.
//
// Every project parses first, then the graphs are built, then declaration collection, import resolution, body resolution and
// lowering run per project with `currentProject` set. That order matters twice: name collection must see every module's scope
// before a cross-graph import is resolved, and type identity needs the *defining* project's index while lowering.
// The stage plan: the analysis-level dependency graph the scheduler executes.
// Frontend produces Syntax/Binding/Type; HDFGBuilder consumes them and produces
// the HDFG authority with HDFGComplete; GraphDerivation and PropertyAnalysis
// produce their derived facts; Settlement consumes HDFG/GraphFacts/PropertyFacts
// and produces the ExistenceLattice after the derivation/property gates pass.
fn typeAnalysisStageSpec() -> AnalysisSpec:
    return <name: "TypeAnalysis", requirements: [
        fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Type, ScopeKind::Closure, 0)
    ], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>

fn hdfgBuilderStageSpec() -> AnalysisSpec:
    return <name: "HDFGBuilder", requirements: [
        fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Hdfg, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 1)
    ], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>

fn graphDerivationStageSpec() -> AnalysisSpec:
    return <name: "GraphDerivation", requirements: [
        fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Graph, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Type, ScopeKind::Named, 1),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 2)
    ], gates: [fsKey(FactFamily::Complete, ScopeKind::Named, 1)], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>

fn pipelineStageSpecs() -> [AnalysisSpec]:
    return [
        <name: "TargetLoad", requirements: [], productions: [
            fsProduction(FactFamily::Target, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "SourceLoad", requirements: [], productions: [
            fsProduction(FactFamily::Source, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "Syntax", requirements: [
            fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "Binding", requirements: [
            fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Binding, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        typeAnalysisStageSpec(),
        hdfgBuilderStageSpec(),
        graphDerivationStageSpec(),
        <name: "ConstraintExtraction", requirements: [
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Constraint, ScopeKind::Closure, 0),
            fsProduction(FactFamily::Complete, ScopeKind::Named, 9)
        ], gates: [], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "PropertyAnalysis", requirements: [
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Property, ScopeKind::Closure, 0),
            fsProduction(FactFamily::Complete, ScopeKind::Named, 3)
        ], gates: [
            fsKey(FactFamily::Complete, ScopeKind::Named, 1),
            fsKey(FactFamily::Complete, ScopeKind::Named, 2)
        ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "Settlement", requirements: [
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Property, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Existence, ScopeKind::Closure, 0),
            fsProduction(FactFamily::Complete, ScopeKind::Named, 4)
        ], gates: [
            fsKey(FactFamily::Complete, ScopeKind::Named, 1),
            fsKey(FactFamily::Complete, ScopeKind::Named, 2),
            fsKey(FactFamily::Complete, ScopeKind::Named, 3)
        ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "Mapping", requirements: [
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Property, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Existence, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Target, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Mapping, ScopeKind::Closure, 0),
            fsProduction(FactFamily::Complete, ScopeKind::Named, 5)
        ], gates: [
            fsKey(FactFamily::Complete, ScopeKind::Named, 1),
            fsKey(FactFamily::Complete, ScopeKind::Named, 2),
            fsKey(FactFamily::Complete, ScopeKind::Named, 3),
            fsKey(FactFamily::Complete, ScopeKind::Named, 4)
        ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>,
        <name: "MappingVerification", requirements: [
            fsRequirement(FactFamily::Mapping, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Target, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Property, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Existence, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Receipt, ScopeKind::Closure, 0)
        ], gates: [
            fsKey(FactFamily::Complete, ScopeKind::Named, 5)
        ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>
    ]

fn encodingStageSpec() -> AnalysisSpec:
    return <name: "Encoding", requirements: [
        fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Named, 1, true),
        fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Existence, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Mapping, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Receipt, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Encoding, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 6)
    ], gates: [
        fsKey(FactFamily::Complete, ScopeKind::Named, 5)
    ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>

fn encodingVerificationStageSpec() -> AnalysisSpec:
    return <name: "EncodingVerification", requirements: [
        fsRequirement(FactFamily::Encoding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Receipt, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Verification, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 8)
    ], gates: [
        fsKey(FactFamily::Complete, ScopeKind::Named, 5),
        fsKey(FactFamily::Complete, ScopeKind::Named, 6)
    ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>

fn obligationGenerationStageSpec() -> AnalysisSpec:
    return <name: "ObligationGeneration", requirements: [
        fsRequirement(FactFamily::Property, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Constraint, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Obligation, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 10)
    ], gates: [
        fsKey(FactFamily::Complete, ScopeKind::Named, 3),
        fsKey(FactFamily::Complete, ScopeKind::Named, 9)
    ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>

fn attestationStageSpec() -> AnalysisSpec:
    return <name: "Attestation", requirements: [
        fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Target, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Obligation, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Property, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Mapping, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Receipt, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Encoding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Verification, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Attestation, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 7)
    ], gates: [
        fsKey(FactFamily::Complete, ScopeKind::Named, 5),
        fsKey(FactFamily::Complete, ScopeKind::Named, 6),
        fsKey(FactFamily::Complete, ScopeKind::Named, 8),
        fsKey(FactFamily::Complete, ScopeKind::Named, 10)
    ], members: [], maxIterations: 1, invalidation: [], determinism: AnalysisDeterminism::Deterministic>

fn pipelineStageSpecsWithEncoding(includeEncoding: bool) -> [AnalysisSpec]:
    specs := pipelineStageSpecs()
    if includeEncoding:
        return [...specs, obligationGenerationStageSpec(), encodingStageSpec(), encodingVerificationStageSpec(), attestationStageSpec()]
    return specs

fn runEncodingStage(ctx: &mut PipelineContext, sched: Scheduler):
    ctx.encoding = encodingInputOf(&mut ctx.state, &ctx.source, ctx.closureIdentity, ctx.mapping, ctx.mappingReceipt, ctx.existence, ctx.typePost)
    ctx.completeness = ctx.completeness... { encodingComplete: true }

fn runEncodingVerificationStage(ctx: &mut PipelineContext, sched: Scheduler):
    encoding := ctx.encoding
    receipt := ctx.mappingReceipt
    roundTrip := ccrRoundTripBytes(&encoding.unit, encoding.unitBytes)
    problems: [string], mut = []
    if receipt.verified == false:
        problems = [...problems, "mapping receipt is not verified"]
    if roundTrip == false:
        problems = [...problems, "encoded unit does not round-trip"]
    for problem in problems:
        span: Span = <start: <file: 0, line: 1, column: 1>, end: <file: 0, line: 1, column: 1>>
        ctx.state.diagnostics = [...ctx.state.diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::IceUnexpected, "encoding verification: " + problem, span)]
    ctx.verification = <
        mappingReceiptVerified: receipt.verified
        encodingRoundTrip: roundTrip
        problems: problems
    >
    ctx.completeness = ctx.completeness... { verificationComplete: true }

fn runAttestationStage(ctx: &mut PipelineContext, sched: Scheduler):
    cirText := hdfgText(&ctx.state, &ctx.graph, &ctx.property)
    ctx.cirText = cirText
    cirDigest := contentDigest(cirText)
    hdfgKey := hdfgValueKey(ctx.state.hdfg)
    ctx.attestation = artifactAttestationOf(ctx.compilerIdentity, ctx.closureIdentity, ctx.target, ctx.mapping, ctx.mappingReceipt, ctx.encoding, ctx.verification, ctx.obligations.obligations, hdfgKey, cirDigest)
    ctx.completeness = ctx.completeness... { attestationComplete: true }

fn stageFactReport(sched: Scheduler, spec: AnalysisSpec, ctx: &PipelineContext) -> FactReport:
    completeness := ctx.completeness
    writes: [FactWrite], mut = []
    for production in spec.productions:
        typedValue: FactValue, mut = FactValue::NoValue
        if production.family == FactFamily::Source:
            typedValue = FactValue::SourceValue(<identity: ctx.closureIdentity>)
        else if production.family == FactFamily::Target:
            typedValue = FactValue::TargetValue(<profile: ctx.target>)
        else if production.family == FactFamily::Syntax:
            typedValue = FactValue::DigestValue(<valueKey: syntaxFactsValueKey(ctx.syntax)>)
        else if production.family == FactFamily::Binding:
            typedValue = FactValue::DigestValue(<valueKey: bindingFactsValueKey(&ctx.state.bindings)>)
        else if production.family == FactFamily::Type && production.scope.kind == ScopeKind::Closure:
            typedValue = FactValue::DigestValue(<valueKey: preGraphTypeFactsValueKey(ctx.state.types.preGraph)>)
        else if production.family == FactFamily::Type && production.scope.kind == ScopeKind::Named && production.scope.id == 1:
            typedValue = FactValue::DigestValue(<valueKey: postGraphTypeFactsValueKey(ctx.typePost)>)
        else if production.family == FactFamily::Hdfg:
            typedValue = FactValue::DigestValue(<valueKey: hdfgValueKey(ctx.state.hdfg)>)
        else if production.family == FactFamily::Graph:
            typedValue = FactValue::DigestValue(<valueKey: graphFactsValueKey(ctx.graph)>)
        else if production.family == FactFamily::Constraint:
            typedValue = FactValue::ConstraintValue(<facts: ctx.constraints>)
        else if production.family == FactFamily::Obligation:
            typedValue = FactValue::ObligationValue(<obligations: ctx.obligations>)
        else if production.family == FactFamily::Property:
            typedValue = FactValue::DigestValue(<valueKey: ctx.propertyKey>)
        else if production.family == FactFamily::Existence:
            typedValue = FactValue::DigestValue(<valueKey: ctx.existenceKey>)
        else if production.family == FactFamily::Mapping:
            typedValue = FactValue::MappingValue(<plan: ctx.mapping>)
        else if production.family == FactFamily::Receipt:
            typedValue = FactValue::ReceiptValue(<receipt: ctx.mappingReceipt>)
        else if production.family == FactFamily::Encoding:
            typedValue = FactValue::DigestValue(<valueKey: ctx.encoding.encodingKey>)
        else if production.family == FactFamily::Verification:
            typedValue = FactValue::VerificationValue(<facts: ctx.verification>)
        else if production.family == FactFamily::Attestation:
            typedValue = FactValue::AttestationValue(<attestation: ctx.attestation>)
        else if production.family == FactFamily::Complete:
            underlying := completenessFactValueKey(completeness, production.scope.id)
            holds := strcmp(underlying, "complete:true") == 0
            typedValue = FactValue::CompleteValue(<value: holds>)
        key := factValueKey(typedValue)
        writes = [...writes, <key: fsKey(production.family, production.scope.kind, production.scope.id), completeness: FactCompleteness::Complete, changed: true, valueKey: key, value: typedValue>]
    return <writes: writes, reads: ctx.runtimeReads, scopeReads: [], converged: true, iterations: 1>

fn runTargetLoadStage(ctx: &mut PipelineContext):
    // TargetProfile is a driver input, not a hard-coded constant. The default
    // probe/build entry points seed the context with defaultTargetProfile();
    // callers that need another target pass it through buildProjectsWithTarget.
    return

fn sourceFileIdByPath(source: &SourceManager, path: string) -> int:
    index: int, mut = 0
    for file in source.files:
        if strcmp(file.path, path) == 0:
            return index
        index += 1
    return -1

fn sourceTextListContains(values: [string], value: string) -> bool:
    for candidate in values:
        if strcmp(candidate, value) == 0:
            return true
    return false

fn runSourceLoadStage(ctx: &mut PipelineContext):
    if ctx.sourceLoaded:
        return
    modules: [string], mut = []
    relations: [SourceClosureRelation], mut = []
    for projectIndex in 0..sequenceCount(ctx.projects):
        project := ctx.projects[projectIndex]
        fileIds: [int], mut = []
        fileImports: [[string]], mut = []
        for file in project.files:
            if sourcePathLoaded(&ctx.source, fileIds, file.path):
                next
            existing := sourceFileIdByPath(&ctx.source, file.path)
            fileId: int, mut = existing
            if existing < 0:
                fileId = sourceAddFile(&mut ctx.source, file.path, file.text, 0)
            fileIds = [...fileIds, fileId]
            scan := scanSourceText(file.path, file.text)
            fileImports = [...fileImports, scan.imports]
            moduleEntry := scan.modulePath + "=" + file.path
            if sourceTextListContains(modules, moduleEntry) == false:
                modules = [...modules, moduleEntry]
        root := ""
        if sequenceCount(project.files) > 0:
            root = sourceDirectoryOf(project.files[0].path)
        added: bool, mut = true
        while added:
            added = false
            index: int, mut = 0
            while index < sequenceCount(fileIds):
                source := ctx.source.files[fileIds[index]]
                for stem in fileImports[index]:
                    found := findModuleFile(root, stem)
                    match found:
                        | none => next
                        | path =>
                            relations = [...relations, <importer: source.path, importName: stem, target: path>]
                            if sourcePathLoaded(&ctx.source, fileIds, path):
                                next
                            existingFileId := sourceFileIdByPath(&ctx.source, path)
                            text: string, mut = ""
                            newId: int, mut = existingFileId
                            if existingFileId >= 0:
                                text = ctx.source.files[existingFileId].text
                            else:
                                text = readFile(path)
                                if strlen(text) > 0:
                                    libraryFlag: int, mut = 0
                                    if strcmp(path, "src/stdlib/" + stem + ".cr") == 0 || strcmp(path, "src/arch/word/" + stem + ".cr") == 0 || strcmp(path, "src/arch/word/encoding/" + stem + ".cr") == 0 || strcmp(path, "src/os/linux/runtime/" + stem + ".cr") == 0:
                                        libraryFlag = 1
                                    newId = sourceAddFile(&mut ctx.source, path, text, libraryFlag)
                            if strlen(text) == 0:
                                next
                            fileIds = [...fileIds, newId]
                            scan := scanSourceText(path, text)
                            fileImports = [...fileImports, scan.imports]
                            moduleEntry := scan.modulePath + "=" + path
                            if sourceTextListContains(modules, moduleEntry) == false:
                                modules = [...modules, moduleEntry]
                            added = true
                index += 1
        // The runtime ABI module is part of the closure when present.
        match findModuleFile(root, "runtime_abi"):
            | none => none
            | path =>
                if sourcePathLoaded(&ctx.source, fileIds, path) == false:
                    existingFileId := sourceFileIdByPath(&ctx.source, path)
                    text: string, mut = ""
                    newId: int, mut = existingFileId
                    if existingFileId >= 0:
                        text = ctx.source.files[existingFileId].text
                    else:
                        text = readFile(path)
                        if strlen(text) > 0:
                            libraryFlag: int, mut = 0
                            if strcmp(path, "src/stdlib/runtime_abi.cr") == 0:
                                libraryFlag = 1
                            newId = sourceAddFile(&mut ctx.source, path, text, libraryFlag)
                    if strlen(text) > 0:
                        fileIds = [...fileIds, newId]
                        scan := scanSourceText(path, text)
                        fileImports = [...fileImports, scan.imports]
                        moduleEntry := scan.modulePath + "=" + path
                        if sourceTextListContains(modules, moduleEntry) == false:
                            modules = [...modules, moduleEntry]
        ctx.sourceFileIds = [...ctx.sourceFileIds, fileIds]
    roots: [string], mut = []
    for project in ctx.projects:
        for file in project.files:
            roots = [...roots, file.path]
    closureStarted := pipelineNowMs()
    ctx.closure = sourceClosureOf(&ctx.source, roots, modules, ["dialect:v6"], relations)
    closureBuilt := pipelineNowMs()
    ctx.closureIdentity = sourceClosureIdentity(ctx.closure)
    if ctx.state.timingDiagnostics:
        writeErr("source closure files " + intStr(sequenceCount(ctx.closure.files)) + " relations " + intStr(sequenceCount(ctx.closure.relations)) + " modules " + intStr(sequenceCount(ctx.closure.modules)) + " build " + intStr(closureBuilt - closureStarted) + "ms identity " + intStr(pipelineNowMs() - closureBuilt) + "ms\n")

fn parseSourceUnit(state: &mut CompilerState, syntax: &mut SyntaxFacts, path: string, text: string, fileId: int) -> ParsedUnit:
    scanned := lexFile(text, fileId, Dialect::V6)
    state.tokens = scanned.tokens
    state.diagnostics = [...state.diagnostics, ...scanned.errors]
    parsed := parseAll(state, newParserCursor())
    unit := parsedUnit(state, syntax, path, parsed.declarations)
    return unit

fn runSyntaxStage(ctx: &mut PipelineContext):
    prepareLowering(&mut ctx.state)
    syntax: SyntaxFacts, mut = <declarations: [], moduleSegments: []>
    projectUnits: [[ParsedUnit]], mut = []
    for projectIndex in 0..sequenceCount(ctx.projects):
        units: [ParsedUnit], mut = []
        for fileId in ctx.sourceFileIds[projectIndex]:
            source := ctx.source.files[fileId]
            unit := parseSourceUnit(&mut ctx.state, &mut syntax, source.path, source.text, fileId)
            units = [...units, unit]
        projectUnits = [...projectUnits, units]
    ctx.projectUnits = projectUnits
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units: [ParsedUnit], mut = ctx.projectUnits[projectIndex]
        for unitIndex in 0..sequenceCount(units):
            unit := units[unitIndex]
            evaluated := evaluateComptimeDeclarations(&mut ctx.state, declarationsOf(&syntax, unit))
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...evaluated.diagnostics]
            units = replaceItem(units, unitIndex, withDeclarations(&mut syntax, unit, evaluated.declarations))
        ctx.projectUnits = replaceItem(ctx.projectUnits, projectIndex, units)
    ctx.syntax = syntax

fn runBindingStage(ctx: &mut PipelineContext):
    graphList: [ProjectGraph], mut = []
    for projectIndex in 0..sequenceCount(ctx.projects):
        graphList = [...graphList, buildProjectGraph(ctx.projects[projectIndex].name, ctx.projectUnits[projectIndex], ctx.projects[projectIndex].references)]
    ctx.graphs = <graphs: graphList>
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        ctx.state.diagnostics = [...ctx.state.diagnostics, ...collectProjectBindings(&mut ctx.state, &ctx.syntax, projectIndex, ctx.projectUnits[projectIndex])]
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units := ctx.projectUnits[projectIndex]
        for unitIndex in 0..sequenceCount(units):
            unit := units[unitIndex]
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...resolveUnit(&mut ctx.state, &ctx.syntax, &ctx.graphs, projectIndex, units, unitIndex)]
    // Function-local scopes and parameter bindings belong to BindingFacts, so
    // body name resolution completes here rather than in TypeAnalysis.
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units := ctx.projectUnits[projectIndex]
        for unitIndex in 0..sequenceCount(units):
            unit := units[unitIndex]
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...resolveModuleFunctionBodies(&mut ctx.state, projectIndex, moduleSegmentsOf(&ctx.syntax, unit), declarationsOf(&ctx.syntax, unit))]
    materializeScopeSymbols(&mut ctx.state)

fn runTypeAnalysisStage(ctx: &mut PipelineContext):
    indexTypeNameProjects(&mut ctx.state)
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        collectProjectTypes(&mut ctx.state, &ctx.syntax, ctx.projectUnits[projectIndex])
    unitStarts: [[int]], mut = []
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        starts: [int], mut = []
        for unit in ctx.projectUnits[projectIndex]:
            starts = [...starts, sequenceCount(ctx.state.types.preGraph.functions)]
            registerFunctionRecords(&mut ctx.state, declarationsOf(&ctx.syntax, unit))
        unitStarts = [...unitStarts, starts]
    applyPendingSymbolTypes(&mut ctx.state)
    // TypeAnalysis owns the entire pre-graph type space: it pre-registers lambda
    // function records/signatures and materialises every type row lowering can
    // otherwise create on demand.
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        precomputeLoweringTypeRows(&mut ctx.state)
        units := ctx.projectUnits[projectIndex]
        for unit in units:
            preRegisterLoweringDeclarations(&mut ctx.state, declarationsOf(&ctx.syntax, unit))
        precomputePostRegistrationTypeRows(&mut ctx.state)
    ctx.state.typeAliasTypeRowsReady = true
    ctx.unitStarts = unitStarts

fn runHdfgStage(ctx: &mut PipelineContext):
    preGraphBefore := preGraphTypeFactsValueKey(ctx.state.types.preGraph)
    for projectIndex in 0..sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units := ctx.projectUnits[projectIndex]
        for unitIndex in 0..sequenceCount(units):
            unit := units[unitIndex]
            firstFunction := ctx.unitStarts[projectIndex][unitIndex]
            lowered := lowerDeclarations(&mut ctx.state, declarationsOf(&ctx.syntax, unit), firstFunction)
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...lowered.diagnostics]
    materializeDataflowFunctionRanges(&mut ctx.state)
    materializeSubgraphExits(&mut ctx.state)
    materializeCaseUpdates(&mut ctx.state)
    materializeFunctionParameters(&mut ctx.state)
    materializeDataflowGraph(&mut ctx.state)
    materializeVariableTables(&mut ctx.state)
    // The semantic HDFG records argument order on each consuming node and does
    // not allocate contiguous slots. The encoding pass materializes the packed
    // runs and Move copies; the graph itself stays encoding-free.
    ctx.state.diagnostics = [...ctx.state.diagnostics, ...verifyEncodedControlFlow(&mut ctx.state)]
    // Side-effect and loop-termination ordering are part of the graph's state
    // relation, not an encoding concern. Replay the state chain while the graph
    // is being built; the current purity table is conservative (calls effecting).
    replayStateChain(&mut ctx.state)
    // Variable type slots belong to the graph value; fill them before the graph is
    // declared complete so GraphDerivation does not rewrite the HDFG.
    fillVariableTypesFromNodes(&mut ctx.state)
    materializeVariableTables(&mut ctx.state)
    if strcmp(preGraphBefore, preGraphTypeFactsValueKey(ctx.state.types.preGraph)) != 0:
        ctx.state.diagnostics = [...ctx.state.diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::IceUnexpected, "HDFGBuilder mutated TypeFacts[PreGraph]", <start: <file: 0, line: 1, column: 1>, end: <file: 0, line: 1, column: 1>>)]
    ctx.completeness = ctx.completeness... { hdfgComplete: true }

fn runGraphDerivationStage(ctx: &mut PipelineContext):
    preGraphBefore := preGraphTypeFactsValueKey(ctx.state.types.preGraph)
    timingOn := ctx.state.timingDiagnostics
    partStarted := pipelineNowMs()
    // Graph derivation: task origins are rebuilt from the Spawn nodes.
    ctx.graph = ctx.graph... { taskValues: taskOriginsOf(&ctx.state.hdfg) }
    // Post-graph type facts: node result types are derived from the HDFG and the
    // pre-graph type facts into a private post-graph type table; the HDFG and
    // TypeFacts[PreGraph] are not rewritten.
    ctx.typePost = derivePostGraphTypeFacts(&ctx.state)
    if timingOn:
        td := pipelineNowMs()
        writeErr("graph derivation types " + intStr(td - partStarted) + "ms\n")
        partStarted = td
    // Dynamic dispatch targets resolve only after types exist, because the receiver's type decides the impl.
    // The resolved call structure is GraphFacts; the HDFG's raw call records stay untouched.
    callStarted := pipelineNowMs()
    resolvedCalls := resolvedCallEdgesOf(&ctx.state)
    callResolved := pipelineNowMs()
    domains := graphFunctionDomainsOf(&ctx.state)
    callDomains := pipelineNowMs()
    profiles := classificationProfilesOf(&ctx.state.hdfg, &ctx.state.hdfgDerived)
    ctx.graph = ctx.graph... { graphCallEdges: resolvedCalls, functionDomains: domains, regionProfiles: profiles }
    if timingOn:
        callFinished := pipelineNowMs()
        writeErr("graph derivation calls " + intStr(callFinished - callStarted) + "ms (edges " + intStr(callResolved - callStarted) + "ms domains " + intStr(callDomains - callResolved) + "ms profiles " + intStr(callFinished - callDomains) + "ms)\n")
        partStarted = callFinished
    // Interface verification creates type terms while comparing method signatures.
    // Keep that work in a private workspace: GraphDerivation must not rewrite the
    // pre-graph type fact.
    interfaceState: CompilerState, mut = typeWorkspaceState(&ctx.state, copyPreGraphTypeFacts(ctx.state.types.preGraph))
    ctx.state.diagnostics = [...ctx.state.diagnostics, ...checkImplSatisfaction(&mut interfaceState)]
    if timingOn:
        writeErr("graph derivation interfaces " + intStr(pipelineNowMs() - partStarted) + "ms\n")
    if strcmp(preGraphBefore, preGraphTypeFactsValueKey(ctx.state.types.preGraph)) != 0:
        ctx.state.diagnostics = [...ctx.state.diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::IceUnexpected, "GraphDerivation mutated TypeFacts[PreGraph]", <start: <file: 0, line: 1, column: 1>, end: <file: 0, line: 1, column: 1>>)]
    ctx.completeness = ctx.completeness... { graphDerivationComplete: true }

fn constraintFunctionOfNode(state: &CompilerState, nodeIndex: int) -> int?:
    count := sequenceCount(state.hdfg.dataflowFunctionStarts)
    for index in 0..count:
        start := state.hdfg.dataflowFunctionStarts[index]
        if index < sequenceCount(state.hdfg.dataflowFunctionCounts):
            size := state.hdfg.dataflowFunctionCounts[index]
            if nodeIndex >= start && nodeIndex < start + size:
                return index
    return none

fn constraintFactsOf(state: &CompilerState) -> ConstraintFacts:
    constraints: [ConstraintFact], mut = []
    count := sequenceCount(state.hdfg.nodes)
    for nodeIndex in 0..count:
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::Directive:
            kind := match node.auxiliary:
                | none => -1
                | found => found
            span := match nodeIndex < sequenceCount(state.hdfgDerived.nodeSources):
                | true => state.hdfgDerived.nodeSources[nodeIndex]
                | false => none
            constraints = [...constraints, <
                nodeIndex: nodeIndex
                kind: kind
                conditionVariable: node.operand1
                functionIndex: constraintFunctionOfNode(state, nodeIndex)
                sourceSpan: span
            >]
    return <constraints: constraints>

fn runConstraintExtractionStage(ctx: &mut PipelineContext):
    ctx.constraints = constraintFactsOf(&ctx.state)
    ctx.completeness = ctx.completeness... { constraintComplete: true }

fn runPropertyAnalysisStage(ctx: &mut PipelineContext):
    // Error sets and purity are graph facts. They run after the final edge set, so dynamic dispatch resolution is part of their input.
    cache: PointerAnalysisCache, mut = newPreparedPointerAnalysisCache(&ctx.state)
    ctx.property = ctx.property... { graphFunctionEffects: graphEffectRowsOf(&ctx.state, &ctx.graph) }
    functionEffectSchemes: [EffectScheme], mut = []
    for symbolIndex in 0..sequenceCount(ctx.state.bindings.symbols):
        row := emptyEffect()
        functionIndex := propertyFunctionIndexForSymbol(ctx.state, symbolIndex)
        if functionIndex >= 0 && functionIndex < sequenceCount(ctx.property.graphFunctionEffects):
            row = ctx.property.graphFunctionEffects[functionIndex]
        functionEffectSchemes = [...functionEffectSchemes, <row: row, constraints: []>]
    ctx.property = ctx.property... { functionEffects: functionEffectSchemes }
    ctx.property = ctx.property... { functionPurity: graphPurityOf(&mut cache, &ctx.state, &ctx.graph) }
    pointers := propertyPointerFactsOf(&mut cache, &ctx.state, &ctx.graph)
    solutionSpaces := solutionSpacesOf(&ctx.state, hdfgValueKey(ctx.state.hdfg), &ctx.graph)
    determinism := propertyDeterminismFactsOf(&mut cache, &ctx.state, &ctx.graph)
    resources := propertyResourceFactsOf(&mut cache, &ctx.state, &ctx.graph)
    aliases := propertyPointerAliasFactsOf(&ctx.state, pointers)
    bytePermission := bytePermissionAnalyze(&mut cache, &ctx.state, pointers)
    pointerDiagnostics := pointerSemanticsAnalyze(&mut cache, &mut ctx.state, pointers)
    ctx.state.diagnostics = [...ctx.state.diagnostics, ...bytePermission.diagnostics, ...pointerDiagnostics]
    ctx.property = ctx.property... {
        solutionSpaces: solutionSpaces
        determinism: determinism
        resources: resources
        pointers: pointers
        pointerAliases: aliases
        bytePermissions: bytePermission.facts
        bytePermissionSummaries: bytePermission.summaries
        bytePermissionObligations: bytePermission.obligations
    }
    ctx.propertyKey = propertyFactsValueKey(ctx.property)
    ctx.completeness = ctx.completeness... { propertyAnalysisComplete: true }

fn runObligationGenerationStage(ctx: &mut PipelineContext):
    ctx.obligations = <obligations: csrObligationsOf(&ctx.state, &ctx.property, &ctx.constraints, &ctx.source)>
    ctx.completeness = ctx.completeness... { obligationsComplete: true }

fn runSettlementStage(ctx: &mut PipelineContext, sched: Scheduler):
    // The stage requirements have already installed the current facts into the
    // context; read them there instead of copying the typed fact values again.
    pre := ctx.state.types.preGraph
    ctx.existence = existenceLatticeOf(&ctx.state.hdfg, &ctx.state.hdfgDerived, ctx.state.hdfg.functionParameters, pre.functions, ctx.property.pointers, &ctx.graph)
    ctx.existenceKey = existenceLatticeValueKey(ctx.existence)
    ctx.completeness = ctx.completeness... { existenceSettled: true }

fn runMappingStage(ctx: &mut PipelineContext, sched: Scheduler):
    ctx.mapping = buildMappingPlan(&ctx.state.hdfg, &ctx.graph, ctx.target, ctx.propertyKey, ctx.existenceKey)
    ctx.completeness = ctx.completeness... { mappingComplete: true }

fn runMappingVerificationStage(ctx: &mut PipelineContext, sched: Scheduler):
    ctx.mappingReceipt = verifyMappingPlan(ctx.mapping, ctx.target, &ctx.state.hdfg, &ctx.graph, ctx.propertyKey, ctx.existenceKey)
    for problem in ctx.mappingReceipt.problems:
        span: Span = <start: <file: 0, line: 1, column: 1>, end: <file: 0, line: 1, column: 1>>
        ctx.state.diagnostics = [...ctx.state.diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::IceUnexpected, "mapping verification: " + problem, span)]

fn materializeFactValue(typed: FactValue, ctx: &mut PipelineContext):
    match typed:
        | FactValue::SourceValue(<identity: identity>) => ctx.closureIdentity = identity
        | FactValue::TargetValue(<profile: profile>) => ctx.target = profile
        | FactValue::SyntaxValue(<facts: facts>) => ctx.syntax = facts
        | FactValue::BindingValue(<facts: facts>) => ctx.state.bindings = facts
        | FactValue::TypePreValue(<facts: facts>) => ctx.state.types.preGraph = facts
        | FactValue::TypePostValue(<facts: facts>) => ctx.typePost = facts
        | FactValue::HdfgValue(<graph: graph>) => ctx.state.hdfg = graph
        | FactValue::GraphValue(<facts: facts>) => ctx.graph = facts
        | FactValue::ConstraintValue(<facts: facts>) => ctx.constraints = facts
        | FactValue::ObligationValue(<obligations: obligations>) => ctx.obligations = obligations
        | FactValue::PropertyValue(<facts: facts>) => ctx.property = facts
        | FactValue::ExistenceValue(<lattice: lattice>) => ctx.existence = lattice
        | FactValue::MappingValue(<plan: plan>) => ctx.mapping = plan
        | FactValue::ReceiptValue(<receipt: receipt>) => ctx.mappingReceipt = receipt
        | FactValue::EncodingValue(<input: input>) => ctx.encoding = input
        | FactValue::VerificationValue(<facts: facts>) => ctx.verification = facts
        | FactValue::AttestationValue(<attestation: attestation>) => ctx.attestation = attestation
        | FactValue::DigestValue => next
        | FactValue::CompleteValue => next
        | FactValue::NoValue => next

// A stage starts from the facts its declaration requires. The typed fact values
// are the handoff; CompilerState/PipelineContext fields are the working copies
// the stage mutates while producing its own outputs.
fn recordStageRead(ctx: &mut PipelineContext, entry: FactEntry):
    for existing in ctx.runtimeReads:
        if factKeyEquals(existing.key, entry.key) && existing.version == entry.version:
            return
    ctx.runtimeReads = [...ctx.runtimeReads, <key: entry.key, version: entry.version>]

fn stageFactValue(ctx: &mut PipelineContext, sched: Scheduler, key: FactKey) -> FactValue:
    return match schedulerFact(sched, key):
        | none => FactValue::NoValue
        | entry =>
            recordStageRead(ctx, entry)
            entry.value

fn materializedFactValueKey(ctx: &PipelineContext, key: FactKey) -> string:
    for entry in ctx.materializedFacts:
        if factKeyEquals(entry.key, key):
            return entry.valueKey
    return ""

fn rememberMaterializedFact(ctx: &mut PipelineContext, key: FactKey, valueKey: string):
    for index in 0..sequenceCount(ctx.materializedFacts):
        if factKeyEquals(ctx.materializedFacts[index].key, key):
            ctx.materializedFacts = replaceItem(ctx.materializedFacts, index, <key: key, valueKey: valueKey>)
            return
    ctx.materializedFacts = [...ctx.materializedFacts, <key: key, valueKey: valueKey>]

fn materializeStageInputs(sched: Scheduler, spec: AnalysisSpec, ctx: &mut PipelineContext):
    for requirement in spec.requirements:
        for entry in sched.facts:
            if requirementMatchesKey(requirement, entry.key):
                recordStageRead(ctx, entry)
                if strcmp(materializedFactValueKey(ctx, entry.key), entry.valueKey) != 0:
                    materializeFactValue(entry.value, ctx)
                    rememberMaterializedFact(ctx, entry.key, entry.valueKey)
    for gate in spec.gates:
        found := schedulerFact(sched, gate)
        match found:
            | none => next
            | entry => recordStageRead(ctx, entry)

fn pipelineNowMs() -> int:
    point := monotonic()
    catch:
        | _ => return 0
    return point.nanoseconds / 1000000

fn runPipelineStage(sched: Scheduler, index: int, ctx: &mut PipelineContext) -> Scheduler:
    spec := sched.tasks[index].spec
    timingOn := ctx.state.timingDiagnostics
    stageStarted: int, mut = 0
    if timingOn:
        stageStarted = pipelineNowMs()
    ctx.runtimeReads = []
    materializeStageInputs(sched, spec, ctx)
    match spec.name:
        | "TargetLoad" => runTargetLoadStage(ctx)
        | "SourceLoad" => runSourceLoadStage(ctx)
        | "Syntax" => runSyntaxStage(ctx)
        | "Binding" => runBindingStage(ctx)
        | "TypeAnalysis" => runTypeAnalysisStage(ctx)
        | "HDFGBuilder" => runHdfgStage(ctx)
        | "GraphDerivation" => runGraphDerivationStage(ctx)
        | "ConstraintExtraction" => runConstraintExtractionStage(ctx)
        | "PropertyAnalysis" => runPropertyAnalysisStage(ctx)
        | "ObligationGeneration" => runObligationGenerationStage(ctx)
        | "Settlement" => runSettlementStage(ctx, sched)
        | "Mapping" => runMappingStage(ctx, sched)
        | "MappingVerification" => runMappingVerificationStage(ctx, sched)
        | "Encoding" => runEncodingStage(ctx, sched)
        | "EncodingVerification" => runEncodingVerificationStage(ctx, sched)
        | "Attestation" => runAttestationStage(ctx, sched)
        | _ => next
    if timingOn:
        writeErr("stage " + spec.name + " " + intStr(pipelineNowMs() - stageStarted) + "ms\n")
    report: FactReport, mut = stageFactReport(sched, spec, ctx)
    for written in report.writes:
        rememberMaterializedFact(ctx, written.key, written.valueKey)
    nextSched := schedulerReport(sched, index, report)
    return nextSched

@[!pub]
fn buildProjects(state: CompilerState, projects: [ProjectInput]) -> ProjectBuild:
    return buildProjectsWithEncoding(state, projects, false, "")

fn buildProjectsWithEncoding(state: CompilerState, projects: [ProjectInput], includeEncoding: bool, compilerIdentity: string) -> ProjectBuild:
    return buildProjectsWithEncodingTarget(state, projects, includeEncoding, compilerIdentity, defaultTargetProfile())

fn buildProjectsWithEncodingTarget(state: CompilerState, projects: [ProjectInput], includeEncoding: bool, compilerIdentity: string, target: TargetProfile) -> ProjectBuild:
    return buildProjectsWithEncodingTargetProbe(state, projects, includeEncoding, compilerIdentity, target, emptySourceProbe(), true)

fn buildProjectForCheck(state: CompilerState, name: int, files: [ProjectFile], references: [int]) -> ProjectBuild:
    return buildProjectsWithEncodingTargetProbe(state, [<name: name, files: files, references: references>], false, "", defaultTargetProfile(), emptySourceProbe(), false)

fn buildProjectForCheckFromSourceProbe(state: CompilerState, name: int, files: [ProjectFile], references: [int], probe: SourceProbe) -> ProjectBuild:
    return buildProjectsWithEncodingTargetProbe(state, [<name: name, files: files, references: references>], false, "", defaultTargetProfile(), probe, false)

fn buildProjectsWithEncodingTargetProbe(state: CompilerState, projects: [ProjectInput], includeEncoding: bool, compilerIdentity: string, target: TargetProfile, sourceProbeData: SourceProbe, retainFull: bool) -> ProjectBuild:
    ctx: PipelineContext, mut = <
        state: state
        source: sourceProbeData.source
        syntax: <declarations: [], moduleSegments: []>
        graph: <graphCallEdges: [], taskValues: [], functionDomains: [], regionProfiles: []>
        constraints: <constraints: []>
        obligations: <obligations: []>
        typePost: <nodeTypes: [], typeRows: [], typeTerms: [], typeItems: []>
        projects: projects
        projectUnits: []
        graphs: <graphs: []>
        unitStarts: []
        closure: sourceProbeData.closure
        closureIdentity: sourceProbeData.closureIdentity
        sourceFileIds: sourceProbeData.sourceFileIds
        sourceLoaded: sourceProbeData.loaded
        target: target
        mapping: <targetKey: "", propertyKey: "", existenceKey: "", nodes: []>
        mappingReceipt: <planKey: "", targetKey: "", verified: false, problems: []>
        existence: <entries: []>
        completeness: <hdfgComplete: false, graphDerivationComplete: false, propertyAnalysisComplete: false, constraintComplete: false, obligationsComplete: false, existenceSettled: false, mappingComplete: false, encodingComplete: false, attestationComplete: false, verificationComplete: false>
        property: <functionEffects: [], graphFunctionEffects: [], functionPurity: [], solutionSpaces: [], determinism: [], resources: [], pointers: [], pointerAliases: [], bytePermissions: [], bytePermissionSummaries: [], bytePermissionObligations: []>
        compilerIdentity: compilerIdentity
        encoding: emptyEncodingInput()
        verification: <mappingReceiptVerified: false, encodingRoundTrip: false, problems: []>
        attestation: emptyArtifactAttestation()
        cirText: ""
        runtimeReads: []
        materializedFacts: []
        propertyKey: ""
        existenceKey: ""
    >
    specs := pipelineStageSpecsWithEncoding(includeEncoding)
    for problem in schedulerValidate(specs):
        span: Span = <start: <file: 0, line: 1, column: 1>, end: <file: 0, line: 1, column: 1>>
        ctx.state.diagnostics = [...ctx.state.diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::IceUnexpected, "stage plan: " + problem, span)]
    sched: Scheduler, mut = schedulerCreate(specs)
    keep: bool, mut = true
    while keep:
        ready := schedulerNextReady(sched)
        match ready:
            | none => keep = false
            | index => sched = runPipelineStage(sched, index, &mut ctx)
    // No stage is runnable any more: every remaining failure or unsatisfiable
    // task is a compiler-internal stage failure, never a silent success.
    for problem in schedulerStuck(sched):
        span: Span = <start: <file: 0, line: 1, column: 1>, end: <file: 0, line: 1, column: 1>>
        ctx.state.diagnostics = [...ctx.state.diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::IceUnexpected, "stage scheduler: " + problem, span)]
    if retainFull:
        return <
            state: ctx.state
            source: ctx.source
            syntax: ctx.syntax
            graph: ctx.graph
            constraints: ctx.constraints
            obligations: ctx.obligations
            typePost: ctx.typePost
            graphs: ctx.graphs
            diagnostics: ctx.state.diagnostics
            closure: ctx.closure
            closureIdentity: ctx.closureIdentity
            scheduler: sched
            targetProfile: ctx.target
            mapping: ctx.mapping
            mappingReceipt: ctx.mappingReceipt
            existence: ctx.existence
            property: ctx.property
            completeness: ctx.completeness
            encodingInput: ctx.encoding
            verification: ctx.verification
            attestation: ctx.attestation
            cirText: ctx.cirText
        >
    // Check-only builds consume source, diagnostics and closure identity. Avoid
    // copying the large graph/property/HDFG records into a temporary result that
    // the caller immediately discards.
    return <
        state: emptyCompilerState()
        source: ctx.source
        syntax: <declarations: [], moduleSegments: []>
        graph: <graphCallEdges: [], taskValues: [], functionDomains: [], regionProfiles: []>
        constraints: <constraints: []>
        obligations: <obligations: []>
        typePost: <nodeTypes: [], typeRows: [], typeTerms: [], typeItems: []>
        graphs: <graphs: []>
        diagnostics: ctx.state.diagnostics
        closure: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        closureIdentity: ctx.closureIdentity
        scheduler: <tasks: [], facts: [], scopeVersions: [], revision: 0, producers: [], factDependents: [], scopeDependents: [], requirementDependents: [], gateDependents: []>
        targetProfile: defaultTargetProfile()
        mapping: <targetKey: "", propertyKey: "", existenceKey: "", nodes: []>
        mappingReceipt: <planKey: "", targetKey: "", verified: false, problems: []>
        existence: <entries: []>
        property: <functionEffects: [], graphFunctionEffects: [], functionPurity: [], solutionSpaces: [], determinism: [], resources: [], pointers: [], pointerAliases: [], bytePermissions: [], bytePermissionSummaries: [], bytePermissionObligations: []>
        completeness: ctx.completeness
        encodingInput: emptyEncodingInput()
        verification: <mappingReceiptVerified: false, encodingRoundTrip: false, problems: []>
        attestation: emptyArtifactAttestation()
        cirText: ""
    >

// Incremental driver pre-check: load the source closure first (without parsing
// or deriving) and report whether the previous compilation still matches. The
// derivation is a cache of the identity, not an authority.
type SourceProbe = <
    source: SourceManager
    closure: SourceClosure
    closureIdentity: SourceClosureIdentity
    sourceFileIds: [[int]]
    loaded: bool
>

fn emptySourceProbe() -> SourceProbe:
    return <
        source: <files: [], main: none, prelude: none>
        closure: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        closureIdentity: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        sourceFileIds: []
        loaded: false
    >

fn sourceProbe(state: CompilerState, projects: [ProjectInput]) -> SourceProbe:
    probe: PipelineContext, mut = <
        state: state
        source: <files: [], main: none, prelude: none>
        syntax: <declarations: [], moduleSegments: []>
        graph: <graphCallEdges: [], taskValues: [], functionDomains: [], regionProfiles: []>
        constraints: <constraints: []>
        obligations: <obligations: []>
        typePost: <nodeTypes: [], typeRows: [], typeTerms: [], typeItems: []>
        projects: projects
        projectUnits: []
        graphs: <graphs: []>
        unitStarts: []
        closure: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        closureIdentity: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        sourceFileIds: []
        sourceLoaded: false
        target: defaultTargetProfile()
        mapping: <targetKey: "", propertyKey: "", existenceKey: "", nodes: []>
        mappingReceipt: <planKey: "", targetKey: "", verified: false, problems: []>
        existence: <entries: []>
        completeness: <hdfgComplete: false, graphDerivationComplete: false, propertyAnalysisComplete: false, constraintComplete: false, obligationsComplete: false, existenceSettled: false, mappingComplete: false, encodingComplete: false, attestationComplete: false, verificationComplete: false>
        property: <functionEffects: [], graphFunctionEffects: [], functionPurity: [], solutionSpaces: [], determinism: [], resources: [], pointers: [], pointerAliases: [], bytePermissions: [], bytePermissionSummaries: [], bytePermissionObligations: []>
        compilerIdentity: ""
        encoding: emptyEncodingInput()
        verification: <mappingReceiptVerified: false, encodingRoundTrip: false, problems: []>
        attestation: emptyArtifactAttestation()
        cirText: ""
        runtimeReads: []
        materializedFacts: []
        propertyKey: ""
        existenceKey: ""
    >
    runSourceLoadStage(&mut probe)
    return <
        source: probe.source
        closure: probe.closure
        closureIdentity: probe.closureIdentity
        sourceFileIds: probe.sourceFileIds
        loaded: true
    >

fn sourceClosureProbeIdentity(state: CompilerState, projects: [ProjectInput]) -> SourceClosureIdentity:
    return sourceProbe(state, projects).closureIdentity

// Project display names do not participate in the closure identity; the probe
// only loads roots, imports and module paths from the project file lists.
fn sourceClosureUnchanged(previousIdentity: SourceClosureIdentity, projects: [ProjectInput]) -> bool:
    probeState: CompilerState, mut = emptyCompilerState()
    return sourceClosureIdentityEquals(previousIdentity, sourceClosureProbeIdentity(probeState, projects))

// Every encoded jump must target a Label node that is still in the graph. A jump
// to a missing or non-label node cannot be lowered by any backend, so it is a
// graph-integrity error rather than a later backend failure.
fn verifyEncodedControlFlow(state: &mut CompilerState) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    count := sequenceCount(state.hdfg.nodes)
    for index in 0..count:
        node := state.hdfg.nodes[index]
        if node.operation == IROp::Jump:
            target := match node.operand1:
                | none => -1
                | found => found
            if target < 0 || target >= count:
                diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "jump at node " + intStr(index) + " has no target label", emptySpan())]
            else if state.hdfg.nodes[target].operation != IROp::Label:
                diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "jump at node " + intStr(index) + " targets a non-label node", emptySpan())]
    return diagnostics
