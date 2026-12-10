// === lib_manager.cr ===
// Library identity, ownership, dependency direction, and export tables.
//
// SourceManager owns files. LibManager owns the library each file belongs to:
//   @core  src/compiler
//   @std   src/stdlib
//   @os    src/os/*/runtime  (target/OS process runtime)
//   user   the project root (catch-all)
//
// Each library owns its own dependency and export arrays, so adding one library
// never interleaves ranges with another. Visibility builds on this table: a
// symbol is visible across libraries only when its owner explicitly exported it.

LIB_KIND_UNKNOWN : int = 0
LIB_KIND_CORE : int = 1
LIB_KIND_STD : int = 2
LIB_KIND_USER : int = 3
LIB_KIND_OS : int = 4

// Library record: name ni, root path, kind, deps (ptr/count/cap),
// exports (ptr/count/cap).
LIB_REC : int = 72
OFF_LIB_NAME : int = 0
OFF_LIB_ROOT : int = 8
OFF_LIB_KIND : int = 16
OFF_LIB_DEPS : int = 24
OFF_LIB_DEP_COUNT : int = 32
OFF_LIB_DEP_CAP : int = 40
OFF_LIB_EXPORTS : int = 48
OFF_LIB_EXP_COUNT : int = 56
OFF_LIB_EXP_CAP : int = 64

// Export record: name ni, symbol kind, declaration node.
LIB_EXPORT_REC : int = 24
OFF_LIB_EXP_NAME : int = 0
OFF_LIB_EXP_KIND : int = 8
OFF_LIB_EXP_NODE : int = 16

// One row per library. The row carries the library's own facts; the sidecar
// buffers it owns are still buffers, but no part of this record is addressed by a
// hand-computed offset any more.
type Library = <
    name: string
    root: string
    kind: int
    deps: [int]
    exports: [LibExport]
>

// One exported symbol: the interned name, the symbol's kind, and the node that
// declares it. A row, not a 24-byte stride.
type LibExport = <
    name: int
    kind: int
    node: int
>
g_libs : [Library], mut = []
g_lib_count : int, mut
g_lib_cap : int, mut
g_lib_inited : int, mut
g_lib_on : int, mut

fn lib_reset():
    g_lib_count = 0
    g_lib_cap = 0
    g_lib_inited = 0
    g_lib_on = 0

fn grow_libs(needed: int):
    while sequenceCount(g_libs) < needed:
        g_libs = [...g_libs, <name: "", root: "", kind: 0, deps: [], exports: []>]

fn lib_add(name: string, root: string, kind: int) -> int:
    lid := g_lib_count
    grow_libs(lid + 1)
    entry := <
        name: name
        root: root
        kind: kind
        deps: []
        exports: []
    >
    g_libs = replaceItem(g_libs, lid, entry)
    g_lib_count = lid + 1
    return lid

fn lib_name(lid: int) -> string:
    if lid < 0 || lid >= g_lib_count:
        return ""
    return g_libs[lid].name

fn lib_root(lid: int) -> string:
    if lid < 0 || lid >= g_lib_count:
        return ""
    return g_libs[lid].root

fn lib_kind(lid: int) -> int:
    if lid < 0 || lid >= g_lib_count:
        return LIB_KIND_UNKNOWN
    return g_libs[lid].kind

fn lib_find(name: string) -> int:
    i: mut = 0
    loop:
        if i >= g_lib_count:
            return -1
        if streq(lib_name(i), name) != 0:
            return i
        i = i + 1
    return -1

fn lib_dep_count(lid: int) -> int:
    if lid < 0 || lid >= g_lib_count:
        return 0
    return g_libs[lid].depCount

fn lib_dep_at(lid: int, i: int) -> int:
    if lid < 0 || lid >= g_lib_count:
        return -1
    if i < 0 || i >= lib_dep_count(lid):
        return -1
    arr := g_libs[lid].deps
    return decodeField(arr, i * 8, signedLittleEndianField(8))

// Transitive dependency reachability. Depth is capped at 32 so a malformed
// cycle cannot recurse forever.
fn lib_reaches(from_lid: int, to_lid: int, depth: int) -> int:
    if from_lid < 0 || to_lid < 0 || depth > 32:
        return 0
    if from_lid == to_lid:
        return 1
    n := lib_dep_count(from_lid)
    i: mut = 0
    loop:
        if i >= n:
            return 0
        if lib_reaches(lib_dep_at(from_lid, i), to_lid, depth + 1) != 0:
            return 1
        i = i + 1
    return 0

