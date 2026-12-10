// === lower.cr ===
// Lowering the parsed program into the dataflow graph.
//
// The graph is the semantic carrier: a node per operation, an edge per dependency, and variables as the values that flow along
// them. This file is the first step of that projection — the shapes it supports are exactly the ones it can represent without
// inventing a convention, and everything else is reported instead of being lowered into something plausible.
//
// Conventions this file establishes (the rest of the pipeline reads the graph by them):
//
//   - every value-producing expression allocates one variable and one node whose `destinationVariable` is that variable;
//   - an operand is a variable id, so an edge always runs from the node that produced the variable to the node that consumes it;
//   - a function body's nodes are contiguous, which is what the function node range records;
//   - lowering order is evaluation order, so consecutive variables for call arguments mean the arguments really are adjacent.
//
// Optional values use the same shape as enum values: a `T?` is a tag plus one payload slot. Tag 0 is the `none` singleton, tag 1
// is the present value, and the present value lives in payload slot 0. That is what a conditional binding tests and unwraps.
//
// Enum values in this graph are `tag + payload slots`: the tag is compared with `LoadEnumTag`, and the payload is read with
// `LoadField(subject, position)`. A value payload (`V(x)`) occupies slot 0; a record payload (`V(<x: int>)`) occupies one slot
// per declared field, in declaration order. The two shapes therefore read the same way, which is what lets one pattern rule serve
// both.
//
// Nothing here allocates a node for a statement that produces no value. A `let` binds a name to the variable its value
// produced; it is not an operation.

import @std byteOps
import @std hashmap
import hdfg
import seq

// What a lowered function contributes to the graph: the span of nodes that belongs to it.
type LoweredFunction = <
    firstNode: int
    nodeCount: int
>

// One lowering run's output.
type Lowering = <
    functions: [LoweredFunction]
    diagnostics: [Diagnostic]
>

// Register every function record a unit declares, in declaration order. Registration is separate from lowering because a call may
// name a function declared in a later unit: all units register before any body is lowered.
@[!pub]
// Register every function a unit declares, in declaration order.
//
// Declaration order is the function-record order, and it is the order a call's
// static target index uses. The declarations are walked in place: collecting them
// into a `[AstNode]` first would append a large recursive enum to a sequence,
// which is the one thing this backend cannot do reliably.
@[!pub]
fn registerFunctionRecords(state: &mut CompilerState, declarations: [AstNode]) -> int:
    registered: int, mut = 0
    for declaration in declarations:
        match declaration:
            | AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: methods>) =>
                for method in methods:
                    registered += registerFunctionRecord(state, method)
            | _ =>
                registered += registerFunctionRecord(state, declaration)
    return registered

// One function record, its signature, and the symbol row the signature names.
fn registerFunctionRecord(state: &mut CompilerState, record: AstNode) -> int:
    return match record:
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            info: FuncInfo = <
                name: name
                parameterTypes: []
                returnType: TypeKind::Dyn
                declaration: record
                genericNames: []
                labels: labels
                builtin: labelsCarryBuiltin(state, labels)
                bodiless: body == none
                span: span
            >
            state.types.preGraph.functions = [...state.types.preGraph.functions, info]

            // The code is computed before the append, and the record is built with
            // the code already inside it: a local field assignment on a record that
            // is then appended does not survive.
            signature := signatureOfParameters(state, parameters, result)
            state.types.preGraph.signatureOfFunction = [...state.types.preGraph.signatureOfFunction, signature]
            signatureIndex := sequenceCount(state.types.preGraph.signatureOfFunction) - 1
            registered := state.types.preGraph.signatureOfFunction[signatureIndex]
            functionRow := functionTypeRow(state, registered.parameterTypes, registered.resultType)
            functionSymbol := findFunctionSymbol(state, name)
            found := match functionSymbol:
                | none => -1
                | value => value
            if found >= 0:
                state.types.preGraph.symbolType = replaceItem(state.types.preGraph.symbolType, found, functionRow)
            return 1
        | _ => return 0

// One lowered function's cursor: the span of nodes it contributed and the next
// free function index.
type LoweringCursor = <
    functions: [LoweredFunction]
    diagnostics: [Diagnostic]
    functionIndex: int
>

// Lower one function record. A non-function declaration contributes nothing, which
// is what lets the walk above feed every declaration straight in.
fn lowerFunctionRecord(state: &mut CompilerState, record: AstNode, cursor: LoweringCursor) -> LoweringCursor:
    return match record:
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            firstNode := sequenceCount(state.hdfg.nodes)
            opened := lowerFunction(state, cursor.functionIndex, parameters, receiver, body)
            functions: [LoweredFunction], mut = cursor.functions
            if opened.lowered:
                count := sequenceCount(state.hdfg.nodes) - firstNode
                functions = [...functions, <firstNode: firstNode, nodeCount: count>]
            // A bare `<...>` is not an expression here: the type names the record,
            // which is what lets the parser read it as a construction.
            built: LoweringCursor = <
                functions: functions
                diagnostics: [...cursor.diagnostics, ...opened.diagnostics]
                functionIndex: cursor.functionIndex + 1
            >
            built
        | _ => cursor

fn lowerDeclarations(state: &mut CompilerState, declarations: [AstNode], firstFunctionIndex: int) -> Lowering:
    diagnostics: [Diagnostic], mut = []
    // Top-level bindings lower before any body: a function body that names a global must find its variable already recorded.
    for declaration in declarations:
        match declaration:
            | AstNode::Let(<span: span, binding: binding, value: value, mutable: mutable, declaredType: declaredType, tags: tags>) =>
                diagnostics = [...diagnostics, ...lowerGlobalBinding(state, declaration)]
            | _ =>
                next
    cursor: LoweringCursor, mut = <functions: [], diagnostics: [], functionIndex: firstFunctionIndex>
    for declaration in declarations:
        match declaration:
            | AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: methods>) =>
                for method in methods:
                    cursor = lowerFunctionRecord(state, method, cursor)
            | _ =>
                cursor = lowerFunctionRecord(state, declaration, cursor)
    return <functions: cursor.functions, diagnostics: [...diagnostics, ...cursor.diagnostics]>

// One function: its body lowered between the function's begin and end, so the graph records the span that belongs to it.
fn lowerFunction(state: &mut CompilerState, functionIndex: int, parameters: [Parameter], receiver: Receiver?, body: AstNode?) -> <lowered: bool, diagnostics: [Diagnostic]>:
    match body:
        | none =>
            return <lowered: false, diagnostics: []>
        | present =>
            beginFunctionDataflow(state, functionIndex)
            outerFunction := state.lowering.currentFunction
            state.lowering.currentFunction = functionIndex
            environment: IntMap, mut = intMap()
            if receiver != none:
                // A method's receiver is the name `this`; the receiver kind (value, shared, mutable) is a permission the checker
                // enforces, not something lowering renames.
                receiverVariable := newVariable(state)
                markVariableBinding(state, receiverVariable)
                environment = intMapPut(environment, internString(state, "this"), receiverVariable)
            bindings: [ParameterBinding], mut = []
            for parameter in parameters:
                parameterVariable := newVariable(state)
                markVariableBinding(state, parameterVariable)
                // A parameter's value is represented the way its declared type
                // says: that is the only statement about it lowering gets.
                declaredRow := typeRowOfDeclaredType(state, parameter.type)
                state.hdfg.variableTypes = replaceItem(state.hdfg.variableTypes, parameterVariable, declaredRow)
                environment = intMapPut(environment, parameter.name, parameterVariable)
                bindings = [...bindings, <name: parameter.name, variable: parameterVariable>]
            recordFunctionParameters(state, functionIndex, bindings)
            recordParameterTypes(state, functionIndex, bindings)
            pushErrorSink(state, 0)
            bodyLowered := lowerBlock(state, present, &mut environment)
            diagnostics: [Diagnostic], mut = bodyLowered.diagnostics
            // A single-expression body provides the result; a block does not return implicitly (§8.5, §8.6).
            singleExpressionBody := match present:
                | AstNode::Block(<span: blockSpan, statements: statements>) => false
                | _ => true
            if singleExpressionBody:
                emitImplicitReturnIfAny(state, bodyLowered.value)
            else:
                // A block body does not return implicitly, so a function whose body falls through completes with unit. The return is
                // unreachable when the body ended in an explicit return, and is the completion otherwise.
                emitReturnValue(state, none, 0)
            sink := popErrorSink(state)
            diagnostics = [...diagnostics, ...emitErrorReturnBlock(state, sink)]
            state.lowering.currentFunction = outerFunction
            endFunctionDataflow(state, functionIndex)
            return <lowered: true, diagnostics: diagnostics>

// A block is its statements in order; the value of the last expression statement is the block's value, and a block that ends
// with a `return` has no value of its own.
// A block's value is the value of its last expression statement. A block ending in anything else has no value.
fn lowerBlock(state: &mut CompilerState, block: AstNode, environment: &mut IntMap) -> Lowered:
    return match block:
        | AstNode::Block(<statements: statements>) => lowerStatements(state, statements, environment)
        | _ => lowerStatement(state, block, environment)

fn lowerStatements(state: &mut CompilerState, statements: [AstNode], environment: &mut IntMap) -> Lowered:
    diagnostics: [Diagnostic], mut = []
    lastValue: int?, mut = none
    for statement in statements:
        lowered := lowerStatement(state, statement, environment)
        diagnostics = [...diagnostics, ...lowered.diagnostics]
        lastValue = lowered.value
    return <value: lastValue, diagnostics: diagnostics>

fn lowerStatement(state: &mut CompilerState, statement: AstNode, environment: &mut IntMap) -> Lowered:
    match statement:
        | AstNode::Let(<span: span, binding: binding, value: value, mutable: mutable, declaredType: declaredType, ..>) =>
            lowered := lowerExpression(state, value, environment)
            found := match lowered.value:
                | none => return <value: none, diagnostics: lowered.diagnostics>
                | found => found
            // A declared type is the authoritative statement of the binding's
            // representation, so it overrides whatever the initializer implied.
            declaredRow := typeRowOfDeclaredType(state, declaredType)
            if declaredRow >= 0:
                state.hdfg.variableTypes = replaceItem(state.hdfg.variableTypes, found, declaredRow)
            // A plain name binds the value; any other pattern destructures it through the pattern rules, which is what makes
            // `(key, value) := item` and `<x, y> := point` work as declarations.
            match binding:
                | PatternNode::Bind(<name: name>) =>
                    markVariableBinding(state, found)
                    intMapSetOn(environment, name, found)
                    if mutable:
                        state.hdfg.variableMutable = replaceItem(state.hdfg.variableMutable, found, 1)
                    return <value: none, diagnostics: lowered.diagnostics>
                | _ =>
                    tested := lowerPatternCondition(state, binding, found, *environment)
                    intMapReplaceOn(environment, tested.environment)
                    return <value: none, diagnostics: [...lowered.diagnostics, ...tested.diagnostics]>
        | _ =>
            return lowerExpression(state, statement, environment)

// ── expressions ──

type Lowered = <
    value: int?
    diagnostics: [Diagnostic]
>

fn lowerExpression(state: &mut CompilerState, expression: AstNode, environment: &mut IntMap) -> Lowered:
    // Every node created while lowering this expression inherits its span as provenance; helpers that emit a node after
    // lowering children reset it to the construct's own span.
    state.lowering.currentSpan = nodeSpanOf(expression)
    match expression:
        | AstNode::Int(<span: span, digits: digits>) =>
            variable := typedConstantVariable(state, digits, baseTypeRow(state, BaseTypeKind::Int), none)
            return <value: variable, diagnostics: []>
        | AstNode::Dex(<span: span, text: text>) =>
            // A decimal literal is a scaled integer: `unscaled x 10^-scale`, with the scale in the constant's auxiliary slot.
            // The pair is normalized (no trailing zeros in the unscaled value), so the same decimal always produces the same
            // constant.
            parsed := decimalLiteralOf(state, text)
            match parsed:
                | none => return <value: none, diagnostics: [unsupportedDiagnostic(span, "a decimal literal this pass cannot read")]>
                | decimal =>
                    variable := typedConstantVariable(state, decimal.unscaled, baseTypeRow(state, BaseTypeKind::Dex), decimal.scale)
                    return <value: variable, diagnostics: []>
        | AstNode::Bool(<span: span, value: value>) =>
            booleanValue := match value:
                | true => 1
                | false => 0
            variable := typedConstantVariable(state, booleanValue, baseTypeRow(state, BaseTypeKind::Bool), none)
            return <value: variable, diagnostics: []>
        | AstNode::String(<span: span, text: text>) =>
            stringVariable := typedStringConstant(state, text)
            // A text literal is a byte buffer: its representation is stated by the
            // literal itself, so indexing it does not depend on an annotation.
            writeShapeOfVariable(state, stringVariable, ValueShape::Text)
            return <value: stringVariable, diagnostics: []>
        | AstNode::Interp(<span: span, parts: parts>) =>
            return lowerInterpolation(state, span, parts, environment)
        | AstNode::FunctionRef(<span: span, name: name>) =>
            return lowerFunctionReference(state, span, name)
        | AstNode::Path(<span: span, segments: segments>) =>
            return lowerPathValue(state, span, segments, environment)
        | AstNode::RelativeVariant(<span: span, name: name>) =>
            return lowerPathValue(state, span, [name], environment)
        | AstNode::Ident(<span: span, name: name>) =>
            // A name is either a local binding or a top-level value, and the two
            // are different lookups. The lookup result is taken once, then the
            // two cases return: a match used as a `return` operand makes the
            // continuation the caller has to patch depend on the subject call.
            binding := intMapGet(environment, name)
            match binding:
                | none => return resolveTopLevelValue(state, span, name)
                | found => return <value: found, diagnostics: []>
        | AstNode::Return(<span: span, value: value, errored: errored>) =>
            lowered := lowerOptionalValue(state, value, environment)
            // The auxiliary slot records the completion: 1 means `return Err …` (error completion), 0 means normal completion.
            erroredFlag := match errored:
                | true => 1
                | false => 0
            // Completion is uniform: every function returns an `Outcome`. A normal return is `Ok(value)` and an explicit error return
            // is `Err(value)`; no caller has to know in advance whether a callee can fail.
            outcomeTag := match errored:
                | true => 1
                | false => 0
            returnedValue := match lowered.value:
                | none => makeOutcomeValue(state, outcomeTag, none)
                | value => makeOutcomeValue(state, outcomeTag, value)
            node := addDataflowNode(state, IROp::Return, none, returnedValue, none, none, none, erroredFlag, none)
            connectOperand(state, returnedValue, node)
            return <value: none, diagnostics: lowered.diagnostics>
        | AstNode::Binary(<span: span, left: left, right: right, operator: operator>) =>
            if operator == BinOp::And || operator == BinOp::Or:
                return lowerShortCircuit(state, span, left, right, operator, environment)
            // `operand3` carries the operator token kind. Turning a token into an OP_* code is the backend axis's job: the
            // graph records which operator was written, not how a target encodes it.
            leftValue := lowerExpression(state, left, environment)
            rightValue := lowerExpression(state, right, environment)
            diagnostics := [...leftValue.diagnostics, ...rightValue.diagnostics]
            leftVar := match leftValue.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            rightVar := match rightValue.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            result := newVariable(state)
            node := addDataflowNode(state, IROp::Binary, result, leftVar, rightVar, none, none, none, none)
            state.hdfg.nodes = replaceItem(state.hdfg.nodes, node, state.hdfg.nodes[node]... {semanticOperator: NodeOperator::BinaryOperator(<operator: operator>)})
            connectOperand(state, leftVar, node)
            connectOperand(state, rightVar, node)
            recordDefinition(state, result, node)
            return <value: result, diagnostics: diagnostics>
        | AstNode::Block(<span: blockSpan, statements: statements>) =>
            return lowerStatements(state, statements, environment)
        | AstNode::Loop(<span: span, body: body>) =>
            openSubgraph(state, SubgraphKind::Loop)
            loweredLoop := lowerLoop(state, body, environment)
            closeSubgraph(state, none)
            return loweredLoop
        | AstNode::While(<span: span, condition: condition, body: body>) =>
            openSubgraph(state, SubgraphKind::Loop)
            loweredWhile := lowerWhile(state, span, condition, body, environment)
            closeSubgraph(state, none)
            return loweredWhile
        | AstNode::For(<span: span, pattern: pattern, source: source, body: body>) =>
            openSubgraph(state, SubgraphKind::For)
            loweredFor := lowerFor(state, span, pattern, source, body, environment)
            closeSubgraph(state, none)
            return loweredFor
        | AstNode::Break(<span: span>) =>
            return lowerLoopExit(state, span, 1)
        | AstNode::Next(<span: span>) =>
            return lowerLoopExit(state, span, 0)
        | AstNode::If(<span: span, condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch>) =>
            openSubgraph(state, SubgraphKind::If)
            loweredIf := lowerIf(state, span, condition, binding, thenBranch, elseBranch, environment)
            closeSubgraph(state, none)
            return loweredIf
        | AstNode::Match(<span: span, scrutinee: scrutinee, arms: arms, exhaustive: exhaustive>) =>
            openSubgraph(state, SubgraphKind::Flow)
            loweredMatch := lowerMatch(state, span, scrutinee, arms, exhaustive, environment)
            closeSubgraph(state, none)
            return loweredMatch
        | AstNode::Field(<span: span, object: object, name: name, optional: optional>) =>
            if optional:
                return lowerOptionalField(state, span, object, name, environment)
            baseLowered := lowerExpression(state, object, environment)
            baseVariable := match baseLowered.value:
                | none => return <value: none, diagnostics: baseLowered.diagnostics>
                | found => found
            fieldVariable := loadFieldOf(state, baseVariable, name)
            return <value: fieldVariable, diagnostics: baseLowered.diagnostics>
        | AstNode::Index(<span: span, object: object, index: index, optional: optional>) =>
            if optional:
                return lowerOptionalIndex(state, span, object, index, environment)
            return lowerIndexAccess(state, object, index, environment)
        | AstNode::RelationValue(<span: span, entries: entries>) =>
            return lowerRelationValue(state, span, entries, environment)
        | AstNode::Tuple(<span: span, elements: elements>) =>
            return buildSequenceValue(state, elements, environment, span)
        | AstNode::Sequence(<span: span, elements: elements>) =>
            return buildSequenceValue(state, elements, environment, span)
        | AstNode::Unary(<span: span, operator: operatorCode, operand: operand, mutable: mutable>) =>
            operandLowered := lowerExpression(state, operand, environment)
            operandVariable := match operandLowered.value:
                | none => return <value: none, diagnostics: operandLowered.diagnostics>
                | found => found
            resultVariable := newVariable(state)
            unaryNode := addDataflowNode(state, IROp::Unary, resultVariable, operandVariable, none, none, none, none, none)
            state.hdfg.nodes = replaceItem(state.hdfg.nodes, unaryNode, state.hdfg.nodes[unaryNode]... {semanticOperator: NodeOperator::UnaryOperator(<operator: operatorCode>)})
            recordDefinition(state, resultVariable, unaryNode)
            connectOperand(state, operandVariable, unaryNode)
            return <value: resultVariable, diagnostics: operandLowered.diagnostics>
        | AstNode::Coalesce(<span: span, left: left, right: right>) =>
            return lowerCoalesce(state, left, right, environment)
        | AstNode::Pipeline(<span: span, left: left, right: right>) =>
            return lowerPipeline(state, span, left, right, environment)
        | AstNode::Range(<span: span, start: rangeStart, end: rangeEnd, inclusive: inclusive>) =>
            // A range value is a three-element sequence: start, end, and the inclusive flag. `IterStart` reads it that way.
            return lowerRangeValue(state, span, rangeStart, rangeEnd, inclusive, environment)
        | AstNode::Mapping(<span: span, entries: entries>) =>
            return buildRecordValue(state, span, none, entries, environment)
        | AstNode::Update(<span: span, base: base, entries: entries>) =>
            return buildRecordValue(state, span, base, entries, environment)
        | AstNode::Projection(<span: span, base: base, members: members>) =>
            return lowerProjection(state, base, members, environment)
        | AstNode::Assign(<span: span, target: target, value: value>) =>
            // Assignment is a statement (§4.2): it has no value. The assigned value
            // is still stored; returning it made a statement `if c: x = v` look like
            // a result-if that needs an else branch.
            return lowerAssign(state, span, target, value, environment)
        | AstNode::Directive(<span: span, kind: kind, argument: argument>) =>
            lowered := lowerExpression(state, argument, environment)
            directiveNode := addDataflowNode(state, IROp::Directive, none, lowered.value, none, none, none, directiveCode(kind), none)
            connectOperand(state, lowered.value, directiveNode)
            return <value: none, diagnostics: lowered.diagnostics>
        | AstNode::Unsafe(<span: span, body: body>) =>
            openSubgraph(state, SubgraphKind::Unsafe)
            loweredUnsafe := lowerExpression(state, body, environment)
            closeSubgraph(state, none)
            return loweredUnsafe
        | AstNode::Await(<span: span, value: value>) =>
            awaited := lowerExpression(state, value, environment)
            awaitedVariable := match awaited.value:
                | none => return <value: none, diagnostics: awaited.diagnostics>
                | found => found
            resultVariable := newVariable(state)
            awaitNode := addDataflowNode(state, IROp::Await, resultVariable, awaitedVariable, none, none, none, none, none)
            recordDefinition(state, resultVariable, awaitNode)
            connectOperand(state, awaitedVariable, awaitNode)
            return <value: extractOutcomeOrPropagate(state, resultVariable), diagnostics: awaited.diagnostics>
        | AstNode::Yield(<span: span, value: value>) =>
            yielded := lowerOptionalValue(state, value, environment)
            yieldNode := addDataflowNode(state, IROp::Yield, none, yielded.value, none, none, none, none, none)
            connectOperand(state, yielded.value, yieldNode)
            return <value: none, diagnostics: yielded.diagnostics>
        | AstNode::Lambda(<span: span, parameters: parameters, result: result, body: body>) =>
            return lowerLambda(state, span, parameters, body, environment)
        | AstNode::Primitive(<span: span, kind: kind, arguments: arguments>) =>
            return lowerPrimitive(state, span, kind, arguments, environment)
        | AstNode::Catch(<span: span, body: body, arms: arms>) =>
            return lowerCatch(state, span, body, arms, environment)
        | AstNode::Go(<span: span, body: body>) =>
            return lowerGo(state, span, body, environment)
        | AstNode::Compose(<span: span, left: left, right: right>) =>
            return lowerCompose(state, left, right, environment)
        | AstNode::Call(<span: span, callee: callee, arguments: arguments>) =>
            return lowerCall(state, span, callee, arguments, environment)
        | _ =>
            return <value: none, diagnostics: [unsupportedDiagnostic(nodeSpanOf(expression), "this expression form in lowering")]>

fn lowerOptionalValue(state: &mut CompilerState, value: AstNode?, environment: &mut IntMap) -> Lowered:
    return match value:
        | none => <value: none, diagnostics: []>
        | present => lowerExpression(state, present, environment)

// The intrinsic a callee expression names, if it names one. Only a bare name can
// denote an intrinsic: an intrinsic has no first-class value, so `f := sequenceCount`
// is not a thing the graph can hold.
// Whether a function declaration carries the `builtin` marker. The standard library
// says which calls lowering replaces; the lowering reads that statement from the
// declaration instead of matching a name at every call site.
fn declarationIsBuiltin(state: &CompilerState, functionIndex: int) -> bool:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return false
    return state.types.preGraph.functions[functionIndex].builtin

// Whether a declaration's labels carry the `builtin` marker. This runs while the
// declaration is still at hand, so no label is read back out of a record later.
fn labelsCarryBuiltin(state: &CompilerState, labels: [AstNode]) -> bool:
    for label in labels:
        match label:
            | AstNode::Label(<span: span, name: nameIndex, forced: forced, negative: negative, arguments: arguments>) =>
                if internedString(state, nameIndex) == "builtin":
                    return true
            | _ => next
    return false

fn intrinsicKindOfNode(state: &CompilerState, callee: AstNode) -> IntrinsicKind?:
    return match callee:
        | AstNode::Ident(<span: span, name: name>) =>
            // The declaration decides: a function the standard library marked as
            // builtin is lowered to the operation its marker names, and anything
            // else is an ordinary call.
            match functionIndexNamed(state, name):
                | none => none
                | found =>
                    if declarationIsBuiltin(state, found):
                        IntrinsicKind::SequenceCount
                    else:
                        none
        | _ => none

