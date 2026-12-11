import Foundation

// Questions the views ask of the state, answered once here so Today, Schedule, Tasks and Review agree.

public extension Goals {
    /// Closed untracked stretches today from 6:00 (the one running up to now is the Now card's question).
    static func closedGaps(_ slices: [LogSlice], now: Date, calendar cal: Calendar) -> [LogSlice] {
        let from = Days.dayInterval(now, cal).start.addingTimeInterval(6 * 3600)
        return gaps(slices).filter { $0.start >= from && $0.end < now.addingTimeInterval(-60) }
    }
}

/// A goal in force, how it's going, and for a daily one the days of this week it was met.
public struct GoalSummary: Sendable {
    public var goal: Goal
    public var progress: GoalProgress
    public var daysMet: Int?
    public var days: Int
}

/// What a task's row needs from the log: its steps, minutes left and minutes logged.
public struct TaskRowFacts: Sendable {
    public var steps: [WorkItem]
    public var left: Int
    public var logged: Int
}

/// Something to fill an untracked stretch with: a category's name or what you logged under it.
public struct GapActivity: Hashable, Sendable {
    public let name: String
    public let category: CategoryID
}

/// A top-level category and what can fill a stretch under it.
public struct GapActivityGroup: Sendable {
    public let root: CategoryNode
    public let activities: [GapActivity]
}

public extension TaskBoard {
    /// Every task's row facts from one pass over items and entries.
    static func rowFacts(items: [WorkItem], entries: [Entry], now: Date) -> [UUID: TaskRowFacts] {
        let steps = Dictionary(grouping: items.filter { $0.parentId != nil }, by: { $0.parentId! })
        let byTask = Dictionary(grouping: entries.filter { $0.taskId != nil }, by: { $0.taskId! })
        var out: [UUID: TaskRowFacts] = [:]
        for item in items {
            let s = steps[item.id] ?? []
            let own = byTask[item.id] ?? []
            let all = own + s.flatMap { byTask[$0.id] ?? [] }
            out[item.id] = TaskRowFacts(steps: s, left: minutesLeft(item, steps: s, factor: 1, entries: all, now: now),
                                        logged: TaskProgress.logged(item.id, entries: own, now: now))
        }
        return out
    }
}

public extension AppState {
    func isSchoolDay(_ day: Date, calendar cal: Calendar) -> Bool {
        Days.isSchoolDay(day, entries: entries, tree: categories, prefs: prefs, book: dayRules, calendar: cal)
    }

    /// Assumed time in `slices` to confirm, oldest first. `day` (default: `now`) decides whether school is fixed.
    func confirmationQueue(_ slices: [LogSlice], now: Date, on day: Date? = nil, calendar cal: Calendar) -> [DayEntry] {
        TimeLog.confirmationQueue(slices, now: now, tree: categories, schoolDay: isSchoolDay(day ?? now, calendar: cal))
    }

    /// Study minutes still planned today for these tasks (a session under way counts in full).
    func studyMinutesLeftToday(for ids: Set<UUID>, now: Date, calendar cal: Calendar) -> Int {
        let end = Days.dayInterval(now, cal).end
        return plan.blocks.filter { $0.isStudy && $0.end > now && $0.start < end && $0.itemId.map(ids.contains) == true }
            .reduce(0) { $0 + $1.minutes }
    }

    /// Open tasks (not steps) due on `day`.
    func openTasksDue(on day: Date, calendar cal: Calendar) -> [WorkItem] {
        items.filter { $0.isOpen && $0.parentId == nil && cal.isDate($0.due, inSameDayAs: day) }
    }

    /// The days of this calendar week up to today that the log covers (from `trackingSince`).
    func trackedDaysThisWeek(now: Date, calendar cal: Calendar) -> [Date] {
        let first = cal.startOfDay(for: trackingSince ?? now)
        return Metrics.range(.week, now: now, calendar: cal).current.filter { $0 >= first }
    }

    func goalProgress(_ g: Goal, now: Date, calendar cal: Calendar) -> GoalProgress {
        let r = Goals.range(g.period, now: now, calendar: cal)
        return Goals.progress(g, entries: entries, tree: categories, items: items, now: now, book: dayRules,
                              homeArrivals: homeArrivals(in: r), calendar: cal)
    }

    /// Starting goals from the last 14 days (`Goals.suggest`).
    func suggestedGoals(now: Date, calendar cal: Calendar) -> [Goal] {
        let from = cal.date(byAdding: .day, value: -14, to: cal.startOfDay(for: now)) ?? now
        return Goals.suggest(entries: entries, tree: categories, existing: goals, now: now, book: dayRules,
                             homeArrivals: homeArrivals(in: DateInterval(start: from, end: now)), calendar: cal)
    }

    /// The goals in force, each with its progress and, for a daily goal, how many days this week it was met.
    func goalSummaries(now: Date, calendar cal: Calendar) -> [GoalSummary] {
        let week = trackedDaysThisWeek(now: now, calendar: cal)
        let arrivals = homeArrivals(in: DateInterval(start: min(week.first ?? now, now), end: now))
        return Goals.all(goals).map { g in
            let met = g.period == .day
                ? Goals.daysMet(g, days: week, entries: entries, tree: categories, items: items, now: now, book: dayRules,
                                homeArrivals: arrivals, calendar: cal)
                : nil
            return GoalSummary(goal: g, progress: goalProgress(g, now: now, calendar: cal), daysMet: met, days: week.count)
        }
    }

    /// Per top-level category: its categories' names and what you've logged under it, most recent first, each once.
    func gapActivities() -> [GapActivityGroup] {
        let tree = categories
        let history = quickStarts.live.map { GapActivity(name: $0.title, category: $0.category) }
            + entries.reversed().filter { $0.source != .plan }.map { GapActivity(name: $0.title, category: $0.category) }
        return tree.children(nil).map { root in
            var seen: Set<String> = []
            let logged = history.filter { tree.isUnder($0.category, root.id) }
            let nodes = tree.nodes.filter { tree.isUnder($0.id, root.id) }.map { GapActivity(name: $0.name, category: $0.id) }
            return GapActivityGroup(root: root, activities: (logged + nodes).filter { seen.insert(CategoryRules.key($0.name)).inserted })
        }
    }
}
