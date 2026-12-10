// === module.cr ===
// File system utilities, fileid management, and import resolution.

// LSP open documents. g_open_docs is a flat array of 24-byte records:
// {path pointer, source pointer, source length}. didOpen and didChange copy paths
// and source text to stable heap strings before registering. module_get_source
// checks open documents first and reads from disk only when absent, so rerunning
// the frontend in-process does not depend on disk.

fn grow_open_docs(needed: int):
    return
fn module_open_doc_set(path: string, src: string):
    i: mut = 0
    loop:
        if i >= state.openDocs.openDocCount:
            break
        if streq(openDocPath(state, i), path) != 0:
            openDocSetSource(state, i, src)
            openDocSetLength(state, i, strlen(src))
            return
        i = i + 1
    openDocSetPath(state, state.openDocs.openDocCount, path)
    openDocSetSource(state, state.openDocs.openDocCount, src)
    openDocSetLength(state, state.openDocs.openDocCount, strlen(src))
    state.openDocs.openDocCount = state.openDocs.openDocCount + 1

fn module_open_doc_remove(path: string):
    i: mut = 0
    loop:
        if i >= state.openDocs.openDocCount:
            break
        if streq(openDocPath(state, i), path) != 0:
            j: mut = i + 1
            loop:
                if j >= state.openDocs.openDocCount:
                    break
                openDocSetPath(state, j - 1, openDocPath(state, j))
                openDocSetSource(state, j - 1, openDocSource(state, j))
                openDocSetLength(state, j - 1, openDocLength(state, j))
                j = j + 1
            state.openDocs.openDocCount = state.openDocs.openDocCount - 1
            return
        i = i + 1

// Check open documents by exact path, then read from disk. Return "" when neither has the file.
fn module_get_source(path: string) -> string:
    i: mut = 0
    loop:
        if i >= state.openDocs.openDocCount:
            break
        if streq(openDocPath(state, i), path) != 0:
            return openDocSource(state, i)
        i = i + 1
    return readFile(path)

fn count_newlines(s: string) -> int:
    slen := strlen(s)
    n: mut = 0
    i: mut = 0
    loop:
        if i >= slen:
            break
        if streq(get_char(s, i), "\n") != 0:
            n = n + 1
        i = i + 1
    return n

// Extract `fileid "..."` from raw source text before tokenizing. Returns "" when
// the declaration is missing or its string is unterminated.
fn get_fileid(s: string) -> string:
    slen := strlen(s)
    i: mut = 0
    loop:
        if i + 6 >= slen:
            return ""
        // Inline "fileid" check — int-based, no substr/streq
        if byteLoad(s, i) == 102 && byteLoad(s, i+1) == 105 && byteLoad(s, i+2) == 108 && byteLoad(s, i+3) == 101 && byteLoad(s, i+4) == 105 && byteLoad(s, i+5) == 100:
            j: mut = i + 6
            loop:
                if j >= slen:
                    return ""
                if byteLoad(s, j) == 34:
                    // '"'
                    start := j + 1
                    k: mut = start
                    loop:
                        if k >= slen:
                            return ""
                        if byteLoad(s, k) == 34:
                            // '"'
                            return substr(s, start, k - start)
                        k = k + 1
                j = j + 1
        i = i + 1
    return ""

// Directory prefix including the trailing "/", or "" when the path has no
// slash. Callers concatenate paths directly onto the result.
fn dirname(path: string) -> string:
    slen := strlen(path)
    last_slash: mut = -1
    i: mut = 0
    loop:
        if i >= slen:
            break
        if streq(get_char(path, i), "/") != 0:
            last_slash = i
        i = i + 1
    if last_slash >= 0:
        return substr(path, 0, last_slash + 1)
    return ""

// Final path component. Trailing slashes are ignored and the root path yields
// "/"; returns "" only for an empty input.
fn basename(path: string) -> string:
    slen := strlen(path)
    if slen == 0:
        return ""
    end: mut = slen
    // strip trailing /
    loop:
        if end <= 0:
            break
        if streq(get_char(path, end - 1), "/") != 0:
            end = end - 1
        else:
            break
    if end == 0:
        return "/"
    last_slash: mut = -1
    i: mut = 0
    loop:
        if i >= end:
            break
        if streq(get_char(path, i), "/") != 0:
            last_slash = i
        i = i + 1
    if last_slash >= 0:
        return substr(path, last_slash + 1, end - last_slash - 1)
    return substr(path, 0, end)

