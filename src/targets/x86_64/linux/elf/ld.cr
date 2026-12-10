// === targets/x86_64/linux/elf/ld.cr ===
// Core dynamic ELF linker with a mold-inspired chunk architecture.

// One x86-64 PLT entry: jmp *GOT(%rip) plus the resolver slot.
PLT_ENTRY_SIZE : int = 24

type LinkContext = <
    soPaths: string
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
>

fn linkContextNew() -> LinkContext:
    return <soPaths: "", soCount: 0, soCap: 0, plts: "", pltCount: 0, pltCap: 0, userCode: "", userSize: 0, textBase: 0, chKind: "", chKindCap: 0, chVaddr: "", chVaddrCap: 0, chFoff: "", chFoffCap: 0, chSize: "", chSizeCap: 0, chCount: 0, soOff: 0, soSz: 0, soAddr: 0>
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
//
// Pipeline:
//   ctxInit(ctx, )
//   ctxAddSo(ctx, "core_io.so")
//   ctxAddPlt(ctx, "print", 0)
//   ctxSetUserCode(ctx, code, size)
//   ctxEmitDyn(ctx, buf, "output")

// ============================================================
// Constants
// ============================================================


SHT_DYNAMIC  : int = 6
SHT_DYNSYM   : int = 11
STB_GLOBAL   : int = 1
STT_FUNC     : int = 2
SHN_UNDEF    : int = 0
DT_NULL      : int = 0
DT_NEEDED    : int = 1
DT_PLTGOT    : int = 3
DT_STRTAB    : int = 5
DT_SYMTAB    : int = 6
DT_STRSZ     : int = 10
DT_SYMENT    : int = 11
DT_PLTRELSZ  : int = 2
DT_PLTREL    : int = 20
DT_JMPREL    : int = 23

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
    if strlen(buf) < 64:
        return none
    if readU16(buf, 16) != 3:
        return none
    eShoff := decodeField(buf, 40, signedLittleEndianField(8))
    eShnum := readU16(buf, 60)
    do: mut = 0
    ds: mut = 0
    so: mut = 0
    ss: mut = 0
    i: mut = 0
    while i < eShnum:
        t := decodeField(buf, eShoff+i*64+4, littleEndianField(4))
        a := decodeField(buf, eShoff+i*64+16, signedLittleEndianField(8))
        o := decodeField(buf, eShoff+i*64+24, signedLittleEndianField(8))
        s := decodeField(buf, eShoff+i*64+32, signedLittleEndianField(8))
        if t == 11:
            do = o
            ds = s
        if t == 3 && a != 0:
            so = o
            ss = s
        i = i + 1
    if ds == 0 || ss == 0:
        return none
    sc := ds / 24
    i = 0
    for i in 0..sc:
        sn := decodeField(buf, do+i*24, littleEndianField(4))
        sv := decodeField(buf, do+i*24+8, signedLittleEndianField(8))
        si: mut = byteLoad(buf, do+i*24+4)
        sx := readU16(buf, do+i*24+6)
        if si/16 == 1 && si%16 == 2 && sx != 0:
            nm: mut = ""
            k: mut = sn
            for k in 0..ss:
                c := byteLoad(buf, so+k)
                if c == 0:
                    break
                sc2 := get_char(" ",0)
                byteStore(sc2, 0, c)
                nm = nm + sc2
            if strlen(nm) > 0 && streq(nm, name) != 0:
                return sv
    return none

