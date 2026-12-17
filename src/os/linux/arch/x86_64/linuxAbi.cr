// === os/linux/arch/x86_64/linuxAbi.cr ===
// Linux x86_64 ABI layer.
//
// Syscall numbers, errno numbers, open flags, timespec/stat layouts, and the
// raw buffer access those layouts require live here. The Linux OS adapter in
// src/os/linux/stdlib describes semantics and error mapping; it does not spell
// ABI numbers or structure offsets itself.
//
// This file is OS × architecture code. It may depend on the shared word/byte
// boundary layer, but it must not depend on the compiler architecture layer or
// on the OS contract types.

import byteOps
import fmt

// ── syscalls ──

LINUX_SYSCALL_READ : int = 0
LINUX_SYSCALL_WRITE : int = 1
LINUX_SYSCALL_OPEN : int = 2
LINUX_SYSCALL_CLOSE : int = 3
LINUX_SYSCALL_STAT : int = 4
LINUX_SYSCALL_FSTAT : int = 5
LINUX_SYSCALL_LSEEK : int = 8
LINUX_SYSCALL_IOCTL : int = 16
LINUX_SYSCALL_SCHED_YIELD : int = 24
LINUX_SYSCALL_DUP2 : int = 33
LINUX_SYSCALL_SOCKET : int = 41
LINUX_SYSCALL_CONNECT : int = 42
LINUX_SYSCALL_ACCEPT : int = 43
LINUX_SYSCALL_SENDTO : int = 44
LINUX_SYSCALL_RECVFROM : int = 45
LINUX_SYSCALL_SHUTDOWN : int = 48
LINUX_SYSCALL_BIND : int = 49
LINUX_SYSCALL_LISTEN : int = 50
LINUX_SYSCALL_SETSOCKOPT : int = 54
LINUX_SYSCALL_FORK : int = 57
LINUX_SYSCALL_EXECVE : int = 59
LINUX_SYSCALL_EXIT : int = 60
LINUX_SYSCALL_WAIT4 : int = 61
LINUX_SYSCALL_KILL : int = 62
LINUX_SYSCALL_FCNTL : int = 72
LINUX_SYSCALL_FSYNC : int = 74
LINUX_SYSCALL_GETCWD : int = 79
LINUX_SYSCALL_CHDIR : int = 80
LINUX_SYSCALL_RENAME : int = 82
LINUX_SYSCALL_RMDIR : int = 84
LINUX_SYSCALL_UNLINK : int = 87
LINUX_SYSCALL_READLINK : int = 89
LINUX_SYSCALL_CHMOD : int = 90
LINUX_SYSCALL_CHOWN : int = 92
LINUX_SYSCALL_GETEUID : int = 107
LINUX_SYSCALL_GETEGID : int = 108
LINUX_SYSCALL_GETGROUPS : int = 115
LINUX_SYSCALL_GETDENTS64 : int = 217
LINUX_SYSCALL_CLOCK_SETTIME : int = 227
LINUX_SYSCALL_CLOCK_GETTIME : int = 228
LINUX_SYSCALL_CLOCK_GETRES : int = 229
LINUX_SYSCALL_CLOCK_NANOSLEEP : int = 230
LINUX_SYSCALL_EXIT_GROUP : int = 231
LINUX_SYSCALL_PIPE2 : int = 293
LINUX_SYSCALL_ACCEPT4 : int = 288
LINUX_SYSCALL_EXECVEAT : int = 322

// ── open flags and constants ──

LINUX_OPEN_READ_ONLY : int = 0
LINUX_OPEN_WRITE_ONLY : int = 1
LINUX_OPEN_READ_WRITE : int = 2
LINUX_OPEN_CREATE : int = 64
LINUX_OPEN_EXCLUSIVE : int = 128
LINUX_OPEN_TRUNCATE : int = 512
LINUX_OPEN_DIRECTORY : int = 65536
LINUX_OPEN_NOFOLLOW : int = 131072
LINUX_OPEN_SYNC : int = 1052672

LINUX_DIRECTORY_BUFFER_BYTES : int = 4096
LINUX_SEEK_SET : int = 0

