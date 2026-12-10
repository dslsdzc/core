// === effects.cr ===
// Error effect rows: construction, union and pattern subtraction.
//
// This module is deliberately pure data transformation. It does not read tokens, does not walk
// the AST and holds no state, so the rules of §11.4 can be checked on their own before any
// checker exists.
//
// The subtraction rule is the one place where soundness can be lost. A pattern set removes an
// error only when it provably covers that error's whole domain:
//
//   * a closed row loses exactly the covered constructors
//   * an open row loses them too, but each removal leaves a `Lacks` constraint on the tail, so
//     the summary never claims "handled" while an unsolved variable could still carry it
//   * `Top` is only removed by a wildcard, because no finite set of values covers it
//
// Value domains are compared, never guessed: `Base` is not assumed to be finite just because a
// literal happens to match.

// The effect of code that cannot fail.
@[!pub]
fn emptyEffect() -> EffectRow:
    return <members: [], tail: RowTail::Closed>

// The effect of code that may fail in an unknown way. It absorbs everything it is unioned with.
@[!pub]
fn topEffect() -> EffectRow:
    return <members: [], tail: RowTail::Top>

@[!pub]
fn isTopEffect(row: EffectRow) -> bool:
    return match row.tail:
        | RowTail::Top => true
        | _ => false

// One constructor application with its payload domain.
@[!pub]
fn effectMember(constructor: ConstructorRef, payload: ValueDomain) -> EffectMember:
    return <constructor, payload>

// One bare error value with no constructor (a string, a number, a relation): the row member names the value
// domain instead of a variant.
@[!pub]
fn effectValue(domain: ValueDomain) -> EffectMember:
    return <constructor: none, payload: domain>

// Union of two rows. Members with the same constructor merge their payload domains; the tails
// combine: `Closed` with an open tail keeps the open tail, and two different variables cannot
// be merged without a constraint, so the result reports `Top` only when one side is `Top`.
@[!pub]
fn unionEffects(left: EffectRow, right: EffectRow) -> EffectScheme:
    if isTopEffect(left) || isTopEffect(right):
        return <row: topEffect(), constraints: []>
    members: [EffectMember], mut = left.members
    for member in right.members:
        members = addMember(members, member)
    return <row: <members, tail: mergeTails(left.tail, right.tail)>, constraints: []>

fn addMember(members: [EffectMember], member: EffectMember) -> [EffectMember]:
    merged: [EffectMember], mut = []
    replaced: bool, mut = false
    for existing in members:
        if sameEffectMember(existing, member):
            replaced = true
            merged = [...merged, <
                constructor: existing.constructor
                payload: unionDomains(existing.payload, member.payload)
            >]
        else:
            merged = [...merged, existing]
    if replaced == false:
        merged = [...merged, member]
    return merged

// Two members belong together when they name the same constructor, or when neither names one and their value
// domains can still be merged (all bare values in a row merge into one member).
fn sameEffectMember(left: EffectMember, right: EffectMember) -> bool:
    return match left.constructor:
        | none =>
            match right.constructor:
                | none => true
                | _ => false
        | leftRef =>
            match right.constructor:
                | none => false
                | rightRef =>
                    leftRef.declaration == rightRef.declaration && leftRef.variant == rightRef.variant

fn mergeTails(left: RowTail, right: RowTail) -> RowTail:
    return match left:
        | RowTail::Top => RowTail::Top
        | RowTail::Variable(<variable: leftVariable>) =>
            match right:
                | RowTail::Closed => RowTail::Variable(<variable: leftVariable>)
                | RowTail::Variable(<variable: rightVariable>) =>
                    if leftVariable == rightVariable => RowTail::Variable(<variable: leftVariable>) else => RowTail::Top
                | RowTail::Top => RowTail::Top
        | RowTail::Closed => right

// Union of two value domains: a domain shrinks only when both sides agree on it.
@[!pub]
fn unionDomains(left: ValueDomain, right: ValueDomain) -> ValueDomain:
    if isAllDomain(left) || isAllDomain(right):
        return ValueDomain::All
    return match left:
        | ValueDomain::All => ValueDomain::All
        | ValueDomain::Top => ValueDomain::Top
        | ValueDomain::Finite(<values: leftValues>) =>
            match right:
                | ValueDomain::Finite(<values: rightValues>) => ValueDomain::Finite(<values: [...leftValues, ...rightValues]>)
                | _ => ValueDomain::Base(<typeName: 0>)
        | ValueDomain::Base(<typeName: leftName>) =>
            match right:
                | ValueDomain::Base(<typeName: rightName>) =>
                    if leftName == rightName => ValueDomain::Base(<typeName: leftName>) else => ValueDomain::Top
                | ValueDomain::Finite(<values: rightValues>) => ValueDomain::Base(<typeName: leftName>)
                | _ => ValueDomain::Top
        | ValueDomain::Enum(<variants: leftVariants>) =>
            match right:
                | ValueDomain::Enum(<variants: rightVariants>) => ValueDomain::Enum(<variants: mergeVariants(leftVariants, rightVariants)>)
                | _ => ValueDomain::Top

fn mergeVariants(left: [VariantDomain], right: [VariantDomain]) -> [VariantDomain]:
    merged: [VariantDomain], mut = left
    for variant in right:
        merged = addVariant(merged, variant)
    return merged

