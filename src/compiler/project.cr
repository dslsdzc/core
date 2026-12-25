// === project.cr ===
// Project-level operations: reads Core.toml, resolves source files,
// provides memory layout to the backend.
// Depends on toml.cr for low-level key-value parsing.

// Set by load_project() — used by read_project_dir in main.cr
g_project_source_dir : string, mut
g_project_name : string, mut

// Load project config. Returns main_source, sets g_project_source_dir as side effect.
fn load_project(dir: string) -> string:
    sd : ., mut = ""
    toml_path : ., mut = dir
    if str_eq(get_char(dir, str_len(dir) - 1), "/") != 0:
        sd = dir
        toml_path = dir + "Core.toml"
    else:
        sd = dir + "/"
        toml_path = dir + "/Core.toml"

    tc := read_file(toml_path)
    pname : ., mut = ""
    if str_len(tc) > 0:
        pname = extract_toml_name(tc)
        lim := toml_get_int(tc, "arena_pool_limit")
        if lim > 0:
            g_arena_pool_limit_cfg = lim

    g_project_name = pname
    if str_len(g_project_name) == 0:
        fallback_name : ., mut = basename(dir)
        if str_eq(fallback_name, ".") != 0:
            cwd := get_cwd()
            if str_len(cwd) > 0:
                fallback_name = basename(cwd)
        if str_len(fallback_name) == 0 || str_eq(fallback_name, ".") != 0 || str_eq(fallback_name, "..") != 0 || str_eq(fallback_name, "/") != 0:
            fallback_name = "a.out"
        g_project_name = fallback_name

    main_path : ., mut = sd + "main.cr"
    source := read_file(main_path)

    g_project_source_dir = sd
    if str_len(pname) > 0:
        print("  project: ")
        println(pname)
    if str_len(source) > 0:
        print("  main.cr: ")
        println(main_path)

    return source

// ─── Platform regions (Core.toml `[regions.<ID>]`, S13) ───────────────────
// The region table is a compile-time input for `allocat(ID)`:
//   [regions.UART_MMIO]
//   base = 0x7fff0000
//   capacity = 4096
//   access = "read_write"
// `base` accepts decimal or 0x/0X hexadecimal, `capacity` counts bytes, and
// `access` is exactly "read_only" or "read_write". Missing/invalid fields are
// not backfilled with defaults: the region is marked invalid so `allocat`
// reports a compile-time error. The file content hash participates in the IR
// cache identity (see main.cr), so a mapping change cannot reuse stale IR.

fn platform_regions_reset():
    g_plat_region_count = 0
    g_plat_region_cap = 0
    g_plat_region_name = ""
    g_plat_region_base = ""
    g_plat_region_capacity = ""
    g_plat_region_access = ""
    g_plat_config_found = 0
    g_plat_config_error = 0
    g_plat_config_hash = 0

fn plat_grow_regions(needed: int):
    if needed <= g_plat_region_cap:
        return
    nc : ., mut = g_plat_region_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    n1 := alloc(nc * 8)
    _dyncpy(g_plat_region_name, g_plat_region_cap * 8, n1)
    g_plat_region_name = n1
    n2 := alloc(nc * 8)
    _dyncpy(g_plat_region_base, g_plat_region_cap * 8, n2)
    g_plat_region_base = n2
    n3 := alloc(nc * 8)
    _dyncpy(g_plat_region_capacity, g_plat_region_cap * 8, n3)
    g_plat_region_capacity = n3
    n4 := alloc(nc * 8)
    _dyncpy(g_plat_region_access, g_plat_region_cap * 8, n4)
    g_plat_region_access = n4
    g_plat_region_cap = nc

fn platform_region_find(name_ni: int) -> int:
    i : ., mut = 0
    loop:
        if i >= g_plat_region_count:
            return -1
        if cell_load(g_plat_region_name, i * 8) == name_ni:
            return i
        i = i + 1
    return -1

fn platform_region_count() -> int:
    return g_plat_region_count
