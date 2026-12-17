// === cli_check.cr ===
// The check command: build one project and report what the build found.

import @std cli

// `check`: build the project a single file forms, then report what the build found.
//
// The answer is the status, not a number: the language says whether the command succeeded, and the platform boundary
// turns that into whatever the process convention reports.
fn runCheck(cliState: &CliState) -> ExitStatus:
    path := match cliArgument(cliState, 0):
        | none => return usage()
        | found => found
    if strlen(path) == 0:
        return usage()
    loaded := ws_load(WorkspaceInput::Auto(path))
    catch:
        | problem => return reportReadFailure(path)
    projectFiles: [ProjectFile], mut = []
    projectNameText: string, mut = "main"
    match loaded:
        | WorkspaceLoadResult::SourceFile(file) =>
            projectFiles = [<path: file.path, text: file.text>]
            match load_sibling_imports(file.path):
                | none => next
                | manifest =>
                    projectFiles = [...projectFiles, <path: manifest.path, text: manifest.text>]
        | WorkspaceLoadResult::Project(workspace) =>
            projectNameText = workspace.manifest.config.name
            projectFiles = [<path: workspace.source.path, text: workspace.source.text>]
            match workspace.imports:
                | none => next
                | present =>
                    projectFiles = [...projectFiles, <path: present.path, text: present.text>]
    compilerId := compilerContentIdentity()
    fatalWarnings := cliHas(cliState, "fatal-warnings")
    timingEnabled := cliHas(cliState, "timing")
    fatalFlag := match fatalWarnings:
        | true => "1"
        | false => "0"
    environmentKey := checkCacheEnvironmentKey()
    cachePath := checkCachePathFor(path)
    sourceKey: string, mut = ""
    probe: SourceProbe, mut = emptySourceProbe()
    sourceProbeLoaded: bool, mut = false
    cachedText := readOptionalText(cachePath)
    headerMatches := strlen(cachedText) != 0 && strlen(compilerId) != 0 && strcmp(cacheLineAt(cachedText, 0), "CHECK_CACHE_V1") == 0 && strcmp(cacheLineAt(cachedText, 1), compilerId) == 0 && strcmp(cacheLineAt(cachedText, 3), fatalFlag) == 0 && strcmp(cacheLineAt(cachedText, 4), environmentKey) == 0
    if headerMatches:
        probeState: CompilerState, mut = emptyCompilerState()
        probeState.timingDiagnostics = timingEnabled
        probeName := internString(&mut probeState, projectNameText)
        probeProjects: [ProjectInput] = [<name: probeName, files: projectFiles, references: []>]
        probe = sourceProbe(probeState, probeProjects)
        sourceProbeLoaded = true
        sourceKey = sourceClosureIdentityKey(probe.closureIdentity)
        cacheText := checkCacheText(cachePath, compilerId, sourceKey, fatalFlag, environmentKey)
        if strlen(cacheText) != 0:
            writeErr(cacheTailAfterLines(cacheText, 7))
            return match strcmp(cacheLineAt(cacheText, 5), "0") == 0:
                | true => ExitStatus::Success
                | false => ExitStatus::Failure
    state: CompilerState, mut = emptyCompilerState()
    state.timingDiagnostics = timingEnabled
    projectName := internString(&mut state, projectNameText)
    build := if sourceProbeLoaded => buildProjectForCheckFromSourceProbe(state, projectName, projectFiles, [], probe) else => buildProjectForCheck(state, projectName, projectFiles, [])
    if strlen(sourceKey) == 0:
        sourceKey = sourceClosureIdentityKey(build.closureIdentity)
    renderedDiagnostics := reportDiagnosticsAndCollect(&build)
    fatal := diagnosticsAreFatal(build.diagnostics, fatalWarnings)
    status := match fatal:
        | true => ExitStatus::Failure
        | false => ExitStatus::Success
    statusLine := match fatal:
        | true => "1"
        | false => "0"
    if strlen(compilerId) != 0 && strlen(sourceKey) != 0:
        writeCheckCacheStreamed(cachePath, compilerId, sourceKey, fatalFlag, environmentKey, statusLine, renderedDiagnostics)
    return status
