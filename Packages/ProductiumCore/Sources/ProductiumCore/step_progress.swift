import Foundation

/// v1.8 §7: one progress loop. What counts is finishing things (a task, or a step of one), in any order you like,
/// never minutes logged. Milestones are permanent and predictable: no streak resets, no random or expiring rewards.
public struct StepProgress: Hashable, Sendable {
    public let total: Int
    public let thisWeek: Int
    public let lastWeek: Int
    public let milestone: Int
    public let previousMilestone: Int
    /// Per goal you set: its linked tasks and steps done this week, and how many are still open.
    public let goals: [GoalLine]

    public struct GoalLine: Hashable, Sendable, Identifiable {
        public let id: UUID
        public let title: String
        public let doneThisWeek: Int
        public let open: Int
    }

    public var toNext: Int { milestone - total }
    public var fraction: Double {
        Double(total - previousMilestone) / Double(max(1, milestone - previousMilestone))
    }

    public static let milestones = [1, 5, 10, 20, 35, 50, 75, 100, 150, 200, 300, 400, 500, 750, 1000]

    public static func milestone(after n: Int) -> (previous: Int, next: Int) {
        if let next = milestones.first(where: { $0 > n }) {
            return (milestones.last(where: { $0 <= n }) ?? 0, next)
        }
        let step = 250
        let previous = (n / step) * step
        return (previous, previous + step)
    }

    /// Finished tasks and steps, by when they were finished.
    public static func finished(items: [WorkItem], history: TaskHistory) -> [UUID: Date] {
        var out: [UUID: Date] = [:]
        for r in history.records where r.outcome == .done { out[r.id] = r.closedAt }
        for i in items where i.isDone { out[i.id] = i.doneAt ?? out[i.id] ?? i.createdAt }
        return out
    }

    public static func make(items: [WorkItem], history: TaskHistory, goals: [LifeGoal] = [], now: Date, calendar cal: Calendar) -> StepProgress {
        let done = finished(items: items, history: history)
        let week = cal.dateInterval(of: .weekOfYear, for: now) ?? Days.dayInterval(now, cal)
        let last = DateInterval(start: cal.date(byAdding: .day, value: -7, to: week.start) ?? week.start, end: week.start)
        let total = done.count
        let m = milestone(after: total)
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func goal(of item: WorkItem) -> UUID? { item.lifeGoalId ?? item.parentId.flatMap { byId[$0]?.lifeGoalId } }
        let lines = goals.filter { $0.completedAt == nil }.map { g in
            StepProgress.GoalLine(id: g.id, title: g.title,
                                  doneThisWeek: done.filter { id, at in week.contains(at) && byId[id].map { goal(of: $0) == g.id } == true }.count,
                                  open: items.filter { $0.isOpen && goal(of: $0) == g.id }.count)
        }
        return StepProgress(total: total, thisWeek: done.values.filter { week.contains($0) }.count,
                            lastWeek: done.values.filter { last.contains($0) }.count,
                            milestone: m.next, previousMilestone: m.previous, goals: lines)
    }

    /// The receipt after finishing one: "12 done · 3 to the next milestone", or the milestone itself.
    public func receipt(title: String) -> String {
        if total == previousMilestone && total > 0 { return "Done: \(title). Milestone: \(total) finished." }
        return "Done: \(title). \(thisWeek) this week · \(toNext) to \(milestone)."
    }
}
