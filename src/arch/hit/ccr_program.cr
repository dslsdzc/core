// === ccr_program.cr ===
// The v13 typed backend data layer.
//
// This is the single assembly point for a `.ccr` file: the segment readers
// decode each table into its typed record, and the program owns those tables
// without copying them back into byte buffers. Backend code consumes the
// program directly; it does not need a global table or an offset.

import ccr_read
import ccr_records
import ccr_schema

type CcrProgram = <
    flags: int
    strings: [string]
    types: CcrTypes
    interfaces: CcrInterfaces
    symbols: CcrSymbols
    nodes: [DFNode]
    entries: [Entry]
    cases: [DFMatchCase]
>

fn ccrProgramSegment(header: &CcrHeader, tag: int) -> CcrSegment?:
    return ccrSegmentOf(header, tag)

@[!pub]
fn ccrReadProgram(bytes: string) -> CcrProgram:
    header := ccrReadHeader(bytes)
    stringsSegment := match ccrProgramSegment(&header, CCR_V13_SEG_STR):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_STR>)
        | found => found
    strings := ccrReadStrings(bytes, stringsSegment)
    typeSegment := match ccrProgramSegment(&header, CCR_V13_SEG_TYPE):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_TYPE>)
        | found => found
    types := ccrReadTypes(bytes, typeSegment)
    ifaceSegment := match ccrProgramSegment(&header, CCR_V13_SEG_IFACE):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_IFACE>)
        | found => found
    interfaces := ccrReadInterfaces(bytes, ifaceSegment)
    symSegment := match ccrProgramSegment(&header, CCR_V13_SEG_SYM):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_SYM>)
        | found => found
    symbols := ccrReadSymbols(bytes, symSegment)
    nodeSegment := match ccrProgramSegment(&header, CCR_V13_SEG_NOD):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_NOD>)
        | found => found
    nodeRecords := ccrReadNodes(bytes, nodeSegment)
    edgeSegment := match ccrProgramSegment(&header, CCR_V13_SEG_EDG):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_EDG>)
        | found => found
    edgeRecords := ccrReadEdgeRecords(bytes, edgeSegment)
    nodes := ccrAttachEdges(nodeRecords, edgeRecords)
    entrySegment := match ccrProgramSegment(&header, CCR_V13_SEG_ENT):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_ENT>)
        | found => found
    entries := ccrReadEntries(bytes, entrySegment)
    caseSegment := match ccrProgramSegment(&header, CCR_V13_SEG_CASE):
        | none => return Err CcrReadError::Segment(<tag: CCR_V13_SEG_CASE>)
        | found => found
    cases := ccrReadCases(bytes, caseSegment)
    return <
        flags: header.flags
        strings: strings
        types: types
        interfaces: interfaces
        symbols: symbols
        nodes: nodes
        entries: entries
        cases: cases
    >
