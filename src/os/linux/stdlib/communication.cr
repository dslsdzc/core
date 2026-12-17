// === os/linux/stdlib/communication.cr ===
// Linux Communication adapter.
//
// Endpoints are local sockets. Byte-stream endpoints use SOCK_STREAM; message
// endpoints use SOCK_SEQPACKET so boundaries survive listen/accept and every
// send is one record. The adapter owns only the Linux mapping; address-family
// and operation-result vocabulary stay in src/stdlib/os/osCommunication.cr.
//
// Linux reports a non-blocking connect in progress as EINPROGRESS. That is a
// normal pending state, not ConnectionRefused. The adapter's endpoint handle is
// the pending connection; a later connect call reports Connected once the
// kernel has completed it.

import @os osCommunication
import @os osError
import @os osStorage
import linuxAbi
import fmt

fn linuxCommunicationFamilyMatches(left: CommunicationFamily, right: CommunicationFamily) -> bool:
    return match left:
        | CommunicationFamily::Local =>
            match right:
                | CommunicationFamily::Local => true

fn linuxCommunicationIsMessageMode(handle: &EndpointHandle) -> bool:
    return match handle.communicationMode:
        | CommunicationMode::Message => true
        | CommunicationMode::ByteStream => false

fn linuxCommunicationError(code: int, messageMode: bool) -> CommunicationError:
    if code == LINUX_EMSGSIZE:
        if messageMode:
            return CommunicationError::MessageTooLarge
        return CommunicationError::InvalidArgument
    // The communication vocabulary has no authority-denied variant. Permission
    // failures stay unclassified instead of borrowing an OsError variant.
    return match code:
        | LINUX_ECONNREFUSED => CommunicationError::ConnectionRefused
        | LINUX_ETIMEDOUT => CommunicationError::ConnectionTimedOut
        | LINUX_ENETDOWN => CommunicationError::Unreachable
        | LINUX_ENETUNREACH => CommunicationError::Unreachable
        | LINUX_EHOSTUNREACH => CommunicationError::Unreachable
        | LINUX_ECONNRESET => CommunicationError::Disconnected
        | LINUX_ECONNABORTED => CommunicationError::Disconnected
        | LINUX_ENETRESET => CommunicationError::Disconnected
        | LINUX_EPIPE => CommunicationError::Disconnected
        | LINUX_EMSGSIZE => CommunicationError::MessageTooLarge
        | LINUX_EINVAL => CommunicationError::InvalidArgument
        | LINUX_EFAULT => CommunicationError::InvalidArgument
        | LINUX_ENOENT => CommunicationError::InvalidArgument
        | LINUX_ENOTDIR => CommunicationError::InvalidArgument
        | LINUX_ENAMETOOLONG => CommunicationError::InvalidArgument
        | LINUX_ELOOP => CommunicationError::InvalidArgument
        | LINUX_EROFS => CommunicationError::InvalidArgument
        | LINUX_EISDIR => CommunicationError::InvalidArgument
        | LINUX_EADDRNOTAVAIL => CommunicationError::InvalidArgument
        | LINUX_EADDRINUSE => CommunicationError::Conflict
        | LINUX_EEXIST => CommunicationError::Conflict
        | LINUX_EBADF => CommunicationError::InvalidReference
        | LINUX_ENOTSOCK => CommunicationError::InvalidReference
        | LINUX_ENOTCONN => CommunicationError::InvalidState
        | LINUX_EISCONN => CommunicationError::InvalidState
        | LINUX_EALREADY => CommunicationError::InvalidState
        | LINUX_EDESTADDRREQ => CommunicationError::InvalidState
        | LINUX_EAFNOSUPPORT => CommunicationError::Unsupported
        | LINUX_EPROTOTYPE => CommunicationError::Unsupported
        | LINUX_ENOPROTOOPT => CommunicationError::Unsupported
        | LINUX_EPROTONOSUPPORT => CommunicationError::Unsupported
        | LINUX_ESOCKTNOSUPPORT => CommunicationError::Unsupported
        | LINUX_EOPNOTSUPP => CommunicationError::Unsupported
        | LINUX_ENOSYS => CommunicationError::Unsupported
        | LINUX_EMFILE => CommunicationError::ResourceExhausted(<kind: CommunicationResourceKind::EndpointSlot>)
        | LINUX_ENFILE => CommunicationError::ResourceExhausted(<kind: CommunicationResourceKind::EndpointSlot>)
        | LINUX_ENOMEM => CommunicationError::ResourceExhausted(<kind: CommunicationResourceKind::Buffer>)
        | LINUX_ENOBUFS => CommunicationError::ResourceExhausted(<kind: CommunicationResourceKind::Buffer>)
        | LINUX_EPERM => CommunicationError::UnclassifiedFailure
        | LINUX_EACCES => CommunicationError::UnclassifiedFailure
        | _ => CommunicationError::UnclassifiedFailure

