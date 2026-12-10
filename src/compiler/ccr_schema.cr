// === ccr_schema.cr ===
// Record layouts shared by .ccr serialization and the in-memory tables that
// feed it. These constants describe the carrier, not the target machine.

// Type-term entry: six 8-byte fields in memory.
ESZ_TYPE_TERM : int = 48
ESZ_TYPE_TERM_DISK : int = 40
OFF_TT_TAG : int = 0
OFF_TT_A : int = 8
OFF_TT_B : int = 16
OFF_TT_C : int = 24
OFF_TT_D : int = 32
OFF_TT_HASH : int = 40

// Optimization metadata record: header plus up to five register pairs.
// Method-table rows: type name, method name, mangled symbol.
METHOD_ROW_STRIDE : int = 32
METHOD_ROW_TYPE : int = 0
METHOD_ROW_NAME : int = 8
METHOD_ROW_MANGLED : int = 16
METHOD_ROW_LIBRARY : int = 24

// File-table rows: name id, path string, source-map id.
FILE_ROW_STRIDE : int = 24
FILE_ROW_NAME : int = 0
FILE_ROW_PATH : int = 8
FILE_ROW_SOURCE_MAP : int = 16

// Module-table rows: alias name, file name id, path string.
MOD_ROW_STRIDE : int = 24
MOD_ROW_ALIAS : int = 0
MOD_ROW_FILE : int = 8
MOD_ROW_PATH : int = 16

PLUGIN_TAG_ROW_STRIDE : int = 24
PLUGIN_RTYPE_ROW_STRIDE : int = 24
PLUGIN_ROW_NAMESPACE : int = 0
PLUGIN_ROW_NAME : int = 8
PLUGIN_ROW_DATA : int = 16
OPEN_DOC_ROW_STRIDE : int = 24
OPEN_DOC_PATH : int = 0
OPEN_DOC_SOURCE : int = 8
OPEN_DOC_LENGTH : int = 16
PURITY_INST_ROW_STRIDE : int = 24
PURITY_INST_SOURCE : int = 0
PURITY_INST_TYPE_ARGS : int = 8
PURITY_INST_INSTANCE : int = 16
REGION_LABEL_ROW_STRIDE : int = 32
REGION_LABEL_NODE : int = 0
REGION_LABEL_LABELS : int = 8
REGION_LABEL_FUNCTION : int = 16
REGION_LABEL_PARENT : int = 24

fn methodEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.methods.methodCount:
        return
    if needed > state.methods.methodCapacity:
        ncap: mut = state.methods.methodCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * METHOD_ROW_STRIDE)
        byteCopy(state.methods.methodBytes, 0, nb, 0, state.methods.methodCapacity * METHOD_ROW_STRIDE)
        state.methods.methodBytes = nb
        state.methods.methodCapacity = ncap
    state.methods.methodCount = needed

fn methodRowType(state: &CompilerState, index: int) -> int:
    return decodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_TYPE, signedLittleEndianField(8))

fn methodRowSetType(state: &mut CompilerState, index: int, value: int):
    methodEnsure(state, index)
    encodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_TYPE, value, littleEndianField(8))

fn methodRowName(state: &CompilerState, index: int) -> int:
    return decodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_NAME, signedLittleEndianField(8))

fn methodRowSetName(state: &mut CompilerState, index: int, value: int):
    methodEnsure(state, index)
    encodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_NAME, value, littleEndianField(8))

fn methodRowMangled(state: &CompilerState, index: int) -> int:
    return decodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_MANGLED, signedLittleEndianField(8))

fn methodRowSetMangled(state: &mut CompilerState, index: int, value: int):
    methodEnsure(state, index)
    encodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_MANGLED, value, littleEndianField(8))

fn methodRowLibrary(state: &CompilerState, index: int) -> int:
    return decodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_LIBRARY, signedLittleEndianField(8))

fn methodRowSetLibrary(state: &mut CompilerState, index: int, value: int):
    methodEnsure(state, index)
    encodeField(state.methods.methodBytes, index * METHOD_ROW_STRIDE + METHOD_ROW_LIBRARY, value, littleEndianField(8))

