// === elf.cr ===
// Complete ELF64 container layer: file/program/section headers, string and
// symbol tables, section tables, and the static container layout. No
// instruction is encoded here and no register is named here.
//
// The x86-64 machine image builder (allocator, heap expansion, entry, scheduler
// stubs, function emission and relocation patches) lives in the target fusion
// layer: src/targets/x86_64/linux/elf/machineImage.cr and the files beside it.
//
// The routines are architecture-neutral except where a caller supplies an
// architecture value (machine id, text base, entry address). The x86-64 Linux
// target supplies those values to the container; it does not hand-write the
// container fields itself.

import byteOps
import fmt
import seq

// ── ELF constants ──
ET_NONE : int = 0
ET_REL : int = 1
ET_EXEC : int = 2
ET_DYN : int = 3

PT_NULL : int = 0
PT_LOAD : int = 1
PT_DYNAMIC : int = 2
PT_INTERP : int = 3
PT_NOTE : int = 4
PT_PHDR : int = 6
PT_TLS : int = 7
PT_GNU_STACK : int = 1685382481
PT_GNU_RELRO : int = 1685382482
PT_GNU_PROPERTY : int = 1685382483
PF_X : int = 1
PF_W : int = 2
PF_R : int = 4
PF_RX : int = 5
PF_RW : int = 6

SHT_NULL : int = 0
SHT_PROGBITS : int = 1
SHT_SYMTAB : int = 2
SHT_STRTAB : int = 3
SHT_RELA : int = 4
SHT_HASH : int = 5
SHT_DYNAMIC : int = 6
SHT_NOTE : int = 7
SHT_NOBITS : int = 8
SHT_REL : int = 9
SHT_DYNSYM : int = 11
SHT_INIT_ARRAY : int = 14
SHT_FINI_ARRAY : int = 15
SHT_GNU_HASH : int = 1879048182
SHT_GNU_VERDEF : int = 1879048189
SHT_GNU_VERNEED : int = 1879048190
SHT_GNU_VERSYM : int = 1879048191

SHF_WRITE : int = 1
SHF_ALLOC : int = 2
SHF_EXECINSTR : int = 4
SHF_MERGE : int = 16
SHF_STRINGS : int = 32
SHF_INFO_LINK : int = 64
SHF_TLS : int = 1024

STB_LOCAL : int = 0
STB_GLOBAL : int = 1
STB_WEAK : int = 2
STT_NOTYPE : int = 0
STT_OBJECT : int = 1
STT_FUNC : int = 2
STT_SECTION : int = 3
STT_FILE : int = 4
STT_TLS : int = 6
STV_DEFAULT : int = 0
STV_INTERNAL : int = 1
STV_HIDDEN : int = 2
STV_PROTECTED : int = 3
SHN_UNDEF : int = 0
SHN_LORESERVE : int = 65280
SHN_XINDEX : int = 65535
SHN_ABS : int = 65521
SHN_COMMON : int = 65522
PN_XNUM : int = 65535

// x86-64 relocation types. The container records them in the architecture's
// relocation encoding; names here are the ABI's, not instruction names.
R_X86_64_NONE : int = 0
R_X86_64_64 : int = 1
R_X86_64_PC32 : int = 2
R_X86_64_COPY : int = 5
R_X86_64_GLOB_DAT : int = 6
R_X86_64_JUMP_SLOT : int = 7
R_X86_64_RELATIVE : int = 8
R_X86_64_IRELATIVE : int = 37

// ELF note types and the System V/GNU identity bytes.
ELFOSABI_SYSV : int = 0
NT_GNU_ABI_TAG : int = 1
NT_GNU_BUILD_ID : int = 3
NT_GNU_PROPERTY_TYPE_0 : int = 5