// Parent directory including its trailing "/". Returns "" for a path with no
// parent directory; a trailing slash on the input is ignored.
fn parent_dir(dir: string) -> string:
    slen := strlen(dir)
    if slen <= 1:
        return ""
    trimmed: mut = dir
    last_ch := get_char(dir, slen - 1)
    if streq(last_ch, "/") != 0:
        trimmed = substr(dir, 0, slen - 1)
    last_slash: mut = -1
    i: mut = 0
    tlen := strlen(trimmed)
    loop:
        if i >= tlen:
            break
        if streq(get_char(trimmed, i), "/") != 0:
            last_slash = i
        i = i + 1
    if last_slash >= 0:
        return substr(trimmed, 0, last_slash + 1)
    return ""

fn load_imports(dir_path: string) -> string:
    imp_path: mut = dir_path + "_import.cr"
    content: mut = module_get_source(imp_path)
    // Return the _import.cr content when present.
    if strlen(content) > 0:
    return content

fn reg_fileid(fileid_str: string, path: string) -> int:
    return reg_fileid_sm(fileid_str, path, -1)

// Intern a fileid and upsert its g_files row. A non-negative sm_id records the
// SourceManager file; re-registering refreshes that id.
fn reg_fileid_sm(fileid_str: string, path: string, sm_id: int) -> int:
    fni := str_intern(fileid_str)
    fi: mut = 0
    loop:
        if fi >= state.files.fileCount:
            break
        if fileRowName(state, fi) == fni:
            if sm_id >= 0:
                fileRowSetSourceMap(state, fi, sm_id)
            return fni
        fi = fi + 1
    fileRowSetName(state, state.files.fileCount, fni)
    fileRowSetPath(state, state.files.fileCount, path)
    fileRowSetSourceMap(state, state.files.fileCount, sm_id)
    state.files.fileCount = state.files.fileCount + 1
    return fni

fn file_sm_id(fni: int) -> int:
    fi: mut = 0
    loop:
        if fi >= state.files.fileCount:
            return -1
        if fileRowName(state, fi) == fni:
            return fileRowSourceMap(state, fi)
        fi = fi + 1
    return -1

