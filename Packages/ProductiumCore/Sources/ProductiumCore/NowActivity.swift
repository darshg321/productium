import Foundation

// v2.1 §8: no Live Activity is the normal state. One shows only while it changes what you'd do in the next minutes,
// the first that applies of: a work session running (with its XP so far) > paused > a class ending into free time
// with work left > leaving for school > bedtime > Free Now. Buttons are actions the app's LiveActivityIntent runs.
// iOS starts an activity only from the app or an intent, so each of these is also a push (`NudgePlanner`); a card
// that ends at a known time carries the card to show after it (`then`, shown once the content is stale).

public enum NowKind: String, Codable, Sendable {
    case running, paused, classEnding, leave, bedtime, freeNow
}

public struct NowButton: Codable, Hashable, Sendable {
    /// What the intent does: a `NowAction`'s `raw` (`stop`, or `<verb>:<argument>`).
    public var action: String
    public var label: String
    public var symbol: String?

    public init(_ action: String, _ label: String, _ symbol: String? = nil) {
        self.action = action
        self.label = label
        self.symbol = symbol
    }
}

public struct NowCard: Codable, Hashable, Sendable {
    public var kind: NowKind
    public var title: String
    public var subtitle: String?
    /// The timer's start: the running entry.
    public var since: Date?
    public var buttons: [NowButton]
    /// A countdown's end: the session's share of the queue, the class, leaving, bedtime.
    public var ends: Date?
    /// v1.6 C2: a task's first step and due day ("First: outline · due Thu Nov 26").
    public var detail: String?
    /// v2.1 §6.2: today's XP before this session and the daily goal; the session's minutes add to it live.
    public var xpBefore: Int?
    public var xpGoal: Int?

    public init(kind: NowKind, title: String, subtitle: String? = nil, since: Date? = nil, buttons: [NowButton] = [],
                ends: Date? = nil) {
        self.ends = ends
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.since = since
        self.buttons = buttons
    }
}

public struct NowState: Hashable, Sendable {
    public var card: NowCard
    public var then: NowCard?
    /// When `card` stops being true and `then` shows.
    public var until: Date?
}

public struct NowInput {
    public var now: Date
    public var calendar: Calendar
    public var entries: [Entry]
    public var plan: Plan
    public var items: [WorkItem]
    public var book: DayRuleBook
    public var tree: CategoryTree
    public var prompts: PromptSettings
    public var goalLine: String?
    /// v1.6 C1: a paused session, and a resumed session's countdown end.
    public var paused: PausedSession?
    public var resumedEnds: Date?
    public var schoolDay: Bool
    /// v2.1 §6.2: today's XP (`Levels.today`) and the daily goal.
    public var xpToday: Int
    public var xpGoal: Int

    public init(now: Date, calendar: Calendar, entries: [Entry], plan: Plan, items: [WorkItem], book: DayRuleBook = DayRuleBook(),
                tree: CategoryTree, prompts: PromptSettings = PromptSettings(), goalLine: String? = nil, paused: PausedSession? = nil,
                resumedEnds: Date? = nil, schoolDay: Bool = false, xpToday: Int = 0, xpGoal: Int = DailyGoal.standard) {
        self.now = now
        self.calendar = calendar
        self.entries = entries
        self.plan = plan
        self.items = items
        self.book = book
        self.tree = tree
        self.prompts = prompts
        self.goalLine = goalLine
        self.paused = paused
        self.resumedEnds = resumedEnds
        self.schoolDay = schoolDay
        self.xpToday = xpToday
        self.xpGoal = xpGoal
    }
}

public enum NowActivity {
    /// How close the end of a class, leaving and bedtime must be for their card.
    public static let classEndingWithin: TimeInterval = 10 * 60
    public static let leaveWithin: TimeInterval = 20 * 60
    public static let bedtimeWithin: TimeInterval = 30 * 60
    /// How long Free Now stays after the free window opens.
    public static let freeNowFor: TimeInterval = 15 * 60
    /// The shortest free stretch after a class worth a card.
    public static let freeAtLeast = 15

    /// The state that wins now (nil: no activity, the normal state).
    public static func make(_ x: NowInput) -> NowState? {
        runningState(x) ?? pausedState(x) ?? classEndingState(x) ?? leaveState(x) ?? bedtimeState(x) ?? freeNowState(x)
    }

