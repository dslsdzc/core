// === toml/toml_datetime.cr ===
// The four TOML date/time forms.
//
//   offset date-time   1979-05-27T07:32:00Z        or with -07:00
//   local date-time    1979-05-27T07:32:00
//   local date         1979-05-27
//   local time         07:32:00.999
//
// Each keeps its text, following the value model's decision: the language has no date type, so a consumer that wants
// fields parses the text it receives, and nothing here pretends to a structure the language cannot express.
//
// Keeping the text does not mean skipping validation. A document with `1979-13-45` is malformed, and accepting it would
// make the shape "date-like text" instead of "a date". The calendar rules are checked, including leap years and the day
// count of each month, because a value that cannot name a real day is not a date.
//
// The distinction that matters at dispatch: `07:32:00` and `1979-05-27` both start with digits, so neither may be read
// as an integer. A leading two-digits-then-colon means a time; four digits then a dash means a date.

import fmt
import toml_error
import toml_number
import toml_scan
import toml_value

// The result of looking for a numeric offset after a date-time.
enum TomlOffsetScan:
    | Zulu(<next: TomlCursor>)
    | Numeric(<next: TomlCursor>)
    | Absent(<next: TomlCursor>)

// Whether the date is followed by a time, and where that time starts.
enum TomlTimeSeparator:
    | Found(<next: TomlCursor>)
    | Absent(<next: TomlCursor>)

