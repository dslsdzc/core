# rt.s — x86-64 runtime for Core native binaries
# Provides: __builtin_alloc (bump allocator),
#           __builtin_get_arg (command-line argument access).
# Assemble: as -o rt.o rt.s
# Link: ld -o binary rt.o <other.o>

.intel_syntax noprefix

.section .data
rt_argc: .quad 0
rt_argv: .quad 0

.section .bss
.balign 4096
heap_start:
    .space 1024 * 1024 * 1024
heap_end:
.balign 8
current_g: .space 8  # legacy slot; current G now lives in %fs:0
main_tls:
    .space 32        # +0 current_g, +8 m_idx, +16 current_arena, +24 arena_suspend

.section .data
heap_ptr: .quad 0
# Current end of the active bump region. Starts at the static heap_end label and
# is replaced by mmap-backed regions when the static 1 GiB arena is exhausted.
heap_limit: .quad heap_end
empty_str_hdr: .quad 1
empty_str: .byte 0
.balign 8

# Hotpatch SIGHUP sigaction struct — registered in _start
hotpatch_sa:
    .quad _hotpatch_sighup    # sa_handler
    .quad 0                   # sa_flags
    .quad 0                   # sa_mask  (empty sigset_t, 8 bytes on x86-64)

.text

# _start — entry point: saves argc/argv, calls main, exits via syscall.
.globl _start
.type _start, @function
_start:
    # Save argc/argv from stack (Linux process initialization)
    mov rdi, [rsp]
    lea rsi, [rsp + 8]
    lea rax, [rip + rt_argc]
    mov [rax], rdi
    lea rax, [rip + rt_argv]
    mov [rax], rsi

    # Per-thread runtime state: %fs base -> main_tls.
    lea rsi, [rip + main_tls]
    mov edi, 0x1002          # ARCH_SET_FS
    mov eax, 158             # arch_prctl
    syscall
    mov rax, -1
    mov qword ptr fs:[0], rax
    xor eax, eax
    mov qword ptr fs:[8], rax
    mov rax, -1
    mov qword ptr fs:[16], rax
    xor eax, eax
    mov qword ptr fs:[24], rax

    # Initialize bump allocator heap pointer
    lea rax, [rip + heap_start]
    lea r10, [rip + heap_ptr]
    mov [r10], rax
    call _init_globals

    # Register SIGHUP handler — reloads .hotpatch.toml on SIGHUP
    lea rsi, [rip + hotpatch_sa]
    mov rdi, 1          # SIGHUP = 1
    xor rdx, rdx        # oldact = NULL
    mov r10d, 8         # sigsetsize = sizeof(sigset_t) on x86-64
    mov eax, 13         # rt_sigaction syscall
    syscall

    call main

    mov edi, eax
    mov eax, 231         # exit_group: all M workers
    syscall

# alloc(size: int) -> string (pointer)
# Allocate size bytes + 8-byte length header.
# Layout: [8-byte size][data...]
# Returns pointer to data (after the header).
# str_len(returned_ptr) = read_header(returned_ptr - 8) - 1 (minus null byte)
.globl alloc
.type alloc, @function
alloc:
    # rdi = requested_size (caller wants rdi usable bytes)
    mov r8, rdi          # save requested size in r8
    add rdi, 15          # size + 8(header) + 7(align)
    and rdi, -8          # align to 8

.Lalloc_try:
    lea r10, [rip + heap_ptr]
    mov rax, [r10]
    lea rdx, [rax + rdi]
    lea rcx, [rip + heap_limit]
    mov rcx, [rcx]
    cmp rdx, rcx
    ja .Lalloc_grow

.Lalloc_commit:
    mov [r10], rdx

    # Write requested size at header (before data ptr)
    mov [rax], r8

    # Zero-initialize the data portion only (skip header)
    push rax
    push rdx
    lea rdi, [rax + 8]
    xor eax, eax
    sub rdx, rdi
    mov rcx, rdx
    cld
    rep stosb
    pop rdx
    pop rax

    lea rax, [rax + 8]    # return ptr to data (after header)
    ret

