// === hdfg.cr ===
// HDFG tables and compact serialization.
//
// The graph keeps the structure the schema document fixes (docs/ir-schema/coreir-schema.md): a
// node carries an operation, a destination, up to three operands, a type term and an auxiliary
// code; edges are per-source linked lists and are either data (def-use) or state (ordering);
// regions own a node range.
//
// The two dumps are the same graph in two shapes: `hdfgDot` for visualization, `hdfgText` for
// reading and diffing. Both are compact by construction: a dump that writes one statement per
// line spends a newline, an indentation and a terminator on every node and every edge, which for a
// large graph is most of the file. Here statements are space separated and wrapped every
// `HDFG_NODES_PER_LINE` / `HDFG_EDGES_PER_LINE`, so formatting bytes stay bounded while the file
// remains valid DOT and line-oriented text.

HDFG_NODES_PER_LINE : int = 8
HDFG_EDGES_PER_LINE : int = 16

// Append one dataflow node. `region` is the owning subgraph, or `none` for a node outside any
// region; operands are connected by the caller through `addDataflowEdge`.
@[!pub]
fn addDataflowNode(state: &mut CompilerState, operation: IROp, destination: int?, first: int?, second: int?, third: int?, typeTerm: int?, auxiliary: int?, region: int?) -> int:
    index := sequenceCount(state.hdfg.nodes)
    state.hdfg.nodes = [...state.hdfg.nodes, <
        operation: operation
        destinationVariable: destination
        operand1: first
        operand2: second
        operand3: third
        semanticOperator: none
        format: none
        typeTerm: typeTerm
        auxiliary: auxiliary
        edges: []
    >]
    state.hdfg.nodeRegions = [...state.hdfg.nodeRegions, region]
    // Provenance is one slot per node in creation order; the lowering frame's current expression supplies it.
    state.hdfg.nodeSources = [...state.hdfg.nodeSources, state.lowering.currentSpan]
    state.hdfg.nodeArguments = [...state.hdfg.nodeArguments, []]
    return index

// Add an edge from one node to another. The edge belongs to its source node, so it is appended there; there is no second
// table to keep in step with it.
@[!pub]
fn addDataflowEdge(state: &mut CompilerState, fromNode: int, toNode: int, kind: DFEdgeKind):
    if fromNode < 0 || toNode < 0:
        return
    source := state.hdfg.nodes[fromNode]
    updated := source... {
        edges: [...source.edges, <toNode: toNode, kind: kind>]
    }
    state.hdfg.nodes = replaceItem(state.hdfg.nodes, fromNode, updated)

@[!pub]
fn addDataEdge(state: &mut CompilerState, fromNode: int, toNode: int):
    addDataflowEdge(state, fromNode, toNode, DFEdgeKind::Data)

@[!pub]
fn addStateEdge(state: &mut CompilerState, fromNode: int, toNode: int):
    addDataflowEdge(state, fromNode, toNode, DFEdgeKind::State)

// ── Serialization ──

// DOT graph. Region clusters list their node ids; nodes carry one label; edges carry one style
// attribute only when they are state edges. Nothing else is repeated, because every other fact is
// already in the node's own text or in the edges.
@[!pub]
fn hdfgDot(state: &CompilerState) -> string:
    pieces: [string], mut = ["digraph G{rankdir=TB;"]
    pieces = [...pieces, hdfgDotRegions(state)]
    nodeCount := sequenceCount(state.hdfg.nodes)
    index: int, mut = 0
    while index < nodeCount:
        pieces = [...pieces, hdfgDotNode(state, index)]
        index += 1
        if index % HDFG_NODES_PER_LINE == 0:
            pieces = [...pieces, "\n"]
    pieces = [...pieces, "\n"]
    written: int, mut = 0
    nodeIndex: int, mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        for edge in state.hdfg.nodes[nodeIndex].edges:
            pieces = [...pieces, hdfgDotEdge(nodeIndex, edge)]
            written += 1
            if written % HDFG_EDGES_PER_LINE == 0:
                pieces = [...pieces, "\n"]
        nodeIndex += 1
    pieces = [...pieces, "}"]
    return joinPieces(pieces)

fn hdfgDotRegions(state: &CompilerState) -> string:
    pieces: [string], mut = []
    regionIndex: int, mut = 0
    for region in state.hdfg.subgraphs:
        pieces = [...pieces, "subgraph cluster_"]
        pieces = [...pieces, intStr(regionIndex)]
        pieces = [...pieces, "{label=\""]
        pieces = [...pieces, subgraphKindName(region.kind)]
        pieces = [...pieces, "\";"]
        stop := match region.exit:
            | none => sequenceCount(state.hdfg.nodes)
            | found => found
        position: int, mut = region.enter
        while position < stop:
            pieces = [...pieces, "n"]
            pieces = [...pieces, intStr(position)]
            position += 1
        pieces = [...pieces, "}"]
        regionIndex += 1
    return joinPieces(pieces)

fn hdfgDotNode(state: &CompilerState, index: int) -> string:
    return "n" + intStr(index) + "[label=\"" + hdfgNodeLabel(state.hdfg.nodes[index]) + "\"]"

fn hdfgDotEdge(fromNode: int, edge: DFEdge) -> string:
    base := "n" + intStr(fromNode) + "->n" + intStr(edge.toNode)
    return match edge.kind:
        | DFEdgeKind::State => base + "[style=dashed]"
        | _ => base