// A date, a time, or a date and time. The value's text is the exact source slice.
@[!pub]
fn tomlDateTime(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    if tomlLooksLikeTime(cursor, source):
        afterTime := tomlTimePart(cursor, source)
        if tomlEndsValue(&afterTime, source) == false:
            return Err tomlError(TomlErrorKind::InvalidDateTime, &afterTime)
        return <value: TomlValue::LocalTime(<text: tomlSlice(cursor, afterTime, source)>), next: afterTime>

    afterDate := tomlDatePart(cursor, source)
    match tomlTimeSeparator(afterDate, source):
        | TomlTimeSeparator::Absent(<next: _>) =>
            if tomlEndsValue(&afterDate, source) == false:
                return Err tomlError(TomlErrorKind::InvalidDateTime, &afterDate)
            return <value: TomlValue::LocalDate(<text: tomlSlice(cursor, afterDate, source)>), next: afterDate>
        | TomlTimeSeparator::Found(<next: timeStart>) =>
            return tomlDateTimeTail(cursor, timeStart, source)

// A date followed by a time: parse the time, then an optional offset, and decide the final kind by whether one appeared.
fn tomlDateTimeTail(start: TomlCursor, timeStart: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    afterTime := tomlTimePart(timeStart, source)
    match tomlOffsetPart(afterTime, source):
        | TomlOffsetScan::Zulu(<next: afterOffset>) =>
            if tomlEndsValue(&afterOffset, source) == false:
                return Err tomlError(TomlErrorKind::InvalidDateTime, &afterOffset)
            return <value: TomlValue::OffsetDateTime(<text: tomlSlice(start, afterOffset, source)>), next: afterOffset>
        | TomlOffsetScan::Numeric(<next: afterOffset>) =>
            if tomlEndsValue(&afterOffset, source) == false:
                return Err tomlError(TomlErrorKind::InvalidDateTime, &afterOffset)
            return <value: TomlValue::OffsetDateTime(<text: tomlSlice(start, afterOffset, source)>), next: afterOffset>
        | TomlOffsetScan::Absent(<next: _>) =>
            if tomlEndsValue(&afterTime, source) == false:
                return Err tomlError(TomlErrorKind::InvalidDateTime, &afterTime)
            return <value: TomlValue::LocalDateTime(<text: tomlSlice(start, afterTime, source)>), next: afterTime>

// Whether a time follows the date, and where it starts: `T`, `t`, or one space used as the separator.
//
// The single space is the awkward case: a date followed by a space may also be a date whose value has ended. It is only a
// separator when a time actually follows, which is why the lookahead checks for a time shape rather than accepting any
// space.
fn tomlTimeSeparator(cursor: TomlCursor, source: string) -> TomlTimeSeparator:
    match tomlKindAt(&cursor, source):
        | TomlCharKind::Other =>
            if tomlIsTimeSeparatorLetter(tomlByteAt(source, cursor)) == false:
                return TomlTimeSeparator::Absent(<next: cursor>)
            return TomlTimeSeparator::Found(<next: tomlAdvance(cursor, source)>)
        | TomlCharKind::Space =>
            probe := tomlAdvance(cursor, source)
            if tomlLooksLikeTime(probe, source):
                return TomlTimeSeparator::Found(<next: probe>)
            return TomlTimeSeparator::Absent(<next: cursor>)
        | _ =>
            return TomlTimeSeparator::Absent(<next: cursor>)

// `T` or `t`. Named so the separator is not compared by byte value at the use site.
fn tomlIsTimeSeparatorLetter(value: int) -> bool:
    return value == 84 || value == 116

// `Z` or `z`, the UTC designator.
fn tomlIsZuluLetter(value: int) -> bool:
    return value == 90 || value == 122

// A two-digit field followed by a colon: the shape that distinguishes a time from an integer.
@[!pub]
fn tomlLooksLikeTime(cursor: TomlCursor, source: string) -> bool:
    first := tomlIsDecimalDigit(tomlByteAt(source, cursor))
    if first == false:
        return false
    second := tomlByteAt(source, tomlAdvance(cursor, source))
    if tomlIsDecimalDigit(second) == false:
        return false
    return tomlKindAtOffset(&cursor, source, 2) == TomlCharKind::Colon

// Whether a byte is a decimal digit. Used for shape checks; the value itself comes from `tomlDecimalDigit`.
fn tomlIsDecimalDigit(value: int) -> bool:
    return tomlDecimalDigit(value) != none

// Four digits, a dash, two digits, a dash, two digits — with the calendar checked.
fn tomlDatePart(cursor: TomlCursor, source: string) -> TomlCursor:
    year := tomlFixedDigits(cursor, source, 4)
    afterYear := tomlExpectKind(year.next, source, TomlCharKind::Minus, TomlErrorKind::InvalidDateTime)
    month := tomlFixedDigits(afterYear, source, 2)
    afterMonth := tomlExpectKind(month.next, source, TomlCharKind::Minus, TomlErrorKind::InvalidDateTime)
    day := tomlFixedDigits(afterMonth, source, 2)
    if month.value < 1 || month.value > 12:
        return Err tomlError(TomlErrorKind::InvalidDateTime, &afterYear)
    if day.value < 1 || day.value > tomlDaysInMonth(year.value, month.value):
        return Err tomlError(TomlErrorKind::InvalidDateTime, &afterMonth)
    return day.next

// Two digits, colon, two digits, colon, two digits, and optional `.` with at least one digit. Seconds may be 60: a leap
// second is a real value, not a typo.
fn tomlTimePart(cursor: TomlCursor, source: string) -> TomlCursor:
    hour := tomlFixedDigits(cursor, source, 2)
    afterHour := tomlExpectKind(hour.next, source, TomlCharKind::Colon, TomlErrorKind::InvalidDateTime)
    minute := tomlFixedDigits(afterHour, source, 2)
    afterMinute := tomlExpectKind(minute.next, source, TomlCharKind::Colon, TomlErrorKind::InvalidDateTime)
    second := tomlFixedDigits(afterMinute, source, 2)
    if hour.value > 23:
        return Err tomlError(TomlErrorKind::InvalidDateTime, &cursor)
    if minute.value > 59:
        return Err tomlError(TomlErrorKind::InvalidDateTime, &afterHour)
    if second.value > 60:
        return Err tomlError(TomlErrorKind::InvalidDateTime, &afterMinute)
    return tomlFractionalSeconds(second.next, source)

fn tomlFractionalSeconds(cursor: TomlCursor, source: string) -> TomlCursor:
    if tomlKindAt(&cursor, source) != TomlCharKind::Dot:
        return cursor
    next: TomlCursor, mut = tomlAdvance(cursor, source)
    digits: int, mut = 0
    while tomlIsDecimalDigit(tomlByteAt(source, next)):
        digits += 1
        next = tomlAdvance(next, source)
    if digits == 0:
        return Err tomlError(TomlErrorKind::InvalidDateTime, &cursor)
    return next

// `Z`, `z`, `+HH:MM` or `-HH:MM`.
fn tomlOffsetPart(cursor: TomlCursor, source: string) -> TomlOffsetScan:
    match tomlKindAt(&cursor, source):
        | TomlCharKind::Other =>
            if tomlIsZuluLetter(tomlByteAt(source, cursor)):
                return TomlOffsetScan::Zulu(<next: tomlAdvance(cursor, source)>)
            return TomlOffsetScan::Absent(<next: cursor>)
        | TomlCharKind::Plus =>
            return tomlNumericOffset(tomlAdvance(cursor, source), source)
        | TomlCharKind::Minus =>
            return tomlNumericOffset(tomlAdvance(cursor, source), source)
        | _ =>
            return TomlOffsetScan::Absent(<next: cursor>)

fn tomlNumericOffset(cursor: TomlCursor, source: string) -> TomlOffsetScan:
    hour := tomlFixedDigits(cursor, source, 2)
    afterHour := tomlExpectKind(hour.next, source, TomlCharKind::Colon, TomlErrorKind::InvalidDateTime)
    minute := tomlFixedDigits(afterHour, source, 2)
    if hour.value > 23 || minute.value > 59:
        return Err tomlError(TomlErrorKind::InvalidDateTime, &cursor)
    return TomlOffsetScan::Numeric(<next: minute.next>)

// Exactly `count` digits. An error here means the field is missing or malformed; the caller's position tells which field.
fn tomlFixedDigits(cursor: TomlCursor, source: string, count: int) -> <value: int, next: TomlCursor>:
    value: int, mut = 0
    next: TomlCursor, mut = cursor
    step: int, mut = 0
    while step < count:
        digit := tomlDecimalDigit(tomlByteAt(source, next))
        match digit:
            | none =>
                return Err tomlError(TomlErrorKind::InvalidDateTime, &next)
            | found =>
                value = value * 10 + found
                next = tomlAdvance(next, source)
                step += 1
    return <value, next>

// A required single character, reported as the given error kind when absent.
fn tomlExpectKind(cursor: TomlCursor, source: string, kind: TomlCharKind, errorKind: TomlErrorKind) -> TomlCursor:
    if tomlKindAt(&cursor, source) != kind:
        return Err tomlError(errorKind, &cursor)
    return tomlAdvance(cursor, source)

// Days in a month, with leap years: February has 29 days when the year is divisible by four, except centuries that are
// not divisible by 400.
fn tomlDaysInMonth(year: int, month: int) -> int:
    return match month:
        | 1 => 31
        | 2 => tomlFebruaryDays(year)
        | 3 => 31
        | 4 => 30
        | 5 => 31
        | 6 => 30
        | 7 => 31
        | 8 => 31
        | 9 => 30
        | 10 => 31
        | 11 => 30
        | 12 => 31
        | _ => 0

fn tomlFebruaryDays(year: int) -> int:
    if year % 4 != 0:
        return 28
    if year % 100 != 0:
        return 29
    if year % 400 != 0:
        return 28
    return 29

// The source slice between two cursors. A helper because every date form slices the same way and an off-by-one in the
// subtract appears the same in all four.
fn tomlSlice(start: TomlCursor, finish: TomlCursor, source: string) -> string:
    return substr(source, start.index, finish.index - start.index)

// Whether a value starting at the cursor is a date, a date-time or a time.
//
// This is the check the value dispatcher needs before trying a number: `1979-05-27` and `07:32:00` both start with
// digits, and neither is a number.
@[!pub]
fn tomlLooksLikeDateTime(cursor: TomlCursor, source: string) -> bool:
    if tomlLooksLikeTime(cursor, source):
        return true
    next: TomlCursor, mut = cursor
    digits: int, mut = 0
    while digits < 4:
        if tomlIsDecimalDigit(tomlByteAt(source, next)) == false:
            return false
        next = tomlAdvance(next, source)
        digits += 1
    return tomlKindAt(&next, source) == TomlCharKind::Minus
