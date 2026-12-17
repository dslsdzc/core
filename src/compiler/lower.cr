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
// `LoadIndex` whose auxiliary carries the semantic payload position. A value payload (`V(x)`) occupies slot 0; a record payload
// (`V(<x: int>)`) occupies one slot per declared field, in declaration order. The two shapes therefore read the same way, which
// is what lets one pattern rule serve both.
//
// Nothing here allocates a node for a statement that produces no value. A `let` binds a name to the variable its value
// produced; it is not an operation.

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

// Apply the function symbol rows collected during registration to the symbol
// type table in one pass. A per-function replaceItem would copy the whole table
// for every function, which is quadratic in the number of functions.
@[!pub]
fn applyPendingSymbolTypes(state: &mut CompilerState):
    if mutableIntMapSize(&state.pendingSymbolTypes) == 0:
        return
    rebuilt: [int?], mut = []
    index: int, mut = 0
    for row in state.types.preGraph.symbolType:
        match mutableIntMapGet(&state.pendingSymbolTypes, index):
            | none => rebuilt = [...rebuilt, row]
            | found => rebuilt = [...rebuilt, found]
        index += 1
    state.types.preGraph.symbolType = rebuilt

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
            functionIndex := sequenceCount(state.types.preGraph.functions)
            state.types.preGraph.functions = [...state.types.preGraph.functions, info]
            if mutableIntMapHas(&state.functionIndicesByName, name) == false:
                mutableIntMapPut(&mut state.functionIndicesByName, name, functionIndex)

            // The code is computed before the append, and the record is built with
            // the code already inside it: a local field assignment on a record that
            // is then appended does not survive.
            signature := signatureOfParameters(state, parameters, result)
            state.types.preGraph.signatureOfFunction = [...state.types.preGraph.signatureOfFunction, signature]
            signatureIndex := sequenceCount(state.types.preGraph.signatureOfFunction) - 1
            registered := state.types.preGraph.signatureOfFunction[signatureIndex]
            functionRow := if info.bodiless => externFunctionTypeRow(state, registered.parameterTypes, registered.resultType) else => functionTypeRow(state, registered.parameterTypes, registered.resultType)
            functionSymbol := findFunctionSymbol(state, name)
            found := match functionSymbol:
                | none => -1
                | value => value
            if found >= 0:
                mutableIntMapPut(&mut state.pendingSymbolTypes, found, functionRow)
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
fn sameLoweringSpan(left: Span, right: Span) -> bool:
    return left.start.file == right.start.file && left.start.line == right.start.line && left.start.column == right.start.column && left.end.file == right.end.file && left.end.line == right.end.line && left.end.column == right.end.column

// TypeAnalysis registers lambda function records before lowering. The record is
// matched by its source span when lowering reaches the lambda; its signature is
// therefore already part of TypeFacts[PreGraph].
fn preRegisterLambdaRecord(state: &mut CompilerState, span: Span, parameters: [Parameter]) -> int:
    index: int, mut = 0
    for candidate in state.types.preGraph.functions:
        if candidate.declaration == none && sameLoweringSpan(candidate.span, span):
            return index
        index += 1
    lambdaName := internString(state, "<lambda>")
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
    return index

// Rows lowering creates for literals, declared local types and value shapes. Type
// analysis materialises the complete closure up front so HDFG construction only
// reads the type space.
fn precomputeLoweringTypeRows(state: &mut CompilerState):
    baseTypeRow(state, BaseTypeKind::Int)
    baseTypeRow(state, BaseTypeKind::Dex)
    baseTypeRow(state, BaseTypeKind::Bool)
    baseTypeRow(state, BaseTypeKind::String)
    baseTypeRow(state, BaseTypeKind::Unit)
    baseTypeRow(state, BaseTypeKind::Char)
    baseTypeRow(state, BaseTypeKind::Never)
    dynamicTypeRow(state)
    unknownRow := addTypeRow(state, TYPE_ROW_UNKNOWN, 0, 0)
    state.pointerReferenceRow = referenceTypeRow(state, unknownRow, false)
    state.pointerMutableReferenceRow = referenceTypeRow(state, unknownRow, true)
    stringRow := baseTypeRow(state, BaseTypeKind::String)
    arrayUnknown := addTypeRow(state, TYPE_ROW_ARRAY, unknownRow, 0)
    addTypeRow(state, TYPE_ROW_ARRAY, stringRow, 0)
    addTypeRow(state, TYPE_ROW_ARRAY, arrayUnknown, 0)

// Rows node-result typing can create for Fnaddr and enum nodes. TypeAnalysis
// materialises these after all lambda signatures are registered so HDFG's
// variable-type fill and GraphDerivation only read the type space.
fn precomputePostRegistrationTypeRows(state: &mut CompilerState):
    signatureIndex: mut = 0
    for signature in state.types.preGraph.signatureOfFunction:
        external := signatureIndex < sequenceCount(state.types.preGraph.functions) && state.types.preGraph.functions[signatureIndex].bodiless
        if external => externFunctionTypeRow(state, signature.parameterTypes, signature.resultType) else => functionTypeRow(state, signature.parameterTypes, signature.resultType)
        signatureIndex += 1
    for info in state.types.preGraph.enums:
        namedTypeRow(state, info.name, state.lowering.currentProject)
        for variant in info.variants:
            for payloadType in variant.payload:
                payloadRow := typeIdOfTypeNode(state, payloadType, state.lowering.currentProject)
                optionalTypeRow(state, payloadRow)
        optionalTypeRow(state, dynamicTypeRow(state))

fn precomputeLoweringTypeNode(state: &mut CompilerState, node: TypeNode?):
    match node:
        | none => next
        | present =>
            typeIdOfTypeNode(state, present, state.lowering.currentProject)

fn relationLiteralFieldNames(entries: [UpdateEntry]) -> [int]:
    names: [int], mut = []
    for entry in entries:
        match entry.key:
            | UpdateKey::Field(<name: fieldName>) => names = [...names, fieldName]
            | _ => names = [...names, -1]
    return names

fn relationLiteralHasDynamicKey(names: [int]) -> bool:
    for name in names:
        if name < 0:
            return true
    return false

fn precomputeRelationLiteralTypeRow(state: &mut CompilerState, entries: [UpdateEntry]):
    names := relationLiteralFieldNames(entries)
    if relationLiteralHasDynamicKey(names):
        return
    unknownRow := addTypeRow(state, TYPE_ROW_UNKNOWN, 0, 0)
    fieldTypes: [int], mut = []
    for name in names:
        fieldTypes = [...fieldTypes, unknownRow]
    relationTypeRow(state, names, fieldTypes)

fn precomputeLoweringUpdateEntries(state: &mut CompilerState, entries: [UpdateEntry]):
    for entry in entries:
        match entry.key:
            | UpdateKey::DynamicKey(<expr: expression>) => precomputeLoweringAst(state, expression)
            | _ => next
        precomputeLoweringAst(state, entry.value)

fn precomputeLoweringPattern(state: &mut CompilerState, pattern: PatternNode):
    match pattern:
        | PatternNode::Variant(<payload: payload, ..>) =>
            for subPattern in payload:
                precomputeLoweringPattern(state, subPattern)
        | PatternNode::Tuple(<elements: elements, ..>) =>
            for subPattern in elements:
                precomputeLoweringPattern(state, subPattern)
        | PatternNode::Relation(<fieldPatterns: fieldPatterns, ..>) =>
            for subPattern in fieldPatterns:
                precomputeLoweringPattern(state, subPattern)
        | PatternNode::Mapping(<entries: entries, ..>) =>
            for entry in entries:
                match entry.key:
                    | UpdateKey::DynamicKey(<expr: expression>) => precomputeLoweringAst(state, expression)
                    | _ => next
                precomputeLoweringPattern(state, entry.pattern)
        | PatternNode::Range(<start: startPattern, end: endPattern, ..>) =>
            precomputeLoweringPattern(state, startPattern)
            precomputeLoweringPattern(state, endPattern)
        | PatternNode::Or(<alternatives: alternatives, ..>) =>
            for subPattern in alternatives:
                precomputeLoweringPattern(state, subPattern)
        | PatternNode::Typed(<pattern: innerPattern, ..>) =>
            precomputeLoweringPattern(state, innerPattern)
        | PatternNode::Alias(<pattern: innerPattern, ..>) =>
            precomputeLoweringPattern(state, innerPattern)
        | _ => next

fn precomputeLoweringAst(state: &mut CompilerState, node: AstNode):
    match node:
        | AstNode::Let(<binding: binding, declaredType: declaredType, value: value, ..>) =>
            precomputeLoweringTypeNode(state, declaredType)
            precomputeLoweringPattern(state, binding)
            precomputeLoweringAst(state, value)
        | AstNode::Lambda(<span: span, parameters: parameters, body: body, ..>) =>
            preRegisterLambdaRecord(state, span, parameters)
            precomputeLoweringAst(state, body)
        | AstNode::Field(<object: object, ..>) =>
            precomputeLoweringAst(state, object)
        | AstNode::Index(<object: object, index: index, ..>) =>
            precomputeLoweringAst(state, object)
            precomputeLoweringAst(state, index)
        | AstNode::Call(<callee: callee, arguments: arguments, ..>) =>
            precomputeLoweringAst(state, callee)
            for argument in arguments:
                precomputeLoweringAst(state, argument)
        | AstNode::Tuple(<elements: elements, ..>) =>
            for element in elements:
                precomputeLoweringAst(state, element)
        | AstNode::Sequence(<elements: elements, ..>) =>
            for element in elements:
                precomputeLoweringAst(state, element)
        | AstNode::Spread(<value: value, ..>) =>
            precomputeLoweringAst(state, value)
        | AstNode::Unary(<operand: operand, ..>) =>
            precomputeLoweringAst(state, operand)
        | AstNode::Binary(<left: left, right: right, ..>) =>
            precomputeLoweringAst(state, left)
            precomputeLoweringAst(state, right)
        | AstNode::Assign(<target: target, value: value, ..>) =>
            precomputeLoweringAst(state, target)
            precomputeLoweringAst(state, value)
        | AstNode::Compose(<left: left, right: right, ..>) =>
            precomputeLoweringAst(state, left)
            precomputeLoweringAst(state, right)
        | AstNode::Coalesce(<left: left, right: right, ..>) =>
            precomputeLoweringAst(state, left)
            precomputeLoweringAst(state, right)
        | AstNode::Pipeline(<left: left, right: right, ..>) =>
            precomputeLoweringAst(state, left)
            precomputeLoweringAst(state, right)
        | AstNode::Imply(<left: left, right: right, ..>) =>
            precomputeLoweringAst(state, left)
            precomputeLoweringAst(state, right)
        | AstNode::Range(<start: start, end: end, ..>) =>
            precomputeLoweringAst(state, start)
            precomputeLoweringAst(state, end)
        | AstNode::Return(<value: value, ..>) =>
            match value:
                | none => next
                | present => precomputeLoweringAst(state, present)
        | AstNode::Block(<statements: statements, ..>) =>
            for statement in statements:
                precomputeLoweringAst(state, statement)
        | AstNode::If(<condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch, ..>) =>
            precomputeLoweringAst(state, condition)
            match binding:
                | none => next
                | found => precomputeLoweringPattern(state, found)
            precomputeLoweringAst(state, thenBranch)
            match elseBranch:
                | none => next
                | found => precomputeLoweringAst(state, found)
        | AstNode::Match(<scrutinee: scrutinee, arms: arms, ..>) =>
            precomputeLoweringAst(state, scrutinee)
            for arm in arms:
                precomputeLoweringPattern(state, arm.pattern)
                match arm.guard:
                    | none => next
                    | present => precomputeLoweringAst(state, present)
                precomputeLoweringAst(state, arm.body)
        | AstNode::Loop(<body: body, ..>) =>
            precomputeLoweringAst(state, body)
        | AstNode::While(<condition: condition, body: body, ..>) =>
            precomputeLoweringAst(state, condition)
            precomputeLoweringAst(state, body)
        | AstNode::For(<pattern: pattern, source: source, body: body, ..>) =>
            precomputeLoweringPattern(state, pattern)
            precomputeLoweringAst(state, source)
            precomputeLoweringAst(state, body)
        | AstNode::Unsafe(<body: body, ..>) =>
            precomputeLoweringAst(state, body)
        | AstNode::Go(<body: body, ..>) =>
            precomputeLoweringAst(state, body)
        | AstNode::Await(<value: value, ..>) =>
            precomputeLoweringAst(state, value)
        | AstNode::Yield(<value: value, ..>) =>
            match value:
                | none => next
                | present => precomputeLoweringAst(state, present)
        | AstNode::Update(<base: base, entries: entries, ..>) =>
            precomputeLoweringAst(state, base)
            precomputeLoweringUpdateEntries(state, entries)
        | AstNode::Mapping(<entries: entries, ..>) =>
            precomputeLoweringUpdateEntries(state, entries)
        | AstNode::RelationValue(<entries: entries, ..>) =>
            precomputeRelationLiteralTypeRow(state, entries)
            precomputeLoweringUpdateEntries(state, entries)
        | AstNode::Projection(<base: base, ..>) =>
            precomputeLoweringAst(state, base)
        | AstNode::Primitive(<arguments: arguments, ..>) =>
            for argument in arguments:
                precomputeLoweringAst(state, argument)
        | AstNode::GuardGroup(<arms: arms, ..>) =>
            for arm in arms:
                precomputeLoweringAst(state, arm.condition)
                precomputeLoweringAst(state, arm.body)
        | AstNode::Catch(<body: body, arms: arms, ..>) =>
            precomputeLoweringAst(state, body)
            for arm in arms:
                precomputeLoweringPattern(state, arm.pattern)
                precomputeLoweringAst(state, arm.body)
        | AstNode::ComptimeBlock(<body: body, ..>) =>
            precomputeLoweringAst(state, body)
        | AstNode::ComptimeDecl(<body: body, ..>) =>
            precomputeLoweringAst(state, body)
        | AstNode::DeclarationItem(<declaration: declaration, ..>) =>
            preRegisterLoweringDeclarations(state, [declaration])
        | AstNode::Directive(<argument: argument, ..>) =>
            precomputeLoweringAst(state, argument)
        | AstNode::Quantified(<body: body, ..>) =>
            precomputeLoweringAst(state, body)
        | AstNode::Interp(<parts: parts, ..>) =>
            for part in parts:
                precomputeLoweringAst(state, part.expression)
        | _ => next