fn platform_region_name(i: int) -> int:
    return cell_load(g_plat_region_name, i * 8)
fn platform_region_base(i: int) -> int:
    return cell_load(g_plat_region_base, i * 8)
fn platform_region_capacity(i: int) -> int:
    return cell_load(g_plat_region_capacity, i * 8)
fn platform_region_access(i: int) -> int:
    return cell_load(g_plat_region_access, i * 8)

// Region row that owns a configured base address, or -1. `allocat` lowers to
// IR_ALLOC_AT(base, capacity, align); the producer maps the node back to its
// logical region to recover access (= who owns the materialization).
fn platform_region_find_base(base: int) -> int:
    i : ., mut = 0
    loop:
        if i >= g_plat_region_count:
            return -1
        if cell_load(g_plat_region_base, i * 8) == base:
            return i
        i = i + 1
    return -1

fn plat_line_end(s: string, start: int) -> int:
    slen := str_len(s)
    p : ., mut = start
    loop:
        if p >= slen:
            return slen
        if cell_load_byte(s, p) == 10:
            return p
        p = p + 1
    return slen

fn plat_skip_ws(s: string, p: int, e: int) -> int:
    q : ., mut = p
    loop:
        if q >= e:
            return e
        c := cell_load_byte(s, q)
        if c != 32 && c != 9 && c != 13:
            return q
        q = q + 1
    return e

fn plat_trim_end(s: string, p: int, e: int) -> int:
    q : ., mut = e
    loop:
        if q <= p:
            return p
        c := cell_load_byte(s, q - 1)
        if c != 32 && c != 9 && c != 13:
            return q
        q = q - 1
    return p

fn plat_starts_with(s: string, p: int, e: int, prefix: string) -> int:
    pl := str_len(prefix)
    if p + pl > e:
        return 0
    i : ., mut = 0
    loop:
        if i >= pl:
            return 1
        if cell_load_byte(s, p + i) != cell_load_byte(prefix, i):
            return 0
        i = i + 1
    return 0

// Parse an unsigned decimal/hex integer in [p, e). -1 = malformed/empty.
fn plat_parse_uint(s: string, p: int, e: int) -> int:
    q : ., mut = p
    base : ., mut = 10
    if e - q >= 2 && cell_load_byte(s, q) == 48:
        c1 := cell_load_byte(s, q + 1)
        if c1 == 120 || c1 == 88:
            base = 16
            q = q + 2
    val : ., mut = 0
    digits : ., mut = 0
    loop:
        if q >= e:
            break
        c := cell_load_byte(s, q)
        d : ., mut = -1
        if c >= 48 && c <= 57:
            d = c - 48
        else if base == 16 && c >= 97 && c <= 102:
            d = c - 87
        else if base == 16 && c >= 65 && c <= 70:
            d = c - 55
        if d < 0:
            // Trailing whitespace or a `#` comment ends the numeric value.
            if digits > 0 && (c == 32 || c == 9 || c == 13 || c == 35):
                break
            return -1
        val = val * base + d
        digits = digits + 1
        q = q + 1
    if digits <= 0:
        return -1
    return val

// Parse a quoted string value in [p, e). Empty means malformed.
fn plat_parse_quoted(s: string, p: int, e: int) -> string:
    if p >= e || cell_load_byte(s, p) != 34:
        return ""
    q : ., mut = p + 1
    loop:
        if q >= e:
            return ""
        if cell_load_byte(s, q) == 34:
            return str_sub(s, p + 1, q - p - 1)
        q = q + 1
    return ""

