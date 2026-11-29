import Foundation

// v1.2: did the day get done, and how good was it?
//
// Work: the planner spreads each task's time before its due date; that day's share is what the day asks for. Time
// counts for a task whenever you tracked it, in any order: doing tomorrow's essay instead of today's reading still
// counts as work done today. A day is only *short* when the total task time is less than it asked for.
//
// Deadlines: a task is *missed* only when its due time passes and it isn't done. Moving it ("reading tomorrow",
// "the brag sheet can be due tomorrow") isn't missing it; not finishing it by the due it ends up with is.

public struct TaskAccount: Hashable, Sendable {
    public var taskId: UUID
    public var asked: Int
    public var did: Int
    public var deferred: Bool
}

public struct DayAccount: Hashable, Sendable {
    /// Task minutes the day's plan asked for (deferred tasks left out) and task minutes you tracked.
    public var asked: Int
    public var did: Int
    public var deferred: Int
    /// Minutes the day asked for that weren't done on any task.
    public var short: Int
    public var tasks: [TaskAccount]
    /// Tasks due that day: done by their due, or not.
    public var deadlinesMet: [UUID]
    public var deadlinesMissed: [UUID]
    public var met: Bool { short == 0 }
    /// Tasks that were behind, named only when the day as a whole was short.
    public var behind: [UUID] { met ? [] : tasks.filter { !$0.deferred && $0.did < $0.asked }.map(\.taskId) }
}

struct DayAccountFacts {
    let slices: [LogSlice]
    let account: DayAccount
    let wakingMinutes: Int
    let untrackedMinutes: Int

    init(_ day: Date, asked: [UUID: Int], entries: [Entry], items: [WorkItem], tree: CategoryTree,
         now: Date, book: DayRuleBook, calendar cal: Calendar) {
        let slices = TimeLog.past(entries, in: Days.dayInterval(day, cal), now: now, book: book, calendar: cal)
        self.slices = slices
        account = Accountability.account(day, asked: asked, slices: slices, items: items, now: now, calendar: cal)
        wakingMinutes = slices.filter { $0.entry == nil || !tree.isUnder($0.category, CategoryTree.sleep) }.reduce(0) { $0 + $1.minutes }
        untrackedMinutes = slices.filter { $0.entry == nil }.reduce(0) { $0 + $1.minutes }
    }
}

public enum Accountability {
    public static func day(_ day: Date, asked: [UUID: Int], entries: [Entry], items: [WorkItem], now: Date,
                           book: DayRuleBook = DayRuleBook(), calendar cal: Calendar) -> DayAccount {
        account(day, asked: asked, slices: TimeLog.past(entries, in: Days.dayInterval(day, cal), now: now, book: book, calendar: cal),
                items: items, now: now, calendar: cal)
    }

    static func account(_ day: Date, asked: [UUID: Int], slices: [LogSlice], items: [WorkItem], now: Date,
                        calendar cal: Calendar) -> DayAccount {
        let range = Days.dayInterval(day, cal)
        var weighed: [UUID: Double] = [:]
        for s in slices { if let t = s.entry?.taskId { weighed[t, default: 0] += Double(s.minutes) * TimeLog.focusWeight(s.entry?.entry.focus) } }
        let did = weighed.mapValues { Int($0.rounded()) }
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var tasks: [TaskAccount] = []
        for id in Set(asked.keys).union(did.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
            let item = byId[id]
            var a = asked[id] ?? 0
            let d = did[id] ?? 0
            if let item, item.isDone, let at = item.doneAt, at < range.end { a = min(a, d) }
            let deferred = item?.notBefore.map { $0 >= range.end } ?? false
            tasks.append(TaskAccount(taskId: id, asked: a, did: d, deferred: deferred && d < a))
        }
        let askedTotal = tasks.filter { !$0.deferred }.reduce(0) { $0 + $1.asked }
        let didTotal = tasks.reduce(0) { $0 + $1.did }
        let deferred = tasks.filter(\.deferred).reduce(0) { $0 + $1.asked - $1.did }
        let due = items.filter { $0.due >= range.start && $0.due < range.end && $0.due <= now }
        let met = due.filter { $0.isDone && ($0.doneAt ?? .distantFuture) <= $0.due }.map(\.id)
        let missed = due.filter { !met.contains($0.id) }.map(\.id)
        return DayAccount(asked: askedTotal, did: didTotal, deferred: deferred, short: max(0, askedTotal - didTotal),
                          tasks: tasks, deadlinesMet: met, deadlinesMissed: missed)
    }