// Parse a shared-object index file, one `name: params -> ret, tags` entry per
// line, into the side table. Entries are not interned or added to the symbol
// table here; so_materialize does that on first lookup.
fn reg_so_funcs(index_content: string, so_name: string):
    sl := strlen(index_content)
    line_start: mut = 0
    loop:
        if line_start >= sl:
            break
        // Find end of line
        line_end: mut = line_start
        loop:
            if line_end >= sl:
                break
            c := byteLoad(index_content, line_end)
            if c == 10:
                break
            // \n
            line_end = line_end + 1
        line := substr(index_content, line_start, line_end - line_start)
        line_start = line_end + 1

        // Skip empty lines and comments
        if strlen(line) == 0:
            next
        c0 := byteLoad(line, 0)
        if c0 == 35 || c0 == 10 || c0 == 13:
            next
        // #, \n, \r

        // Parse: func_name: rest
        colon_pos: mut = -1
        ci: mut = 0
        loop:
            if ci >= strlen(line):
                break
            if byteLoad(line, ci) == 58:
                colon_pos = ci
                break
            // :
            ci = ci + 1
        if colon_pos < 0:
            next
        func_name := substr(line, 0, colon_pos)
        rest := substr(line, colon_pos + 1, strlen(line) - colon_pos - 1)
        if strlen(func_name) == 0:
            next

        // Parse rest into params and tags (comma-separated)
        param_types: mut = ""
        ret_type: mut = "unit"

        // Split rest by -> to get ret type
        arrow_pos: mut = -1
        ai: mut = 0
        rl := strlen(rest)
        loop:
            if ai + 2 > rl:
                break
            if byteLoad(rest, ai) == 45 && ai + 1 < rl && byteLoad(rest, ai+1) == 62:
                // ->
                arrow_pos = ai
                break
            ai = ai + 1

        params_str: mut = ""
        if arrow_pos >= 0:
            params_str = substr(rest, 0, arrow_pos)
            ret_str := substr(rest, arrow_pos + 2, rl - arrow_pos - 2)
            // ret_str might have tags too after comma
            ret_comma: mut = -1
            rci: mut = 0
            loop:
                if rci >= strlen(ret_str):
                    break
                if byteLoad(ret_str, rci) == 44:
                    ret_comma = rci
                    break
                rci = rci + 1
            if ret_comma >= 0:
                ret_type = substr(ret_str, 0, ret_comma)
            else:
                ret_type = ret_str
                // trim whitespace
                trim_rt: mut = ""
                tri: mut = 0
                loop:
                    if tri >= strlen(ret_type):
                        break
                    tc := byteLoad(ret_type, tri)
                    if tc != 32:
                        trim_rt = trim_rt + get_char(ret_type, tri)
                    tri = tri + 1
                ret_type = trim_rt
        else:
            params_str = rest

        // Split params_str by comma.
        pi: mut = 0
        pl := strlen(params_str)
        loop:
            if pi >= pl:
                break
            // Skip whitespace
            while pi < pl && byteLoad(params_str, pi) == 32:
                pi = pi + 1
            if pi >= pl:
                break
            // Find comma or end
            item_end: mut = pi
            while item_end < pl && byteLoad(params_str, item_end) != 44:
                item_end = item_end + 1
            item: mut = substr(params_str, pi, item_end - pi)
            // Trim whitespace
            while strlen(item) > 0 && byteLoad(item, 0) == 32:
                item = substr(item, 1, strlen(item)-1)
            while strlen(item) > 0 && byteLoad(item, strlen(item)-1) == 32:
                item = substr(item, 0, strlen(item)-1)

            if strlen(item) > 0:
                if strlen(param_types) > 0:
                    param_types = param_types + ","
                param_types = param_types + item
            pi = item_end + 1

        // Build type encoding for sym_node: param_count + param_types (3 bits each) + ret_type (3 bits)
        param_count: mut = 0
        param_type_bits: mut = 0
        pti: mut = 0
        loop:
            if pti >= strlen(param_types):
                break
            // Skip to next param (comma-separated)
            pn_start: mut = pti
            while pti < strlen(param_types) && byteLoad(param_types, pti) != 44:
                pti = pti + 1
            pname: mut = substr(param_types, pn_start, pti - pn_start)
            while strlen(pname) > 0 && byteLoad(pname, 0) == 32:
                pname = substr(pname, 1, strlen(pname)-1)
            while strlen(pname) > 0 && byteLoad(pname, strlen(pname)-1) == 32:
                pname = substr(pname, 0, strlen(pname)-1)
            if strlen(pname) > 0 && param_count < 8:
                // Encode type: int=0, string=1, unit=2, dex=3（binary64 跨 C 边界 = apx 授权）, bool=4, other=5
                ptype_code: mut = 5
                if pname == "int":
                    ptype_code = 0
                else if pname == "string":
                    ptype_code = 1
                else if pname == "unit":
                    ptype_code = 2
                else if pname == "dex":
                    ptype_code = 3
                else if pname == "bool":
                    ptype_code = 4
                // Decimal encoding: packed positionally
                param_type_bits = param_type_bits * 100 + ptype_code
                param_count = param_count + 1
            if pti < strlen(param_types) && byteLoad(param_types, pti) == 44:
                pti = pti + 1

        // Encode return type
        ret_code: mut = 5
        if ret_type == "int":
            ret_code = 0
        else if ret_type == "string":
            ret_code = 1
        else if ret_type == "unit" || streq(ret_type, "") != 0:
            ret_code = 2
        else if ret_type == "dex":
            ret_code = 3
        else if ret_type == "bool":
            ret_code = 4
        type_encoding: mut = param_count * 1000000000000 + param_type_bits * 100 + ret_code

        // Record the function in the side table. Do not add it to the string or
        // symbol table yet: import resolution runs before the checker knows
        // whether the program references the name. Interning it now would add host
        // home-directory metadata to output even for an unused function and shift
        // later string and symbol indexes.
        // Referenced names are materialized by so_materialize on first lookup, so
        // names that exist only in the index still work. The side table grows
        // dynamically, so no fixed 128-entry buffer is needed.
        ssi: mut = g_so_side_count
        grow_so_side(ssi + 1)
        g_so_side_name = replaceItem(g_so_side_name, ssi, func_name)
        encodeField(g_so_side_tags, ssi * 8, 0, littleEndianField(8))
        encodeField(g_so_side_type, ssi * 8, type_encoding, littleEndianField(8))
        g_so_side_count = ssi + 1
        so_side_hash_insert(ssi, func_name)

