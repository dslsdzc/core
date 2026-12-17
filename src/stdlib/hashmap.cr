// === hashmap.cr ===
// Integer hash-map implementations.
//
// The library keeps several representations because one table cannot be best
// for both value semantics and owned scratch storage:
//   * IntMap is a persistent hash trie; intMapPut returns a new map and preserves
//     the old one, which is what frontend branch environments need.
//   * MutableIntMap is the owned linear-probing table (also exposed under the
//     explicit linearProbingIntMap names).
//   * RobinHoodIntMap, CuckooIntMap, HopscotchIntMap and ChainingIntMap are the
//     other dynamic mutable variants, each with its own probe/layout policy.
//   * PerfectIntMap is a static two-level construction for known key sets.
//
// Hash mixers, growth policy and load factor are data, not hidden constants. The
// algorithm functions work with abstract slot occupancy and probes; machine
// storage details stay inside the private buffer helpers below this library
// boundary.
import fmt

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

type MapEntry = <
    entryKey: int
    entryValue: int
>

// Persistent hash trie. A Leaf holds entries that agree on the full 32-bit
// hash (collisions share one bucket), and a Branch selects the next hash bit.
// Inserts and removes copy only the path, so the old IntMap remains valid.
enum IntMapNode:
    | Leaf(<hash: int, entries: [MapEntry]>)
    | Branch(<left: IntMapNode?, right: IntMapNode?>)

type IntMap = <
    root: IntMapNode?
    count: int
    // Logical capacity kept for the public growth policy. The trie itself does
    // not allocate a slot table, so capacity no longer describes storage size.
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
// Pure integer hash mixer. It deliberately does not assume a machine word
// width: the modulus is a language-level integer and the result is always in
// [0, modulus). `kind` is data, so callers can choose independent mixers or
// force the deliberately weak seven-way mixer for collision tests.
@[!pub]
fn mixKey(key: int, seed: int, kind: int) -> int:
    modulus := 2147483647
    value: int, mut = (key + seed) % modulus
    if value < 0:
        value = value + modulus
    if kind == 3:
        return value % 7
    multiplier: int, mut = 131
    rounds: int, mut = 4
    if kind == 1:
        multiplier = 257
        rounds = 3
    else if kind == 2:
        multiplier = 65599
        rounds = 5
    hash: int, mut = value + 1
    for step in 0..rounds:
        hash = (hash * multiplier + 17 + kind * 19) % modulus
    return hash

// A map with `capacity` buckets that grows before exceeding `loadNumerator / loadDenominator`.
@[!pub]
fn intMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> IntMap:
    buckets := nextCapacity(capacity)
    if buckets < 4:
        buckets = 4
    result: IntMap = <
        root: none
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
    return result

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

fn intMapHashBit(hash: int, depth: int) -> int:
    divisor: int, mut = 1
    for step in 0..depth:
        divisor = divisor * 2
    return (hash / divisor) % 2

fn intMapLeafValue(entries: [MapEntry], key: int) -> int?:
    for entry in entries:
        if entry.entryKey == key:
            return entry.entryValue
    return none

fn intMapLeafPut(entries: [MapEntry], key: int, value: int) -> [MapEntry]:
    replacement: MapEntry = <entryKey: key, entryValue: value>
    updated: [MapEntry], mut = []
    found: bool, mut = false
    for entry in entries:
        if entry.entryKey == key:
            updated = [...updated, replacement]
            found = true
        else:
            updated = [...updated, entry]
    if found == false:
        updated = [...updated, replacement]
    return updated

// Combine two leaves whose hashes differ by descending to the first bit that
// separates them. Both leaves keep their own entry buckets.
fn intMapSplitLeaf(oldHash: int, oldEntries: [MapEntry], newHash: int, newKey: int, newValue: int, depth: int) -> IntMapNode:
    oldBit := intMapHashBit(oldHash, depth)
    newBit := intMapHashBit(newHash, depth)
    if oldBit == newBit:
        child := intMapSplitLeaf(oldHash, oldEntries, newHash, newKey, newValue, depth + 1)
        if oldBit == 0:
            return IntMapNode::Branch(<left: child, right: none>)
        return IntMapNode::Branch(<left: none, right: child>)
    oldLeaf := IntMapNode::Leaf(<hash: oldHash, entries: oldEntries>)
    newEntries := intMapLeafPut([], newKey, newValue)
    newLeaf := IntMapNode::Leaf(<hash: newHash, entries: newEntries>)
    if oldBit == 0:
        return IntMapNode::Branch(<left: oldLeaf, right: newLeaf>)
    return IntMapNode::Branch(<left: newLeaf, right: oldLeaf>)

fn intMapInsertNode(node: IntMapNode?, hash: int, key: int, value: int, depth: int) -> IntMapNode:
    match node:
        | none =>
            entries := intMapLeafPut([], key, value)
            return IntMapNode::Leaf(<hash: hash, entries: entries>)
        | IntMapNode::Leaf(<hash: leafHash, entries: entries>) =>
            if leafHash == hash:
                updated := intMapLeafPut(entries, key, value)
                return IntMapNode::Leaf(<hash: leafHash, entries: updated>)
            return intMapSplitLeaf(leafHash, entries, hash, key, value, depth)
        | IntMapNode::Branch(<left: left, right: right>) =>
            if intMapHashBit(hash, depth) == 0:
                inserted := intMapInsertNode(left, hash, key, value, depth + 1)
                return IntMapNode::Branch(<left: inserted, right: right>)
            inserted := intMapInsertNode(right, hash, key, value, depth + 1)
            return IntMapNode::Branch(<left: left, right: inserted>)

fn intMapLookupNode(node: IntMapNode?, hash: int, key: int, depth: int) -> int?:
    return match node:
        | none => none
        | IntMapNode::Leaf(<hash: leafHash, entries: entries>) =>
            if leafHash == hash:
                intMapLeafValue(entries, key)
            else:
                none
        | IntMapNode::Branch(<left: left, right: right>) =>
            if intMapHashBit(hash, depth) == 0:
                intMapLookupNode(left, hash, key, depth + 1)
            else:
                intMapLookupNode(right, hash, key, depth + 1)

type IntMapLeafRemoval = <entries: [MapEntry], removed: bool>

fn intMapLeafRemove(entries: [MapEntry], key: int) -> IntMapLeafRemoval:
    kept: [MapEntry], mut = []
    removed: bool, mut = false
    for entry in entries:
        if entry.entryKey == key:
            removed = true
        else:
            kept = [...kept, entry]
    return <entries: kept, removed: removed>