// `sequenceCount(x)` is the sequence's element count, which the representation
// already stores: it is a field read, never a traversal and never a header probe.
fn lowerSequenceCountCall(state: &mut CompilerState, argument: AstNode, environment: &mut IntMap) -> Lowered:
    lowered := lowerExpression(state, argument, environment)
    if lowered.value == none:
        return <value: none, diagnostics: lowered.diagnostics>
    value := match lowered.value:
        | none => return <value: none, diagnostics: lowered.diagnostics>
        | found => found
    return <value: sequenceLength(state, value), diagnostics: lowered.diagnostics>

fn lowerCall(state: &mut CompilerState, span: Span, callee: AstNode, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    // A call spelled as an intrinsic is not a call: its meaning is part of the
    // representation the graph fixes, so lowering replaces it with the operation
    // it denotes instead of emitting a call the backend would have to look up.
    match intrinsicKindOfNode(state, callee):
        | none => next
        | kind =>
            match kind:
                | IntrinsicKind::SequenceCount =>
                    if sequenceCount(arguments) != 1:
                        return <value: none, diagnostics: [unsupportedDiagnostic(span, "sequenceCount without exactly one argument")]>
                    return lowerSequenceCountCall(state, arguments[0], environment)
    match callee:
        | AstNode::Field(<span: calleeSpan, object: object, name: name, optional: optional>) =>
            match optional:
                | false =>
                    if isModuleMember(state, object, environment):
                        return lowerModuleCall(state, span, name, arguments, environment)
                    return lowerMethodCall(state, span, object, name, arguments, environment)
                | true => return <value: none, diagnostics: [unsupportedDiagnostic(span, "an optional method call")]>
        | AstNode::Path(<span: calleeSpan, segments: segments>) => return lowerPathCall(state, span, segments, arguments, environment)
        | AstNode::RelativeVariant(<span: calleeSpan, name: name>) => return lowerPathCall(state, span, [name], arguments, environment)
        | _ => next
    calleeValue := lowerExpression(state, callee, environment)
    run := lowerArgumentRun(state, arguments, environment, span)
    diagnostics: [Diagnostic], mut = [...calleeValue.diagnostics, ...run.diagnostics]
    recordIndirectCallEdge(state, calleeValue.value)
    result := newVariable(state)
    node := addDataflowNode(state, IROp::Call, result, calleeValue.value, none, run.count, none, none, none)
    setNodeArguments(state, node, run.values)
    recordDefinition(state, result, node)
    connectOperand(state, calleeValue.value, node)
    connectArgumentValues(state, node, run.values)
    finalValue := finalizeCallValue(state, result, calleeValue.value, span)
    return <value: finalValue, diagnostics: diagnostics>

// `receiver.method(args)` (§9.3, §12): a dynamic dispatch on the member named `method`. The graph keeps the target as a dynamic
// relation, which is what lets an interface method resolve to an impl at run time; `DynDispatch` carries the receiver in operand 1,
// the method name in operand 2, the first argument variable in operand 3, and the argument count in the auxiliary slot.
fn lowerMethodCall(state: &mut CompilerState, span: Span, object: AstNode, methodName: int, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    receiverLowered := lowerExpression(state, object, environment)
    diagnostics: [Diagnostic], mut = receiverLowered.diagnostics
    receiverVariable := match receiverLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    run := lowerArgumentRun(state, arguments, environment, span)
    diagnostics = [...diagnostics, ...run.diagnostics]
    result := newVariable(state)
    dispatchNode := addDataflowNode(state, IROp::DynDispatch, result, receiverVariable, methodName, none, none, run.count, none)
    setNodeArguments(state, dispatchNode, run.values)
    recordDefinition(state, result, dispatchNode)
    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: methodName, dynamic: true, node: dispatchNode>]
    connectOperand(state, receiverVariable, dispatchNode)
    connectArgumentValues(state, dispatchNode, run.values)
    return <value: extractOutcomeOrPropagate(state, result), diagnostics: diagnostics>

// `fn.name` is a first-class function value (§9.3). Registration happens before any body is lowered, so a reference may name a
// function declared later in the unit.
fn lowerFunctionReference(state: &mut CompilerState, span: Span, name: int) -> Lowered:
    for index in 0..sequenceCount(state.types.preGraph.functions):
        candidate := state.types.preGraph.functions[index]
        if candidate.name == name && candidate.declaration != none:
            // A builtin has no executable body: its body is a contract violation by
            // construction. Taking its address would produce a call that must never
            // run, so the reference itself is rejected instead.
            if declarationIsBuiltin(state, index):
                return <value: none, diagnostics: [unsupportedDiagnostic(span, "'" + internedString(state, name) + "' is a builtin and can only be called directly")]>
            fnVariable := newVariable(state)
            fnNode := addDataflowNode(state, IROp::Fnaddr, fnVariable, index, none, none, none, none, none)
            recordDefinition(state, fnVariable, fnNode)
            return <value: fnVariable, diagnostics: []>
    return <value: none, diagnostics: [unsupportedDiagnostic(span, "a function reference that no declaration names")]>

// Connect an operand variable to the node that consumes it: the edge runs from whatever defined the variable.
fn connectOperand(state: &mut CompilerState, variable: int?, consumer: int):
    match variable:
        | none =>
            return
        | found =>
            match dataflowProducer(state, found):
                | none =>
                    return
                | producer =>
                    addDataEdge(state, producer, consumer)

// A fresh variable id. Variables are numbered in lowering order, which is what makes adjacent argument variables adjacent ids.
fn newVariable(state: &mut CompilerState) -> int:
    identifier := state.hdfg.variableCount
    state.hdfg.variableCount = identifier + 1
    // The variable's type stays absent until a typed pass fills it; the slot exists so the tables stay parallel.
    state.hdfg.variableTypes = [...state.hdfg.variableTypes, none]
    state.hdfg.variableMutable = [...state.hdfg.variableMutable, 0]
    state.hdfg.variableBindingCount = [...state.hdfg.variableBindingCount, 0]
    return identifier

fn markVariableBinding(state: &mut CompilerState, variable: int):
    if variable < 0 || variable >= sequenceCount(state.hdfg.variableBindingCount):
        return
    count := state.hdfg.variableBindingCount[variable]
    if count < 2:
        state.hdfg.variableBindingCount = replaceItem(state.hdfg.variableBindingCount, variable, count + 1)

// The representation a value has in the graph. A variable whose creation did not
// state one is `Unknown`, and an operation that needs to know reports rather
// than guessing: a wrong guess would read a text as a sequence record.
// The type row a representation is written as. A representation is a type fact,
// so it is stored where the type space stores types: `Text` is the string base
// type, a sequence is an array of its element's row, and unknown is its own row.
fn shapeRowOf(state: &mut CompilerState, shape: ValueShape) -> int:
    return match shape:
        | ValueShape::Text => baseTypeRow(state, BaseTypeKind::String)
        | ValueShape::SequenceOf(<element: element>) => addTypeRow(state, TYPE_ROW_ARRAY, elementRowOf(state, element), 0)
        | ValueShape::Unknown => addTypeRow(state, TYPE_ROW_UNKNOWN, 0, 0)

fn elementRowOf(state: &mut CompilerState, element: ElementShape) -> int:
    return match element:
        | ElementShape::Text => baseTypeRow(state, BaseTypeKind::String)
        | ElementShape::Sequence => addTypeRow(state, TYPE_ROW_ARRAY, addTypeRow(state, TYPE_ROW_UNKNOWN, 0, 0), 0)
        | ElementShape::Unknown => addTypeRow(state, TYPE_ROW_UNKNOWN, 0, 0)

// The row of a declared type node, for facts collected from a declaration.
fn typeRowOfDeclaredType(state: &mut CompilerState, declared: TypeNode?) -> int:
    return match declared:
        | none => addTypeRow(state, TYPE_ROW_UNKNOWN, 0, 0)
        | present => typeIdOfTypeNode(state, present, state.lowering.currentProject)

// Record a constructed value's representation as its type row.
fn writeShapeOfVariable(state: &mut CompilerState, variable: int, shape: ValueShape):
    if variable < 0 || variable >= sequenceCount(state.hdfg.variableTypes):
        return
    state.hdfg.variableTypes = replaceItem(state.hdfg.variableTypes, variable, shapeRowOf(state, shape))

// The state is taken mutably on purpose: a caller that holds a mutable state and
// hands it to a shared parameter gets a copy, and a copied record loses its
// sequences — the shape table would read as empty.
fn shapeOfVariable(state: &mut CompilerState, variable: int) -> ValueShape:
    // A value's representation is its type, and the type space is the one place
    // that answers (§5.14). A value built by the lowering had its row written
    // when it was built.
    return shapeOfTypeRowOfVariable(state, variable)

// The representation a variable's declared type gives it, or `Unknown` when the
// variable has no type row yet.
fn shapeOfTypeRowOfVariable(state: &mut CompilerState, variable: int) -> ValueShape:
    if variable < 0 || variable >= sequenceCount(state.hdfg.variableTypes):
        return ValueShape::Unknown
    typeRow := match state.hdfg.variableTypes[variable]:
        | none => return ValueShape::Unknown
        | found => found
    return shapeOfTypeRow(state, typeRow)

// A type row's representation: a text is the string base type, an array or slice
// is a sequence of the element row, and anything else has no stated representation
// here.
fn shapeOfTypeRow(state: &mut CompilerState, typeRow: int) -> ValueShape:
    if typeRow < 0 || typeRow >= sequenceCount(state.types.preGraph.typeRows):
        return ValueShape::Unknown
    row := state.types.preGraph.typeRows[typeRow]
    return match row.kind:
        | TYPE_ROW_BASE =>
            textRow := baseTypeRow(state, BaseTypeKind::String)
            if typeRow == textRow:
                ValueShape::Text
            else:
                ValueShape::Unknown
        | TYPE_ROW_ARRAY => ValueShape::SequenceOf(<element: elementShapeOfTypeRow(state, row.data)>)
        | TYPE_ROW_SLICE => ValueShape::SequenceOf(<element: elementShapeOfTypeRow(state, row.data)>)
        | _ => ValueShape::Unknown

fn elementShapeOfTypeRow(state: &mut CompilerState, typeRow: int) -> ElementShape:
    return match shapeOfTypeRow(state, typeRow):
        | ValueShape::Text => ElementShape::Text
        | ValueShape::SequenceOf(<element: nested>) => ElementShape::Sequence
        | _ => ElementShape::Unknown

fn rowShapeIsKnown(shape: ValueShape) -> bool:
    return match shape:
        | ValueShape::Unknown => false
        | _ => true

fn shapeIsText(shape: ValueShape) -> bool:
    return match shape:
        | ValueShape::Text => true
        | _ => false

// Whether a representation is a sequence record.
fn shapeIsSequence(shape: ValueShape) -> bool:
    return match shape:
        | ValueShape::SequenceOf(<element: element>) => true
        | _ => false

// The element representation of a sequence representation. A non-sequence has
// none, which is `Unknown`: the caller already decided the shape is one.
fn sequenceElementOf(shape: ValueShape) -> ElementShape:
    element: ElementShape, mut = ElementShape::Unknown
    match shape:
        | ValueShape::SequenceOf(<element: found>) =>
            element = found
        | _ =>
            next
    return element


// One pattern test: the condition variable that holds its result, the environment
// the pattern extends, whether any value could satisfy it, and what was reported.
type ConditionedPattern = <
    condition: int?
    environment: IntMap
    possible: bool
    diagnostics: [Diagnostic]
>

fn shapeOfCallExpression(state: &mut CompilerState, expression: AstNode) -> ValueShape:
    return match expression:
        | AstNode::Call(<span: span, callee: callee, arguments: arguments>) =>
            match callee:
                | AstNode::Ident(<span: calleeSpan, name: name>) =>
                    match functionIndexNamed(state, name):
                        | none => ValueShape::Unknown
                        | found => shapeOfFunctionResult(state, found)
                | _ => ValueShape::Unknown
        | _ => ValueShape::Unknown

// Plan A: a sequence value is one reference to a two-field record
// `<data: int, length: int>`. The data field is the element storage; the
// length field is the current element count. The value stays one IR variable,
// so calls and returns need no pair ABI.
fn makeSequence(state: &mut CompilerState, data: int, length: int) -> int:
    sequence := newVariable(state)
    allocation := addDataflowNode(state, IROp::AllocStruct, sequence, none, none, none, none, 2, none)
    recordDefinition(state, sequence, allocation)
    // The record's fields are named, and the two names are the record's
    // definition: `LoadField`/`StoreField` address a field by name, so a slot
    // position used here would name the wrong field — or nothing at all.
    storeData := addDataflowNode(state, IROp::StoreField, none, sequence, data, none, none, state.sequenceDataName, none)
    connectOperand(state, sequence, storeData)
    connectOperand(state, data, storeData)
    storeLength := addDataflowNode(state, IROp::StoreField, none, sequence, length, none, none, state.sequenceLengthName, none)
    connectOperand(state, sequence, storeLength)
    connectOperand(state, length, storeLength)
    writeShapeOfVariable(state, sequence, ValueShape::SequenceOf(<element: ElementShape::Unknown>))
    return sequence

// The two field names a sequence record is defined by are interned once for the
// unit, before any body lowers. A field read is then a read, not an insertion.
fn prepareLowering(state: &mut CompilerState):
    if state.sequenceDataName >= 0 && state.sequenceLengthName >= 0:
        return
    state.sequenceDataName = internString(state, "data")
    state.sequenceLengthName = internString(state, "length")

fn sequenceField(state: &mut CompilerState, sequence: int, name: int) -> int:
    value := newVariable(state)
    node := addDataflowNode(state, IROp::LoadField, value, sequence, none, none, none, name, none)
    recordDefinition(state, value, node)
    connectOperand(state, sequence, node)
    return value



fn sequenceData(state: &mut CompilerState, sequence: int) -> int:
    return sequenceField(state, sequence, state.sequenceDataName)

fn sequenceLength(state: &mut CompilerState, sequence: int) -> int:
    return sequenceField(state, sequence, state.sequenceLengthName)

// A sequence of already-lowered values: `AllocArray` with the element count, then one `StoreIndex` per element.
fn sequenceOfValues(state: &mut CompilerState, values: [int]) -> int:
    data := newVariable(state)
    allocationNode := addDataflowNode(state, IROp::AllocArray, data, none, none, none, none, sequenceCount(values), none)
    recordDefinition(state, data, allocationNode)
    elementIndex: int, mut = 0
    for elementVariable in values:
        indexVariable := constantVariableFor(state, elementIndex)
        storeNode := addDataflowNode(state, IROp::StoreIndex, none, data, indexVariable, elementVariable, none, none, none)
        connectOperand(state, data, storeNode)
        connectOperand(state, indexVariable, storeNode)
        connectOperand(state, elementVariable, storeNode)
        elementIndex += 1
    return makeSequence(state, data, constantVariableFor(state, sequenceCount(values)))

fn concatValues(state: &mut CompilerState, leftVariable: int, rightVariable: int) -> int:
    leftData := sequenceData(state, leftVariable)
    rightData := sequenceData(state, rightVariable)
    data := newVariable(state)
    concatNode := addDataflowNode(state, IROp::Concat, data, leftData, rightData, none, none, none, none)
    recordDefinition(state, data, concatNode)
    connectOperand(state, leftData, concatNode)
    connectOperand(state, rightData, concatNode)
    leftLength := sequenceLength(state, leftVariable)
    rightLength := sequenceLength(state, rightVariable)
    length := newVariable(state)
    lengthNode := addDataflowNode(state, IROp::Binary, length, leftLength, rightLength, none, none, none, none)
    state.hdfg.nodes = replaceItem(state.hdfg.nodes, lengthNode, state.hdfg.nodes[lengthNode]... {semanticOperator: NodeOperator::BinaryOperator(<operator: BinOp::Add>)})
    connectOperand(state, leftLength, lengthNode)
    connectOperand(state, rightLength, lengthNode)
    recordDefinition(state, length, lengthNode)
    concatenated := makeSequence(state, data, length)
    // Concatenation keeps the elements, so it keeps their representation.
    writeShapeOfVariable(state, concatenated, ValueShape::SequenceOf(<element: joinedValueShape([shapeOfVariable(state, leftVariable), shapeOfVariable(state, rightVariable)])>))
    return concatenated

// A tuple or sequence literal. Elements are values; a spread element concatenates its sequence in place. Building by
// concatenation keeps element order and handles spreads without a mutable builder.
// A named relation literal `{name: value, ...}` as a record value: one allocation
// with one slot per entry, each slot written by the field's name. A dynamic key
// has no name to write by, so it is reported rather than given a made-up slot.
fn lowerRelationValue(state: &mut CompilerState, span: Span, entries: [UpdateEntry], environment: &mut IntMap) -> Lowered:
    diagnostics: [Diagnostic], mut = []
    record := newVariable(state)
    allocation := addDataflowNode(state, IROp::AllocStruct, record, none, none, none, none, sequenceCount(entries), none)
    recordDefinition(state, record, allocation)
    for entry in entries:
        name := match entry.key:
            | UpdateKey::Field(<name: fieldName>) => fieldName
            | _ =>
                diagnostics = [...diagnostics, unsupportedDiagnostic(entry.span, "a relation literal with a key that is not a field name")]
                -1
        if name < 0:
            next
        loweredValue := lowerExpression(state, entry.value, environment)
        diagnostics = [...diagnostics, ...loweredValue.diagnostics]
        valueVariable := match loweredValue.value:
            | none => next
            | found => found
        store := addDataflowNode(state, IROp::StoreField, none, record, valueVariable, none, none, name, none)
        connectOperand(state, record, store)
        connectOperand(state, valueVariable, store)
    return <value: record, diagnostics: diagnostics>

fn buildSequenceValue(state: &mut CompilerState, elements: [AstNode], environment: &mut IntMap, span: Span) -> Lowered:
    diagnostics: [Diagnostic], mut = []
    elementShapes: [ValueShape], mut = []
    accumulated: int?, mut = none
    for element in elements:
        match element:
            | AstNode::Spread(<span: spreadSpan, value: spreadValue>) =>
                spreadLowered := lowerExpression(state, spreadValue, environment)
                diagnostics = [...diagnostics, ...spreadLowered.diagnostics]
                spreadVariable := match spreadLowered.value:
                    | none => next
                    | found => found
                // A spread's elements are the inner sequence's elements, so the
                // element representation is the inner one, not a nested sequence.
                elementShapes = [...elementShapes, elementShapeAsValueShape(spreadElementShape(state, spreadVariable))]
                accumulated = match accumulated:
                    | none => spreadVariable
                    | existing => concatValues(state, existing, spreadVariable)
            | _ =>
                elementLowered := lowerExpression(state, element, environment)
                diagnostics = [...diagnostics, ...elementLowered.diagnostics]
                elementVariable := match elementLowered.value:
                    | none => next
                    | found => found
                elementShapes = [...elementShapes, shapeOfVariable(state, elementVariable)]
                singleton := sequenceOfValues(state, [elementVariable])
                accumulated = match accumulated:
                    | none => singleton
                    | existing => concatValues(state, existing, singleton)
    built := match accumulated:
        | none => sequenceOfValues(state, [])
        | found => found
    writeShapeOfVariable(state, built, ValueShape::SequenceOf(<element: joinedValueShape(elementShapes)>))
    return <value: built, diagnostics: diagnostics>

// A range value: a three-element sequence of start, end, and the inclusive flag (1 or 0). `IterStart` reads this shape.
fn lowerRangeValue(state: &mut CompilerState, span: Span, rangeStart: AstNode, rangeEnd: AstNode, inclusive: bool, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    diagnostics: [Diagnostic], mut = []
    startLowered := lowerExpression(state, rangeStart, environment)
    endLowered := lowerExpression(state, rangeEnd, environment)
    diagnostics = [...diagnostics, ...startLowered.diagnostics, ...endLowered.diagnostics]
    startVariable := match startLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    endVariable := match endLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    inclusiveValue := match inclusive:
        | true => 1
        | false => 0
    inclusiveVariable := constantVariableFor(state, inclusiveValue)
    range := sequenceOfValues(state, [startVariable, endVariable, inclusiveVariable])
    // The three positions hold a start, an end and a flag: all scalars.
    writeShapeOfVariable(state, range, ValueShape::SequenceOf(<element: ElementShape::Unknown>))
    return <value: range, diagnostics: diagnostics>

// A record literal (`AllocStruct` plus field stores), or an update (`RecordUpdate` from the base, then the field stores that
// differ). Field names are the `auxiliary` slot of each store.
fn buildRecordValue(state: &mut CompilerState, span: Span, base: AstNode?, entries: [UpdateEntry], environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    diagnostics: [Diagnostic], mut = []
    recordVariable := match base:
        | none =>
            allocated := newVariable(state)
            allocationNode := addDataflowNode(state, IROp::AllocStruct, allocated, none, none, none, none, sequenceCount(entries), none)
            recordDefinition(state, allocated, allocationNode)
            allocated
        | present =>
            baseLowered := lowerExpression(state, present, environment)
            diagnostics = [...diagnostics, ...baseLowered.diagnostics]
            baseVariable := match baseLowered.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            updated := newVariable(state)
            updateNode := addDataflowNode(state, IROp::RecordUpdate, updated, baseVariable, none, none, none, sequenceCount(entries), none)
            recordDefinition(state, updated, updateNode)
            connectOperand(state, baseVariable, updateNode)
            updated
    for entry in entries:
        fieldName := match entry.key:
            | UpdateKey::Field(<name: name>) => name
            | UpdateKey::StaticKey(<text: text>) => text
            | UpdateKey::DynamicKey(<expr: expression>) =>
                diagnostics = [...diagnostics, unsupportedDiagnostic(entry.span, "a dynamic key in a record literal")]
                next
        valueLowered := lowerExpression(state, entry.value, environment)
        diagnostics = [...diagnostics, ...valueLowered.diagnostics]
        valueVariable := match valueLowered.value:
            | none => next
            | found => found
        storeNode := addDataflowNode(state, IROp::StoreField, none, recordVariable, valueVariable, none, none, fieldName, none)
        connectOperand(state, recordVariable, storeNode)
        connectOperand(state, valueVariable, storeNode)
    return <value: recordVariable, diagnostics: diagnostics>

// `value.{a, b}` is a relation projection (§9.8): a new record whose fields are exactly the named members. Building it as a
// record keeps the projection a value, instead of turning it into a field read.
fn lowerProjection(state: &mut CompilerState, base: AstNode, members: [int], environment: &mut IntMap) -> Lowered:
    baseLowered := lowerExpression(state, base, environment)
    diagnostics: [Diagnostic], mut = baseLowered.diagnostics
    baseVariable := match baseLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    projectedVariable := newVariable(state)
    allocationNode := addDataflowNode(state, IROp::AllocStruct, projectedVariable, none, none, none, none, sequenceCount(members), none)
    recordDefinition(state, projectedVariable, allocationNode)
    for member in members:
        memberValue := loadFieldOf(state, baseVariable, member)
        storeNode := addDataflowNode(state, IROp::StoreField, none, projectedVariable, memberValue, none, none, member, none)
        connectOperand(state, projectedVariable, storeNode)
        connectOperand(state, memberValue, storeNode)
    return <value: projectedVariable, diagnostics: diagnostics>

// `left |> stage`: the left value becomes the first argument of the stage's call, or the only argument when the stage is a plain
// function value. A call stage keeps its own arguments after the piped one, so `x |> where(p) => where(x, p)`.
fn lowerPipeline(state: &mut CompilerState, span: Span, left: AstNode, right: AstNode, environment: &mut IntMap) -> Lowered:
    return match right:
        | AstNode::Call(<span: stageSpan, callee: callee, arguments: arguments>) =>
            lowerCall(state, span, callee, [left, ...arguments], environment)
        | _ =>
            lowerCall(state, span, right, [left], environment)

// Mutation goes through `Store` (a name) or `StoreField`/`StoreIndex` (a place). The stored value travels in a slot the store
// reads; the place is the operand pair.
fn lowerAssign(state: &mut CompilerState, span: Span, target: AstNode, value: AstNode, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    valueLowered := lowerExpression(state, value, environment)
    diagnostics: [Diagnostic], mut = valueLowered.diagnostics
    valueVariable := match valueLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    match target:
        | AstNode::Ident(<span: targetSpan, name: name>) =>
            targetVariable := match lookupVariable(environment, name):
                | none => return <value: none, diagnostics: [...diagnostics, unsupportedDiagnostic(targetSpan, "an assignment to an unknown name")]>
                | found => found
            if targetVariable < sequenceCount(state.hdfg.variableMutable):
                if state.hdfg.variableMutable[targetVariable] == 0:
                    diagnostics = [...diagnostics, unsupportedDiagnostic(targetSpan, "an assignment to an immutable binding")]
            storeNode := addDataflowNode(state, IROp::Store, none, targetVariable, valueVariable, none, none, none, none)
            connectOperand(state, targetVariable, storeNode)
            connectOperand(state, valueVariable, storeNode)
            return <value: none, diagnostics: diagnostics>
        | AstNode::Field(<span: targetSpan, object: object, name: name, optional: optional>) =>
            objectLowered := lowerExpression(state, object, environment)
            diagnostics = [...diagnostics, ...objectLowered.diagnostics]
            objectVariable := match objectLowered.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            storeNode := addDataflowNode(state, IROp::StoreField, none, objectVariable, valueVariable, none, none, name, none)
            connectOperand(state, objectVariable, storeNode)
            connectOperand(state, valueVariable, storeNode)
            return <value: none, diagnostics: diagnostics>
        | AstNode::Index(<span: targetSpan, object: object, index: index, optional: optional>) =>
            objectLowered := lowerExpression(state, object, environment)
            indexLowered := lowerExpression(state, index, environment)
            diagnostics = [...diagnostics, ...objectLowered.diagnostics, ...indexLowered.diagnostics]
            objectVariable := match objectLowered.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            indexVariable := match indexLowered.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            storeNode := addDataflowNode(state, IROp::StoreIndex, none, objectVariable, indexVariable, valueVariable, none, none, none)
            connectOperand(state, objectVariable, storeNode)
            connectOperand(state, indexVariable, storeNode)
            connectOperand(state, valueVariable, storeNode)
            return <value: none, diagnostics: diagnostics>
        | _ =>
            return <value: none, diagnostics: [...diagnostics, unsupportedDiagnostic(span, "an assignment target that is not a place")]>

fn lookupVariable(environment: IntMap, name: int) -> int?:
    return intMapGet(environment, name)

// A present optional value: `MakeEnum` with tag 1 and the value in the payload slot. `auxiliary` stays absent, which is what
// distinguishes an optional from an enum construction (whose auxiliary is the declaring enum).
fn optionalPresentValue(state: &mut CompilerState, valueVariable: int) -> int:
    optionalVariable := newVariable(state)
    optionalNode := addDataflowNode(state, IROp::MakeEnum, optionalVariable, 1, valueVariable, none, none, none, none)
    recordDefinition(state, optionalVariable, optionalNode)
    connectOperand(state, valueVariable, optionalNode)
    return optionalVariable

fn optionalAbsentValue(state: &mut CompilerState) -> int:
    optionalVariable := newVariable(state)
    optionalNode := addDataflowNode(state, IROp::MakeEnum, optionalVariable, 0, none, none, none, none, none)
    recordDefinition(state, optionalVariable, optionalNode)
    return optionalVariable

// `base?.field`: absent base yields the absent optional, present base reads the field and wraps it. The two paths merge through a
// Phi, so the result is `U?` and the payload read happens only on the present path.
fn lowerOptionalField(state: &mut CompilerState, span: Span, object: AstNode, name: int, environment: &mut IntMap) -> Lowered:
    baseLowered := lowerExpression(state, object, environment)
    diagnostics: [Diagnostic], mut = baseLowered.diagnostics
    baseVariable := match baseLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    return lowerOptionalChain(state, baseVariable, span, diagnostics, OptionalAccess::Field(<name: name>))

fn lowerOptionalIndex(state: &mut CompilerState, span: Span, object: AstNode, index: AstNode, environment: &mut IntMap) -> Lowered:
    objectLowered := lowerExpression(state, object, environment)
    indexLowered := lowerExpression(state, index, environment)
    diagnostics: [Diagnostic], mut = [...objectLowered.diagnostics, ...indexLowered.diagnostics]
    objectVariable := match objectLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    indexVariable := match indexLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    return lowerOptionalChain(state, objectVariable, span, diagnostics, OptionalAccess::Index(<indexVariable: indexVariable>))

// Which read an optional chain performs once the base is known present.
enum OptionalAccess:
    | Field(<name: int>)
    | Index(<indexVariable: int>)

fn lowerOptionalChain(state: &mut CompilerState, baseVariable: int, span: Span, diagnostics: [Diagnostic], access: OptionalAccess) -> Lowered:
    state.lowering.currentSpan = span
    presenceCondition := optionalPresenceTest(state, baseVariable)
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, presenceCondition, firstCase, 2, none, none, none)
    presentLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase, presentLabel)
    payloadVariable := optionalPayloadOf(state, baseVariable)
    extracted := match access:
        | OptionalAccess::Field(<name: name>) => loadFieldOf(state, payloadVariable, name)
        | OptionalAccess::Index(<indexVariable: indexVariable>) => loadIndexOf(state, payloadVariable, indexVariable)
    presentValue := optionalPresentValue(state, extracted)
    presentJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    absentLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase + 1, absentLabel)
    absentValue := optionalAbsentValue(state)
    endLabel := createLabelNode(state)
    patchJumpTarget(state, presentJump, endLabel)
    resultVariable := newVariable(state)
    phiNode := addDataflowNode(state, IROp::Phi, resultVariable, none, none, none, none, 2, none)
    connectOperand(state, presentValue, phiNode)
    connectOperand(state, absentValue, phiNode)
    recordDefinition(state, resultVariable, phiNode)
    return <value: resultVariable, diagnostics: diagnostics>

// `left ?? right`: present left yields its payload, absent left yields right.
fn lowerCoalesce(state: &mut CompilerState, left: AstNode, right: AstNode, environment: &mut IntMap) -> Lowered:
    leftLowered := lowerExpression(state, left, environment)
    diagnostics: [Diagnostic], mut = leftLowered.diagnostics
    leftVariable := match leftLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    presenceCondition := optionalPresenceTest(state, leftVariable)
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, presenceCondition, firstCase, 2, none, none, none)
    presentLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase, presentLabel)
    payloadVariable := optionalPayloadOf(state, leftVariable)
    presentJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    absentLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase + 1, absentLabel)
    rightLowered := lowerExpression(state, right, environment)
    diagnostics = [...diagnostics, ...rightLowered.diagnostics]
    rightVariable := match rightLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    endLabel := createLabelNode(state)
    patchJumpTarget(state, presentJump, endLabel)
    resultVariable := newVariable(state)
    phiNode := addDataflowNode(state, IROp::Phi, resultVariable, none, none, none, none, 2, none)
    connectOperand(state, payloadVariable, phiNode)
    connectOperand(state, rightVariable, phiNode)
    recordDefinition(state, resultVariable, phiNode)
    return <value: resultVariable, diagnostics: diagnostics>

