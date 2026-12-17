// === targets/x86_64/linux/elf/ld.cr ===
// Core dynamic ELF linker with a mold-inspired chunk architecture.

// One x86-64 PLT entry: jmp *GOT(%rip) plus the resolver slot.
PLT_ENTRY_SIZE : int = 24

type LinkContext = <
    soPaths: string
    strings: [string]
    soCount: int
    soCap: int
    plts: string
    pltCount: int
    pltCap: int
    userCode: string
    userSize: int
    textBase: int
    chKind: string
    chKindCap: int
    chVaddr: string
    chVaddrCap: int
    chFoff: string
    chFoffCap: int
    chSize: string
    chSizeCap: int
    chCount: int
    soOff: int
    soSz: int
    soAddr: int
    hasVersions: bool
    staticImage: string
    staticWritable: bool
>

fn linkContextNew() -> LinkContext:
    return <soPaths: "", strings: [], soCount: 0, soCap: 0, plts: "", pltCount: 0, pltCap: 0, userCode: "", userSize: 0, textBase: 0, chKind: "", chKindCap: 0, chVaddr: "", chVaddrCap: 0, chFoff: "", chFoffCap: 0, chSize: "", chSizeCap: 0, chCount: 0, soOff: 0, soSz: 0, soAddr: 0, hasVersions: false, staticImage: "", staticWritable: false>
//
// Chunks (kind dispatch):
//   0 = EhdrChunk    : ELF header and program headers
//   1 = InterpChunk  : .interp
//   2 = UserChunk    : user code (.text)
//   3 = PltChunk     : .plt (header and entries)
//   4 = GotPltChunk  : .got.plt
//   5 = DynChunk     : .dynamic
//   6 = DynsymChunk  : .dynsym
//   7 = DynstrChunk  : .dynstr
//   8 = RelaChunk    : .rela.plt
//   9 = HashChunk    : .hash / .gnu.hash
//  10 = VersymChunk  : .gnu.version
//  11 = VerneedChunk : .gnu.version_r
//
// Pipeline:
//   ctxInit(ctx, )
//   ctxAddSo(ctx, "core_io.so")
//   ctxAddPlt(ctx, "print", 0)
//   ctxSetUserCode(ctx, code, size)
//   ctxEmitDyn(ctx, buf, "output")

// ============================================================
// .so tracking
// ============================================================


fn dynGrowSo(ctx: &mut LinkContext, needed: int):
    if needed < ctx.soCap:
        return
    nc: mut = ctx.soCap * 2
    if nc < 4:
        nc = 4
    if nc < needed:
        nc = needed + 4
    nb := alloc(nc * 8)
    byteCopy(ctx.soPaths, 0, nb, 0, ctx.soCap * 8)
    ctx.soPaths = nb
    ctx.soCap = nc

type PltEntry = <
    name: string
    soIdx: int
>

fn dynGrowPlts(ctx: &mut LinkContext, needed: int):
    if needed < ctx.pltCap:
        return
    nc: mut = ctx.pltCap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 16)
    byteCopy(ctx.plts, 0, nb, 0, ctx.pltCap * 16)
    ctx.plts = nb
    ctx.pltCap = nc

// ============================================================
// Linker state
// ============================================================


// Flat chunk arrays (avoid struct array compiler limitation)

// ============================================================
// Chunk helpers
// ============================================================

// Grow the four parallel chunk arrays (kind, vaddr, foff, size) to the same
// capacity, zero-filling the new tails. The arrays are indexed by chunk number.
fn growChunks(ctx: &mut LinkContext, needed: int):
    nc: mut = ctx.chKindCap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * 8)
    zi: mut = 0
    while zi < nc * 8:
        byteStore(nb, zi, 0)
        zi = zi + 1
    byteCopy(ctx.chKind, 0, nb, 0, ctx.chKindCap * 8)
    ctx.chKind = nb
    ctx.chKindCap = nc
    nb2 := alloc(nc * 8)
    zi = 0
    while zi < nc * 8:
        byteStore(nb2, zi, 0)
        zi = zi + 1
    byteCopy(ctx.chVaddr, 0, nb2, 0, ctx.chVaddrCap * 8)
    ctx.chVaddr = nb2
    ctx.chVaddrCap = nc
    nb3 := alloc(nc * 8)
    zi = 0
    while zi < nc * 8:
        byteStore(nb3, zi, 0)
        zi = zi + 1
    byteCopy(ctx.chFoff, 0, nb3, 0, ctx.chFoffCap * 8)
    ctx.chFoff = nb3
    ctx.chFoffCap = nc
    nb4 := alloc(nc * 8)
    zi = 0
    for zi in 0..nc * 8:
        byteStore(nb4, zi, 0)
    byteCopy(ctx.chSize, 0, nb4, 0, ctx.chSizeCap * 8)
    ctx.chSize = nb4
    ctx.chSizeCap = nc

// Append a zeroed chunk record of kind k. Its index is the pre-call ctx.chCount.
fn cnew(ctx: &mut LinkContext, k: int):
    growChunks(ctx, ctx.chCount + 1)
    encodeField(ctx.chKind, ctx.chCount * 8, k, littleEndianField(8))
    encodeField(ctx.chVaddr, ctx.chCount * 8, 0, littleEndianField(8))
    encodeField(ctx.chFoff, ctx.chCount * 8, 0, littleEndianField(8))
    encodeField(ctx.chSize, ctx.chCount * 8, 0, littleEndianField(8))
    ctx.chCount = ctx.chCount + 1

fn cby(ctx: &mut LinkContext, k: int) -> int?:
    for i in 0..ctx.chCount:
        if decodeField(ctx.chKind, i * 8, signedLittleEndianField(8)) == k:
            return i
    return none
// -1 = not found (callers must guard)

// ============================================================
// .so symbol lookup
// ============================================================

// Look up name in a shared object image's .dynsym. Returns the symbol value
// (st_value) or -1 when the image is not ET_DYN, has no symbol/string table, or
// the symbol is absent.
fn soFind(buf: string, name: string) -> int?:
    return elfDynamicSymbolValue(buf, name)

// Search the loaded .so paths in order and return the first symbol value for
// name, or -1 when no file contains it.
fn linkLayout(ctx: &mut LinkContext, layout: &ElfLayout):
    va: mut = ctx.textBase
    for i in 0..ctx.chCount:
        sz: mut = 0
        k := decodeField(ctx.chKind, i * 8, signedLittleEndianField(8))
        align: mut = 1
        if k == 2 || k == 3:
            align = 16
        if k == 4 || k == 5 || k == 6 || k == 8 || k == 9 || k == 11:
            align = 8
        if k == 10:
            align = 2
        if k == 1 || k == 4 || k == 5:
            align = 4096
        va = (va + align - 1) / align * align
        if k == 0:
            sz = 736
        if k == 1:
            sz = 29
        if k == 2:
            sz = ctx.userSize
        if k == 3:
            sz = checkedAdd(32, checkedMul(ctx.pltCount, 16))
        if k == 4:
            sz = checkedMul(checkedAdd(3, ctx.pltCount), 8)
        if k == 5:
            sz = 32 * 16
        if k == 6:
            sz = checkedMul(checkedAdd(1, ctx.pltCount), PLT_ENTRY_SIZE)
        if k == 7:
            sz = 1
            for dsi in 0..ctx.soCount:
                depName := linkSoBaseName(linkSoPath(ctx, dsi))
                if linkSoNameSeen(ctx, dsi, depName) == false:
                    sz = checkedAdd(sz, strlen(depName) + 1)
            for versionName in linkVersionNames(ctx):
                sz = checkedAdd(sz, strlen(versionName) + 1)
            for j in 0..ctx.pltCount:
                sz = checkedAdd(checkedAdd(sz, linkStringLength(ctx, decodeField(ctx.plts, j * 16, signedLittleEndianField(8)))), 1)
        if k == 8:
            sz = ctx.pltCount * PLT_ENTRY_SIZE
        if k == 9:
            sz = checkedAdd(linkSysvHashSize(ctx.pltCount), linkGnuHashSize(ctx.pltCount))
        if k == 10:
            sz = 2 * (ctx.pltCount + 1)
        if k == 11:
            sz = 0
            for library in linkVersionLibraries(ctx):
                sz = checkedAdd(sz, 16 + 16 * linkVersionCountForLibrary(ctx, library))
        encodeField(ctx.chVaddr, i * 8, va, littleEndianField(8))
        encodeField(ctx.chFoff, i * 8, va - ctx.textBase, littleEndianField(8))
        encodeField(ctx.chSize, i * 8, sz, littleEndianField(8))
        va = va + sz
    // The read-only metadata stays in the R-X/R file image. The .dynamic and
    // GOT chunks are file-backed writable data; map them after the reserved
    // heap/BSS region instead of letting a preset BSS page collide with them.
    dynMeta := cby(ctx, 5)
    if dynMeta != none:
        metaIndex := x86RequiredVar(dynMeta)
        metaFoff := decodeField(ctx.chFoff, metaIndex * 8, signedLittleEndianField(8))
        metaVa := x86RequiredVar(layout.bssVa) + x86RequiredVar(layout.dataMemsz)
        delta := metaVa - (ctx.textBase + metaFoff)
        for i in 0..ctx.chCount:
            k := decodeField(ctx.chKind, i * 8, signedLittleEndianField(8))
            if k == 4 || k == 5:
                v := decodeField(ctx.chVaddr, i * 8, signedLittleEndianField(8))
                encodeField(ctx.chVaddr, i * 8, v + delta, littleEndianField(8))
// Result of writing a linked image.
enum LinkResult:
    | Linked(<size: int>)
    | Unresolved
    | Failed

// ============================================================
// Emit: write chunk data to the output buffer
// ============================================================