fn fileEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.files.fileCount:
        return
    if needed > state.files.fileCapacity:
        ncap: mut = state.files.fileCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * FILE_ROW_STRIDE)
        byteCopy(state.files.fileBytes, 0, nb, 0, state.files.fileCapacity * FILE_ROW_STRIDE)
        state.files.fileBytes = nb
        state.files.fileCapacity = ncap
    state.files.fileCount = needed
    // The typed text column grows with the row table: a row added here must be
    // addressable by the same index through both.
    while sequenceCount(state.files.filePaths) < needed:
        state.files.filePaths = [...state.files.filePaths, ""]

fn fileRowName(state: &CompilerState, index: int) -> int:
    return decodeField(state.files.fileBytes, index * FILE_ROW_STRIDE + FILE_ROW_NAME, signedLittleEndianField(8))

fn fileRowSetName(state: &mut CompilerState, index: int, value: int):
    fileEnsure(state, index)
    encodeField(state.files.fileBytes, index * FILE_ROW_STRIDE + FILE_ROW_NAME, value, littleEndianField(8))

fn fileRowPath(state: &CompilerState, index: int) -> string:
    return state.files.filePaths[index]

fn fileRowSetPath(state: &mut CompilerState, index: int, value: string):
    fileEnsure(state, index)
    state.files.filePaths = replaceItem(state.files.filePaths, index, value)

fn fileRowSourceMap(state: &CompilerState, index: int) -> int:
    return decodeField(state.files.fileBytes, index * FILE_ROW_STRIDE + FILE_ROW_SOURCE_MAP, signedLittleEndianField(8))

fn fileRowSetSourceMap(state: &mut CompilerState, index: int, value: int):
    fileEnsure(state, index)
    encodeField(state.files.fileBytes, index * FILE_ROW_STRIDE + FILE_ROW_SOURCE_MAP, value, littleEndianField(8))

fn modEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.mods.moduleCount:
        return
    if needed > state.mods.moduleCapacity:
        ncap: mut = state.mods.moduleCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * MOD_ROW_STRIDE)
        byteCopy(state.mods.moduleBytes, 0, nb, 0, state.mods.moduleCapacity * MOD_ROW_STRIDE)
        state.mods.moduleBytes = nb
        state.mods.moduleCapacity = ncap
    state.mods.moduleCount = needed
    while sequenceCount(state.mods.modulePaths) < needed:
        state.mods.modulePaths = [...state.mods.modulePaths, ""]

fn modRowAlias(state: &CompilerState, index: int) -> int:
    return decodeField(state.mods.moduleBytes, index * MOD_ROW_STRIDE + MOD_ROW_ALIAS, signedLittleEndianField(8))

fn modRowSetAlias(state: &mut CompilerState, index: int, value: int):
    modEnsure(state, index)
    encodeField(state.mods.moduleBytes, index * MOD_ROW_STRIDE + MOD_ROW_ALIAS, value, littleEndianField(8))

fn modRowFile(state: &CompilerState, index: int) -> int:
    return decodeField(state.mods.moduleBytes, index * MOD_ROW_STRIDE + MOD_ROW_FILE, signedLittleEndianField(8))

fn modRowSetFile(state: &mut CompilerState, index: int, value: int):
    modEnsure(state, index)
    encodeField(state.mods.moduleBytes, index * MOD_ROW_STRIDE + MOD_ROW_FILE, value, littleEndianField(8))

fn modRowPath(state: &CompilerState, index: int) -> string:
    return state.mods.modulePaths[index]

fn modRowSetPath(state: &mut CompilerState, index: int, value: string):
    modEnsure(state, index)
    state.mods.modulePaths = replaceItem(state.mods.modulePaths, index, value)

fn pluginTagEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.pluginTags.pluginTagCount:
        return
    if needed > state.pluginTags.pluginTagCapacity:
        ncap: mut = state.pluginTags.pluginTagCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * PLUGIN_TAG_ROW_STRIDE)
        byteCopy(state.pluginTags.pluginTagBytes, 0, nb, 0, state.pluginTags.pluginTagCapacity * PLUGIN_TAG_ROW_STRIDE)
        state.pluginTags.pluginTagBytes = nb
        state.pluginTags.pluginTagCapacity = ncap
    state.pluginTags.pluginTagCount = needed

fn pluginTagRowNamespace(state: &CompilerState, index: int) -> int:
    return decodeField(state.pluginTags.pluginTagBytes, index * PLUGIN_TAG_ROW_STRIDE + PLUGIN_ROW_NAMESPACE, signedLittleEndianField(8))