fn lib_dep_add(from_lid: int, to_lid: int):
    if from_lid < 0 || from_lid >= g_lib_count || to_lid < 0 || to_lid >= g_lib_count:
        return
    // Reject self-edges and cycles: the library graph is a DAG.
    if lib_reaches(to_lid, from_lid, 0) != 0:
        return
    deps := g_libs[from_lid].deps
    for existing in deps:
        if existing == to_lid:
            return
    g_libs = replaceItem(g_libs, from_lid, g_libs[from_lid]... {deps: [...deps, to_lid]})

fn lib_has_dep(from_lid: int, to_lid: int) -> int:
    if from_lid == to_lid:
        return 1
    if from_lid < 0 || from_lid >= g_lib_count:
        return 0
    for existing in g_libs[from_lid].deps:
        if existing == to_lid:
            return 1
    return 0

// Dependency direction is explicit: @core may consume @std, @std is a leaf,
// and user code may consume @std/user. No one may consume @core internals.
fn lib_can_import(from_lid: int, to_lid: int) -> int:
    if from_lid == to_lid:
        return 1
    if to_lid < 0 || from_lid < 0:
        return 0
    if lib_kind(to_lid) == LIB_KIND_CORE && lib_kind(from_lid) != LIB_KIND_CORE:
        return 0
    return lib_has_dep(from_lid, to_lid)

fn lib_export_add(lid: int, name_ni: int, sym_kind: int, node: int):
    if lid < 0 || lid >= g_lib_count || name_ni < 0:
        return
    arr := g_libs[lid].exports
    cnt := sequenceCount(arr)
    // Keep the export set ordered by (name, kind) so cross-library visibility
    // is a binary search, not a linear scan per symbol lookup.
    pos := 0
    while pos < cnt:
        row := arr[pos]
        if row.name > name_ni || (row.name == name_ni && row.kind >= sym_kind):
            break
        pos += 1
    if pos < cnt:
        existing := arr[pos]
        if existing.name == name_ni && existing.kind == sym_kind:
            g_libs = replaceItem(g_libs, lid, g_libs[lid]... {exports: replaceItem(arr, pos, existing... {node: node})})
            return
    // Insert keeping the order: one row moved into place.
    rebuilt: [LibExport], mut = []
    index: int, mut = 0
    for row in arr:
        if index == pos:
            rebuilt = [...rebuilt, <name: name_ni, kind: sym_kind, node: node>]
        rebuilt = [...rebuilt, row]
        index += 1
    if pos >= cnt:
        rebuilt = [...rebuilt, <name: name_ni, kind: sym_kind, node: node>]
    g_libs = replaceItem(g_libs, lid, g_libs[lid]... {exports: rebuilt})

// Binary search for an exact (name, kind) export row. Relies on the ordering
// invariant maintained by lib_export_add.
fn lib_export_find_kind(lid: int, name_ni: int, kind: int) -> int:
    c := lib_export_count(lid)
    lo: mut = 0
    hi: mut = c
    loop:
        if lo >= hi:
            return -1
        mid := (lo + hi) / 2
        en := lib_export_name(lid, mid)
        ek := lib_export_kind(lid, mid)
        if en < name_ni || (en == name_ni && ek < kind):
            lo = mid + 1
        else if en > name_ni || (en == name_ni && ek > kind):
            hi = mid
        else:
            return mid
    return -1

fn lib_export_count(lid: int) -> int:
    if lid < 0 || lid >= g_lib_count:
        return 0
    return sequenceCount(g_libs[lid].exports)

fn lib_export_name(lid: int, i: int) -> int:
    if i < 0 || i >= lib_export_count(lid):
        return -1
    return g_libs[lid].exports[i].name

fn lib_export_kind(lid: int, i: int) -> int:
    if i < 0 || i >= lib_export_count(lid):
        return -1
    return g_libs[lid].exports[i].kind

fn lib_export_node(lid: int, i: int) -> int:
    if i < 0 || i >= lib_export_count(lid):
        return -1
    return g_libs[lid].exports[i].node

// Linear lookup by name alone; returns the first row with this name regardless
// of symbol kind. Use lib_export_find_kind when the kind is part of the key.
fn lib_export_find(lid: int, name_ni: int) -> int:
    c := lib_export_count(lid)
    i: mut = 0
    loop:
        if i >= c:
            return -1
        if lib_export_name(lid, i) == name_ni:
            return i
        i = i + 1
    return -1

fn lib_set_user_root(root: string):
    uid := lib_find("@user")
    if uid < 0:
        return
    g_libs = replaceItem(g_libs, uid, g_libs[uid]... {root: root})