// Write the complete image into buf. The buffer is zeroed first, then each chunk
// emits its kind-specific contents at its assigned file offset.
fn linkEmit(ctx: &mut LinkContext, buf: string, total: int, isSo: int, layout: &ElfLayout):
    // Zero buffer
    for zi in 0..total:
        byteStore(buf, zi, 0)
    tb := ctx.textBase
    for i in 0..ctx.chCount:
        p: mut = decodeField(ctx.chFoff, i * 8, signedLittleEndianField(8))
        k: mut = decodeField(ctx.chKind, i * 8, signedLittleEndianField(8))


        // Ehdr: ELF header + 11 program headers in a twelve-slot header area.
        if k == 0:
            etype: mut = ET_EXEC
            if isSo != 0:
                etype = ET_DYN
            ev := ctx.textBase + x86RequiredVar(layout.entryOff)
            pe := decodeField(ctx.chSize, i * 8, signedLittleEndianField(8))  // size of this chunk (EHDR+PHDRs)
            ic := x86RequiredVar(cby(ctx, 1))
            gc := x86RequiredVar(cby(ctx, 4))
            dc := x86RequiredVar(cby(ctx, 5))
            rStart := decodeField(ctx.chFoff, ic * 8, signedLittleEndianField(8))
            wStart := decodeField(ctx.chFoff, dc * 8, signedLittleEndianField(8))
            gotEnd := decodeField(ctx.chFoff, gc * 8, signedLittleEndianField(8)) + decodeField(ctx.chSize, gc * 8, signedLittleEndianField(8))
            bssVa := x86RequiredVar(layout.bssVa)
            bssMem := x86RequiredVar(layout.dataMemsz)
            tlsVa := x86RequiredVar(layout.tlsVa)
            elfWriteHeader(buf, etype, EM_X86_64, ev, EHDR_SIZE, 0, 11, 0, 0, ELFOSABI_SYSV, 0, 0)
            // PT_PHDR
            writePhdr(buf, 0, PT_PHDR, PF_R, EHDR_SIZE, tb + EHDR_SIZE, tb + EHDR_SIZE, 11 * PHDR_SIZE, 11 * PHDR_SIZE, 8)
            // PT_INTERP
            writePhdr(buf, 1, PT_INTERP, PF_R, decodeField(ctx.chFoff, ic * 8, signedLittleEndianField(8)), decodeField(ctx.chVaddr, ic * 8, signedLittleEndianField(8)), decodeField(ctx.chVaddr, ic * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, ic * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, ic * 8, signedLittleEndianField(8)), 1)
            // PT_LOAD (R-X): header + code + PLT
            writePhdr(buf, 2, PT_LOAD, PF_R + PF_X, 0, tb, tb, rStart, rStart, 4096)
            // PT_LOAD (R): interp + dynamic symbol/string/relocation metadata
            writePhdr(buf, 3, PT_LOAD, PF_R, rStart, tb + rStart, tb + rStart, wStart - rStart, wStart - rStart, 4096)
            // PT_LOAD (RW): the reserved BSS/TLS/heap region.
            writePhdr(buf, 4, PT_LOAD, PF_RW, 0, bssVa, bssVa, 0, bssMem, 4096)
            // PT_LOAD (RW): file-backed .dynamic + GOT, mapped after the BSS
            // reservation so its actual size cannot collide with the heap.
            writePhdr(buf, 5, PT_LOAD, PF_RW, wStart, decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), gotEnd - wStart, gotEnd - wStart, 4096)
            // PT_GNU_RELRO covers the read-only .dynamic page. The GOT is
            // placed on the following page so lazy binding keeps a writable GOT.
            writePhdr(buf, 6, PT_GNU_RELRO, PF_R, wStart, decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), 4096, 4096, 4096)
            // PT_NOTE is filled in after the notes are emitted.
            writePhdr(buf, 7, PT_NULL, 0, 0, 0, 0, 0, 0, 0)
            // PT_TLS — the main TLS block at the end of BSS.
            writePhdr(buf, 8, PT_TLS, PF_R, 0, tlsVa, tlsVa, 0, 32, 8)
            // PT_GNU_STACK
            writePhdr(buf, 9, PT_GNU_STACK, PF_RW, 0, 0, 0, 0, 0, 8)
            // PT_DYNAMIC
            writePhdr(buf, 10, PT_DYNAMIC, PF_RW, decodeField(ctx.chFoff, dc * 8, signedLittleEndianField(8)), decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, dc * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, dc * 8, signedLittleEndianField(8)), 8)

        // Interp
        if k == 1:
            is := "/lib64/ld-linux-x86-64.so.2"
            j: mut = 0
            while j < strlen(is):
                byteStore(buf,p+j, byteLoad(is, j))
                j = j + 1
            byteStore(buf,p+strlen(is),0)

        // User code
        if k == 2:
            j: mut = 0
            while j < ctx.userSize:
                byteStore(buf,p+j,byteLoad(ctx.userCode, j))
                j = j + 1
        // PLT
        if k == 3:
            gv := decodeField(ctx.chVaddr, x86RequiredVar(cby(ctx, 4)) * 8, signedLittleEndianField(8))
            pv := decodeField(ctx.chVaddr, i * 8, signedLittleEndianField(8))
            r1 := (gv+8)-(pv+6)
            byteStore(buf,p,255)
            byteStore(buf,p+1,53)
            e2Imm32(buf,p+2,r1)
            r2 := (gv+16)-(pv+12)
            byteStore(buf,p+6,255)
            byteStore(buf,p+7,37)
            e2Imm32(buf,p+8,r2)
            // 4-byte nop (not INT3)
            byteStore(buf,p+12,15)
            byteStore(buf,p+13,31)
            byteStore(buf,p+14,64)
            byteStore(buf,p+15,0)
            pi: mut = 0
            while pi < ctx.pltCount:
                eo := p+16+pi*16
                ev := pv + 16 + pi*16
                // jmp [GOT[3+pi]]
                rg := (gv+24+pi*8)-(ev+6)
                byteStore(buf,eo,255)
                byteStore(buf,eo+1,37)
                e2Imm32(buf,eo+2,rg)
                // push $pi (5 bytes)
                byteStore(buf,eo+6,104)
                e2Imm32(buf,eo+7,pi)
                // jmp PLT[0]
                rp := pv - (ev + 16)
                byteStore(buf,eo+11,233)
                e2Imm32(buf,eo+12,rp)
                pi=pi+1

        // GOT.PLT
        if k == 4:
            dv := decodeField(ctx.chVaddr, x86RequiredVar(cby(ctx, 5)) * 8, signedLittleEndianField(8))
            encodeField(buf, p, dv, littleEndianField(8))
            encodeField(buf, p+8, 0, littleEndianField(8))
            encodeField(buf, p+16, 0, littleEndianField(8))
            pi: mut = 0
            while pi < ctx.pltCount:
                pv2 := decodeField(ctx.chVaddr, cby(ctx, 3) * 8, signedLittleEndianField(8))
                encodeField(buf, p+24+pi*8, pv2+16+pi*16+6, littleEndianField(8))
                pi=pi+1

        // .dynamic (also writes .dynstr)
        if k == 5:
            // Compute dynstr size: null + unique dependency names + all plt names.
            dn: mut = 1
            for dsi in 0..ctx.soCount:
                depName := linkSoBaseName(linkSoPath(ctx, dsi))
                if linkSoNameSeen(ctx, dsi, depName) == false:
                    dn = dn + strlen(depName) + 1
            for versionName in linkVersionNames(ctx):
                dn = dn + strlen(versionName) + 1
            for dnp in 0..ctx.pltCount:
                dn = dn + linkStringLength(ctx, decodeField(ctx.plts, dnp * 16, signedLittleEndianField(8))) + 1
            // Build dynstr
            db: mut = alloc(dn)
            byteStore(db,0,0)
            nxt: mut = 1
            needOffsets: [int], mut = []
            j: mut = 0
            for dsi in 0..ctx.soCount:
                depName := linkSoBaseName(linkSoPath(ctx, dsi))
                if linkSoNameSeen(ctx, dsi, depName) == false:
                    needOffsets = [...needOffsets, nxt]
                    j = 0
                    while j < strlen(depName):
                        byteStore(db, nxt + j, byteLoad(depName, j))
                        j += 1
                    byteStore(db, nxt + strlen(depName), 0)
                    nxt = nxt + strlen(depName) + 1
            for versionName in linkVersionNames(ctx):
                j = 0
                while j < strlen(versionName):
                    byteStore(db, nxt + j, byteLoad(versionName, j))
                    j += 1
                byteStore(db, nxt + strlen(versionName), 0)
                nxt = nxt + strlen(versionName) + 1
            pi: mut = 0
            while pi < ctx.pltCount:
                j=0
                while j < linkStringLength(ctx, decodeField(ctx.plts, pi * 16, signedLittleEndianField(8))):
                    byteStore(db,nxt+j, byteLoad(linkStringAt(ctx, decodeField(ctx.plts, pi * 16, signedLittleEndianField(8))), j))
                    j=j+1
                byteStore(db,nxt+linkStringLength(ctx, decodeField(ctx.plts, pi * 16, signedLittleEndianField(8))),0)
                nxt=nxt+linkStringLength(ctx, decodeField(ctx.plts, pi * 16, signedLittleEndianField(8)))+1
                pi=pi+1
            // Write dynstr to its chunk
            dsc := cby(ctx, 7)
            di2: mut = 0
            while di2 < nxt:
                byteStore(buf,decodeField(ctx.chFoff, dsc * 8, signedLittleEndianField(8))+di2,byteLoad(db, di2))
                di2=di2+1
            // Write dynamic entries
            sv := decodeField(ctx.chVaddr, cby(ctx, 6) * 8, signedLittleEndianField(8))
            dv2 := decodeField(ctx.chVaddr, dsc * 8, signedLittleEndianField(8))
            gv2 := decodeField(ctx.chVaddr, x86RequiredVar(cby(ctx, 4)) * 8, signedLittleEndianField(8))
            rv := decodeField(ctx.chVaddr, cby(ctx, 8) * 8, signedLittleEndianField(8))
            rs := decodeField(ctx.chSize, cby(ctx, 8) * 8, signedLittleEndianField(8))
            hc := x86RequiredVar(cby(ctx, 9))
            hv := decodeField(ctx.chVaddr, hc * 8, signedLittleEndianField(8))
            de: mut = 0
            encodeField(buf, p+de*16, 5, littleEndianField(8))
            encodeField(buf, p+de*16+8, dv2, littleEndianField(8))
            de=de+1  // DT_STRTAB
            encodeField(buf, p+de*16, 11, littleEndianField(8))
            encodeField(buf, p+de*16+8, 24, littleEndianField(8))
            de=de+1
            encodeField(buf, p+de*16, 6, littleEndianField(8))
            encodeField(buf, p+de*16+8, sv, littleEndianField(8))
            de=de+1  // DT_SYMTAB
            encodeField(buf, p+de*16, 10, littleEndianField(8))
            encodeField(buf, p+de*16+8, decodeField(ctx.chSize, dsc * 8, signedLittleEndianField(8)), littleEndianField(8))
            de=de+1
            encodeField(buf, p+de*16, 3, littleEndianField(8))
            encodeField(buf, p+de*16+8, gv2, littleEndianField(8))
            de=de+1  // DT_PLTGOT
            encodeField(buf, p+de*16, 2, littleEndianField(8))
            encodeField(buf, p+de*16+8, rs, littleEndianField(8))
            de=de+1
            encodeField(buf, p+de*16, 20, littleEndianField(8))
            encodeField(buf, p+de*16+8, 7, littleEndianField(8))
            de=de+1  // DT_PLTREL=RELA
            encodeField(buf, p+de*16, 23, littleEndianField(8))
            encodeField(buf, p+de*16+8, rv, littleEndianField(8))
            de=de+1  // DT_JMPREL
            encodeField(buf, p+de*16, 4, littleEndianField(8))
            encodeField(buf, p+de*16+8, hv, littleEndianField(8))
            de=de+1  // DT_HASH
            encodeField(buf, p+de*16, 1879047925, littleEndianField(8))
            encodeField(buf, p+de*16+8, hv + linkSysvHashSize(ctx.pltCount), littleEndianField(8))
            de=de+1  // DT_GNU_HASH
            encodeField(buf, p+de*16, 7, littleEndianField(8))
            encodeField(buf, p+de*16+8, 0, littleEndianField(8))
            de=de+1  // DT_RELA (empty .rela.dyn)
            encodeField(buf, p+de*16, 8, littleEndianField(8))
            encodeField(buf, p+de*16+8, 0, littleEndianField(8))
            de=de+1  // DT_RELASZ
            encodeField(buf, p+de*16, 9, littleEndianField(8))
            encodeField(buf, p+de*16+8, 24, littleEndianField(8))
            de=de+1  // DT_RELAENT
            if ctx.hasVersions:
                versymIndex := x86RequiredVar(cby(ctx, 10))
                verneedIndex := x86RequiredVar(cby(ctx, 11))
                encodeField(buf, p+de*16, 1879048176, littleEndianField(8))
                encodeField(buf, p+de*16+8, decodeField(ctx.chVaddr, versymIndex * 8, signedLittleEndianField(8)), littleEndianField(8))
                de=de+1  // DT_VERSYM
                encodeField(buf, p+de*16, 1879048190, littleEndianField(8))
                encodeField(buf, p+de*16+8, decodeField(ctx.chVaddr, verneedIndex * 8, signedLittleEndianField(8)), littleEndianField(8))
                de=de+1  // DT_VERNEED
                encodeField(buf, p+de*16, 1879048191, littleEndianField(8))
                encodeField(buf, p+de*16+8, sequenceCount(linkVersionLibraries(ctx)), littleEndianField(8))
                de=de+1  // DT_VERNEEDNUM
            for needOff in needOffsets:
                encodeField(buf, p+de*16, 1, littleEndianField(8))
                encodeField(buf, p+de*16+8, needOff, littleEndianField(8))
                de=de+1  // DT_NEEDED
            encodeField(buf, p+de*16, 0, littleEndianField(8))
            encodeField(buf, p+de*16+8, 0, littleEndianField(8))

        // .dynsym
        if k == 6:
            e2Imm32(buf,p,0)
            byteStore(buf,p+4,0)
            byteStore(buf,p+5,0)
            e2Imm16(buf,p+6,0)
            encodeField(buf, p+8, 0, littleEndianField(8))
            encodeField(buf, p+16, 0, littleEndianField(8))
            nxt2: mut = linkDynstrPltStart(ctx)
            pi: mut = 0
            while pi < ctx.pltCount:
                so2 := p+(pi+1)*24
                e2Imm32(buf,so2,nxt2)
                byteStore(buf,so2+4,18)
                byteStore(buf,so2+5,0)
                e2Imm16(buf,so2+6,0)
                encodeField(buf, so2+8, 0, littleEndianField(8))
                encodeField(buf, so2+16, 0, littleEndianField(8))
                nxt2 = nxt2 + linkStringLength(ctx, decodeField(ctx.plts, pi * 16, signedLittleEndianField(8))) + 1
                pi=pi+1

        // .rela.plt
        if k == 8:
            gv3 := decodeField(ctx.chVaddr, x86RequiredVar(cby(ctx, 4)) * 8, signedLittleEndianField(8))
            pi: mut = 0
            while pi < ctx.pltCount:
                ro := p+pi*24
                encodeField(buf, ro, gv3+24+pi*8, littleEndianField(8))
                rinfo: mut = pi + 1
                rinfo = rinfo * 65536
                rinfo = rinfo * 65536 + 7
                encodeField(buf, ro+8, rinfo, littleEndianField(8))
                encodeField(buf, ro+16, 0, littleEndianField(8))
                pi=pi+1

        // .hash (System V) and .gnu.hash
        if k == 9:
            n := ctx.pltCount + 1
            sysvSize := linkSysvHashSize(ctx.pltCount)
            encodeField(buf, p, 1, littleEndianField(4))
            encodeField(buf, p + 4, n, littleEndianField(4))
            bucket: mut = 0
            if ctx.pltCount > 0:
                bucket = 1
            encodeField(buf, p + 8, bucket, littleEndianField(4))
            chainIndex: mut = 0
            while chainIndex < n:
                next: mut = 0
                if chainIndex > 0 && chainIndex + 1 < n:
                    next = chainIndex + 1
                encodeField(buf, p + 12 + chainIndex * 4, next, littleEndianField(4))
                chainIndex += 1
            g := p + sysvSize
            encodeField(buf, g, 1, littleEndianField(4))
            encodeField(buf, g + 4, 1, littleEndianField(4))
            encodeField(buf, g + 8, 1, littleEndianField(4))
            encodeField(buf, g + 12, 0, littleEndianField(4))
            bloom: mut = 0
            if ctx.pltCount > 0:
                bloom = -1
            encodeField(buf, g + 16, bloom, littleEndianField(8))
            gbucket: mut = 0
            if ctx.pltCount > 0:
                gbucket = 1
            encodeField(buf, g + 24, gbucket, littleEndianField(4))
            gi: mut = 0
            while gi < ctx.pltCount:
                name := linkStringAt(ctx, decodeField(ctx.plts, gi * 16, signedLittleEndianField(8)))
                gh := linkGnuHash(name)
                if gi + 1 == ctx.pltCount:
                    gh = wordOr(gh, 1, 32)
                else:
                    gh = wordAnd(gh, 4294967294, 32)
                encodeField(buf, g + 28 + gi * 4, gh, littleEndianField(4))
                gi += 1

        // .gnu.version: one 16-bit version index per .dynsym entry.
        if k == 10:
            encodeField(buf, p, 0, littleEndianField(2))
            vi: mut = 0
            while vi < ctx.pltCount:
                name := linkStringAt(ctx, decodeField(ctx.plts, vi * 16, signedLittleEndianField(8)))
                versionIndex: mut = 1
                match linkSoVersionForName(ctx, name):
                    | none => next
                    | found =>
                        index := linkVersionNameIndex(ctx, found.name)
                        if index >= 0:
                            versionIndex = index + 2
                encodeField(buf, p + (vi + 1) * 2, versionIndex, littleEndianField(2))
                vi += 1

        // .gnu.version_r: one verneed entry per dependency that contributes a
        // versioned symbol, one vernaux per required version.
        if k == 11:
            libraries := linkVersionLibraries(ctx)
            cursor: mut = 0
            libIndex: mut = 0
            while libIndex < sequenceCount(libraries):
                library := libraries[libIndex]
                count := linkVersionCountForLibrary(ctx, library)
                groupSize := 16 + 16 * count
                pos := p + cursor
                nextOffset: mut = 0
                if libIndex + 1 < sequenceCount(libraries):
                    nextOffset = groupSize
                encodeField(buf, pos, 1, littleEndianField(2))
                encodeField(buf, pos + 2, count, littleEndianField(2))
                encodeField(buf, pos + 4, linkDynstrDepOffset(ctx, library), littleEndianField(4))
                encodeField(buf, pos + 8, 16, littleEndianField(4))
                encodeField(buf, pos + 12, nextOffset, littleEndianField(4))
                auxIndex: mut = 0
                for need in linkVersionNeeds(ctx):
                    if strcmp(need.library, library) != 0:
                        next
                    auxPos := pos + 16 + auxIndex * 16
                    auxNext: mut = 0
                    if auxIndex + 1 < count:
                        auxNext = 16
                    encodeField(buf, auxPos, linkSysvHash(need.name), littleEndianField(4))
                    encodeField(buf, auxPos + 4, 0, littleEndianField(2))
                    encodeField(buf, auxPos + 6, linkVersionNameIndex(ctx, need.name) + 2, littleEndianField(2))
                    encodeField(buf, auxPos + 8, linkDynstrVersionOffset(ctx, need.name), littleEndianField(4))
                    encodeField(buf, auxPos + 12, auxNext, littleEndianField(4))
                    auxIndex += 1
                cursor = cursor + groupSize
                libIndex += 1

