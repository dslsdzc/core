// === os/linux/stdlib/device.cr ===
// Linux Device adapter.
//
// Device discovery walks /dev and keeps character and block device nodes. The
// operations reuse the storage adapter for the descriptor-level work; the
// device-specific part is the raw ioctl path, device-kind classification, and
// the capability set. Per-control-code structures remain above this primitive.
//
// Reset has no generic Linux operation; it is reported as an unsupported
// capability. Flush is advertised only for block devices, where a generic
// fsync has a meaningful target.

import @os osDevice
import @os osError
import @os osResult
import @os osStorage
import @platform storage
import linuxAbi
import fmt

fn linuxDeviceOpenError(problem: OsError) -> OsError:
    return match problem:
        | OsError::NotFound => OsError::DeviceUnavailable
        | OsError::WrongObjectType => OsError::DeviceUnavailable
        | _ => problem

fn linuxDeviceIoError(problem: OsError) -> OsError:
    return match problem:
        | OsError::OutOfRange => OsError::InvalidArgument
        | _ => problem

fn linuxDeviceControlError(code: int) -> OsError:
    return match code:
        | LINUX_DEVICE_EPERM => OsError::AccessDenied
        | LINUX_DEVICE_ENXIO => OsError::DeviceUnavailable
        | LINUX_DEVICE_EACCES => OsError::AccessDenied
        | LINUX_DEVICE_EFAULT => OsError::InvalidArgument
        | LINUX_DEVICE_ENODEV => OsError::DeviceUnavailable
        | LINUX_DEVICE_EINVAL => OsError::InvalidArgument
        | LINUX_DEVICE_ENOTTY => OsError::Unsupported
        | LINUX_DEVICE_ENOSYS => OsError::Unsupported
        | LINUX_DEVICE_EOPNOTSUPP => OsError::Unsupported
        | _ => OsError::UnclassifiedFailure

fn linuxDeviceNodeKind(path: string) -> DeviceKind?:
    info := linuxStatPath(path)
    if info.linuxStatResult < 0:
        return none
    kind := linuxFileKindOfMode(info.linuxStatMode)
    if kind == LINUX_FILE_KIND_CHARACTER:
        return DeviceKind::Character
    if kind == LINUX_FILE_KIND_BLOCK:
        return DeviceKind::Block
    return none

@[!pub]
fn platformDeviceDiscover() -> DeviceSet:
    iterator: DirectoryIterator, mut = platformOpenDirectory("/dev", defaultFileOpenOptions())
    devices: [Device], mut = []
    reading: bool, mut = true
    while reading:
        match platformEnumerate(&mut iterator):
            | DirEntryResult::Item(<entry: entry>) =>
                path := "/dev/" + entry.name
                kind := linuxDeviceNodeKind(path)
                match kind:
                    | none => next
                    | found =>
                        devices = [...devices, <identity: <deviceName: entry.name>, location: <devicePath: path>, kind: found>]
            | DirEntryResult::EndOfIteration =>
                reading = false
    closed := platformCloseDirectory(&mut iterator)
    return <devices: devices>

@[!pub]
fn platformDeviceOpen(device: Device, access: FileAccess) -> DeviceHandle:
    handle := platformOpenExisting(device.location.devicePath, access, defaultFileOpenOptions())
    catch:
        | problem => return Err linuxDeviceOpenError(problem)
    return <identifier: handle.identifier, access: access, kind: device.kind>

@[!pub]
fn platformDeviceQueryCapabilities(handle: &DeviceHandle) -> DeviceCapabilitySet:
    canRead := match handle.access:
        | FileAccess::WriteOnly => false
        | _ => true
    canWrite := match handle.access:
        | FileAccess::ReadOnly => false
        | _ => true
    canFlush := match handle.kind:
        | DeviceKind::Block => true
        | _ => false
    return <
        canRead: canRead
        canWrite: canWrite
        canControl: true
        canReset: false
        canFlush: canFlush
    >

@[!pub]
fn platformDeviceRead(handle: &DeviceHandle, buffer: string, capacity: int) -> DeviceTransferResult:
    if capacity < 0:
        return Err OsError::InvalidArgument
    if capacity == 0:
        return DeviceTransferResult::Transferred(<count: 0>)
    fileHandle: FileHandle = <identifier: handle.identifier>
    result := platformReadSome(&fileHandle, capacity)
    catch:
        | problem => return Err linuxDeviceIoError(problem)
    match result:
        | BlockingReadSomeResult::Data(<bytes: data>) =>
            count := strlen(data)
            if count > capacity:
                count = capacity
            copied: int, mut = 0
            while copied < count:
                putTextByte(buffer, copied, textByte(data, copied))
                copied += 1
            return DeviceTransferResult::Transferred(<count: count>)
        | BlockingReadSomeResult::EndOfStream =>
            return DeviceTransferResult::Transferred(<count: 0>)

@[!pub]
fn platformDeviceWrite(handle: &DeviceHandle, bytes: string) -> DeviceTransferResult:
    fileHandle: FileHandle = <identifier: handle.identifier>
    result := platformWriteSome(&fileHandle, bytes)
    catch:
        | problem => return Err linuxDeviceIoError(problem)
    return match result:
        | WriteSomeResult::Written(<count: count>) => DeviceTransferResult::Transferred(<count: count>)
        | WriteSomeResult::WouldBlock => DeviceTransferResult::WouldBlock
        | WriteSomeResult::Pending(<token: token>) => DeviceTransferResult::Pending(<token: token>)

@[!pub]
fn platformDeviceControl(handle: &DeviceHandle, code: int, input: string, outputCapacity: int) -> DeviceControlResult:
    if outputCapacity < 0:
        return Err OsError::InvalidArgument
    result := linuxIoctl(handle.identifier, code, input, outputCapacity)
    if result.linuxIoctlResult < 0:
        return Err linuxDeviceControlError(0 - result.linuxIoctlResult)
    return DeviceControlResult::Completed(<output: result.linuxIoctlOutput>)

@[!pub]
fn platformDeviceReset(handle: &DeviceHandle) -> DeviceResetResult:
    return Err OsError::Unsupported

@[!pub]
fn platformDeviceFlush(handle: &DeviceHandle) -> FlushResult:
    if handle.kind != DeviceKind::Block:
        return Err OsError::Unsupported
    fileHandle: FileHandle = <identifier: handle.identifier>
    return platformFlush(&fileHandle)

@[!pub]
fn platformDeviceClose(handle: &DeviceHandle) -> CloseResult:
    fileHandle: FileHandle = <identifier: handle.identifier>
    return platformClose(&fileHandle)