fn pluginTagRowSetNamespace(state: &mut CompilerState, index: int, value: int):
    pluginTagEnsure(state, index)
    encodeField(state.pluginTags.pluginTagBytes, index * PLUGIN_TAG_ROW_STRIDE + PLUGIN_ROW_NAMESPACE, value, littleEndianField(8))

fn pluginTagRowName(state: &CompilerState, index: int) -> int:
    return decodeField(state.pluginTags.pluginTagBytes, index * PLUGIN_TAG_ROW_STRIDE + PLUGIN_ROW_NAME, signedLittleEndianField(8))

fn pluginTagRowSetName(state: &mut CompilerState, index: int, value: int):
    pluginTagEnsure(state, index)
    encodeField(state.pluginTags.pluginTagBytes, index * PLUGIN_TAG_ROW_STRIDE + PLUGIN_ROW_NAME, value, littleEndianField(8))

fn pluginTagRowData(state: &CompilerState, index: int) -> int:
    return decodeField(state.pluginTags.pluginTagBytes, index * PLUGIN_TAG_ROW_STRIDE + PLUGIN_ROW_DATA, signedLittleEndianField(8))

fn pluginTagRowSetData(state: &mut CompilerState, index: int, value: int):
    pluginTagEnsure(state, index)
    encodeField(state.pluginTags.pluginTagBytes, index * PLUGIN_TAG_ROW_STRIDE + PLUGIN_ROW_DATA, value, littleEndianField(8))

fn pluginRtypeEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.pluginRtypes.pluginRtypeCount:
        return
    if needed > state.pluginRtypes.pluginRtypeCapacity:
        ncap: mut = state.pluginRtypes.pluginRtypeCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * PLUGIN_RTYPE_ROW_STRIDE)
        byteCopy(state.pluginRtypes.pluginRtypeBytes, 0, nb, 0, state.pluginRtypes.pluginRtypeCapacity * PLUGIN_RTYPE_ROW_STRIDE)
        state.pluginRtypes.pluginRtypeBytes = nb
        state.pluginRtypes.pluginRtypeCapacity = ncap
    state.pluginRtypes.pluginRtypeCount = needed

fn pluginRtypeRowNamespace(state: &CompilerState, index: int) -> int:
    return decodeField(state.pluginRtypes.pluginRtypeBytes, index * PLUGIN_RTYPE_ROW_STRIDE + PLUGIN_ROW_NAMESPACE, signedLittleEndianField(8))

fn pluginRtypeRowSetNamespace(state: &mut CompilerState, index: int, value: int):
    pluginRtypeEnsure(state, index)
    encodeField(state.pluginRtypes.pluginRtypeBytes, index * PLUGIN_RTYPE_ROW_STRIDE + PLUGIN_ROW_NAMESPACE, value, littleEndianField(8))

fn pluginRtypeRowName(state: &CompilerState, index: int) -> int:
    return decodeField(state.pluginRtypes.pluginRtypeBytes, index * PLUGIN_RTYPE_ROW_STRIDE + PLUGIN_ROW_NAME, signedLittleEndianField(8))

fn pluginRtypeRowSetName(state: &mut CompilerState, index: int, value: int):
    pluginRtypeEnsure(state, index)
    encodeField(state.pluginRtypes.pluginRtypeBytes, index * PLUGIN_RTYPE_ROW_STRIDE + PLUGIN_ROW_NAME, value, littleEndianField(8))

fn pluginRtypeRowData(state: &CompilerState, index: int) -> int:
    return decodeField(state.pluginRtypes.pluginRtypeBytes, index * PLUGIN_RTYPE_ROW_STRIDE + PLUGIN_ROW_DATA, signedLittleEndianField(8))

fn pluginRtypeRowSetData(state: &mut CompilerState, index: int, value: int):
    pluginRtypeEnsure(state, index)
    encodeField(state.pluginRtypes.pluginRtypeBytes, index * PLUGIN_RTYPE_ROW_STRIDE + PLUGIN_ROW_DATA, value, littleEndianField(8))

