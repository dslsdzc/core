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
import imports
import lexer
import lower
import parse
import project_graph
import resolution
import source
import summary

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
    // Coupled-unit execution evidence: acyclic member graphs complete in one
    // value-stable pass; cyclic member graphs run to a value fixpoint.
    unitConverged: bool
    unitIterations: int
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
    projects: [ProjectInput]
    projectUnits: [[ParsedUnit]]
    graphs: Graphs
    unitStarts: [[int]]
    closure: SourceClosure
    closureIdentity: SourceClosureIdentity
    // File ids of the closure, grouped by project in load order. Syntax parses
    // these after SourceLoad has fixed the closure.
    sourceFileIds: [[int]]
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
    // Coupled-unit convergence result from the most recently run unit.
    unitConverged: bool
    unitIterations: int
>

// The directory a source file sits in, with its trailing separator: the root an
// import is resolved against.
fn sourceDirectoryOf(path: string) -> string:
    last := -1
    index: int, mut = 0
    while index < strlen(path):
        if byteLoad(path, index) == 47:
            last = index
        index += 1
    if last < 0:
        return ""
    return substr(path, 0, last + 1)

// Where a module path `a::b` may live, in the order the module loader tries them
// (§2.3): the importing file's directory, the standard library, then the current
// directory. The first candidate that names a non-empty file wins.
fn moduleFileCandidates(root: string, stem: string) -> [string]:
    return [root + stem + ".cr", "src/stdlib/" + stem + ".cr", stem + ".cr"]

// The file a module path names, or `none` when no search root has it.
fn findModuleFile(root: string, stem: string) -> string?:
    for path in moduleFileCandidates(root, stem):
        if strlen(readFile(path)) > 0:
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

fn scanSourceText(path: string, text: string) -> SourceScan:
    scanned := lexFile(text, 0, Dialect::V6)
    tokens := scanned.tokens
    imports: [string], mut = []
    modulePath: string, mut = fileStem(path)
    index: int, mut = 0
    while index < sequenceCount(tokens):
        current := index
        index += 1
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

fn buildProjectForEncoding(state: CompilerState, name: int, files: [ProjectFile], references: [int], compilerIdentity: string) -> ProjectBuild:
    return buildProjectsWithEncoding(state, [<name: name, files: files, references: references>], true, compilerIdentity)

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
        fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Type, ScopeKind::Closure, 0)
    ], gates: [], members: [], maxIterations: 1>

fn hdfgBuilderStageSpec() -> AnalysisSpec:
    return <name: "HDFGBuilder", requirements: [
        fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Hdfg, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 1)
    ], gates: [], members: [], maxIterations: 1>

fn graphDerivationStageSpec() -> AnalysisSpec:
    return <name: "GraphDerivation", requirements: [
        fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Graph, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Type, ScopeKind::Named, 1),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 2)
    ], gates: [fsKey(FactFamily::Complete, ScopeKind::Named, 1)], members: [], maxIterations: 1>

// TypeAnalysis, HDFGBuilder and GraphDerivation form one explicitly coupled
// unit: lowering discovers lambda function records and node result types while
// constructing the HDFG, and GraphDerivation consumes that graph. The unit
// reports the final TypeFacts, HDFG, GraphFacts and completeness facts after its
// internal fixed point converges.
fn typeGraphUnitSpec() -> AnalysisSpec:
    return <name: "TypeGraphUnit", requirements: [
        fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Type, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Hdfg, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 1),
        fsProduction(FactFamily::Graph, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Type, ScopeKind::Named, 1),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 2)
    ], gates: [], members: [
        typeAnalysisStageSpec(),
        hdfgBuilderStageSpec(),
        graphDerivationStageSpec()
    ], maxIterations: 4>

fn pipelineStageSpecs() -> [AnalysisSpec]:
    return [
        <name: "TargetLoad", requirements: [], productions: [
            fsProduction(FactFamily::Target, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1>,
        <name: "SourceLoad", requirements: [], productions: [
            fsProduction(FactFamily::Source, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1>,
        <name: "Syntax", requirements: [
            fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Syntax, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1>,
        <name: "Binding", requirements: [
            fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Binding, ScopeKind::Closure, 0)
        ], gates: [], members: [], maxIterations: 1>,
        typeGraphUnitSpec(),
        <name: "ConstraintExtraction", requirements: [
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Constraint, ScopeKind::Closure, 0),
            fsProduction(FactFamily::Complete, ScopeKind::Named, 9)
        ], gates: [], members: [], maxIterations: 1>,
        <name: "PropertyAnalysis", requirements: [
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Type, ScopeKind::Named, 1, true)
        ], productions: [
            fsProduction(FactFamily::Property, ScopeKind::Closure, 0),
            fsProduction(FactFamily::Complete, ScopeKind::Named, 3)
        ], gates: [
            fsKey(FactFamily::Complete, ScopeKind::Named, 1),
            fsKey(FactFamily::Complete, ScopeKind::Named, 2)
        ], members: [], maxIterations: 1>,
        <name: "Settlement", requirements: [
            fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Property, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Type, ScopeKind::Named, 1, true)
        ], productions: [
            fsProduction(FactFamily::Existence, ScopeKind::Closure, 0),
            fsProduction(FactFamily::Complete, ScopeKind::Named, 4)
        ], gates: [
            fsKey(FactFamily::Complete, ScopeKind::Named, 1),
            fsKey(FactFamily::Complete, ScopeKind::Named, 2),
            fsKey(FactFamily::Complete, ScopeKind::Named, 3)
        ], members: [], maxIterations: 1>,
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
        ], members: [], maxIterations: 1>,
        <name: "MappingVerification", requirements: [
            fsRequirement(FactFamily::Mapping, ScopeKind::Closure, 0, true),
            fsRequirement(FactFamily::Target, ScopeKind::Closure, 0, true)
        ], productions: [
            fsProduction(FactFamily::Receipt, ScopeKind::Closure, 0)
        ], gates: [
            fsKey(FactFamily::Complete, ScopeKind::Named, 5)
        ], members: [], maxIterations: 1>
    ]