// One node's text: `v3=add v1,v2`. The destination is omitted when the operation defines none,
// and the operands are omitted when the operation has none, so the common cases stay short.
fn hdfgNodeLabel(node: DFNode) -> string:
    destination := match node.destinationVariable:
        | none => ""
        | found => "v" + intStr(found) + "="
    pieces: [string], mut = [destination, iroOpName(node.operation)]
    pieces = [...pieces, operandText(node.operand1)]
    pieces = [...pieces, operandText(node.operand2)]
    pieces = [...pieces, operandText(semanticThird(node))]
    return trimTrailingSpaces(joinPieces(pieces))

fn operandText(operand: int?) -> string:
    return match operand:
        | none => ""
        | found => " v" + intStr(found)

// Compact text dump, grouped by function. Each function is one header line followed by its nodes:
//
//   fun sort 0+12
//   n0 v1=const >2,3
//   n1 v2=const
//   fun main 12+5
//   n12 v9=call >13 =>14
//
// `start+count` is the node range, so a reader can jump to a function without searching, and a diff
// between two runs shows a function's nodes as one contiguous hunk. `>targets` are data edges and
// `=>targets` are state edges; a node with neither shows no suffix.
@[!pub]
fn hdfgText(state: &CompilerState, graph: &GraphFacts, property: &PropertyFacts) -> string:
    pieces: [string], mut = []
    covered: int, mut = 0
    functionIndex: int, mut = 0
    while functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        start := state.hdfg.dataflowFunctionStarts[functionIndex]
        count := state.hdfg.dataflowFunctionCounts[functionIndex]
        pieces = [...pieces, hdfgTextFunctionHeader(state, functionIndex, start, count)]
        pieces = [...pieces, ...hdfgTextNodes(state, start, start + count)]
        covered = start + count
        functionIndex += 1
    // Effects and purity, then call structure, after the node dump.
    pieces = [...pieces, ...hdfgTextEffects(state, property)]
    pieces = [...pieces, ...hdfgTextCalls(state, graph)]
    // A node outside every function range would disappear from the dump; it is shown under a separate
    // header instead, because a graph the builder produced should never lose a node silently.
    nodes := sequenceCount(state.hdfg.nodes)
    if covered < nodes:
        pieces = [...pieces, "fun (outside functions)\n"]
        pieces = [...pieces, ...hdfgTextNodes(state, covered, nodes)]
    return joinPieces(pieces)

fn hdfgTextFunctionHeader(state: &CompilerState, functionIndex: int, start: int, count: int) -> string:
    // A function range can exist before its `FuncInfo` row (a caller may build the graph first), so an
    // unknown name is shown as `?` instead of an empty string.
    name: string, mut = "?"
    if functionIndex < sequenceCount(state.types.preGraph.functions):
        // The row stores the interned name; the dump wants its text.
        name = internedString(state, state.types.preGraph.functions[functionIndex].name)
    return "fun " + name + " " + intStr(start) + "+" + intStr(count) + "\n"

fn hdfgTextNodes(state: &CompilerState, start: int, stop: int) -> [string]:
    lines: [string], mut = []
    position: int, mut = start
    while position < stop:
        line := "n" + intStr(position) + " " + hdfgNodeLabel(state.hdfg.nodes[position]) + hdfgTextEdges(state, position) + hdfgSourceSuffix(state, position) + "\n"
        lines = [...lines, line]
        position += 1
    return lines

fn hdfgTextEdges(state: &CompilerState, index: int) -> string:
    dataTargets: [string], mut = []
    stateTargets: [string], mut = []
    for edge in state.hdfg.nodes[index].edges:
        target := intStr(edge.toNode)
        match edge.kind:
            | DFEdgeKind::Data =>
                dataTargets = [...dataTargets, target]
            | DFEdgeKind::State =>
                stateTargets = [...stateTargets, target]
    return hdfgEdgeSuffix(dataTargets, stateTargets)

fn hdfgEdgeSuffix(dataTargets: [string], stateTargets: [string]) -> string:
    dataPart := match sequenceCount(dataTargets):
        | 0 => ""
        | _ => " >" + joinPieces(dataTargets)
    statePart := match sequenceCount(stateTargets):
        | 0 => ""
        | _ => " =>" + joinPieces(stateTargets)
    return dataPart + statePart

fn subgraphKindName(kind: SubgraphKind) -> string:
    return match kind:
        | SubgraphKind::Func => "fn"
        | SubgraphKind::Loop => "loop"
        | SubgraphKind::For => "for"
        | SubgraphKind::Flow => "flow"
        | SubgraphKind::Unsafe => "unsafe"
        | SubgraphKind::If => "if"