// ── Section table for the chunk-based dynamic image ──
fn linkAppendTextSections(buf: string, fileEnd: int, textStart: int) -> int:
    cp: mut = fileEnd
    strtabStart := cp
    byteStore(buf, cp, 0)
    cp += 1
    strtabSize := cp - strtabStart
    cp = (cp + 7) / 8 * 8
    symtabStart := cp
    zeroIndex: mut = 0
    while zeroIndex < 48:
        byteStore(buf, cp, 0)
        cp += 1
        zeroIndex += 1
    elfWriteSymbol(buf, symtabStart + ELF_SYMBOL_SIZE, 0, elfSymbolInfo(STB_LOCAL, STT_FILE), 0, SHN_ABS, 0, 0)
    shstrStart := cp
    byteStore(buf, cp, 0)
    cp += 1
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
    shstrSize := cp - shstrStart
    cp = (cp + 7) / 8 * 8
    shoff := cp
    sections: [ElfSectionHeader] = [
        <elfNameOffset: 0, elfSectionType: SHT_NULL, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: 0, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 0, elfSectionEntrySize: 0>,
        <elfNameOffset: nText, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC + SHF_EXECINSTR, elfSectionAddress: TEXT_BASE + textStart, elfSectionOffset: textStart, elfSectionSize: fileEnd - textStart, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 16, elfSectionEntrySize: 0>,
        <elfNameOffset: nRodata, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC, elfSectionAddress: 0, elfSectionOffset: fileEnd, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nData, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: 0, elfSectionOffset: fileEnd, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nBss, elfSectionType: SHT_NOBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: 0, elfSectionOffset: fileEnd, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nSymtab, elfSectionType: SHT_SYMTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: symtabStart, elfSectionSize: 48, elfSectionLink: 6, elfSectionInfo: 2, elfSectionAlign: 8, elfSectionEntrySize: ELF_SYMBOL_SIZE>,
        <elfNameOffset: nStrtab, elfSectionType: SHT_STRTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: strtabStart, elfSectionSize: strtabSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: nShstr, elfSectionType: SHT_STRTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: shstrStart, elfSectionSize: shstrSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
    ]
    elfWriteSectionHeaders(buf, shoff, sections)
    encodeField(buf, E_SHOFF, shoff, littleEndianField(8))
    elfWrite16(buf, E_SHENTSIZE, ELF_SHDR_SIZE)
    elfWriteExtendedSectionZero(buf, shoff, 8, 7, 2)
    elfWrite16(buf, E_SHNUM, 8)
    elfWrite16(buf, E_SHSTRNDX, 7)
    return shoff + 8 * ELF_SHDR_SIZE

