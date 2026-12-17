// === comptime.cr ===
// Compile-time evaluation for `@comptime:` blocks.
//
// This is the new model, not the retired M4 machine: the parser only produces
// ComptimeBlock/ComptimeDecl syntax, evaluation returns an explicit
// ComptimeResult, and generated declarations are ordinary AstNodes collected in
// the result. No global activation table exists.

type ComptimeBinding = <
    name: int
    value: ComptimeValue
>

type ComptimeScope = <
    bindings: [ComptimeBinding]
    functions: [AstNode]
>

type ComptimeRun = <
    steps: int
    limit: int
>

type ComptimeOutcome = <
    value: ComptimeValue?
    declarations: [ComptimeDeclaration]
    diagnostics: [Diagnostic]
    returned: bool
>

fn comptimeOutcome(value: ComptimeValue?) -> ComptimeOutcome:
    return <value: value, declarations: [], diagnostics: [], returned: false>

fn comptimeDiagnostic(message: string, span: Span) -> Diagnostic:
    return diagnosticOf(DiagnosticSeverity::Error, ErrorCode::CtNotEvaluable, message, span)

fn comptimeLookup(scope: [ComptimeBinding], name: int) -> ComptimeValue?:
    index: int, mut = sequenceCount(scope)
    while index > 0:
        index -= 1
        current := scope[index]
        if current.name == name:
            return current.value
    return none

fn comptimeBind(scope: [ComptimeBinding], name: int, value: ComptimeValue) -> [ComptimeBinding]:
    return [...scope, <name: name, value: value>]

fn comptimeFunction(scope: ComptimeScope, name: int) -> AstNode?:
    for declaration in scope.functions:
        match declaration:
            | AstNode::Function(<name: functionName, ..>) =>
                if functionName == name:
                    return declaration
            | _ => next
    return none

fn comptimeInt(value: ComptimeValue) -> int?:
    return match value:
        | ComptimeValue::IntValue(<value: found>) => found
        | _ => none

fn comptimeBool(value: ComptimeValue) -> bool?:
    return match value:
        | ComptimeValue::BoolValue(<value: found>) => found
        | _ => none

fn comptimeAsText(state: &mut CompilerState, value: ComptimeValue) -> string:
    return match value:
        | ComptimeValue::IntValue(<value: found>) => intStr(found)
        | ComptimeValue::BoolValue(<value: found>) => match found:
            | true => "true"
            | false => "false"
        | ComptimeValue::StringValue(<value: found>) => found
        | ComptimeValue::UnitValue => "unit"
        | ComptimeValue::NoneValue => "none"

fn comptimeBinary(operator: BinOp, left: ComptimeValue, right: ComptimeValue) -> ComptimeValue?:
    match left:
        | ComptimeValue::IntValue(<value: l>) =>
            match right:
                | ComptimeValue::IntValue(<value: r>) =>
                    return match operator:
                        | BinOp::Add => ComptimeValue::IntValue(<value: (l + r)>)
                        | BinOp::Sub => ComptimeValue::IntValue(<value: (l - r)>)
                        | BinOp::Mul => ComptimeValue::IntValue(<value: (l * r)>)
                        | BinOp::Div => match r == 0:
                            | true => none
                            | false => ComptimeValue::IntValue(<value: (l / r)>)
                        | BinOp::Mod => match r == 0:
                            | true => none
                            | false => ComptimeValue::IntValue(<value: l % r>)
                        | BinOp::Eq => ComptimeValue::BoolValue(<value: (l == r)>)
                        | BinOp::Ne => ComptimeValue::BoolValue(<value: (l != r)>)
                        | BinOp::Lt => ComptimeValue::BoolValue(<value: (l < r)>)
                        | BinOp::Le => ComptimeValue::BoolValue(<value: (l <= r)>)
                        | BinOp::Gt => ComptimeValue::BoolValue(<value: (l > r)>)
                        | BinOp::Ge => ComptimeValue::BoolValue(<value: (l >= r)>)
                        | _ => none
                | _ => return none
        | ComptimeValue::BoolValue(<value: l>) =>
            match right:
                | ComptimeValue::BoolValue(<value: r>) => return match operator:
                    | BinOp::Eq => ComptimeValue::BoolValue(<value: (l == r)>)
                    | BinOp::Ne => ComptimeValue::BoolValue(<value: (l != r)>)
                    | BinOp::And => ComptimeValue::BoolValue(<value: (l && r)>)
                    | BinOp::Or => ComptimeValue::BoolValue(<value: (l || r)>)
                    | _ => none
                | _ => return none
        | ComptimeValue::StringValue(<value: l>) =>
            match right:
                | ComptimeValue::StringValue(<value: r>) => return match operator:
                    | BinOp::Add => ComptimeValue::StringValue(<value: (l + r)>)
                    | BinOp::Eq => ComptimeValue::BoolValue(<value: (l == r)>)
                    | BinOp::Ne => ComptimeValue::BoolValue(<value: (l != r)>)
                    | _ => none
                | _ => return none
        | _ => return none