DT_NULL : int = 0
DT_NEEDED : int = 1
DT_PLTRELSZ : int = 2
DT_PLTGOT : int = 3
DT_HASH : int = 4
DT_STRTAB : int = 5
DT_SYMTAB : int = 6
DT_RELA : int = 7
DT_RELASZ : int = 8
DT_RELAENT : int = 9
DT_STRSZ : int = 10
DT_SYMENT : int = 11
DT_SONAME : int = 14
DT_RPATH : int = 15
DT_SYMBOLIC : int = 16
DT_REL : int = 17
DT_RELSZ : int = 18
DT_RELENT : int = 19
DT_PLTREL : int = 20
DT_DEBUG : int = 21
DT_TEXTREL : int = 22
DT_JMPREL : int = 23
DT_RUNPATH : int = 29
DT_FLAGS : int = 30
DT_GNU_HASH : int = 1879047925
DT_VERSYM : int = 1879048176
DT_VERDEF : int = 1879048188
DT_VERDEFNUM : int = 1879048189
DT_VERNEED : int = 1879048190
DT_VERNEEDNUM : int = 1879048191

// Avoid the name r16: Intel syntax parses `call r16` as a register operand.
fn readU16(buf: string, pos: int) -> int:
    return byteLoad(buf, pos) + byteLoad(buf, pos+1)*256

// ELF64 header and program header offsets.
E_EHDR_MAGIC : int = 0    // 4B: 0x7f 'E' 'L' 'F'
E_CLASS : int = 4          // 1B: 2=64-bit
E_DATA : int = 5           // 1B: 1=LE
E_VER : int = 6            // 1B: 1=current
E_OSABI : int = 7          // 1B: 0=UNIX System V
E_ABIVERSION : int = 8     // 1B: ABI version
E_PAD : int = 9            // 7B padding
E_TYPE : int = 16          // 2B: e_type (ET_EXEC/ET_DYN)
E_MACH : int = 18          // 2B: e_machine (supplied by the target)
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

// The file offset of the first code byte for a given program-header count.
fn elfCodeOffset(phnum: int) -> int:
    return EHDR_SIZE + phnum * PHDR_SIZE

// File offset of the first code byte in both images. The header reserves twelve
// program-header slots so the dynamic image can place the user code at the same
// virtual address as the static image while carrying separate R-X, R and RW
// segments plus GNU_RELRO. The static image uses only the first five slots.
fn codeOffset() -> int:
    return elfCodeOffset(12)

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

// ── ELF64 header writer ──
// Write the identity and topology fields; program and section headers are
// written separately by their own table writers. `fileType` selects ET_EXEC or
// ET_DYN, and `machine` is the architecture id supplied by the target.
fn elfWriteExtendedSectionZero(buf: string, shoff: int, shnum: int, shstrndx: int, phnum: int):
    // ELF extended numbering stores the real values in section 0 when the
    // 16-bit header slots use their reserved escape values.
    if shnum >= SHN_LORESERVE:
        encodeField(buf, shoff + 32, shnum, littleEndianField(8))
    if shstrndx >= SHN_LORESERVE:
        elfWrite32(buf, shoff + 40, shstrndx)
    if phnum >= PN_XNUM:
        elfWrite32(buf, shoff + 44, phnum)

