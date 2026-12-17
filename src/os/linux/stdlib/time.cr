// === os/linux/stdlib/time.cr ===
// Linux Time adapter.
//
// The generic contract lives in src/stdlib/os/osTime.cr and is exposed through
// src/stdlib/os.cr and src/stdlib/clock.cr. This file is the backend: it knows
// the Linux clock semantics and error meanings; clock IDs, syscall numbers and
// the timespec layout come from `src/os/linux/arch/x86_64/linuxAbi.cr`.
//
// The blocking adapter reports DeadlineReached. Cancelled and Pending are part
// of the contract vocabulary for providers with cancellation/asynchronous
// execution; they are not fabricated here.

import @os osError
import @os osTime
import linuxAbi

fn linuxClockCapability(clockId: int, stable: bool, sleepSupported: bool, setSupported: bool) -> ClockCapability?:
    buffer := alloc(16)
    result := syscall3(LINUX_SYSCALL_CLOCK_GETRES, clockId, buffer, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_CLOCK_ENOSYS || code == LINUX_CLOCK_EINVAL || code == LINUX_CLOCK_EOPNOTSUPP || code == LINUX_CLOCK_EPERM || code == LINUX_CLOCK_EACCES:
            return none
        return Err OsError::Unavailable
    fields := linuxTimespecFields(buffer)
    seconds := fields.linuxTimespecSeconds
    nanoseconds := fields.linuxTimespecNanoseconds
    if seconds < 0 || nanoseconds < 0:
        return Err OsError::InternalFailure
    return <
        resolutionNanoseconds: seconds * 1000000000 + nanoseconds
        minimumNanoseconds: none
        maximumNanoseconds: none
        stable: stable
        sleepSupported: sleepSupported
        setSupported: setSupported
    >

@[!pub]
fn platformQueryClockCapabilities() -> ClockCapabilities:
    monotonicCapability := linuxClockCapability(LINUX_CLOCK_MONOTONIC, true, true, false)
    wallCapability := linuxClockCapability(LINUX_CLOCK_REALTIME, false, true, true)
    return <monotonic: monotonicCapability, wall: wallCapability>

@[!pub]
fn platformMonotonicNow() -> MonotonicTimePoint:
    buffer := alloc(16)
    result := syscall3(LINUX_SYSCALL_CLOCK_GETTIME, LINUX_CLOCK_MONOTONIC, buffer, 0)
    if result < 0:
        return Err OsError::Unavailable
    fields := linuxTimespecFields(buffer)
    seconds := fields.linuxTimespecSeconds
    nanoseconds := fields.linuxTimespecNanoseconds
    if seconds < 0 || nanoseconds < 0:
        return Err OsError::InternalFailure
    return <nanoseconds: seconds * 1000000000 + nanoseconds>

@[!pub]
fn platformWallNow() -> WallTimePoint:
    buffer := alloc(16)
    result := syscall3(LINUX_SYSCALL_CLOCK_GETTIME, LINUX_CLOCK_REALTIME, buffer, 0)
    if result < 0:
        return Err OsError::Unavailable
    fields := linuxTimespecFields(buffer)
    seconds := fields.linuxTimespecSeconds
    nanoseconds := fields.linuxTimespecNanoseconds
    if nanoseconds < 0:
        return Err OsError::InternalFailure
    return <seconds: seconds, nanoseconds: nanoseconds>

@[!pub]
fn platformSleepUntil(deadline: ClockDeadline) -> SleepResult:
    clockId: int, mut = 0
    seconds: int, mut = 0
    nanoseconds: int, mut = 0
    match deadline:
        | ClockDeadline::Monotonic(<point: point>) =>
            if point.nanoseconds < 0:
                return Err OsError::InvalidArgument
            clockId = LINUX_CLOCK_MONOTONIC
            seconds = point.nanoseconds / 1000000000
            nanoseconds = point.nanoseconds % 1000000000
        | ClockDeadline::Wall(<point: point>) =>
            if point.nanoseconds < 0 || point.nanoseconds >= 1000000000:
                return Err OsError::InvalidArgument
            clockId = LINUX_CLOCK_REALTIME
            seconds = point.seconds
            nanoseconds = point.nanoseconds
    buffer := linuxTimespecOf(seconds, nanoseconds)
    result := syscall4(LINUX_SYSCALL_CLOCK_NANOSLEEP, clockId, LINUX_TIMER_ABSTIME, buffer, 0)
    while result == 0 - LINUX_CLOCK_EINTR:
        result = syscall4(LINUX_SYSCALL_CLOCK_NANOSLEEP, clockId, LINUX_TIMER_ABSTIME, buffer, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_CLOCK_EINVAL:
            return Err OsError::InvalidArgument
        if code == LINUX_CLOCK_ENOSYS || code == LINUX_CLOCK_EOPNOTSUPP:
            return Err OsError::Unsupported
        return Err OsError::Unavailable
    return SleepResult::DeadlineReached

@[!pub]
fn platformSetWallClock(time: WallTimePoint) -> WallClockUpdateResult:
    if time.nanoseconds < 0 || time.nanoseconds >= 1000000000:
        return Err OsError::InvalidArgument
    buffer := linuxTimespecOf(time.seconds, time.nanoseconds)
    result := syscall3(LINUX_SYSCALL_CLOCK_SETTIME, LINUX_CLOCK_REALTIME, buffer, 0)
    if result < 0:
        code := 0 - result
        if code == LINUX_CLOCK_EPERM || code == LINUX_CLOCK_EACCES:
            return Err OsError::InsufficientAuthority
        if code == LINUX_CLOCK_EINVAL:
            return Err OsError::InvalidArgument
        if code == LINUX_CLOCK_ENOSYS || code == LINUX_CLOCK_EOPNOTSUPP:
            return Err OsError::Unsupported
        return Err OsError::Unavailable
    return WallClockUpdateResult::Updated
