// === cli_ccr.cr ===
// The ccr command: serialize one unit, verify it reads back, and write it beside the source.

import @std cli

// `ccr`: build the project a single file forms, turn it into tables, prove the tables read back, then write the file.
//
// The round trip comes before the write on purpose: writing bytes that cannot be read back would produce an artifact whose only
// future is rejection, and it is cheaper to refuse than to publish.
fn runCcr(cliState: &CliState) -> ExitStatus:
    path := match cliArgument(cliState, 0):
        | none => return usage()
        | found => found
    if strlen(path) == 0:
        return usage()
    content := readSourceFile(path)
    catch:
        | problem => return reportReadFailure(path)
    probeState: CompilerState, mut = emptyCompilerState()
    probeState.timingDiagnostics = cliHas(cliState, "timing")
    probeName := internString(&mut probeState, "main")
    probeProjects: [ProjectInput] = [<name: probeName, files: [<path: path, text: content>], references: []>]
    sourceKey := sourceClosureIdentityKey(sourceClosureProbeIdentity(probeState, probeProjects))
    targetKey := targetProfileKey(defaultTargetProfile())
    compilerId := compilerContentIdentity()
    cachePath := ccrCachePathFor(path)
    ccrPath := path + ".ccr"
    attestationPath := path + ".ccr.attest"
    cirPath := path + ".cir"
    csrPath := path + ".csr"
    if ccrCacheHit(cachePath, ccrPath, attestationPath, cirPath, csrPath, compilerId, sourceKey, targetKey):
        return ExitStatus::Success
    state: CompilerState, mut = emptyCompilerState()
    state.timingDiagnostics = cliHas(cliState, "timing")
    projectName := internString(&mut state, "main")
    build: ProjectBuild, mut = buildProjectForEncoding(state, projectName, [<path: path, text: content>], [], compilerId)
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
    csrComponent := attestationComponentNamed(&build.attestation, ".csr")
    csrText := ""
    csrPresent := false
    match csrComponent:
        | none => csrPresent = false
        | found =>
            if found.state == AttestationComponentState::Present:
                csrPresent = true
                csrText = csrArtifactBytesFor(build.closureIdentity, hdfgValueKey(build.state.hdfg), compilerId, build.obligations.obligations)
                if strcmp(sha256Hex(csrText), found.identity) != 0:
                    writeErr("artifact attestation did not verify the .csr artifact; no file written\n")
                    return ExitStatus::Failure
                if csrArtifactEnvelopeValid(csrText) == false:
                    writeErr("generated .csr does not satisfy the CSR1 envelope invariant; no file written\n")
                    return ExitStatus::Failure
    writeAttestationFile(cirPath, cirText)
    catch:
        | _ =>
            writeErr("could not write '" + cirPath + "'\n")
            return ExitStatus::Failure
    writeUnitBytesFile(ccrPath, input.unitBytes)
    catch:
        | _ =>
            writeErr("could not write '" + ccrPath + "'\n")
            return ExitStatus::Failure
    if csrPresent:
        writeAttestationFile(csrPath, csrText)
        catch:
            | _ =>
                writeErr("could not write '" + csrPath + "'\n")
                return ExitStatus::Failure
    attestationText := artifactAttestationText(build.attestation)
    writeAttestationFile(attestationPath, attestationText)
    catch:
        | _ =>
            writeErr("could not write '" + attestationPath + "'\n")
            return ExitStatus::Failure
    attestationDigest := contentDigest(attestationText)
    if strlen(compilerId) != 0 && strlen(ccrDigest) != 0:
        writeCcrCache(cachePath, compilerId, sourceKey, targetKey, ccrDigest, attestationDigest)
    return ExitStatus::Success