fn encodingStageSpec() -> AnalysisSpec:
    return <name: "Encoding", requirements: [
        fsRequirement(FactFamily::Source, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Syntax, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Binding, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Type, ScopeKind::Named, 1, true),
        fsRequirement(FactFamily::Hdfg, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Graph, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Property, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Existence, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Mapping, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Receipt, ScopeKind::Closure, 0, true),
        fsRequirement(FactFamily::Target, ScopeKind::Closure, 0, true)
    ], productions: [
        fsProduction(FactFamily::Encoding, ScopeKind::Closure, 0),
        fsProduction(FactFamily::Complete, ScopeKind::Named, 6)
    ], gates: [
        fsKey(FactFamily::Complete, ScopeKind::Named, 5)
    ], members: [], maxIterations: 1>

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
    ], members: [], maxIterations: 1>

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
    ], members: [], maxIterations: 1>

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
    ], members: [], maxIterations: 1>

fn pipelineStageSpecsWithEncoding(includeEncoding: bool) -> [AnalysisSpec]:
    specs := pipelineStageSpecs()
    if includeEncoding:
        return [...specs, obligationGenerationStageSpec(), encodingStageSpec(), encodingVerificationStageSpec(), attestationStageSpec()]
    return specs

fn runEncodingStage(ctx: &mut PipelineContext, sched: Scheduler):
    sourceIdentity := match schedulerFactValue(sched, fsKey(FactFamily::Source, ScopeKind::Closure, 0)):
        | FactValue::SourceValue(<identity: identity>) => identity
        | _ => ctx.closureIdentity
    mapping := match schedulerFactValue(sched, fsKey(FactFamily::Mapping, ScopeKind::Closure, 0)):
        | FactValue::MappingValue(<plan: found>) => found
        | _ => ctx.mapping
    receipt := match schedulerFactValue(sched, fsKey(FactFamily::Receipt, ScopeKind::Closure, 0)):
        | FactValue::ReceiptValue(<receipt: found>) => found
        | _ => ctx.mappingReceipt
    existence := match schedulerFactValue(sched, fsKey(FactFamily::Existence, ScopeKind::Closure, 0)):
        | FactValue::ExistenceValue(<lattice: found>) => found
        | _ => ctx.existence
    ctx.encoding = encodingInputOf(&mut ctx.state, &ctx.source, sourceIdentity, mapping, receipt, existence)
    ctx.completeness = ctx.completeness... { encodingComplete: true }