# The static BSS heap is deliberately 1 GiB so every heap address stays inside
# a signed 32-bit RIP-relative displacement. When it fills, map another region
# with mmap and continue there instead of returning NULL (a NULL alloc used to
# surface as an unrelated cell_load SIGSEGV in the compiler).
.Lalloc_grow:
    # r8 = requested size, rdi = aligned total. Grow by at least 1 GiB, and by
    # the request size for larger allocations.
    mov rsi, 1073741824
    cmp rdi, rsi
    jbe .Lalloc_grow_len
    lea rsi, [rdi + 4096]
.Lalloc_grow_len:
    push rdi
    push rsi
    push r8
    mov eax, 9            # mmap
    xor edi, edi          # addr = NULL
    mov edx, 3            # PROT_READ|PROT_WRITE
    mov r10d, 34          # MAP_PRIVATE|MAP_ANONYMOUS
    mov r8, -1            # fd = -1
    xor r9d, r9d          # offset = 0
    syscall
    pop r8
    pop rsi
    pop rdi
    test rax, rax
    js .Lalloc_fail

    lea r10, [rip + heap_ptr]
    mov [r10], rax
    lea rcx, [rax + rsi]
    lea r11, [rip + heap_limit]
    mov [r11], rcx
    jmp .Lalloc_try

.Lalloc_fail:
    # Fail closed: a silent NULL return corrupts callers that cannot check it.
    mov edi, 132
    mov eax, 231          # exit_group
    syscall
    ud2


# get_arg(n: int) -> string
# Returns a copy of the nth command-line argument (0 = program name).
.globl get_arg
.type get_arg, @function
get_arg:
    mov rcx, [rip + rt_argc]
    cmp rdi, rcx
    jge .Larg_oob
    cmp rdi, 0
    jl .Larg_oob

    push r12
    mov rcx, [rip + rt_argv]
    mov r12, [rcx + rdi*8]      # r12 = argv[n]

    # strlen(r12)
    mov rdi, r12
    xor eax, eax
    mov rcx, -1
    repne scasb
    not rcx
    dec rcx                     # rcx = strlen

    # Allocate len + 1
    lea rdi, [rcx + 1]
    push rcx                    # save len
    call alloc
    pop rcx                     # rcx = len
    test rax, rax
    jz .Larg_alloc_fail

    # memcpy(rax, r12, len+1)
    mov rdi, rax
    push rax                    # save buffer start
    mov rsi, r12
    lea rcx, [rcx + 1]          # len+1 (include null)
    rep movsb
    pop rax                     # restore buffer start
    pop r12
    ret

.Larg_alloc_fail:
    xor eax, eax
    pop r12
    ret

.Larg_oob:
    lea rax, [rip + empty_str]
    ret

# _hotpatch_sighup — SIGHUP signal handler
# Reloads .hotpatch.toml via hp_load_config().
# Kernel saves/restores all registers across signal delivery.
.globl _hotpatch_sighup
.type _hotpatch_sighup, @function
_hotpatch_sighup:
    call hp_load_config
    ret

# fiber_switch(current_sp_addr, next_sp) -> int
# Save current context, load next context
.globl fiber_switch
.type fiber_switch, @function
fiber_switch:
    # rdi = &current_g.stack_ptr (address to save RSP to)
    # rsi = next_g.stack_ptr (RSP to restore)

    # Save callee-saved registers
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp

    # Save RSP
    mov qword [rdi], rsp

    # Restore next RSP
    mov rsp, rsi

    # Restore callee-saved registers
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx

    ret

