// === index_table.cr ===
// An open-addressed table from a hash to entry numbers, where the entries' keys live with the caller.
//
// The table stores no keys, only hashes and entry numbers: the caller keeps the keys in a parallel sequence and owns their
// equality. That is deliberate — a table that also decided equality would have to be generic over an unknown key type, and a
// caller with three parallel arrays already knows how to compare its own entries. What the table provides is the part every
// caller would otherwise write again: probing, packing entries end to end, and growing by rehashing.
//
// Slots hold `entry + 1`; zero is empty. An entry's hash is stored so a caller can ask for "the entries with this hash" and
// compare them itself.

// Slots index entries; entries hold hashes. Both are sequences, and nothing here is a buffer or a capacity.
type IndexTable = <
    slots: [int]
    entries: [int]
>

@[!pub]
fn indexTableNew(capacity: int) -> IndexTable:
    return <slots: zeroSlots(capacity), entries: []>

@[!pub]
fn indexTableEntryCount(table: &IndexTable) -> int:
    return sequenceCount(table.entries)

// The entries whose hash is `hash`, in probe order. A caller compares them and decides which, if any, is the one it wants.
@[!pub]
fn indexTableEntriesWithHash(table: &IndexTable, hash: int) -> [int]:
    slots := sequenceCount(table.slots)
    found: [int], mut = []
    if slots == 0:
        return found
    slot: int, mut = hash % slots
    steps: int, mut = 0
    while steps < slots:
        entry := table.slots[slot]
        if entry == 0:
            return found
        index := entry - 1
        if table.entries[index] == hash:
            found = [...found, index]
        slot = (slot + 1) % slots
        steps += 1
    return found

// Append one entry with this hash and return its number.
@[!pub]
fn indexTableAdd(table: &mut IndexTable, hash: int) -> int:
    if (sequenceCount(table.entries) + 1) * 2 > sequenceCount(table.slots):
        indexTableGrow(table)
    entryIndex := sequenceCount(table.entries)
    table.entries = [...table.entries, hash]
    slots := sequenceCount(table.slots)
    slot: int, mut = hash % slots
    while table.slots[slot] != 0:
        slot = (slot + 1) % slots
    table.slots = replaceItem(table.slots, slot, entryIndex + 1)
    return entryIndex

fn indexTableGrow(table: &mut IndexTable):
    grown := sequenceCount(table.slots) * 2
    if grown < 64:
        grown = 64
    table.slots = zeroSlots(grown)
    position: int, mut = 0
    while position < sequenceCount(table.entries):
        slot: int, mut = table.entries[position] % grown
        while table.slots[slot] != 0:
            slot = (slot + 1) % grown
        table.slots = replaceItem(table.slots, slot, position + 1)
        position += 1

// A sequence of zeros, for a slot array.
@[!pub]
fn zeroSlots(count: int) -> [int]:
    slots: [int], mut = []
    for _ in 0..count:
        slots = [...slots, 0]
    return slots