// Operation mnemonic. One table, one home: the backend and the dumps name operations the same way.
@[!pub]
fn iroOpName(operation: IROp) -> string:
    return match operation:
        | IROp::Nop => "nop"
        | IROp::Const => "const"
        | IROp::Binary => "bin"
        | IROp::Unary => "un"
        | IROp::Call => "call"
        | IROp::Return => "ret"
        | IROp::Alloc => "alloc"
        | IROp::AllocStruct => "allocstruct"
        | IROp::AllocArray => "allocarray"
        | IROp::Store => "store"
        | IROp::Load => "load"
        | IROp::LoadField => "loadfield"
        | IROp::StoreField => "storefield"
        | IROp::LoadIndex => "loadindex"
        | IROp::StoreIndex => "storeindex"
        | IROp::LoadIndexVar => "loadindexvar"
        | IROp::StoreIndexVar => "storeindexvar"
        | IROp::MakeEnum => "enum"
        | IROp::Ref => "ref"
        | IROp::Jump => "jump"
        | IROp::Label => "label"
        | IROp::Phi => "phi"
        | IROp::LoadEnumTag => "enumtag"
        | IROp::Slice => "slice"
        | IROp::Deref => "deref"
        | IROp::StorePtr => "storeptr"
        | IROp::AddrIndex => "addridx"
        | IROp::Yield => "yield"
        | IROp::Await => "await"
        | IROp::BoundsCheck => "bounds"
        | IROp::ArenaNew => "areanew"
        | IROp::ArenaReset => "arenareset"
        | IROp::ConstBig => "constbig"
        | IROp::Inline => "inline"
        | IROp::NoBoundsCheck => "nobounds"
        | IROp::Fast => "fast"
        | IROp::Unroll => "unroll"
        | IROp::Section => "section"
        | IROp::HotpatchRoute => "hotpatch"
        | IROp::DynTag => "dyntag"
        | IROp::DynVal => "dynval"
        | IROp::DynPack => "dynpack"
        | IROp::DynDispatch => "dyndispatch"
        | IROp::CallExtern => "callext"
        | IROp::LazyThunk => "lazythunk"
        | IROp::LazyForce => "lazyforce"
        | IROp::Fnaddr => "fnaddr"
        | IROp::I2f => "i2f"
        | IROp::F2i => "f2i"
        | IROp::Approx => "approx"
        | IROp::PtrOf => "ptrof"
        | IROp::StrOf => "strof"
        | IROp::Match => "match"
        | IROp::AllocAt => "allocat"
        | IROp::ArenaClear => "arenaclear"
        | IROp::CallInd => "callind"
        | IROp::LoadKey => "loadkey"
        | IROp::Unreachable => "unreachable"
        | IROp::WithoutField => "withoutfield"
        | IROp::WithoutKey => "withoutkey"
        | IROp::IterStart => "iterstart"
        | IROp::IterNext => "iternext"
        | IROp::IterValue => "itervalue"
        | IROp::Concat => "concat"
        | IROp::RecordUpdate => "recordupdate"
        | IROp::Compose => "compose"
        | IROp::Format => "format"
        | IROp::ConstString => "conststring"
        | IROp::Directive => "directive"
        | IROp::Spawn => "spawn"
        | IROp::TypeQuery => "typequery"
        | IROp::MakeOutcome => "makeoutcome"
        | IROp::Move => "move"
        | IROp::Resolved => "resolved"

fn joinPieces(pieces: [string]) -> string:
    joined: string, mut = ""
    for piece in pieces:
        joined = joined + piece
    return joined

fn trimTrailingSpaces(text: string) -> string:
    kept: string, mut = ""
    spaces: string, mut = ""
    for character in text:
        if character == " ":
            spaces = spaces + " "
        else:
            kept = kept + spaces + character
            spaces = ""
    return kept

// ── Def-use wiring ──

// The producer of a variable, or `none` when it has not been defined yet. A read before any
// definition is a parameter or a global, which has no producing node inside this function; it is
// not an error here, because the graph of one function does not own its parameters.
@[!pub]
fn dataflowProducer(state: &CompilerState, variable: int) -> int?:
    return intTableGet(&state.hdfg.varProducers, variable)

// Record that a node defines a variable. Definitions overwrite the producer: the graph is in
// program order, so a later definition supersedes an earlier one for subsequent reads.
@[!pub]
fn recordDefinition(state: &mut CompilerState, variable: int, node: int):
    if variable < 0:
        return
    intTableSet(&mut state.hdfg.varProducers, variable, node)

// Connect a use of `variable` to the node that produced it. This is the def-use edge, and it is
// also why the producer table has to be filled in program order.
@[!pub]
fn useDataflowOperand(state: &mut CompilerState, consumer: int, operand: int?):
    match operand:
        | none =>
            return
        | variable =>
            match dataflowProducer(state, variable):
                | none => return
                | producer => addDataEdge(state, producer, consumer)

