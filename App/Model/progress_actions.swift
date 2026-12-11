import Foundation
import ProductiumCore

extension AppModel {
    var completedGoals: Int { state.lifeGoals.filter { $0.completedAt != nil }.count }

    var level: ProductiumLevel? { progress.map { ProductiumLevel(xp: $0.xp(goalsCompleted: completedGoals)) } }

    /// XP a finished entry earned: tracked work on a task or under Work (the same rule as `TrackingStreak`).
    func workXP(_ e: Entry) -> Int {
        let tree = state.categories
        guard e.source == .you, e.taskId != nil || tree.isUnder(e.category, CategoryTree.work),
              !tree.isUnder(e.category, CategoryTree.school) else { return 0 }
        return max(0, Int((e.end ?? Date()).timeIntervalSince(e.start) / 60)) / TrackingStreak.minutesPerXP
    }

    func refreshProgress() async {
        let snapshot = state, calendar = cal, now = Date()
        let task = Task.detached(priority: .utility) { TrackingStreak.make(snapshot, now: now, calendar: calendar) }
        let result = await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
        guard !Task.isCancelled else { return }
        let changed = progress?.current != result.current
        progress = result
        if changed { syncNowActivity() }
    }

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