fn runEncodingVerificationStage(ctx: &mut PipelineContext, sched: Scheduler):
    encoding := match schedulerFactValue(sched, fsKey(FactFamily::Encoding, ScopeKind::Closure, 0)):
        | FactValue::EncodingValue(<input: found>) => found
        | _ => ctx.encoding
    receipt := match schedulerFactValue(sched, fsKey(FactFamily::Receipt, ScopeKind::Closure, 0)):
        | FactValue::ReceiptValue(<receipt: found>) => found
        | _ => ctx.mappingReceipt
    roundTrip := ccrRoundTrip(&encoding.unit)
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
    sourceIdentity := match schedulerFactValue(sched, fsKey(FactFamily::Source, ScopeKind::Closure, 0)):
        | FactValue::SourceValue(<identity: identity>) => identity
        | _ => ctx.closureIdentity
    target := match schedulerFactValue(sched, fsKey(FactFamily::Target, ScopeKind::Closure, 0)):
        | FactValue::TargetValue(<profile: profile>) => profile
        | _ => ctx.target
    mapping := match schedulerFactValue(sched, fsKey(FactFamily::Mapping, ScopeKind::Closure, 0)):
        | FactValue::MappingValue(<plan: found>) => found
        | _ => ctx.mapping
    receipt := match schedulerFactValue(sched, fsKey(FactFamily::Receipt, ScopeKind::Closure, 0)):
        | FactValue::ReceiptValue(<receipt: found>) => found
        | _ => ctx.mappingReceipt
    encoding := match schedulerFactValue(sched, fsKey(FactFamily::Encoding, ScopeKind::Closure, 0)):
        | FactValue::EncodingValue(<input: found>) => found
        | _ => ctx.encoding
    verification := match schedulerFactValue(sched, fsKey(FactFamily::Verification, ScopeKind::Closure, 0)):
        | FactValue::VerificationValue(<facts: found>) => found
        | _ => ctx.verification
    obligations := match schedulerFactValue(sched, fsKey(FactFamily::Obligation, ScopeKind::Closure, 0)):
        | FactValue::ObligationValue(<obligations: found>) => found
        | _ => ctx.obligations
    cirDigest := contentDigest(hdfgText(&ctx.state, &ctx.graph, &ctx.property))
    hdfgKey := hdfgValueKey(ctx.state.hdfg)
    ctx.attestation = artifactAttestationOf(ctx.compilerIdentity, sourceIdentity, target, mapping, receipt, encoding, verification, obligations.obligations, hdfgKey, cirDigest)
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
            typedValue = FactValue::SyntaxValue(<facts: ctx.syntax>)
        else if production.family == FactFamily::Binding:
            typedValue = FactValue::BindingValue(<facts: ctx.state.bindings>)
        else if production.family == FactFamily::Type && production.scope.kind == ScopeKind::Closure:
            typedValue = FactValue::TypePreValue(<facts: ctx.state.types.preGraph>)
        else if production.family == FactFamily::Type && production.scope.kind == ScopeKind::Named && production.scope.id == 1:
            typedValue = FactValue::TypePostValue(<facts: ctx.state.types.postGraph>)
        else if production.family == FactFamily::Hdfg:
            typedValue = FactValue::HdfgValue(<graph: ctx.state.hdfg>)
        else if production.family == FactFamily::Graph:
            typedValue = FactValue::GraphValue(<facts: ctx.graph>)
        else if production.family == FactFamily::Constraint:
            typedValue = FactValue::ConstraintValue(<facts: ctx.constraints>)
        else if production.family == FactFamily::Obligation:
            typedValue = FactValue::ObligationValue(<obligations: ctx.obligations>)
        else if production.family == FactFamily::Property:
            typedValue = FactValue::PropertyValue(<facts: ctx.property>)
        else if production.family == FactFamily::Existence:
            typedValue = FactValue::ExistenceValue(<lattice: ctx.existence>)
        else if production.family == FactFamily::Mapping:
            typedValue = FactValue::MappingValue(<plan: ctx.mapping>)
        else if production.family == FactFamily::Receipt:
            typedValue = FactValue::ReceiptValue(<receipt: ctx.mappingReceipt>)
        else if production.family == FactFamily::Encoding:
            typedValue = FactValue::EncodingValue(<input: ctx.encoding>)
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
    reads: [FactRef], mut = []
    for requirement in spec.requirements:
        for entry in sched.facts:
            if requirementMatchesKey(requirement, entry.key):
                reads = [...reads, <key: entry.key, version: entry.version>]
    for gate in spec.gates:
        found := schedulerFact(sched, gate)
        match found:
            | none => none
            | entry => reads = [...reads, <key: entry.key, version: entry.version>]
    return <writes: writes, reads: reads, scopeReads: [], converged: true, iterations: 1>

fn runTargetLoadStage(ctx: &mut PipelineContext):
    ctx.target = defaultTargetProfile()

fn runSourceLoadStage(ctx: &mut PipelineContext):
    modules: [string], mut = []
    relations: [SourceClosureRelation], mut = []
    projectIndex: int, mut = 0
    while projectIndex < sequenceCount(ctx.projects):
        project := ctx.projects[projectIndex]
        fileIds: [int], mut = []
        fileImports: [[string]], mut = []
        for file in project.files:
            if sourcePathLoaded(&ctx.source, fileIds, file.path):
                next
            fileId := sourceAddFile(&mut ctx.source, file.path, file.text, 0)
            fileIds = [...fileIds, fileId]
            scan := scanSourceText(file.path, file.text)
            fileImports = [...fileImports, scan.imports]
            modules = [...modules, scan.modulePath + "=" + file.path]
        root := ""
        if sequenceCount(project.files) > 0:
            root = sourceDirectoryOf(project.files[0].path)
        rounds: int, mut = 0
        added: bool, mut = true
        while added && rounds < 16:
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
                            text := readFile(path)
                            if strlen(text) == 0:
                                next
                            newId := sourceAddFile(&mut ctx.source, path, text, 0)
                            fileIds = [...fileIds, newId]
                            scan := scanSourceText(path, text)
                            fileImports = [...fileImports, scan.imports]
                            modules = [...modules, scan.modulePath + "=" + path]
                            added = true
                index += 1
            rounds += 1
        // The runtime ABI module is part of the closure when present.
        match findModuleFile(root, "runtime_abi"):
            | none => none
            | path =>
                if sourcePathLoaded(&ctx.source, fileIds, path) == false:
                    text := readFile(path)
                    if strlen(text) > 0:
                        newId := sourceAddFile(&mut ctx.source, path, text, 0)
                        fileIds = [...fileIds, newId]
                        scan := scanSourceText(path, text)
                        fileImports = [...fileImports, scan.imports]
                        modules = [...modules, scan.modulePath + "=" + path]
        ctx.sourceFileIds = [...ctx.sourceFileIds, fileIds]
        projectIndex += 1
    roots: [string], mut = []
    for project in ctx.projects:
        for file in project.files:
            roots = [...roots, file.path]
    ctx.closure = sourceClosureOf(&ctx.source, roots, modules, [], relations)
    ctx.closureIdentity = sourceClosureIdentity(ctx.closure)

