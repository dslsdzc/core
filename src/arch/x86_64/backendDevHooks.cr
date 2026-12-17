// === backendDevHooks.cr ===
// Test-only backend hooks. This file is compiled into the corearch-test binary
// (build/corearch-test), never into production corearch. It implements the same
// interface as backendDevHooksStub.cr so the composition root links against one
// or the other.
//
// The hooks read the existence table only through its typed surface: `entryAt`
// answers "the row at this index, or none" and `entryTotal` is the row count.
// There is no global state in this file, so what a hook can reach is exactly what
// the kernel and the backend expose.
//
// A write that targets a row which does not exist is a failure completion, not a
// no-op: `backendSetEntryRuntimeHome` and `backendSetEntryLiveEnd` return `Err`,
// and an unhandled error propagates the way the language says it does (§11).
//
// The register-residency registry (`metaRemoveVar`, `metaSetReg`,
// `meta_reg_for_var`) is still a global table; those calls are the remaining
// global dependency of this file and move when the registry becomes a value.

fn backendDevHooksEnabled() -> bool:
    return true

// Test hook for `cir --debug inject-coexist-oob`. The probe asks about the row
// just past the end. The answer must be "there is no such row": a guard that
// answered with a row, or with a value derived from whatever happens to follow
// the table, would be reading outside its bound. Output is
// "coexist-oob-guard: <0|1>"; a nonzero result returns 1.
fn injectCoexistOob(state: &CorearchProgram) -> int:
    total := corearchEntryTotal(state)
    guarded := match corearchEntryAt(state, total):
        | none => 1
        | _ => 0
    print("coexist-oob-guard: ")
    println(intStr(guarded))
    if guarded != 1:
        return 1
    return 0

// Home-group conflict: pick two coexisting entries for different vars, remove
// both vars from register residency, then set both runtime/instance home slots to
// 7. This slot is never serialized into `.ccr`. The verifier reports a home-group
// violation (rule 1). Vars without a home entry have runtime_home = -1 and do not
// participate in the sweep, so there are no side effects.
fn tryInjectHomeConflict(backend: &mut X86Backend, funcI: int) -> int:
    es := corearchEntryStart(&backend.program, funcI)
    ec := corearchEntryCount(&backend.program, funcI)
    if ec < 2:
        return 0
    e1i: int, mut = 0
    while e1i < ec:
        e1 := es + e1i
        v1 := backendEntryVar(&backend.program, e1)
        if v1 < 0:
            e1i += 1
            next
        for e2i in 0..ec:
            e2 := es + e2i
            v2 := backendEntryVar(&backend.program, e2)
            if v1 != v2 && corearchEntriesCoexist(&backend.program, e1, e2) != 0:
                metaRemoveVar(backend, v1)
                metaRemoveVar(backend, v2)
                backendSetEntryRuntimeHome(&mut backend.program, e1, 7)
                backendSetEntryRuntimeHome(&mut backend.program, e2, 7)
                return 1
        e1i += 1
    return 0

fn injectHomeConflict(backend: &mut X86Backend) -> int:
    for fi in 0..backendFunctionCount(&backend.program):
        if tryInjectHomeConflict(backend, fi) != 0:
            return 1
    return 0

// Register-group conflict: find two coexisting entries for different vars and
// rewrite both vars to register 3. A pair is rewritten in place when present,
// otherwise appended, so the change takes effect whether or not real allocation
// covered the var. Coexisting entries in the same group then violate rule 1.
// This injection only runs in the cir debug branch.
fn tryInjectRegConflict(backend: &mut X86Backend, funcI: int) -> int:
    backend.varRegReady = false
    es := corearchEntryStart(&backend.program, funcI)
    ec := corearchEntryCount(&backend.program, funcI)
    if ec < 2:
        return 0
    e1i: int, mut = 0
    while e1i < ec:
        e1 := es + e1i
        v1 := backendEntryVar(&backend.program, e1)
        if v1 < 0:
            e1i += 1
            next
        for e2i in 0..ec:
            e2 := es + e2i
            v2 := backendEntryVar(&backend.program, e2)
            if v1 != v2 && corearchEntriesCoexist(&backend.program, e1, e2) != 0:
                metaSetReg(backend, v1, 3)
                metaSetReg(backend, v2, 3)
                return 1
        e1i += 1
    return 0

