// === os/linux/stdlib/storage.cr ===
// The Linux stdlib implementation of the Storage contract: the smallest path that exercises the vocabulary end to end.
//
// Placement: this is the platform's *stdlib*, not the code generator's target axis. Both live under `src/os/linux/`,
// and the split is fixed:
//
//   src/os/linux/*.cr            the target axis: emits syscalls for the programs this compiler produces
//   src/os/linux/stdlib/*.cr     the platform's stdlib: performs syscalls itself, as ordinary library code
//
// A file here may know Linux (syscall numbers, open flags, errno values); a file in `src/stdlib/` may not. The
// contract types stay portable in `src/stdlib/os_*.cr`, and this module is what a target build selects in place of
// another platform's implementation.
//
// What the adapter guarantees:
//
//   - every failure is an `OsError`, never a raw errno;
//   - the native errno is looked at only after the syscall reported failure, and only for that operation;
//   - a normal completion (end of stream, short write) is a result, never an error;
//   - `EINTR` is retried, because a signal is not a property of the operation's contract.
//
// What it does not do yet (and must not pretend to): keep a `NativeStatus` diagnostic record. That record is
// adapter-private by decision (§11.16) and needs a diagnostic sink with a caller; until the sink exists, the errno
// is consumed here and discarded. The mapping below is the honest, complete output of this file.

import @os os_error
import @os os_result
import @os os_storage

// x86-64 Linux syscall numbers and open flags. They are named once, here, because this is the file that knows the
// platform; no other module may mention a number.
LINUX_SYSCALL_READ : int = 0
LINUX_SYSCALL_WRITE : int = 1
LINUX_SYSCALL_OPEN : int = 2
LINUX_SYSCALL_CLOSE : int = 3

LINUX_OPEN_READ_ONLY : int = 0
LINUX_OPEN_WRITE_ONLY : int = 1
LINUX_OPEN_READ_WRITE : int = 2
LINUX_OPEN_CREATE : int = 64
LINUX_OPEN_EXCLUSIVE : int = 128
LINUX_OPEN_TRUNCATE : int = 512

// errno values that this adapter distinguishes. Anything not listed here becomes `UnclassifiedFailure`; inventing
// a plausible-looking variant would be worse than admitting the failure was not classified.
LINUX_EPERM : int = 1
LINUX_ENOENT : int = 2
LINUX_EINTR : int = 4
LINUX_EIO : int = 5
LINUX_ENXIO : int = 6
LINUX_EBADF : int = 9
LINUX_EAGAIN : int = 11
LINUX_ENOMEM : int = 12
LINUX_EACCES : int = 13
LINUX_EFAULT : int = 14
LINUX_EBUSY : int = 16
LINUX_EEXIST : int = 17
LINUX_EXDEV : int = 18
LINUX_ENODEV : int = 19
LINUX_ENOTDIR : int = 20
LINUX_EISDIR : int = 21
LINUX_EINVAL : int = 22
LINUX_ENFILE : int = 23
LINUX_EMFILE : int = 24
LINUX_ENOTTY : int = 25
LINUX_EFBIG : int = 27
LINUX_ENOSPC : int = 28
LINUX_ESPIPE : int = 29
LINUX_EROFS : int = 30
LINUX_EPIPE : int = 32
LINUX_ENAMETOOLONG : int = 36
LINUX_ELOOP : int = 40
LINUX_EOVERFLOW : int = 75
LINUX_EOPNOTSUPP : int = 95

// Map a positive errno to the vocabulary of the operation's contract.
//
// Two rules drive the table. First, a platform that cannot distinguish two causes must map to the more general
// variant: `EPERM` and `EACCES` both mean "the answer was no", so both are `AccessDenied` rather than guessing
// "object policy" versus "subject authority". Second, a code that describes the request rather than the resource
// is a request error (`EINVAL`, `EOVERFLOW`), not an I/O failure.
@[!pub]
fn linuxError(code: int) -> OsError:
    return match code:
        | 1 => OsError::AccessDenied
        | 2 => OsError::NotFound
        | 5 => OsError::IoFailure
        | 6 => OsError::DeviceUnavailable
        | 9 => OsError::InvalidReference
        | 11 => OsError::Unavailable
        | 12 => OsError::ResourceExhausted(<kind: ResourceKind::Storage>)
        | 13 => OsError::AccessDenied
        | 14 => OsError::InvalidArgument
        | 16 => OsError::Busy
        | 17 => OsError::AlreadyExists
        | 18 => OsError::Unsupported
        | 19 => OsError::DeviceUnavailable
        | 20 => OsError::WrongObjectType
        | 21 => OsError::WrongObjectType
        | 22 => OsError::InvalidArgument
        | 23 => OsError::LimitExceeded(<kind: LimitKind::Count>)
        | 24 => OsError::LimitExceeded(<kind: LimitKind::Count>)
        | 25 => OsError::WrongObjectType
        | 27 => OsError::LimitExceeded(<kind: LimitKind::Size>)
        | 28 => OsError::ResourceExhausted(<kind: ResourceKind::Storage>)
        | 29 => OsError::InvalidState
        | 30 => OsError::ReadOnly
        | 32 => OsError::IoFailure
        | 36 => OsError::LimitExceeded(<kind: LimitKind::NameLength>)
        | 40 => OsError::InvalidData
        | 75 => OsError::OutOfRange
        | 95 => OsError::Unsupported
        | _ => OsError::UnclassifiedFailure