fn linuxCommunicationSetBuffer(identifier: int, option: int, value: int) -> int:
    data := linuxInt32Bytes(value)
    return syscall6(LINUX_SYSCALL_SETSOCKOPT, identifier, LINUX_SOL_SOCKET, option, data, 4, 0)

@[!pub]
fn platformCommunicationCreateEndpoint(options: CommunicationEndpointOptions) -> EndpointHandle:
    if options.communicationBudget.communicationSendBufferBytes < 0:
        return Err CommunicationError::InvalidArgument
    if options.communicationBudget.communicationReceiveBufferBytes < 0:
        return Err CommunicationError::InvalidArgument
    familyCode := match options.communicationFamily:
        | CommunicationFamily::Local => LINUX_AF_LOCAL
    typeCode := match options.communicationMode:
        | CommunicationMode::ByteStream => LINUX_SOCK_STREAM
        | CommunicationMode::Message => LINUX_SOCK_SEQPACKET
    flags: int, mut = LINUX_SOCK_CLOEXEC
    if options.communicationNonBlocking:
        flags += LINUX_SOCK_NONBLOCK
    messageMode := match options.communicationMode:
        | CommunicationMode::Message => true
        | CommunicationMode::ByteStream => false
    identifier := syscall3(LINUX_SYSCALL_SOCKET, familyCode, typeCode + flags, 0)
    if identifier < 0:
        return Err linuxCommunicationError(0 - identifier, messageMode)
    if options.communicationBudget.communicationSendBufferBytes > 0:
        sendApplied := linuxCommunicationSetBuffer(identifier, LINUX_SO_SNDBUF, options.communicationBudget.communicationSendBufferBytes)
        if sendApplied < 0:
            syscall3(LINUX_SYSCALL_CLOSE, identifier, 0, 0)
            return Err linuxCommunicationError(0 - sendApplied, messageMode)
    if options.communicationBudget.communicationReceiveBufferBytes > 0:
        receiveApplied := linuxCommunicationSetBuffer(identifier, LINUX_SO_RCVBUF, options.communicationBudget.communicationReceiveBufferBytes)
        if receiveApplied < 0:
            syscall3(LINUX_SYSCALL_CLOSE, identifier, 0, 0)
            return Err linuxCommunicationError(0 - receiveApplied, messageMode)
    return <
        communicationIdentifier: identifier
        communicationAddressFamily: options.communicationFamily
        communicationMode: options.communicationMode
        communicationNonBlocking: options.communicationNonBlocking
        communicationBoundAddress: ""
        communicationListening: false
        communicationConnected: false
    >

@[!pub]
fn platformCommunicationBindEndpoint(endpoint: &mut EndpointHandle, address: CommunicationAddress) -> BindResult:
    if endpoint.communicationListening || endpoint.communicationConnected:
        return Err CommunicationError::InvalidState
    if linuxCommunicationFamilyMatches(endpoint.communicationAddressFamily, address.communicationAddressFamily) == false:
        return Err CommunicationError::Unsupported
    pathLength := strlen(address.communicationAddressText)
    if pathLength == 0 || pathLength > LINUX_LOCAL_PATH_MAX:
        return Err CommunicationError::InvalidArgument
    sockaddr := linuxLocalSocketAddress(address.communicationAddressText)
    result: int, mut = syscall3(LINUX_SYSCALL_BIND, endpoint.communicationIdentifier, sockaddr.linuxSocketAddressBuffer, sockaddr.linuxSocketAddressLength)
    while result == 0 - LINUX_EINTR:
        result = syscall3(LINUX_SYSCALL_BIND, endpoint.communicationIdentifier, sockaddr.linuxSocketAddressBuffer, sockaddr.linuxSocketAddressLength)
    if result < 0:
        return Err linuxCommunicationError(0 - result, false)
    endpoint.communicationBoundAddress = address.communicationAddressText
    return BindResult::Bound

@[!pub]
fn platformCommunicationListenEndpoint(endpoint: &mut EndpointHandle, backlog: int) -> ListenResult:
    if backlog < 0:
        return Err CommunicationError::InvalidArgument
    if endpoint.communicationListening || endpoint.communicationConnected:
        return Err CommunicationError::InvalidState
    if endpoint.communicationBoundAddress == "":
        return Err CommunicationError::InvalidState
    result: int, mut = syscall3(LINUX_SYSCALL_LISTEN, endpoint.communicationIdentifier, backlog, 0)
    while result == 0 - LINUX_EINTR:
        result = syscall3(LINUX_SYSCALL_LISTEN, endpoint.communicationIdentifier, backlog, 0)
    if result < 0:
        return Err linuxCommunicationError(0 - result, false)
    endpoint.communicationListening = true
    return ListenResult::Listening

