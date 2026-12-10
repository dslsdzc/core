// === os_result.cr ===
// Normal operation results: the `Ok` side of an operation whose completion is not simply "done".
//
// An error is a terminal failure and travels through `Err` with its domain's error type. A *result* is a normal
// completion that is not the whole answer: the stream ended, the buffer could not hold the reply, nothing was
// ready yet. Mixing the two is what makes platform APIs leak into language semantics, so they are separate types
// here and this module contains no errors at all.
//
// Each result type belongs to one operation family. `WouldBlock` appears only where a non-blocking contract
// allows it; `Pending` only where an asynchronous submission was started. A blocking read cannot be `WouldBlock`,
// and `EndOfStream` is not a failure.
//
// Results that carry a resource handle are not declared here: the handle's shape belongs to the Storage contract
// and lives in `os_storage.cr` with the rest of the storage objects. This module keeps the results that are the
// same for every stream, whatever resource carries it.

// A token for an operation that was submitted and has not completed. It is an opaque identifier issued by the
// execution environment; this module only carries it.
type OperationToken = <
    identifier: int
>

// A blocking read of whatever is available.
enum BlockingReadSomeResult:
    | Data(<bytes: string>)
    | EndOfStream

// A non-blocking read of whatever is available. `WouldBlock` means "no progress right now", not "failed".
enum NonBlockingReadSomeResult:
    | Data(<bytes: string>)
    | EndOfStream
    | WouldBlock

// A blocking read of an exact amount. A short read that reaches the end carries the bytes it did read; there is no
// `Partial` here, because with no more data available the honest answer is that the stream ended.
enum BlockingReadExactResult:
    | Complete(<bytes: string>)
    | EndOfStream(<bytes: string>)

// A non-blocking read of an exact amount. `Partial` means "less than the target, and the stream has not ended".
enum NonBlockingReadExactResult:
    | Complete(<bytes: string>)
    | Partial(<bytes: string, target: int>)
    | EndOfStream(<bytes: string>)
    | WouldBlock

// A write of some bytes: the contract reports the count actually written.
enum WriteSomeResult:
    | Written(<count: int>)
    | WouldBlock
    | Pending(<token: OperationToken>)

// A write of all bytes: either every byte was written, or a prefix was and writing may continue.
enum WriteAllResult:
    | Complete
    | Partial(<count: int>)

// A wait on an execution subject.
enum WaitResult:
    | Completed(<status: int>)
    | TimedOut
    | Interrupted

// Acquiring a mutex. `AcquiredAbandoned` means the lock was acquired while its previous owner had died; the object
// may be in an inconsistent state, which is why it is distinguishable from a plain acquisition.
enum MutexAcquireResult:
    | Acquired
    | AcquiredAbandoned
    | TimedOut
    | WouldBlock

// How a program ended.
//
// The language says whether a program succeeded; it does not say which number a platform reports for it. `0` and `1` are a
// process convention — some platforms carry more distinctions — so the numeric form is produced at the platform boundary,
// not here and not in a program's own code.
enum ExitStatus:
    | Success
    | Failure
