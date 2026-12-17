// === backend_arrays.cr ===
// Capacity growth for the backend's index-addressed tables.
//
// Every table is a byte image with one row per index. Growth has one rule:
// double the capacity, raise it to the table's minimum, and keep at least
// `minimum` spare rows beyond the requested index. The grown image is zeroed
// before the old rows are copied, so an index that was never written reads as 0
// rather than depending on the allocator's fill.

// Checked size arithmetic. Table sizes are products/sums of counts that come
// from the input program; these helpers make the non-overflow precondition
// explicit instead of relying on the caller not to exceed the range.
MAX_SIZE : int = 9223372036854775807

fn checkedAdd(a: int, b: int) -> int:
    #check(a >= 0)
    #check(b >= 0)
    #check(a <= MAX_SIZE - b)
    return a + b

fn checkedMul(a: int, b: int) -> int:
    #check(a >= 0)
    #check(b > 0)
    #check(a <= MAX_SIZE / b)
    return a * b

type GrownTable = <
    bytes: string
    capacity: int
>

// Capacity rule for growth: double, raise to the table minimum, then raise again
// when the requested index plus the spare margin does not fit.
fn grownCapacity(capacity: int, needed: int, minimum: int) -> int:
    #check(capacity >= 0)
    #check(needed >= 0)
    #check(minimum > 0)
    doubled := checkedMul(capacity, 2)
    floor := if doubled > minimum => doubled else => minimum
    margin := checkedAdd(needed, minimum)
    return if margin > floor => margin else => floor

// Allocate a larger image, zero it, then copy the old rows.
fn grownTable(bytes: string, capacity: int, needed: int, rowBytes: int, minimum: int) -> GrownTable:
    #check(rowBytes > 0)
    chosen := grownCapacity(capacity, needed, minimum)
    bytesTotal := checkedMul(chosen, rowBytes)
    grown: string = alloc(bytesTotal)
    byteFill(grown, 0, bytesTotal, 0)
    byteCopy(bytes, 0, grown, 0, checkedMul(capacity, rowBytes))
    return <bytes: grown, capacity: chosen>

// Grow `bytes` so index `needed` is addressable. `rowBytes` is one row's size;
// `minimum` is both the initial capacity floor and the spare-row margin.
fn growTable(bytes: string, capacity: int, needed: int, rowBytes: int, minimum: int) -> GrownTable:
    #check(capacity >= 0)
    #check(needed >= 0)
    #check(rowBytes > 0)
    #check(minimum > 0)
    #ensure(match result: | Ok(table) => table.capacity > needed)
    return match needed < capacity:
        | true => <bytes: bytes, capacity: capacity>
        | false => grownTable(bytes, capacity, needed, rowBytes, minimum)

fn growIsGlobal(backend: &mut X86Backend, needed: int):
    grown := growTable(backend.isGlobal, backend.isGlobalCap, needed, 8, 128)
    backend.isGlobal = grown.bytes
    backend.isGlobalCap = grown.capacity

// The is-global table is indexed by IR variable id. Reserve one row per variable
// first, then mark the rows listed in the global table.
fn x86MarkGlobals(backend: &mut X86Backend):
    growIsGlobal(backend, backendVarCount(&backend.program))
    for globalIndex in 0..backendGlobalCount(&backend.program):
        globalVariable := backendGlobalVarAt(&backend.program, globalIndex)
        if globalVariable >= 0:
            // Defensive: a global id outside the variable count must not write
            // past the table even though the invariant says it cannot happen.
            growIsGlobal(backend, checkedAdd(globalVariable, 1))
            encodeField(backend.isGlobal, globalVariable * 8, 1, littleEndianField(8))

fn growGlobalOff(backend: &mut X86Backend, needed: int):
    grown := growTable(backend.globalOffsets, backend.globalOffsetsCap, needed, 8, 128)
    backend.globalOffsets = grown.bytes
    backend.globalOffsetsCap = grown.capacity

// OPT_KEY_REG_ASSIGN block layout: key@0, data length@4, count@8, pairs@12.
// A pair holds var@+12 and reg@+16, eight bytes apart. The data length counts
// the count word plus the pairs, and the block ends at OPT_META_STRIDE.
OPT_META_HEADER_SIZE : int = 8
OPT_META_DATA_LIMIT : int = OPT_META_STRIDE - OPT_META_HEADER_SIZE
OPT_META_LENGTH_OFF : int = 4
OPT_META_COUNT_OFF : int = 8
OPT_META_PAIRS_OFF : int = 12
OPT_META_PAIR_STRIDE : int = 8

fn growOptMeta(backend: &mut X86Backend, needed: int):
    grown := growTable(backend.optMeta, backend.optMetaCap, needed, OPT_META_STRIDE, 64)
    backend.optMeta = grown.bytes
    backend.optMetaCap = grown.capacity

