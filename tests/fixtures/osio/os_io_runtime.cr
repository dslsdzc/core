// Runtime contract fixture for the generic OS/IO layer.
//
// The test harness concatenates the OS/IO frontend and Linux platform stdlib
// files with this file and compiles it through the Python bootstrap backend.
// It deliberately has no imports: the flat unit is the test subject.

fn hp_load_config():
    return

fn sched_worker_run(m_idx: int):
    return

fn osioIsNotFound(problem: OsError) -> bool:
    return match problem:
        | OsError::NotFound => true
        | _ => false

fn osioIsAlreadyExists(problem: OsError) -> bool:
    return match problem:
        | OsError::AlreadyExists => true
        | _ => false

fn osioRemoveIfPresent(path: string) -> bool:
    result := remove(path)
    catch:
        | problem => return osioIsNotFound(problem)
    return true

fn osioCreateNewFails(path: string) -> bool:
    handle := createNew(path, FileAccess::ReadWrite, defaultFileOpenOptions())
    catch:
        | problem => return osioIsAlreadyExists(problem)
    closed := close(&handle)
    catch:
        | _ => return false
    return false

fn osioWriteAllComplete(handle: &FileHandle, text: string) -> bool:
    result := writeAll(handle, text)
    catch:
        | _ => return false
    complete := match result:
        | WriteAllResult::Complete => true
        | WriteAllResult::Partial(<count: _>) => false
    return complete

fn osioSizeIs(handle: &FileHandle, expected: int) -> bool:
    result := size(handle)
    catch:
        | _ => return false
    return match result:
        | SizeResult::Size(<size: found>) => found == expected

fn osioReadExactIs(handle: &FileHandle, length: int, expected: string) -> bool:
    result := readExact(handle, length)
    catch:
        | _ => return false
    return match result:
        | BlockingReadExactResult::Complete(<bytes: data>) => strcmp(data, expected) == 0
        | BlockingReadExactResult::EndOfStream(<bytes: _>) => false

fn osioMetadataIs(handle: &FileHandle, expectedSize: int) -> bool:
    result := metadata(handle)
    catch:
        | _ => return false
    info := match result:
        | StorageMetadataResult::Metadata(<metadata: found>) => found
    kindOk := match info.kind:
        | EntryKind::File => true
        | _ => false
    return kindOk && info.size == expectedSize

fn osioRenameCompleted(fromPath: string, toPath: string) -> bool:
    result := rename(fromPath, toPath)
    catch:
        | _ => return false
    return match result:
        | RenameResult::Completed => true