// A lambda is a nested function value. Its body is lowered inside its own function range; parameter names are fresh variables,
// and the enclosing bindings stay visible so a captured name resolves to the outer variable. The capture set itself is a graph
// derivation (§8.12): the outer variables the nested range uses are exactly the captures, so the `Fnaddr` node needs no list.
fn lowerLambda(state: &mut CompilerState, span: Span, parameters: [Parameter], body: AstNode, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    functionIndex := sequenceCount(state.types.preGraph.functions)
    outerFunction := state.lowering.currentFunction
    state.lowering.currentFunction = functionIndex
    lambdaName := internString(state, "<lambda>")
    // A lambda's result representation is not stated by a declaration here; it is
    // filled by whatever consumes the lambda. Its body exists, which is a fact this
    // site knows.
    state.types.preGraph.functions = [...state.types.preGraph.functions, <
        name: lambdaName
        parameterTypes: []
        returnType: TypeKind::Dyn
        declaration: none
        genericNames: []
        labels: []
        builtin: false
        bodiless: false
        span: span
    >]
    state.types.preGraph.signatureOfFunction = [...state.types.preGraph.signatureOfFunction, signatureOfParameters(state, parameters, none)]
    beginFunctionDataflow(state, functionIndex)
    lambdaEnvironment: IntMap, mut = *environment
    bindings: [ParameterBinding], mut = []
    for parameter in parameters:
        parameterVariable := newVariable(state)
        markVariableBinding(state, parameterVariable)
        lambdaEnvironment = intMapPut(lambdaEnvironment, parameter.name, parameterVariable)
        bindings = [...bindings, <name: parameter.name, variable: parameterVariable>]
    recordFunctionParameters(state, functionIndex, bindings)
    recordParameterTypes(state, functionIndex, bindings)
    // A lambda is a function: it has its own completion, its own error sink and its own error return. A dynamic call site can then
    // unwrap its `Outcome` like any other call, instead of the error frame depending on where the lambda happened to be written.
    pushErrorSink(state, 0)
    bodyLowered := lowerExpression(state, body, &mut lambdaEnvironment)
    match bodyLowered.value:
        | none => emitLambdaReturn(state, none)
        | found => emitLambdaReturn(state, found)
    sink := popErrorSink(state)
    lambdaDiagnostics := [...bodyLowered.diagnostics, ...emitErrorReturnBlock(state, sink)]
    state.lowering.currentFunction = outerFunction
    endFunctionDataflow(state, functionIndex)
    functionVariable := newVariable(state)
    addressNode := addDataflowNode(state, IROp::Fnaddr, functionVariable, functionIndex, none, none, none, none, none)
    recordDefinition(state, functionVariable, addressNode)
    return <value: functionVariable, diagnostics: lambdaDiagnostics>

// `@addr(x)` is a reference; `@comptime(e)` is transparent because compile-time evaluation is automatic. The metadata queries
// (`@sizeOf`, `@typeInfo`, ...) need the type layer to have a value to answer with, so they are reported rather than guessed.
fn lowerPrimitive(state: &mut CompilerState, span: Span, kind: PrimitiveKind, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    return match kind:
        | PrimitiveKind::Addr =>
            match sequenceCount(arguments):
                | 0 => <value: none, diagnostics: [unsupportedDiagnostic(span, "addr without an argument")]>
                | _ => lowerAddressOf(state, arguments[0], environment)
        | PrimitiveKind::Comptime =>
            match sequenceCount(arguments):
                | 0 => <value: none, diagnostics: [unsupportedDiagnostic(span, "comptime without an argument")]>
                | _ => lowerExpression(state, arguments[0], environment)
        | _ =>
            return lowerTypeQuery(state, span, kind, arguments, environment)

fn lowerAddressOf(state: &mut CompilerState, operand: AstNode, environment: &mut IntMap) -> Lowered:
    operandLowered := lowerExpression(state, operand, environment)
    operandVariable := match operandLowered.value:
        | none => return <value: none, diagnostics: operandLowered.diagnostics>
        | found => found
    referenceVariable := newVariable(state)
    referenceNode := addDataflowNode(state, IROp::Ref, referenceVariable, operandVariable, none, none, none, none, none)
    recordDefinition(state, referenceVariable, referenceNode)
    connectOperand(state, operandVariable, referenceNode)
    return <value: referenceVariable, diagnostics: operandLowered.diagnostics>

// `f >| g` produces a function value whose call order is `g` after `f`. The result is a `Compose` node; which functions it calls
// is the dynamic call relation the node carries, not something lowering decides.
fn lowerCompose(state: &mut CompilerState, left: AstNode, right: AstNode, environment: &mut IntMap) -> Lowered:
    leftLowered := lowerExpression(state, left, environment)
    rightLowered := lowerExpression(state, right, environment)
    diagnostics: [Diagnostic], mut = [...leftLowered.diagnostics, ...rightLowered.diagnostics]
    leftVariable := match leftLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    rightVariable := match rightLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    composedVariable := newVariable(state)
    composeNode := addDataflowNode(state, IROp::Compose, composedVariable, leftVariable, rightVariable, none, none, none, none)
    recordDefinition(state, composedVariable, composeNode)
    connectOperand(state, leftVariable, composeNode)
    connectOperand(state, rightVariable, composeNode)
    return <value: composedVariable, diagnostics: diagnostics>

// An interpolated string (§9.9): each part becomes text and the parts concatenate. A hole part goes through `Format`, which records
// the default text representation (built-in, or the `Printable` contract) or the written specifier, so rendering stays a property
// of the graph rather than an assumption here.
fn lowerInterpolation(state: &mut CompilerState, span: Span, parts: [InterpPart], environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    diagnostics: [Diagnostic], mut = []
    accumulated: int?, mut = none
    for part in parts:
        piece := match part.expression:
            | AstNode::String(<span: partSpan, text: text>) =>
                match part.format:
                    | none => stringConstantVariable(state, text)
                    | specifier =>
                        literalVariable := stringConstantVariable(state, text)
                        formatValue(state, literalVariable, part.format)
            | _ =>
                valueLowered := lowerExpression(state, part.expression, environment)
                diagnostics = [...diagnostics, ...valueLowered.diagnostics]
                match valueLowered.value:
                    | none => return <value: none, diagnostics: diagnostics>
                    | found => formatValue(state, found, part.format)
        accumulated = match accumulated:
            | none => piece
            | existing => concatValues(state, existing, piece)
    text := match accumulated:
        | none => stringConstantVariable(state, internString(state, ""))
        | found => found
    return <value: text, diagnostics: diagnostics>

fn stringConstantVariable(state: &mut CompilerState, textIndex: int) -> int:
    stringVariable := newVariable(state)
    stringNode := addDataflowNode(state, IROp::ConstString, stringVariable, textIndex, none, none, none, none, none)
    recordDefinition(state, stringVariable, stringNode)
    return stringVariable

// The `Format` node: the value in operand 1, the format code in the auxiliary slot, and a padding width or digit count in operand 2
// when the specifier has one.
fn formatValue(state: &mut CompilerState, valueVariable: int, format: FormatSpec?) -> int:
    amount := formatAmount(format)
    amountVariable := match amount:
        | none => none
        | found => constantVariableFor(state, found)
    formattedVariable := newVariable(state)
    formatNode := addDataflowNode(state, IROp::Format, formattedVariable, valueVariable, amountVariable, none, none, none, none)
    state.hdfg.nodes = replaceItem(state.hdfg.nodes, formatNode, state.hdfg.nodes[formatNode]... {format: format})
    recordDefinition(state, formattedVariable, formatNode)
    connectOperand(state, valueVariable, formatNode)
    connectOperand(state, amountVariable, formatNode)
    return formattedVariable

// ── loops ──

fn pushLoopFrame(state: &mut CompilerState):
    state.lowering.loopStack = [...state.lowering.loopStack, <breakJumps: [], nextJumps: []>]

fn popLoopFrame(state: &mut CompilerState) -> LoopFrame?:
    frameCount := sequenceCount(state.lowering.loopStack)
    match frameCount:
        | 0 => return none
        | _ => next
    frame := state.lowering.loopStack[frameCount - 1]
    remaining: [LoopFrame], mut = []
    index: int, mut = 0
    while index < frameCount - 1:
        remaining = [...remaining, state.lowering.loopStack[index]]
        index += 1
    state.lowering.loopStack = remaining
    return frame

fn replaceLoopFrame(state: &mut CompilerState, frame: LoopFrame):
    frameCount := sequenceCount(state.lowering.loopStack)
    match frameCount:
        | 0 => return
        | _ => next
    remaining: [LoopFrame], mut = []
    index: int, mut = 0
    while index < frameCount - 1:
        remaining = [...remaining, state.lowering.loopStack[index]]
        index += 1
    state.lowering.loopStack = [...remaining, frame]

// A `break` or `next` inside a loop: both are jumps whose target the loop patches once its labels are placed. `whole` is 1 for
// `break` and 0 for `next`.
fn lowerLoopExit(state: &mut CompilerState, span: Span, whole: int) -> Lowered:
    state.lowering.currentSpan = span
    frame := match sequenceCount(state.lowering.loopStack):
        | 0 => return <value: none, diagnostics: [unsupportedDiagnostic(span, "a loop exit outside a loop")]>
        | _ => next
    jumpNode := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    top := state.lowering.loopStack[sequenceCount(state.lowering.loopStack) - 1]
    updated := match whole:
        | 1 => <breakJumps: [...top.breakJumps, jumpNode], nextJumps: top.nextJumps>
        | _ => <breakJumps: top.breakJumps, nextJumps: [...top.nextJumps, jumpNode]>
    replaceLoopFrame(state, updated)
    return <value: none, diagnostics: []>

// `loop`: the body repeats until `break`.
fn lowerLoop(state: &mut CompilerState, body: AstNode, environment: &mut IntMap) -> Lowered:
    bodyLabel := createLabelNode(state)
    pushLoopFrame(state)
    bodyLowered := lowerExpression(state, body, environment)
    frame := popLoopFrame(state)
    backJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    patchJumpTarget(state, backJump, bodyLabel)
    breakLabel := createLabelNode(state)
    match frame:
        | none => next
        | found =>
            for jumpNode in found.breakJumps:
                patchJumpTarget(state, jumpNode, breakLabel)
            for jumpNode in found.nextJumps:
                patchJumpTarget(state, jumpNode, bodyLabel)
    return <value: none, diagnostics: bodyLowered.diagnostics>

// `while`: the condition is re-evaluated before every iteration; `next` targets the condition.
fn lowerWhile(state: &mut CompilerState, span: Span, condition: AstNode, body: AstNode, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    conditionLabel := createLabelNode(state)
    pushLoopFrame(state)
    conditionLowered := lowerExpression(state, condition, environment)
    diagnostics: [Diagnostic], mut = conditionLowered.diagnostics
    dispatchCondition := match conditionLowered.value:
        | none => constantVariableFor(state, 0)
        | found => found
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, dispatchCondition, firstCase, 2, none, none, none)
    bodyLabel := createLabelNode(state)
    bodyLowered := lowerExpression(state, body, environment)
    diagnostics = [...diagnostics, ...bodyLowered.diagnostics]
    backJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    patchJumpTarget(state, backJump, conditionLabel)
    frame := popLoopFrame(state)
    exitLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase, bodyLabel)
    patchCaseTarget(state, firstCase + 1, exitLabel)
    match frame:
        | none => next
        | found =>
            for jumpNode in found.breakJumps:
                patchJumpTarget(state, jumpNode, exitLabel)
            for jumpNode in found.nextJumps:
                patchJumpTarget(state, jumpNode, conditionLabel)
    return <value: none, diagnostics: diagnostics>

// `for` over the iteration protocol (§10.3): the source is evaluated once, `IterStart` makes an iterator, and each round asks
// `IterNext` whether an element exists, reads it with `IterValue`, binds the iteration pattern, and runs the body. The same shape
// covers ranges, sequences, strings (one Unicode scalar per element), mappings (each element is a `(key, value)` pair), and user
// `Iterable` sources, because the protocol is the source's own definition rather than a shape this pass guesses.
fn lowerFor(state: &mut CompilerState, span: Span, pattern: PatternNode, source: AstNode, body: AstNode, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    diagnostics: [Diagnostic], mut = []
    sourceLowered := lowerExpression(state, source, environment)
    diagnostics = [...diagnostics, ...sourceLowered.diagnostics]
    sourceVariable := match sourceLowered.value:
        | none => return <value: none, diagnostics: [...diagnostics, unsupportedDiagnostic(span, "an iteration source that produces no value")]>
        | found => found
    // Iteration reads a sequence's element storage and its length, so the source
    // must be one. A byte buffer is not: reporting is better than iterating the
    // wrong bytes.
    match shapeOfVariable(state, sourceVariable):
        | ValueShape::Text => return <value: none, diagnostics: [...diagnostics, unsupportedDiagnostic(span, "iterating a byte buffer")]>
        | _ => next
    iteratorVariable := newVariable(state)
    startNode := addDataflowNode(state, IROp::IterStart, iteratorVariable, sourceVariable, none, none, none, none, none)
    recordDefinition(state, iteratorVariable, startNode)
    connectOperand(state, sourceVariable, startNode)
    loopStartLabel := createLabelNode(state)
    pushLoopFrame(state)
    hasNextVariable := newVariable(state)
    nextNode := addDataflowNode(state, IROp::IterNext, hasNextVariable, iteratorVariable, none, none, none, none, none)
    recordDefinition(state, hasNextVariable, nextNode)
    connectOperand(state, iteratorVariable, nextNode)
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, hasNextVariable, firstCase, 2, none, none, none)
    bodyLabel := createLabelNode(state)
    elementVariable := newVariable(state)
    valueNode := addDataflowNode(state, IROp::IterValue, elementVariable, iteratorVariable, none, none, none, none, none)
    recordDefinition(state, elementVariable, valueNode)
    connectOperand(state, iteratorVariable, valueNode)
    // The iteration variable has the source's element representation, which is
    // what lets an element that is itself a sequence be indexed in the body.
    writeShapeOfVariable(state, elementVariable, iterationElementShape(state, sourceVariable))
    bound := bindIterationPattern(state, pattern, elementVariable, *environment)
    diagnostics = [...diagnostics, ...bound.diagnostics]
    bodyEnvironment: IntMap, mut = bound.environment
    bodyLowered := lowerExpression(state, body, &mut bodyEnvironment)
    diagnostics = [...diagnostics, ...bodyLowered.diagnostics]
    backJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    patchJumpTarget(state, backJump, loopStartLabel)
    frame := popLoopFrame(state)
    exitLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase, bodyLabel)
    patchCaseTarget(state, firstCase + 1, exitLabel)
    match frame:
        | none => next
        | found =>
            for jumpNode in found.breakJumps:
                patchJumpTarget(state, jumpNode, exitLabel)
            for jumpNode in found.nextJumps:
                patchJumpTarget(state, jumpNode, loopStartLabel)
    return <value: none, diagnostics: diagnostics>

// The representation of the elements a `for` yields.
fn iterationElementShape(state: &CompilerState, sourceVariable: int) -> ValueShape:
    return match shapeOfVariable(state, sourceVariable):
        | ValueShape::SequenceOf(<element: element>) => elementValueShape(element)
        | _ => ValueShape::Unknown

// The bindings an iteration pattern contributes. §10.3 restricts iteration patterns to the irrefutable subset, so the pattern's
// own condition is ignored; its bindings are the loop body's environment.
fn bindIterationPattern(state: &mut CompilerState, pattern: PatternNode, valueVariable: int, environment: IntMap) -> <environment: IntMap, diagnostics: [Diagnostic]>:
    match pattern:
        | PatternNode::Bind(<span: patternSpan, name: name>) =>
            markVariableBinding(state, valueVariable)
            return <environment: intMapPut(environment, name, valueVariable), diagnostics: []>
        | PatternNode::Wildcard(<span: patternSpan>) =>
            return <environment: environment, diagnostics: []>
        | _ =>
            tested := lowerPatternCondition(state, pattern, valueVariable, environment)
            return <environment: tested.environment, diagnostics: tested.diagnostics>

// ── if ──

// An `if`: a boolean dispatch whose rows are the then branch and the else branch. Both the procedural form (`:` blocks) and the
// result form (`=>` values) lower the same way; the branches' values, when both exist, merge through a Phi.
//
// A conditional binding (§10.2) has two tests, in order: the optional's tag (present?) and then the pattern on the unwrapped
// payload. The payload read happens after the presence test, so an absent optional is never read.
fn lowerIf(state: &mut CompilerState, span: Span, condition: AstNode, binding: PatternNode?, thenBranch: AstNode, elseBranch: AstNode?, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    diagnostics: [Diagnostic], mut = []
    thenEnvironment: IntMap, mut = *environment
    thenRows: [int], mut = []
    elseRows: [int], mut = []
    match binding:
        | none =>
            conditionLowered := lowerExpression(state, condition, environment)
            diagnostics = [...diagnostics, ...conditionLowered.diagnostics]
            dispatchCondition := match conditionLowered.value:
                | none => constantVariableFor(state, 0)
                | found => found
            firstCase := reserveCaseRows(state, 1, 2)
            addDataflowNode(state, IROp::Match, none, dispatchCondition, firstCase, 2, none, none, none)
            thenRows = [...thenRows, firstCase]
            elseRows = [...elseRows, firstCase + 1]
        | present =>
            valueLowered := lowerExpression(state, condition, environment)
            diagnostics = [...diagnostics, ...valueLowered.diagnostics]
            subjectVariable := match valueLowered.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            presenceCondition := optionalPresenceTest(state, subjectVariable)
            presenceCase := reserveCaseRows(state, 1, 2)
            patternEntryLabel := createLabelNode(state)
            addDataflowNode(state, IROp::Match, none, presenceCondition, presenceCase, 2, none, none, none)
            patchCaseTarget(state, presenceCase, patternEntryLabel)
            elseRows = [...elseRows, presenceCase + 1]
            payloadVariable := optionalPayloadOf(state, subjectVariable)
            tested := lowerPatternCondition(state, present, payloadVariable, *environment)
            diagnostics = [...diagnostics, ...tested.diagnostics]
            patternCondition := match tested.possible:
                | false => constantVariableFor(state, 0)
                | true =>
                    match tested.condition:
                        | none => constantVariableFor(state, 1)
                        | found => found
            patternCase := reserveCaseRows(state, 1, 2)
            addDataflowNode(state, IROp::Match, none, patternCondition, patternCase, 2, none, none, none)
            thenRows = [...thenRows, patternCase]
            elseRows = [...elseRows, patternCase + 1]
            thenEnvironment = tested.environment
    thenLabel := createLabelNode(state)
    for row in thenRows:
        patchCaseTarget(state, row, thenLabel)
    thenLowered := lowerExpression(state, thenBranch, &mut thenEnvironment)
    diagnostics = [...diagnostics, ...thenLowered.diagnostics]
    thenJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    elseLabel := createLabelNode(state)
    for row in elseRows:
        patchCaseTarget(state, row, elseLabel)
    elseBranchLowered := lowerOptionalBranch(state, elseBranch, *environment)
    diagnostics = [...diagnostics, ...elseBranchLowered.diagnostics]
    ifEndLabel := createLabelNode(state)
    patchJumpTarget(state, thenJump, ifEndLabel)
    thenValue := thenLowered.value
    thenForks := branchNeverCompletes(thenBranch)
    elseValue := elseBranchLowered.value
    elseForks := match elseBranch:
        | none => false
        | present => branchNeverCompletes(present)
    match thenValue:
        | none =>
            // A branch that always returns contributes no value and no completion, so the other branch's value is the if's
            // value; there is no merge to build.
            match elseValue:
                | none => return <value: none, diagnostics: diagnostics>
                | found =>
                    match thenForks:
                        | true => return <value: found, diagnostics: diagnostics>
                        | false => return <value: none, diagnostics: diagnostics>
        | found =>
            match elseValue:
                | none =>
                    match elseForks:
                        | true => return <value: found, diagnostics: diagnostics>
                        | false => next
                    hasElseBranch := match elseBranch:
                        | none => false
                        | present => true
                    if hasElseBranch == false:
                        // A value that carries nothing makes the `if` a statement: an `if`
                        // whose branch ends in a unit-valued call needs no else. A call's
                        // result row is assigned after lowering, so an untyped value is
                        // treated as nothing here rather than demanding a fabricated else.
                        unitOutput := match operandTypeRow(state, found):
                            | none => true
                            | row => row == baseTypeRow(state, BaseTypeKind::Unit)
                        if unitOutput == false:
                            diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "a result if needs an else branch", span)]
                    return <value: none, diagnostics: diagnostics>
                | other =>
                    resultVariable := newVariable(state)
                    phiNode := addDataflowNode(state, IROp::Phi, resultVariable, none, none, none, none, 2, none)
                    connectOperand(state, found, phiNode)
                    connectOperand(state, other, phiNode)
                    recordDefinition(state, resultVariable, phiNode)
                    return <value: resultVariable, diagnostics: diagnostics>

