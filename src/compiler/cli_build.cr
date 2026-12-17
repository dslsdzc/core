// === cli_build.cr ===
// The build command: frontend project -> .ccr -> corearch -> executable.

import @std execution
import @std fmt
import @std cli
import @std os
import @os osExecution
import @os osProcess
import @os osResult
import @os osStorage

// The output path is the explicit `-o` value, or the source stem / project name.
fn buildOutputPath(cliState: &CliState, path: string, projectName: string, isProject: bool) -> string:
    explicit := match cliOptionValue(cliState, "output"):
        | none => ""
        | found => found
    if strlen(explicit) > 0:
        return explicit
    if isProject && strlen(projectName) > 0:
        return projectName
    length := strlen(path)
    if length > 3 && strcmp(substr(path, length - 3, 3), ".cr") == 0:
        return substr(path, 0, length - 3)
    return path

fn closeBuildHandle(handle: &FileHandle):
    close(handle)
    catch:
        | _ => return
    return

fn removeBuildFile(path: string):
    remove(path)
    catch:
        | _ => return
    return

// Run the sibling backend. The executable is opened through Storage and
// executed through Execution; the compiler never builds a shell command.
fn runBuildBackend(cliState: &CliState, ccrPath: string, outPath: string) -> ExitStatus:
    selfPath := executablePath()
    if strlen(selfPath) == 0:
        writeErr("could not locate the compiler executable\n")
        return ExitStatus::Failure
    backendPath := directoryOf(selfPath) + "corearch"
    executable := openExisting(backendPath, FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ =>
            writeErr("could not open '" + backendPath + "'\n")
            return ExitStatus::Failure
    arguments: [string], mut = [backendPath, ccrPath, "--elf", "-o", outPath]
    if cliHas(cliState, "static"):
        arguments = [...arguments, "--static"]
    else:
        arguments = [...arguments, "--link", "auto"]
    match cliOptionValue(cliState, "opt-level"):
        | none => next
        | found =>
            if strlen(found) > 0:
                arguments = [...arguments, "--opt-level", found]
    program: ExecutionProgram = <
        executionExecutable: executable
        executionArguments: arguments
        executionEnvironment: environmentVariables()
        executionWorkingDirectory: ""
        executionStandardInput: standardInput()
        executionStandardOutput: standardOutput()
        executionStandardError: standardError()
    >
    handle := executionSpawn(program)
    catch:
        | _ =>
            closeBuildHandle(&executable)
            writeErr("could not execute '" + backendPath + "'\n")
            return ExitStatus::Failure
    waited := executionWait(&mut handle, -1)
    catch:
        | _ =>
            closeBuildHandle(&executable)
            writeErr("could not wait for '" + backendPath + "'\n")
            return ExitStatus::Failure
    closeBuildHandle(&executable)
    return match waited:
        | ExecutionWaitResult::Exited(<status: status>) => status
        | _ => ExitStatus::Failure

// `build`: compile one file or one project through the encoding stage, save the
// .ccr and .cir beside the output, and let the target backend make the ELF.
fn runBuild(cliState: &CliState) -> ExitStatus:
    path := match cliArgument(cliState, 0):
        | none => return usage()
        | found => found
    if strlen(path) == 0:
        return usage()
    loaded := ws_load(WorkspaceInput::Auto(path))
    catch:
        | _ => return reportReadFailure(path)
    projectFiles: [ProjectFile], mut = []
    projectNameText: string, mut = "main"
    projectMode: bool, mut = false
    match loaded:
        | WorkspaceLoadResult::SourceFile(file) =>
            projectFiles = [<path: file.path, text: file.text>]
            match load_sibling_imports(file.path):
                | none => next
                | manifest =>
                    projectFiles = [...projectFiles, <path: manifest.path, text: manifest.text>]
        | WorkspaceLoadResult::Project(workspace) =>
            projectNameText = workspace.manifest.config.name
            projectMode = true
            projectFiles = [<path: workspace.source.path, text: workspace.source.text>]
            match workspace.imports:
                | none => next
                | present =>
                    projectFiles = [...projectFiles, <path: present.path, text: present.text>]
    outPath := buildOutputPath(cliState, path, projectNameText, projectMode)
    ccrPath := outPath + ".ccr"
    cirPath := outPath + ".cir"
    compilerId := compilerContentIdentity()
    state: CompilerState, mut = emptyCompilerState()
    state.timingDiagnostics = cliHas(cliState, "timing")
    projectName := internString(&mut state, projectNameText)
    build: ProjectBuild, mut = buildProjectForEncoding(state, projectName, projectFiles, [], compilerId)
    reportDiagnostics(&build)
    if diagnosticsAreFatal(build.diagnostics, cliHas(cliState, "fatal-warnings")):
        return ExitStatus::Failure
    input := build.encodingInput
    if input.mappingReceipt.verified == false || strcmp(input.mapping.targetKey, targetProfileKey(build.targetProfile)) != 0:
        writeErr("mapping verification failed; no file written\n")
        return ExitStatus::Failure
    if ccrRoundTripBytes(&input.unit, input.unitBytes) == false:
        writeErr("serialization does not round-trip; no file written\n")
        return ExitStatus::Failure
    ccrDigest := input.unitDigest
    if build.attestation.verified == false || build.attestation.status == AttestationStatus::Incomplete || strcmp(build.attestation.ccrDigest, ccrDigest) != 0:
        writeErr("artifact attestation did not verify the encoded unit; no file written\n")
        return ExitStatus::Failure
    if cliHas(cliState, "final") && build.attestation.status != AttestationStatus::FullyVerified:
        writeErr("final issuance requires a fully verified artifact attestation; no file written\n")
        return ExitStatus::Failure
    cirText := build.cirText
    cirComponent := match attestationComponentNamed(&build.attestation, ".cir"):
        | none =>
            writeErr("artifact attestation has no .cir component; no file written\n")
            return ExitStatus::Failure
        | found => found
    if cirComponent.state != AttestationComponentState::Present || strlen(cirComponent.identity) == 0:
        writeErr("artifact attestation did not verify the .cir artifact; no file written\n")
        return ExitStatus::Failure
    writeAttestationFile(cirPath, cirText)
    catch:
        | _ =>
            writeErr("could not write '" + cirPath + "'\n")
            return ExitStatus::Failure
    writeUnitBytesFile(ccrPath, input.unitBytes)
    catch:
        | _ =>
            removeBuildFile(cirPath)
            writeErr("could not write '" + ccrPath + "'\n")
            return ExitStatus::Failure
    status := runBuildBackend(cliState, ccrPath, outPath)
    if status != ExitStatus::Success:
        removeBuildFile(ccrPath)
        removeBuildFile(cirPath)
    return status