fn elfWriteHeader(buf: string, fileType: int, machine: int, entry: int, phoff: int, shoff: int, phnum: int, shnum: int, shstrndx: int, osabi: int, abiVersion: int, flags: int):
    encodedPhnum := if phnum >= PN_XNUM => PN_XNUM else => phnum
    encodedShnum := if shnum >= SHN_LORESERVE => 0 else => shnum
    encodedShstrndx := if shstrndx >= SHN_LORESERVE => SHN_XINDEX else => shstrndx
    for i in 0..EHDR_SIZE:
        byteStore(buf, i, 0)
    byteStore(buf, E_EHDR_MAGIC, 127)
    byteStore(buf, E_EHDR_MAGIC+1, 69)
    byteStore(buf, E_EHDR_MAGIC+2, 76)
    byteStore(buf, E_EHDR_MAGIC+3, 70)  // \x7fELF
    byteStore(buf, E_CLASS, 2)   // EI_CLASS = ELFCLASS64
    byteStore(buf, E_DATA, 1)    // EI_DATA = ELFDATA2LSB
    byteStore(buf, E_VER, 1)     // EI_VERSION = EV_CURRENT
    byteStore(buf, E_OSABI, osabi)
    byteStore(buf, E_ABIVERSION, abiVersion)
    elfWrite16(buf, E_TYPE, fileType)
    elfWrite16(buf, E_MACH, machine)
    elfWrite32(buf, E_VERSION, 1)
    encodeField(buf, E_ENTRY, entry, littleEndianField(8))
    encodeField(buf, E_PHOFF, phoff, littleEndianField(8))
    encodeField(buf, E_SHOFF, shoff, littleEndianField(8))
    elfWrite32(buf, E_FLAGS, flags)
    elfWrite16(buf, E_EHSIZE, EHDR_SIZE)
    elfWrite16(buf, E_PHENTSIZE, PHDR_SIZE)
    elfWrite16(buf, E_PHNUM, encodedPhnum)
    elfWrite16(buf, E_SHENTSIZE, ELF_SHDR_SIZE)
    elfWrite16(buf, E_SHNUM, encodedShnum)
    elfWrite16(buf, E_SHSTRNDX, encodedShstrndx)

// ── Section and symbol writers ──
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

// Write one ELF note. `name` is the owner without its terminating NUL and
// `desc` is a byte string of exactly `descSize` bytes. Both payloads are padded
// to four-byte alignment as the ELF note ABI requires.
fn elfWriteNote(buf: string, pos: int, name: string, noteType: int, desc: string, descSize: int) -> int:
    nameSize := strlen(name) + 1
    elfWrite32(buf, pos, nameSize)
    elfWrite32(buf, pos + 4, descSize)
    elfWrite32(buf, pos + 8, noteType)
    cp: mut = pos + 12
    index: mut = 0
    while index < strlen(name):
        byteStore(buf, cp, byteLoad(name, index))
        cp += 1
        index += 1
    byteStore(buf, cp, 0)
    cp += 1
    while (cp - pos) % 4 != 0:
        byteStore(buf, cp, 0)
        cp += 1
    index = 0
    while index < descSize:
        byteStore(buf, cp, byteLoad(desc, index))
        cp += 1
        index += 1
    while (cp - pos) % 4 != 0:
        byteStore(buf, cp, 0)
        cp += 1
    return cp

// Deterministic 20-byte GNU build-id payload. It is a content fingerprint, not
// a security primitive; five independently seeded FNV-style accumulators give
// the note all five 32-bit words required by the conventional build-id width.
fn elfBuildIdDesc(source: string, sourceSize: int) -> string:
    desc := alloc(20)
    h0: mut = 2166136261
    h1: mut = 2166136262
    h2: mut = 2166136263
    h3: mut = 2166136264
    h4: mut = 2166136265
    index: mut = 0
    while index < sourceSize:
        value := byteLoad(source, index)
        h0 = (h0 * 16777619 + value) % 4294967296
        h1 = (h1 * 16777619 + value + 17) % 4294967296
        h2 = (h2 * 16777619 + value + 31) % 4294967296
        h3 = (h3 * 16777619 + value + 53) % 4294967296
        h4 = (h4 * 16777619 + value + 97) % 4294967296
        index += 1
    words: [int] = [h0, h1, h2, h3, h4]
    wordIndex: mut = 0
    for word in words:
        byteStore(desc, wordIndex * 4, word % 256)
        byteStore(desc, wordIndex * 4 + 1, (word / 256) % 256)
        byteStore(desc, wordIndex * 4 + 2, (word / 65536) % 256)
        byteStore(desc, wordIndex * 4 + 3, (word / 16777216) % 256)
        wordIndex += 1
    return desc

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