fn plat_set_region_field(idx: int, key: string, val_s: string, val_p: int, val_e: int):
    if platform_region_access(idx) == 3:
        return
    if str_eq(key, "base") != 0:
        v := plat_parse_uint(val_s, val_p, val_e)
        if v < 0:
            cell_store(g_plat_region_access, idx * 8, 3)
            g_plat_config_error = 1
        else:
            cell_store(g_plat_region_base, idx * 8, v)
        return
    if str_eq(key, "capacity") != 0:
        v2 := plat_parse_uint(val_s, val_p, val_e)
        if v2 <= 0:
            cell_store(g_plat_region_access, idx * 8, 3)
            g_plat_config_error = 1
        else:
            cell_store(g_plat_region_capacity, idx * 8, v2)
        return
    if str_eq(key, "access") != 0:
        acc := plat_parse_quoted(val_s, val_p, val_e)
        if str_eq(acc, "read_only") != 0:
            cell_store(g_plat_region_access, idx * 8, 1)
        else if str_eq(acc, "read_write") != 0:
            cell_store(g_plat_region_access, idx * 8, 2)
        else:
            cell_store(g_plat_region_access, idx * 8, 3)
            g_plat_config_error = 1

fn platform_regions_parse(text: string):
    slen := str_len(text)
    line_start : ., mut = 0
    cur : ., mut = -1
    loop:
        if line_start >= slen:
            break
        line_end := plat_line_end(text, line_start)
        ps := plat_skip_ws(text, line_start, line_end)
        pe := plat_trim_end(text, ps, line_end)
        if ps < pe:
            c0 := cell_load_byte(text, ps)
            if c0 == 91:
                // Section header: only [regions.<ID>] is meaningful here.
                if cell_load_byte(text, pe - 1) != 93:
                    g_plat_config_error = 1
                    cur = -1
                else:
                    is_inner := plat_skip_ws(text, ps + 1, pe - 1)
                    ie_inner := plat_trim_end(text, is_inner, pe - 1)
                    if plat_starts_with(text, is_inner, ie_inner, "regions.") != 0:
                        id_p := is_inner + 8
                        id_s := str_sub(text, id_p, ie_inner - id_p)
                        if str_len(id_s) <= 0:
                            g_plat_config_error = 1
                            cur = -1
                        else:
                            ni := str_intern(id_s)
                            dup := platform_region_find(ni)
                            if dup >= 0:
                                // Duplicate resource id: both definitions are
                                // rejected rather than silently last-wins.
                                cell_store(g_plat_region_access, dup * 8, 3)
                                g_plat_config_error = 1
                                cur = -1
                            else:
                                plat_grow_regions(g_plat_region_count + 1)
                                ci := g_plat_region_count
                                cell_store(g_plat_region_name, ci * 8, ni)
                                cell_store(g_plat_region_base, ci * 8, 0)
                                cell_store(g_plat_region_capacity, ci * 8, 0)
                                cell_store(g_plat_region_access, ci * 8, 0)
                                g_plat_region_count = ci + 1
                                cur = ci
                    else:
                        cur = -1
            else if c0 == 35:
                // comment
            else if cur >= 0:
                eq : ., mut = -1
                k : ., mut = ps
                loop:
                    if k >= pe:
                        break
                    if cell_load_byte(text, k) == 61:
                        eq = k
                        break
                    k = k + 1
                if eq >= 0:
                    ks := plat_skip_ws(text, ps, eq)
                    ke := plat_trim_end(text, ks, eq)
                    vs := plat_skip_ws(text, eq + 1, pe)
                    ve := plat_trim_end(text, vs, pe)
                    if ks < ke:
                        key := str_sub(text, ks, ke - ks)
                        plat_set_region_field(cur, key, text, vs, ve)
        if line_end >= slen:
            break
        line_start = line_end + 1
    // Finalize: no field is optional and no default address/permission exists.
    i : ., mut = 0
    loop:
        if i >= g_plat_region_count:
            break
        acc2 := platform_region_access(i)
        if acc2 == 0:
            cell_store(g_plat_region_access, i * 8, 3)
            g_plat_config_error = 1
        else if acc2 != 3:
            b := platform_region_base(i)
            c := platform_region_capacity(i)
            if b <= 0 || c <= 0:
                cell_store(g_plat_region_access, i * 8, 3)
                g_plat_config_error = 1
            else if b % 8 != 0:
                // `allocat` elements are `int` cells; a misaligned base cannot
                // satisfy the target layout.
                cell_store(g_plat_region_access, i * 8, 3)
                g_plat_config_error = 1
        i = i + 1

