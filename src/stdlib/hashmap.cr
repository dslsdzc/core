// === hashmap.cr ===
// Open-addressing integer hash map (int -> int).
//
// Capacity, growth ratio, load factor, hash seed and hash algorithm are all
// constructor parameters. The table uses linear probing with tombstones; keys
// and values live in raw cell buffers, occupancy is a byte per slot.
//
import byte_ops
import word_ops

type IntMap = <
    keys: string
    values: string
    used: string
    cap: int
    count: int
    growth_num: int
    growth_den: int
    load_num: int
    load_den: int
    seed: int
    hash_kind: int
>

// Smallest power of two greater than or equal to n; n <= 1 returns 1.
fn intMapNextPow2(n: int) -> int:
    c : ., mut = 1
    loop:
        if c >= n:
            return c
        c = c * 2
    return c

// Hash key to a 32-bit bucket selector. kind chooses the mixer; kind 3 is a
// deliberately weak seven-bucket hash used by the linear-probing tests.
fn intMapHash(key: int, seed: int, kind: int) -> int:
    x : ., mut = wordNorm(key + seed, 32)
    if kind == 0:
        // murmur3-style 32-bit finalizer (one round)
        x = wordXor(x, wordShr(x, 16, 32), 32)
        x = wordMul(x, 2246822519, 32)
        x = wordXor(x, wordShr(x, 13, 32), 32)
        x = wordMul(x, 3266489917, 32)
        return wordXor(x, wordShr(x, 16, 32), 32)
    if kind == 1:
        // golden-ratio multiply-xor
        x = wordMul(x, 2654435761, 32)
        return wordXor(x, wordShr(x, 16, 32), 32)
    if kind == 2:
        // deliberately weak identity-xor
        return wordXor(x, wordShr(x, 16, 32), 32)
    // kind 3: heavy collisions (7 buckets) for linear-probing tests
    return wordNorm(key, 32) % 7

// Build a larger table and reinsert every live entry. Tombstones are dropped,
// and count is rebuilt from the live entries. The configured growth ratio
// applies first; if it does not increase capacity, the table doubles.
fn intMapGrow(m: IntMap) -> IntMap:
    old_cap := m.cap
    old_keys := m.keys
    old_values := m.values
    old_used := m.used
    next_slot : ., mut = 0
    if m.growth_den > 0:
        next_slot = old_cap * m.growth_num / m.growth_den
    if next_slot <= old_cap:
        next_slot = old_cap * 2
    new_cap := intMapNextPow2(next_slot)
    keys := alloc(new_cap * 8)
    values := alloc(new_cap * 8)
    used := alloc(new_cap + 1)
    i : ., mut = 0
    loop:
        if i >= new_cap:
            break
        byteStore(used, i, 0)
        i = i + 1
    byteStore(used, new_cap, 0)
    out := <keys: keys, values: values, used: used, cap: new_cap, count: 0, growth_num: m.growth_num, growth_den: m.growth_den, load_num: m.load_num, load_den: m.load_den, seed: m.seed, hash_kind: m.hash_kind>
    i = 0
    loop:
        if i >= old_cap:
            break
        if byteLoad(old_used, i) == 1:
            k := cell_load(old_keys, i * 8)
            v := cell_load(old_values, i * 8)
            slot := out.findSlot(k)
            if slot >= 0:
                cell_store(out.keys, slot * 8, k)
                cell_store(out.values, slot * 8, v)
                byteStore(out.used, slot, 1)
                out.count = out.count + 1
        i = i + 1
    return out