fn linkAppendSections(ctx: &mut LinkContext, buf: string, fileEnd: int, layout: &ElfLayout) -> int:
    cp: mut = fileEnd
    // .strtab and .symtab: a null symbol plus a FILE symbol.
    strtabStart := cp
    byteStore(buf, cp, 0)
    cp += 1
    strtabSize := cp - strtabStart
    cp = (cp + 7) / 8 * 8
    symtabStart := cp
    zeroIndex: mut = 0
    while zeroIndex < 48:
        byteStore(buf, cp, 0)
        cp += 1
        zeroIndex += 1
    elfWriteSymbol(buf, symtabStart + ELF_SYMBOL_SIZE, 0, elfSymbolInfo(STB_LOCAL, STT_FILE), 0, SHN_ABS, 0, 0)
    symtabSize := 48
    // Notes are part of the executable's metadata. The BSS/TLS segment is
    // already mapped; PT_NOTE points at this range and PT_TLS was emitted by
    // linkEmit from the same static layout.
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
    // .shstrtab names
    shstrStart := cp
    byteStore(buf, cp, 0)
    cp += 1
    nInterp := cp - shstrStart
    cp = elfWriteName(buf, cp, ".interp")
    nText := cp - shstrStart
    cp = elfWriteName(buf, cp, ".text")
    nPlt := cp - shstrStart
    cp = elfWriteName(buf, cp, ".plt")
    nGot := cp - shstrStart
    cp = elfWriteName(buf, cp, ".got.plt")
    nDynamic := cp - shstrStart
    cp = elfWriteName(buf, cp, ".dynamic")
    nDynsym := cp - shstrStart
    cp = elfWriteName(buf, cp, ".dynsym")
    nDynstr := cp - shstrStart
    cp = elfWriteName(buf, cp, ".dynstr")
    nRela := cp - shstrStart
    cp = elfWriteName(buf, cp, ".rela.plt")
    nRelaDyn := cp - shstrStart
    cp = elfWriteName(buf, cp, ".rela.dyn")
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
    nHash := cp - shstrStart
    cp = elfWriteName(buf, cp, ".hash")
    nGnuHash := cp - shstrStart
    cp = elfWriteName(buf, cp, ".gnu.hash")
    nHeap := cp - shstrStart
    cp = elfWriteName(buf, cp, ".heap")
    nVersym := cp - shstrStart
    cp = elfWriteName(buf, cp, ".gnu.version")
    nVerneed := cp - shstrStart
    cp = elfWriteName(buf, cp, ".gnu.version_r")
    shstrSize := cp - shstrStart
    cp = (cp + 7) / 8 * 8
    shoff := cp
    interp := cby(ctx, 1)
    text := cby(ctx, 2)
    plt := cby(ctx, 3)
    got := cby(ctx, 4)
    dyn := cby(ctx, 5)
    dynsym := cby(ctx, 6)
    dynstr := cby(ctx, 7)
    rela := cby(ctx, 8)
    hashChunk := x86RequiredVar(cby(ctx, 9))
    hashAddr := decodeField(ctx.chVaddr, hashChunk * 8, signedLittleEndianField(8))
    hashOff := decodeField(ctx.chFoff, hashChunk * 8, signedLittleEndianField(8))
    hashSize := decodeField(ctx.chSize, hashChunk * 8, signedLittleEndianField(8))
    sysvHashSize := linkSysvHashSize(ctx.pltCount)
    bssSize := x86RequiredVar(layout.bssSize)
    heapSize := x86RequiredVar(layout.dataMemsz) - 16 - bssSize
    sections: [ElfSectionHeader] = [
        <elfNameOffset: 0, elfSectionType: SHT_NULL, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: 0, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 0, elfSectionEntrySize: 0>,
        <elfNameOffset: nInterp, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, interp * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, interp * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, interp * 8, signedLittleEndianField(8)), elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: nText, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC + SHF_EXECINSTR, elfSectionAddress: decodeField(ctx.chVaddr, text * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, text * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, text * 8, signedLittleEndianField(8)), elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 16, elfSectionEntrySize: 0>,
        <elfNameOffset: nPlt, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC + SHF_EXECINSTR, elfSectionAddress: decodeField(ctx.chVaddr, plt * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, plt * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, plt * 8, signedLittleEndianField(8)), elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 16, elfSectionEntrySize: 0>,
        <elfNameOffset: nGot, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, got * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, got * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, got * 8, signedLittleEndianField(8)), elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nDynamic, elfSectionType: SHT_DYNAMIC, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, dyn * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, dyn * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, dyn * 8, signedLittleEndianField(8)), elfSectionLink: 7, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 16>,
        <elfNameOffset: nDynsym, elfSectionType: SHT_DYNSYM, elfSectionFlags: SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, dynsym * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, dynsym * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, dynsym * 8, signedLittleEndianField(8)), elfSectionLink: 7, elfSectionInfo: 1, elfSectionAlign: 8, elfSectionEntrySize: ELF_SYMBOL_SIZE>,
        <elfNameOffset: nDynstr, elfSectionType: SHT_STRTAB, elfSectionFlags: SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, dynstr * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, dynstr * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, dynstr * 8, signedLittleEndianField(8)), elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: nRela, elfSectionType: SHT_RELA, elfSectionFlags: SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, rela * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, rela * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, rela * 8, signedLittleEndianField(8)), elfSectionLink: 6, elfSectionInfo: 3, elfSectionAlign: 8, elfSectionEntrySize: 24>,
        <elfNameOffset: nRelaDyn, elfSectionType: SHT_RELA, elfSectionFlags: SHF_ALLOC, elfSectionAddress: 0, elfSectionOffset: fileEnd, elfSectionSize: 0, elfSectionLink: 6, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 24>,
        <elfNameOffset: nRodata, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC, elfSectionAddress: 0, elfSectionOffset: fileEnd, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nData, elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: 0, elfSectionOffset: fileEnd, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nBss, elfSectionType: SHT_NOBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: x86RequiredVar(layout.bssVa) + 16, elfSectionOffset: x86RequiredVar(layout.bssVa) - TEXT_BASE, elfSectionSize: bssSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nSymtab, elfSectionType: SHT_SYMTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: symtabStart, elfSectionSize: symtabSize, elfSectionLink: 14, elfSectionInfo: 2, elfSectionAlign: 8, elfSectionEntrySize: ELF_SYMBOL_SIZE>,
        <elfNameOffset: nStrtab, elfSectionType: SHT_STRTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: strtabStart, elfSectionSize: strtabSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: nShstr, elfSectionType: SHT_STRTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: shstrStart, elfSectionSize: shstrSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: nTbss, elfSectionType: SHT_NOBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC + SHF_TLS, elfSectionAddress: x86RequiredVar(layout.tlsVa), elfSectionOffset: fileEnd, elfSectionSize: 32, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nBuildId, elfSectionType: SHT_NOTE, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: notesStart, elfSectionSize: buildIdSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 4, elfSectionEntrySize: 0>,
        <elfNameOffset: nAbiTag, elfSectionType: SHT_NOTE, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: notesStart + buildIdSize, elfSectionSize: abiTagSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 4, elfSectionEntrySize: 0>,
        <elfNameOffset: nHash, elfSectionType: SHT_HASH, elfSectionFlags: SHF_ALLOC, elfSectionAddress: hashAddr, elfSectionOffset: hashOff, elfSectionSize: sysvHashSize, elfSectionLink: 6, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 4>,
        <elfNameOffset: nGnuHash, elfSectionType: SHT_GNU_HASH, elfSectionFlags: SHF_ALLOC, elfSectionAddress: hashAddr + sysvHashSize, elfSectionOffset: hashOff + sysvHashSize, elfSectionSize: hashSize - sysvHashSize, elfSectionLink: 6, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
        <elfNameOffset: nHeap, elfSectionType: SHT_NOBITS, elfSectionFlags: SHF_WRITE + SHF_ALLOC, elfSectionAddress: x86RequiredVar(layout.bssVa) + 16 + bssSize, elfSectionOffset: x86RequiredVar(layout.bssVa) - TEXT_BASE, elfSectionSize: heapSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 8, elfSectionEntrySize: 0>,
    ]
    if ctx.hasVersions:
        versymChunk := x86RequiredVar(cby(ctx, 10))
        verneedChunk := x86RequiredVar(cby(ctx, 11))
        versymSection: ElfSectionHeader = <elfNameOffset: nVersym, elfSectionType: SHT_GNU_VERSYM, elfSectionFlags: SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, versymChunk * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, versymChunk * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, versymChunk * 8, signedLittleEndianField(8)), elfSectionLink: 6, elfSectionInfo: 0, elfSectionAlign: 2, elfSectionEntrySize: 2>
        verneedSection: ElfSectionHeader = <elfNameOffset: nVerneed, elfSectionType: SHT_GNU_VERNEED, elfSectionFlags: SHF_ALLOC, elfSectionAddress: decodeField(ctx.chVaddr, verneedChunk * 8, signedLittleEndianField(8)), elfSectionOffset: decodeField(ctx.chFoff, verneedChunk * 8, signedLittleEndianField(8)), elfSectionSize: decodeField(ctx.chSize, verneedChunk * 8, signedLittleEndianField(8)), elfSectionLink: 7, elfSectionInfo: sequenceCount(linkVersionLibraries(ctx)), elfSectionAlign: 8, elfSectionEntrySize: 16>
        sections = [...sections, versymSection]
        sections = [...sections, verneedSection]
    sectionCount := sequenceCount(sections)
    elfWriteSectionHeaders(buf, shoff, sections)
    encodeField(buf, E_SHOFF, shoff, littleEndianField(8))
    elfWrite16(buf, E_SHENTSIZE, ELF_SHDR_SIZE)
    elfWriteExtendedSectionZero(buf, shoff, sectionCount, 15, 11)
    elfWrite16(buf, E_SHNUM, sectionCount)
    elfWrite16(buf, E_SHSTRNDX, 15)
    writePhdr(buf, 7, PT_NOTE, PF_R, notesStart, 0, 0, notesSize, notesSize, 4)
    return shoff + sectionCount * ELF_SHDR_SIZE

// ============================================================
// Relocation patching: fix up call offsets to PLT entries
// ============================================================

