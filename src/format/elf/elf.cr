// === elf.cr ===
// ELF container layout only: the file header, program headers, section headers,
// the section/symbol string writers and the section table. No instruction is
// encoded here and no register is named here.
//
// The x86-64 image builder (allocator, heap expansion, entry, scheduler stubs,
// function emission and relocation patches) lives in the target fusion layer:
// src/targets/x86_64/linux/elf/machineImage.cr and the files beside it.
// ── ELF constants (x86-64) ──
ET_EXEC : int = 2
EM_X86_64 : int = 62
PT_LOAD : int = 1
PF_RX : int = 5
PF_RW : int = 6

// Avoid the name r16: Intel syntax parses `call r16` as a register operand.
fn readU16(buf: string, pos: int) -> int:
    return byteLoad(buf, pos) + byteLoad(buf, pos+1)*256

TEXT_BASE : int = 4194304  // 0x400000: base address of the code segment
// ELF64 header and program header offsets.
E_EHDR_MAGIC : int = 0    // 4B: 0x7f 'E' 'L' 'F'
E_CLASS : int = 4          // 1B: 2=64-bit
E_DATA : int = 5           // 1B: 1=LE
E_VER : int = 6            // 1B: 1=current
E_OSABI : int = 7          // 1B: 0=UNIX System V
E_PAD : int = 8            // 8B padding
E_TYPE : int = 16          // 2B: 2=ET_EXEC
E_MACH : int = 18          // 2B: 62=EM_X86_64
E_VERSION : int = 20       // 4B: 1
E_ENTRY : int = 24         // 8B: entry point VA
E_PHOFF : int = 32         // 8B: program header offset
E_SHOFF : int = 40         // 8B: section header offset
E_FLAGS : int = 48         // 4B
E_EHSIZE : int = 52        // 2B: sizeof(Elf64_Ehdr)=64
E_PHENTSIZE : int = 54     // 2B: sizeof(Elf64_Phdr)=56
E_PHNUM : int = 56         // 2B: number of phdrs
E_SHENTSIZE : int = 58     // 2B
E_SHNUM : int = 60         // 2B
E_SHSTRNDX : int = 62      // 2B
EHDR_SIZE : int = 64       // sizeof(Elf64_Ehdr)
ELF_SHDR_SIZE : int = 64   // sizeof(Elf64_Shdr)
ELF_SYMBOL_SIZE : int = 24 // sizeof(Elf64_Sym)
P_TYPE : int = 0           // 4B: 1=PT_LOAD
P_FLAGS : int = 4          // 4B: PF_{R,W,X}
P_OFFSET : int = 8         // 8B: file offset
P_VADDR : int = 16         // 8B: virtual address
P_PADDR : int = 24         // 8B: physical address
P_FILESZ : int = 32        // 8B: size in file
P_MEMSZ : int = 40         // 8B: size in memory
P_ALIGN : int = 48         // 8B: alignment
PHDR_SIZE : int = 56       // sizeof(Elf64_Phdr)

// File offset of the first code byte: the ELF header plus the two PT_LOAD
// headers. Every code-relative patch is expressed through this, not a literal.
fn codeOffset() -> int:
    return EHDR_SIZE + 2 * PHDR_SIZE


fn elfWrite16(buf: string, off: int, val: int):
    encodeField(buf, off, val, littleEndianField(2))

fn elfWrite32(buf: string, off: int, val: int):
    encodeField(buf, off, val, littleEndianField(4))

fn writePhdr(buf: string, idx: int, pType: int, pFlags: int, pOffset: int, pVaddr: int, pPaddr: int, pFilesz: int, pMemsz: int, pAlign: int):
    base: mut = EHDR_SIZE + idx * PHDR_SIZE
    elfWrite32(buf, base + P_TYPE, pType)
    elfWrite32(buf, base + P_FLAGS, pFlags)
    encodeField(buf, base + P_OFFSET, pOffset, littleEndianField(8))
    encodeField(buf, base + P_VADDR, pVaddr, littleEndianField(8))
    encodeField(buf, base + P_PADDR, pPaddr, littleEndianField(8))
    encodeField(buf, base + P_FILESZ, pFilesz, littleEndianField(8))
    encodeField(buf, base + P_MEMSZ, pMemsz, littleEndianField(8))
    encodeField(buf, base + P_ALIGN, pAlign, littleEndianField(8))

// ── ELF header writer (x86-64) ──
// Write the ELF header and the two program headers: RX code at TEXT_BASE and a
// RW data segment covering rodata plus the 1 GiB virtual heap. code_end is the
// file offset where the data segment starts; total_sz sizes that segment.
// ── Section table ──
// The loadable image keeps its two PT_LOAD segments; standard section headers,
// a symbol table, and their string tables are appended after it. The appended
// bytes are not loaded: e_shoff points past every segment.