// Look up a side-table entry by name and return its index, or -1. Names are
// stored before interning, so compare strings. This runs only when the main
// symbol table misses.
fn so_side_hash_rebuild():
    ncap: mut = 64
    if g_so_side_count * 2 > ncap:
        ncap = g_so_side_count * 2
    heads := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(heads, i * 8, -1, littleEndianField(8))
        i = i + 1
    nexts := alloc((g_so_side_count + 1) * 8)
    i = g_so_side_count - 1
    loop:
        if i < 0:
            break
        nm := g_so_side_name[i]
        b := bitAnd(str_hash(nm), ncap - 1)
        encodeField(nexts, i * 8, decodeField(heads, b * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(heads, b * 8, i, littleEndianField(8))
        i = i - 1
    g_so_side_hash = heads
    g_so_side_next = nexts
    g_so_side_hash_cap = ncap

fn so_side_hash_insert(idx: int, name: string):
    if g_so_side_hash_cap == 0 || (idx + 1) * 2 > g_so_side_hash_cap:
        so_side_hash_rebuild()
        return
    b := bitAnd(str_hash(name), g_so_side_hash_cap - 1)
    encodeField(g_so_side_next, idx * 8, decodeField(g_so_side_hash, b * 8, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(g_so_side_hash, b * 8, idx, littleEndianField(8))

fn find_so_side(name_idx: int) -> int:
    if g_so_side_hash_cap == 0:
        return -1
    nm := istr_get(name_idx)
    b := bitAnd(str_hash(nm), g_so_side_hash_cap - 1)
    i := decodeField(g_so_side_hash, b * 8, signedLittleEndianField(8))
    loop:
        if i < 0:
            return -1
        if streq(nm, g_so_side_name[i]) != 0:
            return i
        i = decodeField(g_so_side_next, i * 8, signedLittleEndianField(8))
    return -1

// Materialize a side-table entry into the symbol table on first lookup and return
// the new symbol index. Call only when the main table has no entry for the name;
// otherwise an index file in the user's home directory could override a
// declaration in user source.
fn so_materialize(side_i: int) -> int:
    fni := str_intern(g_so_side_name[side_i])
    si := g_sym_count
    grow_syms(si + 1)
    sym_set_name(si, fni)
    sym_set_kind(si, SYM_SO_FN)
    sym_set_type(si, decodeField(g_so_side_tags, side_i * 8, signedLittleEndianField(8)))
    sym_set_node(si, decodeField(g_so_side_type, side_i * 8, signedLittleEndianField(8)))
    // External packages are imported by the entry unit; their public symbols
    // belong to that unit's library, not to the global namespace.
    sym_set_owner(si, lib_lookup_path(g_source_name))
    sym_set_pub(si, 1)
    g_sym_count = si + 1
    sym_name_map_insert(si)
    return si

fn import_push(sm_id: int):
    if g_import_scan_sm >= 0 && g_import_scan_sm != sm_id:
        grow_import_edges(g_import_edge_count + 1)
        encodeField(g_import_from_sm, g_import_edge_count * 8, g_import_scan_sm, littleEndianField(8))
        encodeField(g_import_to_sm, g_import_edge_count * 8, sm_id, littleEndianField(8))
        g_import_edge_count = g_import_edge_count + 1
    grow_import_sms(g_import_count + 1)
    encodeField(g_import_sm, g_import_count * 8, sm_id, littleEndianField(8))
    g_import_count = g_import_count + 1

fn import_known_fid(fni: int) -> int:
    i: mut = 0
    loop:
        if i >= state.mods.moduleCount:
            return 0
        if modRowFile(state, i) == fni:
            return 1
        i = i + 1

// Same source path registered under a different fileid (self-import, or a
// manifest importing the main unit) must not be parsed twice: the second parse
// would append a duplicate declaration set. The main unit's path is registered
// when res_imports starts, so this also covers `import <main>`.
fn import_known_path(path: string) -> int:
    plen := strlen(path)
    if plen == 0:
        return 0
    i: mut = 0
    loop:
        if i >= state.files.fileCount:
            return 0
        p := fileRowPath(state, i)
        if strlen(p) == plen && streq(p, path) != 0:
            return 1
        i = i + 1
    return 0
    return 0

// Register one imported file and queue it for scanning. Returns -1 when the
// fileid is the main file or already loaded, otherwise the SourceManager id.
fn import_add(path: string, fid_str: string, content: string, alias_str: string)-> int:
    fni := str_intern(fid_str)
    if fni == g_main_fni:
        return -1
    if import_known_fid(fni) != 0:
        return -1
    if import_known_path(path) != 0:
        return -1
    sm := sm_add_file(path, content)
    reg_fileid_sm(fid_str, path, sm)
    alias_ni: mut = fni
    if strlen(alias_str) > 0:
        alias_ni = str_intern(alias_str)
    modRowSetAlias(state, state.mods.moduleCount, alias_ni)
    modRowSetFile(state, state.mods.moduleCount, fni)
    modRowSetPath(state, state.mods.moduleCount, path)
    state.mods.moduleCount = state.mods.moduleCount + 1
    import_push(sm)
    return sm

// Scan the token stream most recently produced by tokenize() for import edges.
// Resolution paths keep the historical base (main source dir + target roots).
fn import_scan_tokens(pdiag: string):
    i: mut = 0
    loop:
        if i >= g_token_count:
            break
        tk := decodeField(g_tokens, i * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8))
        if tk == T_IMPORT:
            pos: mut = i + 1
            is_project: mut = 0
            project_name: mut = ""
            if pos < g_token_count && decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8)) == T_AT:
                is_project = 1
                pos = pos + 1
                if pos < g_token_count && decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8)) == T_IDENT:
                    project_name = istr_get(decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8)))
                    pos = pos + 1
            import_fileid: mut = ""
            if pos < g_token_count && decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8)) == T_IDENT:
                import_fileid = istr_get(decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8)))
                pos = pos + 1
                loop:
                    if pos + 1 < g_token_count && decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8)) == T_PATHSEP && decodeField(g_tokens, (pos + 1) * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8)) == T_IDENT:
                        import_fileid = import_fileid + "::" + istr_get(decodeField(g_tokens, (pos + 1) * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8)))
                        pos = pos + 2
                    else:
                        break
            alias_str: mut = ""
            if pos < g_token_count && decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8)) == T_COLON_DECL:
                pos = pos + 1
                if pos < g_token_count && decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_KIND, signedLittleEndianField(8)) == T_IDENT:
                    alias_str = istr_get(decodeField(g_tokens, pos * ESZ_TOKEN + OFF_TK_LEXEME, signedLittleEndianField(8)))
                    pos = pos + 1
            path: mut = ""
            content: mut = ""
            if strlen(import_fileid) > 0 && streq(import_fileid, istr_get(g_main_fni)) != 0:
                i = pos
                next
            if strlen(import_fileid) > 0:
                if is_project != 0:
                    proj_toml: mut = "src/" + project_name + "/Core.toml"
                    ptc := readFile(proj_toml)
                    if strlen(ptc) > 0:
                        pn := extract_toml_name(ptc)
                        if strlen(pn) > 0 && streq(pn, project_name) == 0:
                            if g_silent_stdout == 0:
                                print("  warning: @")
                                print(project_name)
                                print(" toml name='")
                                print(pn)
                                println("' mismatch")
                    path = "src/" + project_name + "/" + import_fileid + ".cr"
                    content = module_get_source(path)
                else:
                    fs_path: mut = import_fileid
                    pi: mut = 0
                    loop:
                        if pi >= strlen(fs_path):
                            break
                        if byteLoad(fs_path, pi) == 58 && pi + 1 < strlen(fs_path) && byteLoad(fs_path, pi+1) == 58:
                            fs_path = substr(fs_path, 0, pi) + "/" + substr(fs_path, pi+2, strlen(fs_path)-pi-2)
                        pi = pi + 1
                    home_dir: mut = getEnv("HOME")
                    if strlen(home_dir) > 0:
                        so_idx_path: mut = targetSoIndexPath(home_dir, fs_path)
                        so_idx := readFile(so_idx_path)
                        if strlen(so_idx) > 0:
                            reg_so_funcs(so_idx, fs_path)
                    path = g_source_dir + fs_path + ".cr"
                    content = module_get_source(path)
                    ri: mut = 0
                    loop:
                        if strlen(content) > 0:
                            break
                        if ri >= targetImportRootCount():
                            break
                        root := targetImportRoot(ri)
                        if strlen(root) > 0:
                            path = root + fs_path + ".cr"
                            content = module_get_source(path)
                        ri = ri + 1
                    if strlen(content) == 0:
                        path = fs_path + ".cr"
                        content = module_get_source(path)
                    if strlen(content) == 0:
                        if g_silent_stdout == 0:
                            print("!! import fail: ")
                            println(import_fileid)
                if strlen(content) > 0:
                    // The entry file is identified by its path, not by an
                    // interned fileid: a file without a `fileid` declaration
                    // falls back to the import lexeme, so a cycle back to the
                    // entry would otherwise load a second copy of main.
                    // Direct self-reference from the entry itself (e.g.
                    // `_import.cr` listing `main`) is a no-op because the
                    // entry's declarations are already in this unit. Reaching
                    // the entry from another file (A -> B -> A) is a real
                    // cycle and must be diagnosed.
                    if strlen(g_source_name) > 0 && streq(path, g_source_name) != 0:
                        self_ctx: mut = 0
                        if g_source_file >= 0:
                            scan_path := sm_file_path(g_source_file)
                            if streq(scan_path, g_source_name) != 0:
                                self_ctx = 1
                            // A directory manifest lists every file, including
                            // its own directory's entry unit; that is a shared
                            // import list, not a dependency cycle.
                            spl := strlen(scan_path)
                            if spl >= 10 && streq(substr(scan_path, spl - 10, 10), "_import.cr") != 0:
                                self_ctx = 1
                        if self_ctx != 0:
                            content = ""
                        else:
                            add_error(pdiag, "import cycle: '" + import_fileid + "' resolves to the entry file")
                            content = ""
                if strlen(content) > 0:
                    // Dependency direction is a property of the import edge, not
                    // only of symbol lookup: reject the load itself so a library
                    // cannot pull in code from a layer it may not depend on.
                    from_lib := sm_file_lib(g_source_file)
                    to_lib := lib_for_path(path)
                    if lib_can_import(from_lib, to_lib) == 0:
                        add_error(pdiag, "cannot import '" + import_fileid + "' (" + lib_name(from_lib) + " -> " + lib_name(to_lib) + "): library dependency direction")
                        content = ""
                if strlen(content) > 0:
                    loaded_fid: mut = get_fileid(content)
                    if strlen(loaded_fid) == 0:
                        loaded_fid = import_fileid
                    if import_known_fid(str_intern(loaded_fid)) == 0:
                        if g_silent_stdout == 0:
                            print("  -> ")
                            println(path)
                        import_add(path, loaded_fid, content, alias_str)
            i = pos
            next
        i = i + 1