fn optMetaBlockOffset(block: int) -> int:
    return block * OPT_META_STRIDE

fn optMetaKey(backend: &X86Backend, block: int) -> int:
    return decodeField(backend.optMeta, optMetaBlockOffset(block), littleEndianField(4))

fn optMetaDataLength(backend: &X86Backend, block: int) -> int:
    return decodeField(backend.optMeta, optMetaBlockOffset(block) + OPT_META_LENGTH_OFF, littleEndianField(4))

fn optMetaCount(backend: &X86Backend, block: int) -> int:
    return decodeField(backend.optMeta, optMetaBlockOffset(block) + OPT_META_COUNT_OFF, littleEndianField(4))

fn optMetaPairVarOffset(block: int, pair: int) -> int:
    return optMetaBlockOffset(block) + OPT_META_PAIRS_OFF + pair * OPT_META_PAIR_STRIDE

fn optMetaPairRegOffset(block: int, pair: int) -> int:
    return optMetaPairVarOffset(block, pair) + 4

fn optMetaPairVar(backend: &X86Backend, block: int, pair: int) -> int:
    return decodeField(backend.optMeta, optMetaPairVarOffset(block, pair), littleEndianField(4))

fn optMetaPairReg(backend: &X86Backend, block: int, pair: int) -> int:
    return decodeField(backend.optMeta, optMetaPairRegOffset(block, pair), littleEndianField(4))

fn optMetaSetDataLength(backend: &mut X86Backend, block: int, length: int):
    encodeField(backend.optMeta, optMetaBlockOffset(block) + OPT_META_LENGTH_OFF, length, littleEndianField(4))

fn optMetaSetCount(backend: &mut X86Backend, block: int, count: int):
    encodeField(backend.optMeta, optMetaBlockOffset(block) + OPT_META_COUNT_OFF, count, littleEndianField(4))

fn optMetaSetPairVar(backend: &mut X86Backend, block: int, pair: int, variable: int):
    encodeField(backend.optMeta, optMetaPairVarOffset(block, pair), variable, littleEndianField(4))

fn optMetaSetPairReg(backend: &mut X86Backend, block: int, pair: int, register: int):
    encodeField(backend.optMeta, optMetaPairRegOffset(block, pair), register, littleEndianField(4))

fn optMetaCopyBlock(backend: &mut X86Backend, dest: int, source: int):
    for word in 0..OPT_META_STRIDE / 8:
        encodeField(backend.optMeta, optMetaBlockOffset(dest) + word * 8, decodeField(backend.optMeta, optMetaBlockOffset(source) + word * 8, signedLittleEndianField(8)), littleEndianField(8))

// Function-offset row layout: node id, code offset.
FUNC_OFFSET_STRIDE : int = 16
FUNC_OFFSET_NODE : int = 0
FUNC_OFFSET_PC : int = 8

fn funcOffNodeAt(backend: &X86Backend, index: int) -> int:
    return decodeField(backend.funcOffsets, index * FUNC_OFFSET_STRIDE + FUNC_OFFSET_NODE, signedLittleEndianField(8))

fn funcOffPcAt(backend: &X86Backend, index: int) -> int:
    return decodeField(backend.funcOffsets, index * FUNC_OFFSET_STRIDE + FUNC_OFFSET_PC, signedLittleEndianField(8))

fn funcOffSetNode(backend: &mut X86Backend, index: int, node: int):
    encodeField(backend.funcOffsets, index * FUNC_OFFSET_STRIDE + FUNC_OFFSET_NODE, node, littleEndianField(8))

fn funcOffSetPc(backend: &mut X86Backend, index: int, offset: int):
    encodeField(backend.funcOffsets, index * FUNC_OFFSET_STRIDE + FUNC_OFFSET_PC, offset, littleEndianField(8))

fn growFuncOffsets(backend: &mut X86Backend, needed: int):
    grown := growTable(backend.funcOffsets, backend.funcOffsetsCap, needed, 16, 64)
    backend.funcOffsets = grown.bytes
    backend.funcOffsetsCap = grown.capacity

fn growFuncCp(backend: &mut X86Backend, needed: int):
    grown := growTable(backend.funcCodePositions, backend.funcCodePositionsCap, needed, 8, 64)
    backend.funcCodePositions = grown.bytes
    backend.funcCodePositionsCap = grown.capacity

fn growFuncCodeSz(backend: &mut X86Backend, needed: int):
    grown := growTable(backend.funcCodeSizes, backend.funcCodeSizesCap, needed, 8, 64)
    backend.funcCodeSizes = grown.bytes
    backend.funcCodeSizesCap = grown.capacity

fn growLabelAbs(backend: &mut X86Backend, needed: int):
    grown := growTable(backend.labelAbs, backend.labelAbsCap, needed, 8, 64)
    backend.labelAbs = grown.bytes
    backend.labelAbsCap = grown.capacity