fn elfWriteName(buf: string, pos: int, text: string) -> int:
    cp: mut = pos
    index: mut = 0
    while index < strlen(text):
        byteStore(buf, cp, byteLoad(text, index))
        cp += 1
        index += 1
    byteStore(buf, cp, 0)
    return cp + 1

fn elfZero(buf: string, pos: int, count: int) -> int:
    cp: mut = pos
    index: mut = 0
    while index < count:
        byteStore(buf, cp, 0)
        cp += 1
        index += 1
    return cp

fn elfWriteShdr(buf: string, pos: int, name: int, kind: int, flags: int, addr: int, offset: int, size: int, link: int, info: int, align: int, entsize: int):
    elfWrite32(buf, pos, name)
    elfWrite32(buf, pos + 4, kind)
    encodeField(buf, pos + 8, flags, littleEndianField(8))
    encodeField(buf, pos + 16, addr, littleEndianField(8))
    encodeField(buf, pos + 24, offset, littleEndianField(8))
    encodeField(buf, pos + 32, size, littleEndianField(8))
    elfWrite32(buf, pos + 40, link)
    elfWrite32(buf, pos + 44, info)
    encodeField(buf, pos + 48, align, littleEndianField(8))
    encodeField(buf, pos + 56, entsize, littleEndianField(8))
    return

fn elf2Hdr(buf: string, codeEnd: int, totalSz: int, dataMemsz: int):
    hdrSz: mut = EHDR_SIZE + 2 * PHDR_SIZE  // ELF header plus two program headers
    for i in 0..hdrSz:
        byteStore(buf, i, 0)
    // e_ident
    byteStore(buf, E_EHDR_MAGIC, 127)
    byteStore(buf, E_EHDR_MAGIC+1, 69)
    byteStore(buf, E_EHDR_MAGIC+2, 76)
    byteStore(buf, E_EHDR_MAGIC+3, 70)  // \x7fELF
    byteStore(buf, E_CLASS, 2)   // EI_CLASS = ELFCLASS64
    byteStore(buf, E_DATA, 1)    // EI_DATA = ELFDATA2LSB
    byteStore(buf, E_VER, 1)     // EI_VERSION = EV_CURRENT
    // e_type, e_machine, e_version
    elfWrite16(buf, E_TYPE, 2)    // ET_EXEC
    elfWrite16(buf, E_MACH, 62)   // EM_X86_64
    elfWrite32(buf, E_VERSION, 1) // EV_CURRENT
    encodeField(buf, E_ENTRY, TEXT_BASE + codeOffset(), littleEndianField(8))  // entry = first code byte
    encodeField(buf, E_PHOFF, EHDR_SIZE, littleEndianField(8))              // phdrs start right after ehdr
    elfWrite16(buf, E_EHSIZE, EHDR_SIZE)             // sizeof(Elf64_Ehdr) = 64
    elfWrite16(buf, E_PHENTSIZE, PHDR_SIZE)          // sizeof(Elf64_Phdr) = 56
    elfWrite16(buf, E_PHNUM, 2)                      // 2 program headers

    // PHDR[0]: code segment (RX, file offset 0, VA = TEXT_BASE)
    writePhdr(buf, 0, 1,     /* PT_LOAD */ 5,     /* PF_R | PF_X */ 0,                               /* file offset */ 4194304,                         /* TEXT_BASE */ 4194304,                         /* phys addr = TEXT_BASE */ codeEnd, codeEnd, 4096)

    // PHDR[1]: rodata+BSS (RW, starts at page after code)
    rodataVa: mut = 4194304 + codeEnd
    dataSz: mut = totalSz - codeEnd
    writePhdr(buf, 1, 1,     /* PT_LOAD */ 6,     /* PF_R | PF_W */ codeEnd, rodataVa, rodataVa, dataSz, dataMemsz, 4096)

// ── _start 共享状态（发射序本体 = 融合层 src/targets/x86_64/linux/elf/entry.cr）──

// Global variable indices used by emit_heap_expand and the hotpatch layer.

// _start emission (emit_start and emit_start_size) lives in
// the target fusion layer. This file keeps the call sites and the shared global
// declarations; the flat compilation unit resolves them once.

// Resolve recorded forward-call patches to emitted function addresses. Run
// once after the ordinary function bodies, and again after the allocator body
// is re-emitted with the final BSS address: that re-emission writes fresh call
// placeholders at the same buffer positions.
fn elfLayoutNew() -> ElfLayout:
    return <bssVa: none, entryOff: none, dataMemsz: none, imageEnd: none>

// ── Main ELF generation ──
// Generate the complete ELF image in buf and return its byte size, or -1 when
// the allocator blob failed to patch. Phases: mark globals, bind builtin name
// indices, lay out strings, estimate sizes, emit code and runtime bodies, then
// patch calls and globals, write rodata, and build the ELF header. The entry
// point is the bss_init stub, which zeroes BSS and jumps to _start.
