// === hashmap.cr ===
// Open-addressing integer hash map (int -> int), as a value.
//
// The map is a value: `intMapPut` returns a new map and leaves its argument untouched. That follows from the
// language's sequence model (§3.10): construction produces a new sequence, and there is no surface operation
// that writes one element in place. Modelling slots as raw byte buffers would give O(1) updates back, but it
// would also put machine-level storage into a user-facing library, which is the boundary this rewrite removes.
// The cost is recorded in the tracker: replacing one slot rebuilds the slot table, so a long series of updates
// is quadratic until the implementation offers amortized sequence update.
//
// Collisions use linear probing with tombstones. Capacity, growth ratio, load factor, hash seed and mixer are
// policy, not baked into the algorithm.
import word_ops

// One slot. A tombstone is not a vacant slot: a lookup stops at a vacant slot but must step over a tombstone,
// because an entry may have been pushed further along the probe run.
// A slot's state is data, not a variant.
//
// The slot table is a sequence, and a payload-carrying enum does not survive a
// sequence write on this backend: the stored element loses its payload, so an
// entry written by `put` is not found by `get`. A record stores its fields like
// any other record, so the three states are fields here and the state is what
// says which fields are meaningful.
type Slot = <
    state: int
    key: int
    value: int
>

SLOT_VACANT : int = 0
SLOT_OCCUPIED : int = 1
SLOT_TOMBSTONE : int = 2

fn vacantSlot() -> Slot:
    return <state: SLOT_VACANT, key: 0, value: 0>

fn occupiedSlot(key: int, value: int) -> Slot:
    return <state: SLOT_OCCUPIED, key: key, value: value>

fn tombstoneSlot() -> Slot:
    return <state: SLOT_TOMBSTONE, key: 0, value: 0>

// How a map grows and how it hashes.
type MapPolicy = <
    growthNumerator: int
    growthDenominator: int
    loadNumerator: int
    loadDenominator: int
    seed: int
    hashKind: int
>

type IntMap = <
    slots: [Slot]
    count: int
    // The number of buckets. It is part of the map's state and is never derived
    // from the slot sequence's length: a length is a property of the storage,
    // a capacity is a property of the map, and deriving one from the other
    // makes every probe depend on how the storage happens to be laid out.
    capacity: int
    policy: MapPolicy
>

// Smallest power of two greater than or equal to `n`; values at or below one give one.
fn nextCapacity(n: int) -> int:
    capacity: int, mut = 1
    while capacity < n:
        capacity *= 2
    return capacity

// 32-bit mixers. `hashKind` selects the mixer instead of being baked into the map, so a test can force
// collisions without a second implementation. Each mixer is its own function: a mixer is a short sequence of
// shifts and multiplies, and a `match` arm holding a sequence cannot also be its own result.
@[!pub]
fn mixKey(key: int, seed: int, kind: int) -> int:
    return match kind:
        | 0 => murmurFinalizer(key + seed)
        | 1 => goldenRatioMixer(key + seed)
        | 2 => xorShiftMixer(key + seed)
        | _ => weakMixer(key)

// murmur3-style 32-bit finalizer.
fn murmurFinalizer(value: int) -> int:
    mixed: int, mut = wordNorm(value, 32)
    mixed = wordXor(mixed, wordShr(mixed, 16, 32), 32)
    mixed = wordMul(mixed, 2246822519, 32)
    mixed = wordXor(mixed, wordShr(mixed, 13, 32), 32)
    mixed = wordMul(mixed, 3266489917, 32)
    return wordXor(mixed, wordShr(mixed, 16, 32), 32)

fn goldenRatioMixer(value: int) -> int:
    mixed := wordMul(wordNorm(value, 32), 2654435761, 32)
    return wordXor(mixed, wordShr(mixed, 16, 32), 32)

fn xorShiftMixer(value: int) -> int:
    mixed := wordNorm(value, 32)
    return wordXor(mixed, wordShr(mixed, 16, 32), 32)

