// === strings.cr ===
// String interning over the compilation state.
//
// Literal digits and identifiers are compared many times while checking. Interning
// gives each distinct text one index, so a comparison becomes an integer comparison
// and the text is stored once.
//
// The lookup is a linear scan on purpose: exact, no hash protocol, and the index can
// be added behind this interface later without any caller changing.

@[!pub]
fn internString(state: &mut CompilerState, text: string) -> int:
    hash := textHash(text)
    head: int, mut = -1
    match intMapGet(&state.stringIndex, hash):
        | none => next
        | found => head = found
    current: int, mut = head
    while current >= 0:
        if strcmp(state.strings[current], text) == 0:
            return current
        current = state.stringNext[current]
    index := sequenceCount(state.strings)
    state.strings = [...state.strings, text]
    state.stringNext = [...state.stringNext, head]
    state.stringIndex = intMapPut(state.stringIndex, hash, index)
    return index

@[!pub]
fn internedString(state: &CompilerState, index: int) -> string:
    return state.strings[index]

// Construction-time reader: taking the state mutably avoids the record copy that
// a shared `CompilerState` parameter performs, which is significant while HDFG
// construction buffers are still growing.
fn internedStringMutable(state: &mut CompilerState, index: int) -> string:
    return state.strings[index]