fn parseSourceUnit(state: CompilerState, syntax: &mut SyntaxFacts, path: string, text: string, fileId: int) -> <state: CompilerState, unit: ParsedUnit>:
    working: CompilerState, mut = state
    scanned := lexFile(text, fileId, Dialect::V6)
    working.tokens = scanned.tokens
    working.diagnostics = [...working.diagnostics, ...scanned.errors]
    parsed := parseAll(working, newParserCursor())
    after: CompilerState, mut = parsed.state
    unit := parsedUnit(&mut after, syntax, path, parsed.declarations)
    return <state: after, unit>

fn runSyntaxStage(ctx: &mut PipelineContext):
    prepareLowering(&mut ctx.state)
    syntax: SyntaxFacts, mut = <declarations: [], moduleSegments: []>
    projectUnits: [[ParsedUnit]], mut = []
    projectIndex: int, mut = 0
    while projectIndex < sequenceCount(ctx.projects):
        units: [ParsedUnit], mut = []
        for fileId in ctx.sourceFileIds[projectIndex]:
            source := ctx.source.files[fileId]
            parsed := parseSourceUnit(ctx.state, &mut syntax, source.path, source.text, fileId)
            ctx.state = parsed.state
            units = [...units, parsed.unit]
        projectUnits = [...projectUnits, units]
        projectIndex += 1
    ctx.projectUnits = projectUnits
    projectIndex = 0
    while projectIndex < sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units: [ParsedUnit], mut = ctx.projectUnits[projectIndex]
        unitIndex: int, mut = 0
        while unitIndex < sequenceCount(units):
            unit := units[unitIndex]
            evaluated := evaluateComptimeDeclarations(&mut ctx.state, declarationsOf(&syntax, unit))
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...evaluated.diagnostics]
            units = replaceItem(units, unitIndex, withDeclarations(&mut syntax, unit, evaluated.declarations))
            unitIndex += 1
        ctx.projectUnits = replaceItem(ctx.projectUnits, projectIndex, units)
        projectIndex += 1
    ctx.syntax = syntax

fn runBindingStage(ctx: &mut PipelineContext):
    graphList: [ProjectGraph], mut = []
    projectIndex: int, mut = 0
    while projectIndex < sequenceCount(ctx.projects):
        graphList = [...graphList, buildProjectGraph(ctx.projects[projectIndex].name, ctx.projectUnits[projectIndex], ctx.projects[projectIndex].references)]
        projectIndex += 1
    ctx.graphs = <graphs: graphList>
    projectIndex = 0
    while projectIndex < sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        ctx.state.diagnostics = [...ctx.state.diagnostics, ...collectProjectBindings(&mut ctx.state, &ctx.syntax, projectIndex, ctx.projectUnits[projectIndex])]
        projectIndex += 1
    projectIndex = 0
    while projectIndex < sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units := ctx.projectUnits[projectIndex]
        unitIndex: int, mut = 0
        while unitIndex < sequenceCount(units):
            unit := units[unitIndex]
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...resolveUnit(&mut ctx.state, &ctx.syntax, &ctx.graphs, projectIndex, units, unitIndex)]
            unitIndex += 1
        projectIndex += 1
    // Function-local scopes and parameter bindings belong to BindingFacts, so
    // body name resolution completes here rather than in TypeAnalysis.
    projectIndex = 0
    while projectIndex < sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units := ctx.projectUnits[projectIndex]
        unitIndex: int, mut = 0
        while unitIndex < sequenceCount(units):
            unit := units[unitIndex]
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...resolveModuleFunctionBodies(&mut ctx.state, projectIndex, moduleSegmentsOf(&ctx.syntax, unit), declarationsOf(&ctx.syntax, unit))]
            unitIndex += 1
        projectIndex += 1

fn runTypeAnalysisStage(ctx: &mut PipelineContext):
    projectIndex: int, mut = 0
    while projectIndex < sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        collectProjectTypes(&mut ctx.state, &ctx.syntax, ctx.projectUnits[projectIndex])
        projectIndex += 1
    unitStarts: [[int]], mut = []
    projectIndex = 0
    while projectIndex < sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        starts: [int], mut = []
        for unit in ctx.projectUnits[projectIndex]:
            starts = [...starts, sequenceCount(ctx.state.types.preGraph.functions)]
            registerFunctionRecords(&mut ctx.state, declarationsOf(&ctx.syntax, unit))
        unitStarts = [...unitStarts, starts]
        projectIndex += 1
    ctx.unitStarts = unitStarts

