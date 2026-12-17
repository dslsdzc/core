// === analysis_points_to.cr ===
// Object-set closure over the property pointer facts. This is independent of
// what an analysis eventually proves about the objects.

fn analysisListContains(values: [int], value: int) -> bool:
    for candidate in values:
        if candidate == value:
            return true
    return false

fn analysisResolveObjects(pointers: [PointerFact], variable: int, depth: int) -> [int]:
    if variable < 0 || depth > 16:
        return []
    objects: [int], mut = []
    for pointer in pointers:
        if pointer.variable != variable:
            next
        for target in pointer.pointsTo:
            if analysisListContains(objects, target) == false:
                objects = [...objects, target]
            nested := analysisResolveObjects(pointers, target, depth + 1)
            for value in nested:
                if analysisListContains(objects, value) == false:
                    objects = [...objects, value]
    if sequenceCount(objects) == 0:
        return [variable]
    return objects

// A pointer fact is looked up by its variable many times during byte permission
// analysis. Index the facts once, preserving the original fact order, so a
// variable only walks its own chain instead of the entire pointer array.
type PointerObjectIndex = <
    headByVariable: MutableIntMap
    nextPointer: [int]
>

fn pointerObjectIndexOf(pointers: [PointerFact]) -> PointerObjectIndex:
    head: MutableIntMap, mut = mutableIntMap()
    tail: MutableIntMap, mut = mutableIntMap()
    nextPointer: [int], mut = []
    pointerIndex: int, mut = 0
    for pointer in pointers:
        nextPointer = [...nextPointer, -1]
        if pointer.variable >= 0:
            previousTail := match mutableIntMapGet(&tail, pointer.variable):
                | none => -1
                | found => found
            if previousTail >= 0:
                nextPointer[previousTail] = pointerIndex
            else:
                mutableIntMapPut(&mut head, pointer.variable, pointerIndex)
            mutableIntMapPut(&mut tail, pointer.variable, pointerIndex)
        pointerIndex += 1
    return <headByVariable: head, nextPointer: nextPointer>

fn analysisResolveObjectsIndexed(pointers: [PointerFact], index: &PointerObjectIndex, variable: int, depth: int) -> [int]:
    if variable < 0 || depth > 16:
        return []
    objects: [int], mut = []
    pointerIndex := match mutableIntMapGet(&index.headByVariable, variable):
        | none => -1
        | found => found
    while pointerIndex >= 0:
        pointer := pointers[pointerIndex]
        for target in pointer.pointsTo:
            if analysisListContains(objects, target) == false:
                objects = [...objects, target]
            nested := analysisResolveObjectsIndexed(pointers, index, target, depth + 1)
            for value in nested:
                if analysisListContains(objects, value) == false:
                    objects = [...objects, value]
        pointerIndex = index.nextPointer[pointerIndex]
    if sequenceCount(objects) == 0:
        return [variable]
    return objects