fn elfWriteSymbol(buf: string, pos: int, name: int, info: int, other: int, sectionIndex: int, value: int, size: int):
    elfWrite32(buf, pos, name)
    byteStore(buf, pos + 4, info)
    byteStore(buf, pos + 5, other)
    elfWrite16(buf, pos + 6, sectionIndex)
    encodeField(buf, pos + 8, value, littleEndianField(8))
    encodeField(buf, pos + 16, size, littleEndianField(8))

// st_info encodes the binding in the high nibble and the type in the low one.
fn elfSymbolInfo(bind: int, kind: int) -> int:
    return bind * 16 + kind

// One section header as data; its name is an offset into the section-name
// string table. The table writer is the only place that lays out these records.
type ElfSectionHeader = <
    elfNameOffset: int
    elfSectionType: int
    elfSectionFlags: int
    elfSectionAddress: int
    elfSectionOffset: int
    elfSectionSize: int
    elfSectionLink: int
    elfSectionInfo: int
    elfSectionAlign: int
    elfSectionEntrySize: int
>

fn elfWriteSectionHeaders(buf: string, offset: int, sections: [ElfSectionHeader]) -> int:
    index: mut = 0
    for section in sections:
        elfWriteShdr(buf, offset + index * ELF_SHDR_SIZE, section.elfNameOffset, section.elfSectionType, section.elfSectionFlags, section.elfSectionAddress, section.elfSectionOffset, section.elfSectionSize, section.elfSectionLink, section.elfSectionInfo, section.elfSectionAlign, section.elfSectionEntrySize)
        index += 1
    return offset + sequenceCount(sections) * ELF_SHDR_SIZE

// ── ELF64 reader ──
fn elfSectionCount(buf: string) -> int:
    return readU16(buf, E_SHNUM)

fn elfSectionNameIndex(buf: string) -> int:
    return readU16(buf, E_SHSTRNDX)

fn elfSectionHeaderAt(buf: string, index: int) -> ElfSectionHeader:
    pos := decodeField(buf, E_SHOFF, signedLittleEndianField(8)) + index * ELF_SHDR_SIZE
    return <
        elfNameOffset: decodeField(buf, pos, littleEndianField(4)),
        elfSectionType: decodeField(buf, pos + 4, littleEndianField(4)),
        elfSectionFlags: decodeField(buf, pos + 8, signedLittleEndianField(8)),
        elfSectionAddress: decodeField(buf, pos + 16, signedLittleEndianField(8)),
        elfSectionOffset: decodeField(buf, pos + 24, signedLittleEndianField(8)),
        elfSectionSize: decodeField(buf, pos + 32, signedLittleEndianField(8)),
        elfSectionLink: decodeField(buf, pos + 40, littleEndianField(4)),
        elfSectionInfo: decodeField(buf, pos + 44, littleEndianField(4)),
        elfSectionAlign: decodeField(buf, pos + 48, signedLittleEndianField(8)),
        elfSectionEntrySize: decodeField(buf, pos + 56, signedLittleEndianField(8))
    >

fn elfStringAt(buf: string, offset: int, limit: int) -> string:
    value: mut = ""
    index: mut = 0
    while index < limit:
        c := byteLoad(buf, offset + index)
        if c == 0:
            break
        one := get_char(" ", 0)
        byteStore(one, 0, c)
        value = value + one
        index += 1
    return value

fn elfSectionByName(buf: string, name: string) -> ElfSectionHeader?:
    count := elfSectionCount(buf)
    nameIndex := elfSectionNameIndex(buf)
    if nameIndex >= count:
        return none
    nameSection := elfSectionHeaderAt(buf, nameIndex)
    for index in 0..count:
        section := elfSectionHeaderAt(buf, index)
        offset := nameSection.elfSectionOffset + section.elfNameOffset
        limit := nameSection.elfSectionSize - section.elfNameOffset
        if offset >= 0 && limit > 0:
            if streq(elfStringAt(buf, offset, limit), name) != 0:
                return section
    return none