fn preRegisterLoweringFunction(state: &mut CompilerState, declaration: AstNode):
    match declaration:
        | AstNode::Function(<body: body, ..>) =>
            match body:
                | none => next
                | present => precomputeLoweringAst(state, present)
        | _ => next

// Mirror lowerDeclarations' order: global initializers first, then function and
// impl-method bodies. This keeps lambda function-record order stable for the
// HDFG function ranges while pre-registering every lambda.
fn preRegisterLoweringDeclarations(state: &mut CompilerState, declarations: [AstNode]):
    for declaration in declarations:
        match declaration:
            | AstNode::Let(<value: value, ..>) => precomputeLoweringAst(state, value)
            | _ => next
    for declaration in declarations:
        match declaration:
            | AstNode::ImplDecl(<methods: methods, ..>) =>
                for method in methods:
                    preRegisterLoweringFunction(state, method)
            | AstNode::Function(<..>) =>
                preRegisterLoweringFunction(state, declaration)
            | _ => next

fn lowerFunctionRecord(state: &mut CompilerState, record: AstNode, cursor: LoweringCursor) -> LoweringCursor:
    return match record:
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            firstNode := dataflowNodeCount(state)
            opened := lowerFunction(state, cursor.functionIndex, parameters, receiver, body)
            functions: [LoweredFunction], mut = cursor.functions
            if opened.lowered:
                count := dataflowNodeCount(state) - firstNode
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
                setVariableType(state, parameterVariable, declaredRow)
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

// A non-optional initializer assigned to an optional declaration is injected
// into the optional's present case. The graph records the tag and payload, not
// an implicit representation change at the store.
fn typeRowIsOptional(state: &CompilerState, row: int) -> bool:
    if row < 0 || row >= sequenceCount(state.types.preGraph.typeRows):
        return false
    return state.types.preGraph.typeRows[row].kind == TYPE_ROW_OPTIONAL

fn coerceToDeclaredType(state: &mut CompilerState, variable: int, declaredRow: int) -> int:
    if declaredRow < 0 || declaredRow >= sequenceCount(state.types.preGraph.typeRows):
        return variable
    if state.types.preGraph.typeRows[declaredRow].kind != TYPE_ROW_OPTIONAL:
        return variable
    foundType := operandTypeRow(state, variable)
    wasOptional := match foundType:
        | none => false
        | row => typeRowIsOptional(state, row)
    if wasOptional:
        return variable
    return optionalPresentValue(state, variable)

fn pointerAnnotationWidensPermission(state: &CompilerState, declaredRow: int, sourceRow: int) -> bool:
    if declaredRow < 0 || sourceRow < 0:
        return false
    if declaredRow >= sequenceCount(state.types.preGraph.typeRows) || sourceRow >= sequenceCount(state.types.preGraph.typeRows):
        return false
    declared := state.types.preGraph.typeRows[declaredRow]
    source := state.types.preGraph.typeRows[sourceRow]
    if (declared.kind == TYPE_ROW_REF || declared.kind == TYPE_ROW_PTR) == false:
        return false
    if (source.kind == TYPE_ROW_REF || source.kind == TYPE_ROW_PTR) == false:
        return false
    return declared.extra != 0 && source.extra == 0

fn lowerStatement(state: &mut CompilerState, statement: AstNode, environment: &mut IntMap) -> Lowered:
    match statement:
        | AstNode::Let(<span: span, binding: binding, value: value, mutable: mutable, declaredType: declaredType, ..>) =>
            lowered := lowerExpression(state, value, environment)
            found := match lowered.value:
                | none => return <value: none, diagnostics: lowered.diagnostics>
                | found => found
            // A declared type is the authoritative statement of the binding's
            // representation, so it overrides whatever the initializer implied.
            // An inferred binding keeps the representation inferred from its
            // initializer instead of being overwritten with Unknown.
            bindingValue: int, mut = found
            annotationDiagnostics: [Diagnostic], mut = []
            match declaredType:
                | none => next
                | present =>
                    declaredRow := typeRowOfDeclaredType(state, declaredType)
                    sourceRow := match operandTypeRow(state, found):
                        | none => -1
                        | row => row
                    if pointerAnnotationWidensPermission(state, declaredRow, sourceRow):
                        annotationDiagnostics = [...annotationDiagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaDecl, "a read-only pointer cannot initialize a writable binding", span)]
                    bindingValue = coerceToDeclaredType(state, found, declaredRow)
                    if declaredRow >= 0:
                        setVariableType(state, bindingValue, declaredRow)
            // A plain name binds the value; any other pattern destructures it through the pattern rules, which is what makes
            // `(key, value) := item` and `<x, y> := point` work as declarations.
            match binding:
                | PatternNode::Bind(<name: name>) =>
                    markVariableBinding(state, bindingValue)
                    intMapSetOn(environment, name, bindingValue)
                    if mutable:
                        setVariableMutable(state, bindingValue, 1)
                    return <value: none, diagnostics: [...lowered.diagnostics, ...annotationDiagnostics]>
                | _ =>
                    tested := lowerPatternCondition(state, binding, bindingValue, *environment)
                    intMapReplaceOn(environment, tested.environment)
                    return <value: none, diagnostics: [...lowered.diagnostics, ...annotationDiagnostics, ...tested.diagnostics]>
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
            variable := typedConstantDigitsVariable(state, digits, baseTypeRow(state, BaseTypeKind::Int), none)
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
            if operator == BinOp::Add && (shapeIsText(shapeOfVariable(state, leftVar)) || shapeIsText(shapeOfVariable(state, rightVar))):
                concatMode := typedConstantVariable(state, 1, baseTypeRow(state, BaseTypeKind::Bool), none)
                concatNode := addDataflowNode(state, IROp::Concat, result, leftVar, rightVar, none, none, none, none)
                setNodeArguments(state, concatNode, [leftVar, rightVar, concatMode])
                connectOperand(state, leftVar, concatNode)
                connectOperand(state, rightVar, concatNode)
                connectOperand(state, concatMode, concatNode)
                recordDefinition(state, result, concatNode)
                writeShapeOfVariable(state, result, ValueShape::Text)
                return <value: result, diagnostics: diagnostics>
            node := addDataflowNode(state, IROp::Binary, result, leftVar, rightVar, none, none, none, none)
            setDataflowNode(state, node, dataflowNodeAt(state, node)... {semanticOperator: NodeOperator::BinaryOperator(<operator: operator>)})
            connectOperand(state, leftVar, node)
            connectOperand(state, rightVar, node)
            recordDefinition(state, result, node)
            binaryRow := pointerSemanticsBinaryResultRow(state, operator, leftVar, rightVar)
            match binaryRow:
                | none => next
                | found => setVariableType(state, result, found)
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
            if operatorCode == UnOp::Ref:
                return lowerAddressOf(state, operand, mutable, environment)
            operandLowered := lowerExpression(state, operand, environment)
            operandVariable := match operandLowered.value:
                | none => return <value: none, diagnostics: operandLowered.diagnostics>
                | found => found
            resultVariable := newVariable(state)
            nodeOperation: IROp, mut = IROp::Unary
            match operatorCode:
                | UnOp::Ref => nodeOperation = IROp::Ref
                | UnOp::Deref => nodeOperation = IROp::Deref
                | _ => next
            unaryNode := addDataflowNode(state, nodeOperation, resultVariable, operandVariable, none, none, none, none, none)
            if nodeOperation == IROp::Unary:
                setDataflowNode(state, unaryNode, dataflowNodeAt(state, unaryNode)... {semanticOperator: NodeOperator::UnaryOperator(<operator: operatorCode>)})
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
fn declarationIsBuiltin(state: &mut CompilerState, functionIndex: int) -> bool:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.types.preGraph.functions):
        return false
    return state.types.preGraph.functions[functionIndex].builtin

// Whether a declaration's labels carry the `builtin` marker. This runs while the
// declaration is still at hand, so no label is read back out of a record later.
fn labelsCarryBuiltin(state: &mut CompilerState, labels: [AstNode]) -> bool:
    for label in labels:
        match label:
            | AstNode::Label(<span: span, name: nameIndex, forced: forced, negative: negative, arguments: arguments>) =>
                if internedStringMutable(state, nameIndex) == "builtin":
                    return true
            | _ => next
    return false

fn intrinsicKindOfNode(state: &mut CompilerState, callee: AstNode) -> IntrinsicKind?:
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
        | AstNode::Ident(<span: calleeSpan, name: name>) =>
            if typeAliasNamed(state, name):
                if sequenceCount(arguments) != 1:
                    return <value: none, diagnostics: [unsupportedDiagnostic(span, "a type alias constructor expects one relation literal")]>
                return lowerExpression(state, arguments[0], environment)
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
    result := newVariable(state)
    node := addDataflowNode(state, IROp::Call, result, calleeValue.value, none, run.count, none, none, none)
    recordIndirectCallEdge(state, calleeValue.value, node)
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
                return <value: none, diagnostics: [unsupportedDiagnostic(span, "'" + internedStringMutable(state, name) + "' is a builtin and can only be called directly")]>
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
            producer := match mutableIntMapGet(&state.pendingVarProducers, found):
                | none => intTableGet(&state.hdfgDerived.varProducers, found)
                | foundProducer => foundProducer
            match producer:
                | none => return
                | node => addDataEdge(state, node, consumer)

// A fresh variable id. Variables are numbered in lowering order, which is what makes adjacent argument variables adjacent ids.
fn newVariable(state: &mut CompilerState) -> int:
    identifier := state.hdfg.variableCount
    state.hdfg.variableCount = identifier + 1
    // Variable tables are materialized once at HDFG completion; slots are
    // addressed by variableCount and updates are patch maps during lowering.
    return identifier

fn markVariableBinding(state: &mut CompilerState, variable: int):
    if variable < 0 || variable >= state.hdfg.variableCount:
        return
    count := match mutableIntMapGet(&state.pendingVariableBindingCountMap, variable):
        | none =>
            match variable < sequenceCount(state.hdfgDerived.variableBindingCount):
                | true => state.hdfgDerived.variableBindingCount[variable]
                | false => 0
        | foundPatch => state.pendingHdfgVariableBindingCounts[foundPatch]
    if count < 2:
        setVariableBindingCount(state, variable, count + 1)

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
    if variable < 0 || variable >= state.hdfg.variableCount:
        return
    setVariableType(state, variable, shapeRowOf(state, shape))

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
    if variable < 0 || variable >= state.hdfg.variableCount:
        return ValueShape::Unknown
    typeRow := match mutableIntMapGet(&state.pendingVariableTypeMap, variable):
        | none =>
            match variable < sequenceCount(state.hdfg.variableTypes):
                | true =>
                    match state.hdfg.variableTypes[variable]:
                        | none => return ValueShape::Unknown
                        | found => found
                | false => return ValueShape::Unknown
        | foundPatch =>
            match state.pendingHdfgVariableTypes[foundPatch]:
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
    concatMode := typedConstantVariable(state, 0, baseTypeRow(state, BaseTypeKind::Bool), none)
    data := newVariable(state)
    concatNode := addDataflowNode(state, IROp::Concat, data, leftData, rightData, none, none, none, none)
    setNodeArguments(state, concatNode, [leftData, rightData, concatMode])
    recordDefinition(state, data, concatNode)
    connectOperand(state, leftData, concatNode)
    connectOperand(state, rightData, concatNode)
    connectOperand(state, concatMode, concatNode)
    leftLength := sequenceLength(state, leftVariable)
    rightLength := sequenceLength(state, rightVariable)
    length := newVariable(state)
    lengthNode := addDataflowNode(state, IROp::Binary, length, leftLength, rightLength, none, none, none, none)
    setDataflowNode(state, lengthNode, dataflowNodeAt(state, lengthNode)... {semanticOperator: NodeOperator::BinaryOperator(<operator: BinOp::Add>)})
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
    literalNames := relationLiteralFieldNames(entries)
    if relationLiteralHasDynamicKey(literalNames) == false:
        unknownRow := addTypeRow(state, TYPE_ROW_UNKNOWN, 0, 0)
        literalTypes: [int], mut = []
        for literalName in literalNames:
            literalTypes = [...literalTypes, unknownRow]
        setVariableType(state, record, relationTypeRow(state, literalNames, literalTypes))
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
    // Without a spread, lowering the elements into one allocation is the same
    // sequence and avoids the concatenation lowering that needs a runtime
    // sequence-data helper.
    hasSpread: mut = false
    for element in elements:
        match element:
            | AstNode::Spread(<span: spreadSpan, value: spreadValue>) => hasSpread = true
            | _ => next
    if hasSpread == false:
        values: [int], mut = []
        for element in elements:
            elementLowered := lowerExpression(state, element, environment)
            diagnostics = [...diagnostics, ...elementLowered.diagnostics]
            match elementLowered.value:
                | none => next
                | found =>
                    values = [...values, found]
                    elementShapes = [...elementShapes, shapeOfVariable(state, found)]
        built := sequenceOfValues(state, values)
        writeShapeOfVariable(state, built, ValueShape::SequenceOf(<element: joinedValueShape(elementShapes)>))
        return <value: built, diagnostics: diagnostics>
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
            if targetVariable < state.hdfg.variableCount:
                targetMutable := match mutableIntMapGet(&state.pendingVariableMutableMap, targetVariable):
                    | none =>
                        match targetVariable < sequenceCount(state.hdfg.variableMutable):
                            | true => state.hdfg.variableMutable[targetVariable]
                            | false => 0
                    | foundPatch => state.pendingHdfgVariableMutable[foundPatch]
                if targetMutable == 0:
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
            if pointerSemanticsIsPointer(state, objectVariable):
                sumVariable := pointerSemanticsLowerOffset(state, objectVariable, indexVariable, BinOp::Add)
                storeNode := addDataflowNode(state, IROp::StorePtr, none, sumVariable, valueVariable, none, none, none, none)
                connectOperand(state, sumVariable, storeNode)
                connectOperand(state, valueVariable, storeNode)
                return <value: none, diagnostics: diagnostics>
            storeNode := addDataflowNode(state, IROp::StoreIndex, none, objectVariable, indexVariable, valueVariable, none, none, none)
            connectOperand(state, objectVariable, storeNode)
            connectOperand(state, indexVariable, storeNode)
            connectOperand(state, valueVariable, storeNode)
            return <value: none, diagnostics: diagnostics>
        | AstNode::Unary(<span: targetSpan, operator: operator, operand: operand, mutable: mutable>) =>
            match operator:
                | UnOp::Deref =>
                    pointerLowered := lowerExpression(state, operand, environment)
                    diagnostics = [...diagnostics, ...pointerLowered.diagnostics]
                    pointerVariable := match pointerLowered.value:
                        | none => return <value: none, diagnostics: diagnostics>
                        | found => found
                    storeNode := addDataflowNode(state, IROp::StorePtr, none, pointerVariable, valueVariable, none, none, none, none)
                    connectOperand(state, pointerVariable, storeNode)
                    connectOperand(state, valueVariable, storeNode)
                    return <value: none, diagnostics: diagnostics>
                | _ =>
                    return <value: none, diagnostics: [...diagnostics, unsupportedDiagnostic(targetSpan, "an assignment target that is not a place")]>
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
    resultVariable := newVariable(state)
    presentJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    absentLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase + 1, absentLabel)
    absentValue := optionalAbsentValue(state)
    endLabel := createLabelNode(state)
    patchJumpTarget(state, presentJump, endLabel)
    addMergePhi(state, resultVariable, [presentValue, absentValue])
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
    resultVariable := newVariable(state)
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
    addMergePhi(state, resultVariable, [payloadVariable, rightVariable])
    return <value: resultVariable, diagnostics: diagnostics>

