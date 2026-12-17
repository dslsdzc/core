// === os/linux/stdlib/storage.cr ===
// The Linux stdlib implementation of the Storage contract: the smallest path that exercises the vocabulary end to end.
//
// Placement: this is the platform's *stdlib*, not the code generator's target axis. Both live under `src/os/linux/`,
// and the split is fixed:
//
//   src/os/linux/*.cr            the target axis: emits syscalls for the programs this compiler produces
//   src/os/linux/stdlib/*.cr     the platform's stdlib: performs syscalls itself, as ordinary library code
//
// A file here may know Linux semantics; the raw ABI (syscall numbers, open
// flags, errno numbers, and structure layouts) lives in
// `src/os/linux/arch/x86_64/linuxAbi.cr`. The contract types stay portable in
// `src/stdlib/os/os*.cr`, and this module is what a target build selects in
// place of another platform's implementation.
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

import @os osError
import @os osResult
import @os osStorage
import linuxAbi
import fmt

// Map a positive errno to the vocabulary of the operation's contract.
//
// Two rules drive the table. First, a platform that cannot distinguish two causes must map to the more general
// variant: `EPERM` and `EACCES` both mean "the answer was no", so both are `AccessDenied` rather than guessing
// "object policy" versus "subject authority". Second, a code that describes the request rather than the resource
// is a request error (`EINVAL`, `EOVERFLOW`), not an I/O failure.
@[!pub]
fn linuxError(code: int) -> OsError:
    return match code:
        | LINUX_EPERM => OsError::AccessDenied
        | LINUX_ENOENT => OsError::NotFound
        | LINUX_EIO => OsError::IoFailure
        | LINUX_ENXIO => OsError::DeviceUnavailable
        | LINUX_EBADF => OsError::InvalidReference
        | LINUX_EAGAIN => OsError::Unavailable
        | LINUX_ENOMEM => OsError::ResourceExhausted(<kind: ResourceKind::Storage>)
        | LINUX_EACCES => OsError::AccessDenied
        | LINUX_EFAULT => OsError::InvalidArgument
        | LINUX_EBUSY => OsError::Busy
        | LINUX_EEXIST => OsError::AlreadyExists
        | LINUX_EXDEV => OsError::Unsupported
        | LINUX_ENODEV => OsError::DeviceUnavailable
        | LINUX_ENOTDIR => OsError::WrongObjectType
        | LINUX_EISDIR => OsError::WrongObjectType
        | LINUX_EINVAL => OsError::InvalidArgument
        | LINUX_ENFILE => OsError::LimitExceeded(<kind: LimitKind::Count>)
        | LINUX_EMFILE => OsError::LimitExceeded(<kind: LimitKind::Count>)
        | LINUX_ENOTTY => OsError::WrongObjectType
        | LINUX_EFBIG => OsError::LimitExceeded(<kind: LimitKind::Size>)
        | LINUX_ENOSPC => OsError::ResourceExhausted(<kind: ResourceKind::Storage>)
        | LINUX_ESPIPE => OsError::InvalidState
        | LINUX_EROFS => OsError::ReadOnly
        | LINUX_EPIPE => OsError::IoFailure
        | LINUX_ENAMETOOLONG => OsError::LimitExceeded(<kind: LimitKind::NameLength>)
        | LINUX_ENOSYS => OsError::NotImplemented
        | LINUX_ENOTEMPTY => OsError::InvalidState
        | LINUX_ELOOP => OsError::InvalidData
        | LINUX_EOVERFLOW => OsError::OutOfRange
        | LINUX_EOPNOTSUPP => OsError::Unsupported
        | LINUX_EDQUOT => OsError::QuotaExceeded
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

// Options that alter the semantics of an open without exposing platform flag bits.
fn linuxOpenOptionFlags(options: FileOpenOptions) -> int:
    flags: int, mut = 0
    if options.followSymlinks == false:
        flags += LINUX_OPEN_NOFOLLOW
    if options.directory:
        flags += LINUX_OPEN_DIRECTORY
    if options.synchronous:
        flags += LINUX_OPEN_SYNC
    return flags

@[!pub]
fn platformOpenExisting(path: string, access: FileAccess, options: FileOpenOptions) -> FileHandle:
    flags := linuxOpenFlags(access) + linuxOpenOptionFlags(options)
    descriptor := syscallRetried(LINUX_SYSCALL_OPEN, path, flags, 420)
    if descriptor < 0:
        return Err linuxError(0 - descriptor)
    return <identifier: descriptor>