// Allocate a map with at least initial_cap buckets, rounded up to a power of
// two and clamped to 4. growth_num/growth_den control resizing, and
// load_num/load_den control the maximum fill ratio before a grow.
@[!pub]
fn intMapWith(initial_cap: int, growth_num: int, growth_den: int, load_num: int, load_den: int, seed: int, hash_kind: int) -> IntMap:
    cap : ., mut = intMapNextPow2(initial_cap)
    if cap < 4:
        cap = 4
    keys := alloc(cap * 8)
    values := alloc(cap * 8)
    used := alloc(cap + 1)
    i : ., mut = 0
    loop:
        if i >= cap:
            break
        byteStore(used, i, 0)
        i = i + 1
    byteStore(used, cap, 0)
    return <keys: keys, values: values, used: used, cap: cap, count: 0, growth_num: growth_num, growth_den: growth_den, load_num: load_num, load_den: load_den, seed: seed, hash_kind: hash_kind>

// Default map: 16 buckets, 2x growth, 3/4 load factor, kind 0 hash.
@[!pub]
fn intMap() -> IntMap:
    return intMapWith(16, 2, 1, 3, 4, 0, 0)

impl IntMap:
    // Return the slot holding key, or -1. An empty slot ends the probe;
    // tombstones are skipped.
    fn findKey(&this, key: int) -> int:
        idx : ., mut = intMapHash(key, this.seed, this.hash_kind) % this.cap
        i : ., mut = 0
        loop:
            if i >= this.cap:
                return -1
            st := byteLoad(this.used, idx)
            if st == 0:
                return -1
            if st == 1 && cell_load(this.keys, idx * 8) == key:
                return idx
            idx = (idx + 1) % this.cap
            i = i + 1
        return -1

    // Return a slot for insertion or update. The first tombstone is reused; an
    // empty slot ends the probe. Returns -1 when the table is full and has no
    // tombstone.
    fn findSlot(&this, key: int) -> int:
        idx : ., mut = intMapHash(key, this.seed, this.hash_kind) % this.cap
        tomb : ., mut = -1
        i : ., mut = 0
        loop:
            if i >= this.cap:
                if tomb >= 0:
                    return tomb
                return -1
            st := byteLoad(this.used, idx)
            if st == 0:
                if tomb >= 0:
                    return tomb
                return idx
            if st == 2:
                if tomb < 0:
                    tomb = idx
            else:
                if cell_load(this.keys, idx * 8) == key:
                    return idx
            idx = (idx + 1) % this.cap
            i = i + 1
        return tomb

    // Insert or update. Grow before inserting when the next entry would exceed
    // the load factor; a zero load_den is treated as 1.
    @[!pub]
    fn put(&mut this, key: int, value: int):
        if this.load_den <= 0:
            this.load_den = 1
        if (this.count + 1) * this.load_den > this.cap * this.load_num:
            grown := intMapGrow(this)
            this.keys = grown.keys
            this.values = grown.values
            this.used = grown.used
            this.cap = grown.cap
            this.count = grown.count
        slot := this.findSlot(key)
        if slot < 0:
            return
        st := byteLoad(this.used, slot)
        cell_store(this.values, slot * 8, value)
        if st != 1:
            cell_store(this.keys, slot * 8, key)
            byteStore(this.used, slot, 1)
            this.count = this.count + 1

    // Return 0 for a missing key. The map cannot distinguish a missing key from
    // a stored value of 0.
    @[!pub]
    fn get(&this, key: int) -> int:
        slot := this.findKey(key)
        if slot < 0:
            return 0
        return cell_load(this.values, slot * 8)

    @[!pub]
    fn has(&this, key: int) -> bool:
        return this.findKey(key) >= 0

    // Mark the slot as a tombstone so later probes keep going; decrement count.
    @[!pub]
    fn remove(&mut this, key: int):
        slot := this.findKey(key)
        if slot >= 0:
            byteStore(this.used, slot, 2)
            this.count = this.count - 1

    @[!pub]
    fn size(&this) -> int:
        return this.count

    @[!pub]
    fn capacity(&this) -> int:
        return this.cap

    // Mark every bucket empty and reset count. Key and value cells are left
    // untouched because occupancy controls lookup.
    @[!pub]
    fn clear(&mut this):
        i : ., mut = 0
        loop:
            if i >= this.cap:
                break
            byteStore(this.used, i, 0)
            i = i + 1
        this.count = 0