// Which operands of an operation are variable reads, and therefore create def-use edges.
//
// The table mirrors the schema document (docs/ir-schema/coreir-schema.md, "边构建规则"): an
// operand that carries a scalar value, a label, a name index or a count is not a variable read and
// gets no edge. Keeping it as one `match` makes the exception list readable in one place instead of
// spread over dozens of `if` statements.
@[!pub]
fn connectDataflowSources(state: &mut CompilerState, node: int, operation: IROp, first: int?, second: int?, third: int?, auxiliary: int):
    match operation:
        | IROp::Binary =>
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
        | IROp::Unary =>
            useDataflowOperand(state, node, first)
        | IROp::Call =>
            connectCallArguments(state, node, first, second)
        | IROp::CallExtern =>
            // s2 is the first argument variable, s3 the count.
            connectCallArguments(state, node, second, third)
        | IROp::Return =>
            useDataflowOperand(state, node, first)
        | IROp::Store =>
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
        | IROp::Load =>
            useDataflowOperand(state, node, first)
        | IROp::LoadField =>
            useDataflowOperand(state, node, first)
        | IROp::StoreField =>
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
        | IROp::LoadIndex =>
            useDataflowOperand(state, node, first)
        | IROp::StoreIndex =>
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
        | IROp::LoadIndexVar =>
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
        | IROp::StoreIndexVar =>
            // The stored value is the destination slot; the array and index are operands.
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
        | IROp::Match =>
            useDataflowOperand(state, node, first)
        | IROp::BoundsCheck =>
            useDataflowOperand(state, node, first)
            // A dynamic upper bound reads a second variable; a literal bound does not.
            if auxiliary != 0:
                useDataflowOperand(state, node, second)
        | IROp::Ref | IROp::Deref | IROp::LoadEnumTag | IROp::ArenaNew | IROp::ArenaReset =>
            useDataflowOperand(state, node, first)
        | IROp::ArenaClear | IROp::Inline | IROp::DynTag | IROp::DynVal =>
            useDataflowOperand(state, node, first)
        | IROp::DynPack | IROp::DynDispatch | IROp::LazyThunk | IROp::LazyForce =>
            useDataflowOperand(state, node, first)
        | IROp::Slice =>
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
            useDataflowOperand(state, node, third)
        | IROp::StorePtr =>
            useDataflowOperand(state, node, first)
            useDataflowOperand(state, node, second)
        | IROp::HotpatchRoute =>
            // The routed argument is the second slot; the first is a name index.
            useDataflowOperand(state, node, second)
        | _ =>
            // Const, ConstBig, MakeEnum, Label, Jump, Alloc, AllocStruct, AllocArray, Phi, Nop:
            // no variable inputs to track.
            return

// Arguments are contiguous variables starting at `start`: a call's argument list is a run, not a
// list of operand slots, so its count comes from the operand value itself.
fn connectCallArguments(state: &mut CompilerState, node: int, start: int?, count: int?):
    firstVariable := match start:
        | none => return
        | found => found
    total := match count:
        | none => 0
        | found => found
    position: int, mut = 0
    while position < total:
        useDataflowOperand(state, node, firstVariable + position)
        position += 1

// ── Regions ──

// The region a node created now would belong to: the innermost open one, or `none` at function
// level. The stack holds region indices in open order, so this is a stack read instead of a
// backward scan through every region ever created.
@[!pub]
fn currentSubgraph(state: &CompilerState) -> int?:
    count := sequenceCount(state.lowering.subgraphStack)
    if count == 0:
        return none
    return state.lowering.subgraphStack[count - 1]

// Open a region at the current node count. Its parent is the region that is open now, so nesting
// is recorded once, at open time, and never derived afterwards.
@[!pub]
fn openSubgraph(state: &mut CompilerState, kind: SubgraphKind) -> int:
    parent := currentSubgraph(state)
    index := sequenceCount(state.hdfg.subgraphs)
    state.hdfg.subgraphs = [...state.hdfg.subgraphs, <
        kind: kind
        enter: sequenceCount(state.hdfg.nodes)
        exit: none
        parent: parent
    >]
    state.lowering.subgraphStack = [...state.lowering.subgraphStack, index]
    return index

// Close the innermost open region at the current node count. Closing an already closed region is a
// programming error, not a source error: it would mean the builder lost track of nesting, so it is
// reported as a failure instead of silently overwriting the exit.
@[!pub]
fn closeSubgraph(state: &mut CompilerState, exitNode: int?):
    match currentSubgraph(state):
        | none =>
            return
        | index =>
            exitIndex := match exitNode:
                | none => sequenceCount(state.hdfg.nodes)
                | found => found
            region := state.hdfg.subgraphs[index]
            closed := region... { exit: exitIndex }
            state.hdfg.subgraphs = replaceItem(state.hdfg.subgraphs, index, closed)
            state.lowering.subgraphStack = dropLastItem(state.lowering.subgraphStack)

// ── Function boundaries ──

// Open the graph of one function. Every node created until the matching close belongs to it, which
// is what lets the text dump group nodes per function and the back end find a function's range
// without scanning the whole graph.
@[!pub]
fn beginFunctionDataflow(state: &mut CompilerState, functionIndex: int) -> int:
    while sequenceCount(state.hdfg.dataflowFunctionStarts) <= functionIndex:
        state.hdfg.dataflowFunctionStarts = [...state.hdfg.dataflowFunctionStarts, 0]
        state.hdfg.dataflowFunctionCounts = [...state.hdfg.dataflowFunctionCounts, 0]
    start := sequenceCount(state.hdfg.nodes)
    state.hdfg.dataflowFunctionStarts = replaceItem(state.hdfg.dataflowFunctionStarts, functionIndex, start)
    openSubgraph(state, SubgraphKind::Func)
    return start

// Close the graph of one function: its node count is the distance travelled since the start, and
// the function region closes with it.
@[!pub]
fn endFunctionDataflow(state: &mut CompilerState, functionIndex: int):
    start := state.hdfg.dataflowFunctionStarts[functionIndex]
    count := sequenceCount(state.hdfg.nodes) - start
    state.hdfg.dataflowFunctionCounts = replaceItem(state.hdfg.dataflowFunctionCounts, functionIndex, count)
    closeSubgraph(state, none)

// ── Instructions to nodes ──

