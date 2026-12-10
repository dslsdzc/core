// === operators.cr ===
// Operator lexemes.
//
// An operator is the longest prefix of the remaining input that is a complete
// operator and cannot be extended into another one. The scanner accumulates
// operator characters and asks this table two questions:
//
//   * `isOperatorPrefix` — may the accumulated text still grow?
//   * `operatorKind`     — is the accumulated text a complete operator?
//
// A bare `:` is not here: it becomes a colon token whose kind (region opener or
// declaration separator) is decided later, so it never takes part in longest-match
// operator rules.

@[!pub]
fn operatorKind(text: string) -> TokenKind?:
    return match text:
        | "=>" => TokenKind::FatArrow
        | "->" => TokenKind::Arrow
        | "==" => TokenKind::EqEq
        | "!=" => TokenKind::BangEq
        | "<=" => TokenKind::LtEq
        | ">=" => TokenKind::GtEq
        | "&&" => TokenKind::AndAnd
        | "||" => TokenKind::PipePipe
        | "|>" => TokenKind::PipeGt
        | ">|" => TokenKind::Compose
        | "??" => TokenKind::QuestionQuestion
        | "?." => TokenKind::QuestionDot
        | "::" => TokenKind::PathSep
        | ":=" => TokenKind::ColonEq
        | "+=" => TokenKind::PlusEq
        | "-=" => TokenKind::MinusEq
        | "*=" => TokenKind::StarEq
        | "/=" => TokenKind::SlashEq
        | "..." => TokenKind::DotDotDot
        | "..=" => TokenKind::DotDotEq
        | ".." => TokenKind::DotDot
        | "." => TokenKind::Dot
        | "(" => TokenKind::LParen
        | ")" => TokenKind::RParen
        | "[" => TokenKind::LBracket
        | "]" => TokenKind::RBracket
        | "{" => TokenKind::LBrace
        | "}" => TokenKind::RBrace
        | "," => TokenKind::Comma
        | ";" => TokenKind::Semi
        | "=" => TokenKind::Eq
        | "+" => TokenKind::Plus
        | "-" => TokenKind::Minus
        | "*" => TokenKind::Star
        | "%" => TokenKind::Percent
        | "!" => TokenKind::Bang
        | "<" => TokenKind::Lt
        | ">" => TokenKind::Gt
        | "&" => TokenKind::Ampersand
        | "|" => TokenKind::Pipe
        | "?" => TokenKind::Question
        | "@" => TokenKind::At
        | "#" => TokenKind::Hash
        | _ => none

// Whether `text` can still grow into a longer operator. A complete operator that
// is also a prefix (`.` , `..`) keeps accumulating so the longest match wins.
@[!pub]
fn isOperatorPrefix(text: string) -> bool:
    return match text:
        | "=" | "!" | "<" | ">" | "&" | "|" | "?" | "." | ":" => true
        | "+" | "-" | "*" => true
        | "==" | "!=" | "<=" | ">=" | "&&" | "||" | "->" | "=>" => true
        | "|>" | ">|" | "??" | "?." | "::" | ":=" => true
        | "+=" | "-=" | "*=" | ".." => true
        // A complete operator is a prefix of itself: the question the scanner
        // asks is "may this text still be an operator", not "can it grow". A
        // three-character operator is complete, so a table answering "no" here
        // makes it unreachable — `...` would flush as `..` and the spread token
        // would not exist.
        | "..." | "..=" => true
        | _ => false

// Whether a character can start an operator. `/` is not here: it starts a comment
// far more often than a division, so it has its own deferred path.
@[!pub]
fn startsOperator(character: string) -> bool:
    return match character:
        | "=" | "!" | "<" | ">" | "&" | "|" | "?" | "." | ":" => true
        | "+" | "-" | "*" | "%" => true
        | "@" | "#" | "," | ";" => true
        | "(" | ")" | "[" | "]" | "{" | "}" => true
        | _ => false