// Evaluate one expression. The caller owns diagnostics/declaration accumulation.
fn comptimeExpression(state: &mut CompilerState, scope: ComptimeScope, bindings: [ComptimeBinding], expression: AstNode, run: &mut ComptimeRun) -> ComptimeOutcome:
    run.steps += 1
    if run.steps > run.limit:
        return <value: none, declarations: [], diagnostics: [comptimeDiagnostic("compile-time evaluation exceeded its fuel limit", astSpanOf(expression))], returned: false>
    return match expression:
        | AstNode::Int(<span: span, digits: digits>) =>
            comptimeOutcome(ComptimeValue::IntValue(<value: digits>))
        | AstNode::Bool(<span: span, value: value>) =>
            comptimeOutcome(ComptimeValue::BoolValue(<value: value>))
        | AstNode::String(<span: span, text: text>) =>
            comptimeOutcome(ComptimeValue::StringValue(<value: internedString(state, text)>))
        | AstNode::None(<span: span>) =>
            comptimeOutcome(ComptimeValue::NoneValue)
        | AstNode::Ident(<span: span, name: name>) =>
            match comptimeLookup(bindings, name):
                | none => <value: none, declarations: [], diagnostics: [comptimeDiagnostic("compile-time evaluation cannot resolve '" + internedString(state, name) + "'", span)], returned: false>
                | found => comptimeOutcome(found)
        | AstNode::Unary(<span: span, operator: operator, operand: operand, mutable: mutable>) =>
            inner := comptimeExpression(state, scope, bindings, operand, run)
            match inner.value:
                | none => inner
                | found => match operator:
                    | UnOp::Not => match found:
                        | ComptimeValue::BoolValue(<value: current>) => comptimeOutcome(ComptimeValue::BoolValue(<value: (current == false)>))
                        | _ => <value: none, declarations: inner.declarations, diagnostics: [...inner.diagnostics, comptimeDiagnostic("compile-time '!' needs a bool", span)], returned: false>
                    | UnOp::Neg => match found:
                        | ComptimeValue::IntValue(<value: current>) => comptimeOutcome(ComptimeValue::IntValue(<value: (-current)>))
                        | _ => <value: none, declarations: inner.declarations, diagnostics: [...inner.diagnostics, comptimeDiagnostic("compile-time unary '-' needs an int", span)], returned: false>
                    | _ => <value: none, declarations: inner.declarations, diagnostics: [...inner.diagnostics, comptimeDiagnostic("unsupported compile-time unary operator", span)], returned: false>
        | AstNode::Binary(<span: span, left: left, right: right, operator: operator>) =>
            leftValue := comptimeExpression(state, scope, bindings, left, run)
            match leftValue.value:
                | none => leftValue
                | actual =>
                    rightValue := comptimeExpression(state, scope, bindings, right, run)
                    match rightValue.value:
                        | none => <value: none, declarations: [...leftValue.declarations, ...rightValue.declarations], diagnostics: [...leftValue.diagnostics, ...rightValue.diagnostics], returned: false>
                        | other =>
                            combined := comptimeBinary(operator, actual, other)
                            match combined:
                                | none => <value: none, declarations: [...leftValue.declarations, ...rightValue.declarations], diagnostics: [...leftValue.diagnostics, ...rightValue.diagnostics, comptimeDiagnostic("unsupported compile-time binary operation", span)], returned: false>
                                | found => <value: found, declarations: [...leftValue.declarations, ...rightValue.declarations], diagnostics: [...leftValue.diagnostics, ...rightValue.diagnostics], returned: false>
        | AstNode::Block(<span: span, statements: statements>) =>
            comptimeBlock(state, scope, bindings, statements, run)
        | AstNode::If(<span: span, condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch>) =>
            tested := comptimeExpression(state, scope, bindings, condition, run)
            match tested.value:
                | none => tested
                | found => match comptimeBool(found):
                    | none => <value: none, declarations: tested.declarations, diagnostics: [...tested.diagnostics, comptimeDiagnostic("compile-time 'if' condition must be bool", span)], returned: false>
                    | true =>
                        chosenBindings := match binding:
                            | none => bindings
                            | present =>
                                match present:
                                    | PatternNode::Bind(<name: name>) => comptimeBind(bindings, name, found)
                                    | _ => bindings
                        comptimeExpression(state, scope, chosenBindings, thenBranch, run)
                    | false => match elseBranch:
                        | none => <value: ComptimeValue::UnitValue, declarations: tested.declarations, diagnostics: tested.diagnostics, returned: false>
                        | present => comptimeExpression(state, scope, bindings, present, run)
        | AstNode::Call(<span: span, callee: callee, arguments: arguments>) =>
            comptimeCall(state, scope, bindings, span, callee, arguments, run)
        | AstNode::Return(<span: span, value: value, errored: errored>) =>
            if errored:
                <value: none, declarations: [], diagnostics: [comptimeDiagnostic("compile-time 'return Err' is not supported", span)], returned: true>
            else:
                match value:
                    | none => <value: ComptimeValue::UnitValue, declarations: [], diagnostics: [], returned: true>
                    | present =>
                        result := comptimeExpression(state, scope, bindings, present, run)
                        <value: result.value, declarations: result.declarations, diagnostics: result.diagnostics, returned: true>
        | AstNode::ComptimeBlock(<span: span, body: body>) =>
            text := comptimeExpression(state, scope, bindings, body, run)
            <value: text.value, declarations: text.declarations, diagnostics: text.diagnostics, returned: text.returned>
        | AstNode::DeclarationItem(<span: span, declaration: declaration>) =>
            <value: ComptimeValue::UnitValue, declarations: [<node: declaration, origin: span>], diagnostics: [], returned: false>
        | _ =>
            <value: none, declarations: [], diagnostics: [comptimeDiagnostic("compile-time evaluation does not support this expression", astSpanOf(expression))], returned: false>