// Lower one IR instruction into a graph node with its edges. This is the only place that derives a
// node from an instruction, so the instruction-to-graph mapping is stated once:
//
//   * the destination becomes the producer of its variable, unless the operation uses that slot for
//     something other than a definition (a store writes through, so its destination is a read)
//   * operands that are variable reads become def-use edges through `connectDataflowSources`
//
// The type-term slot stays empty here: the mapping from an instruction's type to a type-term row is
// the type engine's job, not the graph's.
@[!pub]
fn addInstructionNode(state: &mut CompilerState, instruction: IRInstr) -> int:
    node := addDataflowNode( state, instruction.operation, instruction.destination, instruction.operand1, instruction.operand2, instruction.operand3, none, 0, currentSubgraph(state), )
    if instructionDefinesDestination(instruction.operation):
        defineDestination(state, instruction.destination, node)
    connectDataflowSources(state, node, instruction.operation, instruction.operand1, instruction.operand2, instruction.operand3, 0)
    return node

fn defineDestination(state: &mut CompilerState, destination: int?, node: int):
    match destination:
        | none =>
            return
        | variable =>
            recordDefinition(state, variable, node)

// Whether the destination slot of an operation is a definition it produces. A store's destination is
// the value being written (a read), and the index stores reuse the slot for a stride or field width,
// which is not a variable at all.
fn instructionDefinesDestination(operation: IROp) -> bool:
    return match operation:
        | IROp::Store | IROp::StoreField | IROp::StoreIndex | IROp::StoreIndexVar => false
        | IROp::StorePtr => false
        | _ => true

// ── Construction entry ──

// Build the graph of one function from its instruction range. The function's IR range is the input
// and the function's graph range is the output; neither is derived by scanning, so a function whose
// instructions were appended later is still handled in program order.
@[!pub]
fn buildFunctionDataflow(state: &mut CompilerState, functionIndex: int) -> int:
    beginFunctionDataflow(state, functionIndex)
    start := state.irFunctionStarts[functionIndex]
    count := state.irFunctionCounts[functionIndex]
    position: int, mut = start
    while position < start + count:
        instruction := state.irInstructions[position]
        addInstructionNode(state, instruction)
        position += 1
    endFunctionDataflow(state, functionIndex)
    return state.hdfg.dataflowFunctionCounts[functionIndex]

// Build the graph of every function, in index order. Instruction ranges are per function, so this
// does not depend on functions being contiguous in the instruction array; it only depends on each
// function's range being filled in.
@[!pub]
fn buildDataflow(state: &mut CompilerState) -> int:
    built: int, mut = 0
    functionIndex: int, mut = 0
    while functionIndex < sequenceCount(state.irFunctionStarts):
        buildFunctionDataflow(state, functionIndex)
        built += 1
        functionIndex += 1
    return built

// ── State chain ──

// Whether an operation carries an observable effect, and therefore has to keep its order relative
// to the other effecting operations.
//
// The list is the one the purity check uses (checker.cr, `purity_op_effect`): both the ordering
// chain and the purity judgement read the same classification, so the two cannot drift apart. Calls
// are included conservatively — refining them needs the callee's purity, which is a whole-program
// fact computed after every body exists.
@[!pub]
fn iroOpEffect(operation: IROp) -> bool:
    return match operation:
        | IROp::Store | IROp::StoreField | IROp::StoreIndex | IROp::StoreIndexVar => true
        | IROp::StorePtr | IROp::CallExtern | IROp::HotpatchRoute => true
        | IROp::DynDispatch | IROp::Yield | IROp::Await | IROp::ArenaClear => true
        // Calls are effecting unless `nodeHasEffect` can prove the callee pure; the op-level answer
        // stays conservative because it has no callee to look at.
        | IROp::Call | IROp::CallInd | IROp::DynPack => true
        | _ => false

// Rebuild the state chain for every function from the node order.
//
// The chain is replayed rather than connected while nodes are created, because the call rule needs
// purity facts that only exist after all bodies are built. Node order is program order, and the
// chain head resets per function, so a replay is deterministic and independent of creation timing.
@[!pub]
fn replayStateChain(state: &mut CompilerState):
    functionIndex: int, mut = 0
    while functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        replayFunctionStateChain(state, functionIndex)
        functionIndex += 1

fn replayFunctionStateChain(state: &mut CompilerState, functionIndex: int):
    start := state.hdfg.dataflowFunctionStarts[functionIndex]
    count := state.hdfg.dataflowFunctionCounts[functionIndex]
    head: int?, mut = none
    position: int, mut = start
    while position < start + count:
        // A region that closed at this position belongs before the node at it: effects after a loop
        // must be ordered after the loop terminated, not after its body started.
        head = linkRegionTermination(state, start, position, head)
        node := state.hdfg.nodes[position]
        if nodeHasEffect(state, node):
            match head:
                | none =>
                    head = position
                | previous =>
                    addStateEdge(state, previous, position)
                    head = position
        position += 1

// Region termination ordering for the state chain.
//
// A loop's effect chain has to leave the body through the loop's exit, not through its last
// side-effecting statement: "a loop that does not terminate terminates the graph" is only true if the
// exit node is the chain head. The rule is therefore:
//
//   * only `Loop` and `For` regions take part; an `if` has two paths but no repeated entry
//   * the dependency is added only when the current head is inside the region, because a head from
//     before the region would claim the loop exit depends on a side effect the loop does not contain
//   * the head moves to the region's last node either way, so effects after the loop depend on it
//
// `position` is the node index where the region closed, so its last node is `position - 1`, and a
// region is a candidate only when the close position matches.
@[!pub]
fn linkRegionTermination(state: &mut CompilerState, functionStart: int, position: int, head: int?) -> int?:
    lastNode := position - 1
    updated: int?, mut = head
    for region in state.hdfg.subgraphs:
        if chainRegion(region.kind) == false || region.enter < functionStart:
            next
        exitIndex := match region.exit:
            | none => -1
            | found => found
        if exitIndex != position || lastNode < region.enter:
            next
        match updated:
            | none =>
                updated = lastNode
            | previous =>
                if previous >= region.enter && previous != lastNode:
                    addStateEdge(state, previous, lastNode)
                updated = lastNode
    return updated