fn intMapRemoveNode(node: IntMapNode?, hash: int, key: int, depth: int) -> IntMapNode?:
    return match node:
        | none => none
        | IntMapNode::Leaf(<hash: leafHash, entries: entries>) =>
            if leafHash != hash:
                node
            else:
                removed := intMapLeafRemove(entries, key)
                if removed.removed == false:
                    node
                else:
                    if sequenceCount(removed.entries) == 0:
                        none
                    else:
                        IntMapNode::Leaf(<hash: leafHash, entries: removed.entries>)
        | IntMapNode::Branch(<left: left, right: right>) =>
            if intMapHashBit(hash, depth) == 0:
                newLeft := intMapRemoveNode(left, hash, key, depth + 1)
                match newLeft:
                    | none =>
                        match right:
                            | none => none
                            | present => IntMapNode::Branch(<left: none, right: present>)
                    | presentLeft => IntMapNode::Branch(<left: presentLeft, right: right>)
            else:
                newRight := intMapRemoveNode(right, hash, key, depth + 1)
                match newRight:
                    | none =>
                        match left:
                            | none => none
                            | present => IntMapNode::Branch(<left: present, right: none>)
                    | presentRight => IntMapNode::Branch(<left: left, right: presentRight>)

fn intMapShouldGrow(map: &IntMap) -> bool:
    denominator := map.policy.loadDenominator
    if denominator <= 0:
        return true
    return (map.count + 1) * denominator > map.capacity * map.policy.loadNumerator

fn intMapGrow(map: &IntMap) -> IntMap:
    oldCapacity := map.capacity
    target: int, mut = oldCapacity * map.policy.growthNumerator / map.policy.growthDenominator
    if map.policy.growthDenominator <= 0 || target <= oldCapacity:
        target = oldCapacity * 2
    grown: IntMap = <root: map.root, count: map.count, capacity: nextCapacity(target), policy: map.policy>
    return grown

// Insert or replace one entry. The old map is untouched; only the trie path is
// rebuilt, which is what keeps IntMap a value while avoiding a whole-table copy.
@[!pub]
fn intMapPut(map: IntMap, key: int, value: int) -> IntMap:
    prepared := if intMapShouldGrow(&map) => intMapGrow(&map) else => map
    existing := intMapGet(&prepared, key)
    hash := mixKey(key, prepared.policy.seed, prepared.policy.hashKind)
    root := intMapInsertNode(prepared.root, hash, key, value, 0)
    count := prepared.count
    match existing:
        | none => count = count + 1
        | found => next
    return prepared... { root: root, count: count }

@[!pub]
fn intMapGet(map: &IntMap, key: int) -> int?:
    hash := mixKey(key, map.policy.seed, map.policy.hashKind)
    return intMapLookupNode(map.root, hash, key, 0)

@[!pub]
fn intMapHas(map: &IntMap, key: int) -> bool:
    return match intMapGet(map, key):
        | none => false
        | found => true

// Mark the entry absent; removing an absent key changes nothing.
@[!pub]
fn intMapRemove(map: IntMap, key: int) -> IntMap:
    match intMapGet(&map, key):
        | none => return map
        | found => next
    hash := mixKey(key, map.policy.seed, map.policy.hashKind)
    root := intMapRemoveNode(map.root, hash, key, 0)
    return map... { root: root, count: map.count - 1 }

@[!pub]
fn intMapClear(map: IntMap) -> IntMap:
    return map... { root: none, count: 0 }

// Add one binding to the map a caller holds a reference to.
@[!pub]
fn intMapSetOn(target: &mut IntMap, key: int, value: int):
    updated := intMapPut(*target, key, value)
    target.root = updated.root
    target.count = updated.count
    target.capacity = updated.capacity
    target.policy = updated.policy

@[!pub]
fn intMapReplaceOn(target: &mut IntMap, source: IntMap):
    target.root = source.root
    target.count = source.count
    target.capacity = source.capacity
    target.policy = source.policy

// ── Mutable open-addressing map ──
//
// `IntMap` keeps value semantics because frontend environments branch by copying
// a map and then inserting into the copy. Caches and other owned scratch maps do
// not need that persistence; copying the whole slot table on every put made them
// quadratic. `MutableIntMap` is the owned-map variant: it stores its slots in a
// caller-owned byte image and updates them in place, growing by rehashing.
//
// The byte image is an implementation detail of this data structure, not part of
// the semantic frontend. Callers use the typed operations below.

type MutableIntMap = <
    // Distinguishes this record from IntMap; the field sets otherwise overlap.
    marker: int
    slots: string
    count: int
    capacity: int
    policy: MapPolicy
>

MUTABLE_SLOT_BYTES : int = 24

fn mutableIntMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> MutableIntMap:
    buckets := nextCapacity(capacity)
    if buckets < 4:
        buckets = 4
    result: MutableIntMap = <
        marker: 1
        slots: mutableVacantBuffer(buckets)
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
    return result

fn mutableVacantBuffer(capacity: int) -> string:
    size := capacity * MUTABLE_SLOT_BYTES
    buffer := alloc(size)
    for position in 0..size:
        putTextByte(buffer, position, 0)
    return buffer

fn mutableIntMap() -> MutableIntMap:
    return mutableIntMapWith(16, 2, 1, 3, 4, 0, 0)

fn mutableIntMapSize(map: &MutableIntMap) -> int:
    return map.count

fn mutableIntMapCapacity(map: &MutableIntMap) -> int:
    return map.capacity

fn mutableSlotOffset(index: int) -> int:
    return index * MUTABLE_SLOT_BYTES

fn mutableReadInt(buffer: string, offset: int) -> int:
    low: int, mut = 0
    position: int, mut = 3
    while position >= 0:
        low = low * 256 + textByte(buffer, offset + position)
        position -= 1
    high: int, mut = 0
    position = 7
    while position >= 4:
        high = high * 256 + textByte(buffer, offset + position)
        position -= 1
    if high >= 2147483648:
        high = high - 4294967296
    return high * 4294967296 + low

fn mutableWriteInt(buffer: string, offset: int, value: int):
    remaining: int, mut = value
    for position in 0..8:
        byte := remaining % 256
        if byte < 0:
            byte = byte + 256
        putTextByte(buffer, offset + position, byte)
        remaining = (remaining - byte) / 256

fn mutableReadShallow(buffer: string, offset: int) -> int:
    // State/key/value are written little-endian by mutableWriteInt; this helper
    // is the matching unsigned read for small control values.
    value: int, mut = 0
    position: int, mut = 7
    while position >= 0:
        value = value * 256 + textByte(buffer, offset + position)
        position -= 1
    return value

fn mutableSlotReadKey(map: &MutableIntMap, index: int) -> int:
    return mutableReadInt(map.slots, mutableSlotOffset(index) + 8)

fn mutableSlotReadValue(map: &MutableIntMap, index: int) -> int:
    return mutableReadInt(map.slots, mutableSlotOffset(index) + 16)