// A lambda is a nested function value. Its body is lowered inside its own function range; parameter names are fresh variables,
// and the enclosing bindings stay visible so a captured name resolves to the outer variable. The capture set itself is a graph
// derivation (§8.12): the outer variables the nested range uses are exactly the captures, so the `Fnaddr` node needs no list.
fn lowerLambda(state: &mut CompilerState, span: Span, parameters: [Parameter], body: AstNode, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    functionIndex: int, mut = -1
    candidateIndex: int, mut = 0
    for candidate in state.types.preGraph.functions:
        if functionIndex < 0 && candidate.declaration == none && sameLoweringSpan(candidate.span, span):
            functionIndex = candidateIndex
        candidateIndex += 1
    if functionIndex < 0:
        return <value: none, diagnostics: [unsupportedDiagnostic(span, "lambda function record was not pre-registered by TypeAnalysis")]>
    outerFunction := state.lowering.currentFunction
    state.lowering.currentFunction = functionIndex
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

// `@comptime(e)` is transparent because compile-time evaluation is automatic. The metadata queries
// (`@sizeOf`, `@typeInfo`, ...) need the type layer to have a value to answer with, so they are reported rather than guessed.
fn lowerPrimitive(state: &mut CompilerState, span: Span, kind: PrimitiveKind, arguments: [AstNode], environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    return match kind:
        | PrimitiveKind::Comptime =>
            match sequenceCount(arguments):
                | 0 => <value: none, diagnostics: [unsupportedDiagnostic(span, "comptime without an argument")]>
                | _ => lowerExpression(state, arguments[0], environment)
        | _ =>
            return lowerTypeQuery(state, span, kind, arguments, environment)

fn lowerAddressOfGeneric(state: &mut CompilerState, operand: AstNode, mutable: bool, environment: &mut IntMap) -> Lowered:
    operandLowered := lowerExpression(state, operand, environment)
    operandVariable := match operandLowered.value:
        | none => return <value: none, diagnostics: operandLowered.diagnostics>
        | found => found
    referenceVariable := newVariable(state)
    referenceNode := addDataflowNode(state, IROp::Ref, referenceVariable, operandVariable, none, none, none, if mutable => 1 else => 0, none)
    recordDefinition(state, referenceVariable, referenceNode)
    connectOperand(state, operandVariable, referenceNode)
    referenceRow := state.pointerReferenceRow
    if mutable:
        referenceRow = state.pointerMutableReferenceRow
    setVariableType(state, referenceVariable, referenceRow)
    return <value: referenceVariable, diagnostics: operandLowered.diagnostics>

fn lowerIndexAddress(state: &mut CompilerState, object: AstNode, index: AstNode, mutable: bool, environment: &mut IntMap) -> Lowered:
    objectLowered := lowerExpression(state, object, environment)
    indexLowered := lowerExpression(state, index, environment)
    diagnostics: [Diagnostic], mut = [...objectLowered.diagnostics, ...indexLowered.diagnostics]
    objectVariable := match objectLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    indexVariable := match indexLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    addressVariable := newVariable(state)
    addressNode := addDataflowNode(state, IROp::AddrIndex, addressVariable, objectVariable, indexVariable, none, none, if mutable => 1 else => 0, none)
    recordDefinition(state, addressVariable, addressNode)
    connectOperand(state, objectVariable, addressNode)
    connectOperand(state, indexVariable, addressNode)
    referenceRow := state.pointerReferenceRow
    if mutable:
        referenceRow = state.pointerMutableReferenceRow
    setVariableType(state, addressVariable, referenceRow)
    return <value: addressVariable, diagnostics: diagnostics>

fn lowerFieldAddress(state: &mut CompilerState, operand: AstNode, object: AstNode, name: int, mutable: bool, environment: &mut IntMap) -> Lowered:
    objectLowered := lowerExpression(state, object, environment)
    objectVariable := match objectLowered.value:
        | none => return <value: none, diagnostics: objectLowered.diagnostics>
        | found => found
    fieldIndex := pointerSemanticsFieldOrdinal(state, objectVariable, name, 0)
    if fieldIndex < 0:
        return lowerAddressOfGeneric(state, operand, mutable, environment)
    indexVariable := constantVariableFor(state, fieldIndex)
    addressVariable := newVariable(state)
    addressNode := addDataflowNode(state, IROp::AddrIndex, addressVariable, objectVariable, indexVariable, none, none, if mutable => 1 else => 0, none)
    recordDefinition(state, addressVariable, addressNode)
    connectOperand(state, objectVariable, addressNode)
    connectOperand(state, indexVariable, addressNode)
    referenceRow := state.pointerReferenceRow
    if mutable:
        referenceRow = state.pointerMutableReferenceRow
    setVariableType(state, addressVariable, referenceRow)
    return <value: addressVariable, diagnostics: objectLowered.diagnostics>

fn lowerAddressOf(state: &mut CompilerState, operand: AstNode, mutable: bool, environment: &mut IntMap) -> Lowered:
    return match operand:
        | AstNode::Index(<object: object, index: index, optional: optional>) =>
            if optional => lowerAddressOfGeneric(state, operand, mutable, environment) else => lowerIndexAddress(state, object, index, mutable, environment)
        | AstNode::Field(<object: object, name: name, optional: optional, ..>) =>
            if optional => lowerAddressOfGeneric(state, operand, mutable, environment) else => lowerFieldAddress(state, operand, object, name, mutable, environment)
        | _ => lowerAddressOfGeneric(state, operand, mutable, environment)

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
    setDataflowNode(state, formatNode, dataflowNodeAt(state, formatNode)... {format: format})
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
    for index in 0..frameCount - 1:
        remaining = [...remaining, state.lowering.loopStack[index]]
    state.lowering.loopStack = remaining
    return frame

fn replaceLoopFrame(state: &mut CompilerState, frame: LoopFrame):
    frameCount := sequenceCount(state.lowering.loopStack)
    match frameCount:
        | 0 => return
        | _ => next
    remaining: [LoopFrame], mut = []
    for index in 0..frameCount - 1:
        remaining = [...remaining, state.lowering.loopStack[index]]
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
fn incrementVariable(state: &mut CompilerState, valueVariable: int) -> int:
    one := constantVariableFor(state, 1)
    incrementVariableResult := newVariable(state)
    node := addDataflowNode(state, IROp::Binary, incrementVariableResult, valueVariable, one, none, none, none, none)
    setDataflowNode(state, node, dataflowNodeAt(state, node)... {semanticOperator: NodeOperator::BinaryOperator(<operator: BinOp::Add>)})
    connectOperand(state, valueVariable, node)
    connectOperand(state, one, node)
    recordDefinition(state, incrementVariableResult, node)
    return incrementVariableResult

fn lowerSequenceFor(state: &mut CompilerState, span: Span, pattern: PatternNode, sourceVariable: int, body: AstNode, environment: &mut IntMap, diagnostics: [Diagnostic]) -> Lowered:
    data := sequenceData(state, sourceVariable)
    length := sequenceLength(state, sourceVariable)
    indexVariable := constantVariableFor(state, 0)
    loopStartLabel := createLabelNode(state)
    pushLoopFrame(state)
    conditionValue := compareVariables(state, indexVariable, length, BinOp::Lt)
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, conditionValue, firstCase, 2, none, none, none)
    bodyLabel := createLabelNode(state)
    elementVariable := loadIndexOf(state, data, indexVariable)
    writeShapeOfVariable(state, elementVariable, iterationElementShape(state, sourceVariable))
    bound := bindIterationPattern(state, pattern, elementVariable, *environment)
    diagnostics = [...diagnostics, ...bound.diagnostics]
    bodyEnvironment: IntMap, mut = bound.environment
    bodyLowered := lowerExpression(state, body, &mut bodyEnvironment)
    diagnostics = [...diagnostics, ...bodyLowered.diagnostics]
    increment := incrementVariable(state, indexVariable)
    store := addDataflowNode(state, IROp::Store, none, indexVariable, increment, none, none, none, none)
    connectOperand(state, indexVariable, store)
    connectOperand(state, increment, store)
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

fn lowerRangeFor(state: &mut CompilerState, span: Span, pattern: PatternNode, rangeStart: AstNode, rangeEnd: AstNode, inclusive: bool, body: AstNode, environment: &mut IntMap, diagnostics: [Diagnostic]) -> Lowered:
    startLowered := lowerExpression(state, rangeStart, environment)
    endLowered := lowerExpression(state, rangeEnd, environment)
    diagnostics = [...diagnostics, ...startLowered.diagnostics, ...endLowered.diagnostics]
    startVariable := match startLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    endVariable := match endLowered.value:
        | none => return <value: none, diagnostics: diagnostics>
        | found => found
    indexVariable := startVariable
    loopStartLabel := createLabelNode(state)
    pushLoopFrame(state)
    comparator := if inclusive => BinOp::Le else => BinOp::Lt
    conditionValue := compareVariables(state, indexVariable, endVariable, comparator)
    firstCase := reserveCaseRows(state, 1, 2)
    addDataflowNode(state, IROp::Match, none, conditionValue, firstCase, 2, none, none, none)
    bodyLabel := createLabelNode(state)
    bound := bindIterationPattern(state, pattern, indexVariable, *environment)
    diagnostics = [...diagnostics, ...bound.diagnostics]
    bodyEnvironment: IntMap, mut = bound.environment
    bodyLowered := lowerExpression(state, body, &mut bodyEnvironment)
    diagnostics = [...diagnostics, ...bodyLowered.diagnostics]
    increment := incrementVariable(state, indexVariable)
    store := addDataflowNode(state, IROp::Store, none, indexVariable, increment, none, none, none, none)
    connectOperand(state, indexVariable, store)
    connectOperand(state, increment, store)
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

// `for` over a sequence or numeric range. Both lower to an explicit index
// variable and LoadIndex, so the backend needs no separate iterator object.
fn lowerFor(state: &mut CompilerState, span: Span, pattern: PatternNode, source: AstNode, body: AstNode, environment: &mut IntMap) -> Lowered:
    state.lowering.currentSpan = span
    diagnostics: [Diagnostic], mut = []
    match source:
        | AstNode::Range(<span: rangeSpan, start: rangeStart, end: rangeEnd, inclusive: rangeInclusive>) =>
            return lowerRangeFor(state, span, pattern, rangeStart, rangeEnd, rangeInclusive, body, environment, diagnostics)
        | _ => next
    sourceLowered := lowerExpression(state, source, environment)
    diagnostics = [...diagnostics, ...sourceLowered.diagnostics]
    sourceVariable := match sourceLowered.value:
        | none => return <value: none, diagnostics: [...diagnostics, unsupportedDiagnostic(span, "an iteration source that produces no value")]>
        | found => found
    match shapeOfVariable(state, sourceVariable):
        | ValueShape::Text => return <value: none, diagnostics: [...diagnostics, unsupportedDiagnostic(span, "iterating a byte buffer")]>
        | _ => next
    return lowerSequenceFor(state, span, pattern, sourceVariable, body, environment, diagnostics)

// The representation of the elements a `for` yields.
fn iterationElementShape(state: &mut CompilerState, sourceVariable: int) -> ValueShape:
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

// A control-flow merge value: one Phi node with a data edge from each branch
// that reaches the merge. The incoming variables remain ordinary branch values;
// the Phi is the merge point's single definition.
fn addMergePhi(state: &mut CompilerState, destination: int, sources: [int]) -> int:
    phiNode := addDataflowNode(state, IROp::Phi, destination, none, none, none, none, none, none)
    recordDefinition(state, destination, phiNode)
    for source in sources:
        connectOperand(state, source, phiNode)
    return phiNode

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
    runtimeResult := newVariable(state)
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
                    addMergePhi(state, runtimeResult, [found, other])
                    return <value: runtimeResult, diagnostics: diagnostics>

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
        expansion := expandOrArms(arms)
        expandedArms = expansion.arms
        diagnostics = [...diagnostics, ...expansion.diagnostics]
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
    runtimeResult := newVariable(state)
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
        for planIndex in segmentStart..segmentEnd:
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
        row: int, mut = firstCase
        for labelIndex in 0..segmentEnd - segmentStart:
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
                | found =>
                    armValues = [...armValues, found]
    matchEndLabel := createLabelNode(state)
    for jumpNode in jumpNodes:
        patchJumpTarget(state, jumpNode, matchEndLabel)
    if sequenceCount(armValues) > 0:
        addMergePhi(state, runtimeResult, armValues)
    return <value: runtimeResult, diagnostics: diagnostics>

// The latest row, including updates recorded in the construction overlay.
fn caseRowOf(state: &CompilerState, rowIndex: int) -> DFMatchCase:
    match mutableIntMapGet(&state.pendingCaseUpdateSlots, rowIndex):
        | none => return state.hdfg.cases[rowIndex]
        | slot =>
            if slot >= 0 && slot < sequenceCount(state.pendingCaseUpdates):
                return state.pendingCaseUpdates[slot]
            return state.hdfg.cases[rowIndex]

fn replaceCaseRow(state: &mut CompilerState, rowIndex: int, updated: DFMatchCase):
    slot := sequenceCount(state.pendingCaseUpdates)
    state.pendingCaseUpdates = [...state.pendingCaseUpdates, updated]
    mutableIntMapPut(&mut state.pendingCaseUpdateSlots, rowIndex, slot)

// Apply recorded case-row updates once, instead of copying the whole table on
// every patch.
@[!pub]
fn materializeCaseUpdates(state: &mut CompilerState):
    if mutableIntMapSize(&state.pendingCaseUpdateSlots) == 0:
        return
    rebuilt: [DFMatchCase], mut = []
    index: int, mut = 0
    for row in state.hdfg.cases:
        match mutableIntMapGet(&state.pendingCaseUpdateSlots, index):
            | none => rebuilt = [...rebuilt, row]
            | slot =>
                if slot >= 0 && slot < sequenceCount(state.pendingCaseUpdates):
                    rebuilt = [...rebuilt, state.pendingCaseUpdates[slot]]
                else:
                    rebuilt = [...rebuilt, row]
        index += 1
    state.hdfg.cases = rebuilt

// A row's target, patched while keeping what the row decides.
fn patchCaseTarget(state: &mut CompilerState, rowIndex: int, targetNode: int):
    row := caseRowOf(state, rowIndex)
    updated := <value: row.value, kind: row.kind, stringIndex: row.stringIndex, target: targetNode, flags: row.flags>
    replaceCaseRow(state, rowIndex, updated)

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

fn expandOrArms(arms: [MatchArm]) -> <arms: [MatchArm], diagnostics: [Diagnostic]>:
    expanded: [MatchArm], mut = []
    diagnostics: [Diagnostic], mut = []
    for arm in arms:
        problem := orBindingProblem(arm.pattern)
        match problem:
            | none =>
                for alternativePattern in expandPatternAlternatives(arm.pattern):
                    expanded = [...expanded, <span: arm.span, pattern: alternativePattern, guard: arm.guard, body: arm.body>]
            | message =>
                diagnostics = [...diagnostics, unsupportedDiagnostic(arm.span, message)]
    return <arms: expanded, diagnostics: diagnostics>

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
        | PatternNode::Sequence(<span: patternSpan, elements: elements, rest: rest>) =>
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
        | PatternNode::Sequence(<span: patternSpan, elements: elements, rest: rest>) => fieldBindingNames(elements, rest)
        | PatternNode::Relation(<span: patternSpan, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) => fieldBindingNames(fieldPatterns, rest)
        | PatternNode::Mapping(<span: patternSpan, entries: entries, rest: rest>) => entryBindingNames(entries, rest)
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) => patternBindingNames(innerPattern)
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) => [...patternBindingNames(innerPattern), name]
        | PatternNode::Rest(<span: patternSpan, name: name>) => if name < 0 => [] else => [name]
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
        | present =>
            if present.name >= 0:
                names = [...names, present.name]
    return names

