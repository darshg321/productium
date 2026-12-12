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
        if option == .askExtension { return askForExtension(d) }
        if option == .drop {
            log(.planner, "fit_decision", ["option": option.rawValue, "minutes": "\(d.minutes)", "items": "\(d.items.count)"])
            return clear(d.id, why: "Doesn't fit")
        }
        let before = state.items
        let shortfalls = state.plan.shortfalls
        let entries = state.entries
        FitDecisions.apply(option, to: d, items: &state.items, shortfalls: shortfalls, entries: entries, now: Date(), calendar: cal)
        if option == .moveDue {
            Avoidance.recordDueMoves(before: before, after: &state.items, at: Date(), reason: "Doesn't fit")
        }
        commit(.replan, log: LogLine(.planner, "fit_decision", ["option": option.rawValue, "minutes": "\(d.minutes)", "items": "\(d.items.count)"]), toast: "\(d.title): \(option.title)")
    }

    /// Puts a request in the Box for Claude to draft the note; nothing moves until it's granted. Quiet for today.
    func askForExtension(_ d: FitDecision) {
        draftText = FitDecisions.extensionRequest(for: d, items: state.items, now: Date(), calendar: cal)
        state.dismissed.insert(d.snoozeKey(on: DayKeys.key(Date(), cal)))
        commit(.save, log: LogLine(.planner, "fit_decision", ["option": FitDecisions.Option.askExtension.rawValue, "minutes": "\(d.minutes)"]),
               toast: "It's in the Box: edit it and send. When it's granted, open the task and tap Got the Extension.")
    }

    /// The teacher said yes: the date moves, the source's date stays on the task.
    func grantExtension(_ id: UUID, to due: Date) {
        guard FitDecisions.grantExtension(id, to: due, items: &state.items) else { return }
        let title = state.items.first { $0.id == id }?.title ?? "Task"
        commit(.replan, log: LogLine(.planner, "extension_granted", ["task": Ref.task(id)]), toast: "\(title): due \(due.dayAndDate)")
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
