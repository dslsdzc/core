// === main.cr ===
// Project-mode entry for the x86_64/linux/elf target. The composition root is
// backendEntry.cr (corearchMain); this file is only the process entry.
fn main() -> int:
    return corearchMain()
