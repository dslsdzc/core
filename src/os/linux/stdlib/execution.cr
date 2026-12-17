// === os/linux/stdlib/execution.cr ===
// Linux Execution adapter.
//
// A spawned program is an executable object already opened through Storage.
// The child execs that descriptor with execveat(AT_EMPTY_PATH), so spawn does
// not resolve a program path or read the image in the parent. The argv and
// environment pointer tables are built before fork; the child makes only
// syscalls until exec succeeds or reports its setup failure through a pipe.
//
// Worker creation and synchronization objects are runtime-owned capabilities
// above this base adapter; they are reported as Unsupported rather than being
// emulated with the wrong execution identity.

import @os osExecution
import @os osError
import @os osResult
import @platform process
import linuxAbi

fn linuxExecutionSpawnError(code: int) -> ExecutionError:
    return match code:
        | LINUX_EAGAIN => ExecutionError::ResourceExhausted(<kind: ExecutionResourceKind::ProcessSlot>)
        | LINUX_ENOMEM => ExecutionError::ResourceExhausted(<kind: ExecutionResourceKind::ExecutionContext>)
        | LINUX_ENOBUFS => ExecutionError::ResourceExhausted(<kind: ExecutionResourceKind::ExecutionContext>)
        | LINUX_EMFILE => ExecutionError::ResourceExhausted(<kind: ExecutionResourceKind::ExecutionContext>)
        | LINUX_ENFILE => ExecutionError::ResourceExhausted(<kind: ExecutionResourceKind::ExecutionContext>)
        | LINUX_EACCES => ExecutionError::InsufficientAuthority
        | LINUX_EPERM => ExecutionError::InsufficientAuthority
        | LINUX_ENOEXEC => ExecutionError::InvalidProgram
        | LINUX_EINVAL => ExecutionError::InvalidProgram
        | LINUX_E2BIG => ExecutionError::InvalidProgram
        | LINUX_ETXTBSY => ExecutionError::InvalidProgram
        | LINUX_ELOOP => ExecutionError::InvalidProgram
        | LINUX_ENAMETOOLONG => ExecutionError::InvalidProgram
        | LINUX_ENOTDIR => ExecutionError::InvalidProgram
        | LINUX_ENOENT => ExecutionError::InvalidProgram
        | LINUX_EBADF => ExecutionError::InvalidReference
        | LINUX_ENOSYS => ExecutionError::Unsupported
        | _ => ExecutionError::UnclassifiedFailure

fn linuxExecutionWaitError(code: int) -> ExecutionError:
    return match code:
        | LINUX_ECHILD => ExecutionError::InvalidReference
        | LINUX_ESRCH => ExecutionError::InvalidReference
        | LINUX_EINVAL => ExecutionError::InvalidState
        | LINUX_ENOSYS => ExecutionError::Unsupported
        | _ => ExecutionError::UnclassifiedFailure

fn linuxExecutionSignalError(code: int) -> ExecutionError:
    return match code:
        | LINUX_EPERM => ExecutionError::InsufficientAuthority
        | LINUX_EINVAL => ExecutionError::InvalidReference
        | LINUX_ENOSYS => ExecutionError::Unsupported
        | _ => ExecutionError::UnclassifiedFailure

fn linuxExecutionExitStatusOf(rawStatus: int) -> ExitStatus:
    if rawStatus % 128 != 0:
        return ExitStatus::Failure
    exitCode := (rawStatus / 256) % 256
    if exitCode == 0:
        return ExitStatus::Success
    return ExitStatus::Failure

fn linuxExecutionApplyWaitStatus(handle: &mut ExecutionHandle, statusBuffer: string) -> ExecutionWaitResult:
    rawStatus := linuxWaitStatusValue(statusBuffer)
    status := linuxExecutionExitStatusOf(rawStatus)
    handle.executionCompleted = true
    handle.executionStatus = status
    return ExecutionWaitResult::Exited(<status: status>)

// A failed child reports one errno to the parent and leaves before exec. This
// helper is called only in the child, after fork; it allocates nothing.
fn linuxExecutionFailChild(writeIdentifier: int, errorBuffer: string, code: int):
    linuxSetInt32(errorBuffer, code)
    written: int, mut = syscall3(LINUX_SYSCALL_WRITE, writeIdentifier, errorBuffer, 4)
    while written == 0 - LINUX_EINTR:
        written = syscall3(LINUX_SYSCALL_WRITE, writeIdentifier, errorBuffer, 4)
    syscall3(LINUX_SYSCALL_EXIT, 127, 0, 0)
    return