// Whether a branch can never complete normally: it ends in `return`. Such a branch supplies no value to the if's Phi and no
// control flow to its merge label.
fn branchNeverCompletes(branch: AstNode) -> bool:
    return match branch:
        | AstNode::Return(<span: branchSpan, value: value>) => true
        | AstNode::Block(<span: blockSpan, statements: statements>) =>
            match sequenceCount(statements):
                | 0 => false
                | count => branchNeverCompletes(statements[count - 1])
        | _ => false

fn lowerOptionalBranch(state: &mut CompilerState, branch: AstNode?, environment: IntMap) -> <value: int?, diagnostics: [Diagnostic]>:
    return match branch:
        | none => <value: none, diagnostics: []>
        | present =>
            branchEnvironment: IntMap, mut = environment
            lowered := lowerExpression(state, present, &mut branchEnvironment)
            <value: lowered.value, diagnostics: lowered.diagnostics>

// The presence test of a `T?`: its tag differs from the `none` singleton's tag, which is 0.
fn optionalPresenceTest(state: &mut CompilerState, subjectVariable: int) -> int:
    tagVariable := newVariable(state)
    tagNode := addDataflowNode(state, IROp::LoadEnumTag, tagVariable, subjectVariable, none, none, none, none, none)
    recordDefinition(state, tagVariable, tagNode)
    connectOperand(state, subjectVariable, tagNode)
    noneTag := constantVariableFor(state, 0)
    return compareVariables(state, tagVariable, noneTag, BinOp::Ne)

// The present value of a `T?`: payload slot 0.
fn optionalPayloadOf(state: &mut CompilerState, subjectVariable: int) -> int:
    return loadSlotOf(state, subjectVariable, 0)

fn lowerMatch(state: &mut CompilerState, span: Span, scrutinee: AstNode, arms: [MatchArm], exhaustive: bool, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    scrutineeLowered := lowerExpression(state, scrutinee, environment)
    diagnostics: [Diagnostic], mut = scrutineeLowered.diagnostics
    scrutineeVariable := match scrutineeLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    expandedArms: [MatchArm], mut = []
    // Rebuilding an arm copies its pattern into a new record; when no arm carries
    // alternatives there is nothing to expand, so the arms are used as parsed
    // instead of being copied.
    if armsCarryAlternatives(arms):
        diagnostics = [...diagnostics, ...expandOrArms(arms, &mut expandedArms)]
    else:
        expandedArms = arms
    coverage := analyzeCoverage(state, expandedArms)
    segmented := lowerSegmentedMatch(state, span, scrutineeVariable, expandedArms, exhaustive, coverage, environment)
    diagnostics = [...diagnostics, ...segmented.diagnostics]
    return <value: segmented.value, diagnostics: diagnostics>

// One arm as the structural lowering sees it: its pattern test, and its direct case row when the pattern can be one.
type ArmPlan = <
    arm: MatchArm
    tested: ConditionedPattern
    direct: DirectCase?
    guarded: bool
    guardGroup: bool
>

// A match lowered as one or more dispatch tables.
//
// Every arm gets one row: a direct row when its pattern is directly encodable, a `Predicate` row holding its condition variable
// otherwise. A guard ends a segment: the guard is evaluated at the arm's label, and when it fails control must resume with the
// arms after it, so those arms start a new table whose entry label the guard's false jump targets. Without guards the whole match
// is one table.
fn lowerSegmentedMatch(state: &mut CompilerState, span: Span, scrutineeVariable: int, arms: [MatchArm], exhaustive: bool, coverage: MatchCoverage, environment: &mut IntMap) -> Lowered:
    diagnostics: [Diagnostic], mut = []
    plans: [ArmPlan], mut = []
    for arm in arms:
        tested := lowerPatternCondition(state, arm.pattern, scrutineeVariable, *environment)
        diagnostics = [...diagnostics, ...tested.diagnostics]
        guarded := match arm.guard:
            | none => false
            | present => true
        guardGroup := match arm.body:
            | AstNode::GuardGroup(<span: groupSpan, arms: guardArms>) => true
            | _ => false
        plans = [...plans, <arm: arm, tested: tested, direct: directCaseOf(state, arm.pattern), guarded: guarded, guardGroup: guardGroup>]
    // §10.13 refinement: once an unguarded `none` arm has excluded the absence branch, a later plain binding matches the present
    // value, so it binds the unwrapped payload rather than the whole `T?`.
    refineFlags: [int], mut = []
    noneExcluded: int, mut = 0
    for plan in plans:
        refineFlags = [...refineFlags, noneExcluded]
        patternIsNone := match plan.arm.pattern:
            | PatternNode::None(<span: patternSpan>) => true
            | _ => false
        if patternIsNone && armIsUnconditionallyCovering(state, plan.arm) == 1:
            noneExcluded = 1
    rowFlags := match coverage.exhaustive:
        | true => 1
        | false => 0
    armCount := sequenceCount(plans)
    armValues: [int], mut = []
    jumpNodes: [int], mut = []
    armIndex: int, mut = 0
    fallthroughLabel: int?, mut = none
    while armIndex < armCount:
        segmentStart := armIndex
        segmentEnd: int, mut = armIndex
        while segmentEnd < armCount:
            segmentEnd += 1
            if plans[segmentEnd - 1].guarded || plans[segmentEnd - 1].guardGroup:
                break
        lastPlan := plans[segmentEnd - 1]
        segmentHasDefault := match lastPlan.direct:
            | none => false
            | found =>
                match found.kind:
                    | MatchCaseKind::Default => true
                    | _ => false
        rowCount := match segmentHasDefault:
            | true => segmentEnd - segmentStart
            | false => segmentEnd - segmentStart + 1
        firstCase := reserveCaseRows(state, rowFlags, rowCount)
        addDataflowNode(state, IROp::Match, none, scrutineeVariable, firstCase, rowCount, none, none, none)
        armLabels: [int], mut = []
        pendingJumps: [int], mut = []
        guardFalseRows: [int], mut = []
        planIndex: int, mut = segmentStart
        while planIndex < segmentEnd:
            plan := plans[planIndex]
            armLabel := createLabelNode(state)
            armLabels = [...armLabels, armLabel]
            armEnvironment := armBindingEnvironment(state, plan, scrutineeVariable, *environment, refineFlags[planIndex])
            if plan.guarded:
                guardedTest := lowerGuardCondition(state, plan.arm.guard, armEnvironment)
                diagnostics = [...diagnostics, ...guardedTest.diagnostics]
                guardConditionValue := match guardedTest.possible:
                    | true =>
                        match guardedTest.condition:
                            | none => constantVariableFor(state, 1)
                            | found => found
                    | false => constantVariableFor(state, 0)
                guardFirst := reserveCaseRows(state, rowFlags, 2)
                guardBodyLabel := createLabelNode(state)
                guardFalseRows = [...guardFalseRows, guardFirst + 1]
                addDataflowNode(state, IROp::Match, none, guardConditionValue, guardFirst, 2, none, none, none)
                patchCaseRow(state, guardFirst, 1, guardBodyLabel)
                body := lowerBareArmBody(state, plan.arm, armEnvironment)
                diagnostics = [...diagnostics, ...body.diagnostics]
                armValues = [...armValues, ...body.values]
                jumpNodes = [...jumpNodes, ...body.matchEndJumps]
                bodyJump := match body.noMatchJump:
                    | none => []
                    | found => [found]
                pendingJumps = [...pendingJumps, ...bodyJump]
            else:
                body := lowerBareArmBody(state, plan.arm, armEnvironment)
                diagnostics = [...diagnostics, ...body.diagnostics]
                armValues = [...armValues, ...body.values]
                jumpNodes = [...jumpNodes, ...body.matchEndJumps]
                bodyJump := match body.noMatchJump:
                    | none => []
                    | found => [found]
                pendingJumps = [...pendingJumps, ...bodyJump]
            planIndex += 1
        row: int, mut = firstCase
        labelIndex: int, mut = 0
        while labelIndex < segmentEnd - segmentStart:
            plan := plans[segmentStart + labelIndex]
            match plan.direct:
                | none =>
                    conditionVariable := match plan.tested.possible:
                        | false => constantVariableFor(state, 0)
                        | true =>
                            match plan.tested.condition:
                                | none => constantVariableFor(state, 1)
                                | found => found
                    patchPredicateCaseRow(state, row, conditionVariable, armLabels[labelIndex])
                | found => patchTypedCaseRow(state, row, found, armLabels[labelIndex])
            row += 1
            labelIndex += 1
        nextEntry: int?, mut = none
        if segmentEnd < armCount:
            entryLabel := createLabelNode(state)
            nextEntry = entryLabel
        else:
            endOfMatch := createLabelNode(state)
            fallthroughLabel = endOfMatch
            nextEntry = endOfMatch
        resolvedEntry := match nextEntry:
            | none => 0
            | found => found
        for pendingJump in pendingJumps:
            patchJumpTarget(state, pendingJump, resolvedEntry)
        for guardFalseRow in guardFalseRows:
            patchCaseTarget(state, guardFalseRow, resolvedEntry)
        if segmentHasDefault == false:
            patchDefaultCaseRow(state, row, resolvedEntry)
        armIndex = segmentEnd
    // The fallthrough block: a fully covered match cannot reach it; a partial `match?` reaches it carrying `none`.
    finalFallthrough := match fallthroughLabel:
        | none => createLabelNode(state)
        | found => found
    if coverage.exhaustive == true:
        addDataflowNode(state, IROp::Unreachable, none, none, none, none, none, none, none)
    else:
        if exhaustive == true:
            diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "match may not cover " + coverage.uncoveredText, span)]
            addDataflowNode(state, IROp::Unreachable, none, none, none, none, none, none, none)
        else:
            absent := noneValueVariable(state)
            match absent:
                | none => diagnostics = [...diagnostics, unsupportedDiagnostic(span, "a match? when no enum declares a none variant")]
                | found => armValues = [...armValues, found]
    matchEndLabel := createLabelNode(state)
    for jumpNode in jumpNodes:
        patchJumpTarget(state, jumpNode, matchEndLabel)
    matchResultVariable := newVariable(state)
    phiNode := addDataflowNode(state, IROp::Phi, matchResultVariable, none, none, none, none, sequenceCount(armValues), none)
    for armValue in armValues:
        connectOperand(state, armValue, phiNode)
    recordDefinition(state, matchResultVariable, phiNode)
    return <value: matchResultVariable, diagnostics: diagnostics>

// A row's target, patched while keeping what the row decides.
fn patchCaseTarget(state: &mut CompilerState, rowIndex: int, targetNode: int):
    row := state.hdfg.cases[rowIndex]
    updated := <value: row.value, kind: row.kind, stringIndex: row.stringIndex, target: targetNode, flags: row.flags>
    state.hdfg.cases = replaceItem(state.hdfg.cases, rowIndex, updated)

// One arm's body without its label: a plain expression or a guard group, plus the jumps the body contributes.
type BareBody = <
    values: [int]
    matchEndJumps: [int]
    noMatchJump: int?
    diagnostics: [Diagnostic]
>

fn lowerBareArmBody(state: &mut CompilerState, arm: MatchArm, environment: IntMap) -> BareBody:
    return match arm.body:
        | AstNode::GuardGroup(<span: groupSpan, arms: guardArms>) =>
            grouped := lowerGuardGroupBody(state, guardArms, environment)
            <values: grouped.values, matchEndJumps: grouped.matchEndJumps, noMatchJump: grouped.noMatchJump, diagnostics: grouped.diagnostics>
        | _ =>
            armEnvironment: IntMap, mut = environment
            bodyLowered := lowerExpression(state, arm.body, &mut armEnvironment)
            values: [int] = match bodyLowered.value:
                | none => []
                | found => [found]
            jumpNode := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
            <values: values, matchEndJumps: [jumpNode], noMatchJump: none, diagnostics: bodyLowered.diagnostics>

type GuardGroupEmission = <
    values: [int]
    matchEndJumps: [int]
    noMatchJump: int
    diagnostics: [Diagnostic]
>

fn lowerGuardGroupBody(state: &mut CompilerState, guardArms: [GuardArm], environment: IntMap) -> GuardGroupEmission:
    values: [int], mut = []
    matchEndJumps: [int], mut = []
    diagnostics: [Diagnostic], mut = []
    for guardArm in guardArms:
        armEnvironment: IntMap, mut = environment
        conditionLowered := lowerExpression(state, guardArm.condition, &mut armEnvironment)
        diagnostics = [...diagnostics, ...conditionLowered.diagnostics]
        conditionVariable := match conditionLowered.value:
            | none => constantVariableFor(state, 0)
            | found => found
        firstCase := reserveCaseRows(state, 0, 2)
        guardBodyLabel := createLabelNode(state)
        addDataflowNode(state, IROp::Match, none, conditionVariable, firstCase, 2, none, none, none)
        bodyLowered := lowerExpression(state, guardArm.body, &mut armEnvironment)
        diagnostics = [...diagnostics, ...bodyLowered.diagnostics]
        bodyValues := match bodyLowered.value:
            | none => []
            | found => [found]
        values = [...values, ...bodyValues]
        jumpNode := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
        matchEndJumps = [...matchEndJumps, jumpNode]
        nextConditionLabel := createLabelNode(state)
        patchCaseRow(state, firstCase, 1, guardBodyLabel)
        patchCaseRow(state, firstCase + 1, 0, nextConditionLabel)
    noMatchJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    return <values: values, matchEndJumps: matchEndJumps, noMatchJump: noMatchJump, diagnostics: diagnostics>

// An or-pattern anywhere in an arm's pattern becomes several arms, one per alternative, sharing the guard and body. The expansion
// is recursive: `V(A(x) | B(x), y)` yields `V(A(x), y)` and `V(B(x), y)`. Each expanded arm carries one alternative's bindings, so
// the binding of an alternative only exists in the arm where that alternative matched.


fn patternKindCode(pattern: PatternNode) -> int:
    return match pattern:
        | PatternNode::Wildcard(<span: patternSpan>) => 0
        | PatternNode::Bind(<span: patternSpan, name: name>) => 1
        | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) => 2
        | PatternNode::Tuple(<span: patternSpan, elements: elements>) => 3
        | PatternNode::Relation(<span: patternSpan, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) => 4
        | PatternNode::Typed(<span: patternSpan, pattern: inner, type: annotation>) => 5
        | PatternNode::Alias(<span: patternSpan, pattern: inner, name: name>) => 6
        | PatternNode::Or(<span: patternSpan, alternatives: alternatives>) => 7
        | _ => 8

// Whether any arm's pattern contains an or-pattern that expansion would split.
// A top-level or-pattern is the only shape this pass can split today; anything
// nested is left to the pattern test, which reports what it cannot handle.
fn armsCarryAlternatives(arms: [MatchArm]) -> bool:
    for arm in arms:
        match arm.pattern:
            | PatternNode::Or(<span: patternSpan, alternatives: alternatives>) => return true
            | _ => next
    return false

fn expandOrArms(arms: [MatchArm], into: &mut [MatchArm]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for arm in arms:
        problem := orBindingProblem(arm.pattern)
        match problem:
            | none => next
            | message =>
                diagnostics = [...diagnostics, unsupportedDiagnostic(arm.span, message)]
        for alternativePattern in expandPatternAlternatives(arm.pattern):
            into = [...into, <span: arm.span, pattern: alternativePattern, guard: arm.guard, body: arm.body>]
    return diagnostics

// §10.12: the alternatives of an or-pattern bind the same set of names. Expansion can only preserve that if the sets are equal,
// so an or-pattern that binds different names in different alternatives is reported before it is expanded into arms whose bodies
// would see different bindings.
fn orBindingProblem(pattern: PatternNode) -> string?:
    return match pattern:
        | PatternNode::Or(<span: patternSpan, alternatives: alternatives>) =>
            whenEmptyProblem(alternatives)
        | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) =>
            nestedOrProblem(payload)
        | PatternNode::Tuple(<span: patternSpan, elements: elements>) =>
            nestedOrProblem(elements)
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) =>
            orBindingProblem(innerPattern)
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) =>
            orBindingProblem(innerPattern)
        | PatternNode::Range(<span: patternSpan, start: rangeStart, end: rangeEnd, inclusive: inclusive>) =>
            match orBindingProblem(rangeStart):
                | none => orBindingProblem(rangeEnd)
                | problem => problem
        | _ => none

fn whenEmptyProblem(alternatives: [PatternNode]) -> string?:
    baseline := patternBindingNames(alternatives[0])
    for alternative in alternatives:
        if sameBindingSets(baseline, patternBindingNames(alternative)) == false:
            return "an or-pattern whose alternatives bind different names"
    for alternative in alternatives:
        nested := orBindingProblem(alternative)
        match nested:
            | none => next
            | problem => return problem
    return none

fn nestedOrProblem(patterns: [PatternNode]) -> string?:
    for pattern in patterns:
        nested := orBindingProblem(pattern)
        match nested:
            | none => next
            | problem => return problem
    return none

fn sameBindingSets(left: [int], right: [int]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    for name in left:
        if containsName(right, name) == false:
            return false
    return true

fn containsName(names: [int], name: int) -> bool:
    for candidate in names:
        if candidate == name:
            return true
    return false

fn patternBindingNames(pattern: PatternNode) -> [int]:
    return match pattern:
        | PatternNode::Bind(<span: patternSpan, name: name>) => [name]
        | PatternNode::Or(<span: patternSpan, alternatives: alternatives>) => unionBindingNames(alternatives)
        | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) => unionBindingNames(payload)
        | PatternNode::Tuple(<span: patternSpan, elements: elements>) => unionBindingNames(elements)
        | PatternNode::Relation(<span: patternSpan, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) => fieldBindingNames(fieldPatterns, rest)
        | PatternNode::Mapping(<span: patternSpan, entries: entries, rest: rest>) => entryBindingNames(entries, rest)
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) => patternBindingNames(innerPattern)
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) => [...patternBindingNames(innerPattern), name]
        | PatternNode::Rest(<span: patternSpan, name: name>) => [name]
        | PatternNode::Range(<span: patternSpan, start: rangeStart, end: rangeEnd, inclusive: inclusive>) => patternBindingNames(rangeStart)
        | _ => []

fn unionBindingNames(patterns: [PatternNode]) -> [int]:
    names: [int], mut = []
    for pattern in patterns:
        names = [...names, ...patternBindingNames(pattern)]
    return names

fn fieldBindingNames(fieldPatterns: [PatternNode], rest: RestBinding?) -> [int]:
    names: [int], mut = []
    for subPattern in fieldPatterns:
        names = [...names, ...patternBindingNames(subPattern)]
    match rest:
        | none => next
        | present => names = [...names, present.name]
    return names

fn entryBindingNames(entries: [PatternEntry], rest: RestBinding?) -> [int]:
    names: [int], mut = []
    for entry in entries:
        names = [...names, ...patternBindingNames(entry.pattern)]
    match rest:
        | none => next
        | present => names = [...names, present.name]
    return names

// One alternative per combination of or-patterns inside a pattern. Alternatives are expanded where they appear, so a binding
// introduced by an alternative exists only in the arm that can take it.
fn expandPatternAlternatives(pattern: PatternNode) -> [PatternNode]:
    match pattern:
        | PatternNode::Or(<span: patternSpan, alternatives: alternatives>) =>
            expandedAlternatives: [PatternNode], mut = []
            for alternative in alternatives:
                expandedAlternatives = [...expandedAlternatives, ...expandPatternAlternatives(alternative)]
            return expandedAlternatives
        | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) =>
            // A variant with no payload slots is its own only alternative.
            if sequenceCount(payload) == 0:
                return [<span: patternSpan, qualifier: qualifier, name: name, payload: []>]
            // Expand each slot in place. When every slot keeps exactly one
            // alternative the variant is rebuilt once; a slot that genuinely has
            // alternatives needs a product across slots, which this form does not
            // build by nesting sequences (a sequence of sequences does not survive
            // being read back), so the arm is reported instead of being dropped.
            rebuiltParts: [PatternNode], mut = []
            multiple: bool, mut = false
            for part in payload:
                partAlternatives := expandPatternAlternatives(part)
                if sequenceCount(partAlternatives) > 1:
                    multiple = true
                if sequenceCount(partAlternatives) == 0:
                    return []
                rebuiltParts = [...rebuiltParts, partAlternatives[0]]
            if multiple:
                return []
            return [<span: patternSpan, qualifier: qualifier, name: name, payload: rebuiltParts>]
        | PatternNode::Tuple(<span: patternSpan, elements: elements>) =>
            expandedTuples: [PatternNode], mut = []
            for combination in combineAlternatives(elements):
                expandedTuples = [...expandedTuples, <span: patternSpan, elements: combination>]
            return expandedTuples
        | PatternNode::Relation(<span: patternSpan, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) =>
            // Each member contributes its own alternatives. A member that has
            // more than one needs a product across members, which would nest a
            // sequence of sequences; that shape is not built here, so the
            // relation keeps its members as written.
            rebuiltPatterns: [PatternNode], mut = []
            multiple: bool, mut = false
            for subPattern in fieldPatterns:
                alternativesForMember := expandPatternAlternatives(subPattern)
                if sequenceCount(alternativesForMember) > 1:
                    multiple = true
                if sequenceCount(alternativesForMember) == 0:
                    return []
                rebuiltPatterns = [...rebuiltPatterns, alternativesForMember[0]]
            if multiple:
                return []
            return [<span: patternSpan, fieldNames: fieldNames, fieldPatterns: rebuiltPatterns, rest: rest>]
        | PatternNode::Mapping(<span: patternSpan, entries: entries, rest: rest>) =>
            expandedMappings: [PatternNode], mut = []
            for combination in combineAlternatives(entryAlternatives(entries)):
                expandedMappings = [...expandedMappings, <span: patternSpan, entries: entriesWithPatterns(entries, combination), rest: rest>]
            return expandedMappings
        | PatternNode::Range(<span: patternSpan, start: rangeStart, end: rangeEnd, inclusive: inclusive>) =>
            expandedRanges: [PatternNode], mut = []
            for startAlternative in expandPatternAlternatives(rangeStart):
                for endAlternative in expandPatternAlternatives(rangeEnd):
                    expandedRanges = [...expandedRanges, <span: patternSpan, start: startAlternative, end: endAlternative, inclusive: inclusive>]
            return expandedRanges
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) =>
            expandedTyped: [PatternNode], mut = []
            for expandedInner in expandPatternAlternatives(innerPattern):
                expandedTyped = [...expandedTyped, <span: patternSpan, pattern: expandedInner, type: annotation>]
            return expandedTyped
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) =>
            expandedAliases: [PatternNode], mut = []
            for expandedInner in expandPatternAlternatives(innerPattern):
                expandedAliases = [...expandedAliases, <span: patternSpan, pattern: expandedInner, name: name>]
            return expandedAliases
        | _ => [pattern]

