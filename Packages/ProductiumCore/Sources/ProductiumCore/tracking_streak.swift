import Foundation

public struct TrackingStreak: Hashable, Sendable {
    public static let minutesPerFreeze = 360
    public static let maxFreezes = 2
    public private(set) var current = 0
    public private(set) var longest = 0
    public private(set) var freezes = 0
    public private(set) var daysThisMonth = 0
    public private(set) var minutesTowardFreeze = 0
    public private(set) var qualifyingDays = 0
    public private(set) var activeWorkMinutes = 0
    /// Tracked minutes toward each top-level life goal: its linked tasks, its milestones' tasks and its targets' categories.
    public private(set) var goalMinutes: [UUID: Int] = [:]
    /// Goal time that isn't work (exercise toward a fitness goal), so it still earns XP.
    public private(set) var goalOnlyMinutes = 0
    /// Finished days (and weeks) a target was met.
    public private(set) var targetsMet = 0

    public struct Day: Hashable, Identifiable, Sendable {
        public var id: DayKey
        public var untracked: Int
        public var qualifies: Bool
        public var usedFreeze: Bool

        public var status: String { qualifies ? "Counts" : usedFreeze ? "Freeze used" : "Doesn't count" }
    }

    public private(set) var recent: [Day] = []

    public var boxSummary: String {
        let days = recent.suffix(14).map { "\($0.id): \($0.untracked) min untracked (\($0.status.lowercased()))" }
        return "Tracking streak: \(current) days, longest \(longest); days count at 80% of waking time tracked, untracked gaps of \(TimeLog.transitionMinutes) min or less don't count. Recent days: " + days.joined(separator: "; ")
    }

    public init() {}

    public mutating func record(waking: Int, tracked: Int, activeWork: Int, inCurrentMonth: Bool) {
        activeWorkMinutes += activeWork
        let earned = minutesTowardFreeze + activeWork
        freezes = min(Self.maxFreezes, freezes + earned / Self.minutesPerFreeze)
        minutesTowardFreeze = earned % Self.minutesPerFreeze
        if waking > 0 && tracked * 5 >= waking * 4 {
            qualifyingDays += 1
            current += 1
            longest = max(longest, current)
            if inCurrentMonth { daysThisMonth += 1 }
        } else if current > 0 && freezes > 0 {
            freezes -= 1
        } else {
            current = 0
        }
    }

    public static func make(_ state: AppState, now: Date, calendar cal: Calendar) -> Self {
        let today = cal.startOfDay(for: now)
        var day = cal.startOfDay(for: state.trackingSince ?? now)
        let monthStart = cal.dateInterval(of: .month, for: now)?.start ?? today
        let tree = state.categories
        let recentStart = cal.date(byAdding: .day, value: -30, to: today) ?? today
        let rootGoal = LifeGoal.roots(state.lifeGoals)
        let taskGoal = state.items.reduce(into: [UUID: UUID]()) { m, item in
            if let g = item.lifeGoalId.flatMap({ rootGoal[$0] }) { m[item.id] = g }
        }
        let targets = state.goals.filter { $0.active && $0.measure != .trackingGaps }
        let linked = targets.compactMap { g in g.lifeGoalId.flatMap { rootGoal[$0] }.map { (g, $0) } }
        var weekValues: [UUID: Int] = [:]
        var fullWeek: Date?
        let series = state.entries.filter { $0.repeats != nil }
        let timeline = state.entries.filter { $0.repeats == nil && !$0.isRunning }.sorted { $0.start < $1.start }
        var index = 0
        var active: [Entry] = []
        var result = Self()
        while day <= today && !Task.isCancelled {
            let range = Days.dayInterval(day, cal)
            let from = day.addingTimeInterval(-16 * 3600)
            let to = range.end.addingTimeInterval(16 * 3600)
            active.removeAll { ($0.end ?? .distantPast) <= from }
            while index < timeline.count && timeline[index].start < to {
                if (timeline[index].end ?? .distantPast) > from { active.append(timeline[index]) }
                index += 1
            }
            let slices = TimeLog.past(series + active, in: range, now: now, book: state.dayRules, calendar: cal)
            var waking = 0, tracked = 0, work = 0
            for slice in slices where !tree.isUnder(slice.category, CategoryTree.sleep) {
                waking += slice.minutes
                if !TimeLog.countsAsUntracked(slice) { tracked += slice.minutes }
                guard let entry = slice.entry, !entry.assumed, entry.source == .you || entry.mark == .confirmed else { continue }
                let isWork = !TimeLog.isFixed(entry, tree: tree) && !tree.isUnder(entry.category, CategoryTree.school)
                    && (entry.taskId != nil || tree.isUnder(entry.category, CategoryTree.work))
                if isWork { work += slice.minutes }
                var hit = Set(entry.taskId.flatMap { taskGoal[$0] }.map { [$0] } ?? [])
                for (target, root) in linked where target.counts(entry.category, tree: tree) { hit.insert(root) }
                for root in hit { result.goalMinutes[root, default: 0] += slice.minutes }
                if !hit.isEmpty && !isWork { result.goalOnlyMinutes += slice.minutes }
            }
            if day == today {
                result.activeWorkMinutes += work
                break
            }
            let previous = result.current
            result.record(waking: waking, tracked: tracked, activeWork: work, inCurrentMonth: day >= monthStart)
            let qualified = result.current > previous
            let dayWeek = cal.dateInterval(of: .weekOfYear, for: day)?.start
            if day == dayWeek {
                fullWeek = dayWeek
                weekValues = [:]
            }
            for target in targets where cal.startOfDay(for: target.createdAt) <= day {
                let value = target.value(slices, items: state.items, tree: tree, in: range)
                if target.period == .day {
                    if target.isMet(value) && (target.direction == .atLeast || qualified) { result.targetsMet += 1 }
                } else {
                    weekValues[target.id, default: 0] += value
                }
            }
            if cal.dateInterval(of: .weekOfYear, for: range.end)?.start != dayWeek, fullWeek == dayWeek {
                result.targetsMet += targets.filter { $0.period == .week && weekValues[$0.id].map($0.isMet) == true }.count
                fullWeek = nil
            }
            if day >= recentStart {
                let qualifies = waking > 0 && tracked * 5 >= waking * 4
                result.recent.append(Day(id: DayKeys.key(day, cal), untracked: waking - tracked,
                                         qualifies: qualifies, usedFreeze: !qualifies && previous > 0 && result.current == previous))
            }
            day = range.end
        }
        return result
    }
}
