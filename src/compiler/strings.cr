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
    index: int, mut = 0
    for existing in state.strings:
        if existing == text:
            return index
        index += 1
    state.strings = [...state.strings, text]
    return index

@[!pub]
fn internedString(state: &CompilerState, index: int) -> string:
    return state.strings[index]