// Deliberately weak: seven buckets, for collision tests.
fn weakMixer(value: int) -> int:
    return wordNorm(value, 32) % 7

// A map with `capacity` buckets that grows before exceeding `loadNumerator / loadDenominator`.
@[!pub]
fn intMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> IntMap:
    buckets := nextCapacity(capacity)
    if buckets < 4:
        buckets = 4
    return <
        slots: vacantSlots(buckets)
        count: 0
        capacity: buckets
        policy: <
            growthNumerator: growthNumerator
            growthDenominator: growthDenominator
            loadNumerator: loadNumerator
            loadDenominator: loadDenominator
            seed: seed
            hashKind: hashKind
        >
    >

fn vacantSlots(count: int) -> [Slot]:
    slots: [Slot], mut = []
    position: int, mut = 0
    while position < count:
        slots = [...slots, vacantSlot()]
        position += 1
    return slots

// The default map: 16 buckets, doubling growth, 3/4 load factor, mixer 0.
@[!pub]
fn intMap() -> IntMap:
    return intMapWith(16, 2, 1, 3, 4, 0, 0)

@[!pub]
fn intMapSize(map: &IntMap) -> int:
    return map.count

@[!pub]
fn intMapCapacity(map: &IntMap) -> int:
    return map.capacity

fn bucketIndexOf(map: &IntMap, key: int) -> int:
    return mixKey(key, map.policy.seed, map.policy.hashKind) % map.capacity

fn isVacant(slot: Slot) -> bool:
    return slot.state == SLOT_VACANT

fn isTombstone(slot: Slot) -> bool:
    return slot.state == SLOT_TOMBSTONE

fn holdsKey(slot: Slot, key: int) -> bool:
    return slot.state == SLOT_OCCUPIED && slot.key == key

// The slot holding `key`, or `none` when it is absent. A vacant slot ends the probe; a tombstone does not.
@[!pub]
fn intMapFindSlot(map: &IntMap, key: int) -> int?:
    capacity := map.capacity
    index := bucketIndexOf(map, key)
    probes: int, mut = 0
    while probes < capacity:
        slot := map.slots[index]
        if isVacant(slot):
            return none
        if holdsKey(slot, key):
            return index
        index = (index + 1) % capacity
        probes += 1
    return none

// The slot where `key` belongs: the occupied slot that already holds it, else the first tombstone on the run,
// else the vacant slot that ends the run.
fn insertionSlot(map: &IntMap, key: int) -> int?:
    capacity := map.capacity
    index := bucketIndexOf(map, key)
    tombstone: int?, mut = none
    probes: int, mut = 0
    while probes < capacity:
        slot := map.slots[index]
        if isVacant(slot):
            return match tombstone:
                | none => index
                | found => found
        if holdsKey(slot, key):
            return index
        if isTombstone(slot):
            tombstone = match tombstone:
                | none => index
                | found => found
        index = (index + 1) % capacity
        probes += 1
    return tombstone

fn shouldGrow(map: &IntMap) -> bool:
    denominator := map.policy.loadDenominator
    if denominator <= 0:
        return true
    return (map.count + 1) * denominator > map.capacity * map.policy.loadNumerator

// A larger table with every live entry reinserted. Tombstones are dropped, so a table that only ever had
// removals also becomes usable again after a grow.
fn intMapGrow(map: &IntMap) -> IntMap:
    oldCapacity := map.capacity
    target: int, mut = oldCapacity * map.policy.growthNumerator / map.policy.growthDenominator
    if map.policy.growthDenominator <= 0 || target <= oldCapacity:
        target = oldCapacity * 2
    newCapacity := nextCapacity(target)
    grown: IntMap = <
        slots: vacantSlots(newCapacity)
        count: 0
        capacity: newCapacity
        policy: map.policy
    >
    rebuilt: IntMap, mut = grown
    index: int, mut = 0
    while index < oldCapacity:
        rebuilt = reinsertSlot(map, index, rebuilt)
        index += 1
    return rebuilt