// Resolve recorded external call sites to PLT entries. code_off is relative to
// the code section (user code starts at codeOffset()); entries outside the
// user-code range are skipped.
fn patchRelocs(ctx: &mut LinkContext, relocs: [X86Patch]):
    if sequenceCount(relocs) == 0:
        return
    uc := cby(ctx, 2)
    uv := decodeField(ctx.chVaddr, uc * 8, signedLittleEndianField(8))
    pv := decodeField(ctx.chVaddr, cby(ctx, 3) * 8, signedLittleEndianField(8))
    for patch in relocs:
        absPos := patch.position
        codeOff: mut = absPos - codeOffset()
        if codeOff < 0 || codeOff >= ctx.userSize:
            next
        fnNameNi := patch.name
        fnName: mut = ""
        if fnNameNi >= 0:
            fnName = linkStringAt(ctx, fnNameNi)
        pltIdx: mut = -1
        for si in 0..ctx.pltCount:
            pltNameStr := linkStringAt(ctx, decodeField(ctx.plts, si * 16, signedLittleEndianField(8)))
            if streq(pltNameStr, fnName) != 0:
                pltIdx = si
                break
        if pltIdx >= 0:
            callVa := uv + codeOff
            if byteLoad(ctx.userCode, codeOff) != 232:
                callVa = callVa - 1
            pltVa2 := pv + 16 + pltIdx * 16
            rel := pltVa2 - callVa - 5
            e2Imm32(ctx.userCode, codeOff, rel)

// ============================================================
// Public API
// ============================================================

// Reset linker state: chunk, .so, and PLT counters, text base, and user code.
fn ctxInit(ctx: &mut LinkContext):
    ctx.chCount = 0
    ctx.soCount = 0
    ctx.pltCount = 0
    ctx.soCap = 0
    ctx.pltCap = 0
    ctx.textBase = TEXT_BASE
    ctx.userCode = ""
    ctx.userSize = 0
    ctx.hasVersions = false
    ctx.staticImage = ""
    ctx.staticWritable = false

fn ctxSetUserCode(ctx: &mut LinkContext, data: string, sz: int):
    ctx.userCode = data
    ctx.userSize = sz

fn linkStringAt(ctx: &LinkContext, index: int) -> string:
    if index < 0 || index >= sequenceCount(ctx.strings):
        return ""
    return ctx.strings[index]

fn linkStringLength(ctx: &LinkContext, index: int) -> int:
    if index < 0 || index >= sequenceCount(ctx.strings):
        return 0
    return strlen(ctx.strings[index])

fn linkStringIntern(ctx: &mut LinkContext, text: string) -> int:
    index: mut = 0
    while index < sequenceCount(ctx.strings):
        if streq(ctx.strings[index], text) != 0:
            return index
        index += 1
    ctx.strings = [...ctx.strings, text]
    return index

// The shared-object path is stored as a string-table index, not as a raw address.
fn linkSoPath(ctx: &LinkContext, index: int) -> string:
    stored := decodeField(ctx.soPaths, index * 8, signedLittleEndianField(8))
    if stored < 0 || stored >= sequenceCount(ctx.strings):
        return ""
    return ctx.strings[stored]

// DT_NEEDED carries the library name, not the filesystem path used to open it.
fn linkSoBaseName(path: string) -> string:
    lastSlash: mut = -1
    for index in 0..strlen(path):
        if byteLoad(path, index) == 47:
            lastSlash = index
    if lastSlash >= 0:
        return substr(path, lastSlash + 1, strlen(path) - lastSlash - 1)
    return path

fn linkSoNameSeen(ctx: &LinkContext, upto: int, name: string) -> bool:
    for index in 0..upto:
        if strcmp(linkSoBaseName(linkSoPath(ctx, index)), name) == 0:
            return true
    return false

// ── GNU symbol versioning ──

type LinkVersionNeed = <
    library: string
    name: string
>

fn linkSoSymbolIndex(buf: string, name: string) -> int?:
    dynsym := match elfSectionByName(buf, ".dynsym"):
        | none => return none
        | found => found
    dynstr := match elfSectionByName(buf, ".dynstr"):
        | none => return none
        | found => found
    count := dynsym.elfSectionSize / ELF_SYMBOL_SIZE
    index: mut = 0
    while index < count:
        nameOffset := decodeField(buf, dynsym.elfSectionOffset + index * ELF_SYMBOL_SIZE, littleEndianField(4))
        if nameOffset < dynstr.elfSectionSize:
            candidate := elfStringAt(buf, dynstr.elfSectionOffset + nameOffset, dynstr.elfSectionSize - nameOffset)
            if strcmp(candidate, name) == 0:
                return index
        index += 1
    return none

// Read the version name a shared object attaches to one exported symbol.
// Libraries without .gnu.version / .gnu.version_d are unversioned.
fn linkSoVersionOfSymbol(buf: string, name: string) -> string?:
    dynstr := match elfSectionByName(buf, ".dynstr"):
        | none => return none
        | found => found
    versym := match elfSectionByName(buf, ".gnu.version"):
        | none => return none
        | found => found
    verdef := match elfSectionByName(buf, ".gnu.version_d"):
        | none => return none
        | found => found
    symbolIndex := match linkSoSymbolIndex(buf, name):
        | none => return none
        | found => found
    if symbolIndex * 2 + 2 > versym.elfSectionSize:
        return none
    rawVersion := readU16(buf, versym.elfSectionOffset + symbolIndex * 2)
    versionIndex := rawVersion % 32768
    if versionIndex <= 1:
        return none
    pos: mut = verdef.elfSectionOffset
    limit := verdef.elfSectionOffset + verdef.elfSectionSize
    while pos + 20 <= limit:
        ndx := readU16(buf, pos + 4)
        auxOffset := decodeField(buf, pos + 12, littleEndianField(4))
        nextOffset := decodeField(buf, pos + 16, littleEndianField(4))
        if ndx == versionIndex:
            nameOffset := decodeField(buf, pos + auxOffset, littleEndianField(4))
            if nameOffset >= dynstr.elfSectionSize:
                return none
            return elfStringAt(buf, dynstr.elfSectionOffset + nameOffset, dynstr.elfSectionSize - nameOffset)
        if nextOffset == 0:
            break
        pos = pos + nextOffset
    return none

fn linkSoVersionForName(ctx: &LinkContext, name: string) -> LinkVersionNeed?:
    for index in 0..ctx.soCount:
        path := linkSoPath(ctx, index)
        buf := readFile(path)
        if strlen(buf) == 0:
            next
        version := match linkSoVersionOfSymbol(buf, name):
            | none => next
            | found => found
        return <library: linkSoBaseName(path), name: version>
    return none

fn linkVersionNeeds(ctx: &LinkContext) -> [LinkVersionNeed]:
    needs: [LinkVersionNeed], mut = []
    for pltIndex in 0..ctx.pltCount:
        name := linkStringAt(ctx, decodeField(ctx.plts, pltIndex * 16, signedLittleEndianField(8)))
        version := match linkSoVersionForName(ctx, name):
            | none => next
            | found => found
        seen: mut = false
        for need in needs:
            if strcmp(need.library, version.library) == 0 && strcmp(need.name, version.name) == 0:
                seen = true
                break
        if seen == false:
            needs = [...needs, version]
    return needs

fn linkVersionNames(ctx: &LinkContext) -> [string]:
    names: [string], mut = []
    for need in linkVersionNeeds(ctx):
        seen: mut = false
        for existing in names:
            if strcmp(existing, need.name) == 0:
                seen = true
                break
        if seen == false:
            names = [...names, need.name]
    return names

fn linkVersionNameIndex(ctx: &LinkContext, name: string) -> int:
    index: mut = 0
    for existing in linkVersionNames(ctx):
        if strcmp(existing, name) == 0:
            return index
        index += 1
    return -1

fn linkVersionLibraries(ctx: &LinkContext) -> [string]:
    libraries: [string], mut = []
    for need in linkVersionNeeds(ctx):
        seen: mut = false
        for existing in libraries:
            if strcmp(existing, need.library) == 0:
                seen = true
                break
        if seen == false:
            libraries = [...libraries, need.library]
    return libraries

fn linkVersionCountForLibrary(ctx: &LinkContext, library: string) -> int:
    count: mut = 0
    for need in linkVersionNeeds(ctx):
        if strcmp(need.library, library) == 0:
            count += 1
    return count

fn linkDynstrDepOffset(ctx: &LinkContext, name: string) -> int:
    cp: mut = 1
    for index in 0..ctx.soCount:
        depName := linkSoBaseName(linkSoPath(ctx, index))
        if linkSoNameSeen(ctx, index, depName) == false:
            if strcmp(depName, name) == 0:
                return cp
            cp = cp + strlen(depName) + 1
    return 0

fn linkDynstrVersionOffset(ctx: &LinkContext, name: string) -> int:
    cp: mut = 1
    for index in 0..ctx.soCount:
        depName := linkSoBaseName(linkSoPath(ctx, index))
        if linkSoNameSeen(ctx, index, depName) == false:
            cp = cp + strlen(depName) + 1
    for existing in linkVersionNames(ctx):
        if strcmp(existing, name) == 0:
            return cp
        cp = cp + strlen(existing) + 1
    return 0

fn linkDynstrPltStart(ctx: &LinkContext) -> int:
    cp: mut = 1
    for index in 0..ctx.soCount:
        name := linkSoBaseName(linkSoPath(ctx, index))
        if linkSoNameSeen(ctx, index, name) == false:
            cp = cp + strlen(name) + 1
    for versionName in linkVersionNames(ctx):
        cp = cp + strlen(versionName) + 1
    return cp

// ── ET_REL / ar static-library reader ──

type LinkObjectSymbolLists = <
    defined: [string]
    undefined: [string]
>

type LinkArchiveMember = <
    data: string
    defined: [string]
    undefined: [string]
>

fn linkArrayContains(values: [string], needle: string) -> bool:
    for value in values:
        if strcmp(value, needle) == 0:
            return true
    return false

fn linkParseDecimal(text: string, start: int, count: int) -> int:
    value: mut = 0
    index: mut = 0
    while index < count:
        code := byteLoad(text, start + index)
        if code >= 48 && code <= 57:
            value = value * 10 + (code - 48)
        else if value > 0:
            break
        index += 1
    return value

