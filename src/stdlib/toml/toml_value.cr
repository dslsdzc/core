// === toml/toml_value.cr ===
// The value model a TOML document parses into.
//
// TOML is a configuration format, so the model is small and closed: seven kinds of value, and tables that hold them.
// Nothing here parses or formats text; this file only says what a parsed document *is*, so that the parser, the
// resource declaration reader and any future consumer agree on one shape.
//
// Two representation choices are deliberate:
//
//   numbers   TOML has integers (64-bit, but the language's `int` is unbounded, so nothing is lost) and floats
//             (IEEE binary64). The language's exact numeric type is `dex`, which cannot represent `inf` or `nan`, and
//             converting a binary64 literal into a decimal silently rounds it. So a float keeps its literal text and a
//             consumer that needs a number decides how to read it.
//   dates     TOML has four date/time kinds. The language has no date type yet, so each keeps its RFC 3339 text. Again
//             the model does not pretend to a structure the language cannot express.
//
// Tables preserve source order instead of sorting: a configuration file is written by a person, and a diagnostic that
// points at "line 12" is more useful than a key ordering nobody can control.

// One entry of a table: the key as written (already unescaped) and its value.
type TomlEntry = <
    key: string
    value: TomlValue
>

// A parsed TOML value.
enum TomlValue:
    | Text(<text: string>)
    | Integer(<value: int>)
    | Float(<text: string>)
    | Boolean(<value: bool>)
    | OffsetDateTime(<text: string>)
    | LocalDateTime(<text: string>)
    | LocalDate(<text: string>)
    | LocalTime(<text: string>)
    | Array(<items: [TomlValue]>)
    | Table(<entries: [TomlEntry]>)

// The value stored under `key` in a table, or `none`. A missing key is absence, not an error: a configuration file is
// allowed to omit what has a default.
@[!pub]
fn tomlFindEntry(entries: [TomlEntry], key: string) -> TomlEntry?:
    for entry in entries:
        if streq(entry.key, key) != 0:
            return entry
    return none

@[!pub]
fn tomlFindValue(entries: [TomlEntry], key: string) -> TomlValue?:
    return match tomlFindEntry(entries, key):
        | none => none
        | entry => entry.value

// The value a dotted path names: `["resource", "user"]` walks `resource` and looks up `user` inside it. A path that
// meets a non-table value stops with `none`; TOML forbids such a document anyway, so reaching that case means the
// document was built by hand rather than parsed.
@[!pub]
fn tomlFindPath(entries: [TomlEntry], path: [string]) -> TomlValue?:
    current: [TomlEntry], mut = entries
    answer: TomlValue?, mut = none
    for segment in path:
        answer = tomlFindValue(current, segment)
        current = match answer:
            | none => []
            | found => tomlTableEntriesOf(found)
    return answer

// The entries of a table value, or an empty list for any other value. The caller has already checked the kind when the
// distinction matters; this helper only keeps the walk one step long.
fn tomlTableEntriesOf(value: TomlValue) -> [TomlEntry]:
    return match value:
        | TomlValue::Table(<entries: entries>) => entries
        | _ => []