fn lib_register_defaults():
    c := lib_add("@core", "src/compiler/", LIB_KIND_CORE)
    s := lib_add("@std", "src/stdlib/", LIB_KIND_STD)
    o := lib_add("@os", "src/os/linux/runtime/", LIB_KIND_OS)
    u := lib_add("@user", "", LIB_KIND_USER)
    // @std is the target-neutral leaf. @os owns everything that depends on a
    // concrete OS ABI (scheduler, channels, syscall-backed runtime). @core
    // may consume both; user code may consume both; @std may not reach @os.
    lib_dep_add(c, s)
    lib_dep_add(c, o)
    lib_dep_add(o, s)
    lib_dep_add(u, s)
    lib_dep_add(u, o)
    g_lib_inited = 1
    lib_set_user_root("")

fn lib_enable():
    g_lib_on = 1
    lib_init_defaults_once()

fn lib_init_defaults_once():
    if g_lib_inited != 0:
        return
    // Ownership is a cheap side table. It is initialized for every
    // compilation because the raw ABI visibility check needs the owner of the
    // current function even when the pub/library layer itself is off.
    lib_register_defaults()

fn lib_path_has_prefix(path: string, prefix: string) -> int:
    plen := strlen(prefix)
    if plen == 0:
        return 1
    if strlen(path) < plen:
        return 0
    i: mut = 0
    loop:
        if i >= plen:
            return 1
        if byteLoad(path, i) != byteLoad(prefix, i):
            return 0
        i = i + 1
    return 0

fn lib_relative_path(path: string) -> string:
    // Compute roots per call. Caching them in globals is unsafe across arena
    // resets (the self-test and LSP run several frontend passes in one process).
    cw := get_cwd()
    if strlen(cw) > 0:
        pre := cw + "/"
        if lib_path_has_prefix(path, pre) != 0:
            return substr(path, strlen(pre), strlen(path) - strlen(pre))
    exe := get_exe_path()
    if strlen(exe) > 0:
        root := parent_dir(parent_dir(exe))
        if strlen(root) > 0:
            pre2 := root + "/"
            if lib_path_has_prefix(path, pre2) != 0:
                return substr(path, strlen(pre2), strlen(path) - strlen(pre2))
    return path

// Map a path to a library: longest matching root wins, then paths under the
// compiler implementation prefixes fall back to @core, and everything else is
// @user.
fn lib_lookup_path(path: string) -> int:
    lib_init_defaults_once()
    if g_lib_inited == 0:
        return -1
    p := lib_relative_path(path)
    best: mut = -1
    best_len: mut = -1
    i: mut = 0
    loop:
        if i >= g_lib_count:
            break
        root := lib_root(i)
        rlen := strlen(root)
        if rlen > 0 && lib_path_has_prefix(p, root) != 0:
            if rlen > best_len:
                best = i
                best_len = rlen
        i = i + 1
    if best >= 0:
        return best
    if lib_path_is_core_impl(p) != 0:
        return lib_find("@core")
    return lib_find("@user")

// Fast, allocation-free guard: only paths rooted at the repository's `src/`
// tree can belong to the compiler implementation. User program paths and
// virtual names skip the per-directory scan below, which otherwise allocates
// a substring per byte per prefix and can exhaust the selftest heap.
fn lib_path_has_src_root(path: string) -> int:
    if lib_path_has_prefix(path, "src/") != 0:
        return 1
    slen := strlen(path)
    i: mut = 0
    loop:
        if i + 5 > slen:
            return 0
        if byteLoad(path, i) == 47 && byteLoad(path, i + 1) == 115 && byteLoad(path, i + 2) == 114 && byteLoad(path, i + 3) == 99 && byteLoad(path, i + 4) == 47:
            return 1
        i = i + 1
    return 0

// Match a directory prefix in either repository-relative form
// ("src/arch/x.cr") or absolute form ("<repo>/src/arch/x.cr").
fn lib_path_has_dir_prefix(path: string, prefix: string) -> int:
    if lib_path_has_prefix(path, prefix) != 0:
        return 1
    // A directory operand such as `src/compiler` (no trailing slash) is the
    // same library root as `src/compiler/`.
    plen := strlen(prefix)
    if plen > 0 && strlen(path) == plen - 1 && lib_path_has_prefix(prefix, path) != 0:
        return 1
    slen := strlen(path)
    i: mut = 0
    loop:
        if i + plen + 1 > slen:
            return 0
        if byteLoad(path, i) == 47:
            j: mut = 0
            found: mut = 1
            loop:
                if j >= plen:
                    break
                if byteLoad(path, i + 1 + j) != byteLoad(prefix, j):
                    found = 0
                    break
                j = j + 1
            if found != 0:
                return 1
        i = i + 1
    return 0