LINUX_AF_LOCAL : int = 1
LINUX_LOCAL_PATH_MAX : int = 107
LINUX_SOCK_STREAM : int = 1
LINUX_SOCK_SEQPACKET : int = 5
LINUX_SOCK_NONBLOCK : int = 2048
LINUX_SOCK_CLOEXEC : int = 524288
LINUX_OPEN_CLOEXEC : int = 524288
LINUX_AT_EMPTY_PATH : int = 4096
LINUX_WNOHANG : int = 1
LINUX_SIGNAL_TERM : int = 15
LINUX_SIGNAL_KILL : int = 9
LINUX_F_SETFD : int = 2
LINUX_FD_CLOEXEC : int = 1
LINUX_SOL_SOCKET : int = 1
LINUX_SO_SNDBUF : int = 7
LINUX_SO_RCVBUF : int = 8
LINUX_MSG_NOSIGNAL : int = 16384
LINUX_MSG_TRUNC : int = 32
LINUX_SHUTDOWN_READ : int = 0
LINUX_SHUTDOWN_WRITE : int = 1
LINUX_SHUTDOWN_BOTH : int = 2

LINUX_FILE_KIND_DIRECTORY : int = 4
LINUX_FILE_KIND_FILE : int = 8
LINUX_FILE_KIND_SYMLINK : int = 10
LINUX_FILE_KIND_CHARACTER : int = 2
LINUX_FILE_KIND_BLOCK : int = 6

LINUX_DIRENT_TYPE_DIRECTORY : int = 4
LINUX_DIRENT_TYPE_FILE : int = 8
LINUX_DIRENT_TYPE_SYMLINK : int = 10

LINUX_CLOCK_REALTIME : int = 0
LINUX_CLOCK_MONOTONIC : int = 1
LINUX_TIMER_ABSTIME : int = 1
LINUX_CLOCK_EPERM : int = 1
LINUX_CLOCK_EINTR : int = 4
LINUX_CLOCK_EACCES : int = 13
LINUX_CLOCK_EINVAL : int = 22
LINUX_CLOCK_ENOSYS : int = 38
LINUX_CLOCK_EOPNOTSUPP : int = 95

// ── errno ──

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
LINUX_ENOSYS : int = 38
LINUX_ENOTEMPTY : int = 39
LINUX_ELOOP : int = 40
LINUX_EOVERFLOW : int = 75
LINUX_EOPNOTSUPP : int = 95
LINUX_EDQUOT : int = 122

LINUX_ENOTSOCK : int = 88
LINUX_EDESTADDRREQ : int = 89
LINUX_EMSGSIZE : int = 90
LINUX_EPROTOTYPE : int = 91
LINUX_ENOPROTOOPT : int = 92
LINUX_EPROTONOSUPPORT : int = 93
LINUX_ESOCKTNOSUPPORT : int = 94
LINUX_EAFNOSUPPORT : int = 97
LINUX_EADDRINUSE : int = 98
LINUX_EADDRNOTAVAIL : int = 99
LINUX_ENETDOWN : int = 100
LINUX_ENETUNREACH : int = 101
LINUX_ENETRESET : int = 102
LINUX_ECONNABORTED : int = 103
LINUX_ECONNRESET : int = 104
LINUX_ENOBUFS : int = 105
LINUX_EISCONN : int = 106
LINUX_ENOTCONN : int = 107
LINUX_ETIMEDOUT : int = 110
LINUX_ECONNREFUSED : int = 111
LINUX_EHOSTUNREACH : int = 113
LINUX_EALREADY : int = 114
LINUX_EINPROGRESS : int = 115

LINUX_ESRCH : int = 3
LINUX_E2BIG : int = 7
LINUX_ENOEXEC : int = 8
LINUX_ECHILD : int = 10
LINUX_ETXTBSY : int = 26