// The cartesian product of per-slot alternatives. No slots yields one empty combination, which is the identity of the product.
fn combineAlternatives(slotAlternatives: [[PatternNode]]) -> [[PatternNode]]:
    combinations: [[PatternNode]], mut = [[]]
    for alternativesForSlot in slotAlternatives:
        nextCombinations: [[PatternNode]], mut = []
        for combination in combinations:
            for alternative in alternativesForSlot:
                nextCombinations = [...nextCombinations, [...combination, alternative]]
        combinations = nextCombinations
    return combinations

fn entryAlternatives(entries: [PatternEntry]) -> [[PatternNode]]:
    slotAlternatives: [[PatternNode]], mut = []
    for entry in entries:
        slotAlternatives = [...slotAlternatives, expandPatternAlternatives(entry.pattern)]
    return slotAlternatives

fn entriesWithPatterns(entries: [PatternEntry], patterns: [PatternNode]) -> [PatternEntry]:
    rebuilt: [PatternEntry], mut = []
    position: int, mut = 0
    for entry in entries:
        rebuilt = [...rebuilt, <span: entry.span, key: entry.key, pattern: patterns[position]>]
        position += 1
    return rebuilt

// One dispatch node on a condition variable. A missing condition is "always true": the dispatch still exists so the arm has the
// same shape whether or not it was tested.
// The dispatches before an arm's body: one when there is at most one condition, two when a pattern test is followed by a guard
// test. Returns the guard label when a second dispatch exists, so the caller can patch the rows that reach it.
fn noneValueVariable(state: &mut CompilerState) -> int?:
    lookup := lookupNoneVariant(state)
    facts := match lookup.facts:
        | none => return none
        | found => found
    absentVariable := newVariable(state)
    absentNode := addDataflowNode(state, IROp::MakeEnum, absentVariable, facts.ordinal, none, none, none, facts.declaration, none)
    recordDefinition(state, absentVariable, absentNode)
    return absentVariable

// A guard is a condition in front of the arm; it combines with the pattern's condition by conjunction.
type ConditionedGuard = <
    condition: int?
    possible: bool
    diagnostics: [Diagnostic]
>

fn lowerGuardCondition(state: &mut CompilerState, guard: AstNode?, environment: IntMap) -> ConditionedGuard:
    match guard:
        | none =>
            return <condition: none, possible: true, diagnostics: []>
        | present =>
            guardEnvironment: IntMap, mut = environment
            guarded := lowerExpression(state, present, &mut guardEnvironment)
            possible := match guarded.value:
                | none => false
                | found => true
            return <condition: guarded.value, possible: possible, diagnostics: guarded.diagnostics>

fn lowerPatternCondition(state: &mut CompilerState, pattern: PatternNode, subjectVariable: int, environment: IntMap) -> ConditionedPattern:
    match pattern:
        | PatternNode::Wildcard(<span: patternSpan>) =>
            return <condition: none, environment: environment, possible: true, diagnostics: []>
        | PatternNode::Bind(<span: patternSpan, name: name>) =>
            markVariableBinding(state, subjectVariable)
            boundEnvironment: IntMap = intMapPut(environment, name, subjectVariable)
            return <condition: none, environment: boundEnvironment, possible: true, diagnostics: []>
        | PatternNode::Int(<span: patternSpan, digits: digits>) =>
            return literalConditionOfType(state, subjectVariable, digits, baseTypeRow(state, BaseTypeKind::Int), environment)
        | PatternNode::Bool(<span: patternSpan, value: value>) =>
            booleanDigits := match value:
                | true => 1
                | false => 0
            return literalConditionOfType(state, subjectVariable, booleanDigits, baseTypeRow(state, BaseTypeKind::Bool), environment)
        | PatternNode::Dex(<span: patternSpan, text: text>) =>
            parsed := decimalLiteralOf(state, text)
            match parsed:
                | none => return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternSpan, "a decimal pattern this pass cannot read")]>
                | decimal =>
                    literalVariable := constantVariableWithScale(state, decimal.unscaled, decimal.scale)
                    return <condition: compareVariables(state, subjectVariable, literalVariable, BinOp::Eq), environment: environment, possible: true, diagnostics: []>
        | PatternNode::String(<span: patternSpan, text: text>) =>
            literalVariable := stringConstantVariable(state, text)
            return <condition: compareVariables(state, subjectVariable, literalVariable, BinOp::Eq), environment: environment, possible: true, diagnostics: []>
        | PatternNode::Range(<span: patternSpan, start: start, end: end, inclusive: inclusive>) =>
            return rangeCondition(state, patternSpan, subjectVariable, start, end, inclusive, environment)
        | PatternNode::Tuple(<span: patternSpan, elements: elements>) =>
            return tupleCondition(state, patternSpan, subjectVariable, elements, environment)
        | PatternNode::Relation(<span: patternSpan, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: _>) =>
            return relationCondition(state, patternSpan, subjectVariable, fieldNames, fieldPatterns, environment)
        | PatternNode::Mapping(<span: patternSpan, entries: entries, rest: rest>) =>
            return mappingCondition(state, patternSpan, subjectVariable, entries, rest, environment)
        | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) =>
            return variantCondition(state, patternSpan, subjectVariable, qualifier, name, payload, environment)
        | PatternNode::None(<span: patternSpan>) =>
            return noneCondition(state, patternSpan, subjectVariable, environment)
        | PatternNode::Or(<span: patternSpan, alternatives: alternatives>) =>
            return orCondition(state, patternSpan, subjectVariable, alternatives, environment)
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) =>
            // The annotation is a type fact, not a graph test: whether the subject has that type is the type checker's question.
            // The graph only carries the structural test.
            return lowerPatternCondition(state, innerPattern, subjectVariable, environment)
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) =>
            aliased := lowerPatternCondition(state, innerPattern, subjectVariable, environment)
            markVariableBinding(state, subjectVariable)
            boundEnvironment: IntMap = intMapPut(aliased.environment, name, subjectVariable)
            return <condition: aliased.condition, environment: boundEnvironment, possible: aliased.possible, diagnostics: aliased.diagnostics>
        | PatternNode::Rest(<span: patternSpan, name: name>) =>
            // A rest binding names what an extractor did not consume; inside a relation pattern the extractor is the field list,
            // so the name stands for the subject here as well.
            markVariableBinding(state, subjectVariable)
            boundEnvironment: IntMap = intMapPut(environment, name, subjectVariable)
            return <condition: none, environment: boundEnvironment, possible: true, diagnostics: []>
        | _ =>
            return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternNodeSpanOf(pattern), "this pattern shape")]>

// A literal pattern compares the subject with a constant of the same shape.
fn literalConditionOfType(state: &mut CompilerState, subjectVariable: int, literalValue: int, literalType: int, environment: IntMap) -> ConditionedPattern:
    literalVariable := constantVariableFor(state, literalValue)
    return <condition: compareVariables(state, subjectVariable, literalVariable, BinOp::Eq), environment: environment, possible: true, diagnostics: []>

fn rangeCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, start: PatternNode, end: PatternNode, inclusive: bool, environment: IntMap) -> ConditionedPattern:
    startBinding := match rangeBoundaryOf(state, start):
        | none => return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternSpan, "a range boundary that is not a numeric literal")]>
        | found => found
    endBinding := match rangeBoundaryOf(state, end):
        | none => return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternSpan, "a range boundary that is not a numeric literal")]>
        | found => found
    startVariable := constantVariableWithScale(state, startBinding.value, startBinding.scale)
    endVariable := constantVariableWithScale(state, endBinding.value, endBinding.scale)
    lowerBound := compareVariables(state, subjectVariable, startVariable, BinOp::Ge)
    upperOperator := match inclusive:
        | true => BinOp::Le
        | false => BinOp::Lt
    upperBound := compareVariables(state, subjectVariable, endVariable, upperOperator)
    combined := combineConditions(state, lowerBound, upperBound)
    return <condition: combined, environment: environment, possible: true, diagnostics: []>

// A tuple pattern extracts each element and tests it in place. The element is read with `LoadIndex`; the index is a constant
// variable, so the graph records which position the pattern named.
fn tupleCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, elements: [PatternNode], environment: IntMap) -> ConditionedPattern:
    currentEnvironment: IntMap, mut = environment
    currentCondition: int?, mut = none
    diagnostics: [Diagnostic], mut = []
    elementIndex: int, mut = 0
    for element in elements:
        indexVariable := constantVariableFor(state, elementIndex)
        elementVariable := newVariable(state)
        loadNode := addDataflowNode(state, IROp::LoadIndex, elementVariable, subjectVariable, indexVariable, none, none, none, none)
        recordDefinition(state, elementVariable, loadNode)
        connectOperand(state, subjectVariable, loadNode)
        connectOperand(state, indexVariable, loadNode)
        tested := lowerPatternCondition(state, element, elementVariable, currentEnvironment)
        diagnostics = [...diagnostics, ...tested.diagnostics]
        currentCondition = combineConditions(state, currentCondition, tested.condition)
        currentEnvironment = tested.environment
        elementIndex += 1
    return <condition: currentCondition, environment: currentEnvironment, possible: true, diagnostics: diagnostics>

// A relation pattern extracts each named field and tests it in place.
fn relationCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, fieldNames: [int], fieldPatterns: [PatternNode], environment: IntMap) -> ConditionedPattern:
    currentEnvironment: IntMap, mut = environment
    currentCondition: int?, mut = none
    diagnostics: [Diagnostic], mut = []
    index: int, mut = 0
    for subPattern in fieldPatterns:
        name := match index < sequenceCount(fieldNames):
            | true => fieldNames[index]
            | false => -1
        index += 1
        if name < 0:
            next
        fieldVariable := newVariable(state)
        loadNode := addDataflowNode(state, IROp::LoadField, fieldVariable, subjectVariable, none, none, none, name, none)
        recordDefinition(state, fieldVariable, loadNode)
        connectOperand(state, subjectVariable, loadNode)
        tested := lowerPatternCondition(state, subPattern, fieldVariable, currentEnvironment)
        diagnostics = [...diagnostics, ...tested.diagnostics]
        currentCondition = combineConditions(state, currentCondition, tested.condition)
        currentEnvironment = tested.environment
    return <condition: currentCondition, environment: currentEnvironment, possible: true, diagnostics: diagnostics>

// The relation without the fields the pattern named: `subject` with one field removed per step, which is what `..rest` binds.
fn relationRestView(state: &mut CompilerState, subjectVariable: int, fieldNames: [int]) -> int:
    currentView: int, mut = subjectVariable
    for name in fieldNames:
        nextView := newVariable(state)
        removalNode := addDataflowNode(state, IROp::WithoutField, nextView, currentView, none, none, none, name, none)
        recordDefinition(state, nextView, removalNode)
        connectOperand(state, currentView, removalNode)
        currentView = nextView
    return currentView

// ── condition graph helpers ──

fn compareVariables(state: &mut CompilerState, leftVariable: int, rightVariable: int, operator: BinOp) -> int:
    booleanVariable := newVariable(state)
    comparisonNode := addDataflowNode(state, IROp::Binary, booleanVariable, leftVariable, rightVariable, none, none, none, none)
    state.hdfg.nodes = replaceItem(state.hdfg.nodes, comparisonNode, state.hdfg.nodes[comparisonNode]... {semanticOperator: NodeOperator::BinaryOperator(<operator: operator>)})
    connectOperand(state, leftVariable, comparisonNode)
    connectOperand(state, rightVariable, comparisonNode)
    recordDefinition(state, booleanVariable, comparisonNode)
    return booleanVariable

fn combineConditions(state: &mut CompilerState, firstCondition: int?, secondCondition: int?) -> int?:
    return match firstCondition:
        | none => secondCondition
        | firstVariable =>
            match secondCondition:
                | none => firstVariable
                | secondVariable => compareVariables(state, firstVariable, secondVariable, BinOp::And)

// An or-pattern is true when any alternative is true. Bindings inside alternatives are refused rather than merged: two
// alternatives that bind different names would leave the arm's body with a name whose value depends on which alternative
// matched, and that is a decision for the pattern language, not for this pass.
fn orCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, alternatives: [PatternNode], environment: IntMap) -> ConditionedPattern:
    combinedCondition: int?, mut = none
    diagnostics: [Diagnostic], mut = []
    for alternative in alternatives:
        tested := lowerPatternCondition(state, alternative, subjectVariable, environment)
        diagnostics = [...diagnostics, ...tested.diagnostics]
        if intMapSize(&tested.environment) != intMapSize(&environment):
            diagnostics = [...diagnostics, unsupportedDiagnostic(patternSpan, "a binding inside an or-pattern")]
        combinedCondition = match combinedCondition:
            | none => tested.condition
            | existing =>
                match tested.condition:
                    | none => existing
                    | fresh => compareVariables(state, existing, fresh, BinOp::Or)
    return <condition: combinedCondition, environment: environment, possible: true, diagnostics: diagnostics>

fn constantVariableFor(state: &mut CompilerState, constantValue: int) -> int:
    return constantVariableWithScale(state, constantValue, none)

// A constant whose value is a scaled integer when `constantScale` is present, and a plain integer otherwise.
fn constantVariableWithScale(state: &mut CompilerState, constantValue: int, constantScale: int?) -> int:
    constantVariable := newVariable(state)
    constantNode := addDataflowNode(state, IROp::Const, constantVariable, constantValue, none, none, none, constantScale, none)
    recordDefinition(state, constantVariable, constantNode)
    return constantVariable

fn createLabelNode(state: &mut CompilerState) -> int:
    return addDataflowNode(state, IROp::Label, none, none, none, none, none, none, none)

fn reserveCaseRows(state: &mut CompilerState, rowFlags: int, rowCount: int) -> int:
    firstRow := sequenceCount(state.hdfg.cases)
    rowIndex: int, mut = 0
    while rowIndex < rowCount:
        state.hdfg.cases = [...state.hdfg.cases, <value: 0, kind: MatchCaseKind::Value, stringIndex: none, target: -1, flags: rowFlags>]
        rowIndex += 1
    return firstRow

fn patchCaseRow(state: &mut CompilerState, rowIndex: int, caseValue: int, targetNode: int):
    row := state.hdfg.cases[rowIndex]
    updated := <value: caseValue, kind: row.kind, stringIndex: row.stringIndex, target: targetNode, flags: row.flags>
    state.hdfg.cases = replaceItem(state.hdfg.cases, rowIndex, updated)

fn patchJumpTarget(state: &mut CompilerState, jumpNode: int, targetLabel: int):
    node := state.hdfg.nodes[jumpNode]
    updated := node... {
        operand1: targetLabel
    }
    state.hdfg.nodes = replaceItem(state.hdfg.nodes, jumpNode, updated)

// A range boundary must be numeric: an integer or a decimal literal. Ordering a string's interned index or a boolean bit as a
// range endpoint is not a range.
type RangeBoundary = <
    value: int
    scale: int?
>

fn rangeBoundaryOf(state: &mut CompilerState, pattern: PatternNode) -> RangeBoundary?:
    return match pattern:
        | PatternNode::Int(<span: patternSpan, digits: digits>) => <value: digits, scale: none>
        | PatternNode::Dex(<span: patternSpan, text: text>) =>
            match decimalLiteralOf(state, text):
                | none => none
                | decimal => <value: decimal.unscaled, scale: decimal.scale>
        | _ => none

fn patternNodeSpanOf(pattern: PatternNode) -> Span:
    return match pattern:
        | PatternNode::Wildcard(<span: patternSpan>) => patternSpan
        | PatternNode::Bind(<span: patternSpan>) => patternSpan
        | PatternNode::Bool(<span: patternSpan>) => patternSpan
        | PatternNode::None(<span: patternSpan>) => patternSpan
        | PatternNode::Int(<span: patternSpan>) => patternSpan
        | PatternNode::Dex(<span: patternSpan>) => patternSpan
        | PatternNode::String(<span: patternSpan>) => patternSpan
        | PatternNode::Variant(<span: patternSpan>) => patternSpan
        | PatternNode::Tuple(<span: patternSpan>) => patternSpan
        | PatternNode::Relation(<span: patternSpan>) => patternSpan
        | PatternNode::Mapping(<span: patternSpan>) => patternSpan
        | PatternNode::Range(<span: patternSpan>) => patternSpan
        | _ => <start: <file: 0, line: 0, column: 0>, end: <file: 0, line: 0, column: 0>>

// ── enum variants ──

// Collect the variant order of every enum declaration.
//
// The collection is a project-wide pass, not a per-unit one: a pattern in one unit may name a variant declared in another, and a
// per-unit pass would report that variant as undeclared.
// A variant pattern needs a number to compare a tag against, and the declaration order is that number: it is written once,
// here, instead of being guessed at each pattern.

// One variant as a declaration knows it: which enum, which position, and how many payload parts it declares.
type EnumVariantFacts = <
    declaration: int
    ordinal: int
    payloadArity: int
>

// A variant's facts, or `none` when no declaration has it. A qualifier names the enum when present; without one the variant must
// be unambiguous across the declarations in scope.
fn enumVariantFactsOf(state: &CompilerState, qualifier: int, name: int) -> EnumVariantFacts?:
    for info in state.types.preGraph.enums:
        if qualifier >= 0 && info.name != qualifier:
            next
        ordinal: int, mut = 0
        for variant in info.variants:
            if variant.name == name:
                return <declaration: info.name, ordinal: ordinal, payloadArity: sequenceCount(variant.payload)>
            ordinal += 1
    return none

// A variant pattern: compare the enum tag with the variant's ordinal, then test each payload part.
//
// A payload part is read with `LoadField` whose auxiliary slot carries the part's position in the payload list. That is this
// pass's numbering: the payload is positional, and a field name would need the enum's payload declaration to be attached to the
// subject's type, which the graph does not carry yet.
fn variantCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, qualifier: int, name: int, payload: [PatternNode], environment: IntMap) -> ConditionedPattern:
    facts := match enumVariantFactsOf(state, qualifier, name):
        | none => return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternSpan, "a variant that no enum declares")]>
        | found => found
    if facts.payloadArity != sequenceCount(payload):
        return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternSpan, "a variant pattern whose payload does not match the declaration")]>
    ordinal := facts.ordinal
    tagVariable := newVariable(state)
    tagNode := addDataflowNode(state, IROp::LoadEnumTag, tagVariable, subjectVariable, none, none, none, none, none)
    recordDefinition(state, tagVariable, tagNode)
    connectOperand(state, subjectVariable, tagNode)
    ordinalVariable := constantVariableFor(state, ordinal)
    conditionVariable := compareVariables(state, tagVariable, ordinalVariable, BinOp::Eq)
    currentEnvironment: IntMap, mut = environment
    currentCondition: int?, mut = conditionVariable
    diagnostics: [Diagnostic], mut = []
    payloadIndex: int, mut = 0
    for payloadPattern in payload:
        payloadVariable := loadSlotOf(state, subjectVariable, payloadIndex)
        tested := lowerPatternCondition(state, payloadPattern, payloadVariable, currentEnvironment)
        diagnostics = [...diagnostics, ...tested.diagnostics]
        currentCondition = combineConditions(state, currentCondition, tested.condition)
        currentEnvironment = tested.environment
        payloadIndex += 1
    return <condition: currentCondition, environment: currentEnvironment, possible: true, diagnostics: diagnostics>

// The `none` variant of whichever enum declares one. The absence literal is spelled `none`; an enum may spell the variant
// `none` or `None`, and both are the same variant for the purpose of the comparison.
fn noneVariantCandidates(state: &mut CompilerState) -> [EnumVariantFacts]:
    lowercaseName := internString(state, "none")
    capitalizedName := internString(state, "None")
    candidates: [EnumVariantFacts], mut = []
    for info in state.types.preGraph.enums:
        ordinal: int, mut = 0
        for variant in info.variants:
            if variant.name == lowercaseName || variant.name == capitalizedName:
                candidates = [...candidates, <declaration: info.name, ordinal: ordinal, payloadArity: sequenceCount(variant.payload)>]
            ordinal += 1
    return candidates

type NoneVariantLookup = <
    facts: EnumVariantFacts?
    problem: string
>

// Exactly one candidate, or a stated problem. Two enums that both declare `none` make the spelling ambiguous, and picking either
// would make the pattern mean one thing in one file and another elsewhere.
fn lookupNoneVariant(state: &mut CompilerState) -> NoneVariantLookup:
    candidates := noneVariantCandidates(state)
    return match sequenceCount(candidates):
        | 0 => <facts: none, problem: "no enum declares a none variant">
        | 1 => <facts: candidates[0], problem: "">
        | _ => <facts: none, problem: "more than one enum declares a none variant, so none is ambiguous here">

// The absence pattern: it is the variant named "none" in whichever enum declares it. A file that declares no such variant
// cannot have a `none` pattern that means anything, so the answer is a diagnostic.
fn noneCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, environment: IntMap) -> ConditionedPattern:
    // The absence literal is spelled `none`; an enum may spell the variant `none` or `None`, and both are the same variant for
    // the purpose of this comparison. The first spelling that a declaration has wins.
    lookup := lookupNoneVariant(state)
    facts := match lookup.facts:
        | none => return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternSpan, lookup.problem)]>
        | found => found
    ordinal := facts.ordinal
    tagVariable := newVariable(state)
    tagNode := addDataflowNode(state, IROp::LoadEnumTag, tagVariable, subjectVariable, none, none, none, none, none)
    recordDefinition(state, tagVariable, tagNode)
    connectOperand(state, subjectVariable, tagNode)
    ordinalVariable := constantVariableFor(state, ordinal)
    return <condition: compareVariables(state, tagVariable, ordinalVariable, BinOp::Eq), environment: environment, possible: true, diagnostics: []>

// A mapping pattern reads each named entry and tests its value. The key is a constant (a static key, or a field name used as a
// key); a dynamic key would have to be evaluated to a value the map can be indexed by, which is a runtime key expression and is
// reported rather than approximated. The rest binding names what the entries did not consume.
fn mappingCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, entries: [PatternEntry], rest: RestBinding?, environment: IntMap) -> ConditionedPattern:
    currentEnvironment: IntMap, mut = environment
    currentCondition: int?, mut = none
    diagnostics: [Diagnostic], mut = []
    for entry in entries:
        keyValue: int? = match entry.key:
            | UpdateKey::StaticKey(<text: text>) => text
            | UpdateKey::Field(<name: name>) => name
            | UpdateKey::DynamicKey(<expr: expression>) => none
        resolvedKey := match keyValue:
            | none =>
                diagnostics = [...diagnostics, unsupportedDiagnostic(patternSpan, "a dynamic key in a mapping pattern")]
                next
            | found => found
        keyVariable := constantVariableFor(state, resolvedKey)
        entryVariable := newVariable(state)
        loadNode := addDataflowNode(state, IROp::LoadKey, entryVariable, subjectVariable, keyVariable, none, none, none, none)
        recordDefinition(state, entryVariable, loadNode)
        connectOperand(state, subjectVariable, loadNode)
        connectOperand(state, keyVariable, loadNode)
        tested := lowerPatternCondition(state, entry.pattern, entryVariable, currentEnvironment)
        diagnostics = [...diagnostics, ...tested.diagnostics]
        currentCondition = combineConditions(state, currentCondition, tested.condition)
        currentEnvironment = tested.environment
    match rest:
        | none => next
        | present =>
            restView := mappingRestView(state, subjectVariable, entries)
            markVariableBinding(state, restView)
            currentEnvironment = intMapPut(currentEnvironment, present.name, restView)
    return <condition: currentCondition, environment: currentEnvironment, possible: true, diagnostics: diagnostics>