fn mutableSlotWrite(map: &MutableIntMap, index: int, state: int, key: int, value: int):
    offset := mutableSlotOffset(index)
    putTextByte(map.slots, offset, state)
    mutableWriteInt(map.slots, offset + 8, key)
    mutableWriteInt(map.slots, offset + 16, value)

fn mutableMapBucketIndex(map: &MutableIntMap, key: int) -> int:
    return mixKey(key, map.policy.seed, map.policy.hashKind) % map.capacity

fn mutableIntMapFindSlot(map: &MutableIntMap, key: int) -> int?:
    index := mutableMapBucketIndex(map, key)
    for probes in 0..map.capacity:
        offset := mutableSlotOffset(index)
        state := textByte(map.slots, offset)
        if state == SLOT_VACANT:
            return none
        if state == SLOT_OCCUPIED && mutableSlotReadKey(map, index) == key:
            return index
        index = (index + 1) % map.capacity
    return none

fn mutableMapShouldGrow(map: &MutableIntMap) -> bool:
    denominator := map.policy.loadDenominator
    if denominator <= 0:
        return true
    return (map.count + 1) * denominator > map.capacity * map.policy.loadNumerator

// Insert into a freshly allocated buffer; the map's count is maintained by the caller.
fn mutableMapInsertIntoBuffer(buffer: string, capacity: int, policy: MapPolicy, key: int, value: int):
    index := mixKey(key, policy.seed, policy.hashKind) % capacity
    for probes in 0..capacity:
        offset := index * MUTABLE_SLOT_BYTES
        state := textByte(buffer, offset)
        if state == SLOT_VACANT || state == SLOT_TOMBSTONE:
            putTextByte(buffer, offset, SLOT_OCCUPIED)
            mutableWriteInt(buffer, offset + 8, key)
            mutableWriteInt(buffer, offset + 16, value)
            return
        if state == SLOT_OCCUPIED && mutableReadInt(buffer, offset + 8) == key:
            mutableWriteInt(buffer, offset + 16, value)
            return
        index = (index + 1) % capacity

fn mutableIntMapGrow(target: &mut MutableIntMap):
    oldCapacity := target.capacity
    targetCapacity: int, mut = oldCapacity * target.policy.growthNumerator / target.policy.growthDenominator
    if target.policy.growthDenominator <= 0 || targetCapacity <= oldCapacity:
        targetCapacity = oldCapacity * 2
    newCapacity := nextCapacity(targetCapacity)
    newBuffer := mutableVacantBuffer(newCapacity)
    oldBuffer := target.slots
    oldCount := target.count
    for index in 0..oldCapacity:
        offset := index * MUTABLE_SLOT_BYTES
        if textByte(oldBuffer, offset) == SLOT_OCCUPIED:
            mutableMapInsertIntoBuffer(newBuffer, newCapacity, target.policy, mutableReadInt(oldBuffer, offset + 8), mutableReadInt(oldBuffer, offset + 16))
    target.slots = newBuffer
    target.capacity = newCapacity
    target.count = oldCount

fn mutableIntMapPut(target: &mut MutableIntMap, key: int, value: int):
    if mutableMapShouldGrow(target):
        mutableIntMapGrow(target)
    index := mutableMapBucketIndex(target, key)
    tombstone: int, mut = -1
    for probes in 0..target.capacity:
        offset := mutableSlotOffset(index)
        state := textByte(target.slots, offset)
        if state == SLOT_VACANT:
            slot := if tombstone >= 0 => tombstone else => index
            mutableSlotWrite(target, slot, SLOT_OCCUPIED, key, value)
            if tombstone >= 0:
                target.count = target.count + 1
            else:
                target.count = target.count + 1
            return
        if state == SLOT_TOMBSTONE && tombstone < 0:
            tombstone = index
        if state == SLOT_OCCUPIED && mutableSlotReadKey(target, index) == key:
            mutableWriteInt(target.slots, offset + 16, value)
            return
        index = (index + 1) % target.capacity
    if tombstone >= 0:
        mutableSlotWrite(target, tombstone, SLOT_OCCUPIED, key, value)
        target.count = target.count + 1

fn mutableIntMapGet(map: &MutableIntMap, key: int) -> int?:
    return match mutableIntMapFindSlot(map, key):
        | none => none
        | index => mutableSlotReadValue(map, index)

fn mutableIntMapHas(map: &MutableIntMap, key: int) -> bool:
    return match mutableIntMapFindSlot(map, key):
        | none => false
        | found => true

fn mutableIntMapRemove(target: &mut MutableIntMap, key: int):
    match mutableIntMapFindSlot(target, key):
        | none => next
        | index =>
            putTextByte(target.slots, mutableSlotOffset(index), SLOT_TOMBSTONE)
            target.count = target.count - 1

fn mutableIntMapClear(target: &mut MutableIntMap):
    target.slots = mutableVacantBuffer(target.capacity)
    target.count = 0


// ── Shared raw-slot helpers for the mutable algorithm variants ──

fn hashSlotOffset(index: int) -> int:
    return index * MUTABLE_SLOT_BYTES

fn hashSlotState(buffer: string, index: int) -> int:
    return textByte(buffer, hashSlotOffset(index))

fn hashSlotKey(buffer: string, index: int) -> int:
    return mutableReadInt(buffer, hashSlotOffset(index) + 8)

fn hashSlotValue(buffer: string, index: int) -> int:
    return mutableReadInt(buffer, hashSlotOffset(index) + 16)

fn hashWriteSlot(buffer: string, index: int, state: int, key: int, value: int):
    offset := hashSlotOffset(index)
    putTextByte(buffer, offset, state)
    mutableWriteInt(buffer, offset + 8, key)
    mutableWriteInt(buffer, offset + 16, value)

fn hashWriteSlotValue(buffer: string, index: int, value: int):
    mutableWriteInt(buffer, hashSlotOffset(index) + 16, value)

fn hashBucketOf(key: int, policy: MapPolicy, capacity: int) -> int:
    return mixKey(key, policy.seed, policy.hashKind) % capacity

fn hashMapShouldGrow(count: int, capacity: int, policy: MapPolicy) -> bool:
    denominator := policy.loadDenominator
    if denominator <= 0:
        return true
    return (count + 1) * denominator > capacity * policy.loadNumerator

fn hashGrowCapacity(oldCapacity: int, policy: MapPolicy) -> int:
    target: int, mut = oldCapacity * policy.growthNumerator / policy.growthDenominator
    if policy.growthDenominator <= 0 || target <= oldCapacity:
        target = oldCapacity * 2
    return nextCapacity(target)