LINUX_DEVICE_EPERM : int = 1
LINUX_DEVICE_ENXIO : int = 6
LINUX_DEVICE_EACCES : int = 13
LINUX_DEVICE_EFAULT : int = 14
LINUX_DEVICE_ENODEV : int = 19
LINUX_DEVICE_EINVAL : int = 22
LINUX_DEVICE_ENOTTY : int = 25
LINUX_DEVICE_ENOSYS : int = 38
LINUX_DEVICE_EOPNOTSUPP : int = 95

LINUX_PROTECTION_EPERM : int = 1
LINUX_PROTECTION_ENOENT : int = 2
LINUX_PROTECTION_EACCES : int = 13
LINUX_PROTECTION_EINVAL : int = 22
LINUX_PROTECTION_ELOOP : int = 40
LINUX_PROTECTION_ENOSYS : int = 38
LINUX_PROTECTION_EOPNOTSUPP : int = 95

// ── Linux stat layout ──

type LinuxStat = <
    linuxStatResult: int
    linuxStatMode: int
    linuxStatSize: int
    linuxStatUid: int
    linuxStatGid: int
>

type LinuxTimespec = <
    linuxTimespecSeconds: int
    linuxTimespecNanoseconds: int
>

type LinuxIoctlResult = <
    linuxIoctlResult: int
    linuxIoctlOutput: string
>

type LinuxSocketAddress = <
    linuxSocketAddressBuffer: string
    linuxSocketAddressLength: int
>

type LinuxPipeResult = <
    linuxPipeReadIdentifier: int
    linuxPipeWriteIdentifier: int
    linuxPipeResult: int
>

fn linuxStatOfBuffer(buffer: string, result: int) -> LinuxStat:
    if result < 0:
        return <linuxStatResult: result, linuxStatMode: 0, linuxStatSize: 0, linuxStatUid: 0, linuxStatGid: 0>
    return <
        linuxStatResult: result
        linuxStatMode: decodeField(buffer, 24, littleEndianField(4))
        linuxStatSize: decodeField(buffer, 48, littleEndianField(8))
        linuxStatUid: decodeField(buffer, 28, littleEndianField(4))
        linuxStatGid: decodeField(buffer, 32, littleEndianField(4))
    >

@[!pub]
fn linuxStatPath(path: string) -> LinuxStat:
    buffer := byteBuffer(256)
    result := syscall3(LINUX_SYSCALL_STAT, path, buffer, 0)
    return linuxStatOfBuffer(buffer, result)

@[!pub]
fn linuxStatDescriptor(identifier: int) -> LinuxStat:
    buffer := byteBuffer(256)
    result: int, mut = syscall3(LINUX_SYSCALL_FSTAT, identifier, buffer, 0)
    while result == 0 - LINUX_EINTR:
        result = syscall3(LINUX_SYSCALL_FSTAT, identifier, buffer, 0)
    return linuxStatOfBuffer(buffer, result)

@[!pub]
fn linuxFileKindOfMode(mode: int) -> int:
    return (mode / 4096) % 16

// ── Linux dirent64 layout ──

@[!pub]
fn linuxDirEntryLength(buffer: string, offset: int) -> int:
    return decodeField(buffer, offset + 16, littleEndianField(2))

@[!pub]
fn linuxDirEntryTypeCode(buffer: string, offset: int) -> int:
    return textByteAt(buffer, offset + 18)

@[!pub]
fn linuxDirEntryNameLength(buffer: string, offset: int, recordLength: int) -> int:
    recordEnd := offset + recordLength
    nameStart := offset + 19
    nameLength: int, mut = 0
    while nameStart + nameLength < recordEnd && textByteAt(buffer, nameStart + nameLength) != 0:
        nameLength += 1
    if nameStart + nameLength >= recordEnd:
        return -1
    return nameLength

// ── timespec ──

@[!pub]
fn linuxTimespecOf(seconds: int, nanoseconds: int) -> string:
    buffer := byteBuffer(16)
    encodeField(buffer, 0, seconds, littleEndianField(8))
    encodeField(buffer, 8, nanoseconds, littleEndianField(8))
    return buffer

@[!pub]
fn linuxTimespecFields(buffer: string) -> LinuxTimespec:
    return <
        linuxTimespecSeconds: decodeField(buffer, 0, littleEndianField(8))
        linuxTimespecNanoseconds: decodeField(buffer, 8, littleEndianField(8))
    >