// Look up a function symbol in an ET_DYN image's .dynsym/.dynstr pair.
fn elfDynamicSymbolValue(buf: string, name: string) -> int?:
    if strlen(buf) < EHDR_SIZE || readU16(buf, E_TYPE) != ET_DYN:
        return none
    count := elfSectionCount(buf)
    dynsymStart: mut = 0
    dynsymSize: mut = 0
    dynstrStart: mut = 0
    dynstrSize: mut = 0
    for index in 0..count:
        section := elfSectionHeaderAt(buf, index)
        if section.elfSectionType == SHT_DYNSYM:
            dynsymStart = section.elfSectionOffset
            dynsymSize = section.elfSectionSize
        if section.elfSectionType == SHT_STRTAB && section.elfSectionAddress != 0:
            dynstrStart = section.elfSectionOffset
            dynstrSize = section.elfSectionSize
    if dynsymSize == 0 || dynstrSize == 0:
        return none
    symbolCount := dynsymSize / ELF_SYMBOL_SIZE
    for index in 0..symbolCount:
        pos := dynsymStart + index * ELF_SYMBOL_SIZE
        nameOffset := decodeField(buf, pos, littleEndianField(4))
        info := byteLoad(buf, pos + 4)
        sectionIndex := readU16(buf, pos + 6)
        if info / 16 == STB_GLOBAL && info % 16 == STT_FUNC && sectionIndex != 0:
            if streq(elfStringAt(buf, dynstrStart + nameOffset, dynstrSize - nameOffset), name) != 0:
                return decodeField(buf, pos + 8, signedLittleEndianField(8))
    return none

// The output image is one value: the writable bytes and the capacity their
// writer must respect. Moving the pair together prevents a caller pairing a
// buffer with the wrong capacity.
type OutputImage = <
    bytes: string
    capacity: int
>

// The one room test for machine-code images: every append/guard asks this, so a
// caller never mixes a raw buffer pointer with a separately tracked capacity.
fn imageRoom(image: OutputImage, position: int, reserve: int) -> bool:
    return position >= 0 && reserve >= 0 && position + reserve <= image.capacity

// ELF layout facts produced by elfGen and consumed by the static linker. Absence
// is an option, not a 0/-1 sentinel.
type ElfLayout = <
    bssVa: int?
    bssSize: int?
    entryOff: int?
    dataMemsz: int?
    imageEnd: int?
    tlsVa: int?
>

// A function symbol as the container needs it: a name and a code offset.
type ElfFunctionSymbol = <
    name: string
    offset: int
>

// The section builder fails closed with the exact size it needs; the target
// translates this into its own output-buffer error for the retry loop.
enum ElfContainerResult:
    | Completed(<size: int>)
    | OutputBufferTooSmall(<needed: int, capacity: int>)

fn elfCheckedAdd(a: int, b: int) -> int:
    #check(a >= 0)
    #check(b >= 0)
    #check(a <= 9223372036854775807 - b)
    return a + b

fn elfCheckedMul(a: int, b: int) -> int:
    #check(a >= 0)
    #check(b > 0)
    #check(a <= 9223372036854775807 / b)
    return a * b