fn injectRegConflict(backend: &mut X86Backend) -> int:
    for fi in 0..backendFunctionCount(&backend.program):
        if tryInjectRegConflict(backend, fi) != 0:
            return 1
    return 0

// Read gap: find a var whose last version entry has def >= 0 and live_end > def,
// meaning there are reads after the definition. Make the var register resident and
// truncate that entry's live_end to def. Later reads then have no live version,
// which violates rule 2.
//
// If the var is already allocated, keep its register and truncate directly.
// Otherwise force register 3 and first remove coexisting allocated vars to avoid a
// rule 1 side effect. Removed vars have no location and do not enter the sweep.
fn tryInjectReadGap(backend: &mut X86Backend, funcI: int) -> int:
    vc := backendFunctionVarCount(&backend.program, funcI)
    vs := backendFunctionVarStart(&backend.program, funcI)
    es := corearchEntryStart(&backend.program, funcI)
    ec := corearchEntryCount(&backend.program, funcI)
    for lv in 0..vc:
        gv := vs + lv
        // The last entry of this var whose def >= 0. Entries are ordered by
        // definition inside the table, so the last such row has the largest def.
        last: int, mut = -1
        ei: int, mut = 0
        while ei < ec:
            e := es + ei
            if backendEntryVar(&backend.program, e) == gv && backendEntryDefinition(&backend.program, e) >= 0:
                last = e
            ei += 1
        if last < 0:
            next
        lastDefinition := backendEntryDefinition(&backend.program, last)
        lastLiveEnd := backendEntryLiveEnd(&backend.program, last)
        if lastLiveEnd > lastDefinition:
            // Probe through meta_reg_for_var, the same registry view the verifier
            // reads, so no private scan is needed.
            if metaRegPairOf(backend, gv) == none:
                // Forced-residency path: withdraw every allocated var that coexists
                // with any version of gv.
                ej: int, mut = 0
                while ej < ec:
                    e2 := es + ej
                    v2 := backendEntryVar(&backend.program, e2)
                    if v2 != gv && metaRegPairOf(backend, v2) != none:
                        ek: int, mut = 0
                        while ek < ec:
                            if backendEntryVar(&backend.program, es + ek) == gv && corearchEntriesCoexist(&backend.program, es + ek, e2) != 0:
                                metaRemoveVar(backend, v2)
                                break
                            ek += 1
                    ej += 1
                metaSetReg(backend, gv, 3)
            backendSetEntryLiveEnd(&mut backend.program, last, lastDefinition)
            return 1
    return 0

fn injectReadGap(backend: &mut X86Backend) -> int:
    // Iterate functions 1..n-1 before function 0, so the injection prefers a
    // non-main target. The rule 2 coordinate-blind case only appears in functions
    // with ist > 0, so starting at 0 would always inject into main and leave the
    // non-function-0 case untested.
    n := backendFunctionCount(&backend.program)
    fi: int, mut = 1
    while fi < n:
        if tryInjectReadGap(backend, fi) != 0:
            return 1
        fi += 1
    return tryInjectReadGap(backend, 0)

// Run the requested injections. Each hook searches every function for a target and
// leaves production-looking state behind only when it finds one.
fn backendDevRunInjections(backend: &mut X86Backend, home: bool, reg: bool, gap: bool) -> int:
    if home:
        injectHomeConflict(backend)
    if reg:
        injectRegConflict(backend)
    if gap:
        injectReadGap(backend)
    return 0

fn backendDevCoexistOob(state: &CorearchProgram) -> int:
    return injectCoexistOob(state)
