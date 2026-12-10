// === syscall.cr ===
// Linux syscall sequences for the OS axis.
// Convention: syscall number in rax; arguments in rdi, rsi, rdx, r10, r8, r9;
// syscall instruction 0F 05; return value in rax.
//
// linuxSyscallEmit receives the call event's consecutive argument variables,
// loads them into Linux syscall order (rax, rdi, rsi, rdx, r10, r8, r9), emits
// the instruction and stores rax according to the event's destination.
//
// The architecture emitter passes the call event's buffer, position, argument
// variables and destination here; this module owns the register layout.

// The Linux syscall builtins the frontend recognizes by name. The name is the
// source-level builtin; everything after this lookup is typed.
enum LinuxSyscallBuiltin:
    | Syscall3
    | Syscall4
    | Syscall6

fn linuxSyscallKindOf(name: string) -> LinuxSyscallBuiltin?:
    return match name:
        | "syscall3" => LinuxSyscallBuiltin::Syscall3
        | "syscall4" => LinuxSyscallBuiltin::Syscall4
        | "syscall6" => LinuxSyscallBuiltin::Syscall6
        | _ => none

fn linuxSyscallName(kind: LinuxSyscallBuiltin) -> string:
    return match kind:
        | LinuxSyscallBuiltin::Syscall3 => "syscall3"
        | LinuxSyscallBuiltin::Syscall4 => "syscall4"
        | LinuxSyscallBuiltin::Syscall6 => "syscall6"

// Argument count including the syscall number: number, then rdi/rsi/rdx/r10/r8/r9.
fn linuxSyscallArgumentCount(kind: LinuxSyscallBuiltin) -> int:
    return match kind:
        | LinuxSyscallBuiltin::Syscall3 => 4
        | LinuxSyscallBuiltin::Syscall4 => 5
        | LinuxSyscallBuiltin::Syscall6 => 7

fn linuxSyscallHandled(name: string) -> bool:
    return match linuxSyscallKindOf(name):
        | none => false
        | found => true

// Emit one Linux syscall builtin. The call event carries consecutive argument
// variables; this module lays out the Linux register order.
fn linuxSyscallEmit(name: string, firstArgument: int, count: int, destination: HitOperand?, buf: string, pos: int, backend: &mut X86Backend, encoding: &HitEncoding) -> int:
    kind := match linuxSyscallKindOf(name):
        | none => return Err X86Error::UnknownSyscall(<name: name>)
        | found => found
    required := linuxSyscallArgumentCount(kind)
    if backend.bigEnabled || firstArgument < 0 || count != required:
        return Err X86Error::UnsupportedSyscallShape(<name: linuxSyscallName(kind), count: count, required: required>)
    registers := [0, 7, 6, 2, 10, 8, 9]
    written: mut = 0
    for argument in 0..count:
        written += e2LoadVar(backend, buf, pos + written, registers[argument], firstArgument + argument)
    written += e2Syscall(buf, pos + written)
    if destination != none:
        written += x86StoreValue(backend, destination, buf, pos + written, 0, encoding)
    return written
