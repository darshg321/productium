public struct ProductiumLevel: Equatable, Sendable {
    public let level: Int
    public let earned: Int
    public let required: Int

    public init(xp: Int) {
        var remaining = max(0, xp)
        var level = 1
        var threshold = 100
        while remaining >= threshold {
            remaining -= threshold
            level += 1
            threshold += 20
        }
        self.level = level
        earned = remaining
        required = threshold
    }
}

extension TrackingStreak {
    public static let minutesPerXP = 6
    public static let xpPerTrackedDay = 20
    public static let xpPerGoal = 40
    public static let xpPerTarget = 10

    public func xp(goalsCompleted: Int) -> Int {
        (activeWorkMinutes + goalOnlyMinutes) / Self.minutesPerXP + qualifyingDays * Self.xpPerTrackedDay
            + goalsCompleted * Self.xpPerGoal + targetsMet * Self.xpPerTarget
    }

    /// A top-level life goal as a skill: its tracked time, plus the goal and its milestones completed.
    public func skillLevel(_ goal: LifeGoal, in goals: [LifeGoal]) -> ProductiumLevel {
        let done = goals.filter { ($0.id == goal.id || $0.parentId == goal.id) && $0.completedAt != nil }.count
        return ProductiumLevel(xp: goalMinutes[goal.id, default: 0] / Self.minutesPerXP + done * Self.xpPerGoal)
    }
}