fn linkObjectSymbolLists(data: string) -> LinkObjectSymbolLists:
    symtab := match elfSectionByName(data, ".symtab"):
        | none => return <defined: [], undefined: []>
        | found => found
    strtab := elfSectionHeaderAt(data, symtab.elfSectionLink)
    count := symtab.elfSectionSize / ELF_SYMBOL_SIZE
    defined: [string], mut = []
    undefined: [string], mut = []
    index: mut = 1
    while index < count:
        row := symtab.elfSectionOffset + index * ELF_SYMBOL_SIZE
        nameOffset := decodeField(data, row, littleEndianField(4))
        info := byteLoad(data, row + 4)
        bind := info / 16
        shndx := readU16(data, row + 6)
        if bind == STB_GLOBAL || bind == STB_WEAK:
            if nameOffset < strtab.elfSectionSize:
                name := elfStringAt(data, strtab.elfSectionOffset + nameOffset, strtab.elfSectionSize - nameOffset)
                if strlen(name) > 0:
                    if shndx == SHN_UNDEF:
                        if strcmp(name, "_GLOBAL_OFFSET_TABLE_") != 0 && linkArrayContains(undefined, name) == false:
                            undefined = [...undefined, name]
                    else:
                        if linkArrayContains(defined, name) == false:
                            defined = [...defined, name]
        index += 1
    return <defined: defined, undefined: undefined>

fn linkObjectIsRelocatable(data: string) -> bool:
    if strlen(data) < EHDR_SIZE:
        return false
    if byteLoad(data, 0) != 127 || byteLoad(data, 1) != 69 || byteLoad(data, 2) != 76 || byteLoad(data, 3) != 70:
        return false
    if readU16(data, E_TYPE) != ET_REL:
        return false
    return readU16(data, E_MACH) == EM_X86_64

fn linkReadArchiveObjects(path: string) -> [LinkArchiveMember]:
    raw := readFile(path)
    if strlen(raw) == 0:
        return []
    if strlen(raw) >= 8 && substr(raw, 0, 8) == "!<arch>\n":
        members: [LinkArchiveMember], mut = []
        pos: mut = 8
        while pos + 60 <= strlen(raw):
            size := linkParseDecimal(raw, pos + 48, 10)
            dataStart := pos + 60
            if size > 0 && dataStart + size <= strlen(raw):
                data := substr(raw, dataStart, size)
                if linkObjectIsRelocatable(data):
                    symbols := linkObjectSymbolLists(data)
                    members = [...members, <data: data, defined: symbols.defined, undefined: symbols.undefined>]
            pos = dataStart + size
            if pos % 2 != 0:
                pos += 1
        return members
    if linkObjectIsRelocatable(raw):
        symbols := linkObjectSymbolLists(raw)
        return [<data: raw, defined: symbols.defined, undefined: symbols.undefined>]
    return []

fn linkRequiredNames(ctx: &LinkContext, relocs: [X86Patch], addrRelocs: [X86Patch], addrRipRelocs: [X86Patch]) -> [string]:
    names: [string], mut = []
    for patch in relocs:
        name := linkStringAt(ctx, patch.name)
        if strlen(name) > 0 && linkArrayContains(names, name) == false:
            names = [...names, name]
    for patch in addrRelocs:
        name := linkStringAt(ctx, patch.name)
        if strlen(name) > 0 && linkArrayContains(names, name) == false:
            names = [...names, name]
    for patch in addrRipRelocs:
        name := linkStringAt(ctx, patch.name)
        if strlen(name) > 0 && linkArrayContains(names, name) == false:
            names = [...names, name]
    return names

fn linkSelectArchiveMembers(members: [LinkArchiveMember], required: [string]) -> [int]:
    selected: [int], mut = []
    needed: [string], mut = [...required]
    cursor: mut = 0
    while cursor < sequenceCount(needed):
        name := needed[cursor]
        cursor += 1
        already := false
        for selectedIndex in selected:
            if linkArrayContains(members[selectedIndex].defined, name):
                already = true
                break
        if already:
            next
        owner: mut = -1
        memberIndex: mut = 0
        while memberIndex < sequenceCount(members):
            if linkArrayContains(members[memberIndex].defined, name):
                owner = memberIndex
                break
            memberIndex += 1
        if owner < 0:
            return []
        selected = [...selected, owner]
        for undefinedName in members[owner].undefined:
            if linkArrayContains(needed, undefinedName) == false:
                needed = [...needed, undefinedName]
    return selected

type LinkObjectSymbol = <
    name: string
    sectionIndex: int
    value: int
>

fn linkAlignUp(value: int, alignment: int) -> int:
    if alignment <= 1:
        return value
    return (value + alignment - 1) / alignment * alignment

fn linkObjectSymbolAt(data: string, index: int) -> LinkObjectSymbol:
    symtab := match elfSectionByName(data, ".symtab"):
        | none => return <name: "", sectionIndex: 0, value: 0>
        | found => found
    strtab := elfSectionHeaderAt(data, symtab.elfSectionLink)
    row := symtab.elfSectionOffset + index * ELF_SYMBOL_SIZE
    if row + ELF_SYMBOL_SIZE > strlen(data):
        return <name: "", sectionIndex: 0, value: 0>
    nameOffset := decodeField(data, row, littleEndianField(4))
    name := ""
    if nameOffset < strtab.elfSectionSize:
        name = elfStringAt(data, strtab.elfSectionOffset + nameOffset, strtab.elfSectionSize - nameOffset)
    return <name: name, sectionIndex: readU16(data, row + 6), value: decodeField(data, row + 8, littleEndianField(8))>

// Build the in-memory ELF image that the existing static link path consumes as
// if it were a shared object's .text. The image has .text, .dynsym and .dynstr;
// it deliberately has no loadable program headers because it is only a symbol
// and code container, not an executable itself.
fn linkBuildStaticImage(blob: string, names: [string], values: [int]) -> string:
    textSize := strlen(blob)
    dynstrSize := 1
    for name in names:
        dynstrSize += strlen(name) + 1
    dynsymSize := (sequenceCount(names) + 1) * ELF_SYMBOL_SIZE
    shstrNames: [string] = [".dynsym", ".dynstr", ".text", ".shstrtab"]
    shstrSize := 1
    for name in shstrNames:
        shstrSize += strlen(name) + 1
    dynstrStart := EHDR_SIZE
    dynsymStart := linkAlignUp(dynstrStart + dynstrSize, 8)
    textStart := linkAlignUp(dynsymStart + dynsymSize, 16)
    shstrStart := linkAlignUp(textStart + textSize, 8)
    shoff := linkAlignUp(shstrStart + shstrSize, 8)
    total := shoff + 5 * ELF_SHDR_SIZE
    image := alloc(total)
    for zi in 0..total:
        byteStore(image, zi, 0)
    elfWriteHeader(image, ET_DYN, EM_X86_64, 0, 0, shoff, 0, 5, 4, ELFOSABI_SYSV, 0, 0)
    byteStore(image, dynstrStart, 0)
    cp: mut = dynstrStart + 1
    nameOffsets: [int], mut = []
    for name in names:
        nameOffsets = [...nameOffsets, cp - dynstrStart]
        cp = elfWriteName(image, cp, name)
    for index in 0..textSize:
        byteStore(image, textStart + index, byteLoad(blob, index))
    symbolIndex: mut = 0
    while symbolIndex < sequenceCount(names):
        elfWriteSymbol(image, dynsymStart + (symbolIndex + 1) * ELF_SYMBOL_SIZE, nameOffsets[symbolIndex], elfSymbolInfo(STB_GLOBAL, STT_FUNC), 0, 3, 4096 + values[symbolIndex], 0)
        symbolIndex += 1
    byteStore(image, shstrStart, 0)
    cp = shstrStart + 1
    shstrOffsets: [int], mut = []
    for name in shstrNames:
        shstrOffsets = [...shstrOffsets, cp - shstrStart]
        cp = elfWriteName(image, cp, name)
    sections: [ElfSectionHeader] = [
        <elfNameOffset: 0, elfSectionType: SHT_NULL, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: 0, elfSectionSize: 0, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 0, elfSectionEntrySize: 0>,
        <elfNameOffset: shstrOffsets[0], elfSectionType: SHT_DYNSYM, elfSectionFlags: SHF_ALLOC, elfSectionAddress: 12288, elfSectionOffset: dynsymStart, elfSectionSize: dynsymSize, elfSectionLink: 2, elfSectionInfo: 1, elfSectionAlign: 8, elfSectionEntrySize: ELF_SYMBOL_SIZE>,
        <elfNameOffset: shstrOffsets[1], elfSectionType: SHT_STRTAB, elfSectionFlags: SHF_ALLOC, elfSectionAddress: 8192, elfSectionOffset: dynstrStart, elfSectionSize: dynstrSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
        <elfNameOffset: shstrOffsets[2], elfSectionType: SHT_PROGBITS, elfSectionFlags: SHF_ALLOC + SHF_EXECINSTR, elfSectionAddress: 4096, elfSectionOffset: textStart, elfSectionSize: textSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 16, elfSectionEntrySize: 0>,
        <elfNameOffset: shstrOffsets[3], elfSectionType: SHT_STRTAB, elfSectionFlags: 0, elfSectionAddress: 0, elfSectionOffset: shstrStart, elfSectionSize: shstrSize, elfSectionLink: 0, elfSectionInfo: 0, elfSectionAlign: 1, elfSectionEntrySize: 0>,
    ]
    elfWriteSectionHeaders(image, shoff, sections)
    return image

fn linkLookupSymbol(names: [string], values: [int], name: string) -> int:
    index: mut = 0
    while index < sequenceCount(names):
        if strcmp(names[index], name) == 0:
            return values[index]
        index += 1
    return -1

fn linkPathIsArchiveOrObject(path: string) -> bool:
    raw := readFile(path)
    if strlen(raw) >= 8 && substr(raw, 0, 8) == "!<arch>\n":
        return true
    return linkObjectIsRelocatable(raw)

fn linkRelocationEntryCount(selectedData: [string]) -> int:
    count: mut = 0
    for data in selectedData:
        sectionCount := elfSectionCount(data)
        sectionIndex: mut = 0
        while sectionIndex < sectionCount:
            section := elfSectionHeaderAt(data, sectionIndex)
            if section.elfSectionType == SHT_RELA:
                count += section.elfSectionSize / 24
            sectionIndex += 1
    return count

