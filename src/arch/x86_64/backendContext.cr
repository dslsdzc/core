// === src/arch/x86_64/backendContext.cr ===
// Explicit backend state. One record per emission run, passed by reference.
// A sizing run and the real emission own separate records, so patch tables and
// cursors cannot leak between passes.

// A dense-match LEA displacement plus the table ordinal it refers to.
type X86MatchRef = <
    position: int
    tableId: int
>

// A code position plus the interned name it must resolve to.
type X86Patch = <
    position: int
    name: int
>

fn x86PatchAdd(patches: [X86Patch], position: int, name: int) -> [X86Patch]:
    return [...patches, <position: position, name: name>]

type X86Backend = <
    retPatches: [int]
    callPatches: [X86Patch]
    allocPatches: [int]
    fnaddrPatches: [X86Patch]
    argcVar: int?
    argvVar: int?
    currentArenaVar: int?
    heapPtrVar: int?
    heapEndVar: int?
    callMainPos: int?
    startTlsPatchPos: int?
    subRspPos: int?
    rodataRefPatches: [X86Patch]
    stringOffsets: [int]
    stringDataTotal: int
    stringOffMap: string
    stringOffMapCap: int
    globalOffsets: string
    globalOffsetsCap: int
    bigExitCallPos: int?
    allocBlobStart: int?
    allocBlobError: bool
    matchTableCursor: int
    matchTableRoCursor: int
    matchTableRefs: [X86MatchRef]
    labelAbs: string
    labelAbsCap: int
    funcCodePositions: string
    funcCodePositionsCap: int
    funcCodeSizes: string
    funcCodeSizesCap: int
    funcCpMap: string
    funcOffMap: string
    funcMapCap: int
    globalVarMap: string
    globalVarMapCap: int
    bigEnabled: bool
    isGlobal: string
    isGlobalCap: int
    ripPatches: [X86Patch]
    extRelocs: [X86Patch]
    varStart: int
    varReg: string
    varRegCap: int
    varRegCount: int
    varRegReady: bool
    funcOffsets: string
    funcOffsetsCap: int
    funcOffCount: int
>

// Initial backend state for one emission run. This is a constructor, not a
// reset: each run owns a new record, so patch tables and cursors start empty.
fn x86BackendNew() -> X86Backend:
    return <
        retPatches: [],
        callPatches: [],
        allocPatches: [],
        fnaddrPatches: [],
        // Startup variables resolved by name while generating _start.
        argcVar: none,
        argvVar: none,
        currentArenaVar: none,
        heapPtrVar: none,
        heapEndVar: none,
        // Positions patched once the final layout is known.
        callMainPos: none,
        startTlsPatchPos: none,
        subRspPos: none,
        rodataRefPatches: [],
        // String pool interned during emission.
        stringOffsets: [],
        stringDataTotal: 0,
        stringOffMap: "",
        stringOffMapCap: 0,
        // Global variable offsets.
        globalOffsets: "",
        globalOffsetsCap: 0,
        bigExitCallPos: none,
        allocBlobStart: none,
        allocBlobError: false,
        // Dense MATCH jump tables.
        matchTableCursor: 0,
        matchTableRoCursor: 0,
        matchTableRefs: [],
        // Label positions.
        labelAbs: "",
        labelAbsCap: 0,
        // Per-function tables.
        funcCodePositions: "",
        funcCodePositionsCap: 0,
        funcCodeSizes: "",
        funcCodeSizesCap: 0,
        funcCpMap: "",
        funcOffMap: "",
        funcMapCap: 0,
        // Name-index to global-variable map.
        globalVarMap: "",
        globalVarMapCap: 0,
        // Integer representation selected at startup.
        bigEnabled: false,
        // Is-global markers, indexed by variable id.
        isGlobal: "",
        isGlobalCap: 0,
        ripPatches: [],
        extRelocs: [],
        // Current function window and register allocation table.
        varStart: 0,
        varReg: "",
        varRegCap: 0,
        varRegCount: 0,
        varRegReady: false,
        funcOffsets: "",
        funcOffsetsCap: 0,
        funcOffCount: 0,
    >

// Restore every table and cursor to a fresh emission run. Used when the output
// buffer estimate was too small and the backend must re-run the emitter after
// growing the image.
fn x86BackendReset(backend: &mut X86Backend):
    fresh := x86BackendNew()
    backend.retPatches = fresh.retPatches
    backend.callPatches = fresh.callPatches
    backend.allocPatches = fresh.allocPatches
    backend.fnaddrPatches = fresh.fnaddrPatches
    backend.argcVar = fresh.argcVar
    backend.argvVar = fresh.argvVar
    backend.currentArenaVar = fresh.currentArenaVar
    backend.heapPtrVar = fresh.heapPtrVar
    backend.heapEndVar = fresh.heapEndVar
    backend.callMainPos = fresh.callMainPos
    backend.startTlsPatchPos = fresh.startTlsPatchPos
    backend.subRspPos = fresh.subRspPos
    backend.rodataRefPatches = fresh.rodataRefPatches
    backend.stringOffsets = fresh.stringOffsets
    backend.stringDataTotal = fresh.stringDataTotal
    backend.stringOffMap = fresh.stringOffMap
    backend.stringOffMapCap = fresh.stringOffMapCap
    backend.globalOffsets = fresh.globalOffsets
    backend.globalOffsetsCap = fresh.globalOffsetsCap
    backend.bigExitCallPos = fresh.bigExitCallPos
    backend.allocBlobStart = fresh.allocBlobStart
    backend.allocBlobError = fresh.allocBlobError
    backend.matchTableCursor = fresh.matchTableCursor
    backend.matchTableRoCursor = fresh.matchTableRoCursor
    backend.matchTableRefs = fresh.matchTableRefs
    backend.labelAbs = fresh.labelAbs
    backend.labelAbsCap = fresh.labelAbsCap
    backend.funcCodePositions = fresh.funcCodePositions
    backend.funcCodePositionsCap = fresh.funcCodePositionsCap
    backend.funcCodeSizes = fresh.funcCodeSizes
    backend.funcCodeSizesCap = fresh.funcCodeSizesCap
    backend.funcCpMap = fresh.funcCpMap
    backend.funcOffMap = fresh.funcOffMap
    backend.funcMapCap = fresh.funcMapCap
    backend.globalVarMap = fresh.globalVarMap
    backend.globalVarMapCap = fresh.globalVarMapCap
    backend.bigEnabled = fresh.bigEnabled
    backend.isGlobal = fresh.isGlobal
    backend.isGlobalCap = fresh.isGlobalCap
    backend.ripPatches = fresh.ripPatches
    backend.extRelocs = fresh.extRelocs
    backend.varStart = fresh.varStart
    backend.varReg = fresh.varReg
    backend.varRegCap = fresh.varRegCap
    backend.varRegCount = fresh.varRegCount
    backend.varRegReady = fresh.varRegReady
    backend.funcOffsets = fresh.funcOffsets
    backend.funcOffsetsCap = fresh.funcOffsetsCap
    backend.funcOffCount = fresh.funcOffCount
