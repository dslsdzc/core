// Imports for the corearch backend project.
import cli
import backendFlags
import fmt
import io
import toml
import ast
import backendView
import ccrSchema
import globals
import bytes
import dynArr
import backendContext
// Target layout helpers: corearch reconstructs NOD access widths/strides from
// these instead of reading target facts from .ccr.
import mapping
import x86Mapping
import backendSchema
import backendArrays
// HIT lowering layer. instr.cr's table encoder consumes the event stream and pool
// patch records defined here.
import hitKernel
import hitX86
import coreX86Table
import hitEmit
import hitLower
// Monomorphization belongs to the frontend IR generation pass and is deliberately
// absent here. It depends on checker and parser symbols that this backend project
// does not include.
// The type-term layer must precede ccr_io: the load path rebuilds the type-term
// table and reads ESZ_TYPE_TERM, OFF_TT_*, and TT_* constants. type_engine follows
// type_terms and precedes ccr_io so the type judgment primitives are available.
import typeTerms
import typeEngine
import ccrIo
import entKernel
// The backend rebuilds the linear schedule after loading through
// build_linear_schedule in regalloc.cr. regalloc.cr constructs its CAG
// allocator (cag_new/CAG_REG_CALLEE), so the lattice kernel must be imported
// first; the concatenated native manifest already orders it that way.
import regallocCag
import regalloc
import backendDevHooksStub
import sizes
import intRep
import bigintBlob
import allocBlob
import byteOps
import instr
// Function frame layout: frameSize, framePrologue, frameEpilogue.
import frame
import elf
import machineImage
import scheduleRebuild
import ld
// Linux output file modes: linuxModeExec and linuxModeRw.
import fileMode
// Linux entry sequence: emit_start and emit_start_size.
import entry
// SysV AMD64 call sequences: cs_args_dispatch, cs_stack_args, cs_stack_cleanup,
// cs_ret_value, and cs_call_direct.
import callseq
// Linux syscall emission: sys_syscall3_stub uses rax for the number and rdi, rsi,
// and rdx for arguments. sys_syscall4_stub passes the fourth argument in r10.
import syscall
import backendEntry
