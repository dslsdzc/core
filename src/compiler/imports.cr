// === imports.cr ===
// Projects, graphs, module paths and imports.
//
// The model has four independent responsibilities, and none of them is derived from another:
//
//   fileid      identity of a source file. It is not a module name and takes no part in name resolution.
//   mod         a module path inside the project's graph. `::` separates its segments. It says nothing about where
//               the file lives on disk.
//   import      connects graphs. `import a::b` names a module path in this project's graph; `import @acme a::b` names a
//               module path in the graph of the project `acme`.
//   pub         declares a port: a function a graph allows other graphs to reach. Inside the graph, `pub` adds nothing.
//
// A project *is* its graph: there is no second "library" identity to keep in step. Physical location comes from the
// workspace that lists a project's files, so nothing here turns a module path into a file-system path.

import @std byteOps
import @std fmt

// One import as the loader needs it: the module path, the project a cross-graph import names, and where it was written.
// A module path is a run in the caller's segment table: a record that carried the
// segment list itself would put a sequence inside a record inside a sequence,
// which is a shape this backend does not carry reliably.
type ImportRequest = <
    // `-1` says "none": an optional inside a record inside a sequence is the shape
    // that does not survive a read-back.
    project: int
    pathStart: int
    pathCount: int
    alias: int
    // Where the import was written. A nested `Span` inside a record inside a
    // sequence is the shape that does not survive a read-back, so the position is
    // carried as plain words.
    line: int
    column: int
>

// The segments of one request, rebuilt as a plain list of words for the lookups
// that take one.
fn pathOf(segments: [int], start: int, count: int) -> [int]:
    path: [int], mut = []
    index: int, mut = 0
    while index < count:
        position := start + index
        if position >= 0 && position < sequenceCount(segments):
            path = [...path, segments[position]]
        index += 1
    return path

// Collect every import of a file, in source order.
//
// Only top-level declarations are walked: an `import` inside a function body is rejected by the parser, so descending
// into bodies would re-check the parser's work.
@[!pub]
fn importPathSegments(declarations: [AstNode]) -> [int]:
    // The module-path segments of a file's imports, in source order. This is a
    // separate pass so the requests can name a range instead of carrying a list:
    // a sequence written through a `&mut` parameter does not reach the caller.
    all: [int], mut = []
    for declaration in declarations:
        match declaration:
            | AstNode::Import(<span: span, project: project, path: path, alias: alias>) =>
                for segment in path:
                    all = [...all, segment]
            | _ => next
    return all

// Collect every import of a file, in source order. `base` is where this file's
// segments begin in the caller's table.
fn importRequestsOf(declarations: [AstNode], base: int) -> [ImportRequest]:
    requests: [ImportRequest], mut = []
    cursor: int, mut = base
    for declaration in declarations:
        match declaration:
            | AstNode::Import(<span: span, project: project, path: path, alias: alias>) =>
                projectValue := match project:
                    | none => -1
                    | found => found
                aliasValue := match alias:
                    | none => -1
                    | found => found
                requests = [...requests, <
                    project: projectValue
                    pathStart: cursor
                    pathCount: sequenceCount(path)
                    alias: aliasValue
                    line: span.start.line
                    column: span.start.column
                >]
                cursor += sequenceCount(path)
            | _ => next
    return requests

// ── File identity ──

// The file identifier a file declares, or `none` when it declares none.
//
// The identifier exists so a file can be named in diagnostics and de-duplicated. It is deliberately not the thing an
// import looks up: renaming a file, or giving it a `fileid`, does not change which module path it contributes to.
@[!pub]
fn fileIdOf(declarations: [AstNode]) -> int?:
    found: int?, mut = none
    for declaration in declarations:
        found = match declaration:
            | AstNode::FileId(<span: _, identifier: identifier>) => identifier
            | _ => found
    return found