@[!pub]
fn platformCommunicationConnectEndpoint(endpoint: &mut EndpointHandle, address: CommunicationAddress) -> ConnectResult:
    if endpoint.communicationListening:
        return Err CommunicationError::InvalidState
    if endpoint.communicationConnected:
        return ConnectResult::Connected
    if linuxCommunicationFamilyMatches(endpoint.communicationAddressFamily, address.communicationAddressFamily) == false:
        return Err CommunicationError::Unsupported
    pathLength := strlen(address.communicationAddressText)
    if pathLength == 0 || pathLength > LINUX_LOCAL_PATH_MAX:
        return Err CommunicationError::InvalidArgument
    sockaddr := linuxLocalSocketAddress(address.communicationAddressText)
    result: int, mut = syscall3(LINUX_SYSCALL_CONNECT, endpoint.communicationIdentifier, sockaddr.linuxSocketAddressBuffer, sockaddr.linuxSocketAddressLength)
    while result == 0 - LINUX_EINTR:
        result = syscall3(LINUX_SYSCALL_CONNECT, endpoint.communicationIdentifier, sockaddr.linuxSocketAddressBuffer, sockaddr.linuxSocketAddressLength)
    if result == 0:
        endpoint.communicationConnected = true
        return ConnectResult::Connected
    code := 0 - result
    if code == LINUX_EINPROGRESS || code == LINUX_EALREADY:
        return ConnectResult::Pending
    if code == LINUX_EISCONN:
        endpoint.communicationConnected = true
        return ConnectResult::Connected
    if code == LINUX_EAGAIN:
        return ConnectResult::WouldBlock
    return Err linuxCommunicationError(code, linuxCommunicationIsMessageMode(endpoint))

@[!pub]
fn platformCommunicationAcceptEndpoint(endpoint: &EndpointHandle) -> AcceptResult:
    if endpoint.communicationListening == false:
        return Err CommunicationError::InvalidState
    flags: int, mut = LINUX_SOCK_CLOEXEC
    if endpoint.communicationNonBlocking:
        flags += LINUX_SOCK_NONBLOCK
    result: int, mut = syscall4(LINUX_SYSCALL_ACCEPT4, endpoint.communicationIdentifier, 0, 0, flags)
    while result == 0 - LINUX_EINTR:
        result = syscall4(LINUX_SYSCALL_ACCEPT4, endpoint.communicationIdentifier, 0, 0, flags)
    if result < 0:
        code := 0 - result
        if code == LINUX_EAGAIN:
            return AcceptResult::WouldBlock
        if code == LINUX_ECONNABORTED:
            return Err CommunicationError::Disconnected
        return Err linuxCommunicationError(code, linuxCommunicationIsMessageMode(endpoint))
    acceptedEndpoint: EndpointHandle = <
        communicationIdentifier: result
        communicationAddressFamily: endpoint.communicationAddressFamily
        communicationMode: endpoint.communicationMode
        communicationNonBlocking: endpoint.communicationNonBlocking
        communicationBoundAddress: ""
        communicationListening: false
        communicationConnected: true
    >
    return AcceptResult::Accepted(<endpoint: acceptedEndpoint>)

