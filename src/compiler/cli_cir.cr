// === cli_cir.cr ===
// The cir command: build one project and write its dataflow graph as text.

import @std cli

// `cir`: build the project a single file forms, lower it to the graph, and print the graph.
fn runCir(cliState: &CliState) -> ExitStatus:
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
    text := hdfgText(&build.state, &build.graph, &build.property)
    writeOut(text)
    if cliHas(cliState, "dump-classification"):
        writeOut(classificationDumpText(&build.state, &build.graph))
    if cliHas(cliState, "dump-property"):
        dumpPointerFacts(&build.state, &build.property)
    outputPath := match cliOptionValue(cliState, "output"):
        | none => path + ".cir"
        | found => if strlen(found) == 0 => path + ".cir" else => found
    writeAttestationFile(outputPath, text)
    catch:
        | _ =>
            writeErr("could not write '" + outputPath + "'\n")
            return ExitStatus::Failure
    return ExitStatus::Success