// Reinsert the entry at one slot of the old table. A vacant slot and a tombstone both contribute nothing; the
// tombstone case is why a table that only ever had removals also becomes clean after a grow.
fn reinsertSlot(old: &IntMap, index: int, rebuilt: IntMap) -> IntMap:
    return match enteredEntry(old.slots[index]):
        | none => rebuilt
        | found => intMapInsert(rebuilt, found.key, found.value)

type MapEntry = <
    key: int
    value: int
>

fn enteredEntry(slot: Slot) -> MapEntry?:
    if slot.state != SLOT_OCCUPIED:
        return none
    return <key: slot.key, value: slot.value>

// Insert or replace one entry, growing first when the load factor would be exceeded. The count grows only when
// a new key is added, which is why the vacant/tombstone distinction is carried through to the slot write.
@[!pub]
fn intMapPut(map: IntMap, key: int, value: int) -> IntMap:
    prepared := if shouldGrow(&map) => intMapGrow(&map) else => map
    return intMapInsert(prepared, key, value)

fn intMapInsert(map: IntMap, key: int, value: int) -> IntMap:
    match insertionSlot(&map, key):
        | none =>
            // Only reachable when every slot is a tombstone and no probe run ends; growing is the way out.
            return intMapInsert(intMapGrow(&map), key, value)
        | index =>
            existing := map.slots[index]
            added := if isVacant(existing) => 1 else => 0
            placed := withSlot(map, index, occupiedSlot(key, value))
            return placed... { count: placed.count + added }

// The value stored for `key`, or `none` when the key is absent. Returning an option is what lets a stored zero
// be told apart from a missing key; the previous interface returned 0 for both.
// The map with one slot replaced.
//
// Written out rather than delegated to a generic `replaceItem`: the slot table
// is the map's entire state, and a write that a later read cannot see is not a
// replacement. A generic call over a payload-carrying enum element lost the
// write, which made every lookup miss the entry its own insertion had just
// stored.
fn withSlot(map: IntMap, index: int, slot: Slot) -> IntMap:
    rebuilt: [Slot], mut = []
    position: int, mut = 0
    for existing in map.slots:
        if position == index:
            rebuilt = [...rebuilt, slot]
        else:
            rebuilt = [...rebuilt, existing]
        position += 1
    return map... { slots: rebuilt }

// Add one binding to the map a caller holds a reference to.
//
// The map is written field by field rather than by assigning the whole record
// through the reference: a field assignment through `&mut` persists, a
// whole-record assignment does not, and a binding that the next statement cannot
// see is not a binding.
@[!pub]
fn intMapSetOn(target: &mut IntMap, key: int, value: int):
    updated := intMapPut(*target, key, value)
    target.slots = updated.slots
    target.count = updated.count
    target.capacity = updated.capacity
    target.policy = updated.policy

@[!pub]
fn intMapReplaceOn(target: &mut IntMap, source: IntMap):
    target.slots = source.slots
    target.count = source.count
    target.capacity = source.capacity
    target.policy = source.policy

@[!pub]
fn intMapGet(map: &IntMap, key: int) -> int?:
    return match intMapFindSlot(map, key):
        | none => none
        | index =>
            slot := map.slots[index]
            if slot.state != SLOT_OCCUPIED:
                return none
            return slot.value

@[!pub]
fn intMapHas(map: &IntMap, key: int) -> bool:
    return match intMapFindSlot(map, key):
        | none => false
        | found => true

// Mark the slot as a tombstone so later probes keep running. Removing an absent key changes nothing.
@[!pub]
fn intMapRemove(map: IntMap, key: int) -> IntMap:
    return match intMapFindSlot(&map, key):
        | none => map
        | index =>
            map... {
                slots: withSlot(map, index, tombstoneSlot()).slots
                count: map.count - 1
            }

@[!pub]
fn intMapClear(map: IntMap) -> IntMap:
    return map... { slots: vacantSlots(map.capacity), count: 0 }