@[!pub]
fn platformCommunicationSendBytes(endpoint: &EndpointHandle, bytes: string) -> SendBytesResult:
    if endpoint.communicationConnected == false:
        return Err CommunicationError::InvalidState
    if linuxCommunicationIsMessageMode(endpoint):
        return Err CommunicationError::InvalidState
    length := strlen(bytes)
    result: int, mut = syscall6(LINUX_SYSCALL_SENDTO, endpoint.communicationIdentifier, bytes, length, LINUX_MSG_NOSIGNAL, 0, 0)
    while result == 0 - LINUX_EINTR:
        result = syscall6(LINUX_SYSCALL_SENDTO, endpoint.communicationIdentifier, bytes, length, LINUX_MSG_NOSIGNAL, 0, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_EAGAIN:
            return SendBytesResult::WouldBlock
        return Err linuxCommunicationError(code, false)
    if result < length:
        return SendBytesResult::Partial(<count: result>)
    return SendBytesResult::Sent(<count: result>)

@[!pub]
fn platformCommunicationSendMessage(endpoint: &EndpointHandle, message: string) -> SendMessageResult:
    if endpoint.communicationConnected == false:
        return Err CommunicationError::InvalidState
    if linuxCommunicationIsMessageMode(endpoint) == false:
        return Err CommunicationError::InvalidState
    length := strlen(message)
    if length == 0:
        return Err CommunicationError::InvalidMessage
    result: int, mut = syscall6(LINUX_SYSCALL_SENDTO, endpoint.communicationIdentifier, message, length, LINUX_MSG_NOSIGNAL, 0, 0)
    while result == 0 - LINUX_EINTR:
        result = syscall6(LINUX_SYSCALL_SENDTO, endpoint.communicationIdentifier, message, length, LINUX_MSG_NOSIGNAL, 0, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_EAGAIN:
            return SendMessageResult::WouldBlock
        return Err linuxCommunicationError(code, true)
    if result != length:
        return Err CommunicationError::InvalidMessage
    return SendMessageResult::Sent

@[!pub]
fn platformCommunicationReceiveBytes(endpoint: &EndpointHandle, capacity: int) -> ReceiveBytesResult:
    if endpoint.communicationConnected == false:
        return Err CommunicationError::InvalidState
    if linuxCommunicationIsMessageMode(endpoint):
        return Err CommunicationError::InvalidState
    if capacity <= 0:
        return Err CommunicationError::InvalidArgument
    buffer := alloc(capacity + 1)
    result: int, mut = syscall6(LINUX_SYSCALL_RECVFROM, endpoint.communicationIdentifier, buffer, capacity, 0, 0, 0)
    while result == 0 - LINUX_EINTR:
        result = syscall6(LINUX_SYSCALL_RECVFROM, endpoint.communicationIdentifier, buffer, capacity, 0, 0, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_EAGAIN:
            return ReceiveBytesResult::WouldBlock
        return Err linuxCommunicationError(code, false)
    if result == 0:
        return ReceiveBytesResult::EndOfStream
    return ReceiveBytesResult::Data(<bytes: substr(buffer, 0, result)>)

@[!pub]
fn platformCommunicationReceiveMessage(endpoint: &EndpointHandle, capacity: int) -> ReceiveMessageResult:
    if endpoint.communicationConnected == false:
        return Err CommunicationError::InvalidState
    if linuxCommunicationIsMessageMode(endpoint) == false:
        return Err CommunicationError::InvalidState
    if capacity <= 0:
        return Err CommunicationError::InvalidArgument
    buffer := alloc(capacity + 1)
    result: int, mut = syscall6(LINUX_SYSCALL_RECVFROM, endpoint.communicationIdentifier, buffer, capacity, LINUX_MSG_TRUNC, 0, 0)
    while result == 0 - LINUX_EINTR:
        result = syscall6(LINUX_SYSCALL_RECVFROM, endpoint.communicationIdentifier, buffer, capacity, LINUX_MSG_TRUNC, 0, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_EAGAIN:
            return ReceiveMessageResult::WouldBlock
        return Err linuxCommunicationError(code, true)
    if result == 0:
        return ReceiveMessageResult::PeerClosed
    if result > capacity:
        return Err CommunicationError::MessageTooLarge
    return ReceiveMessageResult::Message(<bytes: substr(buffer, 0, result)>)

@[!pub]
fn platformCommunicationShutdownEndpoint(endpoint: &EndpointHandle, mode: CommunicationShutdownMode) -> CommunicationShutdownResult:
    if endpoint.communicationConnected == false:
        return Err CommunicationError::InvalidState
    how := match mode:
        | CommunicationShutdownMode::Read => LINUX_SHUTDOWN_READ
        | CommunicationShutdownMode::Write => LINUX_SHUTDOWN_WRITE
        | CommunicationShutdownMode::Both => LINUX_SHUTDOWN_BOTH
    result: int, mut = syscall3(LINUX_SYSCALL_SHUTDOWN, endpoint.communicationIdentifier, how, 0)
    while result == 0 - LINUX_EINTR:
        result = syscall3(LINUX_SYSCALL_SHUTDOWN, endpoint.communicationIdentifier, how, 0)
    if result < 0:
        return Err linuxCommunicationError(0 - result, linuxCommunicationIsMessageMode(endpoint))
    return CommunicationShutdownResult::Shutdown

@[!pub]
fn platformCommunicationCloseEndpoint(endpoint: &EndpointHandle) -> CloseResult:
    result := syscall3(LINUX_SYSCALL_CLOSE, endpoint.communicationIdentifier, 0, 0)
    if result < 0:
        return Err linuxCommunicationError(0 - result, linuxCommunicationIsMessageMode(endpoint))
    if endpoint.communicationBoundAddress != "":
        syscall3(LINUX_SYSCALL_UNLINK, endpoint.communicationBoundAddress, 0, 0)
    return CloseResult::Closed