fn openDocEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.openDocs.openDocCount:
        return
    if needed > state.openDocs.openDocCapacity:
        ncap: mut = state.openDocs.openDocCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * OPEN_DOC_ROW_STRIDE)
        byteCopy(state.openDocs.openDocBytes, 0, nb, 0, state.openDocs.openDocCapacity * OPEN_DOC_ROW_STRIDE)
        state.openDocs.openDocBytes = nb
        state.openDocs.openDocCapacity = ncap
    state.openDocs.openDocCount = needed
    while sequenceCount(state.openDocs.openDocPaths) < needed:
        state.openDocs.openDocPaths = [...state.openDocs.openDocPaths, ""]
    while sequenceCount(state.openDocs.openDocSources) < needed:
        state.openDocs.openDocSources = [...state.openDocs.openDocSources, ""]

fn openDocRowPath(state: &CompilerState, index: int) -> string:
    return state.openDocs.openDocPaths[index]

fn openDocRowSetPath(state: &mut CompilerState, index: int, value: string):
    openDocEnsure(state, index)
    state.openDocs.openDocPaths = replaceItem(state.openDocs.openDocPaths, index, value)

fn openDocRowSource(state: &CompilerState, index: int) -> string:
    return state.openDocs.openDocSources[index]

fn openDocRowSetSource(state: &mut CompilerState, index: int, value: string):
    openDocEnsure(state, index)
    state.openDocs.openDocSources = replaceItem(state.openDocs.openDocSources, index, value)

fn openDocRowLength(state: &CompilerState, index: int) -> int:
    return decodeField(state.openDocs.openDocBytes, index * OPEN_DOC_ROW_STRIDE + OPEN_DOC_LENGTH, signedLittleEndianField(8))

fn openDocRowSetLength(state: &mut CompilerState, index: int, value: int):
    openDocEnsure(state, index)
    encodeField(state.openDocs.openDocBytes, index * OPEN_DOC_ROW_STRIDE + OPEN_DOC_LENGTH, value, littleEndianField(8))

fn purityInstEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.purityInstances.purityInstCount:
        return
    if needed > state.purityInstances.purityInstCapacity:
        ncap: mut = state.purityInstances.purityInstCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * PURITY_INST_ROW_STRIDE)
        byteCopy(state.purityInstances.purityInstBytes, 0, nb, 0, state.purityInstances.purityInstCapacity * PURITY_INST_ROW_STRIDE)
        state.purityInstances.purityInstBytes = nb
        state.purityInstances.purityInstCapacity = ncap
    state.purityInstances.purityInstCount = needed

fn purityInstRowSource(state: &CompilerState, index: int) -> int:
    return decodeField(state.purityInstances.purityInstBytes, index * PURITY_INST_ROW_STRIDE + PURITY_INST_SOURCE, signedLittleEndianField(8))

fn purityInstRowSetSource(state: &mut CompilerState, index: int, value: int):
    purityInstEnsure(state, index)
    encodeField(state.purityInstances.purityInstBytes, index * PURITY_INST_ROW_STRIDE + PURITY_INST_SOURCE, value, littleEndianField(8))

fn purityInstRowTypeArgs(state: &CompilerState, index: int) -> int:
    return decodeField(state.purityInstances.purityInstBytes, index * PURITY_INST_ROW_STRIDE + PURITY_INST_TYPE_ARGS, signedLittleEndianField(8))

fn purityInstRowSetTypeArgs(state: &mut CompilerState, index: int, value: int):
    purityInstEnsure(state, index)
    encodeField(state.purityInstances.purityInstBytes, index * PURITY_INST_ROW_STRIDE + PURITY_INST_TYPE_ARGS, value, littleEndianField(8))

fn purityInstRowInstance(state: &CompilerState, index: int) -> int:
    return decodeField(state.purityInstances.purityInstBytes, index * PURITY_INST_ROW_STRIDE + PURITY_INST_INSTANCE, signedLittleEndianField(8))

fn purityInstRowSetInstance(state: &mut CompilerState, index: int, value: int):
    purityInstEnsure(state, index)
    encodeField(state.purityInstances.purityInstBytes, index * PURITY_INST_ROW_STRIDE + PURITY_INST_INSTANCE, value, littleEndianField(8))