fn hashMapPolicy(growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> MapPolicy:
    policy: MapPolicy = <
        growthNumerator: growthNumerator
        growthDenominator: growthDenominator
        loadNumerator: loadNumerator
        loadDenominator: loadDenominator
        seed: seed
        hashKind: hashKind
    >
    return policy

// ── Robin Hood hashing ──
//
// Open addressing with the displacement invariant: an entry never probes past a
// slot whose occupant already travelled further from home. Deletion uses the
// backward-shift scan, so there are no tombstones.

type RobinHoodIntMap = <
    robinHoodTag: int
    slots: string
    count: int
    capacity: int
    policy: MapPolicy
>

fn robinHoodIntMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> RobinHoodIntMap:
    buckets := nextCapacity(capacity)
    if buckets < 4:
        buckets = 4
    result: RobinHoodIntMap = <
        robinHoodTag: 1
        slots: mutableVacantBuffer(buckets)
        count: 0
        capacity: buckets
        policy: hashMapPolicy(growthNumerator, growthDenominator, loadNumerator, loadDenominator, seed, hashKind)
    >
    return result

fn robinHoodIntMap() -> RobinHoodIntMap:
    return robinHoodIntMapWith(16, 2, 1, 3, 4, 0, 0)

fn robinHoodIntMapSize(map: &RobinHoodIntMap) -> int:
    return map.count

fn robinHoodIntMapCapacity(map: &RobinHoodIntMap) -> int:
    return map.capacity

fn robinHoodIntMapFindSlot(map: &RobinHoodIntMap, key: int) -> int?:
    index := hashBucketOf(key, map.policy, map.capacity)
    for steps in 0..map.capacity:
        if hashSlotState(map.slots, index) == SLOT_VACANT:
            return none
        if hashSlotKey(map.slots, index) == key:
            return index
        index = (index + 1) % map.capacity
    return none

fn robinHoodIntMapInsertEntry(target: &mut RobinHoodIntMap, key: int, value: int):
    index := hashBucketOf(key, target.policy, target.capacity)
    distance: int, mut = 0
    carriedKey: int, mut = key
    carriedValue: int, mut = value
    while distance < target.capacity:
        state := hashSlotState(target.slots, index)
        if state == SLOT_VACANT:
            hashWriteSlot(target.slots, index, SLOT_OCCUPIED, carriedKey, carriedValue)
            return
        existingKey := hashSlotKey(target.slots, index)
        if existingKey == carriedKey:
            hashWriteSlotValue(target.slots, index, carriedValue)
            return
        existingIdeal := hashBucketOf(existingKey, target.policy, target.capacity)
        existingDistance := (index - existingIdeal + target.capacity) % target.capacity
        if existingDistance < distance:
            existingValue := hashSlotValue(target.slots, index)
            hashWriteSlot(target.slots, index, SLOT_OCCUPIED, carriedKey, carriedValue)
            carriedKey = existingKey
            carriedValue = existingValue
            distance = existingDistance
        index = (index + 1) % target.capacity
        distance += 1

fn robinHoodIntMapGrow(target: &mut RobinHoodIntMap):
    oldSlots := target.slots
    oldCapacity := target.capacity
    oldCount := target.count
    newCapacity := hashGrowCapacity(oldCapacity, target.policy)
    target.slots = mutableVacantBuffer(newCapacity)
    target.capacity = newCapacity
    target.count = 0
    for index in 0..oldCapacity:
        if hashSlotState(oldSlots, index) == SLOT_OCCUPIED:
            robinHoodIntMapInsertEntry(target, hashSlotKey(oldSlots, index), hashSlotValue(oldSlots, index))
            target.count = target.count + 1
    target.count = oldCount

fn robinHoodIntMapPut(target: &mut RobinHoodIntMap, key: int, value: int):
    found := match robinHoodIntMapFindSlot(target, key):
        | none => -1
        | slot => slot
    if found >= 0:
        hashWriteSlotValue(target.slots, found, value)
        return
    if hashMapShouldGrow(target.count, target.capacity, target.policy):
        robinHoodIntMapGrow(target)
    robinHoodIntMapInsertEntry(target, key, value)
    target.count = target.count + 1

fn robinHoodIntMapGet(map: &RobinHoodIntMap, key: int) -> int?:
    return match robinHoodIntMapFindSlot(map, key):
        | none => none
        | index => hashSlotValue(map.slots, index)

fn robinHoodIntMapHas(map: &RobinHoodIntMap, key: int) -> bool:
    return match robinHoodIntMapFindSlot(map, key):
        | none => false
        | found => true

fn robinHoodIntMapRemove(target: &mut RobinHoodIntMap, key: int):
    match robinHoodIntMapFindSlot(target, key):
        | none => next
        | index =>
            hole := index
            putTextByte(target.slots, hashSlotOffset(hole), SLOT_VACANT)
            nextIndex := (hole + 1) % target.capacity
            while hashSlotState(target.slots, nextIndex) == SLOT_OCCUPIED:
                entryKey := hashSlotKey(target.slots, nextIndex)
                entryValue := hashSlotValue(target.slots, nextIndex)
                ideal := hashBucketOf(entryKey, target.policy, target.capacity)
                span := (nextIndex - hole + target.capacity) % target.capacity
                probeDistance := (nextIndex - ideal + target.capacity) % target.capacity
                if probeDistance >= span:
                    hashWriteSlot(target.slots, hole, SLOT_OCCUPIED, entryKey, entryValue)
                    putTextByte(target.slots, hashSlotOffset(nextIndex), SLOT_VACANT)
                    hole = nextIndex
                nextIndex = (nextIndex + 1) % target.capacity
            target.count = target.count - 1

fn robinHoodIntMapClear(target: &mut RobinHoodIntMap):
    target.slots = mutableVacantBuffer(target.capacity)
    target.count = 0


// ── Cuckoo hashing ──
//
// Two independent hash functions map a key to one slot in each table. Lookup
// checks only those two slots. An insert that finds both occupied kicks the
// current occupant to its alternate slot; a kick cycle forces a grow/rehash.

type CuckooIntMap = <
    cuckooTag: int
    slots: string
    count: int
    capacity: int
    policy: MapPolicy
    alternatePolicy: MapPolicy
    maxKicks: int
>

type CuckooInsertResult = <
    cuckooPlaced: bool
    cuckooKey: int
    cuckooValue: int
>

fn cuckooIntMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int, alternateSeed: int, alternateKind: int, maxKicks: int) -> CuckooIntMap:
    buckets := nextCapacity(capacity)
    if buckets < 4:
        buckets = 4
    result: CuckooIntMap = <
        cuckooTag: 1
        slots: mutableVacantBuffer(buckets * 2)
        count: 0
        capacity: buckets
        policy: hashMapPolicy(growthNumerator, growthDenominator, loadNumerator, loadDenominator, seed, hashKind)
        alternatePolicy: hashMapPolicy(growthNumerator, growthDenominator, loadNumerator, loadDenominator, alternateSeed, alternateKind)
        maxKicks: maxKicks
    >
    return result

