// === mctt.cr ===
// Term and substitution constructors for the kernel arena, plus the typing
// context stack. Each mk_* helper allocates one five-slot node and fills the
// slots described in term_io.cr; allocation failure propagates as -1.

// Term constructors.
fn mk_typ(i : int) -> int:
    n := kern_new(K_TYP)
    kern_set(n , 1 , i)
    return n

fn mk_pi(a : int , b : int) -> int:
    n := kern_new(K_PI)
    kern_set(n , 1 , a)
    kern_set(n , 2 , b)
    return n

fn mk_natrec(a : int , mz : int , ms : int , m : int) -> int:
    n := kern_new(K_NATREC)
    kern_set(n , 1 , a)
    kern_set(n , 2 , mz)
    kern_set(n , 3 , ms)
    kern_set(n , 4 , m)
    return n

fn mk_nat() -> int:
    return kern_new(K_NAT)
fn mk_zero() -> int:
    return kern_new(K_ZERO)

fn mk_succ(e : int) -> int:
    n := kern_new(K_SUCC)
    kern_set(n , 1 , e)
    return n

fn mk_fn(a : int, m : int) -> int:
    n := kern_new(K_FN)
    kern_set(n , 1 , a)
    kern_set(n , 2 , m)
    return n

fn mk_app(m : int, n : int) -> int:
    // Do not shadow the second parameter: `n := kern_new(...)` made the node
    // its own second child, a self-cycle that crashed readback/printing of any
    // neutral application.
    node := kern_new(K_APP)
    kern_set(node , 1 , m)
    kern_set(node , 2 , n)
    return node

fn mk_var(x : int) -> int:
    n := kern_new(K_VAR)
    kern_set(n , 1 , x)
    return n

// Substitution constructors. S_ID and S_WEAKEN carry no children and store the
// variant in slot 4; S_COMPOSE and S_EXTEND use slots 1 and 2.
fn mk_sub(e : int, s : int) -> int:
    n := kern_new(K_SUB)
    kern_set(n , 1 , e)
    kern_set(n , 2 , s)
    return n

fn mk_id() -> int:
    n := kern_new(K_SUB)
    kern_set(n , 4 , S_ID)
    return n

fn mk_weaken() -> int:
    n := kern_new(K_SUB)
    kern_set(n , 4 , S_WEAKEN)
    return n

fn mk_compose(s1 : int, s2 : int) -> int:
    n := kern_new(K_SUB)
    kern_set(n , 1 , s1)
    kern_set(n , 2 , s2)
    kern_set(n , 4 , S_COMPOSE)
    return n

fn mk_extend(s : int, e : int) -> int:
    n := kern_new(K_SUB)
    kern_set(n , 1 , s)
    kern_set(n , 2 , e)
    kern_set(n , 4 , S_EXTEND)
    return n

fn kern_kind(e : int) -> int:
    return kern_get(e , 0)
fn exp_a(e : int) -> int:
    return kern_get(e , 1)
fn exp_b(e : int) -> int:
    return kern_get(e , 2)

// Typing context: a growable stack of term nodes. The buffer appends newest
// bindings at the end; de Bruijn index 0 is the last element.
g_ctx_buf : string , mut
g_ctx_len : int , mut = 0
g_ctx_cap : int , mut = 0

// Push a type onto the context, doubling the cell buffer when it is full.
fn ctx_extend(a : int):
    if g_ctx_len >= g_ctx_cap:
        nc: mut = g_ctx_cap * 2
        if nc == 0:
            nc = 16
        nb := alloc( nc * 8 )
        i: mut = 0
        loop:
            if i >= g_ctx_len:
                break
            encodeField(nb, i * 8, decodeField(g_ctx_buf, i * 8, signedLittleEndianField(8)), littleEndianField(8))
            i = i + 1
        g_ctx_buf = nb
        g_ctx_cap = nc
    encodeField(g_ctx_buf, g_ctx_len * 8, a, littleEndianField(8))
    g_ctx_len = g_ctx_len + 1

// Return the type at de Bruijn index x (0 is the newest binding), or -1 when x
// is out of range.
fn ctx_get(x : int) -> int:
    if x < 0 || x >= g_ctx_len:
        return -1
    return decodeField(g_ctx_buf, (g_ctx_len - 1 -x) * 8, signedLittleEndianField(8))