// The relation without the fields the pattern named: `subject` with one field removed per step, which is what `..rest` binds.
// The map without the keys the pattern named. A dynamic key cannot be removed statically, so the view is built from the static
// keys only; the dynamic-key diagnostic already told the caller the pattern is not fully supported.
fn mappingRestView(state: &mut CompilerState, subjectVariable: int, entries: [PatternEntry]) -> int:
    currentView: int, mut = subjectVariable
    for entry in entries:
        keyValue: int? = match entry.key:
            | UpdateKey::StaticKey(<text: text>) => text
            | UpdateKey::Field(<name: name>) => name
            | UpdateKey::DynamicKey(<expr: expression>) => none
        resolvedKey := match keyValue:
            | none => next
            | found => found
        nextView := newVariable(state)
        removalNode := addDataflowNode(state, IROp::WithoutKey, nextView, currentView, none, none, none, resolvedKey, none)
        recordDefinition(state, nextView, removalNode)
        connectOperand(state, currentView, removalNode)
        currentView = nextView
    return currentView

// ── decimal literals ──

// A decimal literal as a scaled integer: `unscaled x 10^-scale`. The text is the language's decimal spelling (sign, digits with
// `_` separators, optional fraction, optional exponent); the result is normalized so that the same decimal always yields the same
// pair, which is what makes two decimal constants comparable without arithmetic.
type DecimalLiteral = <
    unscaled: int
    scale: int
>

fn decimalLiteralOf(state: &CompilerState, textIndex: int) -> DecimalLiteral?:
    text := internedString(state, textIndex)
    textLength := strlen(text)
    position: int, mut = 0
    negative: int, mut = 0
    if textLength > 0 && textByteAt(text, position) == 45:
        negative = 1
        position += 1
    digits: int, mut = 0
    fractionDigits: int, mut = 0
    sawDigit: int, mut = 0
    inFraction: int, mut = 0
    exponentValue: int, mut = 0
    while position < textLength:
        digitKind := decimalByteKind(textByteAt(text, position))
        match digitKind:
            | DecimalByte::Digit =>
                digitValue := textByteAt(text, position) - 48
                digits = digits * 10 + digitValue
                if inFraction == 1:
                    fractionDigits += 1
                sawDigit = 1
                position += 1
            | DecimalByte::Separator =>
                position += 1
            | DecimalByte::Point =>
                inFraction = 1
                position += 1
            | DecimalByte::Exponent =>
                exponentValue = decimalExponentOf(text, position + 1)
                position = textLength
            | DecimalByte::Other =>
                return none
    if sawDigit == 0:
        return none
    scale := fractionDigits - exponentValue
    while scale > 0 && digits % 10 == 0:
        digits = digits / 10
        scale -= 1
    while scale < 0:
        digits = digits * 10
        scale += 1
    if negative == 1:
        digits = 0 - digits
    return <unscaled: digits, scale: scale>

enum DecimalByte:
    | Digit
    | Separator
    | Point
    | Exponent
    | Other

fn decimalByteKind(byteValue: int) -> DecimalByte:
    return match byteValue:
        | 48..=57 => DecimalByte::Digit
        | 95 => DecimalByte::Separator
        | 46 => DecimalByte::Point
        | 101 => DecimalByte::Exponent
        | 69 => DecimalByte::Exponent
        | _ => DecimalByte::Other

// The exponent after `e`/`E`: optional sign, then digits. A malformed exponent yields zero, and the literal is then read as if it
// had no exponent; the lexer is the stage that rejects malformed numerals.
fn decimalExponentOf(text: string, start: int) -> int:
    textLength := strlen(text)
    position: int, mut = start
    sign: int, mut = 1
    if position < textLength && textByteAt(text, position) == 45:
        sign = -1
        position += 1
    if position < textLength && textByteAt(text, position) == 43:
        position += 1
    value: int, mut = 0
    sawDigit: int, mut = 0
    while position < textLength:
        byteValue := textByteAt(text, position)
        if byteValue < 48 || byteValue > 57:
            break
        value = value * 10 + (byteValue - 48)
        sawDigit = 1
        position += 1
    if sawDigit == 0:
        return 0
    return sign * value

// Keep `functionParameters` aligned with `functions`: a function record without parameters still gets an empty list.
fn recordFunctionParameters(state: &mut CompilerState, functionIndex: int, bindings: [ParameterBinding]):
    while sequenceCount(state.types.preGraph.functionParameters) <= functionIndex:
        state.types.preGraph.functionParameters = [...state.types.preGraph.functionParameters, []]
    state.types.preGraph.functionParameters = replaceItem(state.types.preGraph.functionParameters, functionIndex, bindings)

fn loweredFunctionStart(state: &CompilerState, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0

fn loweredFunctionCount(state: &CompilerState, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0

// A call whose callee is a `Fnaddr` names its target; anything else is an indirect call this pass cannot resolve.
fn recordIndirectCallEdge(state: &mut CompilerState, calleeVariable: int?):
    match calleeVariable:
        | none => return
        | found =>
            producer := match intTableGet(&state.hdfg.varProducers, found):
                | none =>
                    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: none>]
                    return
                | node => node
            producerNode := state.hdfg.nodes[producer]
            match producerNode.operation:
                | IROp::Fnaddr =>
                    target := match producerNode.operand1:
                        | none =>
                            state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: none>]
                            return
                        | found => found
                    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: target, methodName: none, dynamic: false, node: none>]
                | _ =>
                    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: none>]

// ── graph purity ──

// A function record is pure when its node range contains no effecting operation and every static callee is pure. Dynamic calls make
// a function impure because their target is unknown; recursion and mutual recursion are handled by iterating to a fixed point that
// starts from "pure" and only ever flips records to impure.
fn functionPurityOf(property: &PropertyFacts, functionIndex: int) -> bool:
    if functionIndex < 0 || functionIndex >= sequenceCount(property.functionPurity):
        return false
    return property.functionPurity[functionIndex]

fn functionHasDirectImpureNode(state: &CompilerState, functionIndex: int) -> bool:
    start := loweredFunctionStart(state, functionIndex)
    count := loweredFunctionCount(state, functionIndex)
    position: int, mut = start
    while position < start + count:
        if position < sequenceCount(state.hdfg.nodes):
            operation := state.hdfg.nodes[position].operation
            // A `Call` is handled through its resolved call edge. Every other
            // operation classified as effecting is impure on its own.
            if operation != IROp::Call && nodeEffecting(operation):
                return true
        position += 1
    return false

fn graphPurityOf(state: &CompilerState, graph: &GraphFacts) -> [bool]:
    count := sequenceCount(state.types.preGraph.functions)
    purity: [bool], mut = []
    index: int, mut = 0
    while index < count:
        purity = [...purity, functionHasNoBody(state, index) == false]
        index += 1
    changed: bool, mut = true
    round: int, mut = 0
    while changed && round <= count + 4:
        changed = false
        functionIndex: int, mut = 0
        while functionIndex < count:
            if purity[functionIndex] && (functionHasDirectImpureNode(state, functionIndex) || functionHasImpureCallee(state, graph, purity, functionIndex)):
                purity = replaceItem(purity, functionIndex, false)
                changed = true
            functionIndex += 1
        round += 1
    return purity

fn functionHasEffectingNode(state: &CompilerState, functionIndex: int) -> bool:
    start := loweredFunctionStart(state, functionIndex)
    count := loweredFunctionCount(state, functionIndex)
    position: int, mut = start
    while position < start + count:
        if position < sequenceCount(state.hdfg.nodes):
            if nodeEffecting(state.hdfg.nodes[position].operation):
                return true
        position += 1
    return false

fn nodeEffecting(operation: IROp) -> bool:
    return match operation:
        | IROp::Call | IROp::CallInd | IROp::CallExtern => true
        | IROp::DynDispatch | IROp::DynPack => true
        | IROp::Store | IROp::StoreField | IROp::StoreIndex | IROp::StoreIndexVar | IROp::StorePtr => true
        | IROp::Yield | IROp::Await => true
        | IROp::ArenaNew | IROp::ArenaReset | IROp::ArenaClear | IROp::AllocAt => true
        | IROp::Spawn => true
        | IROp::HotpatchRoute => true
        | _ => false

fn functionHasImpureCallee(state: &CompilerState, graph: &GraphFacts, purity: [bool], functionIndex: int) -> bool:
    callNodes: int, mut = 0
    start := loweredFunctionStart(state, functionIndex)
    count := loweredFunctionCount(state, functionIndex)
    position: int, mut = start
    while position < start + count:
        if position < sequenceCount(state.hdfg.nodes):
            if state.hdfg.nodes[position].operation == IROp::Call:
                callNodes += 1
        position += 1
    callEdges: int, mut = 0
    for edge in graph.graphCallEdges:
        if edge.caller != functionIndex:
            next
        callEdges += 1
        if edge.dynamic:
            return true
        callee := match edge.callee:
            | none => return true
            | found => found
        if callee < 0 || callee >= sequenceCount(state.types.preGraph.functions):
            return true
        if functionHasNoBody(state, callee):
            return true
        if purity[callee] == false:
            return true
    if callNodes > 0 && callEdges < callNodes:
        return true
    return false

fn functionHasNoBody(state: &CompilerState, functionIndex: int) -> bool:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return false
    return state.types.preGraph.functions[functionIndex].bodiless

// ── dynamic call resolution ──

// Resolve a `DynDispatch` to a concrete impl method when the receiver's type is statically known and exactly one impl provides the
// method. The node stays a dispatch (the runtime still resolves it); what changes is the recorded edge: it becomes a static edge to
// the target function record, which is what purity and later analyses can use.
// Resolve every dynamic call edge whose receiver type now names a unique impl
// method. This is a pure read of the graph and type facts; the caller installs
// the result as part of graph derivation.
fn resolvedCallEdgesOf(state: &CompilerState) -> [GraphCallEdge]:
    updated: [GraphCallEdge], mut = []
    for edge in state.hdfg.graphCallEdges:
        if edge.dynamic == false:
            updated = [...updated, edge]
            next
        resolved := resolveDynamicEdge(state, edge)
        updated = [...updated, resolved]
    return updated

fn resolveDynamicEdge(state: &CompilerState, edge: GraphCallEdge) -> GraphCallEdge:
    methodName := match edge.methodName:
        | none => return edge
        | found => found
    nodeIndex := match edge.node:
        | none => return edge
        | found => found
    if nodeIndex >= sequenceCount(state.hdfg.nodes):
        return edge
    receiver := match state.hdfg.nodes[nodeIndex].operand1:
        | none => return edge
        | found => found
    typeRow := match variableTypeRowOf(state, receiver):
        | none => return edge
        | found => found
    receiverType := match namedTypeOfRow(state, typeRow):
        | none => return edge
        | found => found
    target := implMethodFor(state, receiverType.name, receiverType.project, methodName)
    match target:
        | none => edge
        | found => <caller: edge.caller, callee: found, methodName: edge.methodName, dynamic: false, node: edge.node>

fn variableTypeRowOf(state: &CompilerState, variable: int) -> int?:
    if variable < 0 || variable >= sequenceCount(state.hdfg.variableTypes):
        return none
    return state.hdfg.variableTypes[variable]

fn typeNameOfTypeRow(state: &CompilerState, typeRow: int) -> int?:
    if typeRow < 0 || typeRow >= sequenceCount(state.types.preGraph.typeRows):
        return none
    row := state.types.preGraph.typeRows[typeRow]
    if row.kind != TYPE_ROW_NAMED:
        return none
    return row.data

// The function record of the unique impl method that a type declares under this name. Two impls of the same type and method make the
// target ambiguous, which stays dynamic rather than picking one.
fn implMethodFor(state: &CompilerState, typeName: int, project: int, methodName: int) -> int?:
    candidates: [int], mut = []
    for info in state.types.preGraph.implInfos:
        matchedType := match info.typeName:
            | none => false
            | found =>
                match found == typeName:
                    | true => info.project == project
                    | false => false
        if matchedType:
            for method in info.methods:
            match method:
                | AstNode::Function(<span: span, name: name>) =>
                    if name == methodName:
                        candidates = [...candidates, span]
                | _ =>
                    next
    return match sequenceCount(candidates):
        | 1 => functionIndexAtSpan(state, candidates[0])
        | _ => none

fn functionIndexAtSpan(state: &CompilerState, span: Span) -> int?:
    index: int, mut = 0
    for record in state.types.preGraph.functions:
        matched := match record.span:
            | none => false
            | found =>
                match found.start.file == span.start.file:
                    | false => false
                    | true =>
                        match found.start.line == span.start.line:
                            | false => false
                            | true => found.start.column == span.start.column
        if matched:
            return index
        index += 1
    return none

type NamedTypeRef = <
    name: int
    project: int
>

fn namedTypeOfRow(state: &CompilerState, typeRow: int) -> NamedTypeRef?:
    if typeRow < 0 || typeRow >= sequenceCount(state.types.preGraph.typeRows):
        return none
    row := state.types.preGraph.typeRows[typeRow]
    if row.kind != TYPE_ROW_NAMED:
        return none
    return <name: row.data, project: row.extra>

// A parameter's type comes from the function's signature, so a typed parameter is a statically known receiver for method calls and
// a typed argument for later checks. A parameter without an annotation stays absent (`dyn` does not fill the slot).
fn recordParameterTypes(state: &mut CompilerState, functionIndex: int, bindings: [ParameterBinding]):
    if functionIndex >= sequenceCount(state.types.preGraph.signatureOfFunction):
        return
    signature := state.types.preGraph.signatureOfFunction[functionIndex]
    position: int, mut = 0
    for binding in bindings:
        if position < sequenceCount(signature.parameterTypes):
            typeId := signature.parameterTypes[position]
            if typeId >= 0 && typeId < sequenceCount(state.types.preGraph.typeRows):
                rowKind := state.types.preGraph.typeRows[typeId].kind
                if rowKind != TYPE_ROW_DYN:
                    state.hdfg.variableTypes = replaceItem(state.hdfg.variableTypes, binding.variable, typeId)
        position += 1

// Stable code for a specification directive's kind; the graph records which directive it is, not how it is checked.
fn directiveCode(kind: DirectiveKind) -> int:
    return match kind:
        | DirectiveKind::Check => 0
        | DirectiveKind::Ensure => 1
        | DirectiveKind::Invariant => 2
        | DirectiveKind::Variant => 3
        | DirectiveKind::Smt => 4
        | DirectiveKind::Induct => 5
        | DirectiveKind::Simp => 6

// `go call(args)`: the call's callee and arguments are lowered, and a `Spawn` node records that the call starts on another task. A
// spawn of anything that is not a call has no defined start point here, so it is reported.
fn lowerGo(state: &mut CompilerState, span: Span, body: AstNode, environment: &mut IntMap) -> Lowered:
    return match body:
        | AstNode::Call(<span: callSpan, callee: callee, arguments: arguments>) =>
            calleeLowered := lowerExpression(state, callee, environment)
            diagnostics: [Diagnostic], mut = calleeLowered.diagnostics
            calleeVariable := match calleeLowered.value:
                | none => return <value: none, diagnostics: diagnostics>
                | found => found
            run := lowerArgumentRun(state, arguments, environment, span)
            diagnostics = [...diagnostics, ...run.diagnostics]
            taskVariable := newVariable(state)
            spawnNode := addDataflowNode(state, IROp::Spawn, taskVariable, calleeVariable, none, run.count, none, none, none)
            setNodeArguments(state, spawnNode, run.values)
            recordDefinition(state, taskVariable, spawnNode)
            connectOperand(state, calleeVariable, spawnNode)
            connectArgumentValues(state, spawnNode, run.values)
            state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: spawnNode>]
            return <value: none, diagnostics: diagnostics>
        | _ =>
            <value: none, diagnostics: [unsupportedDiagnostic(span, "a go expression whose body is not a call")]>

// `@sizeOf(value)` and the other metadata primitives: the argument is lowered and a `TypeQuery` node records which query it is. The
// result type is unknown here because the answer comes from the type layer.
fn lowerTypeQuery(state: &mut CompilerState, span: Span, kind: PrimitiveKind, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    diagnostics: [Diagnostic], mut = []
    argumentVariable: int?, mut = none
    if sequenceCount(arguments) > 0:
        lowered := lowerExpression(state, arguments[0], environment)
        diagnostics = [...diagnostics, ...lowered.diagnostics]
        argumentVariable = lowered.value
    queryVariable := newVariable(state)
    queryNode := addDataflowNode(state, IROp::TypeQuery, queryVariable, argumentVariable, none, none, none, typeQueryCode(kind), none)
    recordDefinition(state, queryVariable, queryNode)
    connectOperand(state, argumentVariable, queryNode)
    return <value: queryVariable, diagnostics: diagnostics>

fn typeQueryCode(kind: PrimitiveKind) -> int:
    return match kind:
        | PrimitiveKind::SizeOf => 0
        | PrimitiveKind::AlignOf => 1
        | PrimitiveKind::Fields => 2
        | PrimitiveKind::Field => 3
        | PrimitiveKind::HasField => 4
        | PrimitiveKind::TypeInfo => 5
        | PrimitiveKind::Decls => 6
        | PrimitiveKind::GraphInfo => 7
        | PrimitiveKind::ExistenceInfo => 8
        | PrimitiveKind::AnnotationsOf => 9
        | PrimitiveKind::ObligationsOf => 10
        | PrimitiveKind::Comptime => 11
        | PrimitiveKind::Addr => 12

// The representation a field access's value has, read from the record type's field
// table. Every link is a word the collection phase already computed: the parameter
// gives the record's type name, the alias table gives that type's field names and
// field codes, and the field's own code is the answer.
fn shapeOfFieldAccess(state: &mut CompilerState, expression: AstNode) -> ValueShape:
    return match expression:
        | AstNode::Field(<span: span, object: object, name: name, optional: optional>) =>
            match object:
                | AstNode::Ident(<span: baseSpan, name: baseName>) =>
                    fieldShapeOf(state, baseName, name)
                | _ => ValueShape::Unknown
        | _ => ValueShape::Unknown

// The representation code of the field `name` reached through the parameter
// `baseName`, or `Unknown` when any link is missing.
fn fieldShapeOf(state: &mut CompilerState, baseName: int, name: int) -> ValueShape:
    recordName := parameterTypeNameOf(state, baseName)
    if recordName < 0:
        return ValueShape::Unknown
    for alias in state.types.preGraph.typeAliases:
        if alias.name == recordName:
            return fieldShapeOfTypeRow(state, alias.typeRow, name)
    return ValueShape::Unknown

// One field's representation inside a relation type row: the row stores (name,
// type) pairs in the type item list, so a field is found by reading the row.
fn fieldShapeOfTypeRow(state: &mut CompilerState, typeRow: int, name: int) -> ValueShape:
    if typeRow < 0 || typeRow >= sequenceCount(state.types.preGraph.typeRows):
        return ValueShape::Unknown
    row := state.types.preGraph.typeRows[typeRow]
    if row.kind != TYPE_ROW_RELATION:
        return ValueShape::Unknown
    count := row.data
    start := row.extra
    index: int, mut = 0
    while index < count:
        nameAt := start + index * 2
        if nameAt + 1 >= sequenceCount(state.types.preGraph.typeItems):
            return ValueShape::Unknown
        if state.types.preGraph.typeItems[nameAt] == name:
            return shapeOfTypeRow(state, state.types.preGraph.typeItems[nameAt + 1])
        index += 1
    return ValueShape::Unknown

// The declared type name of the parameter `baseName` in the function being lowered.
fn parameterTypeNameOf(state: &mut CompilerState, baseName: int) -> int:
    if state.lowering.currentFunction < 0 || state.lowering.currentFunction >= sequenceCount(state.types.preGraph.functionParameters):
        return -1
    if state.lowering.currentFunction >= sequenceCount(state.types.preGraph.signatureOfFunction):
        return -1
    signature := state.types.preGraph.signatureOfFunction[state.lowering.currentFunction]
    bindings := state.types.preGraph.functionParameters[state.lowering.currentFunction]
    index: int, mut = 0
    for binding in bindings:
        if binding.name == baseName:
            if index < sequenceCount(signature.parameterTypes):
                return match typeNameOfTypeRow(state, signature.parameterTypes[index]):
                    | none => -1
                    | found => found
            return -1
        index += 1
    return -1

fn analyzeCoverage(state: &mut CompilerState, arms: [MatchArm]) -> MatchCoverage:
    // First pass: which domain do the arms talk about?
    variantSeen: int, mut = 0
    booleanSeen: int, mut = 0
    noneSeen: int, mut = 0
    domainDeclaration: int, mut = -1
    for arm in arms:
        match arm.pattern:
            | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) =>
                variantSeen = 1
                facts := match enumVariantFactsOf(state, qualifier, name):
                    | none => next
                    | found => found
                if domainDeclaration >= 0 && domainDeclaration != facts.declaration:
                    return <exhaustive: false, uncoveredText: "arms that match different enums">
                domainDeclaration = facts.declaration
            | PatternNode::Bool(<span: patternSpan, value: value>) =>
                booleanSeen = 1
            | PatternNode::None(<span: patternSpan>) =>
                noneSeen = 1
            | _ => next
    // Second pass: collect the coverage each arm contributes in that domain.
    defaultCovers: int, mut = 0
    trueCovered: int, mut = 0
    falseCovered: int, mut = 0
    noneCovered: int, mut = 0
    enumOrdinals: [int], mut = []
    table := match variantSeen:
        | 1 =>
            match enumTableOf(state, domainDeclaration):
                | none => return <exhaustive: false, uncoveredText: "an enum this pass cannot identify">
                | found => found
        | _ => <declaration: 0, variants: [], payloadArities: []>
    noneOrdinal := match variantSeen:
        | 1 => noneOrdinalIn(state, table)
        | _ => none
    for arm in arms:
        applies := armIsUnconditionallyCovering(state, arm)
        match arm.pattern:
            | PatternNode::Wildcard(<span: patternSpan>) =>
                if applies == 1:
                    defaultCovers = 1
            | PatternNode::Bind(<span: patternSpan, name: name>) =>
                if applies == 1:
                    defaultCovers = 1
            | PatternNode::Bool(<span: patternSpan, value: value>) =>
                if applies == 1:
                    match value:
                        | true => trueCovered = 1
                        | false => falseCovered = 1
            | PatternNode::None(<span: patternSpan>) =>
                if applies == 1:
                    match variantSeen:
                        | 1 =>
                            match noneOrdinal:
                                | none => next
                                | found => enumOrdinals = [...enumOrdinals, found]
                        | _ => noneCovered = 1
            | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) =>
                facts := match enumVariantFactsOf(state, qualifier, name):
                    | none => next
                    | found => found
                if applies == 1 && payloadIsIrrefutable(payload):
                    enumOrdinals = [...enumOrdinals, facts.ordinal]
            | _ => next
    if defaultCovers == 1:
        return <exhaustive: true, uncoveredText: "">
    if variantSeen == 1:
        missing: [string], mut = []
        ordinal: int, mut = 0
        for variantName in table.variants:
            if containsName(enumOrdinals, ordinal) == false:
                missing = [...missing, internedString(state, variantName)]
            ordinal += 1
        if sequenceCount(missing) == 0:
            return <exhaustive: true, uncoveredText: "">
        return <exhaustive: false, uncoveredText: "uncovered variants: " + joinedNames(missing)>
    if booleanSeen == 1:
        if trueCovered == 1 && falseCovered == 1:
            return <exhaustive: true, uncoveredText: "">
        missingCoverage := match trueCovered:
            | 0 =>
                match falseCovered:
                    | 0 => "true and false"
                    | _ => "true"
            | _ => "false"
        return <exhaustive: false, uncoveredText: "uncovered values: " + missingCoverage>
    if noneSeen == 1:
        if noneCovered == 0:
            return <exhaustive: false, uncoveredText: "uncovered: none">
        return <exhaustive: false, uncoveredText: "uncovered: the present value">
    return <exhaustive: false, uncoveredText: "the rest of the domain">

