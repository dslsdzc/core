// os.cr: generic operating-system interface library.
// Platform implementations live under src/os/<platform>/stdlib; this file names the portable operations and types.
import @os osProcess
import @os osError
import @os osResult
import @os osStorage
import @os osTime
import @os osDevice
import @os osProtection
import @os osCommunication
import @platform process
import @platform storage
import @platform time
import @platform device
import @platform protection
import @platform communication
import @std fmt

// Structure used to build an execve argv array. It remains as a hidden test type; generic code does not build it.
type Argv4 = <
    a: string
    b: string
    c: string
    d: int
>

@[!pub]
fn processProgram() -> string:
    return platformProcessProgram()

@[!pub]
fn processArguments() -> [string]:
    return platformProcessArguments()

@[!pub]
fn workingDirectory() -> string:
    return platformWorkingDirectory()

@[!pub]
fn executablePath() -> string:
    return platformExecutablePath()

@[!pub]
fn environmentVariable(name: string) -> string?:
    return platformEnvironmentVariable(name)

@[!pub]
fn environmentVariables() -> [EnvironmentEntry]:
    return platformEnvironmentVariables()

@[!pub]
fn system(command: string) -> int:
    return platformSystemCommand(command)

@[!pub]
fn exitCodeOf(status: ExitStatus) -> int:
    return platformExitCodeOf(status)

@[!pub]
fn abortProcess(reason: string):
    platformAbortProcess(reason)
    return

// ── Time ──
//
// Time is a capability, not an assumption. Absence is reported through the
// optional capability fields; a clock that is declared present but temporarily
// cannot be read completes with Unavailable.

@[!pub]
fn queryClockCapabilities() -> ClockCapabilities:
    return platformQueryClockCapabilities()

@[!pub]
fn monotonicClockCapability() -> ClockCapability?:
    capabilities := queryClockCapabilities()
    return capabilities.monotonic

@[!pub]
fn wallClockCapability() -> ClockCapability?:
    capabilities := queryClockCapabilities()
    return capabilities.wall

@[!pub]
fn monotonicNow() -> MonotonicTimePoint:
    return platformMonotonicNow()

@[!pub]
fn wallNow() -> WallTimePoint:
    return platformWallNow()

@[!pub]
fn sleepUntil(deadline: ClockDeadline) -> SleepResult:
    return platformSleepUntil(deadline)

@[!pub]
fn setWallClock(point: WallTimePoint) -> WallClockUpdateResult:
    return platformSetWallClock(point)

// ── Device ──

@[!pub]
fn deviceDiscover() -> DeviceSet:
    return platformDeviceDiscover()

@[!pub]
fn deviceOpen(device: Device, access: FileAccess) -> DeviceHandle:
    return platformDeviceOpen(device, access)

@[!pub]
fn deviceQueryCapabilities(handle: &DeviceHandle) -> DeviceCapabilitySet:
    return platformDeviceQueryCapabilities(handle)

@[!pub]
fn deviceRead(handle: &DeviceHandle, buffer: string, capacity: int) -> DeviceTransferResult:
    return platformDeviceRead(handle, buffer, capacity)

@[!pub]
fn deviceWrite(handle: &DeviceHandle, bytes: string) -> DeviceTransferResult:
    return platformDeviceWrite(handle, bytes)

@[!pub]
fn deviceControl(handle: &DeviceHandle, code: int, input: string, outputCapacity: int) -> DeviceControlResult:
    return platformDeviceControl(handle, code, input, outputCapacity)

@[!pub]
fn deviceReset(handle: &DeviceHandle) -> DeviceResetResult:
    return platformDeviceReset(handle)

@[!pub]
fn deviceFlush(handle: &DeviceHandle) -> FlushResult:
    return platformDeviceFlush(handle)

@[!pub]
fn deviceClose(handle: &DeviceHandle) -> CloseResult:
    return platformDeviceClose(handle)

// ── Protection ──

fn protectionOperationsContain(operations: [ProtectionOperation], operation: ProtectionOperation) -> bool:
    for candidate in operations:
        if candidate == operation:
            return true
    return false