@[!pub]
fn platformExecutionSpawn(program: ExecutionProgram) -> ExecutionHandle:
    if sequenceCount(program.executionArguments) == 0:
        return Err ExecutionError::InvalidProgram
    argvTable := platformArgvTable(program.executionArguments)
    environmentStrings: [string], mut = []
    for entry in program.executionEnvironment:
        environmentStrings = [...environmentStrings, entry.variableName + "=" + entry.variableValue]
    envpTable := platformArgvTable(environmentStrings)
    pipe := linuxPipe2()
    if pipe.linuxPipeResult < 0:
        return Err linuxExecutionSpawnError(0 - pipe.linuxPipeResult)
    readIdentifier := pipe.linuxPipeReadIdentifier
    writeIdentifier := pipe.linuxPipeWriteIdentifier
    childError := linuxInt32Bytes(0)
    statusBuffer := alloc(16)
    pid := syscall3(LINUX_SYSCALL_FORK, 0, 0, 0)
    if pid < 0:
        syscall3(LINUX_SYSCALL_CLOSE, readIdentifier, 0, 0)
        syscall3(LINUX_SYSCALL_CLOSE, writeIdentifier, 0, 0)
        return Err linuxExecutionSpawnError(0 - pid)
    if pid == 0:
        syscall3(LINUX_SYSCALL_CLOSE, readIdentifier, 0, 0)
        fcntlResult := syscall3(LINUX_SYSCALL_FCNTL, program.executionExecutable.identifier, LINUX_F_SETFD, LINUX_FD_CLOEXEC)
        if fcntlResult < 0:
            linuxExecutionFailChild(writeIdentifier, childError, 0 - fcntlResult)
        inputResult := syscall3(LINUX_SYSCALL_DUP2, program.executionStandardInput.identifier, 0, 0)
        if inputResult < 0:
            linuxExecutionFailChild(writeIdentifier, childError, 0 - inputResult)
        outputResult := syscall3(LINUX_SYSCALL_DUP2, program.executionStandardOutput.identifier, 1, 0)
        if outputResult < 0:
            linuxExecutionFailChild(writeIdentifier, childError, 0 - outputResult)
        errorResult := syscall3(LINUX_SYSCALL_DUP2, program.executionStandardError.identifier, 2, 0)
        if errorResult < 0:
            linuxExecutionFailChild(writeIdentifier, childError, 0 - errorResult)
        if program.executionWorkingDirectory != "":
            chdirResult := syscall3(LINUX_SYSCALL_CHDIR, program.executionWorkingDirectory, 0, 0)
            if chdirResult < 0:
                linuxExecutionFailChild(writeIdentifier, childError, 0 - chdirResult)
        execResult := syscall6(LINUX_SYSCALL_EXECVEAT, program.executionExecutable.identifier, "", argvTable, envpTable, LINUX_AT_EMPTY_PATH, 0)
        linuxExecutionFailChild(writeIdentifier, childError, 0 - execResult)
        return <executionIdentifier: 0, executionCompleted: true, executionStatus: none>
    syscall3(LINUX_SYSCALL_CLOSE, writeIdentifier, 0, 0)
    readResult: int, mut = syscall3(LINUX_SYSCALL_READ, readIdentifier, childError, 4)
    while readResult == 0 - LINUX_EINTR:
        readResult = syscall3(LINUX_SYSCALL_READ, readIdentifier, childError, 4)
    syscall3(LINUX_SYSCALL_CLOSE, readIdentifier, 0, 0)
    if readResult == 0:
        return <executionIdentifier: pid, executionCompleted: false, executionStatus: none>
    reaped: int, mut = syscall4(LINUX_SYSCALL_WAIT4, pid, statusBuffer, 0, 0)
    while reaped == 0 - LINUX_EINTR:
        reaped = syscall4(LINUX_SYSCALL_WAIT4, pid, statusBuffer, 0, 0)
    if readResult == 4:
        return Err linuxExecutionSpawnError(linuxInt32At(childError, 0))
    return Err ExecutionError::UnclassifiedFailure