fn comptimeBlock(state: &mut CompilerState, scope: ComptimeScope, bindings: [ComptimeBinding], statements: [AstNode], run: &mut ComptimeRun) -> ComptimeOutcome:
    currentBindings: [ComptimeBinding], mut = bindings
    declarations: [ComptimeDeclaration], mut = []
    diagnostics: [Diagnostic], mut = []
    lastValue: ComptimeValue?, mut = none
    for statement in statements:
        match statement:
            | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
                evaluated := comptimeExpression(state, scope, currentBindings, value, run)
                declarations = [...declarations, ...evaluated.declarations]
                diagnostics = [...diagnostics, ...evaluated.diagnostics]
                match evaluated.value:
                    | none => next
                    | found =>
                        match binding:
                            | PatternNode::Bind(<name: name>) =>
                                currentBindings = comptimeBind(currentBindings, name, found)
                                lastValue = found
                            | _ =>
                                diagnostics = [...diagnostics, comptimeDiagnostic("compile-time destructuring binding is not supported", span)]
                if evaluated.returned:
                    return <value: evaluated.value, declarations: declarations, diagnostics: diagnostics, returned: true>
            | _ =>
                evaluated := comptimeExpression(state, scope, currentBindings, statement, run)
                declarations = [...declarations, ...evaluated.declarations]
                diagnostics = [...diagnostics, ...evaluated.diagnostics]
                lastValue = evaluated.value
                if evaluated.returned:
                    return <value: evaluated.value, declarations: declarations, diagnostics: diagnostics, returned: true>
    return <value: lastValue, declarations: declarations, diagnostics: diagnostics, returned: false>

