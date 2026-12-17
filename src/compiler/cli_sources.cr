// === cli_sources.cr ===
// The sources command: build one project and write its node source positions beside the source.

import @std cli

// `sources`: build the project, then write `.sources.toml` beside the source. Like effects, provenance is a side artifact: the program
// file does not depend on it, and a reader loads positions only when it has the sources they name.
fn runSources(cliState: &CliState) -> ExitStatus:
    path := match cliArgument(cliState, 0):
        | none => return usage()
        | found => found
    if strlen(path) == 0:
        return usage()
    content := readSourceFile(path)
    catch:
        | problem => return reportReadFailure(path)
    state: CompilerState, mut = emptyCompilerState()
    state.timingDiagnostics = cliHas(cliState, "timing")
    projectName := internString(&mut state, "main")
    build := buildProject(state, projectName, [<path: path, text: content>], [])
    reportDiagnostics(&build)
    if diagnosticsAreFatal(build.diagnostics, cliHas(cliState, "fatal-warnings")):
        return ExitStatus::Failure
    sourcesPath := path + ".sources.toml"
    writeSourceMap(sourcesPath, &build.state)
    catch:
        | ArtifactWriteError::DoesNotReadBack =>
            writeErr("source map does not read back; nothing written\n")
            return ExitStatus::Failure
        | _ =>
            writeErr("could not write '" + sourcesPath + "'\n")
            return ExitStatus::Failure
    return ExitStatus::Success

// ── ccr incremental cache ──
//
// A cache entry is a cache, never an authority: it is reusable only when the
// compiler identity, the source closure identity and the target identity all
// still match, and the written .ccr bytes still match the recorded digest.