@[!pub]
fn platformOpenOrCreate(path: string, access: FileAccess, options: FileOpenOptions) -> OpenOrCreateResult:
    optionFlags := linuxOpenOptionFlags(options)
    createFlags := linuxOpenFlags(access) + LINUX_OPEN_CREATE + LINUX_OPEN_EXCLUSIVE + optionFlags
    existingFlags := linuxOpenFlags(access) + optionFlags
    attempts: int, mut = 0
    while attempts < 8:
        attempts += 1
        created := syscall3(LINUX_SYSCALL_OPEN, path, createFlags, 420)
        if created >= 0:
            return OpenOrCreateResult::Created(<handle: <identifier: created>>)
        code := 0 - created
        if code != LINUX_EEXIST:
            return Err linuxError(code)
        existing := syscall3(LINUX_SYSCALL_OPEN, path, existingFlags, 420)
        if existing >= 0:
            return OpenOrCreateResult::Opened(<handle: <identifier: existing>>)
        existingCode := 0 - existing
        if existingCode != LINUX_ENOENT:
            return Err linuxError(existingCode)
    return Err OsError::Busy

@[!pub]
fn platformCreateNew(path: string, access: FileAccess, options: FileOpenOptions) -> FileHandle:
    flags := linuxOpenFlags(access) + LINUX_OPEN_CREATE + LINUX_OPEN_EXCLUSIVE + linuxOpenOptionFlags(options)
    descriptor := syscall3(LINUX_SYSCALL_OPEN, path, flags, 420)
    if descriptor < 0:
        return Err linuxError(0 - descriptor)
    return <identifier: descriptor>

@[!pub]
fn platformCreateAlways(path: string, access: FileAccess, options: FileOpenOptions) -> CreateAlwaysResult:
    optionFlags := linuxOpenOptionFlags(options)
    createFlags := linuxOpenFlags(access) + LINUX_OPEN_CREATE + LINUX_OPEN_EXCLUSIVE + optionFlags
    truncateFlags := linuxOpenFlags(access) + LINUX_OPEN_TRUNCATE + optionFlags
    attempts: int, mut = 0
    while attempts < 8:
        attempts += 1
        created := syscall3(LINUX_SYSCALL_OPEN, path, createFlags, 420)
        if created >= 0:
            return CreateAlwaysResult::Created(<handle: <identifier: created>>)
        code := 0 - created
        if code != LINUX_EEXIST:
            return Err linuxError(code)
        existing := syscall3(LINUX_SYSCALL_OPEN, path, truncateFlags, 420)
        if existing >= 0:
            return CreateAlwaysResult::Truncated(<handle: <identifier: existing>>)
        existingCode := 0 - existing
        if existingCode != LINUX_ENOENT:
            return Err linuxError(existingCode)
    return Err OsError::Busy

@[!pub]
fn platformSeek(handle: &FileHandle, offset: int) -> SeekResult:
    position := syscall3(LINUX_SYSCALL_LSEEK, identifierOf(handle), offset, LINUX_SEEK_SET)
    if position < 0:
        return Err linuxError(0 - position)
    return SeekResult::Position(<offset: position>)

@[!pub]
fn platformReadSome(handle: &FileHandle, capacity: int) -> BlockingReadSomeResult:
    if capacity <= 0:
        return Err OsError::OutOfRange
    buffer := alloc(capacity + 1)
    count := syscallRetried(LINUX_SYSCALL_READ, identifierOf(handle), buffer, capacity)
    if count < 0:
        return Err linuxError(0 - count)
    if count == 0:
        return BlockingReadSomeResult::EndOfStream
    return BlockingReadSomeResult::Data(<bytes: substr(buffer, 0, count)>)

@[!pub]
fn platformReadExact(handle: &FileHandle, length: int) -> BlockingReadExactResult:
    if length < 0:
        return Err OsError::OutOfRange
    if length == 0:
        return BlockingReadExactResult::Complete(<bytes: "">)
    data: string, mut = ""
    total: int, mut = 0
    while total < length:
        wanted: int, mut = length - total
        if wanted > 65536:
            wanted = 65536
        match platformReadSome(handle, wanted):
            | BlockingReadSomeResult::Data(<bytes: part>) =>
                if strlen(part) == 0:
                    return BlockingReadExactResult::EndOfStream(<bytes: data>)
                data = data + part
                total += strlen(part)
            | BlockingReadSomeResult::EndOfStream =>
                return BlockingReadExactResult::EndOfStream(<bytes: data>)
    return BlockingReadExactResult::Complete(<bytes: data>)

@[!pub]
fn platformWriteSome(handle: &FileHandle, bytes: string) -> WriteSomeResult:
    count := syscallRetried(LINUX_SYSCALL_WRITE, identifierOf(handle), bytes, strlen(bytes))
    if count < 0:
        return Err linuxError(0 - count)
    return WriteSomeResult::Written(<count: count>)

@[!pub]
fn platformWriteAll(handle: &FileHandle, bytes: string) -> WriteAllResult:
    total := strlen(bytes)
    written: int, mut = 0
    while written < total:
        match platformWriteSome(handle, substr(bytes, written, total - written)):
            | WriteSomeResult::Written(<count: count>) =>
                if count <= 0:
                    return WriteAllResult::Partial(<count: written>)
                written += count
            | WriteSomeResult::WouldBlock =>
                return WriteAllResult::Partial(<count: written>)
            | WriteSomeResult::Pending(<token: token>) =>
                return WriteAllResult::Partial(<count: written>)
    return WriteAllResult::Complete