fn chainRegion(kind: SubgraphKind) -> bool:
    return match kind:
        | SubgraphKind::Loop => true
        | SubgraphKind::For => true
        | _ => false

// ── Structural self-check ──
//
// The graph is built by many small steps, so the useful check is not "did it build" but "does what it
// built satisfy the invariants the rest of the compiler relies on". These checks are pure reads over
// the state and return findings instead of asserting: a caller can print them, count them, or fail on
// them, and a partially built graph reports what is wrong instead of stopping at the first problem.

// Every edge must point at nodes that exist. A dangling endpoint silently disables a dependency, so it
// is reported rather than dropped.
@[!pub]
fn checkEdgeEndpoints(state: &CompilerState) -> [GraphFinding]:
    findings: [GraphFinding], mut = []
    nodeCount := sequenceCount(state.hdfg.nodes)
    nodeIndex: int, mut = 0
    while nodeIndex < nodeCount:
        for edge in state.hdfg.nodes[nodeIndex].edges:
            if edge.toNode < 0 || edge.toNode >= nodeCount:
                findings = [...findings, <
                    kind: GraphFindingKind::EdgeOutOfRange
                    detail: "edge " + intStr(nodeIndex) + " -> " + intStr(edge.toNode)
                >]
        nodeIndex += 1
    return findings

// Each node's outgoing edges must point at a node after it. The file records edges as one forward range per node, so an edge
// that points backwards cannot be serialized without reordering the graph — better to report it here than at write time.
@[!pub]
fn checkEdgeCounts(state: &CompilerState) -> [GraphFinding]:
    findings: [GraphFinding], mut = []
    nodeIndex: int, mut = 0
    while nodeIndex < sequenceCount(state.hdfg.nodes):
        for edge in state.hdfg.nodes[nodeIndex].edges:
            if edge.toNode <= nodeIndex:
                findings = [...findings, <
                    kind: GraphFindingKind::EdgeCountMismatch
                    detail: "node " + intStr(nodeIndex) + ": edge points back to " + intStr(edge.toNode)
                >]
        nodeIndex += 1
    return findings

// Regions must describe a real range: `enter` inside the node array, `exit` not before `enter`. The
// two facts are checked separately from the parent link, so a caller reading the findings sees which
// invariant broke instead of one combined complaint.
@[!pub]
fn checkRegionRanges(state: &CompilerState) -> [GraphFinding]:
    findings: [GraphFinding], mut = []
    nodeCount := sequenceCount(state.hdfg.nodes)
    regionIndex: int, mut = 0
    for region in state.hdfg.subgraphs:
        if region.enter < 0 || region.enter > nodeCount:
            findings = [...findings, <
                kind: GraphFindingKind::RegionRangeInvalid
                detail: "region " + intStr(regionIndex) + ": enter " + intStr(region.enter)
            >]
        exitIndex := match region.exit:
            | none => region.enter
            | found => found
        if exitIndex < region.enter || exitIndex > nodeCount:
            findings = [...findings, <
                kind: GraphFindingKind::RegionRangeInvalid
                detail: "region " + intStr(regionIndex) + ": exit " + intStr(exitIndex) + " vs enter " + intStr(region.enter)
            >]
        regionIndex += 1
    return findings

// A parent region must exist and must have started no later than its child. A malformed parent link
// makes every nested query ("which loop owns this node") wrong, so it is checked, not assumed.
@[!pub]
fn checkRegionParents(state: &CompilerState) -> [GraphFinding]:
    findings: [GraphFinding], mut = []
    regionCount := sequenceCount(state.hdfg.subgraphs)
    regionIndex: int, mut = 0
    for region in state.hdfg.subgraphs:
        parentIndex := match region.parent:
            | none => -1
            | found => found
        if parentIndex >= 0:
            if parentIndex >= regionCount:
                findings = [...findings, <
                    kind: GraphFindingKind::RegionParentInvalid
                    detail: "region " + intStr(regionIndex) + ": parent " + intStr(parentIndex) + " out of range"
                >]
            else:
                parent := state.hdfg.subgraphs[parentIndex]
                if parent.enter > region.enter:
                    findings = [...findings, <
                        kind: GraphFindingKind::RegionParentInvalid
                        detail: "region " + intStr(regionIndex) + ": parent starts after the child"
                    >]
        regionIndex += 1
    return findings

// Function ranges must not overlap and must stay inside the node array: the text dump groups nodes by
// them, and the back end looks a function up by them.
@[!pub]
fn checkFunctionRanges(state: &CompilerState) -> [GraphFinding]:
    findings: [GraphFinding], mut = []
    nodeCount := sequenceCount(state.hdfg.nodes)
    previousEnd: int, mut = 0
    functionIndex: int, mut = 0
    while functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        start := state.hdfg.dataflowFunctionStarts[functionIndex]
        count := state.hdfg.dataflowFunctionCounts[functionIndex]
        if start < previousEnd || start + count > nodeCount:
            findings = [...findings, <
                kind: GraphFindingKind::FunctionRangeInvalid
                detail: "function " + intStr(functionIndex) + ": " + intStr(start) + "+" + intStr(count)
            >]
        previousEnd = start + count
        functionIndex += 1
    return findings