fn osioOpenNotFound(path: string) -> bool:
    handle := openExisting(path, FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | problem => return osioIsNotFound(problem)
    closed := close(&handle)
    catch:
        | _ => return false
    return false

fn osioOpenOrCreateWasCreated(path: string) -> bool:
    result := openOrCreate(path, FileAccess::ReadWrite, defaultFileOpenOptions())
    catch:
        | _ => return false
    handle := match result:
        | OpenOrCreateResult::Created(<handle: found>) => found
        | OpenOrCreateResult::Opened(<handle: found>) => found
    closed := close(&handle)
    catch:
        | _ => return false
    return match result:
        | OpenOrCreateResult::Created(<handle: _>) => true
        | OpenOrCreateResult::Opened(<handle: _>) => false

fn osioEnvironmentIs(name: string, expected: string) -> bool:
    value := environmentVariable(name)
    return match value:
        | none => false
        | found => strcmp(found, expected) == 0

fn osioCheckDirectory(path: string) -> bool:
    iterator := openDirectory(path, defaultFileOpenOptions())
    catch:
        | _ => return false
    count: int, mut = 0
    reading: bool, mut = true
    while reading:
        entryResult := enumerate(&mut iterator)
        catch:
            | _ => return false
        match entryResult:
            | DirEntryResult::Item(<entry: _>) => count += 1
            | DirEntryResult::EndOfIteration => reading = false
    closed := closeDirectory(&mut iterator)
    catch:
        | _ => return false
    return count > 0

fn osioClockCapabilitiesPresent() -> bool:
    monotonicCap := monotonicCapability()
    catch:
        | _ => return false
    wallCap := wallCapability()
    catch:
        | _ => return false
    monotonicOk := match monotonicCap:
        | none => false
        | found => found.stable && found.sleepSupported
    wallOk := match wallCap:
        | none => false
        | found => found.sleepSupported
    return monotonicOk && wallOk

fn osioMonotonicAdvances() -> bool:
    first := monotonic()
    catch:
        | _ => return false
    second := monotonic()
    catch:
        | _ => return false
    return second.nanoseconds >= first.nanoseconds

fn osioWallAvailable() -> bool:
    point := wall()
    catch:
        | _ => return false
    return point.seconds > 0

fn osioSleepBriefly() -> bool:
    start := monotonic()
    catch:
        | _ => return false
    deadline := ClockDeadline::Monotonic(<point: <nanoseconds: start.nanoseconds + 2000000>>)
    result := sleepUntil(deadline)
    catch:
        | _ => return false
    reached := match result:
        | SleepResult::DeadlineReached => true
        | _ => false
    after := monotonic()
    catch:
        | _ => return false
    return reached && after.nanoseconds >= start.nanoseconds

fn osioDeviceControlUnsupported(handle: &DeviceHandle) -> bool:
    result := deviceControl(handle, 0, "", 0)
    catch:
        | problem => return match problem:
            | OsError::Unsupported => true
            | _ => false
    return false

fn osioDeviceResetUnsupported(handle: &DeviceHandle) -> bool:
    result := deviceReset(handle)
    catch:
        | problem => return match problem:
            | OsError::Unsupported => true
            | _ => false
    return false

fn osioDeviceFlushUnsupported(handle: &DeviceHandle) -> bool:
    result := deviceFlush(handle)
    catch:
        | problem => return match problem:
            | OsError::Unsupported => true
            | _ => false
    return false

fn osioDeviceContract() -> bool:
    discovered := deviceDiscover()
    catch:
        | _ => return false
    if sequenceCount(discovered.devices) == 0:
        return false
    device := <identity: <deviceName: "null">, location: <devicePath: "/dev/null">, kind: DeviceKind::Character>
    handle := deviceOpen(device, FileAccess::ReadWrite)
    catch:
        | _ => return false
    capabilities := deviceQueryCapabilities(&handle)
    if capabilities.canRead == false:
        return false
    if capabilities.canWrite == false:
        return false
    if capabilities.canReset:
        return false
    buffer := alloc(16)
    readResult := deviceRead(&handle, buffer, 16)
    catch:
        | _ => return false
    readOk := match readResult:
        | DeviceTransferResult::Transferred(<count: count>) => count == 0
        | _ => false
    if readOk == false:
        return false
    writeResult := deviceWrite(&handle, "x")
    catch:
        | _ => return false
    writeOk := match writeResult:
        | DeviceTransferResult::Transferred(<count: count>) => count == 1
        | _ => false
    if writeOk == false:
        return false
    if osioDeviceControlUnsupported(&handle) == false:
        return false
    if osioDeviceResetUnsupported(&handle) == false:
        return false
    if osioDeviceFlushUnsupported(&handle) == false:
        return false
    closeResult := deviceClose(&handle)
    catch:
        | _ => return false
    return match closeResult:
        | CloseResult::Closed => true

fn osioProtectionContract(path: string) -> bool:
    subject := protectionCurrentSubject()
    resource := <resourcePath: path>
    readResult := checkAuthority(subject, resource, ProtectionOperation::Read)
    catch:
        | _ => return false
    readOk := match readResult:
        | AuthorityCheckResult::Allowed => true
        | _ => false
    if readOk == false:
        return false
    executeResult := checkAuthority(subject, resource, ProtectionOperation::Execute)
    catch:
        | _ => return false
    executeDenied := match executeResult:
        | AuthorityCheckResult::Denied => true
        | _ => false
    if executeDenied == false:
        return false
    source := deriveAuthority(subject, resource, [ProtectionOperation::Read, ProtectionOperation::Write])
    catch:
        | _ => return false
    capabilitySubject: ProtectionSubject = <subjectPrimaryId: source.authorityPrimaryId, subjectSecondaryId: source.authoritySecondaryId, subjectSupplementaryIds: [], subjectAuthority: source>
    capabilityResult := checkAuthority(capabilitySubject, resource, ProtectionOperation::Read)
    catch:
        | _ => return false
    capabilityAllowed := match capabilityResult:
        | AuthorityCheckResult::Allowed => true
        | _ => false
    if capabilityAllowed == false:
        return false
    deniedResult := checkAuthority(capabilitySubject, resource, ProtectionOperation::Execute)
    catch:
        | _ => return false
    capabilityDenied := match deniedResult:
        | AuthorityCheckResult::Denied => true
        | _ => false
    if capabilityDenied == false:
        return false
    delegated := delegateAuthority(&source, subject, [ProtectionOperation::Read], 1000)
    catch:
        | _ => return false
    delegatedHandle: AuthorityHandle = match delegated:
        | AuthorityDelegationResult::Delegated(<handle: handle>) => handle
    delegatedSubject: ProtectionSubject = <subjectPrimaryId: delegatedHandle.authorityPrimaryId, subjectSecondaryId: delegatedHandle.authoritySecondaryId, subjectSupplementaryIds: [], subjectAuthority: delegatedHandle>
    delegatedResult := checkAuthority(delegatedSubject, resource, ProtectionOperation::Read)
    catch:
        | _ => return false
    delegatedOk := match delegatedResult:
        | AuthorityCheckResult::Allowed => true
        | _ => false
    if delegatedOk == false:
        return false
    sourceRevoked: AuthorityHandle, mut = source
    revocation := revokeAuthority(&mut sourceRevoked)
    revokedOk := match revocation:
        | AuthorityRevocationResult::Revoked => true
        | _ => false
    if revokedOk == false:
        return false
    revokedSubject: ProtectionSubject = <subjectPrimaryId: sourceRevoked.authorityPrimaryId, subjectSecondaryId: sourceRevoked.authoritySecondaryId, subjectSupplementaryIds: [], subjectAuthority: sourceRevoked>
    revokedResult := checkAuthority(revokedSubject, resource, ProtectionOperation::Read)
    catch:
        | problem => return match problem:
            | OsError::InvalidReference => true
            | _ => false
    return false

fn osioProtectionDescriptor(path: string) -> bool:
    resource := <resourcePath: path>
    descriptor := inspectProtection(resource)
    catch:
        | _ => return false
    if descriptor.protectionPrimaryId < 0:
        return false
    updatedDescriptor: ProtectionDescriptor = <protectionPrimaryId: descriptor.protectionPrimaryId, protectionSecondaryId: descriptor.protectionSecondaryId, protectionAccess: 416>
    updated := setProtection(resource, updatedDescriptor)
    catch:
        | _ => return false
    updatedOk := match updated:
        | ProtectionUpdateResult::Updated => true
    if updatedOk == false:
        return false
    subject := protectionCurrentSubject()
    groupSubject: ProtectionSubject = <subjectPrimaryId: subject.subjectPrimaryId + 1000000, subjectSecondaryId: subject.subjectSecondaryId + 1000000, subjectSupplementaryIds: [descriptor.protectionSecondaryId], subjectAuthority: none>
    groupResult := checkAuthority(groupSubject, resource, ProtectionOperation::Read)
    catch:
        | _ => return false
    return match groupResult:
        | AuthorityCheckResult::Allowed => true
        | _ => false

fn osioCommunicationMessageTooLarge(peer: &EndpointHandle) -> bool:
    result := communicationReceiveMessage(peer, 2)
    catch:
        | problem => return match problem:
            | CommunicationError::MessageTooLarge => true
            | _ => false
    return false

fn osioCommunicationStream(path: string) -> bool:
    serverOptions: CommunicationEndpointOptions = <
        communicationFamily: CommunicationFamily::Local
        communicationMode: CommunicationMode::ByteStream
        communicationNonBlocking: true
        communicationBudget: defaultCommunicationBudget()
    >
    server: EndpointHandle, mut = communicationCreateEndpoint(serverOptions)
    catch:
        | _ => return false
    address: CommunicationAddress = <communicationAddressFamily: CommunicationFamily::Local, communicationAddressText: path>
    bound := communicationBindEndpoint(&mut server, address)
    catch:
        | _ => return false
    boundOk := match bound:
        | BindResult::Bound => true
    if boundOk == false:
        return false
    listening := communicationListenEndpoint(&mut server, 8)
    catch:
        | _ => return false
    listeningOk := match listening:
        | ListenResult::Listening => true
    if listeningOk == false:
        return false
    early := communicationAcceptEndpoint(&server)
    catch:
        | _ => return false
    earlyWouldBlock := match early:
        | AcceptResult::WouldBlock => true
        | _ => false
    if earlyWouldBlock == false:
        return false
    clientOptions := defaultCommunicationEndpointOptions()
    client: EndpointHandle, mut = communicationCreateEndpoint(clientOptions)
    catch:
        | _ => return false
    connected := communicationConnectEndpoint(&mut client, address)
    catch:
        | _ => return false
    connectedOk := match connected:
        | ConnectResult::Connected => true
        | _ => false
    if connectedOk == false:
        return false
    accepted := communicationAcceptEndpoint(&server)
    catch:
        | _ => return false
    peer: EndpointHandle = match accepted:
        | AcceptResult::Accepted(<endpoint: found>) => found
        | _ => return false
    sent := communicationSendBytes(&client, "stream")
    catch:
        | _ => return false
    sentOk := match sent:
        | SendBytesResult::Sent(<count: count>) => count == 6
        | _ => false
    if sentOk == false:
        return false
    received := communicationReceiveBytes(&peer, 64)
    catch:
        | _ => return false
    receivedOk := match received:
        | ReceiveBytesResult::Data(<bytes: data>) => strcmp(data, "stream") == 0
        | _ => false
    if receivedOk == false:
        return false
    shutdownResult := communicationShutdownEndpoint(&client, CommunicationShutdownMode::Write)
    catch:
        | _ => return false
    shutdownOk := match shutdownResult:
        | CommunicationShutdownResult::Shutdown => true
    if shutdownOk == false:
        return false
    endResult := communicationReceiveBytes(&peer, 64)
    catch:
        | _ => return false
    endOk := match endResult:
        | ReceiveBytesResult::EndOfStream => true
        | _ => false
    if endOk == false:
        return false
    closedClient := communicationCloseEndpoint(&client)
    catch:
        | _ => return false
    closedPeer := communicationCloseEndpoint(&peer)
    catch:
        | _ => return false
    closedServer := communicationCloseEndpoint(&server)
    catch:
        | _ => return false
    clientOk := match closedClient:
        | CloseResult::Closed => true
    peerOk := match closedPeer:
        | CloseResult::Closed => true
    serverOk := match closedServer:
        | CloseResult::Closed => true
    return clientOk && peerOk && serverOk

fn osioCommunicationMessage(path: string) -> bool:
    serverOptions: CommunicationEndpointOptions = <
        communicationFamily: CommunicationFamily::Local
        communicationMode: CommunicationMode::Message
        communicationNonBlocking: false
        communicationBudget: defaultCommunicationBudget()
    >
    server: EndpointHandle, mut = communicationCreateEndpoint(serverOptions)
    catch:
        | _ => return false
    address: CommunicationAddress = <communicationAddressFamily: CommunicationFamily::Local, communicationAddressText: path>
    bound := communicationBindEndpoint(&mut server, address)
    catch:
        | _ => return false
    boundOk := match bound:
        | BindResult::Bound => true
    if boundOk == false:
        return false
    listening := communicationListenEndpoint(&mut server, 8)
    catch:
        | _ => return false
    listeningOk := match listening:
        | ListenResult::Listening => true
    if listeningOk == false:
        return false
    client: EndpointHandle, mut = communicationCreateEndpoint(serverOptions)
    catch:
        | _ => return false
    connected := communicationConnectEndpoint(&mut client, address)
    catch:
        | _ => return false
    connectedOk := match connected:
        | ConnectResult::Connected => true
        | _ => false
    if connectedOk == false:
        return false
    accepted := communicationAcceptEndpoint(&server)
    catch:
        | _ => return false
    peer: EndpointHandle = match accepted:
        | AcceptResult::Accepted(<endpoint: found>) => found
        | _ => return false
    firstSent := communicationSendMessage(&client, "one")
    catch:
        | _ => return false
    secondSent := communicationSendMessage(&client, "two")
    catch:
        | _ => return false
    firstSentOk := match firstSent:
        | SendMessageResult::Sent => true
        | _ => false
    secondSentOk := match secondSent:
        | SendMessageResult::Sent => true
        | _ => false
    if firstSentOk == false || secondSentOk == false:
        return false
    firstResult := communicationReceiveMessage(&peer, 64)
    catch:
        | _ => return false
    secondResult := communicationReceiveMessage(&peer, 64)
    catch:
        | _ => return false
    firstOk := match firstResult:
        | ReceiveMessageResult::Message(<bytes: data>) => strcmp(data, "one") == 0
        | _ => false
    secondOk := match secondResult:
        | ReceiveMessageResult::Message(<bytes: data>) => strcmp(data, "two") == 0
        | _ => false
    if firstOk == false || secondOk == false:
        return false
    thirdSent := communicationSendMessage(&client, "three")
    catch:
        | _ => return false
    thirdSentOk := match thirdSent:
        | SendMessageResult::Sent => true
        | _ => false
    if thirdSentOk == false:
        return false
    tooLargeOk := osioCommunicationMessageTooLarge(&peer)
    if tooLargeOk == false:
        return false
    closedClient := communicationCloseEndpoint(&client)
    catch:
        | _ => return false
    closedPeer := communicationCloseEndpoint(&peer)
    catch:
        | _ => return false
    closedServer := communicationCloseEndpoint(&server)
    catch:
        | _ => return false
    clientOk := match closedClient:
        | CloseResult::Closed => true
    peerOk := match closedPeer:
        | CloseResult::Closed => true
    serverOk := match closedServer:
        | CloseResult::Closed => true
    return clientOk && peerOk && serverOk

fn osioExecutionProgram(executable: FileHandle, arguments: [string], environment: [EnvironmentEntry], workingDirectory: string) -> ExecutionProgram:
    return <
        executionExecutable: executable
        executionArguments: arguments
        executionEnvironment: environment
        executionWorkingDirectory: workingDirectory
        executionStandardInput: standardInput()
        executionStandardOutput: standardOutput()
        executionStandardError: standardError()
    >

fn osioExecutionYield() -> bool:
    result := executionYield()
    catch:
        | _ => return false
    return match result:
        | ExecutionYieldResult::Yielded => true

fn osioExecutionTrue() -> bool:
    executable := openExisting("/bin/true", FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ => return false
    program := osioExecutionProgram(executable, ["/bin/true"], [], "")
    handle: ExecutionHandle, mut = executionSpawn(program)
    catch:
        | _ => return false
    waited := executionWait(&mut handle, -1)
    catch:
        | _ => return false
    status: ExitStatus = match waited:
        | ExecutionWaitResult::Exited(<status: found>) => found
        | _ => return false
    statusOk := match status:
        | ExitStatus::Success => true
        | _ => false
    if statusOk == false:
        return false
    terminated := executionTerminate(&mut handle)
    catch:
        | _ => return false
    alreadyExited := match terminated:
        | ExecutionTerminationResult::AlreadyExited => true
        | _ => false
    cancelled := executionCancel(&mut handle)
    catch:
        | _ => return false
    alreadyCompleted := match cancelled:
        | ExecutionCancellationResult::AlreadyCompleted => true
        | _ => false
    closed := close(&executable)
    catch:
        | _ => return false
    closeOk := match closed:
        | CloseResult::Closed => true
    return statusOk && alreadyExited && alreadyCompleted && closeOk

fn osioExecutionFalse() -> bool:
    executable := openExisting("/bin/false", FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ => return false
    program := osioExecutionProgram(executable, ["/bin/false"], [], "")
    handle: ExecutionHandle, mut = executionSpawn(program)
    catch:
        | _ => return false
    waited := executionWait(&mut handle, -1)
    catch:
        | _ => return false
    status: ExitStatus = match waited:
        | ExecutionWaitResult::Exited(<status: found>) => found
        | _ => return false
    statusOk := match status:
        | ExitStatus::Failure => true
        | _ => false
    closed := close(&executable)
    catch:
        | _ => return false
    closeOk := match closed:
        | CloseResult::Closed => true
    return statusOk && closeOk

fn osioExecutionTimeoutAndTerminate() -> bool:
    executable := openExisting("/bin/sleep", FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ => return false
    program := osioExecutionProgram(executable, ["/bin/sleep", "1"], [], "")
    handle: ExecutionHandle, mut = executionSpawn(program)
    catch:
        | _ => return false
    pending := executionWait(&mut handle, 0)
    catch:
        | _ => return false
    pendingOk := match pending:
        | ExecutionWaitResult::Pending => true
        | _ => false
    if pendingOk == false:
        return false
    timedOut := executionWait(&mut handle, 1)
    catch:
        | _ => return false
    timedOutOk := match timedOut:
        | ExecutionWaitResult::TimedOut => true
        | _ => false
    if timedOutOk == false:
        return false
    terminated := executionTerminate(&mut handle)
    catch:
        | _ => return false
    terminatedOk := match terminated:
        | ExecutionTerminationResult::TerminationRequested => true
        | _ => false
    if terminatedOk == false:
        return false
    waited := executionWait(&mut handle, -1)
    catch:
        | _ => return false
    status: ExitStatus = match waited:
        | ExecutionWaitResult::Exited(<status: found>) => found
        | _ => return false
    statusOk := match status:
        | ExitStatus::Failure => true
        | _ => false
    closed := close(&executable)
    catch:
        | _ => return false
    closeOk := match closed:
        | CloseResult::Closed => true
    return pendingOk && timedOutOk && terminatedOk && statusOk && closeOk

fn osioExecutionCancel() -> bool:
    executable := openExisting("/bin/sleep", FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ => return false
    program := osioExecutionProgram(executable, ["/bin/sleep", "1"], [], "")
    handle: ExecutionHandle, mut = executionSpawn(program)
    catch:
        | _ => return false
    pending := executionWait(&mut handle, 0)
    catch:
        | _ => return false
    pendingOk := match pending:
        | ExecutionWaitResult::Pending => true
        | _ => false
    if pendingOk == false:
        return false
    cancelled := executionCancel(&mut handle)
    catch:
        | _ => return false
    cancelledOk := match cancelled:
        | ExecutionCancellationResult::CancellationRequested => true
        | _ => false
    if cancelledOk == false:
        return false
    waited := executionWait(&mut handle, -1)
    catch:
        | _ => return false
    status: ExitStatus = match waited:
        | ExecutionWaitResult::Exited(<status: found>) => found
        | _ => return false
    statusOk := match status:
        | ExitStatus::Failure => true
        | _ => false
    closed := close(&executable)
    catch:
        | _ => return false
    closeOk := match closed:
        | CloseResult::Closed => true
    return pendingOk && cancelledOk && statusOk && closeOk

fn osioExecutionInvalidSetup() -> bool:
    executable := openExisting("/bin/true", FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ => return false
    program := osioExecutionProgram(executable, ["/bin/true"], [], "/core-osio-no-such-directory")
    handle := executionSpawn(program)
    catch:
        | problem =>
            closed := close(&executable)
            catch:
                | _ => return false
            closeOk := match closed:
                | CloseResult::Closed => true
            problemOk := match problem:
                | ExecutionError::InvalidProgram => true
                | _ => false
            return closeOk && problemOk
    return false

fn main() -> int:
    prefix := match environmentVariable("OSIO_TEST_PREFIX"):
        | none => return 1
        | found => found
    p1 := prefix + "a"
    p2 := prefix + "b"
    p3 := prefix + "c"
    p4 := prefix + "d"
    p5 := prefix + "s5"
    p6 := prefix + "s6"
    if osioRemoveIfPresent(p1) == false:
        return 2
    if osioRemoveIfPresent(p2) == false:
        return 3
    if osioRemoveIfPresent(p3) == false:
        return 4
    if osioRemoveIfPresent(p4) == false:
        return 5
    if strlen(processProgram()) == 0:
        return 6
    arguments := processArguments()
    if sequenceCount(arguments) != 3:
        return 7
    if strcmp(arguments[0], "alpha") != 0:
        return 8
    if strcmp(arguments[1], "") != 0:
        return 9
    if strcmp(arguments[2], "beta") != 0:
        return 10
    if osioEnvironmentIs("CORE_OSIO_TEST", "hello") == false:
        return 11
    if strlen(workingDirectory()) == 0:
        return 12
    if strlen(executablePath()) == 0:
        return 13
    handle := createNew(p1, FileAccess::ReadWrite, defaultFileOpenOptions())
    catch:
        | _ => return 14
    if osioCreateNewFails(p1) == false:
        return 15
    if osioWriteAllComplete(&handle, "hello osio") == false:
        return 16
    if osioSizeIs(&handle, 10) == false:
        return 17
    seekResult := seek(&handle, 0)
    catch:
        | _ => return 18
    if osioReadExactIs(&handle, 10, "hello osio") == false:
        return 19
    if osioMetadataIs(&handle, 10) == false:
        return 20
    flushResult := flush(&handle)
    catch:
        | _ => return 21
    closeResult := close(&handle)
    catch:
        | _ => return 22
    if osioRenameCompleted(p1, p2) == false:
        return 23
    if osioOpenNotFound(p1) == false:
        return 24
    if strcmp(readFile(p2), "hello osio") != 0:
        return 25
    if osioRemoveIfPresent(p2) == false:
        return 26
    if osioOpenNotFound(p2) == false:
        return 27
    if osioOpenOrCreateWasCreated(p3) == false:
        return 28
    if osioOpenOrCreateWasCreated(p3) == true:
        return 29
    if osioRemoveIfPresent(p3) == false:
        return 30
    if writeFile(p4, "helper") != 6:
        return 31
    if writeFile(p4, "ok") != 2:
        return 32
    if strcmp(readFile(p4), "ok") != 0:
        return 33
    if osioCheckDirectory(prefix) == false:
        return 34
    if osioProtectionContract(p4) == false:
        return 35
    if osioProtectionDescriptor(p4) == false:
        return 36
    if osioRemoveIfPresent(p4) == false:
        return 37
    if osioClockCapabilitiesPresent() == false:
        return 38
    if osioMonotonicAdvances() == false:
        return 39
    if osioWallAvailable() == false:
        return 40
    if osioSleepBriefly() == false:
        return 41
    if osioDeviceContract() == false:
        return 42
    if osioRemoveIfPresent(p5) == false:
        return 43
    if osioRemoveIfPresent(p6) == false:
        return 44
    if osioCommunicationStream(p5) == false:
        return 45
    if osioCommunicationMessage(p6) == false:
        return 46
    if osioRemoveIfPresent(p5) == false:
        return 47
    if osioRemoveIfPresent(p6) == false:
        return 48
    if osioExecutionYield() == false:
        return 49
    if osioExecutionTrue() == false:
        return 50
    if osioExecutionFalse() == false:
        return 51
    if osioExecutionTimeoutAndTerminate() == false:
        return 52
    if osioExecutionCancel() == false:
        return 53
    if osioExecutionInvalidSetup() == false:
        return 54
    printStr("osio self-test ok\n")
    return 0
