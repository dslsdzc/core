// === analysis_obligation.cr ===
// Domain-neutral proof/report obligation. A domain may carry additional
// evidence beside this record; the subject, interval and source reason are
// shared.

fn analysisObligationEqual(left: AnalysisObligation, right: AnalysisObligation) -> bool:
    return left.node == right.node && left.subject == right.subject && analysisIntervalEqual(left.interval, right.interval) && strcmp(left.reason, right.reason) == 0

fn analysisObligationAdd(obligations: [AnalysisObligation], obligation: AnalysisObligation) -> [AnalysisObligation]:
    for existing in obligations:
        if analysisObligationEqual(existing, obligation):
            return obligations
    return [...obligations, obligation]