fn cuckooIntMap() -> CuckooIntMap:
    return cuckooIntMapWith(16, 2, 1, 3, 4, 0, 0, 7919, 1, 64)

fn cuckooIntMapSize(map: &CuckooIntMap) -> int:
    return map.count

fn cuckooIntMapCapacity(map: &CuckooIntMap) -> int:
    return map.capacity * 2

fn cuckooSlot(map: &CuckooIntMap, table: int, bucket: int) -> int:
    if table == 0:
        return bucket
    return map.capacity + bucket

fn cuckooFindSlot(map: &CuckooIntMap, key: int) -> int?:
    first := hashBucketOf(key, map.policy, map.capacity)
    second := hashBucketOf(key, map.alternatePolicy, map.capacity)
    slot0 := cuckooSlot(map, 0, first)
    if hashSlotState(map.slots, slot0) == SLOT_OCCUPIED && hashSlotKey(map.slots, slot0) == key:
        return slot0
    slot1 := cuckooSlot(map, 1, second)
    if hashSlotState(map.slots, slot1) == SLOT_OCCUPIED && hashSlotKey(map.slots, slot1) == key:
        return slot1
    return none

fn cuckooInsertEntry(target: &mut CuckooIntMap, key: int, value: int) -> CuckooInsertResult:
    carriedKey: int, mut = key
    carriedValue: int, mut = value
    for kick in 0..target.maxKicks:
        first := cuckooSlot(target, 0, hashBucketOf(carriedKey, target.policy, target.capacity))
        second := cuckooSlot(target, 1, hashBucketOf(carriedKey, target.alternatePolicy, target.capacity))
        if hashSlotState(target.slots, first) == SLOT_VACANT:
            hashWriteSlot(target.slots, first, SLOT_OCCUPIED, carriedKey, carriedValue)
            return <cuckooPlaced: true, cuckooKey: 0, cuckooValue: 0>
        if hashSlotState(target.slots, second) == SLOT_VACANT:
            hashWriteSlot(target.slots, second, SLOT_OCCUPIED, carriedKey, carriedValue)
            return <cuckooPlaced: true, cuckooKey: 0, cuckooValue: 0>
        chosen: int, mut = first
        if kick % 2 == 1:
            chosen = second
        oldKey := hashSlotKey(target.slots, chosen)
        oldValue := hashSlotValue(target.slots, chosen)
        hashWriteSlot(target.slots, chosen, SLOT_OCCUPIED, carriedKey, carriedValue)
        carriedKey = oldKey
        carriedValue = oldValue
    return <cuckooPlaced: false, cuckooKey: carriedKey, cuckooValue: carriedValue>

fn cuckooIntMapGrow(target: &mut CuckooIntMap):
    oldSlots := target.slots
    oldCapacity := target.capacity
    oldCount := target.count
    newCapacity: int, mut = oldCapacity * 2
    placedAll: bool, mut = false
    while placedAll == false:
        candidate: CuckooIntMap = <
            cuckooTag: target.cuckooTag
            slots: mutableVacantBuffer(newCapacity * 2)
            count: 0
            capacity: newCapacity
            policy: target.policy
            alternatePolicy: target.alternatePolicy
            maxKicks: target.maxKicks
        >
        slotIndex: int, mut = 0
        candidateOk: bool, mut = true
        while slotIndex < oldCapacity * 2 && candidateOk:
            if hashSlotState(oldSlots, slotIndex) == SLOT_OCCUPIED:
                result := cuckooInsertEntry(&candidate, hashSlotKey(oldSlots, slotIndex), hashSlotValue(oldSlots, slotIndex))
                if result.cuckooPlaced == false:
                    candidateOk = false
            slotIndex += 1
        if candidateOk:
            target.slots = candidate.slots
            target.capacity = newCapacity
            target.count = oldCount
            placedAll = true
        else:
            newCapacity = newCapacity * 2

fn cuckooIntMapPut(target: &mut CuckooIntMap, key: int, value: int):
    found := match cuckooFindSlot(target, key):
        | none => -1
        | slot => slot
    if found >= 0:
        hashWriteSlotValue(target.slots, found, value)
        return
    if hashMapShouldGrow(target.count, target.capacity, target.policy):
        cuckooIntMapGrow(target)
    pendingKey: int, mut = key
    pendingValue: int, mut = value
    placed: bool, mut = false
    while placed == false:
        result := cuckooInsertEntry(target, pendingKey, pendingValue)
        if result.cuckooPlaced:
            target.count = target.count + 1
            placed = true
        else:
            pendingKey = result.cuckooKey
            pendingValue = result.cuckooValue
            cuckooIntMapGrow(target)

fn cuckooIntMapGet(map: &CuckooIntMap, key: int) -> int?:
    return match cuckooFindSlot(map, key):
        | none => none
        | slot => hashSlotValue(map.slots, slot)

fn cuckooIntMapHas(map: &CuckooIntMap, key: int) -> bool:
    return match cuckooFindSlot(map, key):
        | none => false
        | found => true

fn cuckooIntMapRemove(target: &mut CuckooIntMap, key: int):
    match cuckooFindSlot(target, key):
        | none => next
        | slot =>
            putTextByte(target.slots, hashSlotOffset(slot), SLOT_VACANT)
            target.count = target.count - 1

fn cuckooIntMapClear(target: &mut CuckooIntMap):
    target.slots = mutableVacantBuffer(target.capacity * 2)
    target.count = 0


// ── Hopscotch hashing ──
//
// Each home bucket records which offsets in its H-slot neighborhood are
// occupied as an abstract boolean occupancy table. Lookup scans only that
// neighborhood; insert relocates an occupant whose own home still has a free
// neighborhood position.

HOPSCOTCH_SPAN : int = 8
HOPSCOTCH_HOP_BYTES : int = 8

type HopscotchIntMap = <
    hopscotchTag: int
    slots: string
    hops: string
    count: int
    capacity: int
    policy: MapPolicy
>

fn hopscotchVacantHops(capacity: int) -> string:
    size := capacity * HOPSCOTCH_SPAN * HOPSCOTCH_HOP_BYTES
    buffer := alloc(size)
    for position in 0..size:
        putTextByte(buffer, position, 0)
    return buffer

fn hopscotchIntMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> HopscotchIntMap:
    buckets := nextCapacity(capacity)
    if buckets < 16:
        buckets = 16
    result: HopscotchIntMap = <
        hopscotchTag: 1
        slots: mutableVacantBuffer(buckets)
        hops: hopscotchVacantHops(buckets)
        count: 0
        capacity: buckets
        policy: hashMapPolicy(growthNumerator, growthDenominator, loadNumerator, loadDenominator, seed, hashKind)
    >
    return result