// Append the non-loadable ELF metadata: .strtab, .symtab, .shstrtab, and the
// section table. The loadable image keeps its two PT_LOAD segments; these
// bytes follow every segment and are not mapped by the loader.
fn elfAppendSections(image: OutputImage, fileEnd: int, textStart: int, rodataStart: int, bssVa: int, globalsSize: int, heapSize: int, tlsVa: int, textBase: int, symbols: [ElfFunctionSymbol]) -> ElfContainerResult:
    buf := image.bytes
    capacity := image.capacity
    cp: mut = fileEnd
    // .strtab: null byte, then every function name once.
    strtabStart := cp
    byteStore(buf, cp, 0)
    cp += 1
    nameOffsets: [int], mut = []
    for symbol in symbols:
        nameOffsets = [...nameOffsets, cp - strtabStart]
        cp = elfWriteName(buf, cp, symbol.name)
    tlsNameOffset := cp - strtabStart
    cp = elfWriteName(buf, cp, "__core_main_tls")
    strtabSize := cp - strtabStart
    if imageRoom(image, cp, 4096) == false:
        headerNeeded := cp + 4096
        return ElfContainerResult::OutputBufferTooSmall(<needed: headerNeeded, capacity: capacity>)
    cp = (cp + 7) / 8 * 8
    // .symtab: null, FILE, then one FUNC symbol per function.
    symtabStart := cp
    symCount := elfCheckedAdd(sequenceCount(symbols), 3)
    symtabSize := elfCheckedMul(symCount, ELF_SYMBOL_SIZE)
    cp = elfZero(buf, cp, symtabSize)
    elfWriteSymbol(buf, symtabStart + ELF_SYMBOL_SIZE, 0, elfSymbolInfo(STB_LOCAL, STT_FILE), 0, SHN_ABS, 0, 0)
    index: mut = 0
    for symbol in symbols:
        row := elfCheckedAdd(symtabStart, elfCheckedMul(elfCheckedAdd(index, 2), ELF_SYMBOL_SIZE))
        elfWriteSymbol(buf, row, nameOffsets[index], elfSymbolInfo(STB_GLOBAL, STT_FUNC), 0, 1, textBase + textStart + symbol.offset, 0)
        index += 1
    tlsRow := elfCheckedAdd(symtabStart, elfCheckedMul(elfCheckedAdd(sequenceCount(symbols), 2), ELF_SYMBOL_SIZE))
    elfWriteSymbol(buf, tlsRow, tlsNameOffset, elfSymbolInfo(STB_GLOBAL, STT_TLS), 0, 8, 0, 32)
    if imageRoom(image, cp, 4096) == false:
        headerNeeded := cp + 4096
        return ElfContainerResult::OutputBufferTooSmall(<needed: headerNeeded, capacity: capacity>)
    // Notes are emitted before the section-name table. They describe the TLS
    // block and the image content; PT_NOTE points at the combined range.
    cp = (cp + 3) / 4 * 4
    notesStart := cp
    buildIdDesc := elfBuildIdDesc(buf, fileEnd)
    cp = elfWriteNote(buf, cp, "GNU", NT_GNU_BUILD_ID, buildIdDesc, 20)
    buildIdSize := cp - notesStart
    abiDesc := alloc(16)
    elfZero(abiDesc, 0, 16)
    elfWrite32(abiDesc, 4, 3)
    elfWrite32(abiDesc, 8, 2)
    cp = elfWriteNote(buf, cp, "GNU", NT_GNU_ABI_TAG, abiDesc, 16)
    abiTagSize := cp - notesStart - buildIdSize
    notesSize := cp - notesStart
    // .shstrtab
    shstrStart := cp
    cp = elfZero(buf, cp, 1)
    nText := cp - shstrStart
    cp = elfWriteName(buf, cp, ".text")
    nRodata := cp - shstrStart
    cp = elfWriteName(buf, cp, ".rodata")
    nData := cp - shstrStart
    cp = elfWriteName(buf, cp, ".data")
    nBss := cp - shstrStart
    cp = elfWriteName(buf, cp, ".bss")
    nSymtab := cp - shstrStart
    cp = elfWriteName(buf, cp, ".symtab")
    nStrtab := cp - shstrStart
    cp = elfWriteName(buf, cp, ".strtab")
    nShstr := cp - shstrStart
    cp = elfWriteName(buf, cp, ".shstrtab")
    nTbss := cp - shstrStart
    cp = elfWriteName(buf, cp, ".tbss")
    nBuildId := cp - shstrStart
    cp = elfWriteName(buf, cp, ".note.gnu.build-id")
    nAbiTag := cp - shstrStart
    cp = elfWriteName(buf, cp, ".note.ABI-tag")
    nHeap := cp - shstrStart
    cp = elfWriteName(buf, cp, ".heap")
    shstrSize := cp - shstrStart
    cp = (cp + 7) / 8 * 8
    sectionCount := 12
    sectionEnd := cp + sectionCount * ELF_SHDR_SIZE
    if sectionEnd > capacity:
        return ElfContainerResult::OutputBufferTooSmall(<needed: sectionEnd, capacity: capacity>)
    shoff := cp
    sections: [ElfSectionHeader] = [
        <elfNameOffset: 0, elfSectionType: SHT_NULL, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: 0, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 0, elfSectionEntrySize: 0>,
        <elfNameOffset: nText, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC + SHF_EXECINSTR, elfSectionAddress: textBase + textStart, elfSectionOffset: textStart, elfSectionSize: rodataStart - textStart, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 16, elfSectionEntrySize: 0>,
        <elfNameOffset: nRodata, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC, elfSectionAddress: textBase + rodataStart, elfSectionOffset: rodataStart, elfSectionSize: fileEnd - rodataStart, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 16, elfSectionEntrySize: 0>,
        <elfNameOffset: nData, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: bssVa, elfSectionOffset: fileEnd, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nBss, elfSectionType: SHT_NOBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: bssVa + 16, elfSectionOffset: fileEnd, elfSectionSize: globalsSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nSymtab, elfSectionType: SHT_SYMTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: symtabStart, elfSectionSize: symtabSize, elfSectionLink: 6, elfSectionInfo: 2, elfSectionAlign: 8, elfSectionEntrySize: ELF_SYMBOL_SIZE>,
        <elfNameOffset: nStrtab, elfSectionType: SHT_STRTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: strtabStart, elfSectionSize: strtabSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: nShstr, elfSectionType: SHT_STRTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: shstrStart, elfSectionSize: shstrSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: nTbss, elfSectionType: SHT_NOBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC + SHF_TLS, elfSectionAddress: tlsVa, elfSectionOffset: fileEnd, elfSectionSize: 32, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nBuildId, elfSectionType: SHT_NOTE, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: notesStart, elfSectionSize: buildIdSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 4, elfSectionEntrySize: 0>,
        <elfNameOffset: nAbiTag, elfSectionType: SHT_NOTE, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: notesStart + buildIdSize, elfSectionSize: abiTagSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 4, elfSectionEntrySize: 0>,
        <elfNameOffset: nHeap, elfSectionType: SHT_NOBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: bssVa + 16 + globalsSize, elfSectionOffset: fileEnd, elfSectionSize: heapSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
    ]
    end := elfWriteSectionHeaders(buf, shoff, sections)
    encodeField(buf, E_SHOFF, shoff, littleEndianField(8))
    elfWrite16(buf, E_SHENTSIZE, ELF_SHDR_SIZE)
    elfWriteExtendedSectionZero(buf, shoff, sectionCount, 7, 5)
    elfWrite16(buf, E_SHNUM, if sectionCount >= SHN_LORESERVE => 0 else => sectionCount)
    elfWrite16(buf, E_SHSTRNDX, 7)
    writePhdr(buf, 2, PT_NOTE, PF_R, notesStart, 0, 0, notesSize, notesSize, 4)
    writePhdr(buf, 3, PT_TLS, PF_R, 0, tlsVa, tlsVa, 0, 32, 8)
    return ElfContainerResult::Completed(<size: end>)

fn elfLayoutNew() -> ElfLayout:
    return <bssVa: none, bssSize: none, entryOff: none, dataMemsz: none, imageEnd: none, tlsVa: none>
