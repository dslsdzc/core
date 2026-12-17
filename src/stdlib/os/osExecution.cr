// === os/osExecution.cr ===
// Execution contract types.
//
// Execution organises subjects that run programs or workers. It is not a base
// storage resource contract: the executable is opened and authorized through
// Storage/Protection first, and Execution consumes the resulting handle. The
// program specification also carries the argument vector, environment, working
// directory, and the three standard streams that the platform duplicates into
// the new subject.

import @os osProcess
import @os osResult
import @os osStorage

type ExecutionProgram = <
    executionExecutable: FileHandle
    executionArguments: [string]
    executionEnvironment: [EnvironmentEntry]
    executionWorkingDirectory: string
    executionStandardInput: FileHandle
    executionStandardOutput: FileHandle
    executionStandardError: FileHandle
>

// An execution subject. `executionCompleted` and `executionStatus` cache the
// wait result so a completed subject is not reaped twice. The fields are
// contract-private; callers obtain the handle from spawn.
type ExecutionHandle = <
    executionIdentifier: int
    executionCompleted: bool
    executionStatus: ExitStatus?
>

// A worker supplied by an execution backend. The handle is opaque.
type WorkerHandle = <
    executionWorkerIdentifier: int
>

// A synchronization object supplied by an execution backend. Acquiring it uses
// the shared MutexAcquireResult vocabulary.
type SynchronizationHandle = <
    executionSynchronizationIdentifier: int
>

// Waiting on an execution subject. A negative timeout waits indefinitely, zero
// polls once, and a positive timeout is in milliseconds. TimedOut and Pending
// are normal results, not failures.
enum ExecutionWaitResult:
    | Exited(<status: ExitStatus>)
    | TimedOut
    | Abandoned
    | Pending

enum ExecutionTerminationResult:
    | TerminationRequested
    | AlreadyExited

enum ExecutionCancellationResult:
    | CancellationRequested
    | AlreadyCompleted

enum ExecutionYieldResult:
    | Yielded
