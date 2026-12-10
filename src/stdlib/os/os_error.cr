// === os_error.cr ===
// The OS error vocabulary: three propagation domains and the resource kinds they carry.
//
// This module is pure data. It names what can go wrong, not how any platform reports it: native codes never appear
// here, and no function in this file calls a system interface. The adapter layer maps a native status to one of
// these values; the mapping itself lives there, with its own private diagnostics.
//
// Three domains exist because three kinds of operation fail for different reasons, and a caller must be able to
// handle one without handling the others:
//
//   OsError             OS resources and protection: storage, devices, authority, clocks
//   ExecutionError      execution organisation: processes, threads, scheduling, synchronisation
//   CommunicationError  communication endpoints, connections, messages
//
// The domains deliberately share variant *names* (`Unsupported`, `InvalidState`, `InvalidReference`, ...). A name
// is only unique inside its enum, so an error value's identity is (declaration, variant) — never the name alone.
//
// What does not belong here:
//
//   WouldBlock, Pending, Partial, EndOfStream, BufferTooSmall   operation results, not errors (os_result.cr)
//   TimedOut, Cancelled, Interrupted                            operation results or contract-specific outcomes
//   Fault                                                       a separate execution-environment channel
//   native status codes                                         adapter-private diagnostics
//
// An operation's contract decides which domain its failure enters; it is never decided by sorting a native code
// into a table. A disk exhaustion is `ResourceExhausted(Storage)` even when the underlying error was a process
// creation in disguise, because the contract asked for storage.

// What kind of OS resource was requested and could not be granted.
enum ResourceKind:
    | Storage
    | Device

// Which configured or hard limit a request exceeded. These are limits on OS objects, not on execution.
enum LimitKind:
    | Size
    | Count
    | NameLength
    | Depth
    | Rate

// Terminal failure of an OS resource or protection operation.
enum OsError:
    | InvalidArgument
    | OutOfRange
    | InvalidData
    | NotFound
    | AlreadyExists
    | WrongObjectType
    | InvalidReference
    | StaleReference
    | AccessDenied
    | OperationNotPermitted
    | InsufficientAuthority
    | AuthenticationRequired
    | AuthenticationFailed
    | InvalidState
    | Busy
    | Conflict
    | ResourceExhausted(<kind: ResourceKind>)
    | LimitExceeded(<kind: LimitKind>)
    | QuotaExceeded
    | Unavailable
    | Unsupported
    | NotImplemented
    | IoFailure
    | DeviceUnavailable
    | HardwareFailure
    | ReadOnly
    | DataCorrupted
    | InternalFailure
    | UnclassifiedFailure

// What kind of execution resource was requested and could not be granted. Separate from `ResourceKind` because
// "no process slot" is not "no storage": the contract asked for an execution subject, not for space.
enum ExecutionResourceKind:
    | ProcessSlot
    | ThreadSlot
    | ExecutionContext
    | ComputeCapacity

// Execution-side limits. `SyncCount` covers limits of synchronisation objects (a semaphore's maximum count),
// which are neither process nor thread counts.
enum ExecutionLimitKind:
    | ProcessCount
    | ThreadCount
    | Concurrency
    | ComputeBudget
    | SyncCount

// Terminal failure of an execution-organisation operation.
enum ExecutionError:
    | ResourceExhausted(<kind: ExecutionResourceKind>)
    | LimitExceeded(<kind: ExecutionLimitKind>)
    | InvalidReference
    | InsufficientAuthority
    | InvalidProgram
    | Deadlock
    | InvalidState
    | Unsupported
    | UnclassifiedFailure

// What kind of communication resource was requested and could not be granted.
enum CommunicationResourceKind:
    | EndpointSlot
    | ConnectionSlot
    | Buffer
    | QueueEntry

// Terminal failure of a communication operation.
enum CommunicationError:
    | ConnectionRefused
    | ConnectionTimedOut
    | Unreachable
    | Disconnected
    | PeerClosed
    | MessageTooLarge
    | InvalidMessage
    | InvalidArgument
    | InvalidReference
    | InvalidState
    | Conflict
    | ResourceExhausted(<kind: CommunicationResourceKind>)
    | Unsupported
    | UnclassifiedFailure