fn linkStaticArchiveImage(ctx: &mut LinkContext, path: string, loadBase: int, relocs: [X86Patch], addrRelocs: [X86Patch], addrRipRelocs: [X86Patch]) -> string:
    members := linkReadArchiveObjects(path)
    if sequenceCount(members) == 0:
        return ""
    required := linkRequiredNames(ctx, relocs, addrRelocs, addrRipRelocs)
    selected := linkSelectArchiveMembers(members, required)
    if sequenceCount(required) > 0 && sequenceCount(selected) == 0:
        return ""
    selectedData: [string], mut = []
    for memberIndex in selected:
        selectedData = [...selectedData, members[memberIndex].data]
    relocationEntryCount := linkRelocationEntryCount(selectedData)
    bases: [[int]], mut = []
    blobSize: mut = 0
    for data in selectedData:
        sectionCount := elfSectionCount(data)
        objectBases: [int], mut = []
        sectionIndex: mut = 0
        while sectionIndex < sectionCount:
            section := elfSectionHeaderAt(data, sectionIndex)
            flags := section.elfSectionFlags
            alloc := (flags / 2) % 2
            write := flags % 2
            baseValue: mut = -1
            if section.elfSectionSize > 0:
                tls := (flags / SHF_TLS) % 2
                if alloc != 0 && tls != 0:
                    return ""
                include := false
                if alloc != 0 && write != 0:
                    include = true
                else if alloc != 0 && section.elfSectionType == SHT_PROGBITS:
                    include = true
                if include:
                    alignment := section.elfSectionAlign
                    if alignment < 1:
                        alignment = 1
                    blobSize = linkAlignUp(blobSize, alignment)
                    baseValue = blobSize
                    blobSize += section.elfSectionSize
                    if write != 0:
                        ctx.staticWritable = true
            objectBases = [...objectBases, baseValue]
            sectionIndex += 1
        bases = [...bases, objectBases]
    gotOffset := blobSize
    blobSize += relocationEntryCount * 8
    blob := alloc(blobSize)
    for zi in 0..blobSize:
        byteStore(blob, zi, 0)
    objectIndex: mut = 0
    while objectIndex < sequenceCount(selectedData):
        data := selectedData[objectIndex]
        objectBases := bases[objectIndex]
        sectionIndex := 0
        while sectionIndex < sequenceCount(objectBases):
            baseValue := objectBases[sectionIndex]
            if baseValue >= 0:
                section := elfSectionHeaderAt(data, sectionIndex)
                if section.elfSectionType != SHT_NOBITS:
                    offset: mut = 0
                    while offset < section.elfSectionSize:
                        byteStore(blob, baseValue + offset, byteLoad(data, section.elfSectionOffset + offset))
                        offset += 1
            sectionIndex += 1
        objectIndex += 1
    symbolNames: [string], mut = []
    symbolValues: [int], mut = []
    objectIndex = 0
    while objectIndex < sequenceCount(selectedData):
        data := selectedData[objectIndex]
        objectBases := bases[objectIndex]
        symtab := match elfSectionByName(data, ".symtab"):
            | none => next
            | found => found
        strtab := elfSectionHeaderAt(data, symtab.elfSectionLink)
        count := symtab.elfSectionSize / ELF_SYMBOL_SIZE
        symbolIndex: mut = 1
        while symbolIndex < count:
            row := symtab.elfSectionOffset + symbolIndex * ELF_SYMBOL_SIZE
            nameOffset := decodeField(data, row, littleEndianField(4))
            bind := byteLoad(data, row + 4) / 16
            shndx := readU16(data, row + 6)
            if (bind == STB_GLOBAL || bind == STB_WEAK) && shndx != SHN_UNDEF && shndx < sequenceCount(objectBases):
                baseValue := objectBases[shndx]
                if baseValue >= 0:
                    name := ""
                    if nameOffset < strtab.elfSectionSize:
                        name = elfStringAt(data, strtab.elfSectionOffset + nameOffset, strtab.elfSectionSize - nameOffset)
                    if strlen(name) > 0 && linkArrayContains(symbolNames, name) == false:
                        symbolNames = [...symbolNames, name]
                        symbolValues = [...symbolValues, baseValue + decodeField(data, row + 8, littleEndianField(8))]
            symbolIndex += 1
        objectIndex += 1
    objectIndex = 0
    gotCursor: mut = gotOffset
    while objectIndex < sequenceCount(selectedData):
        data := selectedData[objectIndex]
        objectBases := bases[objectIndex]
        sectionCount := elfSectionCount(data)
        sectionIndex: mut = 0
        while sectionIndex < sectionCount:
            relocation := elfSectionHeaderAt(data, sectionIndex)
            if relocation.elfSectionType == SHT_RELA && relocation.elfSectionInfo < sequenceCount(objectBases):
                targetBase := objectBases[relocation.elfSectionInfo]
                if targetBase >= 0:
                    count := relocation.elfSectionSize / 24
                    entryIndex: mut = 0
                    while entryIndex < count:
                        row := relocation.elfSectionOffset + entryIndex * 24
                        rOffset := decodeField(data, row, littleEndianField(8))
                        rInfo := decodeField(data, row + 8, littleEndianField(8))
                        addend := decodeField(data, row + 16, signedLittleEndianField(8))
                        symbolIndex := rInfo / 4294967296
                        relType := rInfo % 4294967296
                        if relType == 0:
                            next
                        symbol := linkObjectSymbolAt(data, symbolIndex)
                        target: mut = -1
                        if symbol.sectionIndex == SHN_UNDEF:
                            target = linkLookupSymbol(symbolNames, symbolValues, symbol.name)
                        else if symbol.sectionIndex == SHN_ABS:
                            target = symbol.value
                        else if symbol.sectionIndex < sequenceCount(objectBases) && objectBases[symbol.sectionIndex] >= 0:
                            target = objectBases[symbol.sectionIndex] + symbol.value
                        if target < 0:
                            return ""
                        patchOffset := targetBase + rOffset
                        if relType == 1:
                            encodeField(blob, patchOffset, loadBase + target + addend, littleEndianField(8))
                        else if relType == 2 || relType == 4:
                            encodeField(blob, patchOffset, target + addend - patchOffset, littleEndianField(4))
                        else if relType == 10 || relType == 11:
                            encodeField(blob, patchOffset, loadBase + target + addend, littleEndianField(4))
                        else if relType == 24:
                            encodeField(blob, patchOffset, target + addend - patchOffset, littleEndianField(8))
                        else if relType == 9 || relType == 41 || relType == 42:
                            gotSlot := gotCursor
                            gotCursor += 8
                            encodeField(blob, gotSlot, loadBase + target, littleEndianField(8))
                            encodeField(blob, patchOffset, gotSlot + addend - patchOffset, littleEndianField(4))
                        else:
                            return ""
                        entryIndex += 1
            sectionIndex += 1
        objectIndex += 1
    return linkBuildStaticImage(blob, symbolNames, symbolValues)

fn linkSysvHash(name: string) -> int:
    h: mut = 0
    for index in 0..strlen(name):
        h = wordAdd(wordMul(h, 16, 32), byteLoad(name, index), 32)
        g := wordAnd(h, 4026531840, 32)
        if g != 0:
            h = wordXor(h, wordShr(g, 24, 32), 32)
            h = wordAnd(h, wordNot(g, 32), 32)
    return h

fn linkGnuHash(name: string) -> int:
    h: mut = 5381
    for index in 0..strlen(name):
        h = wordAdd(wordMul(h, 33, 32), byteLoad(name, index), 32)
    return h

fn linkSysvHashSize(pltCount: int) -> int:
    return 16 + 4 * pltCount

fn linkGnuHashSize(pltCount: int) -> int:
    return 28 + 4 * pltCount
// The table stores string-table indices; the string values live in `ctx.strings`.
fn ctxAddSo(ctx: &mut LinkContext, path: string):
    dynGrowSo(ctx, ctx.soCount + 1)
    pathIndex := linkStringIntern(ctx, path)
    encodeField(ctx.soPaths, ctx.soCount * 8, pathIndex, littleEndianField(8))
    ctx.soCount = ctx.soCount + 1
fn ctxAddPlt(ctx: &mut LinkContext, name: string, soIdx: int):
    dynGrowPlts(ctx, ctx.pltCount + 1)
    nameIndex := linkStringIntern(ctx, name)
    encodeField(ctx.plts, ctx.pltCount * 16, nameIndex, littleEndianField(8))
    encodeField(ctx.plts, ctx.pltCount * 16 + 8, soIdx, littleEndianField(8))
    ctx.pltCount = ctx.pltCount + 1

fn ctxAddPltUnique(ctx: &mut LinkContext, name: string, soIdx: int) -> int:
    for index in 0..ctx.pltCount:
        if strcmp(linkStringAt(ctx, decodeField(ctx.plts, index * 16, signedLittleEndianField(8))), name) == 0:
            return index
    ctxAddPlt(ctx, name, soIdx)
    return ctx.pltCount - 1

fn linkPltIndexOf(ctx: &LinkContext, name: string) -> int:
    for index in 0..ctx.pltCount:
        if strcmp(linkStringAt(ctx, decodeField(ctx.plts, index * 16, signedLittleEndianField(8))), name) == 0:
            return index
    return -1

// Produce dynamically-linked ELF executable
fn ctxEmitDyn(ctx: &mut LinkContext, buf: string, path: string, relocs: [X86Patch], addrRelocs: [X86Patch], addrRipRelocs: [X86Patch], layout: &ElfLayout) -> LinkResult:
    ctx.hasVersions = sequenceCount(linkVersionNeeds(ctx)) > 0
    cnew(ctx, 0)
    cnew(ctx, 2)
    cnew(ctx, 3)
    cnew(ctx, 1)
    cnew(ctx, 6)
    cnew(ctx, 7)
    cnew(ctx, 8)
    cnew(ctx, 9)
    if ctx.hasVersions:
        cnew(ctx, 10)
        cnew(ctx, 11)
    cnew(ctx, 5)
    cnew(ctx, 4)
    linkLayout(ctx, layout)
    patchRelocs(ctx, relocs)
    // Function addresses are linker-resolved externals too. A direct symbol
    // reference materializes the PLT entry address, so address-of, passing the
    // function value and indirect calls all share one address representation.
    pltBase := decodeField(ctx.chVaddr, x86RequiredVar(cby(ctx, 3)) * 8, signedLittleEndianField(8))
    for patch in addrRelocs:
        name := linkStringAt(ctx, patch.name)
        pltIndex := linkPltIndexOf(ctx, name)
        codeOff := patch.position - codeOffset()
        if pltIndex >= 0 && codeOff >= 0 && codeOff + 8 <= ctx.userSize:
            encodeField(ctx.userCode, codeOff, pltBase + 16 + pltIndex * 16, littleEndianField(8))
    for patch in addrRipRelocs:
        name := linkStringAt(ctx, patch.name)
        pltIndex := linkPltIndexOf(ctx, name)
        codeOff := patch.position - codeOffset()
        if pltIndex >= 0 && codeOff >= 0 && codeOff + 4 <= ctx.userSize:
            targetVa := pltBase + 16 + pltIndex * 16
            e2Imm32(ctx.userCode, codeOff, targetVa - (TEXT_BASE + patch.position + 4))
    total := decodeField(ctx.chFoff, (ctx.chCount - 1) * 8, signedLittleEndianField(8)) + decodeField(ctx.chSize, (ctx.chCount - 1) * 8, signedLittleEndianField(8))
    println(intStr(total))
    linkEmit(ctx, buf, total, 0, layout)
    fileEnd := linkAppendSections(ctx, buf, total, layout)
    fd := syscall3(2, path, 577, linuxModeExec())  // 0755: executable ELF output
    if fd < 0:
        return LinkResult::Failed
    nw := syscall3(1, fd, buf, fileEnd)
    syscall3(3, fd, 0, 0)
    return LinkResult::Linked(<size: fileEnd>)

