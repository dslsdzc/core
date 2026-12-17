// execution.cr: execution-organisation facade.
//
// Execution is separate from the base OS resource facade. It consumes an
// executable opened through Storage and exposes subject lifecycle, worker
// creation, yielding, and synchronization. Platform mechanics live under
// src/os/<platform>/stdlib/execution.cr.

import @os osExecution
import @os osResult
import @platform execution

@[!pub]
fn executionSpawn(program: ExecutionProgram) -> ExecutionHandle:
    return platformExecutionSpawn(program)

@[!pub]
fn executionWait(handle: &mut ExecutionHandle, timeoutMilliseconds: int) -> ExecutionWaitResult:
    return platformExecutionWait(handle, timeoutMilliseconds)

@[!pub]
fn executionTerminate(handle: &mut ExecutionHandle) -> ExecutionTerminationResult:
    return platformExecutionTerminate(handle)

@[!pub]
fn executionCancel(handle: &mut ExecutionHandle) -> ExecutionCancellationResult:
    return platformExecutionCancel(handle)

@[!pub]
fn executionYield() -> ExecutionYieldResult:
    return platformExecutionYield()

@[!pub]
fn executionCreateWorker() -> WorkerHandle:
    return platformExecutionCreateWorker()

@[!pub]
fn executionSynchronize(handle: &SynchronizationHandle, timeoutMilliseconds: int) -> MutexAcquireResult:
    return platformExecutionSynchronize(handle, timeoutMilliseconds)
