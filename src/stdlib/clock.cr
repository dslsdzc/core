// === clock.cr ===
// Generic clock surface.
//
// The platform-neutral Time contract lives in src/stdlib/os/osTime.cr and the
// Linux adapter in src/os/linux/stdlib/time.cr. This module exposes the
// user-facing names decided for the clock service: monotonic and wall reads are
// separate operations, and each one has its own capability query.
//
// Monotonic time never falls back to wall time; a missing capability is reported
// as none, not as a fabricated value.

import @std os
import @os osTime

@[!pub]
fn monotonic() -> MonotonicTimePoint:
    return monotonicNow()

@[!pub]
fn wall() -> WallTimePoint:
    return wallNow()

@[!pub]
fn monotonicCapability() -> ClockCapability?:
    return monotonicClockCapability()

@[!pub]
fn wallCapability() -> ClockCapability?:
    return wallClockCapability()