# fiber_init(stack_bottom, entry_fn) -> int
# Initialize a new fiber's stack and return its initial SP
.globl fiber_init
.type fiber_init, @function
fiber_init:
    # rdi = stack_bottom (highest address of the 16KB stack)
    # rsi = entry_fn (function to call when fiber starts)

    # Set up a fake stack frame so fiber_switch will jump to entry_fn
    # Stack layout (from top):
    #   [return address] = entry_fn
    #   [saved rbp] = 0
    #   [saved r15-r12, rbx] = 0
    # RSP after fiber_switch pops these will be at entry_fn

    mov rax, rdi        # rax = stack_bottom
    sub rax, 8          # [stack_bottom-8] = the return-address slot:
    mov qword [rax], rsi      # fiber_switch pops 6 regs (48 bytes) then ret
                        # reads [stack_bottom-8] — entry_fn must live there.
    sub rax, 48         # [stack_bottom-56] = first pop slot (saved rbp)
    xor ecx, ecx
    mov [rax], rcx      # 0 — popped into rbp; the rest of the slots are
                        # already zeroed by alloc's zero-init.

    ret

# g_set_curg(ptr) — set current goroutine pointer (per-thread)
.globl g_set_curg
.type g_set_curg, @function
g_set_curg:
    mov qword ptr fs:[0], rdi
    ret

# g_get_curg() — get current goroutine pointer (per-thread)
.globl g_get_curg
.type g_get_curg, @function
g_get_curg:
    mov rax, qword ptr fs:[0]
    ret

# Per-thread runtime state accessors.
.globl rt_m_idx
.type rt_m_idx, @function
rt_m_idx:
    mov rax, qword ptr fs:[8]
    ret

.globl rt_sigreturn_stub
.type rt_sigreturn_stub, @function
rt_sigreturn_stub:
    mov eax, 15
    syscall

.globl rt_set_m_idx
.type rt_set_m_idx, @function
rt_set_m_idx:
    mov qword ptr fs:[8], rdi
    ret

.globl rt_current_arena
.type rt_current_arena, @function
rt_current_arena:
    mov rax, qword ptr fs:[16]
    ret

.globl rt_set_current_arena
.type rt_set_current_arena, @function
rt_set_current_arena:
    mov qword ptr fs:[16], rdi
    ret

.globl rt_arena_suspend
.type rt_arena_suspend, @function
rt_arena_suspend:
    mov rax, qword ptr fs:[24]
    ret

.globl rt_set_arena_suspend
.type rt_set_arena_suspend, @function
rt_set_arena_suspend:
    mov qword ptr fs:[24], rdi
    ret

# Atomic primitives. Offsets are byte offsets; callers keep them 8-byte aligned.
.globl rt_sp
.type rt_sp, @function
rt_sp:
    mov rax, rsp
    ret

.globl rt_atomic_load
.type rt_atomic_load, @function
rt_atomic_load:
    mov rax, qword ptr [rdi + rsi]
    ret

.globl rt_atomic_store
.type rt_atomic_store, @function
rt_atomic_store:
    mov qword ptr [rdi + rsi], rdx
    ret

.globl rt_atomic_xchg
.type rt_atomic_xchg, @function
rt_atomic_xchg:
    mov rax, rdx
    xchg qword ptr [rdi + rsi], rax
    ret

.globl rt_atomic_cas
.type rt_atomic_cas, @function
rt_atomic_cas:
    mov rax, rdx
    lock cmpxchg qword ptr [rdi + rsi], rcx
    sete al
    movzx eax, al
    ret

.globl rt_atomic_fetch_add
.type rt_atomic_fetch_add, @function
rt_atomic_fetch_add:
    mov rax, rdx
    lock xadd qword ptr [rdi + rsi], rax
    ret

# m_start_workers(n: int) — launch N worker threads via clone
# Each worker runs the scheduler loop (sched_worker_run).
# clone flags: CLONE_VM|CLONE_FS|CLONE_FILES|CLONE_SIGHAND|CLONE_THREAD
# = 0x10F00
# syscall 56: clone(flags, child_stack, parent_tid, child_tls, child_tid)
#
# Register usage:
#   rbx = n (total workers to start)
#   r12 = current worker index (0 = main thread, 1..n-1 = workers)
#   r15 = child stack top (scratch)
.globl m_start_workers
.type m_start_workers, @function
m_start_workers:
    push rbx
    push r12
    push r13
    push r15
    mov rbx, rdi         # rbx = n (total workers)
    xor r12d, r12d       # r12 = 0; increment before first use