fn entryBindingNames(entries: [PatternEntry], rest: RestBinding?) -> [int]:
    names: [int], mut = []
    for entry in entries:
        names = [...names, ...patternBindingNames(entry.pattern)]
    match rest:
        | none => next
        | present =>
            if present.name >= 0:
                names = [...names, present.name]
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
                return [PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: []>)]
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
            return [PatternNode::Variant(<span: patternSpan, qualifier: qualifier, name: name, payload: rebuiltParts>)]
        | PatternNode::Tuple(<span: patternSpan, elements: elements>) =>
            expandedTuples: [PatternNode], mut = []
            for combination in combineAlternatives(patternAlternatives(elements)):
                expandedTuples = [...expandedTuples, PatternNode::Tuple(<span: patternSpan, elements: combination>)]
            return expandedTuples
        | PatternNode::Sequence(<span: patternSpan, elements: elements, rest: rest>) =>
            expandedSequences: [PatternNode], mut = []
            for combination in combineAlternatives(patternAlternatives(elements)):
                expandedSequences = [...expandedSequences, PatternNode::Sequence(<span: patternSpan, elements: combination, rest: rest>)]
            return expandedSequences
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
            return [PatternNode::Relation(<span: patternSpan, fieldNames: fieldNames, fieldPatterns: rebuiltPatterns, rest: rest>)]
        | PatternNode::Mapping(<span: patternSpan, entries: entries, rest: rest>) =>
            expandedMappings: [PatternNode], mut = []
            for combination in combineAlternatives(entryAlternatives(entries)):
                expandedMappings = [...expandedMappings, PatternNode::Mapping(<span: patternSpan, entries: entriesWithPatterns(entries, combination), rest: rest>)]
            return expandedMappings
        | PatternNode::Range(<span: patternSpan, start: rangeStart, end: rangeEnd, inclusive: inclusive>) =>
            expandedRanges: [PatternNode], mut = []
            for startAlternative in expandPatternAlternatives(rangeStart):
                for endAlternative in expandPatternAlternatives(rangeEnd):
                    expandedRanges = [...expandedRanges, PatternNode::Range(<span: patternSpan, start: startAlternative, end: endAlternative, inclusive: inclusive>)]
            return expandedRanges
        | PatternNode::Typed(<span: patternSpan, pattern: innerPattern, type: annotation>) =>
            expandedTyped: [PatternNode], mut = []
            for expandedInner in expandPatternAlternatives(innerPattern):
                expandedTyped = [...expandedTyped, PatternNode::Typed(<span: patternSpan, pattern: expandedInner, type: annotation>)]
            return expandedTyped
        | PatternNode::Alias(<span: patternSpan, pattern: innerPattern, name: name>) =>
            expandedAliases: [PatternNode], mut = []
            for expandedInner in expandPatternAlternatives(innerPattern):
                expandedAliases = [...expandedAliases, PatternNode::Alias(<span: patternSpan, pattern: expandedInner, name: name>)]
            return expandedAliases
        | _ => [pattern]

// The cartesian product of per-slot alternatives. No slots yields one empty combination, which is the identity of the product.
fn patternAlternatives(patterns: [PatternNode]) -> [[PatternNode]]:
    slotAlternatives: [[PatternNode]], mut = []
    for pattern in patterns:
        slotAlternatives = [...slotAlternatives, expandPatternAlternatives(pattern)]
    return slotAlternatives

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
            return literalDigitsConditionOfType(state, subjectVariable, digits, baseTypeRow(state, BaseTypeKind::Int), environment)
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
        | PatternNode::Sequence(<span: patternSpan, elements: elements, rest: rest>) =>
            return sequenceCondition(state, patternSpan, subjectVariable, elements, rest, environment)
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
            // so the name stands for the subject here as well. A bare `..` consumes nothing and binds nothing.
            if name < 0:
                return <condition: none, environment: environment, possible: true, diagnostics: []>
            markVariableBinding(state, subjectVariable)
            boundEnvironment: IntMap = intMapPut(environment, name, subjectVariable)
            return <condition: none, environment: boundEnvironment, possible: true, diagnostics: []>
        | _ =>
            return <condition: none, environment: environment, possible: false, diagnostics: [unsupportedDiagnostic(patternNodeSpanOf(pattern), "this pattern shape")]>

// A literal pattern compares the subject with a constant of the same shape.
fn literalDigitsConditionOfType(state: &mut CompilerState, subjectVariable: int, digitsIndex: int, literalType: int, environment: IntMap) -> ConditionedPattern:
    literalVariable := constantDigitsVariable(state, digitsIndex, none)
    return <condition: compareVariables(state, subjectVariable, literalVariable, BinOp::Eq), environment: environment, possible: true, diagnostics: []>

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

// A sequence pattern checks the length and each fixed element, then optionally
// binds the unconsumed suffix. The rest slice has no lowering representation yet,
// so a named rest is reported instead of being bound to the wrong value.
fn sequenceCondition(state: &mut CompilerState, patternSpan: Span, subjectVariable: int, elements: [PatternNode], rest: RestBinding?, environment: IntMap) -> ConditionedPattern:
    currentEnvironment: IntMap, mut = environment
    diagnostics: [Diagnostic], mut = []
    lengthVariable := sequenceLength(state, subjectVariable)
    fixedLength := constantVariableFor(state, sequenceCount(elements))
    currentCondition: int? = match rest:
        | none => compareVariables(state, lengthVariable, fixedLength, BinOp::Eq)
        | present => compareVariables(state, lengthVariable, fixedLength, BinOp::Ge)
    match rest:
        | none => next
        | present =>
            if present.name >= 0:
                diagnostics = [...diagnostics, unsupportedDiagnostic(patternSpan, "a sequence rest binding in lowering")]
    data := sequenceData(state, subjectVariable)
    elementIndex: int, mut = 0
    for element in elements:
        indexVariable := constantVariableFor(state, elementIndex)
        elementVariable := loadIndexOf(state, data, indexVariable)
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
    setDataflowNode(state, comparisonNode, dataflowNodeAt(state, comparisonNode)... {semanticOperator: NodeOperator::BinaryOperator(<operator: operator>)})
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
    digitsIndex := internString(state, intStr(constantValue))
    constantNode := addDataflowNode(state, IROp::Const, constantVariable, digitsIndex, none, none, none, constantScale, none)
    recordDefinition(state, constantVariable, constantNode)
    return constantVariable

// A constant whose value is already interned decimal text, as produced by the
// parser for an integer literal or a pattern integer.
fn constantDigitsVariable(state: &mut CompilerState, digitsIndex: int, constantScale: int?) -> int:
    constantVariable := newVariable(state)
    constantNode := addDataflowNode(state, IROp::Const, constantVariable, digitsIndex, none, none, none, constantScale, none)
    recordDefinition(state, constantVariable, constantNode)
    return constantVariable

fn createLabelNode(state: &mut CompilerState) -> int:
    return addDataflowNode(state, IROp::Label, none, none, none, none, none, none, none)

fn reserveCaseRows(state: &mut CompilerState, rowFlags: int, rowCount: int) -> int:
    firstRow := sequenceCount(state.hdfg.cases)
    for rowIndex in 0..rowCount:
        // A two-row table is the internal boolean dispatch used by if/while,
        // presence tests and coercions: the first case is `true`, the second
        // `false`. Pattern tables overwrite every row's value when they patch
        // direct or predicate cases.
        caseValue := if rowCount == 2 && rowIndex == 0 => 1 else => 0
        state.hdfg.cases = [...state.hdfg.cases, <value: caseValue, kind: MatchCaseKind::Value, stringIndex: none, target: -1, flags: rowFlags>]
    return firstRow

fn patchCaseRow(state: &mut CompilerState, rowIndex: int, caseValue: int, targetNode: int):
    row := caseRowOf(state, rowIndex)
    updated := <value: caseValue, kind: row.kind, stringIndex: row.stringIndex, target: targetNode, flags: row.flags>
    replaceCaseRow(state, rowIndex, updated)

fn patchJumpTarget(state: &mut CompilerState, jumpNode: int, targetLabel: int):
    node := dataflowNodeAt(state, jumpNode)
    updated := node... {
        operand1: targetLabel
    }
    setDataflowNode(state, jumpNode, updated)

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
        | PatternNode::Sequence(<span: patternSpan>) => patternSpan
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
fn enumVariantFactsOf(state: &mut CompilerState, qualifier: int, name: int) -> EnumVariantFacts?:
    if qualifier >= 0:
        index := match mutableIntMapGet(&state.enumIndicesByName, qualifier):
            | none => return none
            | found => found
        info := state.types.preGraph.enums[index]
        ordinal: int, mut = 0
        for variant in info.variants:
            if variant.name == name:
                return <declaration: info.name, ordinal: ordinal, payloadArity: sequenceCount(variant.payload)>
            ordinal += 1
        return none
    enumIndex := match mutableIntMapGet(&state.variantFirstEnumByName, name):
        | none => return none
        | found => found
    ordinal := match mutableIntMapGet(&state.variantFirstOrdinalByName, name):
        | none => 0
        | found => found
    arity := match mutableIntMapGet(&state.variantFirstArityByName, name):
        | none => 0
        | found => found
    return <declaration: state.types.preGraph.enums[enumIndex].name, ordinal: ordinal, payloadArity: arity>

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
    if state.noneVariantFactsIndexed:
        return state.noneVariantFacts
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
            if present.name >= 0:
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

fn decimalLiteralOf(state: &mut CompilerState, textIndex: int) -> DecimalLiteral?:
    text := internedStringMutable(state, textIndex)
    textLength := strlen(text)
    position: int, mut = 0
    negative: int, mut = 0
    if textLength > 0 && textByte(text, position) == 45:
        negative = 1
        position += 1
    digits: int, mut = 0
    fractionDigits: int, mut = 0
    sawDigit: int, mut = 0
    inFraction: int, mut = 0
    exponentValue: int, mut = 0
    while position < textLength:
        digitKind := decimalByteKind(textByte(text, position))
        match digitKind:
            | DecimalByte::Digit =>
                digitValue := textByte(text, position) - 48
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
    if scale < 0:
        for step in 0..0 - scale:
            digits = digits * 10
        scale = 0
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
    if position < textLength && textByte(text, position) == 45:
        sign = -1
        position += 1
    if position < textLength && textByte(text, position) == 43:
        position += 1
    value: int, mut = 0
    sawDigit: int, mut = 0
    for digitPosition in position..textLength:
        byteValue := textByte(text, digitPosition)
        if byteValue < 48 || byteValue > 57:
            break
        value = value * 10 + (byteValue - 48)
        sawDigit = 1
    if sawDigit == 0:
        return 0
    return sign * value