// The module path a file declares with `mod`, or `none` when it declares none.
@[!pub]
fn modulePathOf(declarations: [AstNode]) -> [int]?:
    found: [int]?, mut = none
    for declaration in declarations:
        found = match declaration:
            | AstNode::ModuleDecl(<span: _, path: path>) => path
            | _ => found
    return found

// The module path a file contributes: what `mod` declares, or — when it declares nothing — the file's own name.
//
// The default is needed because a file without `mod` still has declarations, and those declarations have to be reachable
// by *some* module path; otherwise no import could ever name them.
@[!pub]
fn unitModulePath(state: &mut CompilerState, path: string, declarations: [AstNode]) -> [int]:
    return match modulePathOf(declarations):
        | none => [internString(state, fileStem(path))]
        | declared => declared

// A file's name without its directory and without `.cr`.
@[!pub]
fn fileStem(path: string) -> string:
    lastSlash: int, mut = 0
    position: int, mut = 0
    while position < strlen(path):
        if textByteAt(path, position) == 47:
            lastSlash = position
        position += 1
    name := substr(path, lastSlash + 1, strlen(path) - lastSlash - 1)
    if strlen(name) > 3 && streq(substr(name, strlen(name) - 3, 3), ".cr") != 0:
        return substr(name, 0, strlen(name) - 3)
    return name

// ── Projects and graphs ──

// One source file as the graph sees it.
type SourceUnit = <
    fileId: int
    path: string
    // The module path as one interned key: two paths are the same when their keys
    // are equal.
    moduleKey: int
    // The path's segments, as a range in the unit's segment table.
    moduleStart: int
    moduleCount: int
>

// The interned key of a module path: its segments joined in order.
@[!pub]
fn modulePathKey(state: &mut CompilerState, path: [int]) -> int:
    text: string, mut = ""
    position: int, mut = 0
    for segment in path:
        if position > 0:
            text = text + "::"
        text = text + internedString(state, segment)
        position += 1
    return internString(state, text)

// A project is one graph. `references` lists the graphs this one may import from, as indices into the graph table; a
// cross-graph import is only honoured when the target is among them.
type ProjectGraph = <
    name: int
    units: [ParsedUnit]
    references: [int]
>

// All projects of one compilation.
type Graphs = <
    graphs: [ProjectGraph]
>

// The project index of a graph by name, or `none`.
@[!pub]
fn projectNamed(graphs: &Graphs, name: int) -> int?:
    position: int, mut = 0
    for graph in graphs.graphs:
        if graph.name == name:
            return position
        position += 1
    return none

// ── Module index ──

// A module path and the source units that contribute to it. Several files may declare the same `mod`, so a module is a
// set of units rather than one file.
type ModuleEntry = <
    modulePath: [int]
    units: [int]
>

// The modules of a graph: units grouped by module path, in first-seen order.
@[!pub]
fn graphHasModulePath(state: &mut CompilerState, graph: ProjectGraph, path: [int]) -> int?:
    // The comparison is by interned key: reading a segment list out of a record
    // inside a record is where the lookup used to fail.
    key := modulePathKey(state, path)
    position: int, mut = 0
    for unit in graph.units:
        if unit.moduleKey == key:
            return position
        position += 1
    return none

fn moduleIndex(syntax: &SyntaxFacts, graph: &ProjectGraph) -> [ModuleEntry]:
    entries: [ModuleEntry], mut = []
    position: int, mut = 0
    for unit in graph.units:
        entries = addUnitToModule(entries, moduleSegmentsOf(syntax, unit), position)
        position += 1
    return entries

fn addUnitToModule(entries: [ModuleEntry], path: [int], unit: int) -> [ModuleEntry]:
    return match moduleEntryIndex(entries, path):
        | none => [...entries, <modulePath: path, units: [unit]>]
        | index =>
            existing := entries[index]
            replaceItem(entries, index, <modulePath: existing.modulePath, units: [...existing.units, unit]>)