    static func hm(_ t: Date, _ x: NowInput) -> String { TimeText.clock(t, x.calendar) }

    static func shows(_ k: PromptKind, _ x: NowInput) -> Bool { x.prompts[k] != .off }

    /// Work: a task's session, or productive time that isn't school.
    static func isWork(_ e: Entry, _ x: NowInput) -> Bool {
        e.taskId != nil || (x.tree.group(e.category) == .productive && !x.tree.isUnder(e.category, CategoryTree.school))
    }

    static func runningState(_ x: NowInput) -> NowState? {
        guard let r = TimeLog.running(x.entries), isWork(r, x) else { return nil }
        var card: NowCard
        if let task = r.taskId, let item = x.items.first(where: { $0.id == task && $0.isOpen }) {
            card = session(r, item: item, x)
            if let e = x.resumedEnds, e > x.now { card.ends = e }
        } else {
            card = NowCard(kind: .running, title: r.title, subtitle: x.goalLine ?? x.tree.pathText(r.category), since: r.start,
                           buttons: [NowButton(NowAction(.pause), "Pause", "pause.fill"), NowButton(NowAction(.stop), "Stop", "stop.fill")])
        }
        let today = x.calendar.startOfDay(for: x.now)
        let sofar = Int(x.now.timeIntervalSince(max(r.start, today)) / 60)
        card.xpBefore = max(0, x.xpToday - sofar)
        card.xpGoal = x.xpGoal
        return NowState(card: card)
    }

    static func pausedState(_ x: NowInput) -> NowState? {
        guard let p = x.paused else { return nil }
        return NowState(card: NowCard(kind: .paused, title: "Paused: \(p.title)", subtitle: "Paused at \(hm(p.pausedAt, x))",
                                      buttons: [NowButton(NowAction(.resume), "Resume", "play.fill"),
                                                NowButton(NowAction(.stop), "Stop", "stop.fill")]))
    }

    /// "Chem ends in 8 min → Free 1 h 10 · top item: outline", with Start; Free Now after it.
    static func classEndingState(_ x: NowInput) -> NowState? {
        guard shows(.sessionStart, x), let top = topItem(x) else { return nil }
        let window = DateInterval(start: x.now, duration: 60)
        guard let fixed = Days.expand(x.entries, in: window, now: x.now, book: x.book, calendar: x.calendar)
            .filter({ $0.start <= x.now && $0.end > x.now && TimeLog.isFixed($0, tree: x.tree, schoolDay: x.schoolDay) })
            .max(by: { $0.end < $1.end }),
              fixed.end.timeIntervalSince(x.now) <= classEndingWithin else { return nil }
        let freeEnd = [fixedRun(after: fixed.end, x)?.start, bedtime(after: fixed.end, x), Days.dayInterval(x.now, x.calendar).end]
            .compactMap { $0 }.min() ?? fixed.end
        let free = Int(freeEnd.timeIntervalSince(fixed.end) / 60)
        guard free >= freeAtLeast else { return nil }
        let left = max(1, Int(fixed.end.timeIntervalSince(x.now) / 60 + 0.5))
        let card = NowCard(kind: .classEnding, title: "\(fixed.title) ends in \(left) min",
                           subtitle: "Free \(Levels.hours(free)) · top item: \(top.title)", buttons: [startButton(top)], ends: fixed.end)
        return NowState(card: card, then: freeNowCard(top, x), until: fixed.end)
    }

    /// v1.6 C3: in the 20 minutes before leaving for school, a countdown to it.
    static func leaveState(_ x: NowInput) -> NowState? {
        guard shows(.leave, x), let leave = x.plan.wakePlans.compactMap(\.leaveBy)
            .filter({ $0 > x.now && $0.timeIntervalSince(x.now) <= leaveWithin }).min() else { return nil }
        return NowState(card: NowCard(kind: .leave, title: "Leave at \(hm(leave, x))", subtitle: "Time to go to school", ends: leave),
                        until: leave)
    }