// Keep `functionParameters` aligned with `functions`: a function record without parameters still gets an empty list.
fn recordFunctionParameters(state: &mut CompilerState, functionIndex: int, bindings: [ParameterBinding]):
    slot := sequenceCount(state.pendingFunctionParameterLists)
    state.pendingFunctionParameterLists = [...state.pendingFunctionParameterLists, bindings]
    mutableIntMapPut(&mut state.pendingFunctionParameterSlots, functionIndex, slot)
    if functionIndex + 1 > state.pendingFunctionParameterLimit:
        state.pendingFunctionParameterLimit = functionIndex + 1

fn functionParameterBindingsOf(state: &CompilerState, functionIndex: int) -> [ParameterBinding]:
    if functionIndex < 0:
        return []
    match mutableIntMapGet(&state.pendingFunctionParameterSlots, functionIndex):
        | none =>
            if functionIndex < sequenceCount(state.hdfg.functionParameters):
                return state.hdfg.functionParameters[functionIndex]
            return []
        | slot =>
            if slot >= 0 && slot < sequenceCount(state.pendingFunctionParameterLists):
                return state.pendingFunctionParameterLists[slot]
            return []

// Materialize function parameter bindings after lowering; gaps stay empty lists.
@[!pub]
fn materializeFunctionParameters(state: &mut CompilerState):
    parameters: [[ParameterBinding]], mut = []
    state.parameterFunctionsByVariable = mutableIntMap()
    state.parameterPositionsByVariable = mutableIntMap()
    for functionIndex in 0..state.pendingFunctionParameterLimit:
        bindings: [ParameterBinding], mut = []
        match mutableIntMapGet(&state.pendingFunctionParameterSlots, functionIndex):
            | none => next
            | slot =>
                if slot >= 0 && slot < sequenceCount(state.pendingFunctionParameterLists):
                    bindings = state.pendingFunctionParameterLists[slot]
        position: int, mut = 0
        for binding in bindings:
            mutableIntMapPut(&mut state.parameterFunctionsByVariable, binding.variable, functionIndex)
            mutableIntMapPut(&mut state.parameterPositionsByVariable, binding.variable, position)
            position += 1
        parameters = [...parameters, bindings]
    state.hdfg.functionParameters = parameters

fn loweredFunctionStart(state: &CompilerState, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(state.hdfg.dataflowFunctionStarts):
        | true => state.hdfg.dataflowFunctionStarts[functionIndex]
        | false => 0

fn loweredFunctionCount(state: &CompilerState, functionIndex: int) -> int:
    return match functionIndex < sequenceCount(state.hdfg.dataflowFunctionCounts):
        | true => state.hdfg.dataflowFunctionCounts[functionIndex]
        | false => 0

// A call whose callee is a `Fnaddr` names its target; anything else is an indirect call this pass cannot resolve.
fn functionVariableHasStore(state: &mut CompilerState, variable: int) -> bool:
    if sequenceCount(state.pendingHdfgNodes) > 0:
        return mutableIntMapHas(&state.pendingStoredVariables, variable)
    for index in 0..sequenceCount(state.hdfg.nodes):
        node := state.hdfg.nodes[index]
        if node.operation != IROp::Store:
            next
        target := match node.operand1:
            | none => -1
            | found => found
        if target == variable:
            return true
    return false

fn recordIndirectCallEdge(state: &mut CompilerState, calleeVariable: int?, callNode: int):
    match calleeVariable:
        | none => return
        | found =>
            producer := match mutableIntMapGet(&state.pendingVarProducers, found):
                | none => intTableGet(&state.hdfgDerived.varProducers, found)
                | foundProducer => foundProducer
            producerNode := match producer:
                | none =>
                    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: callNode>]
                    return
                | node => dataflowNodeAt(state, node)
            match producerNode.operation:
                | IROp::Fnaddr =>
                    if functionVariableHasStore(state, found):
                        state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: callNode>]
                        return
                    target := match producerNode.operand1:
                        | none =>
                            state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: callNode>]
                            return
                        | found => found
                    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: target, methodName: none, dynamic: false, node: none>]
                | _ =>
                    state.hdfg.graphCallEdges = [...state.hdfg.graphCallEdges, <caller: state.lowering.currentFunction, callee: none, methodName: none, dynamic: true, node: callNode>]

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
    for position in start..start + count:
        if position < sequenceCount(state.hdfg.nodes):
            operation := state.hdfg.nodes[position].operation
            // A `Call` is handled through its resolved call edge. Every other
            // operation classified as effecting is impure on its own.
            if operation != IROp::Call && nodeEffecting(operation):
                return true
    return false

fn graphPurityOf(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts) -> [bool]:
    count := sequenceCount(state.types.preGraph.functions)
    purity: [bool], mut = []
    for index in 0..count:
        purity = [...purity, functionHasNoBody(state, index) == false]
    changed: bool, mut = true
    round: int, mut = 0
    while changed && round <= count + 4:
        changed = false
        for functionIndex in 0..count:
            if purity[functionIndex] && (functionHasDirectImpureNode(state, functionIndex) || functionHasImpureCallee(cache, state, graph, purity, functionIndex)):
                purity[functionIndex] = false
                changed = true
        round += 1
    return purity

fn functionHasEffectingNode(state: &CompilerState, functionIndex: int) -> bool:
    start := loweredFunctionStart(state, functionIndex)
    count := loweredFunctionCount(state, functionIndex)
    for position in start..start + count:
        if position < sequenceCount(state.hdfg.nodes):
            if nodeEffecting(state.hdfg.nodes[position].operation):
                return true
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

fn functionHasImpureCallee(cache: &mut PointerAnalysisCache, state: &CompilerState, graph: &GraphFacts, purity: [bool], functionIndex: int) -> bool:
    callNodes: int, mut = 0
    start := loweredFunctionStart(state, functionIndex)
    count := loweredFunctionCount(state, functionIndex)
    for position in start..start + count:
        if position < sequenceCount(state.hdfg.nodes):
            if state.hdfg.nodes[position].operation == IROp::Call:
                callNodes += 1
    callEdges: int, mut = 0
    for edge in graph.graphCallEdges:
        if edge.caller != functionIndex:
            next
        callEdges += 1
        if edge.dynamic || edge.callee == none:
            nodeIndex := match edge.node:
                | none => -1
                | found => found
            if nodeIndex < 0 || nodeIndex >= sequenceCount(state.hdfg.nodes) || state.hdfg.nodes[nodeIndex].operation != IROp::Call:
                return true
            callees := propertyCallCalleeFunctionsOf(cache, state, nodeIndex)
            if sequenceCount(callees) == 0:
                return true
            for callee in callees:
                if callee < 0 || callee >= sequenceCount(state.types.preGraph.functions):
                    return true
                if functionHasNoBody(state, callee):
                    return true
                if purity[callee] == false:
                    return true
            next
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
    if variable < 0 || variable >= state.hdfg.variableCount:
        return none
    return state.hdfg.variableTypes[variable]

fn relationRowOfTypeRow(state: &CompilerState, typeRow: int, depth: int) -> int?:
    if depth > 8 || typeRow < 0 || typeRow >= sequenceCount(state.types.preGraph.typeRows):
        return none
    row := state.types.preGraph.typeRows[typeRow]
    if row.kind == TYPE_ROW_RELATION:
        return typeRow
    if row.kind != TYPE_ROW_NAMED:
        return none
    head := match mutableIntMapGet(&state.typeAliasesByName, row.data):
        | none => -1
        | found => found
    index: int, mut = head
    aliasIndex: int?, mut = none
    while index >= 0:
        alias := state.types.preGraph.typeAliases[index]
        if alias.name == row.data && alias.project == row.extra:
            aliasIndex = index
        index = state.typeAliasNext[index]
    matched := match aliasIndex:
        | none => return none
        | found => found
    alias := state.types.preGraph.typeAliases[matched]
    if alias.typeRow == typeRow:
        return none
    return relationRowOfTypeRow(state, alias.typeRow, depth + 1)

fn relationFieldPosition(state: &CompilerState, relationRow: int, name: int) -> int?:
    row := state.types.preGraph.typeRows[relationRow]
    if row.extra < 0 || row.extra + row.data * 2 > sequenceCount(state.types.preGraph.typeItems):
        return none
    for index in 0..row.data:
        nameAt := row.extra + index * 2
        if nameAt + 1 < sequenceCount(state.types.preGraph.typeItems) && state.types.preGraph.typeItems[nameAt] == name:
            return index
    return none

fn relationFieldTypeByPosition(state: &CompilerState, relationRow: int, position: int) -> int?:
    row := state.types.preGraph.typeRows[relationRow]
    if position < 0 || position >= row.data:
        return none
    typeAt := row.extra + position * 2 + 1
    if typeAt < 0 || typeAt >= sequenceCount(state.types.preGraph.typeItems):
        return none
    return state.types.preGraph.typeItems[typeAt]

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
                    setVariableType(state, binding.variable, typeId)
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
    for index in 0..count:
        nameAt := start + index * 2
        if nameAt + 1 >= sequenceCount(state.types.preGraph.typeItems):
            return ValueShape::Unknown
        if state.types.preGraph.typeItems[nameAt] == name:
            return shapeOfTypeRow(state, state.types.preGraph.typeItems[nameAt + 1])
    return ValueShape::Unknown

// The declared type name of the parameter `baseName` in the function being lowered.
fn parameterTypeNameOf(state: &mut CompilerState, baseName: int) -> int:
    if state.lowering.currentFunction < 0 || state.lowering.currentFunction >= sequenceCount(state.hdfg.functionParameters):
        return -1
    if state.lowering.currentFunction >= sequenceCount(state.types.preGraph.signatureOfFunction):
        return -1
    signature := state.types.preGraph.signatureOfFunction[state.lowering.currentFunction]
    bindings := functionParameterBindingsOf(state, state.lowering.currentFunction)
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
                missing = [...missing, internedStringMutable(state, variantName)]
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
fn ensureTypedGraphIndexes(state: &mut CompilerState):
    if state.typedGraphIndexesReady:
        return
    state.typedGraphIndexesReady = true
    state.storeFieldHeadBySubject = mutableIntMap()
    state.storeFieldNextByNode = mutableIntMap()
    state.phiInputHeadByPhi = mutableIntMap()
    state.phiInputVariables = []
    state.phiInputNext = []
    nodeCount := sequenceCount(state.hdfg.nodes)
    nodeIndex := nodeCount
    while nodeIndex > 0:
        nodeIndex -= 1
        node := state.hdfg.nodes[nodeIndex]
        if node.operation == IROp::StoreField:
            subject := match node.operand1:
                | none => -1
                | found => found
            if subject >= 0:
                head := match mutableIntMapGet(&state.storeFieldHeadBySubject, subject):
                    | none => -1
                    | found => found
                mutableIntMapPut(&mut state.storeFieldNextByNode, nodeIndex, head)
                mutableIntMapPut(&mut state.storeFieldHeadBySubject, subject, nodeIndex)
    producerIndex := nodeCount
    while producerIndex > 0:
        producerIndex -= 1
        producer := state.hdfg.nodes[producerIndex]
        edgeIndex := sequenceCount(producer.edges)
        while edgeIndex > 0:
            edgeIndex -= 1
            edge := producer.edges[edgeIndex]
            target := edge.toNode
            if target >= 0 && target < nodeCount && state.hdfg.nodes[target].operation == IROp::Phi:
                head := match mutableIntMapGet(&state.phiInputHeadByPhi, target):
                    | none => -1
                    | found => found
                entry := sequenceCount(state.phiInputVariables)
                state.phiInputVariables = [...state.phiInputVariables, producer.destinationVariable]
                state.phiInputNext = [...state.phiInputNext, head]
                mutableIntMapPut(&mut state.phiInputHeadByPhi, target, entry)

fn fillVariableTypesFromNodes(state: &mut CompilerState):
    ensureTypedGraphIndexes(state)
    for index in 0..sequenceCount(state.hdfg.nodes):
        current := index
        node := state.hdfg.nodes[current]
        typeRow := nodeResultTypeRow(state, node, current)
        match typeRow:
            | none => next
            | found =>
                match node.destinationVariable:
                    | none => next
                    | destination =>
                        existing := state.hdfg.variableTypes[destination]
                        if existing == none:
                            setVariableType(state, destination, found)

fn assignNodeTypes(state: &mut CompilerState) -> [int?]:
    // Node result types are post-graph type facts: the HDFG itself is not
    // rewritten. Build the column in one pass: replacing one cell per node in a
    // growing sequence copies the whole prefix for every typed node (the
    // original O(n^2) graph-derivation memory peak).
    ensureTypedGraphIndexes(state)
    nodeTypes: [int?], mut = []
    for index in 0..sequenceCount(state.hdfg.nodes):
        current := index
        node := state.hdfg.nodes[current]
        typeRow := nodeResultTypeRow(state, node, current)
        term := match typeRow:
            | none => node.typeTerm
            | found => typeTermOfRow(state, found)
        nodeTypes = [...nodeTypes, term]
    return nodeTypes

// Derive node result types without touching the pre-graph type tables. The
// post-graph fact carries its own type table suffix, seeded from the current
// canonical tables, so GraphDerivation can extend the type space while keeping
// TypeFacts[PreGraph] immutable.
fn derivePostGraphTypeFacts(state: &CompilerState) -> PostGraphTypeFacts:
    working: CompilerState, mut = typeWorkspaceState(state, copyPreGraphTypeFacts(state.types.preGraph))
    nodeTypes := assignNodeTypes(&mut working)
    pre := working.types.preGraph
    return <
        nodeTypes: nodeTypes
        typeRows: pre.typeRows
        typeTerms: pre.typeTerms
        typeItems: pre.typeItems
    >

// Task origins are a graph derivation: each Spawn node names the task variable it
// Task origins are a graph derivation: each Spawn node names the task variable it
// produces. The table is rebuilt from the graph rather than recorded during lowering.
fn taskOriginsOf(hdfg: &Hdfg) -> [TaskOrigin]:
    origins: [TaskOrigin], mut = []
    for index in 0..sequenceCount(hdfg.nodes):
        current := index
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
fn existenceExternalBoundaryNode(node: DFNode) -> bool:
    return node.operation == IROp::CallExtern || node.operation == IROp::CallInd || node.operation == IROp::HotpatchRoute

