// === backendEntryView.cr ===
// Existence-table facts and mutations the backend needs. The layout constants
// and ent_* accessors stay in the lattice kernel; a backend asks through this
// file and never indexes the entry buffer itself.

fn backendEntryVar(entry: int) -> int:
    return ent_var(entry)

fn backendEntryDefinition(entry: int) -> int:
    return ent_def(entry)

fn backendEntryLiveEnd(entry: int) -> int:
    return ent_live_end(entry)

fn backendEntryRuntimeHome(entry: int) -> int:
    return ent_runtime_home(entry)

// Writing a row that does not exist is a failure completion, not a silent no-op:
// the error set of the caller grows and the boundary mistake cannot be mistaken
// for a successful mutation.
fn backendSetEntryRuntimeHome(entry: int, value: int):
    if entry < 0 || entry >= entryTotal():
        return Err EntryWriteError::NoSuchRow(<index: entry, count: entryTotal()>)
    encodeField(g_ir_entries, entry * ESZ_ENTRY + OFF_ENTRY_RUNTIME_HOME, value, littleEndianField(4))

fn backendSetEntryLiveEnd(entry: int, value: int):
    if entry < 0 || entry >= entryTotal():
        return Err EntryWriteError::NoSuchRow(<index: entry, count: entryTotal()>)
    encodeField(g_ir_entries, entry * ESZ_ENTRY + OFF_ENTRY_LE, value, littleEndianField(4))
