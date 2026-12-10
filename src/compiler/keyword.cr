// === keyword.cr ===
// Keyword and literal identity for identifier-shaped lexemes.
//
// The two tables are separate because the language separates them (§1.3):
//
//   * keywords are the words that reserve a syntactic position everywhere —
//     only the set in §1.3.1 qualifies. A word that is special in one context
//     (`in`, `this`, `fileid`, `and`, `as`, `result`, `old`, `forall`, `exists`) is
//     an identifier, and the parser recognises it where that context applies.
//   * literals (`true`, `false`, `none`) name values, not syntax positions (§1.3.4).
//     They get token kinds so the parser can dispatch on them, but they are not
//     keywords: a language that mixes the two cannot tell a typo from a shadow.
//
// Everything else — builtin type names (`int`, `dex`, `bool`, `string`, `unit`,
// `never`, `dyn`), function labels (`pub`, `extern`, `flow`, `comptime`, `lazy`,
// `ffi`, `hotpatch`, `executionDomain`, `apx`, `syntax`, `spec`), ordinary state
// constructors (`Ok`, `Err`) and spec directives (`#check`) — is an identifier here
// and gains meaning only in its own context. `unsafe` is the single word that is both
// a keyword (§1.3.1, Region) and a label name (§1.3.5); the label parser accepts the
// keyword token for it and takes the name from the lexeme.

// The dialect is an argument rather than a process-wide mode: `next` is the V6 loop
// keyword while V4 reads `continue`, and a lexer that consults a global for that cannot
// be run for two dialects in one process.
@[!pub]
fn keywordKind(text: string, dialect: Dialect) -> TokenKind?:
    return match text:
        | "fn" => TokenKind::Fn
        | "mut" => TokenKind::Mut
        | "return" => TokenKind::Return
        | "if" => TokenKind::If
        | "else" => TokenKind::Else
        | "loop" => TokenKind::Loop
        | "while" => TokenKind::While
        | "for" => TokenKind::For
        | "break" => TokenKind::Break
        | "enum" => TokenKind::Enum
        | "interface" => TokenKind::Interface
        | "impl" => TokenKind::Impl
        | "match" => TokenKind::Match
        | "import" => TokenKind::Import
        | "mod" => TokenKind::Mod
        | "go" => TokenKind::Go
        | "await" => TokenKind::Await
        | "unsafe" => TokenKind::Unsafe
        | "yield" => TokenKind::Yield
        | "type" => TokenKind::Type
        | "catch" => TokenKind::Catch
        | _ => loopKeywordKind(text, dialect)

// The loop-continuation keyword differs by dialect and is the only dialect-dependent
// keyword, so it is decided once, before the shared table.
fn loopKeywordKind(text: string, dialect: Dialect) -> TokenKind?:
    return match dialect:
        | Dialect::V6 => if text == "next" => TokenKind::Next else => none
        | _ => if text == "continue" => TokenKind::Continue else => none

// Literals that are spelled like identifiers. They are not keywords: the lexer
// classifies them as values so `parsePrimary` can dispatch on the token, and the
// keyword table stays the reserved-word set of §1.3.1.
@[!pub]
fn literalKind(text: string) -> TokenKind?:
    return match text:
        | "true" => TokenKind::True
        | "false" => TokenKind::False
        | "none" => TokenKind::None
        | _ => none