fn import_scan_text(pdiag: string, path: string, text: string):
    // Manifests occupy SourceManager lines only. They never enter g_import_sm,
    // so they are never parsed as declarations, and they get no g_files row
    // because fileids are program-visible identifiers. Diagnostics fall back to
    // SourceManager line ranges when a line has no fileid (sm_for_line).
    sm := sm_add_virtual(path, text)
    tokenize(pdiag, sm, 0)
    import_scan_tokens(pdiag)

// Raw-byte count of non-overlapping "import" occurrences in `src`. This is the
// pre-token scan only: `res_imports` below is the authoritative import resolver,
// and a hit here says nothing about comments, string literals or identifier
// boundaries. A matched span is consumed as a whole, so "importimport" counts
// twice, and a match ending exactly at strlen(src) is included.
fn detect_imports(src: string) -> int: strCount(src, "import")

// Walk ancestors root-first so the resulting import order matches the old
// prepended manifest order (outermost ancestor, ..., source dir, stdlib).
fn import_scan_ancestors(pdiag: string, dir: string):
    pd := parent_dir(dir)
    if strlen(pd) > 0 && streq(pd, dir) == 0:
        import_scan_ancestors(pdiag, pd)
    ic := load_imports(dir)
    if strlen(ic) > 0:
        import_scan_text(pdiag, dir + "_import.cr", ic)