fn typeGraphUnitOutputKey(state: &CompilerState, graph: &GraphFacts, completeness: CompletenessFacts) -> string:
    text: string, mut = preGraphTypeFactsValueKey(state.types.preGraph)
    text = text + "|" + hdfgValueKey(state.hdfg)
    text = text + "|" + graphFactsValueKey(graph)
    text = text + "|" + postGraphTypeFactsValueKey(state.types.postGraph)
    text = text + "|" + completenessFactValueKey(completeness, 1)
    text = text + "|" + completenessFactValueKey(completeness, 2)
    return text

// The coupled unit's members mutate nested records, so a record alias is not an
// independent snapshot. Capture every field the unit can touch into fresh
// records; the arrays themselves are immutable values.
type TypeGraphUnitSnapshot = <
    types: TypeFacts
    hdfg: Hdfg
    diagnostics: [Diagnostic]
    lowering: LoweringWorkspace
    sequenceDataName: int
    sequenceLengthName: int
    strings: [string]
>

fn snapshotTypeGraphUnit(state: &CompilerState) -> TypeGraphUnitSnapshot:
    pre := state.types.preGraph
    hdfg := state.hdfg
    lowering := state.lowering
    return <
        types: <
            preGraph: <
                structs: pre.structs
                enums: pre.enums
                typeAliases: pre.typeAliases
                interfaces: pre.interfaces
                implInfos: pre.implInfos
                typeRows: pre.typeRows
                typeTerms: pre.typeTerms
                typeItems: pre.typeItems
                signatureOfFunction: pre.signatureOfFunction
                functionParameters: pre.functionParameters
                symbolType: pre.symbolType
                functions: pre.functions
            >
            postGraph: <nodeTypes: state.types.postGraph.nodeTypes>
        >
        hdfg: <
            nodes: hdfg.nodes
            nodeRegions: hdfg.nodeRegions
            nodeSources: hdfg.nodeSources
            nodeArguments: hdfg.nodeArguments
            subgraphs: hdfg.subgraphs
            graphCallEdges: hdfg.graphCallEdges
            cases: hdfg.cases
            varProducers: <values: hdfg.varProducers.values, count: hdfg.varProducers.count>
            variableCount: hdfg.variableCount
            variableTypes: hdfg.variableTypes
            variableMutable: hdfg.variableMutable
            variableBindingCount: hdfg.variableBindingCount
            globalVariables: <values: hdfg.globalVariables.values, count: hdfg.globalVariables.count>
            dataflowFunctionStarts: hdfg.dataflowFunctionStarts
            dataflowFunctionCounts: hdfg.dataflowFunctionCounts
        >
        diagnostics: state.diagnostics
        lowering: <
            currentSpan: lowering.currentSpan
            currentFunction: lowering.currentFunction
            currentProject: lowering.currentProject
            subgraphStack: lowering.subgraphStack
            scopeCounter: lowering.scopeCounter
            loopStack: lowering.loopStack
            errorSinks: lowering.errorSinks
        >
        sequenceDataName: state.sequenceDataName
        sequenceLengthName: state.sequenceLengthName
        strings: state.strings
    >

fn restoreTypeGraphUnit(state: &mut CompilerState, snapshot: TypeGraphUnitSnapshot):
    pre := snapshot.types.preGraph
    hdfg := snapshot.hdfg
    lowering := snapshot.lowering
    state.types = <
        preGraph: <
            structs: pre.structs
            enums: pre.enums
            typeAliases: pre.typeAliases
            interfaces: pre.interfaces
            implInfos: pre.implInfos
            typeRows: pre.typeRows
            typeTerms: pre.typeTerms
            typeItems: pre.typeItems
            signatureOfFunction: pre.signatureOfFunction
            functionParameters: pre.functionParameters
            symbolType: pre.symbolType
            functions: pre.functions
        >
        postGraph: <nodeTypes: snapshot.types.postGraph.nodeTypes>
    >
    state.hdfg = <
        nodes: hdfg.nodes
        nodeRegions: hdfg.nodeRegions
        nodeSources: hdfg.nodeSources
        nodeArguments: hdfg.nodeArguments
        subgraphs: hdfg.subgraphs
        graphCallEdges: hdfg.graphCallEdges
        cases: hdfg.cases
        varProducers: <values: hdfg.varProducers.values, count: hdfg.varProducers.count>
        variableCount: hdfg.variableCount
        variableTypes: hdfg.variableTypes
        variableMutable: hdfg.variableMutable
        variableBindingCount: hdfg.variableBindingCount
        globalVariables: <values: hdfg.globalVariables.values, count: hdfg.globalVariables.count>
        dataflowFunctionStarts: hdfg.dataflowFunctionStarts
        dataflowFunctionCounts: hdfg.dataflowFunctionCounts
    >
    state.diagnostics = snapshot.diagnostics
    state.lowering = <
        currentSpan: lowering.currentSpan
        currentFunction: lowering.currentFunction
        currentProject: lowering.currentProject
        subgraphStack: lowering.subgraphStack
        scopeCounter: lowering.scopeCounter
        loopStack: lowering.loopStack
        errorSinks: lowering.errorSinks
    >
    state.sequenceDataName = snapshot.sequenceDataName
    state.sequenceLengthName = snapshot.sequenceLengthName
    state.strings = snapshot.strings