fn hopscotchIntMap() -> HopscotchIntMap:
    return hopscotchIntMapWith(16, 2, 1, 3, 4, 0, 0)

fn hopscotchIntMapSize(map: &HopscotchIntMap) -> int:
    return map.count

fn hopscotchIntMapCapacity(map: &HopscotchIntMap) -> int:
    return map.capacity

fn hopscotchHopAt(map: &HopscotchIntMap, home: int, offset: int) -> int:
    return mutableReadInt(map.hops, (home * HOPSCOTCH_SPAN + offset) * HOPSCOTCH_HOP_BYTES)

fn hopscotchSetHopAt(map: &HopscotchIntMap, home: int, offset: int, occupied: int):
    mutableWriteInt(map.hops, (home * HOPSCOTCH_SPAN + offset) * HOPSCOTCH_HOP_BYTES, occupied)

fn hopscotchFindSlot(map: &HopscotchIntMap, key: int) -> int?:
    home := hashBucketOf(key, map.policy, map.capacity)
    for offset in 0..HOPSCOTCH_SPAN:
        if hopscotchHopAt(map, home, offset) != 0:
            position := (home + offset) % map.capacity
            if hashSlotState(map.slots, position) == SLOT_OCCUPIED && hashSlotKey(map.slots, position) == key:
                return position
    return none

fn hopscotchIntMapInsertEntry(target: &mut HopscotchIntMap, key: int, value: int) -> bool:
    home := hashBucketOf(key, target.policy, target.capacity)
    emptyPosition: int, mut = -1
    emptyOffset: int, mut = 0
    for offset in 0..HOPSCOTCH_SPAN:
        position := (home + offset) % target.capacity
        if hashSlotState(target.slots, position) == SLOT_VACANT:
            emptyPosition = position
            emptyOffset = offset
            break
    if emptyPosition >= 0:
        hashWriteSlot(target.slots, emptyPosition, SLOT_OCCUPIED, key, value)
        hopscotchSetHopAt(target, home, emptyOffset, 1)
        return true
    for offset in 0..HOPSCOTCH_SPAN:
        position := (home + offset) % target.capacity
        occupantKey := hashSlotKey(target.slots, position)
        occupantHome := hashBucketOf(occupantKey, target.policy, target.capacity)
        foundEmpty: int, mut = -1
        foundOffset: int, mut = 0
        for probe in 0..HOPSCOTCH_SPAN:
            candidate := (occupantHome + probe) % target.capacity
            if hashSlotState(target.slots, candidate) == SLOT_VACANT:
                foundEmpty = candidate
                foundOffset = probe
        if foundEmpty >= 0:
            occupantValue := hashSlotValue(target.slots, position)
            oldOffset := (position - occupantHome + target.capacity) % target.capacity
            hopscotchSetHopAt(target, occupantHome, oldOffset, 0)
            hashWriteSlot(target.slots, foundEmpty, SLOT_OCCUPIED, occupantKey, occupantValue)
            hopscotchSetHopAt(target, occupantHome, foundOffset, 1)
            putTextByte(target.slots, hashSlotOffset(position), SLOT_VACANT)
            hashWriteSlot(target.slots, position, SLOT_OCCUPIED, key, value)
            hopscotchSetHopAt(target, home, offset, 1)
            return true
    return false

fn hopscotchIntMapGrow(target: &mut HopscotchIntMap):
    oldSlots := target.slots
    oldCapacity := target.capacity
    oldCount := target.count
    newCapacity: int, mut = oldCapacity * 2
    grown: bool, mut = false
    while grown == false:
        candidate: HopscotchIntMap = <
            hopscotchTag: target.hopscotchTag
            slots: mutableVacantBuffer(newCapacity)
            hops: hopscotchVacantHops(newCapacity)
            count: 0
            capacity: newCapacity
            policy: target.policy
        >
        slotIndex: int, mut = 0
        candidateOk: bool, mut = true
        while slotIndex < oldCapacity && candidateOk:
            if hashSlotState(oldSlots, slotIndex) == SLOT_OCCUPIED:
                inserted := hopscotchIntMapInsertEntry(&candidate, hashSlotKey(oldSlots, slotIndex), hashSlotValue(oldSlots, slotIndex))
                if inserted == false:
                    candidateOk = false
                else:
                    candidate.count = candidate.count + 1
            slotIndex += 1
        if candidateOk:
            target.slots = candidate.slots
            target.hops = candidate.hops
            target.capacity = newCapacity
            target.count = oldCount
            grown = true
        else:
            newCapacity = newCapacity * 2

fn hopscotchIntMapPut(target: &mut HopscotchIntMap, key: int, value: int):
    found := match hopscotchFindSlot(target, key):
        | none => -1
        | slot => slot
    if found >= 0:
        hashWriteSlotValue(target.slots, found, value)
        return
    if hashMapShouldGrow(target.count, target.capacity, target.policy):
        hopscotchIntMapGrow(target)
    inserted: bool, mut = false
    while inserted == false:
        inserted = hopscotchIntMapInsertEntry(target, key, value)
        if inserted == false:
            hopscotchIntMapGrow(target)
    target.count = target.count + 1

fn hopscotchIntMapGet(map: &HopscotchIntMap, key: int) -> int?:
    return match hopscotchFindSlot(map, key):
        | none => none
        | position => hashSlotValue(map.slots, position)

fn hopscotchIntMapHas(map: &HopscotchIntMap, key: int) -> bool:
    return match hopscotchFindSlot(map, key):
        | none => false
        | found => true

fn hopscotchIntMapRemove(target: &mut HopscotchIntMap, key: int):
    match hopscotchFindSlot(target, key):
        | none => next
        | position =>
            home := hashBucketOf(key, target.policy, target.capacity)
            offset := (position - home + target.capacity) % target.capacity
            hopscotchSetHopAt(target, home, offset, 0)
            putTextByte(target.slots, hashSlotOffset(position), SLOT_VACANT)
            target.count = target.count - 1

fn hopscotchIntMapClear(target: &mut HopscotchIntMap):
    target.slots = mutableVacantBuffer(target.capacity)
    target.hops = hopscotchVacantHops(target.capacity)
    target.count = 0


// ── Separate chaining ──
//
// Buckets hold node numbers; nodes form singly linked lists. Node references
// are stored as `node + 1`, so zero means end-of-list and the bucket buffer can
// start zeroed.

CHAIN_NODE_BYTES : int = 24
CHAIN_BUCKET_BYTES : int = 8

type ChainingIntMap = <
    chainingTag: int
    buckets: string
    nodes: string
    count: int
    nodeCount: int
    bucketCapacity: int
    nodeCapacity: int
    policy: MapPolicy
>

fn chainingVacantBuckets(capacity: int) -> string:
    size := capacity * CHAIN_BUCKET_BYTES
    buffer := alloc(size)
    for position in 0..size:
        putTextByte(buffer, position, 0)
    return buffer