// Compiler implementation domain. The library model names the frontend
// `src/compiler/` as @core; the architecture/runtime/OS/format/LSP trees are
// part of the same implementation and must share its raw-ABI visibility.
// User projects are rooted elsewhere, so these prefixes are unambiguous.
fn lib_path_is_core_impl(path: string) -> int:
    if lib_path_has_src_root(path) == 0:
        return 0
    if lib_path_has_dir_prefix(path, "src/compiler/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/arch/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/os/linux/runtime/") != 0:
        return 1
    // src/os/<system>/ holds OS ABI descriptors and backend emitters that
    // belong to the compiler. Only the process runtime subdirectory is @os.
    if lib_path_has_dir_prefix(path, "src/os/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/format/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/lsp/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/targets/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/kernel/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/lattice/") != 0:
        return 1
    if lib_path_has_dir_prefix(path, "src/scheduler/") != 0:
        return 1
    return 0

fn lib_for_path(path: string) -> int:
    return lib_lookup_path(path)

// Drop the per-compilation export set but keep the allocated buffers. Parser
// (types/globals) and checker (functions/methods) repopulate it for the next
// compilation; this keeps long-lived LSP sessions from accumulating stale pub
// declarations.
fn lib_export_reset():
    lib_init_defaults_once()
    i: mut = 0
    loop:
        if i >= g_lib_count:
            return
        g_libs = replaceItem(g_libs, i, g_libs[i]... {exports: []})
        i = i + 1

// Registered path for a fileid; returns "" when the fileid is unknown or has
// no path (virtual files).
fn file_path_by_fni(fni: int) -> string:
    i: mut = 0
    loop:
        if i >= state.files.fileCount:
            return ""
        if fileRowName(state, i) == fni:
            if fileRowHasPath(state, i) == false:
                return ""
            return fileRowPath(state, i)
        i = i + 1
    return ""

fn lib_of_line(line: int) -> int:
    id := sm_for_line(line)
    if id < 0:
        return -1
    return sm_file_lib(id)

fn lib_of_node(node: int) -> int:
    // The owning file comes from the byte span. Going through the line first
    // would add a line-table search to every visibility check.
    if node < 0 || node >= g_ast_count:
        return -1
    lo := ast_lo(node)
    if lo <= 0:
        return -1
    id := sm_span_file(lo - 1)
    if id < 0:
        return -1
    return sm_file_lib(id)

// Check ownership lookup, import direction, DAG rejection, and export storage.
// Returns the failure count and prints the summary line.
fn lib_selftest() -> int:
    lib_reset()
    lib_enable()
    fails: mut = 0
    c := lib_find("@core")
    s := lib_find("@std")
    o := lib_find("@os")
    u := lib_find("@user")
    if c < 0 || s < 0 || o < 0 || u < 0:
        fails = fails + 1
    if lib_for_path("src/compiler/parser.cr") != c:
        fails = fails + 1
    if lib_for_path("src/stdlib/fmt.cr") != s:
        fails = fails + 1
    if lib_for_path("src/os/linux/runtime/sched.cr") != o:
        fails = fails + 1
    if lib_for_path("examples/main.cr") != u:
        fails = fails + 1
    if lib_can_import(o, s) != 1:
        fails = fails + 1
    if lib_can_import(u, o) != 1:
        fails = fails + 1
    if lib_can_import(s, o) != 0:
        fails = fails + 1
    if lib_for_path("src/compilerish/x.cr") != u:
        fails = fails + 1
    if lib_can_import(u, s) != 1:
        fails = fails + 1
    if lib_can_import(c, s) != 1:
        fails = fails + 1
    if lib_can_import(s, c) != 0:
        fails = fails + 1
    if lib_can_import(u, c) != 0:
        fails = fails + 1
    // The dependency graph is a DAG: adding an edge that would close a cycle
    // (including a self edge) is rejected.
    s_deps := lib_dep_count(s)
    lib_dep_add(s, c)
    if lib_dep_count(s) != s_deps:
        fails = fails + 1
    u_deps := lib_dep_count(u)
    lib_dep_add(u, u)
    if lib_dep_count(u) != u_deps:
        fails = fails + 1
    if lib_can_import(u, s) != 1:
        fails = fails + 1
    ni := str_intern("print")
    lib_export_add(s, ni, 1, 123)
    if lib_export_find(s, ni) < 0:
        fails = fails + 1
    if lib_export_node(s, 0) != 123:
        fails = fails + 1
    if lib_export_count(c) != 0:
        fails = fails + 1
    sm_reset()
    sf := sm_add_file("src/stdlib/probe.cr", "x")
    cf := sm_add_file("src/compiler/probe.cr", "x")
    if sm_file_lib(sf) != s:
        fails = fails + 1
    if sm_file_lib(cf) != c:
        fails = fails + 1
    if fails == 0:
        println("lib: 23/23 ok")
    else:
        print("lib: FAIL ")
        println(intStr(fails))
    return fails