.Lworker_loop:
    inc r12              # worker index 1..n-1
    cmp r12, rbx
    jge .Ldone

    # 64KB stack for the worker; 16-byte align the top.
    push r12
    mov rdi, 65536
    call alloc
    pop r12
    test rax, rax
    jz .Lnext_worker
    mov r15, rax
    add r15, 65536
    and r15, -16

    # 32-byte TLS block per worker: current_g, m_idx, current_arena, suspend.
    mov rdi, 32
    call alloc
    test rax, rax
    jz .Lnext_worker
    mov r13, rax
    mov qword ptr [r13], -1
    mov [r13 + 8], r12
    mov qword ptr [r13 + 16], -1
    mov qword ptr [r13 + 24], 0

    # Child stack: [top-16] = worker_entry, [top-8] = worker index.
    lea r11, [rip + worker_entry]
    mov [r15 - 16], r11
    mov [r15 - 8], r12

    # clone(flags=CLONE_*|CLONE_SETTLS, child_stack, parent_tid, child_tls, child_tid)
    mov edi, 0x90F00
    lea rsi, [r15 - 16]
    xor edx, edx
    xor r10d, r10d
    mov r8, r13
    mov eax, 56
    syscall

    test rax, rax
    jz .Lchild

.Lnext_worker:
    jmp .Lworker_loop

.Lchild:
    # Child thread: RSP = child_stack = r15 - 16
    # Pop return address (worker_entry) and jump there via ret
    xor ebp, ebp
    ret

.Ldone:
    pop r15
    pop r13
    pop r12
    pop rbx
    ret

# worker_entry: entry point for worker threads spawned by m_start_workers.
# The worker index is at [RSP] (pushed before clone on child stack).
# We pop it and call sched_worker_run(m_idx) — never returns.
worker_entry:
    pop rdi              # rdi = worker index (first arg to sched_worker_run)
    call sched_worker_run
    # Should never return, but just in case:
    mov eax, 60          # exit syscall
    xor edi, edi
    syscall

# sched_call_N(table, index, args...): load the function pointer and tail-call it.
# These are the native/rt.s counterparts of the backend-emitted trampolines;
# they are used by the self-hosted compiler's own conc runtime.
.globl sched_call_0
.type sched_call_0, @function
sched_call_0:
    mov rax, [rdi + rsi*8]
    jmp rax

.globl sched_call_1
.type sched_call_1, @function
sched_call_1:
    mov rax, [rdi + rsi*8]
    mov rdi, rdx
    jmp rax

.globl sched_call_2
.type sched_call_2, @function
sched_call_2:
    mov rax, [rdi + rsi*8]
    mov rdi, rdx
    mov rsi, rcx
    jmp rax

.globl sched_call_3
.type sched_call_3, @function
sched_call_3:
    mov rax, [rdi + rsi*8]
    mov rdi, rdx
    mov rsi, rcx
    mov rdx, r8
    jmp rax

.globl sched_call_4
.type sched_call_4, @function
sched_call_4:
    mov rax, [rdi + rsi*8]
    mov rdi, rdx
    mov rsi, rcx
    mov rdx, r8
    mov rcx, r9
    jmp rax

# ── Sequence construction runtime ──
# A sequence value is a record [data, length]. The data buffer carries
# [used, capacity] before its elements: `used` is the highest element count ever
# exposed by any view. An append may write into the buffer only when the view
# being extended reaches that high-water mark; otherwise the prefix moves into a
# new buffer of doubled capacity. This is the single place that maintains the
# length, the capacity and the used mark; construction may reuse buffers because
# no existing view can observe elements beyond its own length (§3.10).

.globl __seq_new
.type __seq_new, @function
__seq_new:
    # rdi = length (elements), rsi = capacity (elements); returns the record in rax
    push rbp
    mov rbp, rsp
    sub rsp, 32
    mov [rbp - 8], rdi
    mov [rbp - 16], rsi
    mov rdi, rsi
    shl rdi, 3
    add rdi, 16
    call alloc
    mov rsi, [rbp - 16]
    mov rdi, [rbp - 8]
    mov [rax], rdi           # used = length
    mov [rax + 8], rsi       # capacity
    add rax, 16              # data
    mov [rbp - 24], rax
    mov rdi, 16
    call alloc
    mov r10, [rbp - 24]
    mov rdi, [rbp - 8]
    mov [rax], r10           # record[0] = data
    mov [rax + 8], rdi       # record[8] = length
    leave
    ret