// Search the loaded .so paths in order and return the first symbol value for
// name, or -1 when no file contains it.
fn linkLayout(ctx: &mut LinkContext):
    va: mut = ctx.textBase
    for i in 0..ctx.chCount:
        sz: mut = 0
        k := decodeField(ctx.chKind, i * 8, signedLittleEndianField(8))
        if k == 0:
            sz = 344
        if k == 1:
            sz = 29
        if k == 2:
            sz = ctx.userSize
        if k == 3:
            sz = checkedAdd(32, checkedMul(ctx.pltCount, 16))
        if k == 4:
            sz = checkedMul(checkedAdd(3, ctx.pltCount), 8)
        if k == 5:
            sz = 10 * 16
        if k == 6:
            sz = checkedMul(checkedAdd(1, ctx.pltCount), PLT_ENTRY_SIZE)
        if k == 7:
            sz = 1 + strlen("core_rt.so") + 1
            for j in 0..ctx.pltCount:
                sz = checkedAdd(checkedAdd(sz, istr_len(decodeField(ctx.plts, j * 16, signedLittleEndianField(8)))), 1)
        if k == 8:
            sz = ctx.pltCount * PLT_ENTRY_SIZE
        encodeField(ctx.chVaddr, i * 8, va, littleEndianField(8))
        encodeField(ctx.chFoff, i * 8, va - ctx.textBase, littleEndianField(8))
        encodeField(ctx.chSize, i * 8, sz, littleEndianField(8))
        va = va + sz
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
fn linkEmit(ctx: &mut LinkContext, buf: string, total: int, isSo: int):
    // Zero buffer
    for zi in 0..total:
        byteStore(buf, zi, 0)
    tb := ctx.textBase
    for i in 0..ctx.chCount:
        p: mut = decodeField(ctx.chFoff, i * 8, signedLittleEndianField(8))
        k: mut = decodeField(ctx.chKind, i * 8, signedLittleEndianField(8))


        // Ehdr: ELF header + 4 program headers
        if k == 0:
            byteStore(buf,0,127)
            byteStore(buf,1,69)
            byteStore(buf,2,76)
            byteStore(buf,3,70)
            byteStore(buf,4,2)
            byteStore(buf,5,1)
            byteStore(buf,6,1)
            etype: mut = 2
            if isSo != 0:
                etype = 3
            e2Imm16(buf,16,etype)
            e2Imm16(buf,18,62)
            e2Imm32(buf,20,1)
            uv := x86RequiredVar(cby(ctx, 2))
            ev := decodeField(ctx.chVaddr, uv * 8, signedLittleEndianField(8))
            encodeField(buf, 24, ev, littleEndianField(8))
            encodeField(buf, 32, 64, littleEndianField(8))
            encodeField(buf, 40, 0, littleEndianField(8))
            e2Imm16(buf,52,64)
            e2Imm16(buf,54,56)
            e2Imm16(buf,56,5)
            e2Imm16(buf,58,64)
            pe := decodeField(ctx.chSize, i * 8, signedLittleEndianField(8))  // size of this chunk (EHDR+PHDRs)
            // PT_PHDR
            e2Imm32(buf,64,6)
            e2Imm32(buf,68,4)
            encodeField(buf, 72, 64, littleEndianField(8))
            encodeField(buf, 80, tb+64, littleEndianField(8))
            encodeField(buf, 88, tb+64, littleEndianField(8))
            encodeField(buf, 96, pe-64, littleEndianField(8))
            encodeField(buf, 104, pe-64, littleEndianField(8))
            encodeField(buf, 112, 8, littleEndianField(8))
            // PT_INTERP
            ic := x86RequiredVar(cby(ctx, 1))
            e2Imm32(buf,120,3)
            e2Imm32(buf,124,4)
            encodeField(buf, 128, decodeField(ctx.chFoff, ic * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 136, decodeField(ctx.chVaddr, ic * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 144, decodeField(ctx.chVaddr, ic * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 152, decodeField(ctx.chSize, ic * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 160, decodeField(ctx.chSize, ic * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 168, 1, littleEndianField(8))
            // PT_LOAD (RX)
            fs := decodeField(ctx.chVaddr, (ctx.chCount - 1) * 8, signedLittleEndianField(8)) + decodeField(ctx.chSize, (ctx.chCount - 1) * 8, signedLittleEndianField(8)) - tb
            e2Imm32(buf,codeOffset(),1)
            e2Imm32(buf,180,7)
            encodeField(buf, 184, 0, littleEndianField(8))
            encodeField(buf, 192, tb, littleEndianField(8))
            encodeField(buf, 200, tb, littleEndianField(8))
            encodeField(buf, 208, fs, littleEndianField(8))
            encodeField(buf, 216, fs, littleEndianField(8))
            encodeField(buf, 224, 4096, littleEndianField(8))
            // PT_GNU_STACK
            e2Imm32(buf,232,1685382481)
            e2Imm32(buf,236,6)
            encodeField(buf, 240, 0, littleEndianField(8))
            encodeField(buf, 248, 0, littleEndianField(8))
            encodeField(buf, 256, 0, littleEndianField(8))
            encodeField(buf, 264, 0, littleEndianField(8))
            encodeField(buf, 272, 0, littleEndianField(8))
            encodeField(buf, 280, 8, littleEndianField(8))
            // PT_DYNAMIC
            dc := x86RequiredVar(cby(ctx, 5))
            e2Imm32(buf,288,2)
            e2Imm32(buf,292,4)
            encodeField(buf, 296, decodeField(ctx.chFoff, dc * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 304, decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 312, decodeField(ctx.chVaddr, dc * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 320, decodeField(ctx.chSize, dc * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 328, decodeField(ctx.chSize, dc * 8, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, 336, 8, littleEndianField(8))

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
            // Compute dynstr size: null + "core_rt.so\0" + all plt names
            dn: mut = 1 + strlen("core_rt.so") + 1
            for dnp in 0..ctx.pltCount:
                dn = dn + istr_len(decodeField(ctx.plts, dnp * 16, signedLittleEndianField(8))) + 1
            // Build dynstr
            db: mut = alloc(dn)
            byteStore(db,0,0)
            soOff: mut = 1
            j: mut = 0
            while j < strlen("core_rt.so"):
                byteStore(db,soOff+j, byteLoad("core_rt.so", j))
                j=j+1
            byteStore(db,soOff+strlen("core_rt.so"),0)
            nxt: mut = soOff+strlen("core_rt.so")+1
            pi: mut = 0
            while pi < ctx.pltCount:
                j=0
                while j < istr_len(decodeField(ctx.plts, pi * 16, signedLittleEndianField(8))):
                    byteStore(db,nxt+j, byteLoad(decodeField(ctx.plts, pi * 16, signedLittleEndianField(8)), j))
                    j=j+1
                byteStore(db,nxt+istr_len(decodeField(ctx.plts, pi * 16, signedLittleEndianField(8))),0)
                nxt=nxt+istr_len(decodeField(ctx.plts, pi * 16, signedLittleEndianField(8)))+1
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
            encodeField(buf, p+de*16, 1, littleEndianField(8))
            encodeField(buf, p+de*16+8, soOff, littleEndianField(8))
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
            soOff2: mut = 1
            nxt2: mut = 12
            pi: mut = 0
            while pi < ctx.pltCount:
                so2 := p+(pi+1)*24
                e2Imm32(buf,so2,nxt2)
                byteStore(buf,so2+4,18)
                byteStore(buf,so2+5,0)
                e2Imm16(buf,so2+6,0)
                encodeField(buf, so2+8, 0, littleEndianField(8))
                encodeField(buf, so2+16, 0, littleEndianField(8))
                nxt2 = nxt2 + istr_len(decodeField(ctx.plts, pi * 16, signedLittleEndianField(8))) + 1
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
// ── Section table for the chunk-based dynamic image ──
fn ldWriteName(buf: string, pos: int, text: string) -> int:
    cp: mut = pos
    index: mut = 0
    while index < strlen(text):
        byteStore(buf, cp, byteLoad(text, index))
        cp += 1
        index += 1
    byteStore(buf, cp, 0)
    return cp + 1

fn ldWriteShdr(buf: string, pos: int, name: int, kind: int, flags: int, addr: int, offset: int, size: int, link: int, info: int, align: int, entsize: int):
    e2Imm32(buf, pos, name)
    e2Imm32(buf, pos + 4, kind)
    encodeField(buf, pos + 8, flags, littleEndianField(8))
    encodeField(buf, pos + 16, addr, littleEndianField(8))
    encodeField(buf, pos + 24, offset, littleEndianField(8))
    encodeField(buf, pos + 32, size, littleEndianField(8))
    e2Imm32(buf, pos + 40, link)
    e2Imm32(buf, pos + 44, info)
    encodeField(buf, pos + 48, align, littleEndianField(8))
    encodeField(buf, pos + 56, entsize, littleEndianField(8))
    return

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
    byteStore(buf, symtabStart + 24 + 4, 4)      // STB_LOCAL | STT_FILE
    e2Imm16(buf, symtabStart + 24 + 6, 65521) // SHN_ABS
    shstrStart := cp
    byteStore(buf, cp, 0)
    cp += 1
    nText := cp - shstrStart
    cp = ldWriteName(buf, cp, ".text")
    nRodata := cp - shstrStart
    cp = ldWriteName(buf, cp, ".rodata")
    nData := cp - shstrStart
    cp = ldWriteName(buf, cp, ".data")
    nBss := cp - shstrStart
    cp = ldWriteName(buf, cp, ".bss")
    nSymtab := cp - shstrStart
    cp = ldWriteName(buf, cp, ".symtab")
    nStrtab := cp - shstrStart
    cp = ldWriteName(buf, cp, ".strtab")
    nShstr := cp - shstrStart
    cp = ldWriteName(buf, cp, ".shstrtab")
    shstrSize := cp - shstrStart
    cp = (cp + 7) / 8 * 8
    shoff := cp
    ldWriteShdr(buf, shoff + 0 * 64, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    ldWriteShdr(buf, shoff + 1 * 64, nText, 1, 6, TEXT_BASE + textStart, textStart, fileEnd - textStart, 0, 0, 16, 0)
    ldWriteShdr(buf, shoff + 2 * 64, nRodata, 1, 2, 0, fileEnd, 0, 0, 0, 8, 0)
    ldWriteShdr(buf, shoff + 3 * 64, nData, 1, 3, 0, fileEnd, 0, 0, 0, 8, 0)
    ldWriteShdr(buf, shoff + 4 * 64, nBss, 8, 3, 0, fileEnd, 0, 0, 0, 8, 0)
    ldWriteShdr(buf, shoff + 5 * 64, nSymtab, 2, 0, 0, symtabStart, 48, 6, 1, 8, 24)
    ldWriteShdr(buf, shoff + 6 * 64, nStrtab, 3, 0, 0, strtabStart, strtabSize, 0, 0, 1, 0)
    ldWriteShdr(buf, shoff + 7 * 64, nShstr, 3, 0, 0, shstrStart, shstrSize, 0, 0, 1, 0)
    encodeField(buf, 40, shoff, littleEndianField(8))
    e2Imm16(buf, 58, 64)
    e2Imm16(buf, 60, 8)
    e2Imm16(buf, 62, 7)
    return shoff + 8 * 64

fn linkAppendSections(ctx: &mut LinkContext, buf: string, fileEnd: int) -> int:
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
    byteStore(buf, symtabStart + 24 + 4, 4)      // STB_LOCAL | STT_FILE
    e2Imm16(buf, symtabStart + 24 + 6, 65521) // SHN_ABS
    symtabSize := 48
    // .shstrtab names
    shstrStart := cp
    byteStore(buf, cp, 0)
    cp += 1
    nInterp := cp - shstrStart
    cp = ldWriteName(buf, cp, ".interp")
    nText := cp - shstrStart
    cp = ldWriteName(buf, cp, ".text")
    nPlt := cp - shstrStart
    cp = ldWriteName(buf, cp, ".plt")
    nGot := cp - shstrStart
    cp = ldWriteName(buf, cp, ".got.plt")
    nDynamic := cp - shstrStart
    cp = ldWriteName(buf, cp, ".dynamic")
    nDynsym := cp - shstrStart
    cp = ldWriteName(buf, cp, ".dynsym")
    nDynstr := cp - shstrStart
    cp = ldWriteName(buf, cp, ".dynstr")
    nRela := cp - shstrStart
    cp = ldWriteName(buf, cp, ".rela.plt")
    nRelaDyn := cp - shstrStart
    cp = ldWriteName(buf, cp, ".rela.dyn")
    nRodata := cp - shstrStart
    cp = ldWriteName(buf, cp, ".rodata")
    nData := cp - shstrStart
    cp = ldWriteName(buf, cp, ".data")
    nBss := cp - shstrStart
    cp = ldWriteName(buf, cp, ".bss")
    nSymtab := cp - shstrStart
    cp = ldWriteName(buf, cp, ".symtab")
    nStrtab := cp - shstrStart
    cp = ldWriteName(buf, cp, ".strtab")
    nShstr := cp - shstrStart
    cp = ldWriteName(buf, cp, ".shstrtab")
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
    ldWriteShdr(buf, shoff + 0 * 64, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    ldWriteShdr(buf, shoff + 1 * 64, nInterp, 1, 2, decodeField(ctx.chVaddr, interp * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, interp * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, interp * 8, signedLittleEndianField(8)), 0, 0, 1, 0)
    ldWriteShdr(buf, shoff + 2 * 64, nText, 1, 6, decodeField(ctx.chVaddr, text * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, text * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, text * 8, signedLittleEndianField(8)), 0, 0, 16, 0)
    ldWriteShdr(buf, shoff + 3 * 64, nPlt, 1, 6, decodeField(ctx.chVaddr, plt * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, plt * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, plt * 8, signedLittleEndianField(8)), 0, 0, 16, 0)
    ldWriteShdr(buf, shoff + 4 * 64, nGot, 1, 3, decodeField(ctx.chVaddr, got * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, got * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, got * 8, signedLittleEndianField(8)), 0, 0, 8, 0)
    ldWriteShdr(buf, shoff + 5 * 64, nDynamic, 6, 3, decodeField(ctx.chVaddr, dyn * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, dyn * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, dyn * 8, signedLittleEndianField(8)), 7, 0, 8, 16)
    ldWriteShdr(buf, shoff + 6 * 64, nDynsym, 11, 2, decodeField(ctx.chVaddr, dynsym * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, dynsym * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, dynsym * 8, signedLittleEndianField(8)), 7, 1, 8, 24)
    ldWriteShdr(buf, shoff + 7 * 64, nDynstr, 3, 2, decodeField(ctx.chVaddr, dynstr * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, dynstr * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, dynstr * 8, signedLittleEndianField(8)), 0, 0, 1, 0)
    ldWriteShdr(buf, shoff + 8 * 64, nRela, 4, 2, decodeField(ctx.chVaddr, rela * 8, signedLittleEndianField(8)), decodeField(ctx.chFoff, rela * 8, signedLittleEndianField(8)), decodeField(ctx.chSize, rela * 8, signedLittleEndianField(8)), 6, 3, 8, 24)
    ldWriteShdr(buf, shoff + 9 * 64, nRelaDyn, 4, 2, 0, fileEnd, 0, 6, 0, 8, 24)
    ldWriteShdr(buf, shoff + 10 * 64, nRodata, 1, 2, 0, fileEnd, 0, 0, 0, 8, 0)
    ldWriteShdr(buf, shoff + 11 * 64, nData, 1, 3, 0, fileEnd, 0, 0, 0, 8, 0)
    ldWriteShdr(buf, shoff + 12 * 64, nBss, 8, 3, 0, fileEnd, 0, 0, 0, 8, 0)
    ldWriteShdr(buf, shoff + 13 * 64, nSymtab, 2, 0, 0, symtabStart, symtabSize, 14, 1, 8, 24)
    ldWriteShdr(buf, shoff + 14 * 64, nStrtab, 3, 0, 0, strtabStart, strtabSize, 0, 0, 1, 0)
    ldWriteShdr(buf, shoff + 15 * 64, nShstr, 3, 0, 0, shstrStart, shstrSize, 0, 0, 1, 0)
    encodeField(buf, 40, shoff, littleEndianField(8))
    e2Imm16(buf, 58, 64)
    e2Imm16(buf, 60, 16)
    e2Imm16(buf, 62, 15)
    return shoff + 16 * 64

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
            fnName = istr_get(fnNameNi)
        pltIdx: mut = -1
        for si in 0..ctx.pltCount:
            // Same as above: column 0 of ctx.plts stores the PLT name string pointer (the
            // @ptr_of write side of ctxAddPlt).
            pltNameStr := unsafe:
                @str_of(decodeField(ctx.plts, si * 16, signedLittleEndianField(8)))
            if streq(pltNameStr, fnName) != 0:
                pltIdx = si
                break
        if pltIdx >= 0:
            callVa := uv + codeOff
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

fn ctxSetUserCode(ctx: &mut LinkContext, data: string, sz: int):
    ctx.userCode = data
    ctx.userSize = sz
// The table stores string pointers as raw words. The write side must take the pointer explicitly (2(a) pattern; @ptr_of must be inside unsafe).
// 读回对称地还原视图（见 `soFindAny` / `ctxEmitStatic` / 上面的 `ctx.plts` 查找）。
fn ctxAddSo(ctx: &mut LinkContext, path: string):
    dynGrowSo(ctx, ctx.soCount + 1)
    pathPtr := unsafe:
        @ptr_of(path)
    encodeField(ctx.soPaths, ctx.soCount * 8, pathPtr, littleEndianField(8))
    ctx.soCount = ctx.soCount + 1
fn ctxAddPlt(ctx: &mut LinkContext, name: string, soIdx: int):
    dynGrowPlts(ctx, ctx.pltCount + 1)
    namePtr := unsafe:
        @ptr_of(name)
    encodeField(ctx.plts, ctx.pltCount * 16, namePtr, littleEndianField(8))
    encodeField(ctx.plts, ctx.pltCount * 16 + 8, soIdx, littleEndianField(8))
    ctx.pltCount = ctx.pltCount + 1

// Produce dynamically-linked ELF executable
fn ctxEmitDyn(ctx: &mut LinkContext, buf: string, path: string, relocs: [X86Patch]) -> LinkResult:
    cnew(ctx, 0)
    cnew(ctx, 1)
    cnew(ctx, 2)
    cnew(ctx, 3)
    cnew(ctx, 4)
    cnew(ctx, 5)
    cnew(ctx, 6)
    cnew(ctx, 7)
    cnew(ctx, 8)
    linkLayout(ctx, )
    patchRelocs(ctx, relocs)
    total := decodeField(ctx.chVaddr, (ctx.chCount - 1) * 8, signedLittleEndianField(8)) + decodeField(ctx.chSize, (ctx.chCount - 1) * 8, signedLittleEndianField(8)) - ctx.textBase
    println(intStr(total))
    linkEmit(ctx, buf, total, 0)
    fileEnd := linkAppendSections(ctx, buf, total)
    fd := syscall3(2, path, 577, linuxModeExec())  // 0755: executable ELF output
    if fd < 0:
        return LinkResult::Failed
    nw := syscall3(1, fd, buf, fileEnd)
    syscall3(3, fd, 0, 0)
    return LinkResult::Linked(<size: fileEnd>)

fn soParseText(ctx: &mut LinkContext, buf: string) -> bool:
    // Find the executable PROGBITS section (.text) in the .so
    if strlen(buf) < 64:
        return false
    eShoff := decodeField(buf, 40, signedLittleEndianField(8))
    eShnum := readU16(buf, 60)
    // A normal linker may place .init/.plt before .text. The old first-match
    // scan copied one of those stubs and then resolved symbols against the
    // wrong address range. Prefer the exact .text name from shstrtab.
    eShstrndx := readU16(buf, 62)
    shstrOff: mut = 0
    shstrSz: mut = 0
    if eShstrndx < eShnum:
        sh := eShoff + eShstrndx * 64
        shstrOff = decodeField(buf, sh + 24, signedLittleEndianField(8))
        shstrSz = decodeField(buf, sh + 32, signedLittleEndianField(8))
    i: mut = 0
    fallbackOff: mut = -1
    fallbackSz: mut = 0
    fallbackAddr: mut = 0
    for i in 0..eShnum:
        t := decodeField(buf, eShoff+i*64+4, littleEndianField(4))
        fl := decodeField(buf, eShoff+i*64+8, signedLittleEndianField(8))
        a := decodeField(buf, eShoff+i*64+16, signedLittleEndianField(8))
        o := decodeField(buf, eShoff+i*64+24, signedLittleEndianField(8))
        s := decodeField(buf, eShoff+i*64+32, signedLittleEndianField(8))
        // SHT_PROGBITS(1) + SHF_ALLOC|SHF_EXECINSTR(6) = .text
        if t == 1 && fl == 6 && s > 0:
            if fallbackOff < 0:
                fallbackOff = o
                fallbackSz = s
                fallbackAddr = a
            if shstrOff > 0 && shstrSz > 0:
                nm: mut = ""
                p := eShoff + i * 64
                no := decodeField(buf, p, littleEndianField(4))
                if no < shstrSz:
                    k: mut = no
                    for k in 0..shstrSz:
                        c := byteLoad(buf, shstrOff + k)
                        if c == 0:
                            break
                        one := get_char(" ", 0)
                        byteStore(one, 0, c)
                        nm = nm + one
                    if streq(nm, ".text") != 0:
                        ctx.soOff = o
                        ctx.soSz = s
                        ctx.soAddr = a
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
fn ctxEmitStatic(ctx: &mut LinkContext, buf: string, path: string, layout: &ElfLayout, bigEnabled: bool, relocs: [X86Patch]) -> LinkResult:
    soBuf: mut = ""
    for si in 0..ctx.soCount:
        sp := decodeField(ctx.soPaths, si * 8, signedLittleEndianField(8))
        // sp is a raw-word string pointer. Restore the view explicitly before use (2(a) pattern; each use restores it inside unsafe).
        spStr := unsafe:
            @str_of(sp)
        if strlen(spStr) > 0:
            spStr2 := unsafe:
                @str_of(sp)
            b := readFile(spStr2)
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
        fnName := istr_get(patch.name)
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
    if unresolved > 0:
        return LinkResult::Unresolved

    // ELF header: single PT_LOAD
    byteStore(buf,0,127)
    byteStore(buf,1,69)
    byteStore(buf,2,76)
    byteStore(buf,3,70)
    byteStore(buf,4,2)
    byteStore(buf,5,1)
    byteStore(buf,6,1)
    e2Imm16(buf,16,2)
    e2Imm16(buf,18,62)
    e2Imm32(buf,20,1)
    encodeField(buf, 24, TEXT_BASE + entryOff, littleEndianField(8))  // entry = bss_init -> _start
    encodeField(buf, 32, 64, littleEndianField(8))
    encodeField(buf, 40, 0, littleEndianField(8))
    e2Imm16(buf,52,64)
    e2Imm16(buf,54,56)
    e2Imm16(buf,56,2)
    e2Imm16(buf,58,64)
    e2Imm32(buf,64,1)
    if bigEnabled:
        // The BigInt runtime blob carries g_bi_error/g_bi_rem in the code
        // segment.  Static --link copies the code into a single load segment;
        // keep those runtime words writable.
        e2Imm32(buf,68,7)
    else:
        e2Imm32(buf,68,5)
    encodeField(buf, 72, 0, littleEndianField(8))
    encodeField(buf, 80, TEXT_BASE, littleEndianField(8))
    encodeField(buf, 88, TEXT_BASE, littleEndianField(8))
    encodeField(buf, 96, total, littleEndianField(8))
    encodeField(buf, 104, total, littleEndianField(8))
    encodeField(buf, 112, 4096, littleEndianField(8))
    // Map the writable anonymous load at the BSS page that elfGen used for
    // the original code image. User code keeps its original offset, so its
    // absolute and RIP-relative global references land here.
    bssMemsz: mut = HEAP_RESERVE_BYTES + 65536
    if layout.dataMemsz != none:
        bssMemsz = x86RequiredVar(layout.dataMemsz)
    writePhdr(buf, 1, 1, 6, 0, bssPage, bssPage, 0, bssMemsz, 4096)

    fileEnd := linkAppendTextSections(buf, total, codeOffset())
    fd := syscall3(2, path, 577, linuxModeExec())  // 0755: executable ELF output
    if fd < 0:
        return LinkResult::Failed
    nw := syscall3(1, fd, buf, fileEnd)
    syscall3(3, fd, 0, 0)
    return LinkResult::Linked(<size: fileEnd>)