// ── ioctl and supplementary groups ──

@[!pub]
fn linuxIoctl(identifier: int, code: int, input: string, outputCapacity: int) -> LinuxIoctlResult:
    if outputCapacity < 0:
        return <linuxIoctlResult: 0 - LINUX_EINVAL, linuxIoctlOutput: "">
    inputLength := strlen(input)
    size: int, mut = inputLength
    if outputCapacity > size:
        size = outputCapacity
    buffer := byteBuffer(size)
    if inputLength > 0:
        byteCopy(input, 0, buffer, 0, inputLength)
    result := syscall3(LINUX_SYSCALL_IOCTL, identifier, code, buffer)
    if result < 0:
        return <linuxIoctlResult: result, linuxIoctlOutput: "">
    return <linuxIoctlResult: result, linuxIoctlOutput: substr(buffer, 0, outputCapacity)>

@[!pub]
fn linuxSupplementaryGroupIds() -> [int]:
    count := syscall3(LINUX_SYSCALL_GETGROUPS, 0, 0, 0)
    if count <= 0:
        return []
    buffer := byteBuffer(count * 4)
    result := syscall3(LINUX_SYSCALL_GETGROUPS, count, buffer, 0)
    if result < 0:
        return []
    groups: [int], mut = []
    for index in 0..result:
        groups = [...groups, decodeField(buffer, index * 4, littleEndianField(4))]
    return groups

// ── socket addresses ──

@[!pub]
fn linuxLocalSocketAddress(path: string) -> LinuxSocketAddress:
    length := strlen(path)
    buffer := byteBuffer(2 + length + 1)
    encodeField(buffer, 0, LINUX_AF_LOCAL, littleEndianField(2))
    byteCopy(path, 0, buffer, 2, length)
    byteStore(buffer, 2 + length, 0)
    return <
        linuxSocketAddressBuffer: buffer
        linuxSocketAddressLength: 2 + length + 1
    >

@[!pub]
fn linuxInt32Bytes(value: int) -> string:
    buffer := byteBuffer(4)
    encodeField(buffer, 0, value, littleEndianField(4))
    return buffer

@[!pub]
fn linuxSetInt32(buffer: string, value: int):
    encodeField(buffer, 0, value, littleEndianField(4))

@[!pub]
fn linuxInt32At(buffer: string, offset: int) -> int:
    return decodeField(buffer, offset, littleEndianField(4))

@[!pub]
fn linuxPipe2() -> LinuxPipeResult:
    buffer := byteBuffer(8)
    result := syscall3(LINUX_SYSCALL_PIPE2, buffer, LINUX_OPEN_CLOEXEC, 0)
    if result < 0:
        return <linuxPipeReadIdentifier: 0, linuxPipeWriteIdentifier: 0, linuxPipeResult: result>
    return <
        linuxPipeReadIdentifier: linuxInt32At(buffer, 0)
        linuxPipeWriteIdentifier: linuxInt32At(buffer, 4)
        linuxPipeResult: result
    >

@[!pub]
fn linuxWaitStatusValue(buffer: string) -> int:
    return linuxInt32At(buffer, 0)

@[!pub]
fn linuxMonotonicMilliseconds() -> int:
    buffer := byteBuffer(16)
    result := syscall3(LINUX_SYSCALL_CLOCK_GETTIME, LINUX_CLOCK_MONOTONIC, buffer, 0)
    if result < 0:
        return -1
    fields := linuxTimespecFields(buffer)
    return fields.linuxTimespecSeconds * 1000 + fields.linuxTimespecNanoseconds / 1000000

@[!pub]
fn linuxSleepMilliseconds(milliseconds: int) -> int:
    seconds := milliseconds / 1000
    nanoseconds := (milliseconds % 1000) * 1000000
    buffer := linuxTimespecOf(seconds, nanoseconds)
    return syscall4(LINUX_SYSCALL_CLOCK_NANOSLEEP, LINUX_CLOCK_MONOTONIC, 0, buffer, 0)