// The ordinal of the `none` variant inside one enum, when it declares one.

// The bindings an arm's pattern contributes. `bindPresent` is the §10.13 refinement: a plain binding that follows an excluded
// `none` arm names the present value, so it binds the payload instead of the optional.
fn armBindingEnvironment(state: &mut CompilerState, plan: ArmPlan, subjectVariable: int, environment: IntMap, bindPresent: int) -> IntMap:
    return match plan.direct:
        | none => plan.tested.environment
        | found =>
            if bindPresent == 1:
                match plan.arm.pattern:
                    | PatternNode::Bind(<span: patternSpan, name: name>) =>
                        payload := optionalPayloadOf(state, subjectVariable)
                        markVariableBinding(state, payload)
                        intMapPut(environment, name, payload)
                    | _ => bindingsForDirectCase(state, plan.arm.pattern, subjectVariable, environment)
            else:
                bindingsForDirectCase(state, plan.arm.pattern, subjectVariable, environment)

// The bindings a directly encoded pattern contributes, extracted at the arm's label. A variant payload is read with `LoadField`
// per part; a value payload is part 0, a record payload part per field.

// Assign a type term to every node whose result type the graph can determine on its own, and fill the variable's type slot from it.
// A node whose type is not derivable stays `dyn`: the graph says "not known here" instead of inventing a type.
// Fill the graph's variable type slots from node result types while the graph is
// still being constructed. After HDFGBuilder the graph value is read-only; the
// post-graph pass below therefore does not write these slots again.
fn fillVariableTypesFromNodes(state: &mut CompilerState):
    index: int, mut = 0
    while index < sequenceCount(state.hdfg.nodes):
        current := index
        index += 1
        node := state.hdfg.nodes[current]
        typeRow := nodeResultTypeRow(state, node, current)
        match typeRow:
            | none => next
            | found =>
                match node.destinationVariable:
                    | none => next
                    | destination =>
                        match state.hdfg.variableTypes[destination]:
                            | none => state.hdfg.variableTypes = replaceItem(state.hdfg.variableTypes, destination, found)
                            | existing => next

fn assignNodeTypes(state: &mut CompilerState) -> [int?]:
    // Node result types are post-graph type facts: the HDFG itself is not rewritten.
    nodeTypes: [int?], mut = []
    for node in state.hdfg.nodes:
        nodeTypes = [...nodeTypes, node.typeTerm]
    index: int, mut = 0
    while index < sequenceCount(state.hdfg.nodes):
        current := index
        index += 1
        node := state.hdfg.nodes[current]
        typeRow := nodeResultTypeRow(state, node, current)
        match typeRow:
            | none => next
            | found =>
                term := typeTermOfRow(state, found)
                nodeTypes = replaceItem(nodeTypes, current, term)
    return nodeTypes

// Task origins are a graph derivation: each Spawn node names the task variable it
// produces. The table is rebuilt from the graph rather than recorded during lowering.
fn taskOriginsOf(hdfg: &Hdfg) -> [TaskOrigin]:
    origins: [TaskOrigin], mut = []
    index: int, mut = 0
    while index < sequenceCount(hdfg.nodes):
        current := index
        index += 1
        node := hdfg.nodes[current]
        if node.operation == IROp::Spawn:
            match node.destinationVariable:
                | none => next
                | taskVariable =>
                    origins = [...origins, <taskVariable: taskVariable, spawnNode: current>]
    return origins

// The existence lattice of one completed graph: one entry per variable a node
// defines, plus parameter entries. This is a pure read of the HDFG and the type
// facts' parameter table; the Settlement stage installs the returned lattice.
fn existenceLatticeOf(hdfg: Hdfg, functionParameters: [[ParameterBinding]]) -> ExistenceLattice:
    entries: [Entry], mut = []
    // Parameters first: a parameter's variable is defined by the function, not by a node, so its entry has no producer and its live
    // range is the function's node range.
    functionIndex: int, mut = 0
    for bindings in functionParameters:
        functionStart := match functionIndex < sequenceCount(hdfg.dataflowFunctionStarts):
            | true => hdfg.dataflowFunctionStarts[functionIndex]
            | false => 0
        functionCount := match functionIndex < sequenceCount(hdfg.dataflowFunctionCounts):
            | true => hdfg.dataflowFunctionCounts[functionIndex]
            | false => 0
        functionEnd := functionStart + functionCount
        for binding in bindings:
            entries = [...entries, <
                variable: binding.variable
                version: 0
                definition: none
                liveStart: functionStart
                liveEnd: functionEnd
                flags: 0
                identity: ExistenceIdentity::Variable(<variable: binding.variable>)
                recipe: ExistenceRecipe::Unrecomputable
                authority: ExistenceAuthority::Single
                location: ExistenceLocation::Unassigned
                locationRef: none
                persistence: ExistencePersistence::Free
                replicability: ExistenceReplicability::Free
            >]
        functionIndex += 1
    unitEnd := sequenceCount(hdfg.nodes)
    nodeIndex: int, mut = 0
    for node in hdfg.nodes:
        match node.destinationVariable:
            | none => next
            | variable =>
                entries = [...entries, <
                    variable: variable
                    version: 0
                    definition: nodeIndex
                    liveStart: nodeIndex
                    liveEnd: unitEnd
                    flags: 0
                    identity: ExistenceIdentity::Variable(<variable: variable>)
                    recipe: ExistenceRecipe::Unrecomputable
                    authority: ExistenceAuthority::Single
                    location: ExistenceLocation::Unassigned
                    locationRef: none
                    persistence: ExistencePersistence::Free
                    replicability: ExistenceReplicability::Free
                >]
        nodeIndex += 1
    return <entries: entries>

// ── signatures ──

// A function's signature ids: each declared parameter type becomes a type id (absent and inferred both become `dyn`), and so does
// the result. Generic parameters are recorded in declaration order; an unannotated parameter is not a generic parameter, so it
// contributes none.

fn connectArgumentValues(state: &mut CompilerState, node: int, values: [int]):
    for variable in values:
        connectOperand(state, variable, node)

// `Enum::Variant(args)` / `.Variant(args)`: an enum construction, not a call. Payload values are lowered left to right and recorded
// as the construction's payload run.

// Lower an argument list into its ordered semantic values.
//
// No slots are allocated here. The HDFG records the argument order on the
// consuming node; the encoding stage materializes contiguous runs and the
// Move copies the wire contract needs.
fn lowerArgumentRun(state: &mut CompilerState, arguments: [AstNode], environment: &mut IntMap, span: Span) -> <count: int, ok: int, values: [int], diagnostics: [Diagnostic]>:
    diagnostics: [Diagnostic], mut = []
    values: [int], mut = []
    for argument in arguments:
        lowered := lowerExpression(state, argument, environment)
        diagnostics = [...diagnostics, ...lowered.diagnostics]
        match lowered.value:
            | none => next
            | found => values = [...values, found]
    return <count: sequenceCount(values), ok: 0, values: values, diagnostics: diagnostics>

// Record the semantic argument order for one node. The ordered values are the graph's relation; a call's contiguous operand slots are
// only how an encoder names them.

fn patchDefaultCaseRow(state: &mut CompilerState, rowIndex: int, targetNode: int):
    updated := <value: 0, kind: MatchCaseKind::Default, stringIndex: none, target: targetNode, flags: state.hdfg.cases[rowIndex].flags>
    state.hdfg.cases = replaceItem(state.hdfg.cases, rowIndex, updated)

// ── errors ──

fn popErrorSink(state: &mut CompilerState) -> ErrorSink?:
    count := sequenceCount(state.lowering.errorSinks)
    match count:
        | 0 => return none
        | _ => next
    sink := state.lowering.errorSinks[count - 1]
    remaining: [ErrorSink], mut = []
    index: int, mut = 0
    while index < count - 1:
        remaining = [...remaining, state.lowering.errorSinks[index]]
        index += 1
    state.lowering.errorSinks = remaining
    return sink

// Record one error transfer: the jump that leaves the current point and the variable holding the error value it carries.

fn pushErrorSink(state: &mut CompilerState, local: int):
    state.lowering.errorSinks = [...state.lowering.errorSinks, <jumps: [], payloads: [], local: local>]

// Record the semantic argument order for one node. The ordered values are the graph's relation; a call's contiguous operand slots are
// only how an encoder names them.
fn setNodeArguments(state: &mut CompilerState, node: int, values: [int]):
    if node < 0 || node >= sequenceCount(state.hdfg.nodeArguments):
        return
    state.hdfg.nodeArguments = replaceItem(state.hdfg.nodeArguments, node, values)

// Whether a match's arms cover its scrutinee's domain.
//
// The analysis is an under-approximation: it counts only coverage that is statically provable, exactly as §10.13 requires. A
// guarded arm contributes nothing unless its guard is the literal `true`; a guard group contributes its base pattern only when a
// condition is the literal `true`. When the analysis cannot prove coverage it says so, and the caller reports it rather than
// guessing.
type MatchCoverage = <
    exhaustive: bool
    uncoveredText: string
>

fn noneOrdinalIn(state: &mut CompilerState, table: EnumVariantTable) -> int?:
    lowercaseName := internString(state, "none")
    capitalizedName := internString(state, "None")
    ordinal: int, mut = 0
    for variantName in table.variants:
        if variantName == lowercaseName || variantName == capitalizedName:
            return ordinal
        ordinal += 1
    return none

// An arm covers its pattern without further conditions: no guard, or a guard that is literally `true`; a guard group covers only
// when one of its conditions is literally `true`.
fn armIsUnconditionallyCovering(state: &mut CompilerState, arm: MatchArm) -> int:
    return match arm.guard:
        | none =>
            match arm.body:
                | AstNode::GuardGroup(<span: groupSpan, arms: guardArms>) =>
                    if guardGroupHasTrueCondition(state, guardArms):
                        1
                    else:
                        0
                | _ => 1
        | present =>
            if expressionIsLiteralTrue(present):
                1
            else:
                0

// A guard group covers its base pattern when its conditions provably partition the value domain. The analysis recognizes the
// comparison partitions a source actually writes: comparing one term with one integer boundary using `<`, `<=`, `>`, `>=`,
// `==` or `!=`. Any other condition shape is not provable here and therefore not counted.
fn guardGroupHasTrueCondition(state: &mut CompilerState, guardArms: [GuardArm]) -> bool:
    subjectSignatures: [string], mut = []
    boundaries: [int], mut = []
    hasLess: int, mut = 0
    hasEqual: int, mut = 0
    hasGreater: int, mut = 0
    for guardArm in guardArms:
        if expressionIsLiteralTrue(guardArm.condition):
            return true
        witness := match comparisonWitnessOf(state, guardArm.condition):
            | none => return false
            | found => found
        if sequenceCount(subjectSignatures) == 0:
            subjectSignatures = [...subjectSignatures, witness.subject]
            boundaries = [...boundaries, witness.boundary]
        else:
            if streq(subjectSignatures[0], witness.subject) == 0 || boundaries[0] != witness.boundary:
                return false
        match witness.operatorCode:
            | BinOp::Lt =>
                hasLess = 1
            | BinOp::Le =>
                hasLess = 1
                hasEqual = 1
            | BinOp::Gt =>
                hasGreater = 1
            | BinOp::Ge =>
                hasGreater = 1
                hasEqual = 1
            | BinOp::Eq =>
                hasEqual = 1
            | BinOp::Ne =>
                hasLess = 1
                hasGreater = 1
            | _ =>
                return false
    return hasLess == 1 && hasEqual == 1 && hasGreater == 1

type ComparisonWitness = <
    subject: string
    boundary: int
    operatorCode: BinOp
>

// The comparison a condition expresses, oriented as `subject operator boundary`. A literal on the left is flipped so the
// recognizer can compare conditions by their subject and boundary.
fn comparisonWitnessOf(state: &CompilerState, expression: AstNode) -> ComparisonWitness?:
    match expression:
        | AstNode::Binary(<span: expressionSpan, left: left, right: right, operator: operatorCode>) =>
            rightLiteral := integerLiteralOfOperand(right)
            match rightLiteral:
                | found =>
                    subjectSignature := termSignatureOf(state, left)
                    match subjectSignature:
                        | none => return none
                        | signature => return <subject: signature, boundary: found, operatorCode: operatorCode>
                | none =>
                    leftLiteral := integerLiteralOfOperand(left)
                    match leftLiteral:
                        | found =>
                            subjectSignature := termSignatureOf(state, right)
                            match subjectSignature:
                                | none => return none
                                | signature => return <subject: signature, boundary: found, operatorCode: flipComparison(operatorCode)>
                        | none => return none
        | _ =>
            return none

fn integerLiteralOfOperand(expression: AstNode) -> int?:
    return match expression:
        | AstNode::Int(<span: expressionSpan, digits: digits>) => digits
        | _ => none

fn flipComparison(operatorCode: BinOp) -> BinOp:
    return match operatorCode:
        | BinOp::Lt => BinOp::Gt
        | BinOp::Le => BinOp::Ge
        | BinOp::Gt => BinOp::Lt
        | BinOp::Ge => BinOp::Le
        | _ => operatorCode

// A term's spelling as a signature: identifiers and member chains. Two conditions compare the same subject when their
// signatures are equal.
fn termSignatureOf(state: &CompilerState, expression: AstNode) -> string?:
    return match expression:
        | AstNode::Ident(<span: expressionSpan, name: name>) => internedString(state, name)
        | AstNode::Field(<span: expressionSpan, object: object, name: name, optional: optional>) =>
            match termSignatureOf(state, object):
                | none => none
                | inner => inner + "." + internedString(state, name)
        | _ => none

fn expressionIsLiteralTrue(expression: AstNode) -> bool:
    return match expression:
        | AstNode::Bool(<span: expressionSpan, value: value>) =>
            match value:
                | true => true
                | false => false
        | _ => false

fn payloadIsIrrefutable(payload: [PatternNode]) -> bool:
    for part in payload:
        if patternIsIrrefutable(part) == false:
            return false
    return true

fn patternIsIrrefutable(pattern: PatternNode) -> bool:
    return match pattern:
        | PatternNode::Wildcard(<span: patternSpan>) => true
        | PatternNode::Bind(<span: patternSpan, name: name>) => true
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) => patternIsIrrefutable(innerPattern)
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) => patternIsIrrefutable(innerPattern)
        // A relation or tuple pattern whose members are all irrefutable matches every
        // value of its shape, so it cannot be the reason an arm is rejected.
        | PatternNode::Relation(<span: patternSpan, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) => payloadIsIrrefutable(fieldPatterns)
        | PatternNode::Tuple(<span: patternSpan, elements: elements>) => payloadIsIrrefutable(elements)
        | _ => false

fn enumTableOf(state: &CompilerState, declaration: int) -> EnumVariantTable?:
    for info in state.types.preGraph.enums:
        if info.name == declaration:
            variants: [int], mut = []
            arities: [int], mut = []
            for variant in info.variants:
                variants = [...variants, variant.name]
                arities = [...arities, sequenceCount(variant.payload)]
            return <declaration: info.name, variants: variants, payloadArities: arities>
    return none

fn joinedNames(names: [string]) -> string:
    text: string, mut = ""
    for name in names:
        if strlen(text) > 0:
            text = text + ", "
        text = text + name
    return text

// ── direct dispatch ──

// One case row for a pattern that the CASE table can describe directly: literal values, enum variants, and the default arm.

// One case row for a pattern that the CASE table can describe directly: literal values, enum variants, and the default arm.
type DirectCase = <
    kind: MatchCaseKind
    value: int
    stringIndex: int?
>

fn directCaseOf(state: &mut CompilerState, pattern: PatternNode) -> DirectCase?:
    return match pattern:
        | PatternNode::Int(<span: patternSpan, digits: digits>) => <kind: MatchCaseKind::Value, value: digits, stringIndex: none>
        | PatternNode::Bool(<span: patternSpan, value: value>) =>
            <kind: MatchCaseKind::Value, value: if value => 1 else => 0, stringIndex: none>
        | PatternNode::String(<span: patternSpan, text: text>) => <kind: MatchCaseKind::String, value: 0, stringIndex: text>
        | PatternNode::Wildcard(<span: patternSpan>) => <kind: MatchCaseKind::Default, value: 0, stringIndex: none>
        | PatternNode::Bind(<span: patternSpan, name: name>) => <kind: MatchCaseKind::Default, value: 0, stringIndex: none>
        | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) =>
            if payloadIsIrrefutable(payload) == false:
                return none
            facts := match enumVariantFactsOf(state, qualifier, name):
                | none => return none
                | found => found
            return <kind: MatchCaseKind::Enum, value: facts.ordinal, stringIndex: none>
        | PatternNode::None(<span: patternSpan>) =>
            lookup := lookupNoneVariant(state)
            facts := match lookup.facts:
                | none => return none
                | found => found
            return <kind: MatchCaseKind::Enum, value: facts.ordinal, stringIndex: none>
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) => directCaseOf(state, innerPattern)
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) => directCaseOf(state, innerPattern)
        | _ => none

// Whether a match can be described by one dispatch table. A pattern that cannot be a case row of its own becomes a `Predicate`
// row holding the boolean variable its tests produced, so any pattern is encodable. The requirements left are about the table's
// meaning: no guards (a guard is evaluated after its pattern, at the arm's label; a guard-false must resume scanning later rows,
// which a single table cannot express), and a default arm only as the final arm (a default row in the middle would shadow the
// rows after it).
fn patchPredicateCaseRow(state: &mut CompilerState, rowIndex: int, conditionVariable: int, targetNode: int):
    updated := <value: conditionVariable, kind: MatchCaseKind::Predicate, stringIndex: none, target: targetNode, flags: state.hdfg.cases[rowIndex].flags>
    state.hdfg.cases = replaceItem(state.hdfg.cases, rowIndex, updated)

// The bindings an arm's pattern contributes. `bindPresent` is the §10.13 refinement: a plain binding that follows an excluded
// `none` arm names the present value, so it binds the payload instead of the optional.
fn bindingsForDirectCase(state: &mut CompilerState, pattern: PatternNode, subjectVariable: int, environment: IntMap) -> IntMap:
    return match pattern:
        | PatternNode::Bind(<span: patternSpan, name: name>) =>
            markVariableBinding(state, subjectVariable)
            intMapPut(environment, name, subjectVariable)
        | PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: payload>) => bindingsForPayload(state, payload, subjectVariable, environment)
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) => bindingsForDirectCase(state, innerPattern, subjectVariable, environment)
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) =>
            innerEnvironment := bindingsForDirectCase(state, innerPattern, subjectVariable, environment)
            markVariableBinding(state, subjectVariable)
            intMapPut(innerEnvironment, name, subjectVariable)
        | _ => environment

fn bindingsForPayload(state: &mut CompilerState, payload: [PatternNode], subjectVariable: int, environment: IntMap) -> IntMap:
    currentEnvironment: IntMap, mut = environment
    partIndex: int, mut = 0
    for part in payload:
        // A payload slot is a position, not a field name: `LoadField` never carries a
        // position, so the read goes through the positional accessor.
        partVariable := loadSlotOf(state, subjectVariable, partIndex)
        currentEnvironment = bindingsForDirectCase(state, part, partVariable, currentEnvironment)
        partIndex += 1
    return currentEnvironment

fn patchTypedCaseRow(state: &mut CompilerState, rowIndex: int, directCase: DirectCase?, targetNode: int):
    match directCase:
        | none =>
            return
        | found =>
            updated := <value: found.value, kind: found.kind, stringIndex: found.stringIndex, target: targetNode, flags: state.hdfg.cases[rowIndex].flags>
            state.hdfg.cases = replaceItem(state.hdfg.cases, rowIndex, updated)

fn registerErrorJump(state: &mut CompilerState, jumpNode: int, payloadVariable: int):
    count := sequenceCount(state.lowering.errorSinks)
    if count == 0:
        return
    sink := state.lowering.errorSinks[count - 1]
    state.lowering.errorSinks = replaceItem(state.lowering.errorSinks, count - 1, <jumps: [...sink.jumps, jumpNode], payloads: [...sink.payloads, payloadVariable], local: sink.local>)

fn makeOutcomeValue(state: &mut CompilerState, tag: int, payloadVariable: int?) -> int:
    outcomeVariable := newVariable(state)
    outcomeNode := addDataflowNode(state, IROp::MakeOutcome, outcomeVariable, tag, payloadVariable, none, none, none, none)
    recordDefinition(state, outcomeVariable, outcomeNode)
    connectOperand(state, payloadVariable, outcomeNode)
    return outcomeVariable

// The function record a callee variable names, when it was produced by `Fnaddr`.
fn staticCalleeIndex(state: &CompilerState, calleeVariable: int?) -> int?:
    return match calleeVariable:
        | none => none
        | found =>
            producer := match intTableGet(&state.hdfg.varProducers, found):
                | none => return none
                | node => node
            node := state.hdfg.nodes[producer]
            return match node.operation:
                | IROp::Fnaddr => node.operand1
                | _ => none

// After a call: a call to a function that can fail carries an `Outcome`. The Ok payload is the call's value; the Err payload jumps
// to the current error sink (the function's error return or an enclosing `catch` handler).
fn finalizeCallValue(state: &mut CompilerState, outcomeVariable: int, calleeVariable: int?, span: Span) -> int:
    calleeIndex := staticCalleeIndex(state, calleeVariable)
    // An extern function is a boundary: its raw result is already the call's value, and its errors are outside this convention. The
    // boundary adaptation stays here, in one place, instead of leaking an "is this extern" test into every caller.
    match calleeIndex:
        | none => next
        | found =>
            if functionHasNoBody(state, found):
                return outcomeVariable
    return extractOutcomeOrPropagate(state, outcomeVariable)

fn extractOutcomeOrPropagate(state: &mut CompilerState, outcomeVariable: int) -> int:
    tagVariable := newVariable(state)
    tagNode := addDataflowNode(state, IROp::LoadEnumTag, tagVariable, outcomeVariable, none, none, none, none, none)
    recordDefinition(state, tagVariable, tagNode)
    connectOperand(state, outcomeVariable, tagNode)
    zeroVariable := constantVariableFor(state, 0)
    okTest := compareVariables(state, tagVariable, zeroVariable, BinOp::Eq)
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, okTest, firstCase, 2, none, none, none)
    okLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase, okLabel)
    valueVariable := loadFieldOf(state, outcomeVariable, 0)
    successJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    errLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase + 1, errLabel)
    errorValue := loadFieldOf(state, outcomeVariable, 0)
    errorJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    registerErrorJump(state, errorJump, errorValue)
    continueLabel := createLabelNode(state)
    patchJumpTarget(state, successJump, continueLabel)
    return valueVariable

fn emitLambdaReturn(state: &mut CompilerState, value: int?):
    outcome := makeOutcomeValue(state, 0, value)
    returnNode := addDataflowNode(state, IROp::Return, none, outcome, none, none, none, 0, none)
    connectOperand(state, outcome, returnNode)

fn emitImplicitReturnIfAny(state: &mut CompilerState, value: int?):
    match value:
        | none => return
        | found => emitReturnValue(state, found, 0)

// Emit a return of `value`: a failing function wraps it as `Ok(value)`, a function that cannot fail returns it as is.
fn emitReturnValue(state: &mut CompilerState, valueVariable: int?, errored: int):
    returnedValue := makeOutcomeValue(state, errored, valueVariable)
    returnNode := addDataflowNode(state, IROp::Return, none, returnedValue, none, none, none, errored, none)
    connectOperand(state, returnedValue, returnNode)

// The function's error return: normal flow jumps over it, every recorded error transfer lands on it, the payloads merge through a
// Phi, and the function completes with `Err(payload)`.
fn emitErrorReturnBlock(state: &mut CompilerState, sink: ErrorSink?) -> [Diagnostic]:
    matched := match sink:
        | none => return []
        | found => found
    if sequenceCount(matched.jumps) == 0:
        return []
    normalJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    errLabel := createLabelNode(state)
    for jumpNode in matched.jumps:
        patchJumpTarget(state, jumpNode, errLabel)
    errorVariable := newVariable(state)
    phiNode := addDataflowNode(state, IROp::Phi, errorVariable, none, none, none, none, sequenceCount(matched.payloads), none)
    for payload in matched.payloads:
        connectOperand(state, payload, phiNode)
    recordDefinition(state, errorVariable, phiNode)
    outcome := makeOutcomeValue(state, 1, errorVariable)
    returnNode := addDataflowNode(state, IROp::Return, none, outcome, none, none, none, 1, none)
    connectOperand(state, outcome, returnNode)
    finalEnd := createLabelNode(state)
    patchJumpTarget(state, normalJump, finalEnd)
    return []