.globl __seq_append
.type __seq_append, @function
__seq_append:
    # rdi = sequence record, rsi = element; returns the new record in rax
    push rbp
    mov rbp, rsp
    sub rsp, 64
    mov [rbp - 8], rsi
    mov rax, [rdi]           # data
    mov [rbp - 16], rax
    mov rcx, [rdi + 8]       # length
    mov [rbp - 24], rcx
    mov rdx, [rax - 16]      # used
    mov r8, [rax - 8]        # capacity
    cmp rdx, rcx
    jne .Lseq_append_copy
    cmp rcx, r8
    jae .Lseq_append_copy
    mov r9, [rbp - 8]
    mov [rax + rcx*8], r9
    lea r10, [rcx + 1]
    mov [rax - 16], r10
    mov rdi, 16
    call alloc
    mov r10, [rbp - 16]
    mov rcx, [rbp - 24]
    inc rcx
    mov [rax], r10
    mov [rax + 8], rcx
    leave
    ret
.Lseq_append_copy:
    mov r10, [rbp - 24]
    inc r10
    mov r11, r10
    shl r11, 1
    cmp r11, 8
    jae .Lseq_append_cap
    mov r11, 8
.Lseq_append_cap:
    mov rdi, r10
    mov rsi, r11
    call __seq_new
    mov [rbp - 32], rax        # new record
    mov rsi, [rbp - 16]        # old data
    mov rdi, [rax]             # new data
    mov rcx, [rbp - 24]        # copy the length words
    cld
    rep movsq
    mov rdi, [rbp - 32]
    mov rdi, [rdi]
    mov rcx, [rbp - 24]
    mov r9, [rbp - 8]
    mov [rdi + rcx*8], r9
    mov rax, [rbp - 32]
    leave
    ret

.globl __seq_concat
.type __seq_concat, @function
__seq_concat:
    # rdi = left record, rsi = right record; returns the new record in rax
    push rbp
    mov rbp, rsp
    sub rsp, 64
    mov rax, [rdi]            # left data
    mov [rbp - 8], rax
    mov rcx, [rdi + 8]        # left length
    mov [rbp - 16], rcx
    mov rdx, [rsi]            # right data
    mov [rbp - 24], rdx
    mov r8, [rsi + 8]         # right length
    mov [rbp - 32], r8
    lea r9, [rcx + r8]        # total
    mov [rbp - 40], r9
    mov r10, [rax - 16]       # left used
    mov r11, [rax - 8]        # left capacity
    cmp r10, rcx
    jne .Lseq_concat_copy
    cmp r11, r9
    jb .Lseq_concat_copy
    mov rsi, [rbp - 24]
    lea rdi, [rax + rcx*8]
    mov rcx, [rbp - 32]
    cld
    rep movsq
    mov rax, [rbp - 8]
    mov r9, [rbp - 40]
    mov [rax - 16], r9
    mov rdi, 16
    call alloc
    mov r10, [rbp - 8]
    mov r9, [rbp - 40]
    mov [rax], r10
    mov [rax + 8], r9
    leave
    ret
.Lseq_concat_copy:
    mov r9, [rbp - 40]
    mov r11, r9
    shl r11, 1
    cmp r11, 8
    jae .Lseq_concat_cap
    mov r11, 8
.Lseq_concat_cap:
    mov rdi, r9
    mov rsi, r11
    call __seq_new
    mov [rbp - 48], rax
    mov rdi, [rax]            # new data
    mov rsi, [rbp - 8]        # left data
    mov rcx, [rbp - 16]
    cld
    rep movsq
    mov rsi, [rbp - 24]       # right data
    mov rcx, [rbp - 32]
    rep movsq
    mov rax, [rbp - 48]
    leave
    ret
