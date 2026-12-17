// === backendEntryView.cr ===
// Typed existence-table view and mutations for the backend. The program value
// owns the entries; no process-wide entry buffer participates.

fn backendEntryVar(state: &CorearchProgram, entry: int) -> int:
    return corearchEntryVariableAt(state, entry)

fn backendEntryDefinition(state: &CorearchProgram, entry: int) -> int:
    return corearchEntryDefinitionAt(state, entry)

fn backendEntryLiveEnd(state: &CorearchProgram, entry: int) -> int:
    return corearchEntryLiveEndAt(state, entry)

fn backendEntryRuntimeHome(state: &CorearchProgram, entry: int) -> int:
    return corearchEntryRuntimeHomeAt(state, entry)

fn backendSetEntryRuntimeHome(state: &mut CorearchProgram, entry: int, value: int):
    corearchSetEntryRuntimeHome(state, entry, value)

fn backendSetEntryLiveEnd(state: &mut CorearchProgram, entry: int, value: int):
    corearchSetEntryLiveEnd(state, entry, value)