fn regionLabelEnsure(state: &mut CompilerState, index: int):
    needed := index + 1
    if needed <= state.regionLabels.regionLabelCount:
        return
    if needed > state.regionLabels.regionLabelCapacity:
        ncap: mut = state.regionLabels.regionLabelCapacity * 2
        if ncap < 16:
            ncap = 16
        if ncap < needed:
            ncap = needed + 16
        nb := alloc(ncap * REGION_LABEL_ROW_STRIDE)
        byteCopy(state.regionLabels.regionLabelBytes, 0, nb, 0, state.regionLabels.regionLabelCapacity * REGION_LABEL_ROW_STRIDE)
        state.regionLabels.regionLabelBytes = nb
        state.regionLabels.regionLabelCapacity = ncap
    state.regionLabels.regionLabelCount = needed

fn regionLabelRowNode(state: &CompilerState, index: int) -> int:
    return decodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_NODE, signedLittleEndianField(8))

fn regionLabelRowSetNode(state: &mut CompilerState, index: int, value: int):
    regionLabelEnsure(state, index)
    encodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_NODE, value, littleEndianField(8))

fn regionLabelRowLabels(state: &CompilerState, index: int) -> int:
    return decodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_LABELS, signedLittleEndianField(8))

fn regionLabelRowSetLabels(state: &mut CompilerState, index: int, value: int):
    regionLabelEnsure(state, index)
    encodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_LABELS, value, littleEndianField(8))

fn regionLabelRowFunction(state: &CompilerState, index: int) -> int:
    return decodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_FUNCTION, signedLittleEndianField(8))

fn regionLabelRowSetFunction(state: &mut CompilerState, index: int, value: int):
    regionLabelEnsure(state, index)
    encodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_FUNCTION, value, littleEndianField(8))

fn regionLabelRowParent(state: &CompilerState, index: int) -> int:
    return decodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_PARENT, signedLittleEndianField(8))

fn regionLabelRowSetParent(state: &mut CompilerState, index: int, value: int):
    regionLabelEnsure(state, index)
    encodeField(state.regionLabels.regionLabelBytes, index * REGION_LABEL_ROW_STRIDE + REGION_LABEL_PARENT, value, littleEndianField(8))

fn methodRowSet(state: &mut CompilerState, index: int, type_ni: int, method_ni: int, mangled_ni: int):
    methodEnsure(state, index)
    methodRowSetType(state, index, type_ni)
    methodRowSetName(state, index, method_ni)
    methodRowSetMangled(state, index, mangled_ni)
fn fileRowSet(state: &mut CompilerState, index: int, name_ni: int, path: string, source_map: int):
    fileEnsure(state, index)
    fileRowSetName(state, index, name_ni)
    fileRowSetPath(state, index, path)
    fileRowSetSourceMap(state, index, source_map)
fn modRowSet(state: &mut CompilerState, index: int, alias_ni: int, file_ni: int, path: string):
    modEnsure(state, index)
    modRowSetAlias(state, index, alias_ni)
    modRowSetFile(state, index, file_ni)
    modRowSetPath(state, index, path)
fn pluginTagSet(state: &mut CompilerState, index: int, namespace: int, name: int, data: int):
    pluginTagEnsure(state, index)
    pluginTagRowSetNamespace(state, index, namespace)
    pluginTagRowSetName(state, index, name)
    pluginTagRowSetData(state, index, data)
fn pluginRtypeSet(state: &mut CompilerState, index: int, namespace: int, name: int, data: int):
    pluginRtypeEnsure(state, index)
    pluginRtypeRowSetNamespace(state, index, namespace)
    pluginRtypeRowSetName(state, index, name)
    pluginRtypeRowSetData(state, index, data)
fn purityInstSet(state: &mut CompilerState, index: int, source: int, type_args: int, instance: int):
    purityInstEnsure(state, index)
    purityInstRowSetSource(state, index, source)
    purityInstRowSetTypeArgs(state, index, type_args)
    purityInstRowSetInstance(state, index, instance)

// Global-table row layout: node id, IR variable, initializer.
GLOBAL_ROW_STRIDE : int = 24
GLOBAL_ROW_NODE : int = 0
GLOBAL_ROW_VAR : int = 8
GLOBAL_ROW_INIT : int = 16

OPT_META_STRIDE : int = 64

// ── .ccr wire schema (spec §3) ──────────────────────────────────────────
//
// Two versions live here for as long as the legacy writer exists:
//
//   v13  what the new frontend writes: big-endian fields, eight segments
//   v12  what `ccr_io.cr` (the old pipeline) still writes: little-endian; legacy, deleted with that pipeline
//
// Each names its own version, and neither converts to the other. A reader must check the version before it decodes a
// single field, because the byte order follows from the version rather than from anything inside the file.
// These constants name wire-format roles and fixed record sizes in the
// carrier file. They are neither language types nor target widths, and they
// imply no machine convention. ccr_io.cr writes this schema; v11 and older are
// rejected outright (a stale `.ccr` is rebuilt from source, never patched).