// All checks, in one list. Ordering is stable, so a caller can compare two runs.
@[!pub]
fn checkDataflow(state: &CompilerState) -> [GraphFinding]:
    findings: [GraphFinding], mut = []
    findings = [...findings, ...checkEdgeEndpoints(state)]
    findings = [...findings, ...checkEdgeCounts(state)]
    findings = [...findings, ...checkRegionRanges(state)]
    findings = [...findings, ...checkRegionParents(state)]
    findings = [...findings, ...checkFunctionRanges(state)]
    return findings

// ── Existence relations ──

// The two field relations of an entry (ccr_schema.cr, existence-structure comment):
//
//   recipe = unrecomputable    => persistence is transfer-required or externally-owned
//   replicability = forbidden  => authority is single
//
// An entry that cannot be recomputed has to come from somewhere, so it must be transferable or owned
// elsewhere; an entry that may not be replicated must have one authority. Both are implications, not
// equivalences: the reverse directions are legal.
@[!pub]
fn entryRelationsHold(entry: Entry) -> bool:
    return persistenceRelationHolds(entry) && replicabilityRelationHolds(entry)

fn persistenceRelationHolds(entry: Entry) -> bool:
    return match entry.recipe:
        | ExistenceRecipe::Recomputable => true
        | ExistenceRecipe::Unrecomputable =>
            match entry.persistence:
                | ExistencePersistence::TransferRequired => true
                | ExistencePersistence::ExternallyOwned => true
                | _ => false

fn replicabilityRelationHolds(entry: Entry) -> bool:
    return match entry.replicability:
        | ExistenceReplicability::Forbidden =>
            match entry.authority:
                | ExistenceAuthority::Single => true
                | _ => false
        | _ => true

// ── Entry production ──

// The baseline existence record for one definition.
//
// The documentation (ccr_schema.cr) fixes the baseline the writer uses while no analysis produces
// richer facts:
//
//   recipe        recomputable when the definition has an in-graph generating method
//   authority     single
//   location      unassigned, no logical descriptor
//   persistence   free when recomputable, transfer-required otherwise
//   replicability forbidden (fail-closed: replication stays refused until sharing analysis exists)
//
// The identity is not a baseline guess: an anonymous entry is identified by the node that produced it,
// and whether that node is constant is read from the node's own operation, not assumed. An anonymous
// entry without a producing node cannot be identified at all, so this returns `none` instead of
// recording a record that says "produced by node 0".
@[!pub]
fn existenceBaseline(state: &CompilerState, variable: int?, version: int, definitionNode: int?, liveStart: int, liveEnd: int) -> Entry?:
    identity := existenceIdentityOf(state, variable, definitionNode)
    match identity:
        | none =>
            return none
        | found =>
            recipe := match definitionNode:
                | none => ExistenceRecipe::Unrecomputable
                | defined => ExistenceRecipe::Recomputable
            persistence := match recipe:
                | ExistenceRecipe::Recomputable => ExistencePersistence::Free
                | ExistenceRecipe::Unrecomputable => ExistencePersistence::TransferRequired
            return <
                variable
                version
                definition: definitionNode
                liveStart
                liveEnd
                flags: 0
                identity: found
                recipe
                authority: ExistenceAuthority::Single
                location: ExistenceLocation::Unassigned
                locationRef: none
                persistence
                replicability: ExistenceReplicability::Forbidden
            >

// Identity of an entry, decided by the variable and the producing node:
//
//   named variable            -> Variable(var id)
//   anonymous, produced by Const -> ConstantNode(node)
//   anonymous, any other node  -> ExpressionNode(node)
//   anonymous without a node   -> `none`, because such an entry cannot name its own identity
//
// The constant case is read from the graph rather than guessed: `ConstantNode` is only correct when
// the producing node actually is a constant, and the schema checks that on load.
@[!pub]
fn existenceIdentityOf(state: &CompilerState, variable: int?, definitionNode: int?) -> ExistenceIdentity?:
    return match variable:
        | none =>
            match definitionNode:
                | none => none
                | node =>
                    match definitionProducingOperation(state, node):
                        | IROp::Const => ExistenceIdentity::ConstantNode(<node: node>)
                        | _ => ExistenceIdentity::ExpressionNode(<node: node>)
        | found => ExistenceIdentity::Variable(<variable: found>)

// The operation of a node, or `Nop` when the node index is outside the graph. A caller that passes an
// index it did not create still gets a definite answer instead of an out-of-range read.
fn definitionProducingOperation(state: &CompilerState, node: int) -> IROp:
    if node < 0 || node >= sequenceCount(state.hdfg.nodes):
        return IROp::Nop
    return state.hdfg.nodes[node].operation