fn comptimeCall(state: &mut CompilerState, scope: ComptimeScope, bindings: [ComptimeBinding], span: Span, callee: AstNode, arguments: [AstNode], run: &mut ComptimeRun) -> ComptimeOutcome:
    calleeName := match callee:
        | AstNode::Ident(<name: name>) => name
        | _ =>
            return <value: none, declarations: [], diagnostics: [comptimeDiagnostic("compile-time call target must be a function name", span)], returned: false>
    if streq(internedString(state, calleeName), "inspect") != 0:
        diagnostics: [Diagnostic], mut = []
        text: string, mut = ""
        for argument in arguments:
            evaluated := comptimeExpression(state, scope, bindings, argument, run)
            diagnostics = [...diagnostics, ...evaluated.diagnostics]
            match evaluated.value:
                | none => next
                | found =>
                    if strlen(text) > 0:
                        text = text + " "
                    text = text + comptimeAsText(state, found)
        println("[comptime] " + text)
        return <value: ComptimeValue::UnitValue, declarations: [], diagnostics: diagnostics, returned: false>
    target := match comptimeFunction(scope, calleeName):
        | none =>
            return <value: none, declarations: [], diagnostics: [comptimeDiagnostic("compile-time evaluation cannot call '" + internedString(state, calleeName) + "'", span)], returned: false>
        | found => found
    values: [ComptimeValue], mut = []
    diagnostics: [Diagnostic], mut = []
    for argument in arguments:
        evaluated := comptimeExpression(state, scope, bindings, argument, run)
        diagnostics = [...diagnostics, ...evaluated.diagnostics]
        match evaluated.value:
            | none => return <value: none, declarations: [], diagnostics: diagnostics, returned: false>
            | found => values = [...values, found]
    return match target:
        | AstNode::Function(<span: functionSpan, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            if sequenceCount(values) != sequenceCount(parameters):
                return <value: none, declarations: [], diagnostics: [...diagnostics, comptimeDiagnostic("compile-time call argument count mismatch", span)], returned: false>
            callBindings: [ComptimeBinding], mut = []
            index: int, mut = 0
            for parameter in parameters:
                callBindings = comptimeBind(callBindings, parameter.name, values[index])
                index += 1
            match body:
                | none => <value: ComptimeValue::UnitValue, declarations: [], diagnostics: diagnostics, returned: false>
                | present =>
                    evaluatedBody := comptimeExpression(state, scope, callBindings, present, run)
                    <value: evaluatedBody.value, declarations: evaluatedBody.declarations, diagnostics: [...diagnostics, ...evaluatedBody.diagnostics], returned: false>
        | _ => <value: none, declarations: [], diagnostics: diagnostics, returned: false>

// Evaluate one top-level declaration list to a fixed point. Each round evaluates
// ComptimeDecl blocks that have not run yet and appends the declarations they
// produce; generated declarations are ordinary nodes in the next round.
type ComptimeUnitResult = <
    declarations: [AstNode]
    diagnostics: [Diagnostic]
>

fn evaluateComptimeDeclarations(state: &mut CompilerState, declarations: [AstNode]) -> ComptimeUnitResult:
    functions: [AstNode], mut = []
    for declaration in declarations:
        match declaration:
            | AstNode::Function(<..>) => functions = [...functions, declaration]
            | _ => next
    scope: ComptimeScope = <bindings: [], functions: functions>
    current: [AstNode], mut = []
    diagnostics: [Diagnostic], mut = []
    pending: [AstNode], mut = []
    for declaration in declarations:
        match declaration:
            | AstNode::ComptimeDecl(<span: span, body: body>) => pending = [...pending, declaration]
            | _ => current = [...current, declaration]
    round: int, mut = 0
    while sequenceCount(pending) > 0 && round < 64:
        nextPending: [AstNode], mut = []
        generated: [AstNode], mut = []
        for declaration in pending:
            match declaration:
                | AstNode::ComptimeDecl(<span: span, body: body>) =>
                    run: ComptimeRun, mut = <steps: 0, limit: 1000000>
                    evaluated := comptimeExpression(state, scope, [], body, &mut run)
                    diagnostics = [...diagnostics, ...evaluated.diagnostics]
                    for one in evaluated.declarations:
                        generated = [...generated, one.node]
                | _ => next
        if sequenceCount(generated) == 0:
            break
        current = [...current, ...generated]
        for declaration in generated:
            match declaration:
                | AstNode::ComptimeDecl(<..>) => nextPending = [...nextPending, declaration]
                | _ => next
        pending = nextPending
        round += 1
    return <declarations: current, diagnostics: diagnostics>