// Run the coupled members from the same pre-unit snapshot in every round and
// compare the unit's output values, not versions. A round is only a fixpoint
// when the outputs equal the previous round's outputs.
fn runTypeGraphUnitStage(ctx: &mut PipelineContext, spec: AnalysisSpec):
    if memberGraphHasCycle(spec.members) == false:
        runTypeAnalysisStage(ctx)
        runHdfgStage(ctx)
        runGraphDerivationStage(ctx)
        ctx.unitConverged = true
        ctx.unitIterations = 1
        return
    base := snapshotTypeGraphUnit(&ctx.state)
    baseCompleteness := ctx.completeness
    previous := ""
    converged: bool, mut = false
    iterations: int, mut = 0
    while iterations < spec.maxIterations && converged == false:
        if iterations > 0:
            restoreTypeGraphUnit(&mut ctx.state, base)
            ctx.completeness = <
                hdfgComplete: baseCompleteness.hdfgComplete
                graphDerivationComplete: baseCompleteness.graphDerivationComplete
                propertyAnalysisComplete: baseCompleteness.propertyAnalysisComplete
                constraintComplete: baseCompleteness.constraintComplete
                obligationsComplete: baseCompleteness.obligationsComplete
                existenceSettled: baseCompleteness.existenceSettled
                mappingComplete: baseCompleteness.mappingComplete
                encodingComplete: baseCompleteness.encodingComplete
                attestationComplete: baseCompleteness.attestationComplete
                verificationComplete: baseCompleteness.verificationComplete
            >
        runTypeAnalysisStage(ctx)
        runHdfgStage(ctx)
        runGraphDerivationStage(ctx)
        iterations += 1
        current := typeGraphUnitOutputKey(&ctx.state, &ctx.graph, ctx.completeness)
        if iterations > 1 && strcmp(current, previous) == 0:
            converged = true
        previous = current
    ctx.unitConverged = converged
    ctx.unitIterations = iterations

fn runHdfgStage(ctx: &mut PipelineContext):
    projectIndex: int, mut = 0
    while projectIndex < sequenceCount(ctx.projectUnits):
        ctx.state.lowering.currentProject = projectIndex
        units := ctx.projectUnits[projectIndex]
        unitIndex: int, mut = 0
        while unitIndex < sequenceCount(units):
            unit := units[unitIndex]
            firstFunction := ctx.unitStarts[projectIndex][unitIndex]
            lowered := lowerDeclarations(&mut ctx.state, declarationsOf(&ctx.syntax, unit), firstFunction)
            ctx.state.diagnostics = [...ctx.state.diagnostics, ...lowered.diagnostics]
            unitIndex += 1
        projectIndex += 1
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
    ctx.completeness = ctx.completeness... { hdfgComplete: true }

fn runGraphDerivationStage(ctx: &mut PipelineContext):
    // Graph derivation: task origins are rebuilt from the Spawn nodes.
    ctx.graph = ctx.graph... { taskValues: taskOriginsOf(&ctx.state.hdfg) }
    // Post-graph type facts: node result types are derived from the HDFG and the
    // pre-graph type facts; the HDFG nodes themselves are not rewritten.
    nodeTypes := assignNodeTypes(&mut ctx.state)
    ctx.state.types.postGraph.nodeTypes = nodeTypes
    // Dynamic dispatch targets resolve only after types exist, because the receiver's type decides the impl.
    // The resolved call structure is GraphFacts; the HDFG's raw call records stay untouched.
    ctx.graph = ctx.graph... { graphCallEdges: resolvedCallEdgesOf(&ctx.state), functionDomains: graphFunctionDomainsOf(&ctx.state), regionProfiles: classificationProfilesOf(&ctx.state.hdfg) }
    ctx.state.diagnostics = [...ctx.state.diagnostics, ...checkImplSatisfaction(&mut ctx.state)]
    ctx.completeness = ctx.completeness... { graphDerivationComplete: true }

fn constraintFunctionOfNode(state: &CompilerState, nodeIndex: int) -> int?:
    count := sequenceCount(state.hdfg.dataflowFunctionStarts)
    index: int, mut = 0
    while index < count:
        start := state.hdfg.dataflowFunctionStarts[index]
        if index < sequenceCount(state.hdfg.dataflowFunctionCounts):
            size := state.hdfg.dataflowFunctionCounts[index]
            if nodeIndex >= start && nodeIndex < start + size:
                return index
        index += 1
    return none

fn constraintFactsOf(state: &CompilerState) -> ConstraintFacts:
    constraints: [ConstraintFact], mut = []
    nodeIndex: int, mut = 0
    count := sequenceCount(state.hdfg.nodes)
    while nodeIndex < count:
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::Directive:
            kind := match node.auxiliary:
                | none => -1
                | found => found
            span := match nodeIndex < sequenceCount(state.hdfg.nodeSources):
                | true => state.hdfg.nodeSources[nodeIndex]
                | false => none
            constraints = [...constraints, <
                nodeIndex: nodeIndex
                kind: kind
                conditionVariable: node.operand1
                functionIndex: constraintFunctionOfNode(state, nodeIndex)
                sourceSpan: span
            >]
        nodeIndex += 1
    return <constraints: constraints>

