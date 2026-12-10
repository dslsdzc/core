// === os/linux/stdlib/process.cr ===
// Process-level facts for the Linux platform.
//
// Exit status is the one that matters here: the language says `Success` or `Failure`, and this file knows that the Linux
// process convention reports them as 0 and 1. A program (and the compiler's own command-line layer) never writes those
// numbers; it hands back an `ExitStatus` and the boundary converts it.

import @os os_result

// The process code a status is reported as.
//
// Linux, like the rest of the POSIX family, reserves zero for success and leaves every other value to mean failure. Only
// the two are distinguished because only the two exist in the language; a command that wanted to report *which* failure
// would need a richer status type, and inventing one now would put platform distinctions into the language.
@[!pub]
fn exitCodeOf(status: ExitStatus) -> int:
    return match status:
        | ExitStatus::Success => 0
        | ExitStatus::Failure => 1