// The index of the module with this path, or `none`. Absence is an answer, not `-1`: nothing else in this module stores
// negative indices, and a sentinel would force every caller to know that.
fn moduleEntryIndex(entries: [ModuleEntry], path: [int]) -> int?:
    position: int, mut = 0
    for entry in entries:
        if sameModulePath(entry.modulePath, path):
            return position
        position += 1
    return none

@[!pub]
fn sameModulePath(left: [int], right: [int]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if left[position] != right[position]:
            return false
        position += 1
    return true

// ── Import resolution ──

// The project the standard library is published as. Every project may import from it without declaring the dependency:
// the standard library is what a project is built on, so requiring it to be listed in every manifest would be noise that
// can only ever say "std".
@[!pub]
fn standardProjectName() -> string:
    return "std"

// Where an import points: the project's graph, the module path inside it, and whether the reference crosses a graph
// boundary. `crossGraph` is what decides visibility later: only `pub` ports may be reached across graphs.
type ImportTarget = <
    project: int
    pathStart: int
    pathCount: int
    crossGraph: bool
>

// Resolve an import to a module path in a graph.
//
// A same-graph import (`import a::b`) is answered by this project's own module index. A cross-graph import
// (`import @acme a::b`) first checks that `acme` is one of this project's declared references, then looks the module up in
// that graph. An unreferenced project is not an error to be papered over: it is a dependency the workspace never
// declared, and resolving it anyway would make dependency direction unenforceable.
@[!pub]
fn resolveImport(state: &mut CompilerState, graphs: &Graphs, fromProject: int, units: [ParsedUnit], request: ImportRequest, segments: [int]) -> ImportTarget?:
    if fromProject < 0 || fromProject >= sequenceCount(graphs.graphs):
        return none
    path := pathOf(segments, request.pathStart, request.pathCount)
    if request.project < 0:
        // A same-graph lookup scans the unit list the caller already holds: reading a
        // graph record out of the graph table is a shape that does not survive.
        key := modulePathKey(state, path)
        for unit in units:
            if unit.moduleKey == key:
                return <project: fromProject, pathStart: request.pathStart, pathCount: request.pathCount, crossGraph: false>
        return none
    return referencedTarget(state, graphs, fromProject, request.project, path, request.pathStart, request.pathCount)

fn sameProjectTarget(state: &mut CompilerState, graphs: &Graphs, fromProject: int, path: [int], pathStart: int, pathCount: int) -> ImportTarget?:
    return match graphHasModulePath(state, graphs.graphs[fromProject], path):
        | none => none
        | _ => <project: fromProject, pathStart: pathStart, pathCount: pathCount, crossGraph: false>

fn referencedTarget(state: &mut CompilerState, graphs: &Graphs, fromProject: int, name: int, path: [int], pathStart: int, pathCount: int) -> ImportTarget?:
    for reference in graphs.graphs[fromProject].references:
        if graphs.graphs[reference].name != name:
            next
        return moduleTargetIn(graphs, reference, path, pathStart, pathCount)
    // The standard library is the one project a project may import from without listing it. It is still resolved by name
    // through the graph table, so a build that has no standard library simply finds nothing.
    if streq(internedString(state, name), standardProjectName()) != 0:
        return none
    return match projectNamed(graphs, name):
        | none => none
        | standard => moduleTargetIn(state, graphs, standard, path, pathStart, pathCount)

fn moduleTargetIn(state: &mut CompilerState, graphs: &Graphs, project: int, path: [int], pathStart: int, pathCount: int) -> ImportTarget?:
    return match graphHasModulePath(state, graphs.graphs[project], path):
        | none => none
        | _ => <project: project, pathStart: pathStart, pathCount: pathCount, crossGraph: true>

// ── Ports ──

// The declarations a graph allows another graph to reach.
//
// Across graphs only `pub` functions are ports: the module system exposes a function a graph declared public, and the
// types and interfaces its signature depends on follow as part of the port's contract — computing that closure is the
// visibility pass's job, not this filter's. Within one graph everything is reachable, so the same file contributes all of
// its declarations.
//
// The two answers differ in kind, which is why they are one function with a flag instead of two nearly identical ones:
// the flag is the graph boundary, and the boundary is the only thing that changes the answer.
@[!pub]
fn visibleDeclarations(state: &mut CompilerState, declarations: [AstNode], crossGraph: bool) -> [AstNode]:
    if crossGraph == false:
        return declarations
    visible: [AstNode], mut = []
    for declaration in declarations:
        visible = match declaration:
            | AstNode::Function(<span: _, labels: labels, name: _, receiver: _, parameters: _, result: _, body: _>) =>
                match labelsMakePublic(state, labels):
                    | true => [...visible, declaration]
                    | false => visible
            | _ => visible
    return visible

// ── Directory import manifests ──

// The file a directory uses to share imports with everything below it. It contributes imports only; it declares no
// modules of its own.
IMPORT_MANIFEST_NAME : string = "_import.cr"

@[!pub]
fn isImportManifest(path: string) -> bool:
    return streq(fileStem(path), "_import") != 0

// The directory a path lives in, with its trailing slash; the empty string at the top.
fn directoryOf(path: string) -> string:
    lastSlash: int, mut = 0
    position: int, mut = 0
    while position < strlen(path):
        if textByteAt(path, position) == 47:
            lastSlash = position
        position += 1
    return substr(path, 0, lastSlash + 1)

// Whether a manifest's directory contains a unit: a manifest at `a/_import.cr` applies to `a/b.cr` and `a/c/d.cr`.
//
// The comparison is by path prefix on whole directory components, so `ab/x.cr` is not covered by a manifest in `a/`. The
// check needs no directory listing: the workspace already lists every file of the project, and this only asks which of
// those listed manifests own this unit.
@[!pub]
fn manifestCovers(manifestPath: string, unitPath: string) -> bool:
    if isImportManifest(unitPath):
        return false
    return hasPathPrefix(unitPath, directoryOf(manifestPath))

fn hasPathPrefix(path: string, prefix: string) -> bool:
    if strlen(prefix) > strlen(path):
        return false
    return streq(substr(path, 0, strlen(prefix)), prefix) != 0

// The manifests a unit inherits, outermost first. A nested directory's manifest is applied after its ancestors', so a
// nearer declaration is seen last by the collector and can be shadowed deterministically by the duplicate rule.
@[!pub]
fn inheritedManifests(units: [SourceUnit], unitIndex: int) -> [string]:
    if unitIndex < 0 || unitIndex >= sequenceCount(units):
        return []
    unit := units[unitIndex]
    collected: [string], mut = []
    for candidate in units:
        if isImportManifest(candidate.path) && manifestCovers(candidate.path, unit.path):
            collected = [...collected, candidate.path]
    return sortByDepth(collected)

// Sort manifest paths by directory depth, so an ancestor's imports are collected before a descendant's.
fn sortByDepth(paths: [string]) -> [string]:
    sorted: [string], mut = []
    for path in paths:
        sorted = insertByDepth(sorted, path)
    return sorted

fn insertByDepth(sorted: [string], path: string) -> [string]:
    position: int, mut = 0
    while position < sequenceCount(sorted):
        if depthOf(path) < depthOf(sorted[position]):
            return insertAt(sorted, position, path)
        position += 1
    return [...sorted, path]

fn insertAt(values: [string], position: int, value: string) -> [string]:
    result: [string], mut = []
    index: int, mut = 0
    for existing in values:
        if index == position:
            result = [...result, value]
        result = [...result, existing]
        index += 1
    if position >= index:
        result = [...result, value]
    return result

// How many directory components a path contains.
fn depthOf(path: string) -> int:
    depth: int, mut = 0
    position: int, mut = 0
    while position < strlen(path):
        if textByteAt(path, position) == 47:
            depth += 1
        position += 1
    return depth