// `expr catch: | pattern => handler`: the expression is lowered with a local error sink, so every propagating call inside it lands on
// the handler. Arms pattern-match the error value in order; when no arm matches, the error completes the current function (rethrow).
fn lowerCatch(state: &mut CompilerState, span: Span, body: AstNode, arms: [CatchArm], environment: &mut IntMap) -> Lowered:
    diagnostics: [Diagnostic], mut = []
    pushErrorSink(state, 1)
    bodyLowered := lowerExpression(state, body, environment)
    localSink := popErrorSink(state)
    diagnostics = [...diagnostics, ...bodyLowered.diagnostics]
    okValue := bodyLowered.value
    sink := match localSink:
        | none => return <value: okValue, diagnostics: diagnostics>
        | found => found
    successJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    armValues: [int], mut = []
    armJumps: [int], mut = []
    // A `catch` on an expression with no error path keeps its handler bodies in the graph as unreachable code: their own diagnostics
    // still matter, and dropping them would hide errors in code the user wrote.
    errorVariableForArms := constantVariableFor(state, 0)
    if sequenceCount(sink.jumps) == 0 && sequenceCount(arms) > 0:
        for arm in arms:
            tested := lowerPatternCondition(state, arm.pattern, errorVariableForArms, *environment)
            diagnostics = [...diagnostics, ...tested.diagnostics]
            firstCase := reserveCaseRows(state, 1, 2)
            addDataflowNode(state, IROp::Match, none, constantVariableFor(state, 0), firstCase, 2, none, none, none)
            armBodyLabel := createLabelNode(state)
            armEnvironment: IntMap, mut = tested.environment
            armLowered := lowerExpression(state, arm.body, &mut armEnvironment)
            diagnostics = [...diagnostics, ...armLowered.diagnostics]
            armValueList := match armLowered.value:
                | none => []
                | found => [found]
            armValues = [...armValues, ...armValueList]
            armJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
            armJumps = [...armJumps, armJump]
            nextArmLabel := createLabelNode(state)
            patchCaseTarget(state, firstCase, armBodyLabel)
            patchCaseTarget(state, firstCase + 1, nextArmLabel)
    if sequenceCount(sink.jumps) > 0:
        handlerLabel := createLabelNode(state)
        for jumpNode in sink.jumps:
            patchJumpTarget(state, jumpNode, handlerLabel)
        errorVariable := newVariable(state)
        errorPhi := addDataflowNode(state, IROp::Phi, errorVariable, none, none, none, none, sequenceCount(sink.payloads), none)
        for payload in sink.payloads:
            connectOperand(state, payload, errorPhi)
        recordDefinition(state, errorVariable, errorPhi)
        for arm in arms:
            tested := lowerPatternCondition(state, arm.pattern, errorVariable, *environment)
            diagnostics = [...diagnostics, ...tested.diagnostics]
            condition := match tested.possible:
                | false => constantVariableFor(state, 0)
                | true =>
                    match tested.condition:
                        | none => constantVariableFor(state, 1)
                        | found => found
            firstCase := reserveCaseRows(state, 1, 2)
            addDataflowNode(state, IROp::Match, none, condition, firstCase, 2, none, none, none)
            armBodyLabel := createLabelNode(state)
            armEnvironment: IntMap, mut = tested.environment
            armLowered := lowerExpression(state, arm.body, &mut armEnvironment)
            diagnostics = [...diagnostics, ...armLowered.diagnostics]
            armValueList := match armLowered.value:
                | none => []
                | found => [found]
            armValues = [...armValues, ...armValueList]
            armJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
            armJumps = [...armJumps, armJump]
            nextArmLabel := createLabelNode(state)
            patchCaseTarget(state, firstCase, armBodyLabel)
            patchCaseTarget(state, firstCase + 1, nextArmLabel)
        // No arm matched: the error completes the current function unchanged (rethrow).
        rethrowOutcome := makeOutcomeValue(state, 1, errorVariable)
        rethrowReturn := addDataflowNode(state, IROp::Return, none, rethrowOutcome, none, none, none, 1, none)
        connectOperand(state, rethrowOutcome, rethrowReturn)
    catchEnd := createLabelNode(state)
    patchJumpTarget(state, successJump, catchEnd)
    for armJump in armJumps:
        patchJumpTarget(state, armJump, catchEnd)
    match okValue:
        | none => return <value: none, diagnostics: diagnostics>
        | found =>
            if sequenceCount(armValues) == 0:
                return <value: found, diagnostics: diagnostics>
            resultVariable := newVariable(state)
            phiNode := addDataflowNode(state, IROp::Phi, resultVariable, none, none, none, none, sequenceCount(armValues) + 1, none)
            connectOperand(state, found, phiNode)
            for armValue in armValues:
                connectOperand(state, armValue, phiNode)
            recordDefinition(state, resultVariable, phiNode)
            return <value: resultVariable, diagnostics: diagnostics>

// ── paths, modules, enum construction ──

// Whether a call target is `module.member`: the object names a module symbol rather than a local value.
fn isModuleMember(state: &CompilerState, object: AstNode, environment: &IntMap) -> bool:
    return match object:
        | AstNode::Ident(<span: span, name: name>) =>
            match intMapGet(environment, name):
                | none => symbolKindIs(state, name, SymKind::Module)
                | found => false
        | _ => false

fn symbolKindIs(state: &CompilerState, name: int, kind: SymKind) -> bool:
    for entry in state.bindings.symbols:
        if entry.name != name:
            next
        matched := match entry.kind:
            | SymKind::Module =>
                match kind:
                    | SymKind::Module => true
                    | _ => false
            | _ => false
        if matched:
            return true
    return false

// `module.f(args)`: the member is a top-level function, so the call is a static edge to its record. A module member that names
// nothing is reported instead of being turned into a method dispatch on a value that does not exist.
fn lowerModuleCall(state: &mut CompilerState, span: Span, memberName: int, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    return match functionIndexNamed(state, memberName):
        | none => <value: none, diagnostics: [unsupportedDiagnostic(span, "a module member that is not a function")]>
        | found => lowerCallToFunctionIndex(state, span, found, arguments, environment)

// A call whose target is a function record: the callee value is that record's address, and the edge is static.
fn lowerCallToFunctionIndex(state: &mut CompilerState, span: Span, functionIndex: int, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    fnVariable := newVariable(state)
    fnNode := addDataflowNode(state, IROp::Fnaddr, fnVariable, functionIndex, none, none, none, none, none)
    recordDefinition(state, fnVariable, fnNode)
    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: functionIndex, methodName: none, dynamic: false, node: none>]
    run := lowerArgumentRun(state, arguments, environment, span)
    result := newVariable(state)
    callNode := addDataflowNode(state, IROp::Call, result, fnVariable, none, run.count, none, none, none)
    setNodeArguments(state, callNode, run.values)
    recordDefinition(state, result, callNode)
    connectOperand(state, fnVariable, callNode)
    connectArgumentValues(state, callNode, run.values)
    finalValue := finalizeCallValue(state, result, fnVariable, span)
    return <value: finalValue, diagnostics: run.diagnostics>

// Lower an argument list and pack the values into one contiguous variable run.
//
// The wire convention names a call's arguments by their first variable and a count, so the variables must be adjacent. Lowering
// each argument in place is not enough: a nested call inside an argument allocates variables in between. So the values are lowered
// first, then copied, in order, into a fresh consecutive block. A copy is `Move`, and this is the only place that decides a call's
// argument layout.
fn lowerPathCall(state: &mut CompilerState, span: Span, segments: [int], arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    path := pathPartsOf(segments)
    return match enumVariantFactsOf(state, path.qualifier, path.name):
        | found => lowerEnumConstruction(state, span, found, arguments, environment)
        | none =>
            if sequenceCount(segments) >= 2:
                lowerModuleCall(state, span, path.name, arguments, environment)
            else:
                lowerCall(state, span, AstNode::Ident(<span: span, name: path.name>), arguments, environment)

type PathParts = <
    qualifier: int
    name: int
>

fn pathPartsOf(segments: [int]) -> PathParts:
    count := sequenceCount(segments)
    if count == 0:
        return <qualifier: -1, name: -1>
    if count == 1:
        return <qualifier: -1, name: segments[0]>
    return <qualifier: segments[count - 2], name: segments[count - 1]>

fn lowerEnumConstruction(state: &mut CompilerState, span: Span, facts: EnumVariantFacts, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    run := lowerArgumentRun(state, arguments, environment, span)
    if run.count != facts.payloadArity:
        return <value: none, diagnostics: [...run.diagnostics, unsupportedDiagnostic(span, "an enum construction whose payload does not match the declaration")]>
    enumVariable := newVariable(state)
    enumNode := addDataflowNode(state, IROp::MakeEnum, enumVariable, facts.ordinal, none, run.count, none, facts.declaration, none)
    setNodeArguments(state, enumNode, run.values)
    recordDefinition(state, enumVariable, enumNode)
    connectArgumentValues(state, enumNode, run.values)
    return <value: enumVariable, diagnostics: run.diagnostics>

// A path in value position: an enum construction without a payload, or a function value named by its path.
fn lowerPathValue(state: &mut CompilerState, span: Span, segments: [int], environment: &mut IntMap) -> Lowered:
    return lowerPathCall(state, span, segments, [], environment)

// ── top-level names ──

// A name that is not a local: a function value, a global, or nothing. Functions become `Fnaddr`, globals become the variable their
// top-level binding was lowered to, and an unknown name is reported.
fn resolveTopLevelValue(state: &mut CompilerState, span: Span, name: int) -> Lowered:
    match functionIndexNamed(state, name):
        | found =>
            fnVariable := newVariable(state)
            fnNode := addDataflowNode(state, IROp::Fnaddr, fnVariable, found, none, none, none, none, none)
            recordDefinition(state, fnVariable, fnNode)
            return <value: fnVariable, diagnostics: []>
        | none => next
    match intTableGet(&state.hdfg.globalVariables, name):
        | found => return <value: found, diagnostics: []>
        | none => return <value: none, diagnostics: [unsupportedDiagnostic(span, "an unbound name")]>

fn functionIndexNamed(state: &CompilerState, name: int) -> int?:
    index: int, mut = 0
    for record in state.types.preGraph.functions:
        if record.name == name && record.declaration != none:
            return index
        index += 1
    return none

// A top-level binding is evaluated once, outside any function range: its nodes are the graph's initialization section and its name
// maps to the variable holding the value.
fn lowerGlobalBinding(state: &mut CompilerState, declaration: AstNode) -> [Diagnostic]:
    return match declaration:
        | AstNode::Let(<span: span, binding: binding, value: value, ..>) =>
            globalEnvironment: IntMap, mut = intMap()
            lowered := lowerExpression(state, value, &mut globalEnvironment)
            match lowered.value:
                | none => lowered.diagnostics
                | found =>
                    match binding:
                        | PatternNode::Bind(<span: bindingSpan, name: name>) =>
                            markVariableBinding(state, found)
                            intTableSet(&mut state.hdfg.globalVariables, name, found)
                            lowered.diagnostics
                        | _ =>
                            [...lowered.diagnostics, unsupportedDiagnostic(span, "a destructuring top-level binding")]
        | _ => []

// `left && right` and `left || right` are short-circuit: the right side runs only when the left side does not decide the result.
// The two paths merge through a Phi, so the right side's calls (and their error transfers) exist only on the branch that reaches
// them.
fn lowerShortCircuit(state: &mut CompilerState, span: Span, left: AstNode, right: AstNode, operator: BinOp, environment: &mut IntMap) -> Lowered:
    diagnostics: [Diagnostic], mut = []
    leftLowered := lowerExpression(state, left, environment)
    diagnostics = [...diagnostics, ...leftLowered.diagnostics]
    leftVariable := match leftLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    decidingValue := match operator:
        | BinOp::And => 0
        | _ => 1
    decidingConstant := constantVariableFor(state, decidingValue)
    decidingTest := compareVariables(state, leftVariable, decidingConstant, BinOp::Eq)
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, decidingTest, firstCase, 2, none, none, none)
    rightLabel := createLabelNode(state)
    rightLowered := lowerExpression(state, right, environment)
    diagnostics = [...diagnostics, ...rightLowered.diagnostics]
    rightVariable := match rightLowered.value:
        | none => constantVariableFor(state, 0)
        | found => found
    rightJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    shortLabel := createLabelNode(state)
    shortVariable := constantVariableFor(state, decidingValue)
    endLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase, rightLabel)
    patchCaseTarget(state, firstCase + 1, shortLabel)
    patchJumpTarget(state, rightJump, endLabel)
    resultVariable := newVariable(state)
    phiNode := addDataflowNode(state, IROp::Phi, resultVariable, none, none, none, none, 2, none)
    connectOperand(state, rightVariable, phiNode)
    connectOperand(state, shortVariable, phiNode)
    recordDefinition(state, resultVariable, phiNode)
    return <value: resultVariable, diagnostics: diagnostics>

// ── typed constants ──

fn typedConstantVariable(state: &mut CompilerState, constantValue: int, typeId: int, scale: int?) -> int:
    variable := newVariable(state)
    node := addDataflowNode(state, IROp::Const, variable, constantValue, none, none, none, scale, none)
    recordDefinition(state, variable, node)
    state.hdfg.variableTypes = replaceItem(state.hdfg.variableTypes, variable, typeId)
    return variable

fn typedStringConstant(state: &mut CompilerState, textIndex: int) -> int:
    variable := newVariable(state)
    node := addDataflowNode(state, IROp::ConstString, variable, textIndex, none, none, none, none, none)
    recordDefinition(state, variable, node)
    state.hdfg.variableTypes = replaceItem(state.hdfg.variableTypes, variable, baseTypeRow(state, BaseTypeKind::String))
    return variable

// ── typed graph ──

// Assign a type term to every node whose result type the graph can determine on its own, and fill the variable's type slot from it.
// A node whose type is not derivable stays `dyn`: the graph says "not known here" instead of inventing a type.
fn nodeResultTypeRow(state: &mut CompilerState, node: DFNode, nodeIndex: int) -> int?:
    return match node.operation:
        | IROp::Const =>
            match node.auxiliary:
                | none => baseTypeRow(state, BaseTypeKind::Int)
                | present => baseTypeRow(state, BaseTypeKind::Dex)
        | IROp::ConstString => baseTypeRow(state, BaseTypeKind::String)
        | IROp::Binary => binaryResultTypeRow(state, node)
        | IROp::Unary => operandTypeRow(state, node.operand1)
        | IROp::Move => operandTypeRow(state, node.operand1)
        | IROp::LoadEnumTag => baseTypeRow(state, BaseTypeKind::Int)
        | IROp::IterNext => baseTypeRow(state, BaseTypeKind::Bool)
        | IROp::Format => baseTypeRow(state, BaseTypeKind::String)
        | IROp::Fnaddr => functionTypeOf(state, node.operand1)
        | IROp::Phi =>
            match unifyOperandTypes(state, nodeIndex):
                | none => none
                | found => found
        | IROp::MakeEnum =>
            match node.auxiliary:
                | none =>
                    firstPayload := match node.operand2:
                        | present => present
                        | none =>
                            match nodeIndex < sequenceCount(state.hdfg.nodeArguments):
                                | true =>
                                    arguments := state.hdfg.nodeArguments[nodeIndex]
                                    match sequenceCount(arguments):
                                        | 0 => none
                                        | _ => arguments[0]
                                | false => none
                    match firstPayload:
                        | none => none
                        | payload => optionalTypeRow(state, operandTypeOrDefault(state, payload))
                | declaration => namedTypeRow(state, declaration, state.lowering.currentProject)
        | _ => none

fn binaryResultTypeRow(state: &mut CompilerState, node: DFNode) -> int?:
    return match node.semanticOperator:
        | NodeOperator::BinaryOperator(<operator: operator>) =>
            match operator:
                | BinOp::Eq | BinOp::Ne | BinOp::Lt | BinOp::Gt | BinOp::Le | BinOp::Ge | BinOp::And | BinOp::Or | BinOp::Implies =>
                    baseTypeRow(state, BaseTypeKind::Bool)
                | _ => arithmeticTypeRow(state, node)
        | _ => arithmeticTypeRow(state, node)

fn arithmeticTypeRow(state: &mut CompilerState, node: DFNode) -> int?:
    leftType := operandTypeRow(state, node.operand1)
    rightType := operandTypeRow(state, node.operand2)
    return match leftType:
        | none => none
        | found =>
            match rightType:
                | none => none
                | other =>
                    match found == other:
                        | true => found
                        | false => none

fn operandTypeRow(state: &mut CompilerState, variable: int?) -> int?:
    return match variable:
        | none => none
        | found =>
            match state.hdfg.variableTypes[found]:
                | none => none
                | typeId => typeId

fn operandTypeOrDefault(state: &mut CompilerState, variable: int?) -> int:
    return match operandTypeRow(state, variable):
        | none => dynamicTypeRow(state)
        | found => found

// A `Phi` merges values; when every incoming value has the same type the result has it too. Inputs are the edges other nodes own
// that point at this one, because edges are stored on their producer.
fn unifyOperandTypes(state: &mut CompilerState, phiIndex: int) -> int?:
    unified: int?, mut = none
    sawInput: int, mut = 0
    for producer in state.hdfg.nodes:
        for edge in producer.edges:
            if edge.toNode != phiIndex:
                next
            producerType := operandTypeRow(state, producer.destinationVariable)
            inputType := match producerType:
                | none => return none
                | found => found
            match sawInput:
                | 0 =>
                    unified = inputType
                    sawInput = 1
                | _ =>
                    match unified:
                        | none => next
                        | existing =>
                            if existing != inputType:
                                return none
    match sawInput:
        | 0 => none
        | _ => unified

fn functionTypeOf(state: &mut CompilerState, functionIndex: int?) -> int?:
    return match functionIndex:
        | none => none
        | found =>
            match found >= 0 && found < sequenceCount(state.types.preGraph.signatureOfFunction):
                | false => none
                | true =>
                    signature := state.types.preGraph.signatureOfFunction[found]
                    functionTypeRow(state, signature.parameterTypes, signature.resultType)

// ── existence table ──

// One entry per variable a node defines. The entry records the defining node, the live range as the whole unit for now, and an
// identity of `Variable`; recipe/authority/location stay at their conservative defaults until those analyses exist.
fn signatureOfParameters(state: &mut CompilerState, parameters: [Parameter], result: TypeNode?) -> Signature:
    parameterTypes: [int], mut = []
    for parameter in parameters:
        parameterTypes = [...parameterTypes, typeIdOfTypeNode(state, parameter.type, state.lowering.currentProject)]
    return <
        parameterTypes: parameterTypes
        resultType: typeIdOfTypeNode(state, result, state.lowering.currentProject)
        genericTypes: []
    >

// The symbol index of a function by name, or `none` when collection did not declare one (a lambda, for instance).
fn findFunctionSymbol(state: &CompilerState, name: int) -> int?:
    index: int, mut = 0
    for entry in state.bindings.symbols:
        isFunction := match entry.kind:
            | SymKind::Fn => true
            | _ => false
        if entry.name == name && isFunction:
            return index
        index += 1
    return none

// ── values ──

fn loadFieldOf(state: &mut CompilerState, objectVariable: int, name: int) -> int:
    fieldVariable := newVariable(state)
    fieldNode := addDataflowNode(state, IROp::LoadField, fieldVariable, objectVariable, none, none, none, name, none)
    recordDefinition(state, fieldVariable, fieldNode)
    connectOperand(state, objectVariable, fieldNode)
    return fieldVariable

fn loadIndexOf(state: &mut CompilerState, objectVariable: int, indexVariable: int) -> int:
    indexResult := newVariable(state)
    indexNode := addDataflowNode(state, IROp::LoadIndex, indexResult, objectVariable, indexVariable, none, none, none, none)
    recordDefinition(state, indexResult, indexNode)
    connectOperand(state, objectVariable, indexNode)
    connectOperand(state, indexVariable, indexNode)
    return indexResult

fn lowerIndexAccess(state: &mut CompilerState, object: AstNode, index: AstNode, environment: &mut IntMap) -> Lowered:
    objectLowered := lowerExpression(state, object, environment)
    indexLowered := lowerExpression(state, index, environment)
    diagnostics: [Diagnostic], mut = [...objectLowered.diagnostics, ...indexLowered.diagnostics]
    objectVariable := match objectLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    indexVariable := match indexLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    return <value: loadIndexOf(state, sequenceData(state, objectVariable), indexVariable), diagnostics: diagnostics>

// Plan A: a sequence value is one reference to a two-field record
// `<data: int, length: int>`. The data field is the element storage; the
// length field is the current element count. The value stays one IR variable,
// so calls and returns need no pair ABI.
type OrExpansion = <
    arms: [MatchArm]
    diagnostics: [Diagnostic]
>

fn declaredTypeName(declared: TypeNode?) -> int:
    return match declared:
        | none => -1
        | present =>
            match present:
                | TypeNode::Named(<span: span, name: name>) => name
                | _ => -1

// The word at a fixed position inside a value: an enum payload slot, an optional's
// present value, a tuple element. Position access is `LoadIndex` — it means "the
// i-th word at this base" — while `LoadField` always names a field.
fn loadSlotOf(state: &mut CompilerState, subjectVariable: int, position: int) -> int:
    return loadIndexOf(state, subjectVariable, constantVariableFor(state, position))

// ── representation helpers ──

// A function's result representation, read from its declared result row.
fn shapeOfFunctionResult(state: &mut CompilerState, functionIndex: int) -> ValueShape:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.signatureOfFunction):
        return ValueShape::Unknown
    return shapeOfTypeRow(state, state.types.preGraph.signatureOfFunction[functionIndex].resultType)

// The value representation of an element representation.
fn elementValueShape(element: ElementShape) -> ValueShape:
    return match element:
        | ElementShape::Text => ValueShape::Text
        | ElementShape::Sequence => ValueShape::SequenceOf(<element: ElementShape::Unknown>)
        | ElementShape::Unknown => ValueShape::Unknown

// The element representation two representations share, for `[...a, ...b]`.
fn joinedValueShape(shapes: [ValueShape]) -> ElementShape:
    joined: ElementShape, mut = ElementShape::Unknown
    seen: bool, mut = false
    for shape in shapes:
        element := match shape:
            | ValueShape::Text => ElementShape::Text
            | ValueShape::SequenceOf(<element: nested>) => nested
            | ValueShape::Unknown => ElementShape::Unknown
        if seen == false:
            joined = element
            seen = true
        else:
            if joined != element:
                joined = ElementShape::Unknown
    return joined

// An element representation seen one level up, as a value representation. A
// sequence's element whose own representation is a sequence is known only one
// level: the deeper element is unknown.
fn elementShapeAsValueShape(element: ElementShape) -> ValueShape:
    return match element:
        | ElementShape::Unknown => ValueShape::Unknown
        | ElementShape::Text => ValueShape::Text
        | ElementShape::Sequence => ValueShape::SequenceOf(<element: ElementShape::Unknown>)

// The element representation a spread contributes: the inner sequence's element.
fn spreadElementShape(state: &mut CompilerState, spreadVariable: int) -> ElementShape:
    return match shapeOfVariable(state, spreadVariable):
        | ValueShape::SequenceOf(<element: element>) => element
        | _ => ElementShape::Unknown

// A diagnostic for a form this pass cannot lower. It names the form, so a report
// says what is missing rather than that something is.
fn unsupportedDiagnostic(span: Span, what: string) -> Diagnostic:
    return diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "cannot lower " + what + " in lowering yet", span)

// The span of a node, for diagnostics. A node without one reports no position
// rather than a fabricated one.
fn nodeSpanOf(node: AstNode) -> Span:
    return match node:
        | AstNode::Bool(<span: span>) => span
        | AstNode::None(<span: span>) => span
        | AstNode::Int(<span: span>) => span
        | AstNode::Dex(<span: span>) => span
        | AstNode::String(<span: span>) => span
        | AstNode::Ident(<span: span>) => span
        | AstNode::Call(<span: span>) => span
        | AstNode::Return(<span: span>) => span
        | AstNode::Binary(<span: span>) => span
        | AstNode::Block(<span: span>) => span
        | AstNode::Let(<span: span>) => span
        | _ => <start: <file: 0, line: 0, column: 0>, end: <file: 0, line: 0, column: 0>>
