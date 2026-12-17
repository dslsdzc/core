// === cli_effects.cr ===
// The effects command: build one project and write its effect rows beside the source.

import @std cli

// `effects`: build the project, then write `.effects.toml` beside the source. Effects are a side artifact on purpose: they can be
// regenerated without rewriting the program file, and the program file stays valid without them.
fn runEffects(cliState: &CliState) -> ExitStatus:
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
    effectsPath := path + ".effects.toml"
    writeEffectMap(effectsPath, &build.state, &build.graph, &build.property)
    catch:
        | ArtifactWriteError::DoesNotReadBack =>
            writeErr("effects file does not read back; nothing written\n")
            return ExitStatus::Failure
        | _ =>
            writeErr("could not write '" + effectsPath + "'\n")
            return ExitStatus::Failure
    return ExitStatus::Success
