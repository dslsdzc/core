// === project_graph.cr ===
// Building a project graph from parsed files.
//
// The loader works on facts it can see: a file's path, the declarations the parser produced. This module turns those facts
// into the two things the rest of the pipeline needs — the module index of a project, and the resolution of every import —
// and reports what could not be resolved instead of dropping it.
//
// Ordering matters in one place: a unit's inherited `_import.cr` declarations come before its own. An inherited import
// establishes names the unit expects, so a unit's own import of the same name is the duplicate, not the other way round.

import @std fmt
import imports

// A parsed source file: its identity, its path, the module it contributes to, and what it declares.
type ParsedUnit = <
    // Every field is a word (a path is a string handle). A record nested inside a
    // record does not read back reliably once it sits in a sequence, so the source
    // fields are flattened here and the lists they index live in tables.
    fileId: int
    path: string
    moduleKey: int
    moduleStart: int
    moduleCount: int
    declStart: int
    declCount: int
>

// Append a unit's new declarations and point the unit at them. The old rows stay in
// the table, unused.
@[!pub]
fn withDeclarations(syntax: &mut SyntaxFacts, unit: ParsedUnit, declarations: [AstNode]) -> ParsedUnit:
    start := sequenceCount(syntax.declarations)
    for declaration in declarations:
        syntax.declarations = [...syntax.declarations, declaration]
    return <fileId: unit.fileId, path: unit.path, moduleKey: unit.moduleKey, moduleStart: unit.moduleStart, moduleCount: unit.moduleCount, declStart: start, declCount: sequenceCount(declarations)>

// A unit's declarations, rebuilt as a plain list of nodes for the passes that take
// one. The nodes themselves live in the flat table.
@[!pub]
fn declarationsOf(syntax: &SyntaxFacts, unit: ParsedUnit) -> [AstNode]:
    nodes: [AstNode], mut = []
    index: int, mut = 0
    while index < unit.declCount:
        position := unit.declStart + index
        if position >= 0 && position < sequenceCount(syntax.declarations):
            nodes = [...nodes, syntax.declarations[position]]
        index += 1
    return nodes

// A unit's module path segments, rebuilt from the flat table.
@[!pub]
fn moduleSegmentsOf(syntax: &SyntaxFacts, unit: ParsedUnit) -> [int]:
    segments: [int], mut = []
    index: int, mut = 0
    while index < unit.moduleCount:
        position := unit.moduleStart + index
        if position >= 0 && position < sequenceCount(syntax.moduleSegments):
            segments = [...segments, syntax.moduleSegments[position]]
        index += 1
    return segments

// One import and where it was resolved, or `none` when nothing provided it.
type ResolvedImport = <
    request: ImportRequest
    target: ImportTarget?
>

// Give a parsed file its identity: the `fileid` it declares, or its file name.
//
// The fileid is identity only. It is stored so diagnostics and de-duplication can name the file; nothing looks it up to
// find a module.
@[!pub]
fn parsedUnit(state: &mut CompilerState, syntax: &mut SyntaxFacts, path: string, declarations: [AstNode]) -> ParsedUnit:
    identity := match fileIdOf(declarations):
        | none => internString(state, fileStem(path))
        | declared => declared
    modulePath := unitModulePath(state, path, declarations)
    moduleStart := sequenceCount(syntax.moduleSegments)
    for segment in modulePath:
        syntax.moduleSegments = [...syntax.moduleSegments, segment]
    declStart := sequenceCount(syntax.declarations)
    for declaration in declarations:
        syntax.declarations = [...syntax.declarations, declaration]
    return <
        fileId: identity
        path: path
        moduleKey: modulePathKey(state, modulePath)
        moduleStart: moduleStart
        moduleCount: sequenceCount(modulePath)
        declStart: declStart
        declCount: sequenceCount(declarations)
    >

// A project's graph: its units and the references it declares.
@[!pub]
fn buildProjectGraph(name: int, units: [ParsedUnit], references: [int]) -> ProjectGraph:
    sourceUnits: [SourceUnit], mut = []
    for parsed in units:
        sourceUnits = [...sourceUnits, <fileId: parsed.fileId, path: parsed.path, moduleKey: parsed.moduleKey, moduleStart: parsed.moduleStart, moduleCount: parsed.moduleCount>]
    return <name, units: sourceUnits, references>