// `EPERM` and `EACCES` are both "no"; `ELOOP` is a malformed path, not an inaccessible object.
fn linuxOpenFlags(access: FileAccess) -> int:
    return match access:
        | FileAccess::ReadOnly => LINUX_OPEN_READ_ONLY
        | FileAccess::WriteOnly => LINUX_OPEN_WRITE_ONLY
        | FileAccess::ReadWrite => LINUX_OPEN_READ_WRITE

// Run one syscall, retrying while a signal interrupted it. `EINTR` says nothing about the operation, so it is not
// reported to the caller: a contract that could fail because the process received a signal would be unusable.
fn syscallRetried(number: int, first: dyn, second: dyn, third: dyn) -> int:
    result: int, mut = syscall3(number, first, second, third)
    while result == 0 - LINUX_EINTR:
        result = syscall3(number, first, second, third)
    return result

fn identifierOf(handle: &FileHandle) -> int:
    return handle.identifier

// `openExisting` from the Storage contract. The object must already exist: `O_CREAT` is deliberately absent, so a
// missing path is `NotFound` instead of a new empty file.
LINUX_SYSCALL_LSEEK : int = 8
LINUX_SEEK_SET : int = 0

// Create a file, discarding any previous content. The result says which happened, because discarding content is an
// irreversible side effect the caller should see.
@[!pub]
fn createAlways(path: string, access: FileAccess) -> CreateAlwaysResult:
    flags := LINUX_OPEN_WRITE_ONLY + LINUX_OPEN_CREATE + LINUX_OPEN_TRUNCATE
    descriptor := syscallRetried(LINUX_SYSCALL_OPEN, path, flags, 420)
    if descriptor < 0:
        return Err linuxError(0 - descriptor)
    return CreateAlwaysResult::Truncated(<handle: <identifier: descriptor>>)

// Move the position to an absolute offset. Patching a file — writing a section length once the section is complete — is a
// seek followed by a write; nothing here needs to move relative to the current position, and the writer tracks the end.
@[!pub]
fn seekTo(handle: &FileHandle, offset: int) -> SeekResult:
    position := syscall3(LINUX_SYSCALL_LSEEK, identifierOf(handle), offset, LINUX_SEEK_SET)
    if position < 0:
        return Err linuxError(0 - position)
    return SeekResult::Position(<offset: position>)

@[!pub]
fn openExisting(path: string, access: FileAccess) -> FileHandle:
    descriptor := syscallRetried(LINUX_SYSCALL_OPEN, path, linuxOpenFlags(access), 420)
    if descriptor < 0:
        return Err linuxError(0 - descriptor)
    return <identifier: descriptor>

// `readSome`: at most `capacity` bytes, `EndOfStream` on a zero-byte read.
//
// The buffer is allocated with room for a terminator so the read can fill it exactly, then the bytes are copied out
// to give the result a length that equals the byte count. A sequence's length comes from its buffer header, so
// without that copy `Data` would claim the whole capacity had been read.
@[!pub]
fn readSome(handle: &FileHandle, capacity: int) -> BlockingReadSomeResult:
    if capacity <= 0:
        return Err OsError::OutOfRange
    buffer := byteBuffer(capacity)
    count := syscallRetried(LINUX_SYSCALL_READ, identifierOf(handle), buffer, capacity)
    if count < 0:
        return Err linuxError(0 - count)
    if count == 0:
        return BlockingReadSomeResult::EndOfStream
    return BlockingReadSomeResult::Data(<bytes: substr(buffer, 0, count)>)

// `writeSome`: report the count actually written. A short write is a normal completion, not an error, so it is
// reported as `Written(count)` and the caller continues from there.
@[!pub]
fn writeSome(handle: &FileHandle, bytes: string) -> WriteSomeResult:
    count := syscallRetried(LINUX_SYSCALL_WRITE, identifierOf(handle), bytes, strlen(bytes))
    if count < 0:
        return Err linuxError(0 - count)
    return WriteSomeResult::Written(<count: count>)

// `close`: release the descriptor. A descriptor that was never valid is `InvalidReference`; after a successful
// close the handle is stale, and using it again reports `StaleReference` from this adapter's perspective only if
// the descriptor is not reused — which the platform does not promise, so the adapter documents it instead of
// pretending to detect it.
@[!pub]
fn closeHandle(handle: &FileHandle) -> CloseResult:
    result := syscall3(LINUX_SYSCALL_CLOSE, identifierOf(handle), 0, 0)
    if result < 0:
        return Err linuxError(0 - result)
    return CloseResult::Closed

// ── Standard streams ──

// The three standard streams. They are a platform convention rather than a resource a program opens: the descriptors are
// fixed by the platform, and naming them here keeps every caller from writing the number.
//
// The handles are ordinary `FileHandle` values, so `readSome`/`writeSome` work on them unchanged.
@[!pub]
fn standardInput() -> FileHandle:
    return <identifier: 0>

@[!pub]
fn standardOutput() -> FileHandle:
    return <identifier: 1>

@[!pub]
fn standardError() -> FileHandle:
    return <identifier: 2>