@[!pub]
fn protectionCurrentSubject() -> ProtectionSubject:
    return platformProtectionCurrentSubject()

@[!pub]
fn checkAuthority(subject: ProtectionSubject, resource: ProtectionResource, operation: ProtectionOperation) -> AuthorityCheckResult:
    match subject.subjectAuthority:
        | none =>
            return platformProtectionCheckAuthority(subject, resource, operation)
        | authority =>
            if authority.authorityRevoked:
                return Err OsError::InvalidReference
            if authority.authorityPrimaryId != subject.subjectPrimaryId || authority.authoritySecondaryId != subject.subjectSecondaryId:
                return AuthorityCheckResult::Denied
            if strcmp(authority.authorityResource.resourcePath, resource.resourcePath) != 0:
                return AuthorityCheckResult::Denied
            if protectionOperationsContain(authority.authorityOperations, operation):
                return AuthorityCheckResult::Allowed
            return AuthorityCheckResult::Denied

@[!pub]
fn deriveAuthority(subject: ProtectionSubject, resource: ProtectionResource, operations: [ProtectionOperation]) -> AuthorityHandle:
    if sequenceCount(operations) == 0:
        return Err OsError::InvalidArgument
    for operation in operations:
        result := checkAuthority(subject, resource, operation)
        catch:
            | problem => return Err problem
        match result:
            | AuthorityCheckResult::Allowed => next
            | AuthorityCheckResult::Denied => return Err OsError::InsufficientAuthority
    return <
        authorityPrimaryId: subject.subjectPrimaryId
        authoritySecondaryId: subject.subjectSecondaryId
        authorityResource: resource
        authorityOperations: operations
        authorityLifetime: 0
        authorityRevoked: false
    >

@[!pub]
fn delegateAuthority(source: &AuthorityHandle, delegate: ProtectionSubject, operations: [ProtectionOperation], lifetime: int) -> AuthorityDelegationResult:
    if source.authorityRevoked:
        return Err OsError::InvalidState
    for operation in operations:
        if protectionOperationsContain(source.authorityOperations, operation) == false:
            return Err OsError::InsufficientAuthority
    handle: AuthorityHandle = <
        authorityPrimaryId: delegate.subjectPrimaryId
        authoritySecondaryId: delegate.subjectSecondaryId
        authorityResource: source.authorityResource
        authorityOperations: operations
        authorityLifetime: lifetime
        authorityRevoked: false
    >
    return AuthorityDelegationResult::Delegated(<handle: handle>)

@[!pub]
fn revokeAuthority(handle: &mut AuthorityHandle) -> AuthorityRevocationResult:
    if handle.authorityRevoked:
        return AuthorityRevocationResult::AlreadyRevoked
    handle.authorityRevoked = true
    return AuthorityRevocationResult::Revoked

@[!pub]
fn inspectProtection(resource: ProtectionResource) -> ProtectionDescriptor:
    return platformProtectionInspect(resource)

@[!pub]
fn setProtection(resource: ProtectionResource, descriptor: ProtectionDescriptor) -> ProtectionUpdateResult:
    return platformProtectionSet(resource, descriptor)

// ── Communication ──

@[!pub]
fn communicationCreateEndpoint(options: CommunicationEndpointOptions) -> EndpointHandle:
    return platformCommunicationCreateEndpoint(options)

@[!pub]
fn communicationBindEndpoint(endpoint: &mut EndpointHandle, address: CommunicationAddress) -> BindResult:
    return platformCommunicationBindEndpoint(endpoint, address)

@[!pub]
fn communicationListenEndpoint(endpoint: &mut EndpointHandle, backlog: int) -> ListenResult:
    return platformCommunicationListenEndpoint(endpoint, backlog)

@[!pub]
fn communicationConnectEndpoint(endpoint: &mut EndpointHandle, address: CommunicationAddress) -> ConnectResult:
    return platformCommunicationConnectEndpoint(endpoint, address)

@[!pub]
fn communicationAcceptEndpoint(endpoint: &EndpointHandle) -> AcceptResult:
    return platformCommunicationAcceptEndpoint(endpoint)