// ─── Execution-domain configuration (Core.toml [execution], task-26) ──────
// [execution]
// default = "cpu"
// [execution.domain.gpu]
// backend = "cuda"
// device = "0"
// alias = "fast"
// available = true
// The same Core.toml content hash (g_plat_config_hash) enters the IR cache
// identity, so a domain/alias/backend change cannot reuse stale IR.
fn exec_cfg_reset():
    g_exec_cfg_found = 0
    g_exec_cfg_error = 0
    g_exec_cfg_default_ni = -1
    g_exec_cfg_domain_count = 0
    g_exec_cfg_domain_cap = 0

fn exec_cfg_find(name_ni: int) -> int:
    i : ., mut = 0
    loop:
        if i >= g_exec_cfg_domain_count:
            return -1
        if cell_load(g_exec_cfg_domain_name, i * 8) == name_ni:
            return i
        i = i + 1
    return -1

fn exec_cfg_alias_find(alias_ni: int) -> int:
    i : ., mut = 0
    loop:
        if i >= g_exec_cfg_domain_count:
            return -1
        if alias_ni >= 0 && cell_load(g_exec_cfg_domain_alias, i * 8) == alias_ni:
            return i
        i = i + 1
    return -1

fn exec_cfg_word(s: string, p: int, e: int) -> string:
    q : ., mut = p
    loop:
        if q >= e:
            return str_sub(s, p, e - p)
        c := cell_load_byte(s, q)
        if c == 32 || c == 9 || c == 13 || c == 35:
            return str_sub(s, p, q - p)
        q = q + 1
    return str_sub(s, p, e - p)