CCR_V13_VERSION : int = 851968       // 0x000D0000 (13 << 16)
CCR_V13_SEG_COUNT : int = 8
CCR_V13_MAGIC_TEXT : string = "CCR1"     // the family tag, four bytes; its numeric value depends on the byte order
CCR_V13_HEADER_BYTES : int = 16
// {tag u32, offset u32, size u32}: twelve bytes. A unit is one file, so a segment addresses one unit's records, not a whole
// project's — four bytes reach far more than any single unit produces. Growing a program means more units, not a bigger unit.
CCR_V13_SEGMENT_ENTRY_BYTES : int = 12

CCR_V12_VERSION : int = 786432       // 0x000C0000 (12 << 16)
CCR_V12_SEG_COUNT : int = 8

// The file header and the segment table. One header: magic, version, segment count, flags. One table: eight entries of
// {tag, offset, size}. The magic is the little-endian value of the four bytes "CCR1", because the file's integers are
// little-endian and a reader compares the decoded value, not the first byte.
CCR_V12_HEADER_BYTES : int = 16
CCR_V12_SEGMENT_ENTRY_BYTES : int = 12

// The uniform wire field: four base-256 digits, least significant first.
//
// The order is a property of *this file format*, not of numbers. A number has a canonical expansion (powers ascending);
// which end of it is written first is a convention, and v12 inherited little-endian from the historical target. Human
// arithmetic reads most-significant-first, so this order is the less natural of the two — it is kept because every v12
// reader and writer already agrees on it, and a format's bytes are a contract rather than a preference.
//
// The order lives in the field specification, as data, precisely so that a future format version can choose the other
// order without touching a single number. A machine that is fast at big-endian and slow at little-endian is a reason to
// pick the order in a new format, not a reason to change this one.
//
// v13's wire field: four bytes, most significant first. The order is a property of the *format version*, not a switch:
// v12 wrote the other order, and the version number is what a reader consults before decoding anything. See the
// byte-order note in `docs/ir-schema/coreir-schema.md`.
@[!pub]
fn ccrWireField() -> FieldSpec:
    return bigEndianField(4)
CCR_V12_SEG_STR : int = 1
CCR_V12_SEG_TYPE : int = 2
CCR_V12_SEG_IFACE : int = 3
CCR_V12_SEG_SYM : int = 4
CCR_V12_SEG_NOD : int = 5
CCR_V12_SEG_ENT : int = 6
CCR_V12_SEG_EDG : int = 7
CCR_V12_SEG_CASE : int = 8

// Fixed on-disk record sizes for the graph segments.
CCR_V12_NOD_DISK : int = 40
CCR_V12_ENT_DISK : int = 56
CCR_V12_EDG_DISK : int = 8
CCR_V12_CASE_DISK : int = 24
// Enum payload kinds. A variant says which of three shapes it has, because a list of type ids alone cannot tell "no payload",
// "one value" and "one field of a record" apart.
CCR_V13_ENUM_PAYLOAD_NONE : int = 0
CCR_V13_ENUM_PAYLOAD_VALUE : int = 1
CCR_V13_ENUM_PAYLOAD_RECORD : int = 2

CCR_V13_TYPE_ROW_DISK : int = 24      // three 8-byte fields: kind, data, extra
CCR_V13_TYPE_TERM_DISK : int = 40     // five 8-byte fields: tag, a, b, c, d