// Collect the declarations of every unit into its module scope.
//
// A directory manifest is skipped: `_import.cr` contributes imports, never declarations, so it has no module of its own.
@[!pub]
fn collectProjectBindings(state: &mut CompilerState, syntax: &SyntaxFacts, project: int, units: [ParsedUnit]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for parsed in units:
        if isImportManifest(parsed.path):
            next
        diagnostics = [...diagnostics, ...collectModuleBindingDeclarations(state, project, moduleSegmentsOf(syntax, parsed), declarationsOf(syntax, parsed))]
    return diagnostics

// Type declarations of every unit, collected after binding has registered the names.
fn collectProjectTypes(state: &mut CompilerState, syntax: &SyntaxFacts, units: [ParsedUnit]):
    for parsed in units:
        if isImportManifest(parsed.path):
            next
        collectTypeDeclarations(state, declarationsOf(syntax, parsed))

// The imports a unit sees: first from each inherited `_import.cr` in outermost-first order, then its own.
@[!pub]
// Resolve one unit's imports against the graph table.
@[!pub]
fn resolveUnitImports(syntax: &SyntaxFacts, state: &CompilerState, graphs: &Graphs, project: int, units: [ParsedUnit], index: int) -> <results: [ResolvedImport], segments: [int]>:
    // Two passes over the declarations: one collects the segment table, the other
    // names ranges in it. A `&mut` sequence parameter would not write back, so the
    // table is built by returning it.
    segments: [int], mut = []
    requests: [ImportRequest], mut = []
    if index >= 0 && index < sequenceCount(units):
        for manifestPath in inheritedManifests(sourceUnitsOf(units), index):
            match parsedUnitIndexByPath(units, manifestPath):
                | none =>
                    next
                | found =>
                    declared := declarationsOf(syntax, units[found])
                    part := importPathSegments(declared)
                    requests = [...requests, ...importRequestsOf(declared, sequenceCount(segments))]
                    segments = [...segments, ...part]
        own := declarationsOf(syntax, units[index])
        ownPart := importPathSegments(own)
        requests = [...requests, ...importRequestsOf(own, sequenceCount(segments))]
        segments = [...segments, ...ownPart]
    results: [ResolvedImport], mut = []
    for request in requests:
        target := resolveImport(state, graphs, project, units, request, segments)
        results = [...results, <request: request, target: target>]
    return <results: results, segments: segments>

// Diagnostics for imports that resolved to nothing.
//
// The message names the module path as the source wrote it (`a::b`), not the joined form used for lookup: a reader matches
// the text against the file they are looking at.
@[!pub]
fn importDiagnostics(state: &CompilerState, results: [ResolvedImport], segments: [int]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for result in results:
        diagnostics = match result.target:
            | none =>
                [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "cannot resolve import '" + importPathText(state, result.request, segments) + "'", <start: <file: 0, line: result.request.line, column: result.request.column>, end: <file: 0, line: result.request.line, column: result.request.column>>)]
            | found => diagnostics
    return diagnostics

fn importPathText(state: &CompilerState, request: ImportRequest, segments: [int]) -> string:
    prefix := match request.project >= 0:
        | true => "@" + internedString(state, request.project) + " "
        | false => ""
    pathText: string, mut = ""
    position: int, mut = 0
    for segment in pathOf(segments, request.pathStart, request.pathCount):
        if position > 0:
            pathText = pathText + "::"
        pathText = pathText + internedString(state, segment)
        position += 1
    return prefix + pathText

fn sourceUnitsOf(units: [ParsedUnit]) -> [SourceUnit]:
    sourceUnits: [SourceUnit], mut = []
    for parsed in units:
        sourceUnits = [...sourceUnits, <fileId: parsed.fileId, path: parsed.path, moduleKey: parsed.moduleKey, moduleStart: parsed.moduleStart, moduleCount: parsed.moduleCount>]
    return sourceUnits

fn parsedUnitIndexByPath(units: [ParsedUnit], path: string) -> int?:
    position: int, mut = 0
    for parsed in units:
        if streq(parsed.path, path) != 0:
            return position
        position += 1
    return none