fn chainingIntMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> ChainingIntMap:
    buckets := nextCapacity(capacity)
    if buckets < 4:
        buckets = 4
    result: ChainingIntMap = <
        chainingTag: 1
        buckets: chainingVacantBuckets(buckets)
        nodes: alloc(16 * CHAIN_NODE_BYTES)
        count: 0
        nodeCount: 0
        bucketCapacity: buckets
        nodeCapacity: 16
        policy: hashMapPolicy(growthNumerator, growthDenominator, loadNumerator, loadDenominator, seed, hashKind)
    >
    return result

fn chainingIntMap() -> ChainingIntMap:
    return chainingIntMapWith(16, 2, 1, 3, 4, 0, 0)

fn chainingIntMapSize(map: &ChainingIntMap) -> int:
    return map.count

fn chainingIntMapCapacity(map: &ChainingIntMap) -> int:
    return map.bucketCapacity

fn chainingNodeKey(map: &ChainingIntMap, index: int) -> int:
    return mutableReadInt(map.nodes, index * CHAIN_NODE_BYTES)

fn chainingNodeValue(map: &ChainingIntMap, index: int) -> int:
    return mutableReadInt(map.nodes, index * CHAIN_NODE_BYTES + 8)

fn chainingNodeNext(map: &ChainingIntMap, index: int) -> int:
    return mutableReadInt(map.nodes, index * CHAIN_NODE_BYTES + 16)

fn chainingWriteNode(map: &ChainingIntMap, index: int, key: int, value: int, next: int):
    offset := index * CHAIN_NODE_BYTES
    mutableWriteInt(map.nodes, offset, key)
    mutableWriteInt(map.nodes, offset + 8, value)
    mutableWriteInt(map.nodes, offset + 16, next)

fn chainingSetNodeNext(map: &ChainingIntMap, index: int, next: int):
    mutableWriteInt(map.nodes, index * CHAIN_NODE_BYTES + 16, next)

fn chainingFindNode(map: &ChainingIntMap, key: int) -> int?:
    bucket := hashBucketOf(key, map.policy, map.bucketCapacity)
    current := mutableReadInt(map.buckets, bucket * CHAIN_BUCKET_BYTES)
    while current != 0:
        nodeIndex := current - 1
        if chainingNodeKey(map, nodeIndex) == key:
            return nodeIndex
        current = chainingNodeNext(map, nodeIndex)
    return none

fn chainingIntMapGet(map: &ChainingIntMap, key: int) -> int?:
    return match chainingFindNode(map, key):
        | none => none
        | index => chainingNodeValue(map, index)

fn chainingIntMapHas(map: &ChainingIntMap, key: int) -> bool:
    return match chainingFindNode(map, key):
        | none => false
        | found => true

fn chainingGrowBuckets(target: &mut ChainingIntMap):
    oldBuckets := target.buckets
    oldCapacity := target.bucketCapacity
    newCapacity := hashGrowCapacity(oldCapacity, target.policy)
    newBuckets := chainingVacantBuckets(newCapacity)
    for bucket in 0..oldCapacity:
        current := mutableReadInt(oldBuckets, bucket * CHAIN_BUCKET_BYTES)
        while current != 0:
            nodeIndex := current - 1
            nextOld := chainingNodeNext(target, nodeIndex)
            key := chainingNodeKey(target, nodeIndex)
            newBucket := hashBucketOf(key, target.policy, newCapacity)
            newHead := mutableReadInt(newBuckets, newBucket * CHAIN_BUCKET_BYTES)
            chainingSetNodeNext(target, nodeIndex, newHead)
            mutableWriteInt(newBuckets, newBucket * CHAIN_BUCKET_BYTES, nodeIndex + 1)
            current = nextOld
    target.buckets = newBuckets
    target.bucketCapacity = newCapacity

fn chainingEnsureNodes(target: &mut ChainingIntMap):
    if target.nodeCount < target.nodeCapacity:
        return
    newCapacity := target.nodeCapacity * 2
    newNodes := alloc(newCapacity * CHAIN_NODE_BYTES)
    for copyIndex in 0..target.nodeCapacity * CHAIN_NODE_BYTES:
        putTextByte(newNodes, copyIndex, textByte(target.nodes, copyIndex))
    target.nodes = newNodes
    target.nodeCapacity = newCapacity

fn chainingIntMapPut(target: &mut ChainingIntMap, key: int, value: int):
    found := match chainingFindNode(target, key):
        | none => -1
        | index => index
    if found >= 0:
        mutableWriteInt(target.nodes, found * CHAIN_NODE_BYTES + 8, value)
        return
    if hashMapShouldGrow(target.count, target.bucketCapacity, target.policy):
        chainingGrowBuckets(target)
    chainingEnsureNodes(target)
    bucket := hashBucketOf(key, target.policy, target.bucketCapacity)
    head := mutableReadInt(target.buckets, bucket * CHAIN_BUCKET_BYTES)
    nodeIndex := target.nodeCount
    chainingWriteNode(target, nodeIndex, key, value, head)
    mutableWriteInt(target.buckets, bucket * CHAIN_BUCKET_BYTES, nodeIndex + 1)
    target.nodeCount = target.nodeCount + 1
    target.count = target.count + 1

fn chainingIntMapRemove(target: &mut ChainingIntMap, key: int):
    bucket := hashBucketOf(key, target.policy, target.bucketCapacity)
    current := mutableReadInt(target.buckets, bucket * CHAIN_BUCKET_BYTES)
    previous: int, mut = -1
    while current != 0:
        nodeIndex := current - 1
        nextNode := chainingNodeNext(target, nodeIndex)
        if chainingNodeKey(target, nodeIndex) == key:
            if previous < 0:
                mutableWriteInt(target.buckets, bucket * CHAIN_BUCKET_BYTES, nextNode)
            else:
                chainingSetNodeNext(target, previous, nextNode)
            target.count = target.count - 1
            return
        previous = nodeIndex
        current = nextNode

fn chainingIntMapClear(target: &mut ChainingIntMap):
    target.buckets = chainingVacantBuckets(target.bucketCapacity)
    target.nodes = alloc(target.nodeCapacity * CHAIN_NODE_BYTES)
    target.count = 0
    target.nodeCount = 0


// ── Perfect hashing ──
//
// Static two-level FKS-style table: the first hash partitions the known keys
// into buckets; every non-empty bucket gets its own seed and a quadratic-sized
// collision-free second-level table. Lookup does two hashes and one key check.

type PerfectHashChoice = <
    perfectCapacity: int
    perfectSeed: int
    perfectKind: int
>

