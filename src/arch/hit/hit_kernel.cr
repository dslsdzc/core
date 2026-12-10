// === hit_kernel.cr ===
// The execution-paradigm-independent half of the HIT kernel.
//
// The kernel knows events, projections and steps and never interprets a step field. A platform supplies tables; a
// projection names its platform; a step keeps the parsed field table so a platform adapter can interpret the fields it
// owns.
//
// Malformed input is an error, not an absent value. `Err` carries the reason; `none` is reserved for things that
// genuinely may not exist (an event lookup miss, a projection the table does not offer).

import @std toml

// One HIT table.
type HitTable = <
    name: string
    events: [HitEvent]
>

// One hardware-interface event.
type HitEvent = <
    id: int
    name: string
    inputs: int
    outputs: int
    sideEffect: string
    projections: [HitProjection]
>

// One platform projection. `steps` are field tables; the kernel does not read their keys.
type HitProjection = <
    isa: string
    steps: [[TomlEntry]]
>

// Why a HIT table could not be built.
enum HitError:
    | ParseFailed(<problem: TomlError>)
    | TableMissing
    | TableShape
    | TableNameMissing
    | EventsMissing
    | EventShape
    | EventFieldMissing
    | EventSideEffect(<name: string>)
    | ProjectionShape
    | StepShape
    | TableCountMismatch(<declared: int, actual: int>)
    | UnknownField(<name: string>)
    | DuplicateEventId(<id: int>)
    | DuplicateEventName(<name: string>)
    | EmptyProjection(<event: int>)

// Load a table from its TOML text.
@[!pub]
fn loadHitTable(text: string) -> HitTable:
    parsed := parseTomlEntries(text)
    catch:
        | problem => return Err HitError::ParseFailed(<problem: problem>)
    return hitTableFromEntries(parsed)

// Build a table from an already parsed document.
@[!pub]
fn hitTableFromEntries(parsed: [TomlEntry]) -> HitTable:
    tableEntries := hitRequireTable(tomlFindValue(parsed, "table"), HitError::TableMissing)
    hitValidateTableKeys(tableEntries)
    name := hitRequireText(tomlFindValue(tableEntries, "name"), HitError::TableNameMissing)
    eventValues := hitRequireArray(tomlFindValue(parsed, "event"), HitError::EventsMissing)
    events: [HitEvent], mut = []
    for value in eventValues:
        eventEntries := hitRequireTable(value, HitError::EventShape)
        events = [...events, hitEventOf(eventEntries)]
    hitValidateEventCount(tableEntries, sequenceCount(events))
    hitValidateTableShape(events)
    return <name: name, events: events>

// Schema rules every table instance shares: identity is unique and every event
// has at least one projection with at least one step.
fn hitValidateTableShape(events: [HitEvent]):
    ids: [int], mut = []
    names: [string], mut = []
    for event in events:
        for previous in ids:
            if previous == event.id:
                return Err HitError::DuplicateEventId(<id: event.id>)
        for previousName in names:
            if streq(previousName, event.name) != 0:
                return Err HitError::DuplicateEventName(<name: event.name>)
        ids = [...ids, event.id]
        names = [...names, event.name]
        if sequenceCount(event.projections) == 0:
            return Err HitError::EmptyProjection(<event: event.id>)
        for projection in event.projections:
            if hitStepCount(&projection) == 0:
                return Err HitError::EmptyProjection(<event: event.id>)

// A declared event count must match the events that are actually present.
fn hitValidateEventCount(tableEntries: [TomlEntry], actual: int):
    declared := hitOptionalInt(tableEntries, "events")
    if declared == none:
        return
    count := hitIntValue(declared)
    if count != actual:
        return Err HitError::TableCountMismatch(<declared: count, actual: actual>)

fn hitOptionalInt(entries: [TomlEntry], key: string) -> int?:
    return match tomlFindValue(entries, key):
        | none => none
        | TomlValue::Integer(<value: number>) => number
        | _ => return Err HitError::TableShape

fn hitIntValue(value: int?) -> int:
    return match value:
        | none => return Err HitError::TableShape
        | found => found

// The event with this id, in declaration order. A lookup miss is absence, not an error.
@[!pub]
fn hitEventLookup(table: &HitTable, id: int) -> HitEvent?:
    for event in table.events:
        if event.id == id:
            return event
    return none

// The projection of an event for one platform. A table that does not offer that platform is absence.
@[!pub]
fn hitProjectionFor(event: &HitEvent, isa: string) -> HitProjection?:
    for projection in event.projections:
        if streq(projection.isa, isa) != 0:
            return projection
    return none

