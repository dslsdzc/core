// === os/linux/stdlib/process.cr ===
// Process-level facts for the Linux platform.
//
// The generic frontend names these operations; this file supplies the Linux
// implementation. Process arguments come from the runtime ABI, the environment
// from /proc/self/environ, and the shell helper from fork/execve/wait4. None of
// those details belongs in the frontend.

import @os osProcess
import @os osResult
import @os osStorage
import @platform storage
import linuxAbi
import fmt

// The process code a status is reported as.
//
// Linux, like the rest of the POSIX family, reserves zero for success and leaves every other value to mean failure. Only
// the two are distinguished because only the two exist in the language; a command that wanted to report *which* failure
// would need a richer status type, and inventing one now would put platform distinctions into the language.
@[!pub]
fn platformExitCodeOf(status: ExitStatus) -> int:
    return match status:
        | ExitStatus::Success => 0
        | ExitStatus::Failure => 1

@[!pub]
fn platformProcessProgram() -> string:
    return get_arg(0)

@[!pub]
fn platformProcessArguments() -> [string]:
    data := platformReadProcessFile("/proc/self/cmdline")
    catch:
        | _ => return []
    arguments: [string], mut = []
    length := strlen(data)
    start: int, mut = 0
    first: bool, mut = true
    while start < length:
        end: int, mut = start
        while end < length && textByte(data, end) != 0:
            end += 1
        if first:
            first = false
        else:
            arguments = [...arguments, substr(data, start, end - start)]
        start = end + 1
    return arguments

@[!pub]
fn platformWorkingDirectory() -> string:
    buffer := alloc(4096)
    result := syscall3(LINUX_SYSCALL_GETCWD, buffer, 4096, 0)
    if result < 0:
        return ""
    length := strlen(buffer)
    if length <= 0:
        return ""
    return substr(buffer, 0, length)

@[!pub]
fn platformExecutablePath() -> string:
    buffer := alloc(4096)
    length := syscall3(LINUX_SYSCALL_READLINK, "/proc/self/exe", buffer, 4095)
    if length <= 0:
        return ""
    return substr(buffer, 0, length)

fn platformReadProcessFile(path: string) -> string:
    handle := platformOpenExisting(path, FileAccess::ReadOnly, defaultFileOpenOptions())
    data: string, mut = ""
    reading: bool, mut = true
    while reading:
        match platformReadSome(&handle, 4096):
            | BlockingReadSomeResult::Data(<bytes: part>) =>
                data = data + part
            | BlockingReadSomeResult::EndOfStream =>
                reading = false
    closed := platformClose(&handle)
    return data

@[!pub]
fn platformEnvironmentVariables() -> [EnvironmentEntry]:
    data := platformReadProcessFile("/proc/self/environ")
    catch:
        | _ => return []
    entries: [EnvironmentEntry], mut = []
    length := strlen(data)
    start: int, mut = 0
    while start < length:
        end: int, mut = start
        while end < length && textByte(data, end) != 0:
            end += 1
        if end > start:
            equals: int, mut = start
            while equals < end && textByte(data, equals) != 61:
                equals += 1
            if equals < end:
                entries = [...entries, <variableName: substr(data, start, equals - start), variableValue: substr(data, equals + 1, end - equals - 1)>]
        start = end + 1
    return entries

@[!pub]
fn platformEnvironmentVariable(name: string) -> string?:
    entries := platformEnvironmentVariables()
    for entry in entries:
        if strcmp(entry.variableName, name) == 0:
            return entry.variableValue
    return none

@[!pub]
fn platformAbortProcess(reason: string):
    syscall3(1, 2, reason, strlen(reason))
    syscall3(LINUX_SYSCALL_EXIT_GROUP, 1, 0, 0)
    return

// ── Legacy shell helper ──
//
// This is the long-standing `system(command)` operation. It belongs to the
// execution/shell face, not to the OS/IO contract, but it must go through the
// platform side as long as it exists so the generic module contains no fork or
// execve instruction.

@[!pub]
fn platformSystemCommand(command: string) -> int:
    pid := syscall3(LINUX_SYSCALL_FORK, 0, 0, 0)
    if pid < 0:
        return -1
    if pid > 0:
        status := alloc(16)
        syscall4(LINUX_SYSCALL_WAIT4, pid, status, 0, 0)
        return textByte(status, 1) % 256
    argv := platformArgvTable(["/bin/sh", "-c", command])
    syscall3(LINUX_SYSCALL_EXECVE, "/bin/sh", argv, 0)
    syscall3(LINUX_SYSCALL_EXIT, 127, 0, 0)
    return -1

// The target's argument-vector representation is a placement detail of the
// execution boundary. The backend supplies it from the high-level list of
// texts; no source code here inspects a string's word.
@[!extern]
fn runtimeArgumentTable(items: [string]) -> string

@[!pub]
fn platformArgvTable(items: [string]) -> string:
    return runtimeArgumentTable(items)