fn addVariant(variants: [VariantDomain], variant: VariantDomain) -> [VariantDomain]:
    result: [VariantDomain], mut = []
    present: bool, mut = false
    for existing in variants:
        if existing.declaration == variant.declaration && existing.name == variant.name:
            present = true
            result = [...result, <declaration: existing.declaration, name: existing.name, payload: mergePayloads(existing.payload, variant.payload)>]
        else:
            result = [...result, existing]
    if present == false:
        result = [...result, variant]
    return result

fn mergePayloads(left: [ValueDomain], right: [ValueDomain]) -> [ValueDomain]:
    if sequenceCount(left) != sequenceCount(right):
        return [ValueDomain::Top]
    merged: [ValueDomain], mut = []
    position: int, mut = 0
    for leftItem in left:
        rightItem: ValueDomain = elementAtOrDefault(right, position, ValueDomain::Top)
        merged = [...merged, unionDomains(leftItem, rightItem)]
        position += 1
    return merged

fn elementAtOrDefault(items: [.], index: int, fallback: .) -> .:
    position: int, mut = 0
    for item in items:
        if position == index:
            return item
        position += 1
    return fallback

// Subtract a covered domain from a row: the effect of the code after a `catch` handled
// `covered`.
//
// Returns the remaining row and the constraints the subtraction left behind. Callers must keep
// the constraints with the summary; dropping them would claim a constructor is gone when an
// unsolved tail may still carry it.
@[!pub]
fn subtractEffect(row: EffectRow, covered: ValueDomain) -> EffectScheme:
    if isTopEffect(row):
        // A wildcard covers everything, including `Top`; anything less cannot be proven to
        // cover it, so the row stays as it was.
        if isWildcardDomain(covered):
            return <row: emptyEffect(), constraints: []>
        return <row, constraints: []>

    kept: [EffectMember], mut = []
    removedConstructors: [ConstructorRef], mut = []
    removedDomains: [ValueDomain], mut = []
    for member in row.members:
        if coversDomain(covered, member.payload):
            match member.constructor:
                | none => removedDomains = [...removedDomains, member.payload]
                | found => removedConstructors = [...removedConstructors, found]
        else:
            kept = [...kept, member]

    constraints: [RowConstraint], mut = []
    remainingTail := row.tail
    match row.tail:
        | RowTail::Variable(<variable: variable>) =>
            for constructor in removedConstructors:
                constraints = [...constraints, RowConstraint::Lacks(<variable: variable, constructor: constructor>)]
            for domain in removedDomains:
                constraints = [...constraints, RowConstraint::LacksValue(<variable: variable, domain: domain>)]
        | _ => remainingTail = row.tail

    return <row: <members: kept, tail: remainingTail>, constraints>

// `_` and a binding both cover every value; every other domain covers only what it states.
fn isWildcardDomain(covered: ValueDomain) -> bool:
    return isAllDomain(covered)

fn isAllDomain(domain: ValueDomain) -> bool:
    return match domain:
        | ValueDomain::All => true
        | _ => false

// Whether `covered` provably contains every value of `member`.
//
// `Base` covers a `Base` of the same type and nothing else: an unknown `string` domain is not
// made finite by a matching literal, so a literal pattern cannot remove it.
@[!pub]
fn coversDomain(covered: ValueDomain, member: ValueDomain) -> bool:
    return match covered:
        // `All` covers everything; `Top` covers nothing, because nothing about it is known.
        | ValueDomain::All => true
        | ValueDomain::Top => false
        | ValueDomain::Finite(<values: coveredValues>) =>
            match member:
                | ValueDomain::Finite(<values: memberValues>) => coversValues(coveredValues, memberValues)
                | _ => false
        | ValueDomain::Base(<typeName: coveredName>) =>
            match member:
                | ValueDomain::Base(<typeName: memberName>) => coveredName == memberName
                | _ => false
        | ValueDomain::Enum(<variants: coveredVariants>) =>
            match member:
                | ValueDomain::Enum(<variants: memberVariants>) => coversVariants(coveredVariants, memberVariants)
                | _ => false

fn coversValues(covered: [int], member: [int]) -> bool:
    for value in member:
        if containsInt(covered, value) == false:
            return false
    return true

fn coversVariants(covered: [VariantDomain], member: [VariantDomain]) -> bool:
    for variant in member:
        match findVariant(covered, variant.declaration, variant.name):
            | none => return false
            | found =>
                if coversPayload(found.payload, variant.payload) == false:
                    return false
    return true

fn coversPayload(covered: [ValueDomain], member: [ValueDomain]) -> bool:
    if sequenceCount(covered) != sequenceCount(member):
        return false
    position: int, mut = 0
    for memberItem in member:
        coveredItem: ValueDomain = elementAtOrDefault(covered, position, ValueDomain::Finite(<values: []>))
        if coversDomain(coveredItem, memberItem) == false:
            return false
        position += 1
    return true

fn findVariant(variants: [VariantDomain], declaration: int, name: int) -> VariantDomain?:
    for variant in variants:
        if variant.declaration == declaration && variant.name == name:
            return variant
    return none

fn containsInt(values: [int], target: int) -> bool:
    for value in values:
        if value == target:
            return true
    return false
