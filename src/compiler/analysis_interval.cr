// === analysis_interval.cr ===
// Shared half-open byte/offset intervals. Domain analyses attach their own
// evidence to these intervals; the interval arithmetic itself is generic.

fn analysisIntervalAll() -> AnalysisInterval:
    return <low: 0, high: -1>

fn analysisIntervalRange(start: int, end: int) -> AnalysisInterval:
    return <low: start, high: end>

fn analysisIntervalForLength(length: int) -> AnalysisInterval:
    return <low: 0, high: length + 1>

fn analysisIntervalEqual(left: AnalysisInterval, right: AnalysisInterval) -> bool:
    return left.low == right.low && left.high == right.high

fn analysisIntervalOverlaps(left: AnalysisInterval, right: AnalysisInterval) -> bool:
    if left.high >= 0 && right.low >= left.high:
        return false
    if right.high >= 0 && left.low >= right.high:
        return false
    return true

fn analysisIntervalValid(interval: AnalysisInterval) -> bool:
    return interval.high < 0 || interval.low < interval.high