// v12 ENT record (56B, fourteen 4-byte slots). Slots 0..5 keep the v11 meaning
// so every existing reader keeps its coordinates. Slots 6..13 carry the
// existence-structure fields (S26/E2). A slot is an unsigned 32-bit value on
// the wire; signed roles (var/def/identity node/location ordinal) are read back
// sign-extended. No slot stores a machine address, register number, or byte
// extent: `location` is a logical materialization description and the runtime
// `home` is rebuilt by the allocator after load.
//   0 var_id           i32  variable id (-1 = anonymous entry)
//   4 version          u32  1-based version within the identity group
//   8 def_nod          i32  defining NOD id (-1 = no generating method)
//  12 live_start       u32  existence interval start (inclusive)
//  16 live_end         u32  existence interval end (half-open)
//  20 flags            u32  ENT feature word (bit0 retired in v12)
//  24 identity_kind    u32  EXIST_IDENTITY_*
//  28 identity_id      i32  var id or producing NOD id
//  32 recipe           u32  EXIST_RECIPE_*
//  36 authority        u32  EXIST_AUTHORITY_*
//  40 location_kind    u32  EXIST_LOCATION_*
//  44 location_ref     i32  logical descriptor within the class (-1 = none)
//  48 persistence      u32  EXIST_PERSISTENCE_*
//  52 replicability    u32  EXIST_REPLICABILITY_*
CCR_ENT_VAR : int = 0
CCR_ENT_VERSION : int = 4
CCR_ENT_DEF : int = 8
CCR_ENT_LIVE_START : int = 12
CCR_ENT_LIVE_END : int = 16
CCR_ENT_FLAGS : int = 20
CCR_ENT_IDENTITY_KIND : int = 24
CCR_ENT_IDENTITY_ID : int = 28
CCR_ENT_RECIPE : int = 32
CCR_ENT_AUTHORITY : int = 36
CCR_ENT_LOCATION_KIND : int = 40
CCR_ENT_LOCATION_REF : int = 44
CCR_ENT_PERSISTENCE : int = 48
CCR_ENT_REPLICABILITY : int = 52

// Existence-structure value domains (S26/E2, materialization-space.md). These
// are semantic classes carried by the slots above. `recipe` is the only field
// with a producer today: an entry with no defining node has no in-graph
// generating method and is therefore unrecomputable. `authority`, `location`,
// `persistence`, and `replicability` have no analysis producer yet; the writer
// emits the documented baseline (single authority, unassigned location, free
// persistence for recomputable entries, transfer-required otherwise) and the
// fail-closed replicability value (forbidden) until linear/affine analysis
// lands. Load-side validation enforces the two field relations:
//   recipe = unrecomputable => persistence in {transfer-required, externally-owned}
//   replicability = forbidden => authority = single
EXIST_IDENTITY_VAR : int = 0   // named variable identity (id = var_id)
EXIST_IDENTITY_NODE : int = 1  // anonymous constant (id = producing node)
EXIST_IDENTITY_EXPR : int = 2  // anonymous non-constant expression result (id = producing node)

EXIST_RECIPE_RECOMPUTABLE : int = 0
EXIST_RECIPE_UNRECOMPUTABLE : int = 1

EXIST_AUTHORITY_SINGLE : int = 0
EXIST_AUTHORITY_SHARED_READONLY : int = 1
EXIST_AUTHORITY_UNRESOLVED : int = 2

EXIST_LOCATION_UNASSIGNED : int = 0
EXIST_LOCATION_FRAME : int = 1
EXIST_LOCATION_REGISTER_CLASS : int = 2
EXIST_LOCATION_SHARED_CELL : int = 3
EXIST_LOCATION_DEVICE_ENDPOINT : int = 4
EXIST_LOCATION_EXTERNAL_ENDPOINT : int = 5

EXIST_PERSISTENCE_FREE : int = 0
EXIST_PERSISTENCE_TRANSFER_REQUIRED : int = 1
EXIST_PERSISTENCE_EXTERNALLY_OWNED : int = 2

EXIST_REPLICABILITY_FREE : int = 0
EXIST_REPLICABILITY_READONLY_SHARE : int = 1
EXIST_REPLICABILITY_FORBIDDEN : int = 2

// CASE record (24B): value i64, kind u32, str index i32, target NOD id i32,
// flags u32. The target names an IR_LABEL node; CASE carries no width, byte
// extent, or target layout fact. CCR_V12_CASE_DISK is the one canonical record
// size used by size calculation, writer, and loader.
CCR_CASE_VALUE : int = 0
CCR_CASE_KIND : int = 8
CCR_CASE_STR : int = 12
CCR_CASE_TARGET : int = 16
CCR_CASE_FLAGS : int = 20

// CASE semantic kinds. VALUE covers int/bool/char literals, ENUM covers enum
// variant tags, STRING names a STR entry, and DEFAULT is the fall-through arm.
CCR_CASE_KIND_VALUE : int = 0
CCR_CASE_KIND_ENUM : int = 1
CCR_CASE_KIND_STRING : int = 2
CCR_CASE_KIND_DEFAULT : int = 3
// v13: the case is taken when the boolean variable named by the row's value slot is true. Only v13 readers know this kind.
CCR_V13_CASE_KIND_PREDICATE : int = 4