// Resolve the import graph for a fresh compilation: reset module/file state,
// register the main file, scan ancestor manifests, the stdlib manifest, the
// prelude, and the main file, then scan queued imports in order. Finishes by
// rebinding the globals to the main file's SourceManager record.
fn res_imports(pdiag: string):
    lib_export_reset()
    state.mods.moduleCount = 0
    g_mod_cap = 0
    g_import_count = 0
    g_import_cap = 0
    g_import_edge_count = 0
    g_import_edge_cap = 0
    g_import_scan_sm = -1
    state.files.fileCount = 0
    g_file_cap = 0
    g_line_count = 0

    // Main file was registered by the caller as SourceManager file 0.
    g_main_sm = 0
    main_fid: mut = get_fileid(sm_main_text())
    if strlen(main_fid) == 0:
        main_fid = "main"
    g_main_fni = reg_fileid_sm(main_fid, g_source_path, g_main_sm)
    import_push(g_main_sm)

    // Manifests contribute import edges only; they are never parsed as code.
    import_scan_ancestors(pdiag, g_source_dir)
    // CORE_SELF_HOST builds compile build/corec_self.cr, a concatenation that
    // already embeds src/stdlib/fmt.cr. Importing the stdlib manifest here
    // would register a second copy of fmt under @std, mangle every colliding
    // name (strlen@@user, strlen@@std, ...), and leave the compiler's direct
    // IR calls (which carry plain names) unresolved at ELF link time. Keep the
    // skip scoped to that bootstrap input: ordinary programs compiled with the
    // env var set still import fmt normally.
    src_is_selfhost_concat: mut = 0
    if streq(getEnv("CORE_SELF_HOST"), "1") != 0:
        if streq(basename(g_source_path), "corec_self.cr") != 0:
            src_is_selfhost_concat = 1
    if src_is_selfhost_concat == 0:
        sic := load_imports("src/stdlib/")
        if strlen(sic) > 0:
            import_scan_text(pdiag, "src/stdlib/_import.cr", sic)

    // The static runtime is a real file but not an import module. Scan its
    // edges before the main file, matching the old prepended order.
    g_import_scan_sm = -1
    if g_prelude_sm >= 0:
        tokenize(pdiag, g_prelude_sm, 0)
        import_scan_tokens(pdiag)
    // Main file edges next, then the recursive BFS.
    g_import_scan_sm = g_main_sm
    tokenize(pdiag, g_main_sm, 0)
    import_scan_tokens(pdiag)
    idx: mut = 1
    loop:
        if idx >= g_import_count:
            break
        sm := decodeField(g_import_sm, idx * 8, signedLittleEndianField(8))
        g_import_scan_sm = sm
        tokenize(pdiag, sm, 0)
        import_scan_tokens(pdiag)
        idx = idx + 1
    g_import_scan_sm = -1

    g_source_len = strlen(sm_main_text())
    g_source_file = g_main_sm
    g_line_base = sm_file_line_base(g_main_sm)
    // The flat line space is the SourceManager line space itself.
    g_line_count = g_sm_line_count