fn runConstraintExtractionStage(ctx: &mut PipelineContext):
    ctx.constraints = constraintFactsOf(&ctx.state)
    ctx.completeness = ctx.completeness... { constraintComplete: true }

fn runPropertyAnalysisStage(ctx: &mut PipelineContext):
    // Error sets and purity are graph facts. They run after the final edge set, so dynamic dispatch resolution is part of their input.
    ctx.property = ctx.property... { graphFunctionEffects: graphEffectRowsOf(&ctx.state, &ctx.graph) }
    ctx.property = ctx.property... { functionPurity: graphPurityOf(&ctx.state, &ctx.graph) }
    pointers := propertyPointerFactsOf(&ctx.state, &ctx.graph)
    ctx.property = ctx.property... {
        solutionSpaces: solutionSpacesOf(&ctx.state, hdfgValueKey(ctx.state.hdfg), &ctx.graph)
        determinism: propertyDeterminismFactsOf(&ctx.state, &ctx.graph)
        resources: propertyResourceFactsOf(&ctx.state, &ctx.graph)
        pointers: pointers
        pointerAliases: propertyPointerAliasFactsOf(&ctx.state, pointers)
    }
    ctx.completeness = ctx.completeness... { propertyAnalysisComplete: true }

fn runObligationGenerationStage(ctx: &mut PipelineContext):
    ctx.obligations = <obligations: csrObligationsOf(&ctx.state, &ctx.property, &ctx.constraints, &ctx.source)>
    ctx.completeness = ctx.completeness... { obligationsComplete: true }

fn runSettlementStage(ctx: &mut PipelineContext, sched: Scheduler):
    // Settlement consumes the HDFG and PreGraph type facts, not hidden state
    // fields. The fallbacks only cover a missing fact in an invalid schedule;
    // a valid schedule has already installed both records.
    hdfg := match schedulerFactValue(sched, fsKey(FactFamily::Hdfg, ScopeKind::Closure, 0)):
        | FactValue::HdfgValue(<graph: graph>) => graph
        | _ => ctx.state.hdfg
    parameters := match schedulerFactValue(sched, fsKey(FactFamily::Type, ScopeKind::Closure, 0)):
        | FactValue::TypePreValue(<facts: pre>) => pre.functionParameters
        | _ => ctx.state.types.preGraph.functionParameters
    ctx.existence = existenceLatticeOf(hdfg, parameters)
    ctx.completeness = ctx.completeness... { existenceSettled: true }

fn runMappingStage(ctx: &mut PipelineContext, sched: Scheduler):
    hdfg := match schedulerFactValue(sched, fsKey(FactFamily::Hdfg, ScopeKind::Closure, 0)):
        | FactValue::HdfgValue(<graph: graph>) => graph
        | _ => ctx.state.hdfg
    graph := match schedulerFactValue(sched, fsKey(FactFamily::Graph, ScopeKind::Closure, 0)):
        | FactValue::GraphValue(<facts: facts>) => facts
        | _ => ctx.graph
    target := match schedulerFactValue(sched, fsKey(FactFamily::Target, ScopeKind::Closure, 0)):
        | FactValue::TargetValue(<profile: profile>) => profile
        | _ => ctx.target
    ctx.mapping = buildMappingPlan(&hdfg, &graph, target)
    ctx.completeness = ctx.completeness... { mappingComplete: true }

fn runMappingVerificationStage(ctx: &mut PipelineContext, sched: Scheduler):
    plan := match schedulerFactValue(sched, fsKey(FactFamily::Mapping, ScopeKind::Closure, 0)):
        | FactValue::MappingValue(<plan: found>) => found
        | _ => ctx.mapping
    target := match schedulerFactValue(sched, fsKey(FactFamily::Target, ScopeKind::Closure, 0)):
        | FactValue::TargetValue(<profile: profile>) => profile
        | _ => ctx.target
    ctx.mappingReceipt = verifyMappingPlan(plan, target)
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
        | FactValue::TypePostValue(<facts: facts>) => ctx.state.types.postGraph = facts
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
        | FactValue::CompleteValue => next
        | FactValue::NoValue => next

// A stage starts from the facts its declaration requires. The typed fact values
// are the handoff; CompilerState/PipelineContext fields are the working copies
// the stage mutates while producing its own outputs.
fn materializeStageInputs(sched: Scheduler, spec: AnalysisSpec, ctx: &mut PipelineContext):
    for requirement in spec.requirements:
        for entry in sched.facts:
            if requirementMatchesKey(requirement, entry.key):
                materializeFactValue(entry.value, ctx)