fn soParseText(ctx: &mut LinkContext, buf: string) -> bool:
    // Find the executable PROGBITS section (.text) in the .so
    if strlen(buf) < EHDR_SIZE:
        return false
    eShnum := elfSectionCount(buf)
    // A normal linker may place .init/.plt before .text. The old first-match
    // scan copied one of those stubs and then resolved symbols against the
    // wrong address range. Prefer the exact .text name from shstrtab.
    eShstrndx := elfSectionNameIndex(buf)
    shstrOff: mut = 0
    shstrSz: mut = 0
    if eShstrndx < eShnum:
        shstr := elfSectionHeaderAt(buf, eShstrndx)
        shstrOff = shstr.elfSectionOffset
        shstrSz = shstr.elfSectionSize
    fallbackOff: mut = -1
    fallbackSz: mut = 0
    fallbackAddr: mut = 0
    for i in 0..eShnum:
        section := elfSectionHeaderAt(buf, i)
        // SHT_PROGBITS(1) + SHF_ALLOC|SHF_EXECINSTR(6) = .text
        if section.elfSectionType == SHT_PROGBITS && section.elfSectionFlags == SHF_ALLOC + SHF_EXECINSTR && section.elfSectionSize > 0:
            if fallbackOff < 0:
                fallbackOff = section.elfSectionOffset
                fallbackSz = section.elfSectionSize
                fallbackAddr = section.elfSectionAddress
            if shstrOff > 0 && shstrSz > 0 && section.elfNameOffset < shstrSz:
                nm := elfStringAt(buf, shstrOff + section.elfNameOffset, shstrSz - section.elfNameOffset)
                if streq(nm, ".text") != 0:
                    ctx.soOff = section.elfSectionOffset
                    ctx.soSz = section.elfSectionSize
                    ctx.soAddr = section.elfSectionAddress
                    return true
    if fallbackOff >= 0:
        ctx.soOff = fallbackOff
        ctx.soSz = fallbackSz
        ctx.soAddr = fallbackAddr
        return true
    return false

// Emit a statically linked executable: append the first usable .so text after
// the user code, resolve external calls against its symbols, and write a single
// RX PT_LOAD plus a RW heap segment at the BSS page. Returns file size, -1 for
// I/O or layout errors, and -2 for unresolved symbols.
fn ctxEmitStatic(ctx: &mut LinkContext, buf: string, path: string, layout: &ElfLayout, codeWritable: bool, relocs: [X86Patch], addrRelocs: [X86Patch], addrRipRelocs: [X86Patch]) -> LinkResult:
    if ctx.soCount > 0:
        firstPath := linkSoPath(ctx, 0)
        if linkPathIsArchiveOrObject(firstPath):
            image := linkStaticArchiveImage(ctx, firstPath, TEXT_BASE + codeOffset() + ctx.userSize, relocs, addrRelocs, addrRipRelocs)
            if strlen(image) == 0:
                println("error: 静态库中没有找到所需的外部符号")
                return LinkResult::Failed
            ctx.staticImage = image
    soBuf: mut = ""
    if strlen(ctx.staticImage) > 0:
        soBuf = ctx.staticImage
        if soParseText(ctx, soBuf) == false:
            return LinkResult::Failed
    for si in 0..ctx.soCount:
        if strlen(ctx.staticImage) > 0:
            break
        spStr := linkSoPath(ctx, si)
        if strlen(spStr) > 0:
            b := readFile(spStr)
            if strlen(b) > 0 && soParseText(ctx, b):
                soBuf = b
                break
    if strlen(soBuf) == 0:
        return LinkResult::Failed
    if ctx.soSz <= 0:
        return LinkResult::Failed

    // Layout: ELF header + program headers + user code + .so code
    // The user code must stay at its original offset. elfGen patched
    // absolute and RIP-relative references to the BSS and to the BigInt blob
    // against that placement; moving the code by the .so size leaves those
    // references pointing into the wrong page. The .so text follows the user
    // code instead, in the gap before the BSS page.
    hdrSz: mut = codeOffset()
    userOut := hdrSz
    soOut := hdrSz + ctx.userSize
    total := soOut + ctx.soSz
    // Use the BSS page that elfGen actually patched into the user code. It
    // is computed before the 22-byte bss_init stub, so deriving it from the
    // final file size can land one page too high.
    bssPage := match layout.bssVa:
        | none =>
            println("error: 静态链接缺少 ELF 布局信息")
            return LinkResult::Failed
        | found => found
    entryOff := match layout.entryOff:
        | none =>
            println("error: 静态链接缺少 ELF 布局信息")
            return LinkResult::Failed
        | found => found
    // The .so text has no separate PT_LOAD: it lives in the gap between the
    // user code and the BSS page. Reject larger shims loudly instead of
    // letting them overwrite the writable heap. Supporting arbitrary sizes
    // needs a third PT_LOAD.
    if soOut + ctx.soSz > bssPage - TEXT_BASE:
        println("error: 静态链接的 .so 文本超过用户代码与 BSS 之间的间隙")
        return LinkResult::Failed

    for zi in 0..total:
        byteStore(buf, zi, 0)
    // Copy .so .text
    for ci in 0..ctx.soSz:
        byteStore(buf, soOut + ci, byteLoad(soBuf, ctx.soOff + ci))
    // Copy user code (includes _start + all functions)
    for cj in 0..ctx.userSize:
        byteStore(buf, userOut + cj, byteLoad(ctx.userCode, cj))
    // Patch external relocations: user code calls to .so functions
    // A failed external symbol resolution is a hard error. Keeping rel32 = 0 would
    // jump into the ELF header and crash.
    unresolved: mut = 0
    for patch in relocs:
        absPos := patch.position
        fnName := linkStringAt(ctx, patch.name)
        if strlen(fnName) > 0:
            symOpt := soFind(soBuf, fnName)
            if symOpt == none:
                println("error: 无法解析外部符号（静态链接）：" + fnName)
                unresolved = unresolved + 1
                next
            symAddr := x86RequiredVar(symOpt)
            if symAddr < ctx.soAddr || symAddr >= ctx.soAddr + ctx.soSz:
                println("error: 无法解析外部符号（静态链接）：" + fnName)
                unresolved = unresolved + 1
                next
            funcOff := symAddr - ctx.soAddr
             // Relocations are recorded against the full ELF buffer
             // (the user code starts at codeOffset()). ctxEmitStatic
             // keeps that placement, so only the .so target address
             // changes.
            codeOff := absPos - codeOffset()
            if codeOff < 0 || codeOff >= ctx.userSize:
                unresolved = unresolved + 1
                next
             // IR_CALL_EXTERN records the call opcode, while the regular
             // unknown-call path records its displacement byte. Normalize
             // both forms to the opcode before writing rel32.
            callPos: mut = userOut + codeOff
            if byteLoad(ctx.userCode, codeOff) != 232:
                callPos = callPos - 1
            targetVa := TEXT_BASE + soOut + funcOff
            rel := targetVa - (TEXT_BASE + callPos + 5)
            e2Imm32(buf, callPos + 1, rel)
    // Absolute function addresses (address-of, function values, indirect
    // targets) resolve to the same loaded library code in a static link.
    for patch in addrRelocs:
        fnName := linkStringAt(ctx, patch.name)
        symOpt := soFind(soBuf, fnName)
        if symOpt == none:
            println("error: 无法解析外部函数地址（静态链接）：" + fnName)
            unresolved = unresolved + 1
            next
        symAddr := x86RequiredVar(symOpt)
        if symAddr < ctx.soAddr || symAddr >= ctx.soAddr + ctx.soSz:
            println("error: 无法解析外部函数地址（静态链接）：" + fnName)
            unresolved = unresolved + 1
            next
        encodeField(buf, patch.position, TEXT_BASE + soOut + (symAddr - ctx.soAddr), littleEndianField(8))
    for patch in addrRipRelocs:
        fnName := linkStringAt(ctx, patch.name)
        symOpt := soFind(soBuf, fnName)
        if symOpt == none:
            println("error: 无法解析外部函数地址（静态链接）：" + fnName)
            unresolved = unresolved + 1
            next
        symAddr := x86RequiredVar(symOpt)
        if symAddr < ctx.soAddr || symAddr >= ctx.soAddr + ctx.soSz:
            println("error: 无法解析外部函数地址（静态链接）：" + fnName)
            unresolved = unresolved + 1
            next
        targetVa := TEXT_BASE + soOut + (symAddr - ctx.soAddr)
        e2Imm32(buf, patch.position, targetVa - (TEXT_BASE + patch.position + 4))
    if unresolved > 0:
        return LinkResult::Unresolved

    // ELF header: two PT_LOAD segments
    elfWriteHeader(buf, ET_EXEC, EM_X86_64, TEXT_BASE + entryOff, EHDR_SIZE, 0, 2, 0, 0, ELFOSABI_SYSV, 0, 0)
    loadFlags: mut = PF_RX
    if codeWritable || ctx.staticWritable:
        // Runtime blobs carry writable state in the code segment. Static --link
        // copies the code into a single load segment; keep it writable.
        loadFlags = PF_R + PF_W + PF_X
    writePhdr(buf, 0, PT_LOAD, loadFlags, 0, TEXT_BASE, TEXT_BASE, total, total, 4096)
    // Map the writable anonymous load at the BSS page that elfGen used for
    // the original code image. User code keeps its original offset, so its
    // absolute and RIP-relative global references land here.
    bssMemsz := x86RequiredVar(layout.dataMemsz)
    writePhdr(buf, 1, PT_LOAD, PF_RW, 0, bssPage, bssPage, 0, bssMemsz, 4096)

    fileEnd := linkAppendTextSections(buf, total, codeOffset())
    fd := syscall3(2, path, 577, linuxModeExec())  // 0755: executable ELF output
    if fd < 0:
        return LinkResult::Failed
    nw := syscall3(1, fd, buf, fileEnd)
    syscall3(3, fd, 0, 0)
    return LinkResult::Linked(<size: fileEnd>)