@[!pub]
fn platformClose(handle: &FileHandle) -> CloseResult:
    result := syscall3(LINUX_SYSCALL_CLOSE, identifierOf(handle), 0, 0)
    if result < 0:
        return Err linuxError(0 - result)
    return CloseResult::Closed

@[!pub]
fn platformFlush(handle: &FileHandle) -> FlushResult:
    result := syscallRetried(LINUX_SYSCALL_FSYNC, identifierOf(handle), 0, 0)
    if result < 0:
        return Err linuxError(0 - result)
    return FlushResult::Flushed

@[!pub]
fn platformRename(fromPath: string, toPath: string) -> RenameResult:
    result := syscall3(LINUX_SYSCALL_RENAME, fromPath, toPath, 0)
    if result < 0:
        return Err linuxError(0 - result)
    return RenameResult::Completed

@[!pub]
fn platformRemove(path: string) -> RemoveResult:
    result := syscall3(LINUX_SYSCALL_UNLINK, path, 0, 0)
    if result < 0 && 0 - result == LINUX_EISDIR:
        result = syscall3(LINUX_SYSCALL_RMDIR, path, 0, 0)
    if result < 0:
        return Err linuxError(0 - result)
    return RemoveResult::Completed

fn linuxEntryKindOfMode(mode: int) -> EntryKind:
    kindCode := linuxFileKindOfMode(mode)
    return match kindCode:
        | LINUX_FILE_KIND_DIRECTORY => EntryKind::Directory
        | LINUX_FILE_KIND_FILE => EntryKind::File
        | LINUX_FILE_KIND_SYMLINK => EntryKind::Symlink
        | _ => EntryKind::Other

@[!pub]
fn platformSize(handle: &FileHandle) -> SizeResult:
    info := linuxStatDescriptor(identifierOf(handle))
    if info.linuxStatResult < 0:
        return Err linuxError(0 - info.linuxStatResult)
    return SizeResult::Size(<size: info.linuxStatSize>)

@[!pub]
fn platformMetadata(handle: &FileHandle) -> StorageMetadataResult:
    info := linuxStatDescriptor(identifierOf(handle))
    if info.linuxStatResult < 0:
        return Err linuxError(0 - info.linuxStatResult)
    return StorageMetadataResult::Metadata(<metadata: <kind: linuxEntryKindOfMode(info.linuxStatMode), size: info.linuxStatSize>>)

@[!pub]
fn platformOpenDirectory(path: string, options: FileOpenOptions) -> DirectoryIterator:
    handle := platformOpenExisting(path, FileAccess::ReadOnly, options... { directory: true })
    return <
        handle: handle
        buffer: alloc(LINUX_DIRECTORY_BUFFER_BYTES + 1)
        offset: 0
        length: 0
        finished: false
    >

@[!pub]
fn platformEnumerate(iterator: &mut DirectoryIterator) -> DirEntryResult:
    if iterator.finished:
        return DirEntryResult::EndOfIteration
    if iterator.offset >= iterator.length:
        count := syscallRetried(LINUX_SYSCALL_GETDENTS64, identifierOf(&iterator.handle), iterator.buffer, LINUX_DIRECTORY_BUFFER_BYTES)
        if count < 0:
            return Err linuxError(0 - count)
        if count == 0:
            iterator.finished = true
            return DirEntryResult::EndOfIteration
        iterator.length = count
        iterator.offset = 0
    recordOffset := iterator.offset
    recordLength := linuxDirEntryLength(iterator.buffer, recordOffset)
    if recordLength < 19 || recordOffset + recordLength > iterator.length:
        return Err OsError::DataCorrupted
    recordEnd := recordOffset + recordLength
    nameStart := recordOffset + 19
    nameLength := linuxDirEntryNameLength(iterator.buffer, recordOffset, recordLength)
    if nameLength < 0:
        return Err OsError::DataCorrupted
    kindCode := linuxDirEntryTypeCode(iterator.buffer, recordOffset)
    kind := match kindCode:
        | LINUX_DIRENT_TYPE_DIRECTORY => EntryKind::Directory
        | LINUX_DIRENT_TYPE_FILE => EntryKind::File
        | LINUX_DIRENT_TYPE_SYMLINK => EntryKind::Symlink
        | _ => EntryKind::Other
    iterator.offset = recordEnd
    return DirEntryResult::Item(<entry: <name: substr(iterator.buffer, nameStart, nameLength), kind: kind>>)

@[!pub]
fn platformCloseDirectory(iterator: &mut DirectoryIterator) -> CloseResult:
    result := platformClose(&iterator.handle)
    iterator.finished = true
    return result

// ── Standard streams ──

@[!pub]
fn platformStandardInput() -> FileHandle:
    return <identifier: 0>

@[!pub]
fn platformStandardOutput() -> FileHandle:
    return <identifier: 1>

@[!pub]
fn platformStandardError() -> FileHandle:
    return <identifier: 2>