type PerfectIntMap = <
    perfectTag: int
    perfectFirstSeed: int
    perfectFirstKind: int
    perfectBucketCount: int
    perfectBucketOffsets: [int]
    perfectBucketCapacities: [int]
    perfectBucketSeeds: [int]
    perfectBucketKinds: [int]
    perfectSlotKeys: [int]
    perfectSlotValues: [int]
    perfectSlotPresent: [int]
    perfectCount: int
>

fn perfectHashChoice(keys: [int]) -> PerfectHashChoice:
    keyCount := sequenceCount(keys)
    capacity: int, mut = nextCapacity(keyCount * keyCount)
    if capacity < 4:
        capacity = 4
    found: bool, mut = false
    while found == false:
        kind: int, mut = 0
        while kind < 4 && found == false:
            seed: int, mut = 0
            while seed < 64 && found == false:
                seen: [int], mut = []
                for position in 0..capacity:
                    seen = [...seen, 0]
                collision: bool, mut = false
                for key in keys:
                    slot := mixKey(key, seed, kind) % capacity
                    if seen[slot] != 0:
                        collision = true
                    else:
                        seen = replaceItem(seen, slot, 1)
                if collision == false:
                    choice: PerfectHashChoice = <perfectCapacity: capacity, perfectSeed: seed, perfectKind: kind>
                    return choice
                seed += 1
            kind += 1
        capacity = capacity * 2
    return <perfectCapacity: capacity, perfectSeed: 0, perfectKind: 0>

fn perfectIntMapBuild(keys: [int], values: [int]) -> PerfectIntMap:
    uniqueKeys: [int], mut = []
    uniqueValues: [int], mut = []
    for inputIndex in 0..sequenceCount(keys):
        key := keys[inputIndex]
        value := values[inputIndex]
        found: bool, mut = false
        for position in 0..sequenceCount(uniqueKeys):
            if uniqueKeys[position] == key:
                uniqueValues = replaceItem(uniqueValues, position, value)
                found = true
        if found == false:
            uniqueKeys = [...uniqueKeys, key]
            uniqueValues = [...uniqueValues, value]
    uniqueCount := sequenceCount(uniqueKeys)
    bucketCount := nextCapacity(uniqueCount * 2)
    if bucketCount < 4:
        bucketCount = 4
    offsets: [int], mut = []
    capacities: [int], mut = []
    seeds: [int], mut = []
    kinds: [int], mut = []
    slotKeys: [int], mut = []
    slotValues: [int], mut = []
    slotPresent: [int], mut = []
    for bucket in 0..bucketCount:
        bucketKeys: [int], mut = []
        bucketValues: [int], mut = []
        for position in 0..uniqueCount:
            key := uniqueKeys[position]
            if mixKey(key, 0, 0) % bucketCount == bucket:
                bucketKeys = [...bucketKeys, key]
                bucketValues = [...bucketValues, uniqueValues[position]]
        offset := sequenceCount(slotKeys)
        offsets = [...offsets, offset]
        if sequenceCount(bucketKeys) == 0:
            capacities = [...capacities, 0]
            seeds = [...seeds, 0]
            kinds = [...kinds, 0]
        else:
            choice := perfectHashChoice(bucketKeys)
            capacities = [...capacities, choice.perfectCapacity]
            seeds = [...seeds, choice.perfectSeed]
            kinds = [...kinds, choice.perfectKind]
            for position in 0..choice.perfectCapacity:
                slotKeys = [...slotKeys, 0]
                slotValues = [...slotValues, 0]
                slotPresent = [...slotPresent, 0]
            for item in 0..sequenceCount(bucketKeys):
                key := bucketKeys[item]
                pos := mixKey(key, choice.perfectSeed, choice.perfectKind) % choice.perfectCapacity
                index := offset + pos
                slotKeys = replaceItem(slotKeys, index, key)
                slotValues = replaceItem(slotValues, index, bucketValues[item])
                slotPresent = replaceItem(slotPresent, index, 1)
    result: PerfectIntMap = <
        perfectTag: 1
        perfectFirstSeed: 0
        perfectFirstKind: 0
        perfectBucketCount: bucketCount
        perfectBucketOffsets: offsets
        perfectBucketCapacities: capacities
        perfectBucketSeeds: seeds
        perfectBucketKinds: kinds
        perfectSlotKeys: slotKeys
        perfectSlotValues: slotValues
        perfectSlotPresent: slotPresent
        perfectCount: uniqueCount
    >
    return result

fn perfectIntMapSize(map: &PerfectIntMap) -> int:
    return map.perfectCount

fn perfectIntMapSlotCount(map: &PerfectIntMap) -> int:
    return sequenceCount(map.perfectSlotKeys)

fn perfectIntMapGet(map: &PerfectIntMap, key: int) -> int?:
    bucket := mixKey(key, map.perfectFirstSeed, map.perfectFirstKind) % map.perfectBucketCount
    capacity := map.perfectBucketCapacities[bucket]
    if capacity <= 0:
        return none
    position := mixKey(key, map.perfectBucketSeeds[bucket], map.perfectBucketKinds[bucket]) % capacity
    index := map.perfectBucketOffsets[bucket] + position
    if map.perfectSlotPresent[index] == 0:
        return none
    if map.perfectSlotKeys[index] != key:
        return none
    return map.perfectSlotValues[index]

fn perfectIntMapHas(map: &PerfectIntMap, key: int) -> bool:
    return match perfectIntMapGet(map, key):
        | none => false
        | found => true


// ── Explicit linear-probing names ──
//
// The base mutable open-addressing map above is the linear-probing variant.
// These aliases give the algorithm its explicit name without duplicating the
// implementation.

fn linearProbingIntMap() -> MutableIntMap:
    return mutableIntMap()

fn linearProbingIntMapWith(capacity: int, growthNumerator: int, growthDenominator: int, loadNumerator: int, loadDenominator: int, seed: int, hashKind: int) -> MutableIntMap:
    return mutableIntMapWith(capacity, growthNumerator, growthDenominator, loadNumerator, loadDenominator, seed, hashKind)

fn linearProbingIntMapPut(target: &mut MutableIntMap, key: int, value: int):
    mutableIntMapPut(target, key, value)

fn linearProbingIntMapGet(map: &MutableIntMap, key: int) -> int?:
    return mutableIntMapGet(map, key)

fn linearProbingIntMapHas(map: &MutableIntMap, key: int) -> bool:
    return mutableIntMapHas(map, key)

fn linearProbingIntMapRemove(target: &mut MutableIntMap, key: int):
    mutableIntMapRemove(target, key)

fn linearProbingIntMapSize(map: &MutableIntMap) -> int:
    return mutableIntMapSize(map)

fn linearProbingIntMapCapacity(map: &MutableIntMap) -> int:
    return mutableIntMapCapacity(map)

fn linearProbingIntMapClear(target: &mut MutableIntMap):
    mutableIntMapClear(target)