    /// In the 30 minutes before the planned bedtime, a countdown to it.
    static func bedtimeState(_ x: NowInput) -> NowState? {
        guard shows(.bedtime, x), let bed = bedtime(after: x.now, x), bed.timeIntervalSince(x.now) <= bedtimeWithin else { return nil }
        return NowState(card: NowCard(kind: .bedtime, title: "In bed by \(hm(bed, x))", subtitle: "Wind down", ends: bed), until: bed)
    }

    /// Free Now in place of its push: for 15 minutes after a free window opens with work left and nothing running.
    static func freeNowState(_ x: NowInput) -> NowState? {
        guard shows(.sessionStart, x), let top = topItem(x),
              let window = NudgePlanner.queueForecast(x.plan, now: x.now, calendar: x.calendar).first,
              window.start <= x.now, x.now < window.start.addingTimeInterval(freeNowFor) else { return nil }
        return NowState(card: freeNowCard(top, x), until: window.start.addingTimeInterval(freeNowFor))
    }

    static func freeNowCard(_ top: QueueItem, _ x: NowInput) -> NowCard {
        NowCard(kind: .freeNow, title: "Free now: \(top.title)", subtitle: "\(minutesLabel(top.minutes, .long)) in the queue",
                buttons: [startButton(top)])
    }

    /// The top of today's queue while work is left.
    static func topItem(_ x: NowInput) -> QueueItem? {
        guard let today = x.plan.budget(on: x.now, calendar: x.calendar), today.left > 0 else { return nil }
        return today.queue.first
    }

    static func startButton(_ q: QueueItem) -> NowButton { NowButton(NowAction(.task, q.itemId.uuidString), "Start", "play.fill") }

    /// The next planned bedtime after `t`, today or tonight.
    static func bedtime(after t: Date, _ x: NowInput) -> Date? {
        x.plan.blocks.filter { $0.kind == .sleep && $0.start > t && $0.start.timeIntervalSince(t) < 18 * 3600 }.map(\.start).min()
    }

    /// The next fixed time (classes, calendar events) starting at or after `t` today.
    static func fixedRun(after t: Date, _ x: NowInput) -> DayEntry? {
        let day = Days.dayInterval(t, x.calendar)
        guard day.end > t else { return nil }
        return Days.expand(x.entries, in: DateInterval(start: t, end: day.end), now: x.now, book: x.book, calendar: x.calendar)
            .filter { $0.start >= t && TimeLog.isFixed($0, tree: x.tree, schoolDay: x.schoolDay) }
            .min { $0.start < $1.start }
    }

    /// v1.5 D1: a task session: a countdown to its share of today's queue, what's next, and Pause / Done / Stop.
    static func session(_ r: Entry, item: WorkItem, _ x: NowInput) -> NowCard {
        let budget = x.plan.budget(on: x.now, calendar: x.calendar)
        let done = TaskProgress.loggedToday(item.id, entries: x.entries, now: x.now, calendar: x.calendar)
        let sofar = Int(x.now.timeIntervalSince(max(r.start, x.calendar.startOfDay(for: x.now))) / 60)
        let left = (budget?.asks[item.id] ?? 0) - (done - sofar)
        let next = budget?.queue.first { $0.itemId != item.id }?.title
        let progress = (budget?.asks[item.id]).map { "\(done) of \($0) min today" }
        let subtitle = [progress, next.map { "then \($0)" }].compactMap { $0 }.joined(separator: " · ")
        var card = NowCard(kind: .running, title: r.title, subtitle: subtitle.isEmpty ? x.goalLine : subtitle, since: r.start,
                           buttons: [NowButton(NowAction(.pause), "Pause", "pause.fill"),
                                     NowButton(NowAction(.done, item.id.uuidString), "Done", "checkmark"),
                                     NowButton(NowAction(.stop), "Stop", "stop.fill")],
                           ends: left > 0 ? r.start.addingTimeInterval(Double(left) * 60) : nil)
        let due = DateFormatter.local("EEE MMM d", x.calendar).string(from: item.due)
        card.detail = [item.firstStep.map { "First: \($0)" }, item.isRequired ? "due \(due)" : nil].compactMap { $0 }.joined(separator: " · ")
        if card.detail?.isEmpty == true { card.detail = nil }
        return card
    }
}