// Number of encoding steps in a projection.
@[!pub]
fn hitStepCount(projection: &HitProjection) -> int:
    return sequenceCount(projection.steps)

// The field table of one step, or `none` when the index is outside the projection.
@[!pub]
fn hitStepFields(projection: &HitProjection, index: int) -> [TomlEntry]?:
    if index < 0 || index >= sequenceCount(projection.steps):
        return none
    return projection.steps[index]

fn hitEventOf(entries: [TomlEntry]) -> HitEvent:
    hitValidateEventKeys(entries)
    id := hitRequireInt(tomlFindValue(entries, "id"), HitError::EventFieldMissing)
    name := hitRequireText(tomlFindValue(entries, "name"), HitError::EventFieldMissing)
    inputs := hitRequireInt(tomlFindValue(entries, "inputs"), HitError::EventFieldMissing)
    outputs := hitRequireInt(tomlFindValue(entries, "outputs"), HitError::EventFieldMissing)
    sideEffectName := hitRequireText(tomlFindValue(entries, "side_effect"), HitError::EventFieldMissing)
    sideEffect := hitValidateSideEffect(sideEffectName)
    projections := hitProjectionsOf(entries)
    return <id: id, name: name, inputs: inputs, outputs: outputs, sideEffect: sideEffect, projections: projections>

// The keys each level of the table may carry. An unknown key is a schema error,
// not an ignored field.
fn hitTableKeyKnown(key: string) -> bool:
    return match key:
        | "name" => true
        | "events" => true
        | _ => false

fn hitEventKeyKnown(key: string) -> bool:
    return match key:
        | "id" => true
        | "name" => true
        | "arith" => true
        | "inputs" => true
        | "outputs" => true
        | "side_effect" => true
        | "proj" => true
        | _ => false

fn hitValidateTableKeys(entries: [TomlEntry]):
    for entry in entries:
        if hitTableKeyKnown(entry.key) == false:
            return Err HitError::UnknownField(<name: entry.key>)

fn hitValidateEventKeys(entries: [TomlEntry]):
    for entry in entries:
        if hitEventKeyKnown(entry.key) == false:
            return Err HitError::UnknownField(<name: entry.key>)

// The two side-effect classes a table may declare.
fn hitValidateSideEffect(name: string) -> string:
    if streq(name, "pure") != 0 || streq(name, "effect") != 0:
        return name
    return Err HitError::EventSideEffect(<name: name>)

fn hitProjectionsOf(entries: [TomlEntry]) -> [HitProjection]:
    value := tomlFindValue(entries, "proj")
    match value:
        | none => return []
        | found =>
            items := hitRequireArray(found, HitError::ProjectionShape)
            projections: [HitProjection], mut = []
            for item in items:
                projectionEntries := hitRequireTable(item, HitError::ProjectionShape)
                isa := hitRequireText(tomlFindValue(projectionEntries, "isa"), HitError::ProjectionShape)
                projections = [...projections, <isa: isa, steps: hitStepsOf(projectionEntries)>]
            return projections

fn hitStepsOf(entries: [TomlEntry]) -> [[TomlEntry]]:
    value := tomlFindValue(entries, "step")
    match value:
        | none => return [hitEntriesWithout(entries, "isa")]
        | found =>
            items := hitRequireArray(found, HitError::StepShape)
            steps: [[TomlEntry]], mut = []
            for item in items:
                steps = [...steps, hitRequireTable(item, HitError::StepShape)]
            return steps

fn hitEntriesWithout(entries: [TomlEntry], key: string) -> [TomlEntry]:
    kept: [TomlEntry], mut = []
    for entry in entries:
        if streq(entry.key, key) == 0:
            kept = [...kept, entry]
    return kept

fn hitRequireTable(value: TomlValue?, problem: HitError) -> [TomlEntry]:
    return match value:
        | none => return Err problem
        | TomlValue::Table(<entries: entries>) => entries
        | _ => return Err problem

fn hitRequireArray(value: TomlValue?, problem: HitError) -> [TomlValue]:
    return match value:
        | none => return Err problem
        | TomlValue::Array(<items: items>) => items
        | _ => return Err problem

fn hitRequireText(value: TomlValue?, problem: HitError) -> string:
    return match value:
        | none => return Err problem
        | TomlValue::Text(<text: text>) => text
        | _ => return Err problem

fn hitRequireInt(value: TomlValue?, problem: HitError) -> int:
    return match value:
        | none => return Err problem
        | TomlValue::Integer(<value: number>) => number
        | _ => return Err problem