fn existenceSchedulerReceiveNode(node: DFNode) -> bool:
    return node.operation == IROp::Yield || node.operation == IROp::Await

fn existenceAnonymousExpressionNode(node: DFNode) -> bool:
    return match node.operation:
        | IROp::Binary => true
        | IROp::Unary => true
        | IROp::Call => true
        | IROp::CallInd => true
        | IROp::CallExtern => true
        | IROp::Alloc => true
        | IROp::AllocStruct => true
        | IROp::AllocArray => true
        | IROp::AllocAt => true
        | IROp::Load => true
        | IROp::LoadField => true
        | IROp::LoadIndex => true
        | IROp::LoadIndexVar => true
        | IROp::LoadEnumTag => true
        | IROp::MakeEnum => true
        | IROp::Ref => true
        | IROp::Phi => true
        | IROp::Slice => true
        | IROp::Deref => true
        | IROp::AddrIndex => true
        | IROp::Await => true
        | IROp::HotpatchRoute => true
        | IROp::DynTag => true
        | IROp::DynVal => true
        | IROp::DynPack => true
        | IROp::LazyThunk => true
        | IROp::LazyForce => true
        | IROp::Fnaddr => true
        | IROp::I2f => true
        | IROp::F2i => true
        | IROp::PtrOf => true
        | IROp::StrOf => true
        | IROp::Match => true
        | IROp::DynDispatch => true
        | IROp::Concat => true
        | IROp::RecordUpdate => true
        | IROp::Compose => true
        | IROp::Format => true
        | IROp::TypeQuery => true
        | IROp::LoadKey => true
        | IROp::IterValue => true
        | IROp::WithoutField => true
        | IROp::WithoutKey => true
        | _ => false

fn existenceBoundaryNode(node: DFNode) -> bool:
    return node.operation == IROp::CallExtern || node.operation == IROp::CallInd || node.operation == IROp::HotpatchRoute || node.operation == IROp::Yield || node.operation == IROp::Await

fn existenceDerefNode(node: DFNode) -> bool:
    if node.operation == IROp::Deref:
        return true
    return match node.semanticOperator:
        | none => false
        | found =>
            match found:
                | NodeOperator::UnaryOperator(<operator: operator>) =>
                    match operator:
                        | UnOp::Deref => true
                        | _ => false
                | _ => false

fn existenceFunctionIndexOfNode(hdfg: &Hdfg, nodeIndex: int) -> int:
    low: int, mut = 0
    high: int, mut = sequenceCount(hdfg.dataflowFunctionStarts) - 1
    while low <= high:
        middle := (low + high) / 2
        start := hdfg.dataflowFunctionStarts[middle]
        size := 0
        if middle < sequenceCount(hdfg.dataflowFunctionCounts):
            size = hdfg.dataflowFunctionCounts[middle]
        if nodeIndex < start:
            high = middle - 1
        else if nodeIndex >= start + size:
            low = middle + 1
        else:
            return middle
    return -1

fn existenceGlobalAuthority(hdfg: &Hdfg, variable: int) -> ExistenceAuthority:
    mutable := match variable < sequenceCount(hdfg.variableMutable):
        | true => hdfg.variableMutable[variable]
        | false => 1
    return match mutable:
        | 0 => ExistenceAuthority::SharedReadonly
        | _ => ExistenceAuthority::Single

fn existencePointerPointeeCount(pointers: [PointerFact], variable: int) -> int:
    low: int, mut = 0
    high: int, mut = sequenceCount(pointers) - 1
    while low <= high:
        middle := (low + high) / 2
        current := pointers[middle].variable
        if variable < current:
            high = middle - 1
        else if variable > current:
            low = middle + 1
        else:
            return sequenceCount(pointers[middle].pointsTo)
    return -1

fn existenceDerefIsExternal(pointers: [PointerFact], node: DFNode) -> bool:
    pointerVariable := match node.operand1:
        | none => return true
        | found => found
    count := existencePointerPointeeCount(pointers, pointerVariable)
    if count < 0:
        return true
    return count == 0

fn existenceCallIsExternalBoundary(hdfg: &Hdfg, derived: &HdfgDerived, functions: [FuncInfo], node: DFNode) -> bool:
    if node.operation != IROp::Call:
        return false
    calleeVariable := match node.operand1:
        | none => return false
        | found => found
    producer := match intTableGet(&derived.varProducers, calleeVariable):
        | none => return false
        | found => found
    if producer < 0 || producer >= sequenceCount(hdfg.nodes):
        return false
    calleeNode := hdfg.nodes[producer]
    if calleeNode.operation != IROp::Fnaddr:
        return false
    functionIndex := match calleeNode.operand1:
        | none => return false
        | found => found
    if functionIndex < 0 || functionIndex >= sequenceCount(functions):
        return false
    return functions[functionIndex].bodiless


fn existenceLatticeOf(hdfg: &Hdfg, derived: &HdfgDerived, functionParameters: [[ParameterBinding]], functions: [FuncInfo], pointers: [PointerFact], graph: &GraphFacts) -> ExistenceLattice:
    entries: [Entry], mut = []
    globalEntries: [Entry], mut = []
    functionParameterEntries: [[Entry]], mut = []
    functionNodeEntries: [[Entry]], mut = []
    for functionGroup in 0..sequenceCount(functionParameters):
        functionNodeEntries = [...functionNodeEntries, []]
    unownedNodeEntries: [Entry], mut = []
    anonymousEntries: [Entry], mut = []
    globalVariables: MutableIntMap, mut = mutableIntMap()
    for value in hdfg.globalVariables.values:
        match value:
            | none => next
            | found => mutableIntMapPut(&mut globalVariables, found, 1)
    graphExternalCallNodes: [int], mut = []
    for nodeIndex in 0..sequenceCount(hdfg.nodes):
        graphExternalCallNodes = [...graphExternalCallNodes, 0]
    for edge in graph.graphCallEdges:
        edgeNode := match edge.node:
            | none => next
            | found => found
        callee := match edge.callee:
            | none => next
            | found => found
        if edgeNode >= 0 && edgeNode < sequenceCount(graphExternalCallNodes) && callee >= 0 && callee < sequenceCount(functions) && functions[callee].bodiless:
            graphExternalCallNodes[edgeNode] = 1
    lastUse: MutableIntMap, mut = mutableIntMap()
    useNodeIndex: int, mut = 0
    for node in hdfg.nodes:
        match node.destinationVariable:
            | none => next
            | variable =>
                for edge in node.edges:
                    previous := match mutableIntMapGet(&lastUse, variable):
                        | none => useNodeIndex
                        | found => found
                    if edge.toNode > previous:
                        mutableIntMapPut(&mut lastUse, variable, edge.toNode)
        useNodeIndex += 1
    unitEnd := sequenceCount(hdfg.nodes)
    functionVarStarts: [int], mut = []
    for startFunctionIndex in 0..sequenceCount(functionParameters):
        functionStart := match startFunctionIndex < sequenceCount(hdfg.dataflowFunctionStarts):
            | true => hdfg.dataflowFunctionStarts[startFunctionIndex]
            | false => 0
        functionCount := match startFunctionIndex < sequenceCount(hdfg.dataflowFunctionCounts):
            | true => hdfg.dataflowFunctionCounts[startFunctionIndex]
            | false => 0
        firstVariable: int, mut = -1
        for binding in functionParameters[startFunctionIndex]:
            if firstVariable < 0 || binding.variable < firstVariable:
                firstVariable = binding.variable
        endPosition := functionStart + functionCount
        for position in functionStart..endPosition:
            if position >= sequenceCount(hdfg.nodes):
                break
            destination := match hdfg.nodes[position].destinationVariable:
                | none => -1
                | found => found
            if destination >= 0 && (firstVariable < 0 || destination < firstVariable):
                firstVariable = destination
        functionVarStarts = [...functionVarStarts, firstVariable]
    // Global existence rows form the leading prefix, matching the legacy entry
    // layout: one row per global variable, with the global flag and no definition
    // node.
    for globalVariable in 0..hdfg.variableCount:
        if mutableIntMapGet(&globalVariables, globalVariable) != none:
            globalEntries = [...globalEntries, <
                variable: globalVariable
                version: 0
                definition: none
                liveStart: 0
                liveEnd: unitEnd
                flags: 4
                identity: ExistenceIdentity::Variable(<variable: globalVariable>)
                recipe: ExistenceRecipe::Unrecomputable
                authority: existenceGlobalAuthority(hdfg, globalVariable)
                location: ExistenceLocation::SharedCell
                locationRef: globalVariable
                persistence: ExistencePersistence::ExternallyOwned
                replicability: ExistenceReplicability::Free
            >]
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
        parameterEntries: [Entry], mut = []
        for binding in bindings:
            lastReference := match mutableIntMapGet(&lastUse, binding.variable):
                | none => functionStart
                | found => found
            liveEnd := lastReference + 1
            if liveEnd < functionStart + 1:
                liveEnd = functionStart + 1
            if liveEnd > functionEnd:
                liveEnd = functionEnd
            if liveEnd <= functionStart:
                liveEnd = functionStart + 1
            parameterRef: int, mut = binding.variable
            if functionIndex < sequenceCount(functionVarStarts):
                parameterStart := functionVarStarts[functionIndex]
                if parameterStart >= 0 && binding.variable >= parameterStart:
                    parameterRef = binding.variable - parameterStart
            parameterEntries = [...parameterEntries, <
                variable: binding.variable
                version: 0
                definition: none
                liveStart: functionStart
                liveEnd: liveEnd
                flags: 2
                identity: ExistenceIdentity::Variable(<variable: binding.variable>)
                recipe: ExistenceRecipe::Unrecomputable
                authority: ExistenceAuthority::Single
                location: ExistenceLocation::Frame
                locationRef: parameterRef
                persistence: ExistencePersistence::TransferRequired
                replicability: ExistenceReplicability::Free
            >]
        functionParameterEntries = [...functionParameterEntries, parameterEntries]
        functionIndex += 1
    nodeIndex: int, mut = 0
    for node in hdfg.nodes:
        match node.destinationVariable:
            | none => next
            | variable =>
                isGlobal := match mutableIntMapGet(&globalVariables, variable):
                    | none => false
                    | found => true
                if isGlobal:
                    nodeIndex += 1
                    next
                externalBoundary := existenceExternalBoundaryNode(node) || existenceCallIsExternalBoundary(hdfg, derived, functions, node) || graphExternalCallNodes[nodeIndex] != 0
                schedulerReceive := existenceSchedulerReceiveNode(node)
                derefExternal := existenceDerefNode(node) && existenceDerefIsExternal(pointers, node)
                recipe: ExistenceRecipe, mut = match existenceBoundaryNode(node) || externalBoundary || schedulerReceive || derefExternal:
                    | true => ExistenceRecipe::Unrecomputable
                    | false => ExistenceRecipe::Recomputable
                persistence: ExistencePersistence, mut = match recipe:
                    | ExistenceRecipe::Recomputable => ExistencePersistence::Free
                    | ExistenceRecipe::Unrecomputable => ExistencePersistence::TransferRequired
                authority: ExistenceAuthority, mut = ExistenceAuthority::Single
                location: ExistenceLocation, mut = ExistenceLocation::Frame
                replicability: ExistenceReplicability, mut = ExistenceReplicability::Free
                nodeFunction := existenceFunctionIndexOfNode(hdfg, nodeIndex)
                localRef: int, mut = variable
                if nodeFunction >= 0 && nodeFunction < sequenceCount(functionVarStarts):
                    functionStartVariable := functionVarStarts[nodeFunction]
                    if functionStartVariable >= 0 && variable >= functionStartVariable:
                        localRef = variable - functionStartVariable
                locationRefValue: int, mut = localRef
                if node.operation == IROp::ConstString:
                    authority = ExistenceAuthority::SharedReadonly
                    location = ExistenceLocation::SharedCell
                    replicability = ExistenceReplicability::ReadonlyShare
                    locationRefValue = nodeIndex
                else if externalBoundary || derefExternal:
                    persistence = ExistencePersistence::ExternallyOwned
                    location = ExistenceLocation::ExternalEndpoint
                    locationRefValue = nodeIndex
                else if schedulerReceive:
                    location = ExistenceLocation::Frame
                lastReference := match mutableIntMapGet(&lastUse, variable):
                    | none => nodeIndex
                    | found => found
                liveEnd := lastReference + 1
                if liveEnd > unitEnd:
                    liveEnd = unitEnd
                if liveEnd <= nodeIndex:
                    liveEnd = nodeIndex + 1
                nodeEntry: Entry = <
                    variable: variable
                    version: 0
                    definition: nodeIndex
                    liveStart: nodeIndex
                    liveEnd: liveEnd
                    flags: 0
                    identity: ExistenceIdentity::Variable(<variable: variable>)
                    recipe: recipe
                    authority: authority
                    location: location
                    locationRef: locationRefValue
                    persistence: persistence
                    replicability: replicability
                >
                if nodeFunction >= 0 && nodeFunction < sequenceCount(functionNodeEntries):
                    functionNodeEntries[nodeFunction] = [...functionNodeEntries[nodeFunction], nodeEntry]
                else if nodeFunction < 0:
                    unownedNodeEntries = [...unownedNodeEntries, nodeEntry]
        nodeIndex += 1
    anonymousNodeIndex: int, mut = 0
    for node in hdfg.nodes:
        if node.operation == IROp::ConstString || node.operation == IROp::Const:
            anonymousLocation := ExistenceLocation::RegisterClass
            anonymousAuthority := ExistenceAuthority::Single
            anonymousReplicability := ExistenceReplicability::Free
            if node.operation == IROp::ConstString:
                anonymousLocation = ExistenceLocation::SharedCell
                anonymousAuthority = ExistenceAuthority::SharedReadonly
                anonymousReplicability = ExistenceReplicability::ReadonlyShare
            anonymousEntries = [...anonymousEntries, <
                variable: none
                version: 1
                definition: anonymousNodeIndex
                liveStart: anonymousNodeIndex
                liveEnd: anonymousNodeIndex + 1
                flags: 0
                identity: ExistenceIdentity::ConstantNode(<node: anonymousNodeIndex>)
                recipe: ExistenceRecipe::Recomputable
                authority: anonymousAuthority
                location: anonymousLocation
                locationRef: anonymousNodeIndex
                persistence: ExistencePersistence::Free
                replicability: anonymousReplicability
            >]
        else if existenceAnonymousExpressionNode(node):
            destinationExists := match node.destinationVariable:
                | none => false
                | found => true
            if destinationExists:
                anonymousEntries = [...anonymousEntries, <
                    variable: none
                    version: 1
                    definition: anonymousNodeIndex
                    liveStart: anonymousNodeIndex
                    liveEnd: anonymousNodeIndex + 1
                    flags: 0
                    identity: ExistenceIdentity::ExpressionNode(<node: anonymousNodeIndex>)
                    recipe: ExistenceRecipe::Recomputable
                    authority: ExistenceAuthority::Single
                    location: ExistenceLocation::RegisterClass
                    locationRef: anonymousNodeIndex
                    persistence: ExistencePersistence::Free
                    replicability: ExistenceReplicability::Free
                >]
        anonymousNodeIndex += 1
    for entry in globalEntries:
        entries = [...entries, entry]
    for functionGroup in 0..sequenceCount(functionParameterEntries):
        if functionGroup < sequenceCount(functionParameterEntries):
            for parameterEntry in functionParameterEntries[functionGroup]:
                entries = [...entries, parameterEntry]
        if functionGroup < sequenceCount(functionNodeEntries):
            for nodeEntry in functionNodeEntries[functionGroup]:
                entries = [...entries, nodeEntry]
    for nodeEntry in unownedNodeEntries:
        entries = [...entries, nodeEntry]
    for anonymousEntry in anonymousEntries:
        entries = [...entries, anonymousEntry]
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
    row := caseRowOf(state, rowIndex)
    updated := <value: 0, kind: MatchCaseKind::Default, stringIndex: none, target: targetNode, flags: row.flags>
    replaceCaseRow(state, rowIndex, updated)