@[!pub]
fn communicationSendBytes(endpoint: &EndpointHandle, bytes: string) -> SendBytesResult:
    return platformCommunicationSendBytes(endpoint, bytes)

@[!pub]
fn communicationSendMessage(endpoint: &EndpointHandle, message: string) -> SendMessageResult:
    return platformCommunicationSendMessage(endpoint, message)

@[!pub]
fn communicationReceiveBytes(endpoint: &EndpointHandle, capacity: int) -> ReceiveBytesResult:
    return platformCommunicationReceiveBytes(endpoint, capacity)

@[!pub]
fn communicationReceiveMessage(endpoint: &EndpointHandle, capacity: int) -> ReceiveMessageResult:
    return platformCommunicationReceiveMessage(endpoint, capacity)

@[!pub]
fn communicationShutdownEndpoint(endpoint: &EndpointHandle, mode: CommunicationShutdownMode) -> CommunicationShutdownResult:
    return platformCommunicationShutdownEndpoint(endpoint, mode)

@[!pub]
fn communicationCloseEndpoint(endpoint: &EndpointHandle) -> CloseResult:
    return platformCommunicationCloseEndpoint(endpoint)

// ── Generic storage facade ──
//
// The platform adapter implements these operations; this file names the portable
// interface used by the rest of the standard library and compiler. No syscall
// number, errno, or platform flag appears here.

@[!pub]
fn openExisting(path: string, access: FileAccess, options: FileOpenOptions) -> FileHandle:
    return platformOpenExisting(path, access, options)

@[!pub]
fn openOrCreate(path: string, access: FileAccess, options: FileOpenOptions) -> OpenOrCreateResult:
    return platformOpenOrCreate(path, access, options)

@[!pub]
fn createNew(path: string, access: FileAccess, options: FileOpenOptions) -> FileHandle:
    return platformCreateNew(path, access, options)

@[!pub]
fn createAlways(path: string, access: FileAccess, options: FileOpenOptions) -> CreateAlwaysResult:
    return platformCreateAlways(path, access, options)

@[!pub]
fn readSome(handle: &FileHandle, capacity: int) -> BlockingReadSomeResult:
    return platformReadSome(handle, capacity)

@[!pub]
fn readExact(handle: &FileHandle, length: int) -> BlockingReadExactResult:
    return platformReadExact(handle, length)

@[!pub]
fn writeSome(handle: &FileHandle, bytes: string) -> WriteSomeResult:
    return platformWriteSome(handle, bytes)

@[!pub]
fn writeAll(handle: &FileHandle, bytes: string) -> WriteAllResult:
    return platformWriteAll(handle, bytes)

@[!pub]
fn seek(handle: &FileHandle, offset: int) -> SeekResult:
    return platformSeek(handle, offset)

@[!pub]
fn size(handle: &FileHandle) -> SizeResult:
    return platformSize(handle)

@[!pub]
fn metadata(handle: &FileHandle) -> StorageMetadataResult:
    return platformMetadata(handle)

@[!pub]
fn rename(fromPath: string, toPath: string) -> RenameResult:
    return platformRename(fromPath, toPath)

@[!pub]
fn remove(path: string) -> RemoveResult:
    return platformRemove(path)

@[!pub]
fn flush(handle: &FileHandle) -> FlushResult:
    return platformFlush(handle)

@[!pub]
fn close(handle: &FileHandle) -> CloseResult:
    return platformClose(handle)

@[!pub]
fn openDirectory(path: string, options: FileOpenOptions) -> DirectoryIterator:
    return platformOpenDirectory(path, options)

@[!pub]
fn enumerate(iterator: &mut DirectoryIterator) -> DirEntryResult:
    return platformEnumerate(iterator)

@[!pub]
fn closeDirectory(iterator: &mut DirectoryIterator) -> CloseResult:
    return platformCloseDirectory(iterator)

@[!pub]
fn standardInput() -> FileHandle:
    return platformStandardInput()

@[!pub]
fn standardOutput() -> FileHandle:
    return platformStandardOutput()

@[!pub]
fn standardError() -> FileHandle:
    return platformStandardError()
