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
        noteMilestones(result)
    }

    /// A level reached or a streak week completed gets a moment, once each.
    private func noteMilestones(_ p: TrackingStreak) {
        let progress = ProductiumLevel(xp: p.xp(goalsCompleted: completedGoals)), level = progress.level
        let seenLevel = LocalStore.defaults.integer(forKey: "progress.level")
        let seenStreak = LocalStore.defaults.integer(forKey: "progress.streak")
        LocalStore.defaults.set(max(seenLevel, level), forKey: "progress.level")
        LocalStore.defaults.set(p.current, forKey: "progress.streak")
        guard state.rewardSettings.level != .off else { return }
        if seenLevel > 0 && level > seenLevel {
            rewardMoment = RewardMoment(kind: .milestone, intensity: .big, title: "Level \(level)",
                                        detail: "\(progress.required - progress.earned) XP to Level \(level + 1)", at: Date())
        } else if p.current > seenStreak && p.current > 0 && p.current % 7 == 0 {
            rewardMoment = RewardMoment(kind: .milestone, intensity: .medium, title: "\(p.current)-day streak",
                                        detail: "\(p.longest == p.current ? "Your longest yet" : "Longest: \(p.longest) days")", at: Date())
        }
    }
}
