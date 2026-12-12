import Foundation

/// The log as instants: a `CheckIn` says something started or ended at a moment; it is never stored. `derive` feeds
/// the estimators that work on instants (`SleepEstimator`'s markers, `AppModel.recentCheckIns`).
public enum CheckIns {
    static func markerSource(_ s: EntrySource) -> MarkerSource {
        switch s {
        case .you, .calendar, .plan: return .manual
        case .sensor: return .inferred
        case .health: return .health
        }
    }

    /// The log as instants in `range`: a start at each entry's start and an end at its end (a running entry has no
    /// end yet). Only what happened: assumed time (classes, planned routines) is left out.
    public static func derive(_ entries: [Entry], tree: CategoryTree, in range: DateInterval, now: Date,
                              book: DayRuleBook = DayRuleBook(), calendar cal: Calendar) -> [CheckIn] {
        var out: [CheckIn] = []
        for d in Days.expand(entries.filter { $0.source != .plan }, in: range, now: now, book: book, calendar: cal)
        where !d.assumed && !d.isPlannedSession {
            let activity = d.entry.topics.first ?? MarkerParser.normalise(d.title).replacingOccurrences(of: " ", with: "_")
            let tc = tree.legacy(d.category)
            let src = markerSource(d.source)
            out.append(CheckIn(id: d.entry.id, at: d.start, phrase: d.title, activity: activity, category: tc, phase: .start, source: src))
            if !d.running { out.append(CheckIn(id: d.entry.id, at: d.end, phrase: d.title, activity: activity, category: tc, phase: .end, source: src)) }
        }
        return out.sorted { $0.at < $1.at }
    }
}

/// Planned study vs what you actually worked on (v1.2 step 9): the log is the answer, so a block is "worked" when
/// time of yours with that task was tracked around it, in any order.
public enum Sessions {
    public static func isWorked(_ b: PlannedBlock, entries: [Entry], now: Date) -> Bool {
        guard let task = b.itemId else { return false }
        return entries.contains { e in
            e.taskId == task && e.source != .plan && e.repeats == nil
                && !(e.source == .you && e.createdAt < e.start.addingTimeInterval(-60) && !e.marks.values.contains(.confirmed))
                && e.start < b.end.addingTimeInterval(2 * 3600) && (e.end ?? now) > b.start.addingTimeInterval(-30 * 60)
                && e.start <= now
        }
    }

    /// A planned session (an entry) that has time tracked on its task around it.
    public static func isWorked(_ p: Entry, entries: [Entry], now: Date) -> Bool {
        isWorked(PlannedBlock(id: p.id, kind: .work, start: p.start, end: p.end ?? now, title: p.title, itemId: p.taskId),
                 entries: entries, now: now)
    }

    /// v1.6 A6: time set aside for a task that nobody tracked: the planner's sessions and ones you (or the box) put at
    /// a time. Not running, not confirmed.
    public static func isUnworkedPlan(_ e: Entry) -> Bool {
        e.taskId != nil && e.repeats == nil && e.end != nil && !e.marks.values.contains(.confirmed)
            && (e.source == .plan || (e.source == .you && e.createdAt < e.start.addingTimeInterval(-60)))
    }

    /// Done or Clear: every untracked session of the task goes (past and future, whatever made it); tracked time stays.
    @discardableResult
    public static func clearPlanned(of task: UUID, in entries: inout [Entry]) -> Int {
        let before = entries.count
        entries.removeAll { $0.taskId == task && isUnworkedPlan($0) }
        return before - entries.count
    }

    /// Sessions you pinned to a time that ended in the last 36 hours and weren't worked on. v2.0 §5.4 #6: the
    /// queue's forecast isn't a session to miss; what a day asked is judged in minutes (`Accountability`).
    public static func pending(plan: Plan, entries: [Entry], now: Date) -> [PlannedBlock] {
        plan.blocks.filter { $0.isStudy && ($0.sourceId?.hasPrefix("entry:") ?? false) && $0.end <= now
            && $0.end > now.addingTimeInterval(-36 * 3600) && !isWorked($0, entries: entries, now: now) }
    }

    /// Blocks in the last two days that have time tracked on them (so no "how did it go?" nudge for them).
    public static func worked(plan: Plan, entries: [Entry], now: Date) -> Set<UUID> {
        Set(plan.blocks.filter { $0.isStudy && $0.start > now.addingTimeInterval(-2 * 86400) && isWorked($0, entries: entries, now: now) }.map(\.id))
    }

    /// The study block a running task session is on: the one for that task around now (or the next within 90 minutes).
    public static func block(for running: Entry?, in plan: Plan, now: Date) -> PlannedBlock? {
        guard let task = running?.taskId else { return nil }
        return plan.blocks.first { $0.itemId == task && $0.isStudy && $0.start <= now && $0.end > now }
            ?? plan.blocks.first { $0.itemId == task && $0.isStudy && $0.start > now && $0.start < now.addingTimeInterval(90 * 60) }
    }
}
