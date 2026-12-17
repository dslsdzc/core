// === runtime_abi.cr ===
// The runtime ABI: functions the runtime object and the OS axis provide.
//
// They are declared here like any other function, with no body: a declaration
// without a body names something the compiler or the runtime supplies. The
// compiler does not keep a list of these names; it reads this module.
//
// `@[!extern]` is the runtime's side of that boundary.

@[!extern]
@[!pub]
fn alloc(size: int) -> string

@[!extern]
@[!pub]
fn strlen(text: string) -> int

// Representation boundary used by the low-level runtime implementation. The
// language itself treats strings as text and integers as mathematical values;
// the backend maps these two calls to the target's word representation.
@[!extern]
@[!pub]
fn runtimeStringWord(value: string) -> int

@[!extern]
@[!pub]
fn runtimeWordString(value: int) -> string

// The decimal runtime keeps its exact scaled representation. This boundary is
// consumed by the standard library's decimal conversion/formatting code; V6
// source does not expose the representation as an `@` primitive.
@[!extern]
@[!pub]
fn runtimeRawInt(value: dyn) -> int

@[!extern]
@[!pub]
fn get_arg(index: int) -> string

@[!extern]
@[!pub]
fn core_arr_concat2(left: dyn, right: dyn) -> string

@[!extern]
@[!pub]
fn syscall3(number: int, first: dyn, second: dyn, third: dyn) -> int

@[!extern]
@[!pub]
fn syscall4(number: int, first: dyn, second: dyn, third: dyn, fourth: dyn) -> int

@[!extern]
@[!pub]
fn syscall6(number: int, first: dyn, second: dyn, third: dyn, fourth: dyn, fifth: dyn, sixth: dyn) -> int

@[!extern]
@[!pub]
fn fiber_init(entry: dyn, stack: dyn) -> int

@[!extern]
@[!pub]
fn fiber_switch(from: dyn, to: dyn) -> int

@[!extern]
@[!pub]
fn sched_call_0() -> int

@[!extern]
@[!pub]
fn sched_call_1(first: dyn) -> int

@[!extern]
@[!pub]
fn sched_call_2(first: dyn, second: dyn) -> int

@[!extern]
@[!pub]
fn sched_call_3(first: dyn, second: dyn, third: dyn) -> int

@[!extern]
@[!pub]
fn sched_call_4(first: dyn, second: dyn, third: dyn, fourth: dyn) -> int

@[!extern]
@[!pub]
fn g_set_curg(arena: dyn)

@[!extern]
@[!pub]
fn g_get_curg() -> int

@[!extern]
@[!pub]
fn m_start_workers(count: int)

@[!extern]
@[!pub]
fn rt_m_idx() -> int

@[!extern]
@[!pub]
fn rt_set_m_idx(value: int)

@[!extern]
@[!pub]
fn rt_sigreturn_stub() -> int

@[!extern]
@[!pub]
fn rt_current_arena() -> int

@[!extern]
@[!pub]
fn rt_set_current_arena(arena: dyn)

@[!extern]
@[!pub]
fn rt_arena_suspend() -> int

@[!extern]
@[!pub]
fn rt_set_arena_suspend(value: int)

@[!extern]
@[!pub]
fn rt_atomic_load(address: dyn) -> int

@[!extern]
@[!pub]
fn rt_atomic_store(address: dyn, value: int)

@[!extern]
@[!pub]
fn rt_atomic_xchg(address: dyn, value: int) -> int

@[!extern]
@[!pub]
fn rt_atomic_cas(address: dyn, expected: int, desired: int) -> int

@[!extern]
@[!pub]
fn rt_atomic_fetch_add(address: dyn, value: int) -> int

@[!extern]
@[!pub]
fn rt_sp() -> int
