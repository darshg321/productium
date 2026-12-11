import Foundation
import ProductiumCore

extension AppModel {
    /// v1.8: finished tasks and steps, this week and toward the next milestone (no XP for minutes logged).
    var stepProgress: StepProgress {
        StepProgress.make(items: state.items, history: state.taskHistory, goals: state.lifeGoals, now: Date(), calendar: cal)
    }

    var nextActions: [NextAction] {
        let now = Date()
        let skipped = cal.isDate(skippedNext.day, inSameDayAs: now) ? skippedNext.ids : []
        return NextActions.make(plan: state.plan, items: state.items, entries: state.entries, running: running, skipped: skipped,
                                now: now, calendar: cal)
    }

    func notNow(_ id: UUID) {
        let now = Date()
        var ids = cal.isDate(skippedNext.day, inSameDayAs: now) ? skippedNext.ids : []
        ids.insert(id)
        skippedNext = (now, ids)
        log(.planner, "not_now", ["task": Ref.task(id)])
    }
}
