// === layout.cr ===
// Layout region state and the tokens a layout break produces.
//
// The layout state is a value: functions take it and return the next state
// instead of mutating a shared buffer. A layout break is then a pure decision —
// same anchor, deeper anchor, or shallower anchor — and the three cases produce
// their tokens directly instead of accumulating them through side effects.
//
// Emitting NEWLINE, INDENT and DEDENT tokens belongs here because they are the
// layout decision; where those tokens are appended belongs to the scanner.

type LayoutState = <
    indentColumns: [int]
>

@[!pub]
fn newLayoutState() -> LayoutState:
    // The unit base anchor is column 1. It is the level that emits no INDENT
    // and no DEDENT; starting empty makes the first indented line become the
    // base and loses the DEDENT at end of file.
    return <indentColumns: [1]>

@[!pub]
fn indentDepth(state: &LayoutState) -> int:
    return sequenceCount(state.indentColumns)

// Current anchor column, or 0 when no anchor has been established yet. An empty
// stack is a scanner bug rather than a layout state, so 0 is a value the caller
// can compare against instead of dereferencing nothing.
@[!pub]
fn indentTop(state: &LayoutState) -> int:
    return lastItemOr(state.indentColumns, 0)

@[!pub]
fn pushAnchor(state: LayoutState, column: int) -> LayoutState:
    return state... { indentColumns: [...state.indentColumns, column] }

// Pop one anchor. The bottom entry is the unit base anchor and stays: the old
// code repeated that rule at every call site, and it lives here now.
@[!pub]
fn popAnchor(state: LayoutState) -> LayoutState:
    return match indentDepth(state):
        | 0 | 1 => state
        | _ => state... { indentColumns: dropLastItem(state.indentColumns) }

// How a line's first token column relates to the current anchor.
enum AnchorRelation:
    | Deeper
    | Same
    | Shallower

fn anchorRelation(column: int, anchor: int) -> AnchorRelation:
    return if column > anchor => AnchorRelation::Deeper
           else if column < anchor => AnchorRelation::Shallower
           else => AnchorRelation::Same

// A layout break always produces its tokens, even when the indentation is wrong: the
// DEDENTs before the offending column are real tokens, and the parser must still see
// them. The failure therefore carries the partial result instead of discarding it:
//
//   success: <state: LayoutState, tokens: [Token]>
//   failure: Err <error: Diagnostic, state: LayoutState, tokens: [Token]>
//
// Callers that recover use `catch:` and keep working with the returned state and
// tokens, which is why the error value carries them.
type LayoutBreak = <
    state: LayoutState
    tokens: [Token]
>

type LayoutFailure = <
    error: Diagnostic
    state: LayoutState
    tokens: [Token]
>

fn layoutToken(kind: TokenKind, position: Position) -> Token:
    return makeToken(kind, "", 0, <start: position, end: position>)

// Close the current line and open or close levels for the next one.
//
// `position` is the first token's position on the new line, which is also the
// column the anchor is compared against. Blank and comment-only lines never
// reach this function: the scanner calls it only after a line produced a token,
// so they cannot shift the anchor.
@[!pub]
fn layoutBreak(state: LayoutState, position: Position) -> LayoutBreak:
    newline := layoutToken(TokenKind::Newline, position)
    anchor := indentTop(state)
    unchanged := <state, tokens: [newline]>
    return match anchorRelation(position.column, anchor):
        | AnchorRelation::Same => unchanged
        | AnchorRelation::Deeper => unchanged... {
            state: pushAnchor(state, position.column)
            tokens: [newline, layoutToken(TokenKind::Indent, position)]
        }
        | AnchorRelation::Shallower => closeLevels(state, position, newline)

// What the closed levels left behind.
enum CloseOutcome:
    | Matched
    | BelowBase(<base: int>)
    | Unmatched

fn closeOutcome(state: &LayoutState, column: int) -> CloseOutcome:
    if indentTop(state) == column:
        return CloseOutcome::Matched
    return match indentDepth(state):
        | 0 | 1 => CloseOutcome::BelowBase(<base: indentTop(state)>)
        | _ => CloseOutcome::Unmatched

// Close levels until the anchor matches the new column, one DEDENT per closed
// level. The loop is the only imperative part left: the number of levels to close
// is a property of the stack, not of a single decision.
fn closeLevels(state: LayoutState, position: Position, newline: Token) -> LayoutBreak:
    remaining: LayoutState, mut = state
    dedents: [Token], mut = []
    while indentDepth(remaining) > 1 && indentTop(remaining) > position.column:
        remaining = popAnchor(remaining)
        dedents = [...dedents, layoutToken(TokenKind::Dedent, position)]

    closed := <state: remaining, tokens: [...[newline], ...dedents]>
    return match closeOutcome(remaining, position.column):
        | CloseOutcome::Matched => closed
        | CloseOutcome::BelowBase(base) =>
            return Err <
                error: diagnosticOf(DiagnosticSeverity::Error, ErrorCode::LLayout, "layout anchor " + intStr(position.column) + " is shallower than the unit base anchor " + intStr(base), <start: position, end: position>),
                state: remaining,
                tokens: closed.tokens,
            >
        | CloseOutcome::Unmatched =>
            return Err <
                error: diagnosticOf(DiagnosticSeverity::Error, ErrorCode::LLayout, "inconsistent dedent: column " + intStr(position.column) + " matches no open indent level", <start: position, end: position>)
                state: remaining
                tokens: closed.tokens
            >

// End of source: emit the final NEWLINE when the last line produced a token,
// then close every open level. The base level has no INDENT, so it emits no
// DEDENT.
@[!pub]
fn finishLayout(state: LayoutState, position: Position, lineHasToken: bool) -> <state: LayoutState, tokens: [Token]>:
    newline := match lineHasToken:
        | true => [layoutToken(TokenKind::Newline, position)]
        | false => []
    remaining: LayoutState, mut = state
    dedents: [Token], mut = []
    while indentDepth(remaining) > 1:
        remaining = popAnchor(remaining)
        dedents = [...dedents, layoutToken(TokenKind::Dedent, position)]
    return <state: remaining, tokens: [...newline, ...dedents]>
