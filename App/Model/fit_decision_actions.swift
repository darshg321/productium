import Foundation
import ProductiumCore

// v1.8: one decision per deadline that doesn't fit, in place of Heads Up warnings.

extension AppModel {
    var fitDecisions: [FitDecision] {
        let now = Date()
        return FitDecisions.showing(FitDecisions.make(plan: state.plan, items: state.items, now: now),
                                    dismissed: state.dismissed, today: DayKeys.key(now, cal))
    }

    /// Re-plans once per option, off the main thread.
    func fitOutcomes(_ d: FitDecision) async -> [FitDecisions.Outcome] {
        let input = plannerInput(now: Date())
        let shortfalls = state.plan.shortfalls
        return await Task.detached(priority: .userInitiated) {
            FitDecisions.outcomes(for: d, input: input, shortfalls: shortfalls)
        }.value
    }

    func choose(_ option: FitDecisions.Option, for d: FitDecision) {
        let before = state.items
        let shortfalls = state.plan.shortfalls
        let entries = state.entries
        FitDecisions.apply(option, to: d, items: &state.items, shortfalls: shortfalls, entries: entries, now: Date(), calendar: cal)
        if option == .moveDue {
            Avoidance.recordDueMoves(before: before, after: &state.items, at: Date(), reason: "Doesn't fit")
        }
        commit(.replan, log: LogLine(.planner, "fit_decision", ["option": option.rawValue, "minutes": "\(d.minutes)", "items": "\(d.items.count)"]), toast: "\(d.title): \(option.title)")
    }

    func acknowledge(_ d: FitDecision) {
        state.dismissed.insert(d.acknowledgeKey)
        commit(.save, log: LogLine(.planner, "fit_decision", ["option": "keep", "minutes": "\(d.minutes)"]))
    }

    func snooze(_ d: FitDecision) {
        state.dismissed.insert(d.snoozeKey(on: DayKeys.key(Date(), cal)))
        commit(.save)
    }
}