fn runPipelineStage(sched: Scheduler, index: int, ctx: &mut PipelineContext) -> Scheduler:
    spec := sched.tasks[index].spec
    materializeStageInputs(sched, spec, ctx)
    match spec.name:
        | "TargetLoad" => runTargetLoadStage(ctx)
        | "SourceLoad" => runSourceLoadStage(ctx)
        | "Syntax" => runSyntaxStage(ctx)
        | "Binding" => runBindingStage(ctx)
        | "TypeGraphUnit" => runTypeGraphUnitStage(ctx, spec)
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
    report: FactReport, mut = stageFactReport(sched, spec, ctx)
    if spec.name == "TypeGraphUnit":
        report = report... { converged: ctx.unitConverged, iterations: ctx.unitIterations }
    return schedulerReport(sched, index, report)

@[!pub]
fn buildProjects(state: CompilerState, projects: [ProjectInput]) -> ProjectBuild:
    return buildProjectsWithEncoding(state, projects, false, "")

fn buildProjectsWithEncoding(state: CompilerState, projects: [ProjectInput], includeEncoding: bool, compilerIdentity: string) -> ProjectBuild:
    ctx: PipelineContext, mut = <
        state: state
        source: <files: [], main: none, prelude: none>
        syntax: <declarations: [], moduleSegments: []>
        graph: <graphCallEdges: [], taskValues: [], functionDomains: [], regionProfiles: []>
        constraints: <constraints: []>
        obligations: <obligations: []>
        projects: projects
        projectUnits: []
        graphs: <graphs: []>
        unitStarts: []
        closure: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        closureIdentity: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        sourceFileIds: []
        target: defaultTargetProfile()
        mapping: <targetKey: "", nodes: []>
        mappingReceipt: <planKey: "", targetKey: "", verified: false, problems: []>
        existence: <entries: []>
        completeness: <hdfgComplete: false, graphDerivationComplete: false, propertyAnalysisComplete: false, constraintComplete: false, obligationsComplete: false, existenceSettled: false, mappingComplete: false, encodingComplete: false, attestationComplete: false, verificationComplete: false>
        property: <functionEffects: [], graphFunctionEffects: [], functionPurity: [], solutionSpaces: [], determinism: [], resources: [], pointers: [], pointerAliases: []>
        compilerIdentity: compilerIdentity
        encoding: emptyEncodingInput()
        verification: <mappingReceiptVerified: false, encodingRoundTrip: false, problems: []>
        attestation: emptyArtifactAttestation()
        unitConverged: true
        unitIterations: 1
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
    return <
        state: ctx.state
        source: ctx.source
        syntax: ctx.syntax
        graph: ctx.graph
        constraints: ctx.constraints
        obligations: ctx.obligations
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
        unitConverged: ctx.unitConverged
        unitIterations: ctx.unitIterations
    >

// Incremental driver pre-check: load the source closure first (without parsing
// or deriving) and report whether the previous compilation still matches. The
// derivation is a cache of the identity, not an authority.
fn sourceClosureProbeIdentity(state: CompilerState, projects: [ProjectInput]) -> SourceClosureIdentity:
    probe: PipelineContext, mut = <
        state: state
        source: <files: [], main: none, prelude: none>
        syntax: <declarations: [], moduleSegments: []>
        graph: <graphCallEdges: [], taskValues: [], functionDomains: [], regionProfiles: []>
        constraints: <constraints: []>
        obligations: <obligations: []>
        projects: projects
        projectUnits: []
        graphs: <graphs: []>
        unitStarts: []
        closure: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        closureIdentity: <roots: [], modules: [], relations: [], files: [], semanticOptions: []>
        sourceFileIds: []
        target: defaultTargetProfile()
        mapping: <targetKey: "", nodes: []>
        mappingReceipt: <planKey: "", targetKey: "", verified: false, problems: []>
        existence: <entries: []>
        completeness: <hdfgComplete: false, graphDerivationComplete: false, propertyAnalysisComplete: false, constraintComplete: false, obligationsComplete: false, existenceSettled: false, mappingComplete: false, encodingComplete: false, attestationComplete: false, verificationComplete: false>
        property: <functionEffects: [], graphFunctionEffects: [], functionPurity: [], solutionSpaces: [], determinism: [], resources: [], pointers: [], pointerAliases: []>
        compilerIdentity: ""
        encoding: emptyEncodingInput()
        verification: <mappingReceiptVerified: false, encodingRoundTrip: false, problems: []>
        attestation: emptyArtifactAttestation()
        unitConverged: true
        unitIterations: 1
    >
    runSourceLoadStage(&mut probe)
    return probe.closureIdentity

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
    index: int, mut = 0
    count := sequenceCount(state.hdfg.nodes)
    while index < count:
        node := state.hdfg.nodes[index]
        if node.operation == IROp::Jump:
            target := match node.operand1:
                | none => -1
                | found => found
            if target < 0 || target >= count:
                diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "jump at node " + intStr(index) + " has no target label", <start: 0, end: 0>)]
            else if state.hdfg.nodes[target].operation != IROp::Label:
                diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "jump at node " + intStr(index) + " targets a non-label node", <start: 0, end: 0>)]
        index += 1
    return diagnostics
