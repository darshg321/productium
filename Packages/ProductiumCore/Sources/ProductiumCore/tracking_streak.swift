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
    public private(set) var skillMinutes: [WorkSkill: Int] = [:]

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
        let kinds = state.items.reduce(into: [UUID: TaskKind]()) { $0[$1.id] = $1.kind }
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
                guard let entry = slice.entry else { continue }
                if !entry.assumed && !TimeLog.isFixed(entry, tree: tree) && !tree.isUnder(entry.category, CategoryTree.school)
                    && (entry.source == .you || entry.mark == .confirmed)
                    && (entry.taskId != nil || tree.isUnder(entry.category, CategoryTree.work)) {
                    work += slice.minutes
                    let skill = WorkSkill(category: entry.category, kind: entry.taskId.flatMap { kinds[$0] }, tree: tree)
                    result.skillMinutes[skill, default: 0] += slice.minutes
                }
            }
            if day == today {
                result.activeWorkMinutes += work
                break
            }
            let previous = result.current
            result.record(waking: waking, tracked: tracked, activeWork: work, inCurrentMonth: day >= monthStart)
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
