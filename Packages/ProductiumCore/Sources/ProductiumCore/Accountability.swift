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
    let workMinutes: Int
    let limitMinutes: Int

    init(_ day: Date, asked: [UUID: Int], entries: [Entry], items: [WorkItem], tree: CategoryTree,
         now: Date, book: DayRuleBook, calendar cal: Calendar) {
        let slices = TimeLog.past(.init(entries: entries, book: book), in: Days.dayInterval(day, cal),
                                  now: now, calendar: cal)
        self.slices = slices
        account = Accountability.account(day, asked: asked, slices: slices, items: items, now: now, calendar: cal)
        wakingMinutes = slices.filter { $0.entry == nil || !tree.isUnder($0.category, CategoryTree.sleep) }.reduce(0) { $0 + $1.minutes }
        untrackedMinutes = slices.filter(TimeLog.countsAsUntracked).reduce(0) { $0 + $1.minutes }
        var work = 0.0, limited = 0
        func isLimited(_ category: CategoryID, _ title: String) -> Bool {
            tree.group(category) == .unproductive || ["socialmedia", "scrolling"].contains(title.plainKey)
        }
        for slice in slices {
            guard let entry = slice.entry else { continue }
            if TimeLog.isWork(slice, tree: tree) {
                work += Double(slice.minutes) * TimeLog.focusWeight(entry.entry.focus)
            }
            if isLimited(slice.category, entry.title) { limited += slice.minutes }
        }
        limited += TimeLog.overlays(.init(entries: entries, book: book), in: Days.dayInterval(day, cal), now: now, calendar: cal)
            .filter { tree.group($0.entry.category) == .unproductive && !isLimited($0.over.category, $0.over.title) }
            .reduce(0) { $0 + $1.minutes }
        workMinutes = Int(work.rounded())
        limitMinutes = limited
    }
}

public enum Accountability {
    public static func day(_ day: Date, asked: [UUID: Int], entries: [Entry], items: [WorkItem], now: Date,
                           book: DayRuleBook = DayRuleBook(), calendar cal: Calendar) -> DayAccount {
        let slices = TimeLog.past(.init(entries: entries, book: book), in: Days.dayInterval(day, cal),
                                  now: now, calendar: cal)
        return account(day, asked: asked, slices: slices, items: items, now: now, calendar: cal)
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
        // A dropped task isn't a missed deadline; a done one without a time counts as on time.
        let due = items.filter { $0.due >= range.start && $0.due < range.end && $0.due <= now && $0.state != .dropped }
        let met = due.filter { $0.isDone && ($0.doneAt ?? $0.due) <= $0.due }.map(\.id)
        let missed = due.filter { !met.contains($0.id) }.map(\.id)
        return DayAccount(asked: askedTotal, did: didTotal, deferred: deferred, short: max(0, askedTotal - didTotal),
                          tasks: tasks, deadlinesMet: met, deadlinesMissed: missed)
    }

    /// What a day asked of each task, in minutes (v2.0 §5.4 #6): the day's share from the plan's budget, with what
    /// was recorded for it earlier (`dayPlans`). Days and plans from before budgets are read from their blocks.
    public static func asked(on day: Date, state: AppState, calendar cal: Calendar) -> [UUID: Int] {
        let key = DayKeys.key(day, cal)
        // An earlier ask never outgrows the task: shortening it ("1 hr") lowers today's ask too.
        let byId = Dictionary(state.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let earlier = (state.dayPlans[key] ?? [:]).reduce(into: [UUID: Int]()) { out, kv in
            guard let item = byId[kv.key], !item.isOpenEnded else { out[kv.key] = kv.value; return }
            out[kv.key] = min(kv.value, item.estimateMinutes)
        }
        if let budget = state.plan.budget(on: day, calendar: cal) { return earlier.merging(budget.asks, uniquingKeysWith: max) }
        guard state.plan.days == nil else { return earlier }
        return earlier.merging(asked(by: state.planHistory[key] ?? state.plan.blocks, on: day, calendar: cal), uniquingKeysWith: max)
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
/// - Work (40): productive time vs the plan's ask or the daily target.
/// - Deadlines (30): tasks due that day done by their due. None due: neutral.
/// - Scrolling: reaches the maximum penalty at twice the Limit ring's target.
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
    public static let maxScrollingPenalty = 30.0
    public var limitGoal = DayRings.defaultLimit
    var taskWorkMinutes: Int?

    public var tracked: Double { Self.trackedPoints * (wakingMinutes == 0 ? 0 : Double(wakingMinutes - untrackedMinutes) / Double(wakingMinutes)) }
    public var work: Double { Self.workPoints * min(1, Double(workMinutes) / Double(max(1, askedMinutes))) }
    public var deadlines: Double { Self.deadlinePoints * (deadlinesDue == 0 ? 0.5 : Double(deadlinesMet) / Double(deadlinesDue)) }
    public var scrolling: Double { -min(Self.maxScrollingPenalty, Self.maxScrollingPenalty * Double(scrollingMinutes) / (2 * Double(max(1, limitGoal)))) }
    public var onPlan: Double {
        let total = taskWorkMinutes ?? workMinutes
        return total == 0 ? 0 : Self.onPlanPoints * min(1, Double(onPlanMinutes) / Double(total))
    }
    public var score: Int { Int(max(0, min(100, tracked + work + deadlines + scrolling + onPlan)).rounded()) }

    public static func make(_ day: Date, asked: [UUID: Int], entries: [Entry], items: [WorkItem], tree: CategoryTree,
                            now: Date, book: DayRuleBook = DayRuleBook(), workTarget: Int = 60,
                            limit: Int = DayRings.defaultLimit, calendar cal: Calendar) -> DayScore {
        let day = DayAccountFacts(day, asked: asked, entries: entries, items: items, tree: tree, now: now, book: book,
                                  calendar: cal)
        let acct = day.account
        return DayScore(wakingMinutes: day.wakingMinutes, untrackedMinutes: day.untrackedMinutes, workMinutes: day.workMinutes,
                        askedMinutes: acct.asked > 0 ? acct.asked : max(1, workTarget),
                        deadlinesDue: acct.deadlinesMet.count + acct.deadlinesMissed.count,
                        deadlinesMet: acct.deadlinesMet.count, scrollingMinutes: day.limitMinutes,
                        onPlanMinutes: onPlan(day.slices, entries: entries), limitGoal: limit, taskWorkMinutes: acct.did)
    }

    public static func make(_ day: Date, state: AppState, now: Date, calendar cal: Calendar) -> DayScore {
        make(day, asked: Accountability.asked(on: day, state: state, calendar: cal), entries: state.entries,
             items: state.items, tree: state.categories, now: now, book: state.dayRules,
             workTarget: state.prefs.dailyWorkTarget ?? 60,
             limit: DayRings.limit(goals: state.goals, tree: state.categories), calendar: cal)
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
