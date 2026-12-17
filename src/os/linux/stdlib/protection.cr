// === os/linux/stdlib/protection.cr ===
// Linux Protection adapter.
//
// The adapter maps the contract's primary/secondary identity slots to Linux
// uid/gid and checks POSIX owner/group/other mode bits for a concrete subject
// and resource. Owner changes and mode changes go through chown/chmod and are
// still subject to kernel authority. Supplementary groups participate in the
// group-permission check; ACLs and Linux capabilities are platform extensions
// above this base check.

import @os osProtection
import @os osError
import linuxAbi
import fmt

fn linuxProtectionReadError(code: int) -> OsError:
    return match code:
        | LINUX_PROTECTION_ENOENT => OsError::InvalidReference
        | LINUX_PROTECTION_EPERM => OsError::AccessDenied
        | LINUX_PROTECTION_EACCES => OsError::AccessDenied
        | LINUX_PROTECTION_EINVAL => OsError::InvalidData
        | LINUX_PROTECTION_ELOOP => OsError::InvalidData
        | _ => OsError::Unavailable

fn linuxProtectionSetError(code: int) -> OsError:
    return match code:
        | LINUX_PROTECTION_EPERM => OsError::InsufficientAuthority
        | LINUX_PROTECTION_ENOENT => OsError::InvalidReference
        | LINUX_PROTECTION_EACCES => OsError::AccessDenied
        | LINUX_PROTECTION_EINVAL => OsError::InvalidArgument
        | LINUX_PROTECTION_ENOSYS => OsError::Unsupported
        | LINUX_PROTECTION_EOPNOTSUPP => OsError::Unsupported
        | _ => OsError::Unavailable

fn linuxProtectionDescriptorOf(resource: ProtectionResource) -> ProtectionDescriptor:
    info := linuxStatPath(resource.resourcePath)
    if info.linuxStatResult < 0:
        return Err linuxProtectionReadError(0 - info.linuxStatResult)
    return <
        protectionPrimaryId: info.linuxStatUid
        protectionSecondaryId: info.linuxStatGid
        protectionAccess: info.linuxStatMode % 4096
    >

// The permission argument is the POSIX bit value: 4 read, 2 write, 1 execute.
fn linuxProtectionPermissionAllows(subject: ProtectionSubject, descriptor: ProtectionDescriptor, permission: int) -> bool:
    if subject.subjectPrimaryId == 0:
        if permission == 1:
            ownerBits := (descriptor.protectionAccess / 64) % 8
            groupBits := (descriptor.protectionAccess / 8) % 8
            otherBits := descriptor.protectionAccess % 8
            return ownerBits % 2 == 1 || groupBits % 2 == 1 || otherBits % 2 == 1
        return true
    bits: int, mut = 0
    if subject.subjectPrimaryId == descriptor.protectionPrimaryId:
        bits = (descriptor.protectionAccess / 64) % 8
    else if subject.subjectSecondaryId == descriptor.protectionSecondaryId || linuxProtectionGroupInList(subject.subjectSupplementaryIds, descriptor.protectionSecondaryId):
        bits = (descriptor.protectionAccess / 8) % 8
    else:
        bits = descriptor.protectionAccess % 8
    return (bits / permission) % 2 == 1

fn linuxProtectionGroupInList(groups: [int], id: int) -> bool:
    for candidate in groups:
        if candidate == id:
            return true
    return false

fn linuxProtectionParentPath(path: string) -> string?:
    length := strlen(path)
    if length == 0:
        return none
    index: int, mut = length - 1
    while index >= 0 && textByte(path, index) != 47:
        index -= 1
    if index < 0:
        return "."
    if index == 0:
        return "/"
    return substr(path, 0, index)

@[!pub]
fn platformProtectionCurrentSubject() -> ProtectionSubject:
    user := syscall3(LINUX_SYSCALL_GETEUID, 0, 0, 0)
    group := syscall3(LINUX_SYSCALL_GETEGID, 0, 0, 0)
    return <
        subjectPrimaryId: user
        subjectSecondaryId: group
        subjectSupplementaryIds: linuxSupplementaryGroupIds()
        subjectAuthority: none
    >

@[!pub]
fn platformProtectionCheckAuthority(subject: ProtectionSubject, resource: ProtectionResource, operation: ProtectionOperation) -> AuthorityCheckResult:
    descriptor := linuxProtectionDescriptorOf(resource)
    return match operation:
        | ProtectionOperation::Read =>
            if linuxProtectionPermissionAllows(subject, descriptor, 4):
                return AuthorityCheckResult::Allowed
            AuthorityCheckResult::Denied
        | ProtectionOperation::Write =>
            if linuxProtectionPermissionAllows(subject, descriptor, 2):
                return AuthorityCheckResult::Allowed
            AuthorityCheckResult::Denied
        | ProtectionOperation::Execute =>
            if linuxProtectionPermissionAllows(subject, descriptor, 1):
                return AuthorityCheckResult::Allowed
            AuthorityCheckResult::Denied
        | ProtectionOperation::Delete =>
            parentPath := linuxProtectionParentPath(resource.resourcePath)
            parent := match parentPath:
                | none => return Err OsError::InvalidArgument
                | found => found
            parentResource: ProtectionResource = <resourcePath: parent>
            parentDescriptor := linuxProtectionDescriptorOf(parentResource)
            if linuxProtectionPermissionAllows(subject, parentDescriptor, 2) && linuxProtectionPermissionAllows(subject, parentDescriptor, 1):
                return AuthorityCheckResult::Allowed
            AuthorityCheckResult::Denied
        | ProtectionOperation::ChangeProtection =>
            if subject.subjectPrimaryId == 0 || subject.subjectPrimaryId == descriptor.protectionPrimaryId:
                return AuthorityCheckResult::Allowed
            AuthorityCheckResult::Denied

@[!pub]
fn platformProtectionInspect(resource: ProtectionResource) -> ProtectionDescriptor:
    return linuxProtectionDescriptorOf(resource)

@[!pub]
fn platformProtectionSet(resource: ProtectionResource, descriptor: ProtectionDescriptor) -> ProtectionUpdateResult:
    chownResult := syscall3(LINUX_SYSCALL_CHOWN, resource.resourcePath, descriptor.protectionPrimaryId, descriptor.protectionSecondaryId)
    if chownResult < 0:
        return Err linuxProtectionSetError(0 - chownResult)
    chmodResult := syscall3(LINUX_SYSCALL_CHMOD, resource.resourcePath, descriptor.protectionAccess, 0)
    if chmodResult < 0:
        return Err linuxProtectionSetError(0 - chmodResult)
    return ProtectionUpdateResult::Updated
