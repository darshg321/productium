import Foundation

public struct TrackingStreak: Hashable, Sendable {
    public static let minutesPerFreeze = 360
    public static let maxFreezes = 2
    public private(set) var current = 0
    public private(set) var longest = 0
    public private(set) var freezes = 0
    public private(set) var daysThisMonth = 0
    public private(set) var minutesTowardFreeze = 0

    public init() {}

    public mutating func record(waking: Int, tracked: Int, activeWork: Int, inCurrentMonth: Bool) {
        let earned = minutesTowardFreeze + activeWork
        freezes = min(Self.maxFreezes, freezes + earned / Self.minutesPerFreeze)
        minutesTowardFreeze = earned % Self.minutesPerFreeze
        if waking > 0 && tracked * 5 >= waking * 4 {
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
        let series = state.entries.filter { $0.repeats != nil }
        let timeline = state.entries.filter { $0.repeats == nil && !$0.isRunning }.sorted { $0.start < $1.start }
        var index = 0
        var active: [Entry] = []
        var result = Self()
        while day < today && !Task.isCancelled {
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
                guard let entry = slice.entry else { continue }
                tracked += slice.minutes
                if !entry.assumed && !TimeLog.isFixed(entry, tree: tree) && !tree.isUnder(entry.category, CategoryTree.school)
                    && (entry.source == .you || entry.mark == .confirmed)
                    && (entry.taskId != nil || tree.isUnder(entry.category, CategoryTree.work)) {
                    work += slice.minutes
                }
            }
            result.record(waking: waking, tracked: tracked, activeWork: work, inCurrentMonth: day >= monthStart)
            day = range.end
        }
        return result
    }
}