    public static func asked(on day: Date, state: AppState, calendar cal: Calendar) -> [UUID: Int] {
        let key = DayKeys.key(day, cal)
        let blocks = state.planHistory[key] ?? state.plan.blocks
        // An earlier ask never outgrows the task: shortening it ("1 hr") lowers today's ask too.
        let byId = Dictionary(state.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let earlier = (state.dayPlans[key] ?? [:]).reduce(into: [UUID: Int]()) { out, kv in
            guard let item = byId[kv.key] else { out[kv.key] = kv.value; return }
            let whole = Int((Double(item.estimateMinutes) * state.learned.estimateFactor(for: item.kind)).rounded(.up))
            out[kv.key] = min(kv.value, whole)
        }
        return earlier.merging(asked(by: blocks, on: day, calendar: cal), uniquingKeysWith: max)
    }

    /// What a day's plan asks for, per task.
    public static func asked(by plan: Plan, on day: Date, calendar cal: Calendar) -> [UUID: Int] {
        asked(by: plan.blocks, on: day, calendar: cal)
    }

    private static func asked(by blocks: [PlannedBlock], on day: Date, calendar cal: Calendar) -> [UUID: Int] {
        blocks.filter { $0.isStudy && cal.isDate($0.start, inSameDayAs: day) }
            .reduce(into: [UUID: Int]()) { if let id = $1.itemId { $0[id, default: 0] += $1.minutes } }
    }
}

/// The day's score, 0–100, from the four things v1.2 cares about. Shown with its parts, never alone, so it's
/// always clear what moved it; Review compares it with your usual (G.0a).
///
/// - Tracked (30): waking minutes accounted for (assumed time counts; Untracked doesn't).
/// - Work (40): task minutes done vs what the day asked for (any order). Nothing asked: full marks.
/// - Deadlines (30): tasks due that day done by their due. None due: full marks.
/// - Scrolling: minus 1 for every 6 minutes, at most minus 30.
/// - On plan (up to +5): the share of task work done inside that task's planned sessions (the score stays ≤ 100).
public struct DayScore: Hashable, Sendable {
    public var wakingMinutes: Int
    public var untrackedMinutes: Int
    public var workMinutes: Int
    public var askedMinutes: Int
    public var deadlinesDue: Int
    public var deadlinesMet: Int
    public var scrollingMinutes: Int
    public var onPlanMinutes = 0

    public static let trackedPoints = 30.0, workPoints = 40.0, deadlinePoints = 30.0, onPlanPoints = 5.0
    public static let scrollingMinutesPerPoint = 6.0, maxScrollingPenalty = 30.0

    public var tracked: Double { Self.trackedPoints * (wakingMinutes == 0 ? 1 : Double(wakingMinutes - untrackedMinutes) / Double(wakingMinutes)) }
    public var work: Double { Self.workPoints * (askedMinutes == 0 ? 1 : min(1, Double(workMinutes) / Double(askedMinutes))) }
    public var deadlines: Double { Self.deadlinePoints * (deadlinesDue == 0 ? 1 : Double(deadlinesMet) / Double(deadlinesDue)) }
    public var scrolling: Double { -min(Self.maxScrollingPenalty, Double(scrollingMinutes) / Self.scrollingMinutesPerPoint) }
    public var onPlan: Double { workMinutes == 0 ? 0 : Self.onPlanPoints * min(1, Double(onPlanMinutes) / Double(workMinutes)) }
    public var score: Int { Int(max(0, min(100, tracked + work + deadlines + scrolling + onPlan)).rounded()) }

    public static func make(_ day: Date, asked: [UUID: Int], entries: [Entry], items: [WorkItem], tree: CategoryTree,
                            now: Date, book: DayRuleBook = DayRuleBook(), calendar cal: Calendar) -> DayScore {
        let day = DayAccountFacts(day, asked: asked, entries: entries, items: items, tree: tree, now: now, book: book, calendar: cal)
        let acct = day.account
        let scrolling = day.slices.filter { $0.entry.map { tree.isUnder($0.category, CategoryTree.scrolling) } ?? false }.reduce(0) { $0 + $1.minutes }
        return DayScore(wakingMinutes: day.wakingMinutes, untrackedMinutes: day.untrackedMinutes, workMinutes: acct.did,
                        askedMinutes: acct.asked, deadlinesDue: acct.deadlinesMet.count + acct.deadlinesMissed.count,
                        deadlinesMet: acct.deadlinesMet.count, scrollingMinutes: scrolling,
                        onPlanMinutes: onPlan(day.slices, entries: entries))
    }

    /// Task minutes tracked inside a planned session of the same task (set ahead by the planner or by you).
    static func onPlan(_ slices: [LogSlice], entries: [Entry]) -> Int {
        let sessions = entries.filter { e in
            e.taskId != nil && e.end != nil && (e.source == .plan || (e.source == .you && e.createdAt < e.start.addingTimeInterval(-60)))
        }
        var seconds = 0.0
        for s in slices {
            guard let e = s.entry, let task = e.taskId, e.source == .you, !e.isPlannedSession else { continue }
            let windows = sessions.filter { $0.taskId == task && $0.id != e.entry.id }
                .map { (max($0.start, s.start), min($0.end ?? $0.start, s.end)) }.filter { $0.0 < $0.1 }.sorted { $0.0 < $1.0 }
            var covered = s.start
            for (a, b) in windows where b > covered {
                seconds += b.timeIntervalSince(max(a, covered)) * TimeLog.focusWeight(e.entry.focus)
                covered = b
            }
        }
        return Int((seconds / 60).rounded())
    }
}