// v12 header flags (spec §3.1). They describe program properties only; no bit
// carries raw-int, external-binary-interface, or target identity.
//   bit 0 PORTABLE   no raw/FFI/external-binary boundary
//   bit 1 SYSTEM     contains a system boundary node (or raw-int build mode)
//   bit 2 CONCURRENT contains concurrency/execution-policy nodes
//   bit 3+ reserved, must be zero
CCR_FLAG_PORTABLE : int = 1
CCR_FLAG_SYSTEM : int = 2
CCR_FLAG_CONCURRENT : int = 4
CCR_FLAG_KNOWN_MASK : int = 7

// v12 NOD semantic flags. These are node features, not target facts: no bit
// carries a machine extent or physical location. corearch reconstructs those
// from the semantic type and the active target layout.
//   bit 0  IR_BOUNDS_CHECK: bound is a runtime value (legacy tk == 1)
//   bit 1  reserved (retired IR_SPAWN dynamic flag)
//   bit 2  IR_DEREF/IR_STORE_PTR: runtime allocation bound is present
CCR_NOD_FLAG_DYNAMIC_LIMIT : int = 1
CCR_NOD_FLAG_RUNTIME_PTR_BOUNDS : int = 4
CCR_NOD_FLAG_KNOWN_MASK : int = 7

// The two edge kinds a `.ccr` file can carry: a data dependency and a state dependency. They are the only two, which is why
// the edge record has a single field for them rather than a type tag.
CCR_EDGE_DATA : int = 0
CCR_EDGE_STATE : int = 1

// The value an absent operand is written as. The format reserves -1 for "this node has no such operand", which is
// different from an operand whose value happens to be negative.
CCR_OPERAND_ABSENT : int = -1

// Public row names used by the compiler passes. The store layout is an
// implementation detail; these aliases keep the semantic field names stable.
fn fileRowHasPath(state: &CompilerState, index: int) -> bool:
    return fileRowPath(state, index) != ""

fn pluginTagData(state: &CompilerState, index: int) -> int:
    return pluginTagRowData(state, index)

fn openDocPath(state: &CompilerState, index: int) -> string:
    return openDocRowPath(state, index)
fn openDocSource(state: &CompilerState, index: int) -> string:
    return openDocRowSource(state, index)
fn openDocLength(state: &CompilerState, index: int) -> int:
    return openDocRowLength(state, index)
fn openDocSetPath(state: &mut CompilerState, index: int, value: string):
    openDocRowSetPath(state, index, value)
fn openDocSetSource(state: &mut CompilerState, index: int, value: string):
    openDocRowSetSource(state, index, value)
fn openDocSetLength(state: &mut CompilerState, index: int, value: int):
    openDocRowSetLength(state, index, value)

fn purityInstSource(state: &CompilerState, index: int) -> int:
    return purityInstRowSource(state, index)
fn purityInstTypeArgs(state: &CompilerState, index: int) -> int:
    return purityInstRowTypeArgs(state, index)
fn purityInstInstance(state: &CompilerState, index: int) -> int:
    return purityInstRowInstance(state, index)

fn regionLabelNode(state: &CompilerState, index: int) -> int:
    return regionLabelRowNode(state, index)
fn regionLabelLabels(state: &CompilerState, index: int) -> int:
    return regionLabelRowLabels(state, index)
fn regionLabelFunction(state: &CompilerState, index: int) -> int:
    return regionLabelRowFunction(state, index)
fn regionLabelParent(state: &CompilerState, index: int) -> int:
    return regionLabelRowParent(state, index)
fn regionLabelSetNode(state: &mut CompilerState, index: int, value: int):
    regionLabelRowSetNode(state, index, value)
fn regionLabelSetLabels(state: &mut CompilerState, index: int, value: int):
    regionLabelRowSetLabels(state, index, value)
fn regionLabelSetFunction(state: &mut CompilerState, index: int, value: int):
    regionLabelRowSetFunction(state, index, value)
fn regionLabelSetParent(state: &mut CompilerState, index: int, value: int):
    regionLabelRowSetParent(state, index, value)
