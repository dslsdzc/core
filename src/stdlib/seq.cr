// === seq.cr ===
// Generic sequence helpers.
//
// Sequences have no length member, so counting, appending, replacing and dropping
// the last element are written as loops at every call site. These functions are
// generic over the element type (inferred, §6.1): one definition serves token,
// AST, int, string and record sequences alike, and none of them needs to know
// which one it is operating on.

// Sequence length is a typed operation provided by the compiler
// (`SeqLenInstr`). It is intentionally not a source-level function: a
// sequence's length is not reconstructed from its allocation header by a raw
// width call.

// Append one element, returning a new sequence. The append is a value operation;
// the implementation may reuse a buffer, but callers must not assume it.
@[!pub]
fn appendItem(items: [.], item: .) -> [.]:
    return [...items, item]

// Replace the element at `index`, keeping order and length. Out-of-range indices
// leave the sequence unchanged: a caller that needs the check reports it, and this
// function stays a pure array operation.
@[!pub]
fn replaceItem(items: [.], index: int, value: .) -> [.]:
    // Copy through a concat with an empty leading segment so the result owns a
    // fresh data buffer; assigning the slot then costs O(1). Appending every
    // element into a new sequence would allocate one record per element.
    replaced: [.], mut = [...[], ...items]
    if index >= 0 && index < sequenceCount(items):
        replaced[index] = value
    return replaced

// Drop the last element. An empty sequence is returned unchanged.
@[!pub]
fn dropLastItem(items: [.]) -> [.]:
    count := sequenceCount(items)
    if count <= 0:
        return items
    kept: [.], mut = []
    position: int, mut = 0
    for item in items:
        if position + 1 < count:
            kept = [...kept, item]
        position += 1
    return kept

// Last element, or `fallback` when the sequence is empty. A generic sequence has no
// default value to invent, so the caller supplies the empty-case result instead of
// this function widening the type to an optional everywhere.
@[!pub]
fn lastItemOr(items: [.], fallback: .) -> .:
    last: mut = fallback
    for item in items:
        last = item
    return last

// Concatenate two sequences. Order is preserved, neither argument is modified, and
// the result is a new value: callers that append repeatedly should use `appendItem`
// per element instead, because this copies both sides.
@[!pub]
fn concatItems(left: [.], right: [.]) -> [.]:
    return [...left, ...right]

// The first element, or `fallback` for an empty sequence.
@[!pub]
fn firstItemOr(values: [.], fallback: .) -> .:
    return match sequenceCount(values):
        | 0 => fallback
        | _ => values[0]

// The sequence without its first element. An empty sequence stays empty.
@[!pub]
fn dropFirstItem(values: [.]) -> [.]:
    dropped: [.], mut = []
    position: int, mut = 0
    for item in values:
        if position > 0:
            dropped = [...dropped, item]
        position += 1
    return dropped

// The element count of a sequence. The representation is one reference to a
// `<data, length>` record, so this is a field read. The declaration says the
// lowering replaces the call with that read; callers see an ordinary function.
@[!builtin]
@[!pub]
fn sequenceCount(items) -> int