// ── errors ──

fn popErrorSink(state: &mut CompilerState) -> ErrorSink?:
    count := sequenceCount(state.lowering.errorSinks)
    match count:
        | 0 => return none
        | _ => next
    sink := state.lowering.errorSinks[count - 1]
    remaining: [ErrorSink], mut = []
    for index in 0..count - 1:
        remaining = [...remaining, state.lowering.errorSinks[index]]
    state.lowering.errorSinks = remaining
    return sink

// Record one error transfer: the jump that leaves the current point and the variable holding the error value it carries.

fn pushErrorSink(state: &mut CompilerState, local: int):
    state.lowering.errorSinks = [...state.lowering.errorSinks, <jumps: [], payloads: [], local: local>]

// Record the semantic argument order for one node. The ordered values are the graph's relation; a call's contiguous operand slots are
// only how an encoder names them.
fn setNodeArguments(state: &mut CompilerState, node: int, values: [int]):
    setDataflowNodeArguments(state, node, values)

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
fn comparisonWitnessOf(state: &mut CompilerState, expression: AstNode) -> ComparisonWitness?:
    match expression:
        | AstNode::Binary(<span: expressionSpan, left: left, right: right, operator: operatorCode>) =>
            rightLiteral := integerLiteralOfOperand(right)
            match rightLiteral:
                | none =>
                    leftLiteral := integerLiteralOfOperand(left)
                    match leftLiteral:
                        | none => return none
                        | found =>
                            subjectSignature := termSignatureOf(state, right)
                            match subjectSignature:
                                | none => return none
                                | signature => return <subject: signature, boundary: found, operatorCode: flipComparison(operatorCode)>
                | found =>
                    subjectSignature := termSignatureOf(state, left)
                    match subjectSignature:
                        | none => return none
                        | signature => return <subject: signature, boundary: found, operatorCode: operatorCode>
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
fn termSignatureOf(state: &mut CompilerState, expression: AstNode) -> string?:
    return match expression:
        | AstNode::Ident(<span: expressionSpan, name: name>) => internedStringMutable(state, name)
        | AstNode::Field(<span: expressionSpan, object: object, name: name, optional: optional>) =>
            match termSignatureOf(state, object):
                | none => none
                | inner => inner + "." + internedStringMutable(state, name)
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
        | PatternNode::Sequence(<span: patternSpan, elements: elements, rest: rest>) =>
            match rest:
                | none => false
                | present => payloadIsIrrefutable(elements)
        | _ => false

fn enumTableOf(state: &mut CompilerState, declaration: int) -> EnumVariantTable?:
    index := match mutableIntMapGet(&state.enumIndicesByName, declaration):
        | none => return none
        | found => found
    info := state.types.preGraph.enums[index]
    variants: [int], mut = []
    arities: [int], mut = []
    for variant in info.variants:
        variants = [...variants, variant.name]
        arities = [...arities, sequenceCount(variant.payload)]
    return <declaration: info.name, variants: variants, payloadArities: arities>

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
    row := caseRowOf(state, rowIndex)
    updated := <value: conditionVariable, kind: MatchCaseKind::Predicate, stringIndex: none, target: targetNode, flags: row.flags>
    replaceCaseRow(state, rowIndex, updated)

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
        // A payload slot is a position, not a field name; the read goes through
        // the positional accessor and carries its semantic position.
        partVariable := loadSlotOf(state, subjectVariable, partIndex)
        currentEnvironment = bindingsForDirectCase(state, part, partVariable, currentEnvironment)
        partIndex += 1
    return currentEnvironment

fn patchTypedCaseRow(state: &mut CompilerState, rowIndex: int, directCase: DirectCase?, targetNode: int):
    match directCase:
        | none =>
            return
        | found =>
            row := caseRowOf(state, rowIndex)
            updated := <value: found.value, kind: found.kind, stringIndex: found.stringIndex, target: targetNode, flags: row.flags>
            replaceCaseRow(state, rowIndex, updated)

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
fn staticCalleeIndex(state: &mut CompilerState, calleeVariable: int?) -> int?:
    return match calleeVariable:
        | none => none
        | found =>
            producer := match mutableIntMapGet(&state.pendingVarProducers, found):
                | none => intTableGet(&state.hdfgDerived.varProducers, found)
                | foundProducer => foundProducer
            node := match producer:
                | none => return none
                | foundNode => dataflowNodeAt(state, foundNode)
            return match node.operation:
                | IROp::Fnaddr => node.operand1
                | _ => none

// After a call: a call to a function that can fail carries an `Outcome`. The Ok payload is the call's value; the Err payload jumps
// to the current error sink (the function's error return or an enclosing `catch` handler).
fn callPointerResultTypeRow(state: &mut CompilerState, calleeVariable: int?) -> int?:
    calleeIndex := staticCalleeIndex(state, calleeVariable)
    match calleeIndex:
        | none => next
        | found =>
            if found >= 0 && found < sequenceCount(state.types.preGraph.signatureOfFunction):
                signature := state.types.preGraph.signatureOfFunction[found]
                resultRowIndex := signature.resultType
                if resultRowIndex >= 0 && resultRowIndex < sequenceCount(state.types.preGraph.typeRows):
                    resultRow := state.types.preGraph.typeRows[resultRowIndex]
                    if resultRow.kind == TYPE_ROW_REF || resultRow.kind == TYPE_ROW_PTR:
                        return resultRowIndex
    calleeRow := operandTypeRow(state, calleeVariable)
    foundRow := match calleeRow:
        | none => -1
        | present => present
    if foundRow >= 0 && foundRow < sequenceCount(state.types.preGraph.typeRows):
        candidate := state.types.preGraph.typeRows[foundRow]
        if candidate.kind == TYPE_ROW_FUNCTION || candidate.kind == TYPE_ROW_EXTERN_FUNCTION:
            itemIndex := candidate.extra + candidate.data
            if itemIndex >= 0 && itemIndex < sequenceCount(state.types.preGraph.typeItems):
                resultRowIndex := state.types.preGraph.typeItems[itemIndex]
                if resultRowIndex >= 0 && resultRowIndex < sequenceCount(state.types.preGraph.typeRows):
                    resultRow := state.types.preGraph.typeRows[resultRowIndex]
                    if resultRow.kind == TYPE_ROW_REF || resultRow.kind == TYPE_ROW_PTR:
                        return resultRowIndex
    return none

fn finalizeCallValue(state: &mut CompilerState, outcomeVariable: int, calleeVariable: int?, span: Span) -> int:
    calleeIndex := staticCalleeIndex(state, calleeVariable)
    external := false
    // An extern function is a boundary: its raw result is already the call's value, and its errors are outside this convention. The
    // boundary adaptation stays here, in one place, instead of leaking an "is this extern" test into every caller.
    match calleeIndex:
        | none => next
        | found =>
            if found >= 0 && found < sequenceCount(state.types.preGraph.functions) && state.types.preGraph.functions[found].bodiless:
                external = true
    if calleeIndex == none && calleeVariableIsExternalFunction(state, calleeVariable):
        external = true
    finalValue := outcomeVariable
    if external == false:
        finalValue = extractOutcomeOrPropagate(state, outcomeVariable)
    pointerResult := callPointerResultTypeRow(state, calleeVariable)
    match pointerResult:
        | none => next
        | found => setVariableType(state, finalValue, found)
    return finalValue

fn calleeVariableIsExternalFunction(state: &mut CompilerState, calleeVariable: int?) -> bool:
    row := operandTypeRow(state, calleeVariable)
    return match row:
        | none => false
        | found =>
            found >= 0 && found < sequenceCount(state.types.preGraph.typeRows) && state.types.preGraph.typeRows[found].kind == TYPE_ROW_EXTERN_FUNCTION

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
    valueVariable := loadSlotOf(state, outcomeVariable, 0)
    successJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    errLabel := createLabelNode(state)
    patchCaseTarget(state, firstCase + 1, errLabel)
    errorValue := loadSlotOf(state, outcomeVariable, 0)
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

// The function's error return: normal flow jumps over it, every recorded error transfer lands on a
// trampoline that writes its payload into the error variable, and the function completes with `Err(payload)`.
fn emitErrorReturnBlock(state: &mut CompilerState, sink: ErrorSink?) -> [Diagnostic]:
    matched := match sink:
        | none => return []
        | found => found
    if sequenceCount(matched.jumps) == 0:
        return []
    normalJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
    errorVariable := newVariable(state)
    trampolineJumps: [int], mut = []
    for trampolineIndex in 0..sequenceCount(matched.jumps):
        trampolineLabel := createLabelNode(state)
        patchJumpTarget(state, matched.jumps[trampolineIndex], trampolineLabel)
        trampolineJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
        trampolineJumps = [...trampolineJumps, trampolineJump]
    errLabel := createLabelNode(state)
    for trampolineJump in trampolineJumps:
        patchJumpTarget(state, trampolineJump, errLabel)
    addMergePhi(state, errorVariable, matched.payloads)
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
    runtimeResult := newVariable(state)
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
        errorVariable := newVariable(state)
        trampolineJumps: [int], mut = []
        for trampolineIndex in 0..sequenceCount(sink.jumps):
            trampolineLabel := createLabelNode(state)
            patchJumpTarget(state, sink.jumps[trampolineIndex], trampolineLabel)
            trampolineJump := addDataflowNode(state, IROp::Jump, none, none, none, none, none, none, none)
            trampolineJumps = [...trampolineJumps, trampolineJump]
        handlerLabel := createLabelNode(state)
        for trampolineJump in trampolineJumps:
            patchJumpTarget(state, trampolineJump, handlerLabel)
        addMergePhi(state, errorVariable, sink.payloads)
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
            addMergePhi(state, runtimeResult, [found, ...armValues])
            return <value: runtimeResult, diagnostics: diagnostics>

// ── paths, modules, enum construction ──

// Whether a call target is `module.member`: the object names a module symbol rather than a local value.
fn isModuleMember(state: &mut CompilerState, object: AstNode, environment: &IntMap) -> bool:
    return match object:
        | AstNode::Ident(<span: span, name: name>) =>
            match intMapGet(environment, name):
                | none => symbolKindIs(state, name, SymKind::Module)
                | found => false
        | _ => false

fn symbolKindIs(state: &mut CompilerState, name: int, kind: SymKind) -> bool:
    if kind == SymKind::Module:
        return mutableIntMapHas(&state.moduleSymbolsByName, name)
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
        | none =>
            if sequenceCount(segments) >= 2:
                lowerModuleCall(state, span, path.name, arguments, environment)
            else:
                lowerCall(state, span, AstNode::Ident(<span: span, name: path.name>), arguments, environment)
        | found => lowerEnumConstruction(state, span, found, arguments, environment)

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
fn typeAliasNamed(state: &mut CompilerState, name: int) -> bool:
    return mutableIntMapHas(&state.typeAliasesByName, name)

fn resolveTopLevelValue(state: &mut CompilerState, span: Span, name: int) -> Lowered:
    match functionIndexNamed(state, name):
        | none => next
        | found =>
            fnVariable := newVariable(state)
            fnNode := addDataflowNode(state, IROp::Fnaddr, fnVariable, found, none, none, none, none, none)
            recordDefinition(state, fnVariable, fnNode)
            return <value: fnVariable, diagnostics: []>
    match intTableGet(&state.hdfg.globalVariables, name):
        | none => return <value: none, diagnostics: [unsupportedDiagnostic(span, "an unbound name")]>
        | found => return <value: found, diagnostics: []>

fn functionIndexNamed(state: &mut CompilerState, name: int) -> int?:
    return mutableIntMapGet(&state.functionIndicesByName, name)

// A top-level binding is evaluated once, outside any function range: its nodes are the graph's initialization section and its name
// maps to the variable holding the value.
fn lowerGlobalBinding(state: &mut CompilerState, declaration: AstNode) -> [Diagnostic]:
    return match declaration:
        | AstNode::Let(<span: span, binding: binding, value: value, mutable: mutable, ..>) =>
            globalEnvironment: IntMap, mut = intMap()
            lowered := lowerExpression(state, value, &mut globalEnvironment)
            match lowered.value:
                | none => lowered.diagnostics
                | found =>
                    match binding:
                        | PatternNode::Bind(<span: bindingSpan, name: name>) =>
                            markVariableBinding(state, found)
                            if mutable:
                                if found >= 0 && found < state.hdfg.variableCount:
                                    setVariableMutable(state, found, 1)
                            intTableSet(&mut state.hdfg.globalVariables, name, found)
                            lowered.diagnostics
                        | _ =>
                            [...lowered.diagnostics, unsupportedDiagnostic(span, "a destructuring top-level binding")]
        | _ => []

