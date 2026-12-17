// === os/osTime.cr ===
// Time contract types.
//
// Time is an optional OS capability, but its contract is platform-independent.
// A missing clock is expressed by the absence of a capability, never by a
// fabricated time or by silently reading a different clock.

// What a clock service declares about itself. The range is absent when the
// platform does not publish one; an absent range is not a zero range.
type ClockCapability = <
    resolutionNanoseconds: int
    minimumNanoseconds: int?
    maximumNanoseconds: int?
    stable: bool
    sleepSupported: bool
    setSupported: bool
>

type ClockCapabilities = <
    monotonic: ClockCapability?
    wall: ClockCapability?
>

// A point on the monotonic clock. Only differences between two points from the
// same clock domain are meaningful; the origin is not a wall-clock date.
type MonotonicTimePoint = <
    nanoseconds: int
>

// A real-world date/time. It may jump when the wall clock is adjusted, so it is
// not a valid basis for measuring elapsed time.
type WallTimePoint = <
    seconds: int
    nanoseconds: int
>

enum ClockDeadline:
    | Monotonic(<point: MonotonicTimePoint>)
    | Wall(<point: WallTimePoint>)

// sleepUntil normally completes with DeadlineReached. Cancelled and Pending
// are part of the contract for providers with cancellation/asynchronous
// execution support.
enum SleepResult:
    | DeadlineReached
    | Cancelled
    | Pending

enum WallClockUpdateResult:
    | Updated