@[!pub]
fn platformExecutionWait(handle: &mut ExecutionHandle, timeoutMilliseconds: int) -> ExecutionWaitResult:
    if handle.executionCompleted:
        return match handle.executionStatus:
            | none => return Err ExecutionError::InvalidState
            | status => ExecutionWaitResult::Exited(<status: status>)
    statusBuffer := alloc(16)
    if timeoutMilliseconds < 0:
        blockingResult: int, mut = syscall4(LINUX_SYSCALL_WAIT4, handle.executionIdentifier, statusBuffer, 0, 0)
        while blockingResult == 0 - LINUX_EINTR:
            blockingResult = syscall4(LINUX_SYSCALL_WAIT4, handle.executionIdentifier, statusBuffer, 0, 0)
        if blockingResult < 0:
            return Err linuxExecutionWaitError(0 - blockingResult)
        return linuxExecutionApplyWaitStatus(handle, statusBuffer)
    if timeoutMilliseconds == 0:
        pollResult: int, mut = syscall4(LINUX_SYSCALL_WAIT4, handle.executionIdentifier, statusBuffer, LINUX_WNOHANG, 0)
        while pollResult == 0 - LINUX_EINTR:
            pollResult = syscall4(LINUX_SYSCALL_WAIT4, handle.executionIdentifier, statusBuffer, LINUX_WNOHANG, 0)
        if pollResult < 0:
            return Err linuxExecutionWaitError(0 - pollResult)
        if pollResult == 0:
            return ExecutionWaitResult::Pending
        return linuxExecutionApplyWaitStatus(handle, statusBuffer)
    started := linuxMonotonicMilliseconds()
    if started < 0:
        return Err ExecutionError::UnclassifiedFailure
    deadline := started + timeoutMilliseconds
    loop:
        loopResult: int, mut = syscall4(LINUX_SYSCALL_WAIT4, handle.executionIdentifier, statusBuffer, LINUX_WNOHANG, 0)
        while loopResult == 0 - LINUX_EINTR:
            loopResult = syscall4(LINUX_SYSCALL_WAIT4, handle.executionIdentifier, statusBuffer, LINUX_WNOHANG, 0)
        if loopResult < 0:
            return Err linuxExecutionWaitError(0 - loopResult)
        if loopResult > 0:
            return linuxExecutionApplyWaitStatus(handle, statusBuffer)
        now := linuxMonotonicMilliseconds()
        if now < 0:
            return Err ExecutionError::UnclassifiedFailure
        if now >= deadline:
            return ExecutionWaitResult::TimedOut
        slept: int, mut = linuxSleepMilliseconds(1)
        while slept == 0 - LINUX_EINTR:
            slept = linuxSleepMilliseconds(1)
        if slept < 0:
            return Err ExecutionError::UnclassifiedFailure
    return ExecutionWaitResult::Pending

@[!pub]
fn platformExecutionTerminate(handle: &mut ExecutionHandle) -> ExecutionTerminationResult:
    if handle.executionCompleted:
        return ExecutionTerminationResult::AlreadyExited
    polled := platformExecutionWait(handle, 0)
    catch:
        | problem => return Err problem
    completed := match polled:
        | ExecutionWaitResult::Exited(<status: _>) => true
        | _ => false
    if completed:
        return ExecutionTerminationResult::AlreadyExited
    result := syscall3(LINUX_SYSCALL_KILL, handle.executionIdentifier, LINUX_SIGNAL_TERM, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_ESRCH:
            return ExecutionTerminationResult::AlreadyExited
        return Err linuxExecutionSignalError(code)
    return ExecutionTerminationResult::TerminationRequested

@[!pub]
fn platformExecutionCancel(handle: &mut ExecutionHandle) -> ExecutionCancellationResult:
    if handle.executionCompleted:
        return ExecutionCancellationResult::AlreadyCompleted
    polled := platformExecutionWait(handle, 0)
    catch:
        | problem => return Err problem
    completed := match polled:
        | ExecutionWaitResult::Exited(<status: _>) => true
        | _ => false
    if completed:
        return ExecutionCancellationResult::AlreadyCompleted
    result := syscall3(LINUX_SYSCALL_KILL, handle.executionIdentifier, LINUX_SIGNAL_KILL, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_ESRCH:
            return ExecutionCancellationResult::AlreadyCompleted
        return Err linuxExecutionSignalError(code)
    return ExecutionCancellationResult::CancellationRequested

@[!pub]
fn platformExecutionYield() -> ExecutionYieldResult:
    result := syscall3(LINUX_SYSCALL_SCHED_YIELD, 0, 0, 0)
    if result < 0:
        return Err ExecutionError::UnclassifiedFailure
    return ExecutionYieldResult::Yielded

@[!pub]
fn platformExecutionCreateWorker() -> WorkerHandle:
    return Err ExecutionError::Unsupported

@[!pub]
fn platformExecutionSynchronize(handle: &SynchronizationHandle, timeoutMilliseconds: int) -> MutexAcquireResult:
    return Err ExecutionError::Unsupported