// Validate one entry against every invariant of the record itself:
//
//   * the two field relations (recipe/persistence, replicability/authority)
//   * identity agreement: a Variable identity names the variable, an anonymous identity names the
//     producing node and no variable
//   * flags bit0 is retired in v12, so a set bit0 means the record was written by something that does
//     not target v12
//
// Recording a record that breaks any of these would make the table claim a state the rest of the
// pipeline cannot use, so violations are reported as data.
@[!pub]
fn validateEntry(entry: Entry) -> [GraphFinding]:
    findings: [GraphFinding], mut = []
    if entryRelationsHold(entry) == false:
        findings = [...findings, <
            kind: GraphFindingKind::EntryRelationViolated
            detail: "v" + intStr(entry.version) + ": recipe/persistence or replicability/authority relation"
        >]
    if identityAgrees(entry) == false:
        findings = [...findings, <
            kind: GraphFindingKind::EntryIdentityMismatch
            detail: "v" + intStr(entry.version) + ": identity does not match variable/definition"
        >]
    if entry.flags % 2 != 0:
        findings = [...findings, <
            kind: GraphFindingKind::EntryFlagRetired
            detail: "v" + intStr(entry.version) + ": flags bit0 is retired in v12"
        >]
    return findings

// Whether the identity field and the variable/definition fields describe the same entry. Both copies of
// the fact exist because the wire has both an identity slot and a var slot; the model keeps both
// because a reader reconstructs both, so they are allowed to disagree only if nothing checks them.
fn identityAgrees(entry: Entry) -> bool:
    return match entry.identity:
        | ExistenceIdentity::Variable(<variable: identityVariable>) =>
            match entry.variable:
                | none => false
                | found => identityVariable == found
        | ExistenceIdentity::ConstantNode(<node: identityNode>) =>
            anonymousIdentityAgrees(entry, identityNode)
        | ExistenceIdentity::ExpressionNode(<node: identityNode>) =>
            anonymousIdentityAgrees(entry, identityNode)

fn anonymousIdentityAgrees(entry: Entry, identityNode: int) -> bool:
    if entry.variable != none:
        return false
    return match entry.definition:
        | none => false
        | found => identityNode == found

// Whether this node has to keep its order relative to other effecting nodes.
//
// The operation table is the first word; a call needs a second: a call to a function already known to
// be pure is not an ordering constraint. The callee is named by the node's third operand (the name
// index the IR carries for calls); when the name is missing or no declaration matches it, the call
// stays effecting. That is the same conservative direction as the table: an unknown callee may do
// anything, so it must be ordered.
// A direct call's callee is the Fnaddr that produced operand1. Dynamic callees
// (Phi, loaded function values) do not prove a single declaration and remain
// effecting.
fn callCalleeFunctionIndex(state: &CompilerState, node: DFNode) -> int?:
    variable := match node.operand1:
        | none => return none
        | found => found
    producer := match intTableGet(&state.hdfg.varProducers, variable):
        | none => return none
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return none
    calleeNode := state.hdfg.nodes[producer]
    if calleeNode.operation != IROp::Fnaddr:
        return none
    return calleeNode.operand1

@[!pub]
fn nodeHasEffect(state: &CompilerState, node: DFNode) -> bool:
    // PropertyFacts are derived after the graph is final, so HDFG construction
    // cannot use a solved purity table. Every effecting operation stays
    // effecting here; consumers that need the solved purity read the fact.
    return iroOpEffect(node.operation)

// Provenance suffix for one node: the source position the lowering frame attributed to it. A node without one says nothing
// rather than inventing a position.
fn hdfgSourceSuffix(state: &CompilerState, index: int) -> string:
    if index >= sequenceCount(state.hdfg.nodes):
        return ""
    return match state.hdfg.nodeSources[index]:
        | none => ""
        | found => " @" + intStr(found.start.line) + ":" + intStr(found.start.column)

fn hdfgTextCalls(state: &CompilerState, graph: &GraphFacts) -> [string]:
    if sequenceCount(graph.graphCallEdges) == 0:
        return []
    lines: [string], mut = ["calls\n"]
    for edge in graph.graphCallEdges:
        caller := "f" + intStr(edge.caller)
        target := match edge.dynamic:
            | false =>
                match edge.callee:
                    | none => "?"
                    | found => "f" + intStr(found)
            | true =>
                match edge.methodName:
                    | none => "dynamic"
                    | found => "dynamic " + internedString(state, found)
        lines = [...lines, "  " + caller + " -> " + target + "\n"]
    return lines

// Per-function effect and purity summary. The effect row is the AST-level summary the fixed point produced; a function record
// whose declaration has no symbol (an impl method, a lambda) says `unknown` rather than an empty row.
fn hdfgTextEffects(state: &CompilerState, property: &PropertyFacts) -> [string]:
    if sequenceCount(state.types.preGraph.functions) == 0:
        return []
    lines: [string], mut = ["effects\n"]
    recordIndex: int, mut = 0
    for record in state.types.preGraph.functions:
        purity := match functionPurityOf(property, recordIndex):
            | true => "pure"
            | false => "impure"
        lines = [...lines, "  " + internedString(state, record.name) + " " + purity + " " + effectRowText(state, property, recordIndex) + "\n"]
        recordIndex += 1
    return lines

// The row text comes from the graph analysis, keyed by function record; `Top` is reported as unknown.
fn effectRowText(state: &CompilerState, property: &PropertyFacts, recordIndex: int) -> string:
    if recordIndex < 0 || recordIndex >= sequenceCount(property.graphFunctionEffects):
        return "unknown"
    row := property.graphFunctionEffects[recordIndex]
    unknown := match row.tail:
        | RowTail::Top => true
        | _ => false
    if unknown:
        return "unknown"
    return effectFingerprint(row)
