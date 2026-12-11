import Foundation
import ProductiumCore

extension AppModel {
    func weekInput(now: Date) -> WeekReview.Input {
        var x = WeekReview.Input(now: now, calendar: cal, entries: state.entries, items: state.items, history: state.taskHistory,
                                 moods: state.moods, tree: state.categories, dayWork: { [self] in dayScore($0).workMinutes },
                                 dayUntracked: { [self] in dayScore($0).untrackedMinutes }, trackedSince: state.trackingSince,
                                 experiment: state.experiment)
        x.book = state.dayRules
        x.homeArrivals = state.homeArrivals(in: DateInterval(start: now.addingTimeInterval(-15 * 86400), end: now))
        return x
    }

    /// v1.8 §7: Review's one finding, what changed and one optional experiment (the 7 finished days before today).
    var weekSummary: WeekSummary {
        let now = Date()
        return memo("weekSummary", now: now) { WeekReview.make(weekInput(now: now)) }
    }

    func startExperiment(_ summary: WeekSummary) {
        guard let text = summary.suggestion else { return }
        let x = weekInput(now: Date())
        state.experiment = ReviewExperiment(kind: summary.finding.kind, text: text, startedAt: Date(),
                                            baseline: WeekReview.baseline(summary.finding.kind, summary: summary, x: x))
        commit(.save, log: LogLine(.planner, "experiment_started", ["kind": summary.finding.kind.rawValue]))
    }

    func endExperiment() {
        log(.planner, "experiment_ended", ["kind": state.experiment?.kind.rawValue ?? ""])
        state.experiment = nil
        commit(.save)
    }
}
