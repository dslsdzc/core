// === scratch.cr ===
// A table of integers being built up: the construction form for tables a pass fills in as it walks.
//
// Why a separate type at all. Sequences are values, so `t = [...t, x]` reads as "produce a new sequence"; a pass that grows
// a table once per instruction would like that to be cheap. The language leaves that to the implementation
// (§3.10: construction does not promise in-place modification or a particular complexity, and an implementation may reuse
// buffers), so this type is the *use* side of that allowance: append, set, read by index, and convert to a sequence once at
// the boundary.
//
// What this type deliberately is not: a byte buffer with a capacity. Capacity, offsets and word widths are the memory
// model's business; a compiler pass that owned them would be implementing storage instead of describing data. Here the
// storage is a sequence, and every operation is a sequence operation.

// An integer table under construction. An absent cell is `none`, which is how a sparse table is represented without a
// sentinel value that a caller could confuse with data.
type IntTable = <
    values: [int?]
    count: int
>

@[!pub]
fn newIntTable() -> IntTable:
    return <values: [], count: 0>

@[!pub]
fn intTableCount(table: &IntTable) -> int:
    return table.count

// Append one value and return its index.
@[!pub]
fn intTableAppend(table: &mut IntTable, value: int) -> int:
    index := table.count
    table.values = [...table.values, value]
    table.count = index + 1
    return index

// Write a value by index, filling any gap with absent cells. A sparse write is why the gap is filled rather than left
// undefined: the table's length must stay equal to the highest index written plus one.
//
// The write is a replacement of one slot, not a rebuild: the table is edited by the
// same generic replace a caller would use, and an extension past the end is the only
// case that appends. A rebuild by appending one cell at a time was quadratic on every
// write, and this is called once per node definition.
@[!pub]
fn intTableSet(table: &mut IntTable, index: int, value: int):
    if index < 0:
        return
    values := table.values
    count := sequenceCount(values)
    if index < count:
        table.values = replaceItem(values, index, value)
    else:
        filler := noneRun(index - count)
        table.values = [...values, ...filler, value]
    if index >= table.count:
        table.count = index + 1

// `count` absent cells, built by doubling so a gap costs O(count) copies and
// O(log count) allocations.
fn noneRun(count: int) -> [int?]:
    if count <= 0:
        return []
    if count == 1:
        return [none]
    half := noneRun(count / 2)
    if count % 2 == 0:
        return [...half, ...half]
    return [...half, ...half, none]

// The value at an index, or `none` when the index is outside the table or the cell was never written.
@[!pub]
fn intTableGet(table: &IntTable, index: int) -> int?:
    if index < 0 || index >= sequenceCount(table.values):
        return none
    return table.values[index]

@[!pub]
fn intTableReset(table: &mut IntTable):
    table.values = []
    table.count = 0

// The table as a sequence, at the boundary where a value is needed.
@[!pub]
fn intTableToSequence(table: &IntTable) -> [int?]:
    return table.values