fn exec_cfg_parse(text: string):
    exec_cfg_reset()
    slen := str_len(text)
    line_start : ., mut = 0
    sec : ., mut = 0
    cur : ., mut = -1
    loop:
        if line_start >= slen:
            break
        line_end := plat_line_end(text, line_start)
        ps := plat_skip_ws(text, line_start, line_end)
        pe := plat_trim_end(text, ps, line_end)
        if ps < pe:
            c0 := cell_load_byte(text, ps)
            if c0 == 91:
                sec = 0
                cur = -1
                if cell_load_byte(text, pe - 1) == 93:
                    hs := plat_skip_ws(text, ps + 1, pe - 1)
                    he := plat_trim_end(text, hs, pe - 1)
                    if he - hs == 9 && plat_starts_with(text, hs, he, "execution") != 0:
                        g_exec_cfg_found = 1
                        sec = 1
                    else if plat_starts_with(text, hs, he, "execution.domain.") != 0:
                        g_exec_cfg_found = 1
                        sec = 2
                        name_s := str_sub(text, hs + 17, he - hs - 17)
                        if str_len(name_s) <= 0:
                            g_exec_cfg_error = 1
                        else:
                            ni := str_intern(name_s)
                            if exec_cfg_find(ni) >= 0:
                                g_exec_cfg_error = 1
                            else:
                                grow_exec_cfg_domains(g_exec_cfg_domain_count + 1)
                                ci := g_exec_cfg_domain_count
                                cell_store(g_exec_cfg_domain_name, ci * 8, ni)
                                cell_store_str(g_exec_cfg_domain_backend, ci * 8, "")
                                cell_store_str(g_exec_cfg_domain_device, ci * 8, "")
                                cell_store_str(g_exec_cfg_domain_alias, ci * 8, "")
                                cell_store(g_exec_cfg_domain_avail, ci * 8, 1)
                                g_exec_cfg_domain_count = ci + 1
                                cur = ci
            else if c0 == 35:
                cur = -1
            else if sec == 1 || sec == 2:
                eq : ., mut = -1
                k : ., mut = ps
                loop:
                    if k >= pe:
                        break
                    if cell_load_byte(text, k) == 61:
                        eq = k
                        break
                    k = k + 1
                if eq >= 0:
                    ks := plat_skip_ws(text, ps, eq)
                    ke := plat_trim_end(text, ks, eq)
                    vs := plat_skip_ws(text, eq + 1, pe)
                    ve := plat_trim_end(text, vs, pe)
                    if ks < ke && vs < ve:
                        key := str_sub(text, ks, ke - ks)
                        if sec == 1:
                            if str_eq(key, "default") != 0:
                                d := plat_parse_quoted(text, vs, ve)
                                if str_len(d) <= 0:
                                    g_exec_cfg_error = 1
                                else:
                                    g_exec_cfg_default_ni = str_intern(d)
                            else:
                                g_exec_cfg_error = 1
                        else if cur >= 0:
                            if str_eq(key, "backend") != 0:
                                v := plat_parse_quoted(text, vs, ve)
                                if str_len(v) <= 0:
                                    g_exec_cfg_error = 1
                                else:
                                    cell_store_str(g_exec_cfg_domain_backend, cur * 8, v)
                            else if str_eq(key, "device") != 0:
                                v2 := plat_parse_quoted(text, vs, ve)
                                cell_store_str(g_exec_cfg_domain_device, cur * 8, v2)
                            else if str_eq(key, "alias") != 0:
                                v3 := plat_parse_quoted(text, vs, ve)
                                cell_store_str(g_exec_cfg_domain_alias, cur * 8, v3)
                            else if str_eq(key, "available") != 0:
                                w := exec_cfg_word(text, vs, ve)
                                if str_eq(w, "false") != 0:
                                    cell_store(g_exec_cfg_domain_avail, cur * 8, 0)
                                else if str_eq(w, "true") != 0:
                                    cell_store(g_exec_cfg_domain_avail, cur * 8, 1)
                                else:
                                    g_exec_cfg_error = 1
                            else:
                                g_exec_cfg_error = 1
        if line_end >= slen:
            break
        line_start = line_end + 1
    if g_exec_cfg_found != 0:
        if g_exec_cfg_default_ni < 0:
            g_exec_cfg_error = 1
        else if exec_cfg_find(g_exec_cfg_default_ni) < 0:
            if str_eq(istr_get(g_exec_cfg_default_ni), "cpu") == 0:
                g_exec_cfg_error = 1
        i : ., mut = 0
        loop:
            if i >= g_exec_cfg_domain_count:
                break
            if str_len(cell_load_str(g_exec_cfg_domain_backend, i * 8)) <= 0:
                g_exec_cfg_error = 1
            al := cell_load_str(g_exec_cfg_domain_alias, i * 8)
            if str_len(al) > 0:
                if str_eq(al, istr_get(cell_load(g_exec_cfg_domain_name, i * 8))) != 0:
                    g_exec_cfg_error = 1
                j : ., mut = 0
                loop:
                    if j >= g_exec_cfg_domain_count:
                        break
                    if j != i:
                        if str_eq(al, istr_get(cell_load(g_exec_cfg_domain_name, j * 8))) != 0:
                            g_exec_cfg_error = 1
                        if str_eq(al, cell_load_str(g_exec_cfg_domain_alias, j * 8)) != 0:
                            g_exec_cfg_error = 1
                    j = j + 1
            i = i + 1

// Load the platform configuration from <dir>/Core.toml. A missing file leaves
// an empty table (allocat then reports the missing configuration); it never
// falls back to a default region. Returns 0; diagnostics happen at the use
// site so a project without allocat is unaffected.
fn platform_regions_load(dir: string) -> int:
    platform_regions_reset()
    exec_cfg_reset()
    path : ., mut = ""
    if str_len(dir) <= 0:
        path = "Core.toml"
    else if cell_load_byte(dir, str_len(dir) - 1) == 47:
        path = dir + "Core.toml"
    else:
        path = dir + "/Core.toml"
    tc := read_file(path)
    if str_len(tc) <= 0:
        return 0
    g_plat_config_found = 1
    g_plat_config_hash = str_hash(tc)
    platform_regions_parse(tc)
    exec_cfg_parse(tc)
    return 0