// `left && right` and `left || right` are short-circuit: the right side runs only when the left side does not decide the result.
// The two paths merge through explicit writes, so the right side's calls (and their error transfers) exist only on the branch that
// reaches them.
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
    resultVariable := newVariable(state)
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
    addMergePhi(state, resultVariable, [rightVariable, shortVariable])
    return <value: resultVariable, diagnostics: diagnostics>

// ── typed constants ──

fn typedConstantVariable(state: &mut CompilerState, constantValue: int, typeId: int, scale: int?) -> int:
    variable := newVariable(state)
    digitsIndex := internString(state, intStr(constantValue))
    node := addDataflowNode(state, IROp::Const, variable, digitsIndex, none, none, none, scale, none)
    recordDefinition(state, variable, node)
    setVariableType(state, variable, typeId)
    return variable

fn typedConstantDigitsVariable(state: &mut CompilerState, digitsIndex: int, typeId: int, scale: int?) -> int:
    variable := newVariable(state)
    node := addDataflowNode(state, IROp::Const, variable, digitsIndex, none, none, none, scale, none)
    recordDefinition(state, variable, node)
    setVariableType(state, variable, typeId)
    return variable

fn typedStringConstant(state: &mut CompilerState, textIndex: int) -> int:
    variable := newVariable(state)
    node := addDataflowNode(state, IROp::ConstString, variable, textIndex, none, none, none, none, none)
    recordDefinition(state, variable, node)
    setVariableType(state, variable, baseTypeRow(state, BaseTypeKind::String))
    return variable

// ── typed graph ──

// Assign a type term to every node whose result type the graph can determine on its own, and fill the variable's type slot from it.
// A node whose type is not derivable stays `dyn`: the graph says "not known here" instead of inventing a type.
fn storeFieldTypeRow(state: &mut CompilerState, subject: int, slot: int) -> int?:
    ensureTypedGraphIndexes(state)
    head := match mutableIntMapGet(&state.storeFieldHeadBySubject, subject):
        | none => -1
        | found => found
    index: int, mut = head
    while index >= 0:
        candidate := state.hdfg.nodes[index]
        if candidate.operation == IROp::StoreField && candidate.operand1 == subject && candidate.auxiliary == slot:
            return operandTypeRow(state, candidate.operand2)
        index = match mutableIntMapGet(&state.storeFieldNextByNode, index):
            | none => -1
            | found => found
    return none

fn relationLoadFieldTypeRow(state: &mut CompilerState, subject: int, slot: int, relationRow: int) -> int?:
    return match relationFieldPosition(state, relationRow, slot):
        | none => storeFieldTypeRow(state, subject, slot)
        | fieldPosition =>
            match relationFieldTypeByPosition(state, relationRow, fieldPosition):
                | none => storeFieldTypeRow(state, subject, slot)
                | found => found

fn loadFieldTypeRow(state: &mut CompilerState, node: DFNode) -> int?:
    slot := match node.auxiliary:
        | none => return none
        | found => found
    subject := match node.operand1:
        | none => return none
        | found => found
    return match variableTypeRowOf(state, subject):
        | none => storeFieldTypeRow(state, subject, slot)
        | subjectType =>
            if subjectType >= 0 && subjectType < sequenceCount(state.types.preGraph.typeRows):
                subjectRow := state.types.preGraph.typeRows[subjectType]
                if subjectRow.kind == TYPE_ROW_ARRAY || subjectRow.kind == TYPE_ROW_SLICE:
                    if slot == state.sequenceDataName:
                        return subjectType
                    if slot == state.sequenceLengthName:
                        return baseTypeRow(state, BaseTypeKind::Int)
            match relationRowOfTypeRow(state, subjectType, 0):
                | none => storeFieldTypeRow(state, subject, slot)
                | relationRow => relationLoadFieldTypeRow(state, subject, slot, relationRow)

fn elementTypeRowOfContainer(state: &CompilerState, rowIndex: int) -> int?:
    if rowIndex < 0 || rowIndex >= sequenceCount(state.types.preGraph.typeRows):
        return none
    row := state.types.preGraph.typeRows[rowIndex]
    if row.kind == TYPE_ROW_ARRAY || row.kind == TYPE_ROW_SLICE:
        return row.data
    return none

// The type behind one level of pointer indirection. A variable whose declared
// type is `&T` / `*T` carries that in its type row; an inferred `q := &x` or
// `q := &arr[i]` has no reference row yet, so its pointer target is read from
// the node that produced it.
fn pointerTargetTypeRow(state: &mut CompilerState, variable: int?, depth: int) -> int?:
    if depth > 8:
        return none
    row := operandTypeRow(state, variable)
    match row:
        | none => next
        | found =>
            if found >= 0 && found < sequenceCount(state.types.preGraph.typeRows):
                candidate := state.types.preGraph.typeRows[found]
                if candidate.kind == TYPE_ROW_REF || candidate.kind == TYPE_ROW_PTR:
                    if candidate.data >= 0 && candidate.data < sequenceCount(state.types.preGraph.typeRows):
                        targetRow := state.types.preGraph.typeRows[candidate.data]
                        if targetRow.kind != TYPE_ROW_UNKNOWN:
                            return candidate.data
    source := match variable:
        | none => return none
        | found => found
    producer := match intTableGet(&state.hdfgDerived.varProducers, source):
        | none => return none
        | found => found
    if producer < 0 || producer >= sequenceCount(state.hdfg.nodes):
        return none
    node := state.hdfg.nodes[producer]
    if node.operation == IROp::Ref:
        return operandTypeRow(state, node.operand1)
    if node.operation == IROp::AddrIndex:
        base := match node.operand1:
            | none => return none
            | found => found
        indexValue := match node.operand2:
            | none => POINTER_SEMANTICS_OFFSET_UNKNOWN
            | found => pointerSemanticsIntOrUnknown(pointerSemanticsConstantValue(state, found, 0))
        if pointerSemanticsIsPointer(state, base):
            targetRow := pointerTargetTypeRow(state, base, depth + 1)
            match targetRow:
                | none => next
                | found => return pointerSemanticsTypeAtRow(state, found, indexValue, 0)
            return none
        return pointerSemanticsContainerTypeAtRow(state, base, indexValue, 0)
    if node.operation == IROp::Move:
        return pointerTargetTypeRow(state, node.operand1, depth + 1)
    if node.operation == IROp::Binary || node.operation == IROp::Phi:
        left := pointerTargetTypeRow(state, node.operand1, depth + 1)
        match left:
            | none => next
            | found => return found
        return pointerTargetTypeRow(state, node.operand2, depth + 1)
    if node.operation == IROp::Call:
        callee := match node.operand1:
            | none => return none
            | found => found
        calleeProducer := match intTableGet(&state.hdfgDerived.varProducers, callee):
            | none => return none
            | found => found
        if calleeProducer >= 0 && calleeProducer < sequenceCount(state.hdfg.nodes):
            targetNode := state.hdfg.nodes[calleeProducer]
            if targetNode.operation == IROp::Fnaddr:
                functionIndex := match targetNode.operand1:
                    | none => -1
                    | found => found
                if functionIndex >= 0 && functionIndex < sequenceCount(state.types.preGraph.signatureOfFunction):
                    signature := state.types.preGraph.signatureOfFunction[functionIndex]
                    if signature.resultType >= 0 && signature.resultType < sequenceCount(state.types.preGraph.typeRows):
                        resultRow := state.types.preGraph.typeRows[signature.resultType]
                        if resultRow.kind == TYPE_ROW_REF || resultRow.kind == TYPE_ROW_PTR:
                            return resultRow.data
    return none

fn dereferenceTypeRow(state: &mut CompilerState, node: DFNode) -> int?:
    return pointerTargetTypeRow(state, node.operand1, 0)

fn unaryResultTypeRow(state: &mut CompilerState, node: DFNode) -> int?:
    match node.semanticOperator:
        | NodeOperator::UnaryOperator(<operator: operator>) =>
            match operator:
                | UnOp::Deref => return dereferenceTypeRow(state, node)
                | _ => next
        | _ => next
    return operandTypeRow(state, node.operand1)

fn constantNodeTypeRow(state: &mut CompilerState, node: DFNode) -> int?:
    fallback := match node.auxiliary:
        | none => baseTypeRow(state, BaseTypeKind::Int)
        | present => baseTypeRow(state, BaseTypeKind::Dex)
    destination := match node.destinationVariable:
        | none => return fallback
        | found => found
    declared := variableTypeRowOf(state, destination)
    rowIndex := match declared:
        | none => return fallback
        | found => found
    if rowIndex < 0 || rowIndex >= sequenceCount(state.types.preGraph.typeRows):
        return fallback
    row := state.types.preGraph.typeRows[rowIndex]
    if row.kind == TYPE_ROW_BASE && row.data == TI_BOOL:
        return rowIndex
    return fallback

fn nodeResultTypeRow(state: &mut CompilerState, node: DFNode, nodeIndex: int) -> int?:
    return match node.operation:
        | IROp::Const => constantNodeTypeRow(state, node)
        | IROp::ConstString => baseTypeRow(state, BaseTypeKind::String)
        | IROp::Binary => binaryResultTypeRow(state, node)
        | IROp::Unary => unaryResultTypeRow(state, node)
        | IROp::Deref => dereferenceTypeRow(state, node)
        | IROp::Move => operandTypeRow(state, node.operand1)
        | IROp::LoadEnumTag => baseTypeRow(state, BaseTypeKind::Int)
        | IROp::IterNext => baseTypeRow(state, BaseTypeKind::Bool)
        | IROp::Format => baseTypeRow(state, BaseTypeKind::String)
        | IROp::Fnaddr => functionTypeOf(state, node.operand1)
        | IROp::LoadField => loadFieldTypeRow(state, node)
        | IROp::LoadIndex =>
            match node.operand1:
                | none => none
                | subject =>
                    match variableTypeRowOf(state, subject):
                        | none => none
                        | typeRow =>
                            if typeRow >= 0 && typeRow < sequenceCount(state.types.preGraph.typeRows):
                                row := state.types.preGraph.typeRows[typeRow]
                                match row.kind:
                                    | TYPE_ROW_ARRAY => row.data
                                    | TYPE_ROW_SLICE => row.data
                                    | _ => none
                            else:
                                none
        | IROp::Phi =>
            match unifyOperandTypes(state, nodeIndex):
                | none => none
                | found => found
        | IROp::MakeEnum =>
            match node.auxiliary:
                | none =>
                    firstPayload := match node.operand2:
                        | none =>
                            match nodeIndex < sequenceCount(state.hdfg.nodeArguments):
                                | true =>
                                    arguments := state.hdfg.nodeArguments[nodeIndex]
                                    match sequenceCount(arguments):
                                        | 0 => none
                                        | _ => arguments[0]
                                | false => none
                        | present => present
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
            match mutableIntMapGet(&state.pendingVariableTypeMap, found):
                | none =>
                    match found < sequenceCount(state.hdfg.variableTypes):
                        | true =>
                            match state.hdfg.variableTypes[found]:
                                | none => none
                                | typeRow => typeRow
                        | false => none
                | patchIndex =>
                    match state.pendingHdfgVariableTypes[patchIndex]:
                        | none => none
                        | typeRow => typeRow

fn operandTypeOrDefault(state: &mut CompilerState, variable: int?) -> int:
    return match operandTypeRow(state, variable):
        | none => dynamicTypeRow(state)
        | found => found

// A `Phi` merges values; when every incoming value has the same type the result has it too. Inputs are the edges other nodes own
// that point at this one, because edges are stored on their producer.
fn unifyOperandTypes(state: &mut CompilerState, phiIndex: int) -> int?:
    ensureTypedGraphIndexes(state)
    head := match mutableIntMapGet(&state.phiInputHeadByPhi, phiIndex):
        | none => return none
        | found => found
    unified: int?, mut = none
    sawInput: int, mut = 0
    entry: int, mut = head
    while entry >= 0:
        variable := state.phiInputVariables[entry]
        producerType := operandTypeRow(state, variable)
        inputType := match producerType:
            | none => return none
            | found => found
        if sawInput == 0:
            unified = inputType
            sawInput = 1
        else:
            match unified:
                | none => return none
                | existing =>
                    if existing != inputType:
                        return none
        entry = state.phiInputNext[entry]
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
                    return if found < sequenceCount(state.types.preGraph.functions) && state.types.preGraph.functions[found].bodiless => externFunctionTypeRow(state, signature.parameterTypes, signature.resultType) else => functionTypeRow(state, signature.parameterTypes, signature.resultType)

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
fn findFunctionSymbol(state: &mut CompilerState, name: int) -> int?:
    return mutableIntMapGet(&state.functionSymbolsByName, name)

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
    if pointerSemanticsIsPointer(state, objectVariable):
        sumVariable := pointerSemanticsLowerOffset(state, objectVariable, indexVariable, BinOp::Add)
        resultVariable := newVariable(state)
        derefNode := addDataflowNode(state, IROp::Deref, resultVariable, sumVariable, none, none, none, none, none)
        connectOperand(state, sumVariable, derefNode)
        recordDefinition(state, resultVariable, derefNode)
        return <value: resultVariable, diagnostics: diagnostics>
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

// The payload at a fixed semantic position inside a tagged value: an enum payload
// slot, an optional's present value, or an outcome's payload. Position access is
// `LoadIndex`; this form carries the position in its auxiliary and has no runtime
// index operand, so lowering stays free of the target's word offsets.
fn loadSlotOf(state: &mut CompilerState, subjectVariable: int, position: int) -> int:
    // A payload slot is a semantic position inside the tagged value. Encoding
    // resolves it to the backend's word offset; lowering does not encode it.
    value := newVariable(state)
    node := addDataflowNode(state, IROp::LoadIndex, value, subjectVariable, none, none, none, position, none)
    recordDefinition(state, value, node)
    connectOperand(state, subjectVariable, node)
    return value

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
