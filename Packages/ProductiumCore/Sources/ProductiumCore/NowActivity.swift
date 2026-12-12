import Foundation

// One "Now" Live Activity, always there, as the main prompt. Its state is the first that applies of running > paused >
// question > automatic log > untracked > assumed > leave for school > up next. A prompt kind shows here only when its
// severity is Live Activity; otherwise it's a notification. Buttons are actions the app's LiveActivityIntent runs.
// A Live Activity can't update itself without a push, so a card that ends at a known time (assumed School until 15:00,
// a session at 19:00) carries the card to show after it (`then`, shown once the content is stale).

public enum NowKind: String, Codable, Sendable {
    case running, paused, question, untracked, assumed, upNext
    /// v1.8: something logged automatically (a walk, a commute, app use) that's going on or just ended: Delete · Keep.
    case auto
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
    /// The timer's start: the running entry, or the start of the untracked stretch.
    public var since: Date?
    public var buttons: [NowButton]
    /// "Other" opens the box (untracked) or the app.
    public var other: Bool
    /// v1.5 D1: a task session's planned end; the timer counts down to it.
    public var ends: Date?
    /// v1.6 C2: a task's first step and due day ("First: outline · due Thu Nov 26").
    public var detail: String?
    /// v1.7.6: mood buttons in place of the rings (no mood logged for a while).
    public var mood = false
    /// v1.7.6: a second row of things to start (switching from what's running, or starting during class).
    public var starts: [NowButton] = []

    public init(kind: NowKind, title: String, subtitle: String? = nil, since: Date? = nil, buttons: [NowButton] = [], other: Bool = false,
                ends: Date? = nil) {
        self.ends = ends
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.since = since
        self.buttons = buttons
        self.other = other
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
    public var question: Inference?
    /// The likeliest tiles now (A3), for "What are you doing?".
    public var tiles: [QuickStart]
    /// The whole start row (pinned first), for the cards' second row of starts. Empty: `tiles`.
    public var startRow: [QuickStart] = []
    public var prompts: PromptSettings
    public var goalLine: String?
    /// v1.6 C1: a paused session, and a resumed session's countdown end.
    public var paused: PausedSession?
    public var resumedEnds: Date?
    public var schoolDay: Bool
    /// When a mood was last logged (nil: never).
    public var lastMood: Date?

    public init(now: Date, calendar: Calendar, entries: [Entry], plan: Plan, items: [WorkItem], book: DayRuleBook = DayRuleBook(),
                tree: CategoryTree, question: Inference? = nil, tiles: [QuickStart] = [], prompts: PromptSettings = PromptSettings(),
                goalLine: String? = nil, paused: PausedSession? = nil, resumedEnds: Date? = nil, schoolDay: Bool = false,
                lastMood: Date? = nil) {
        self.lastMood = lastMood
        self.paused = paused
        self.schoolDay = schoolDay
        self.resumedEnds = resumedEnds
        self.now = now
        self.calendar = calendar
        self.entries = entries
        self.plan = plan
        self.items = items
        self.book = book
        self.tree = tree
        self.question = question
        self.tiles = tiles
        self.prompts = prompts
        self.goalLine = goalLine
    }
}

public enum NowActivity {
    /// The shortest untracked stretch worth asking about live.
    public static let untrackedAfter = 10

    /// How long after a logged mood the card asks again.
    public static let moodEvery: TimeInterval = 4 * 3600

    /// The state that wins now (nil: nothing to show, e.g. asleep with nothing planned).
    public static func make(_ x: NowInput) -> NowState? {
        guard var state = card(x) else { return nil }
        let moodDue = !quiet(x.now, x) && (x.lastMood.map { x.now.timeIntervalSince($0) >= moodEvery } ?? true)
        controls(&state.card, moodDue: moodDue, x)
        if var then = state.then {
            controls(&then, moodDue: moodDue, x)
            state.then = then
        }
        return state
    }

    /// One row of controls at most: the card's own buttons, else mood (none logged lately), else starts.
    static func controls(_ card: inout NowCard, moodDue: Bool, _ x: NowInput) {
        guard card.buttons.isEmpty else { return }
        if moodDue && ![.running, .question].contains(card.kind) { card.mood = true } else { card.starts = starts(for: card, x) }
    }

    /// How many starts fit in the row.
    public static let startsShown = 3

    /// Productive tiles to start from the card (v1.7.6: only productive things are suggested), other than what's running
    /// and what its own buttons already start.
    static func starts(for card: NowCard, _ x: NowInput) -> [NowButton] {
        guard ![.question, .untracked].contains(card.kind) else { return [] }
        let running = TimeLog.running(x.entries).map { CategoryRules.key($0.title) }
        let shown = Set(card.buttons.map(\.action))
        var seen = Set<String>()
        return (x.startRow.isEmpty ? x.tiles : x.startRow)
            .filter { x.tree.group($0.category) == .productive && $0.key != running && !shown.contains(NowAction(.start, $0.title).raw)
                && seen.insert($0.key).inserted }
            .prefix(startsShown).map { NowButton(NowAction(.start, $0.title), $0.title, $0.symbol) }
    }

    static func card(_ x: NowInput) -> NowState? {
        if let s = runningState(x) ?? pausedState(x) ?? questionState(x) ?? automaticState(x) { return s }
        let urgent = nextTask(x, besides: upNext(x)?.itemId)
        let assumed = currentAssumed(x)
        if let s = untrackedState(x, assumed: assumed, urgent: urgent) ?? assumedState(x, assumed, urgent: urgent) { return s }
        return leaveState(x) ?? upNextState(x)
    }

    static func hm(_ t: Date, _ x: NowInput) -> String { TimeText.clock(t, x.calendar) }

    static func on(_ k: PromptKind, _ x: NowInput) -> Bool { x.prompts[k] == .liveActivity }

    static func runningState(_ x: NowInput) -> NowState? {
        guard let r = TimeLog.running(x.entries) else { return nil }
        if let task = r.taskId, x.items.contains(where: { $0.id == task && $0.isOpen }) {
            var s = session(r, task: task, x) { hm($0, x) }
            if let e = x.resumedEnds, e > x.now { s.card.ends = e }
            return s
        }
        return NowState(card: NowCard(kind: .running, title: r.title, subtitle: x.goalLine ?? x.tree.pathText(r.category),
                                      since: r.start, buttons: [NowButton(NowAction(.pause), "Pause", "pause.fill"),
                                                                NowButton(NowAction(.stop), "Stop", "stop.fill")], other: true))
    }

    static func pausedState(_ x: NowInput) -> NowState? {
        guard let p = x.paused else { return nil }
        return NowState(card: NowCard(kind: .paused, title: "Paused: \(p.title)", subtitle: "Paused at \(hm(p.pausedAt, x))",
                                      buttons: [NowButton(NowAction(.resume), "Resume", "play.fill"),
                                                NowButton(NowAction(.stop), "Stop", "stop.fill")]))
    }

    static func questionState(_ x: NowInput) -> NowState? {
        guard on(.questions, x), let q = x.question, q.isToday(x.now, x.calendar), let text = q.question else { return nil }
        var buttons = q.answers.filter { $0.plainKey != "somethingelse" }.prefix(3).map { NowButton(.answer(q.id, $0), $0) }
        if buttons.count < 2 { buttons.append(NowButton(.answer(q.id, "No"), "No")) }
        let question = NowCard(kind: .question, title: text, subtitle: q.evidence.first, buttons: buttons, other: true)
        return NowState(card: question, then: NowCard(kind: .upNext, title: "Productium", buttons: []),
                        until: Days.dayInterval(x.now, x.calendar).end)
    }

    static func automaticState(_ x: NowInput) -> NowState? {
        guard let a = automatic(x) else { return nil }
        let span = a.end > x.now.addingTimeInterval(-60) ? "since \(hm(a.start, x))"
            : "\(hm(a.start, x))–\(hm(a.end, x))"
        let card = NowCard(kind: .auto, title: a.title, subtitle: "Logged automatically · \(span)", since: a.start,
                           buttons: [NowButton(NowAction(.no, a.ref), "Delete", "trash"), NowButton(NowAction(.yes, a.ref), "Keep", "checkmark")])
        return NowState(card: card, until: a.end.addingTimeInterval(autoShownFor))
    }

    static func untrackedCard(since: Date, urgent: WorkItem?, _ x: NowInput) -> NowCard {
        NowCard(kind: .untracked, title: "What are you doing?", subtitle: "Untracked since \(hm(since, x))", since: since,
                buttons: (urgent.map { [taskButton($0)] } ?? [])
                    + x.tiles.prefix(startsShown - (urgent == nil ? 0 : 1)).map { NowButton(NowAction(.start, $0.title), $0.title, $0.symbol) },
                other: true)
    }

    /// v1.7.4: the Live Activity can't update itself, so the card after this one is the next class when it follows
    /// on, never "What are you doing?" in the middle of class.
    static func fixedCard(_ run: FixedRun, urgent: WorkItem?, _ x: NowInput) -> NowCard {
        NowCard(kind: .assumed, title: run.count > 1 ? "\(run.first.title), then more until \(hm(run.end, x))"
                                                    : "\(run.first.title) until \(hm(run.end, x))",
                subtitle: x.tree.pathText(run.first.category), buttons: urgent.map { [taskButton($0)] } ?? [])
    }

    static func untrackedState(_ x: NowInput, assumed: DayEntry?, urgent: WorkItem?) -> NowState? {
        guard on(.untracked, x), let since = untrackedSince(x), assumed == nil else { return nil }
        if let next = fixedRun(after: x.now, x) {
            return NowState(card: untrackedCard(since: since, urgent: urgent, x), then: fixedCard(next, urgent: urgent, x),
                            until: next.first.start)
        }
        return NowState(card: untrackedCard(since: since, urgent: urgent, x))
    }

    static func assumedState(_ x: NowInput, _ assumed: DayEntry?, urgent: WorkItem?) -> NowState? {
        guard on(.assumed, x), let a = assumed else { return nil }
        // v1.6 E4: fixed time (classes, calendar events) counts as happened; it's shown, not asked about.
        let fixed = TimeLog.isFixed(a, tree: x.tree, schoolDay: x.schoolDay)
        let card = fixed
            ? NowCard(kind: .assumed, title: "\(a.title) until \(hm(a.end, x))", subtitle: x.tree.pathText(a.category),
                      buttons: urgent.map { [taskButton($0)] } ?? [])
            : NowCard(kind: .assumed, title: "Still at \(a.title) until \(hm(a.end, x))?", subtitle: x.tree.pathText(a.category),
                      buttons: [NowButton(NowAction(.yes, a.ref), "Yes", "checkmark"), NowButton(NowAction(.no, a.ref), "No", "xmark")])
        if let next = fixedRun(after: a.end, x, within: Double(untrackedAfter) * 60) {
            return NowState(card: card, then: fixedCard(next, urgent: urgent, x), until: a.end)
        }
        let then = on(.untracked, x) && !quiet(a.end, x) ? untrackedCard(since: a.end, urgent: urgent, x) : nil
        return NowState(card: card, then: then, until: a.end)
    }

    /// v1.6 C3: in the 30 minutes before leaving for school, the card counts down to it (instead of notifications).
    static func leaveState(_ x: NowInput) -> NowState? {
        guard let leave = x.plan.wakePlans.compactMap(\.leaveBy).filter({ $0 > x.now && $0.timeIntervalSince(x.now) <= 30 * 60 }).min()
        else { return nil }
        let card = NowCard(kind: .upNext, title: "Leave at \(hm(leave, x))", subtitle: "Time to go to school",
                           buttons: x.tiles.first { $0.category == CategoryTree.travel || x.tree.isUnder($0.category, CategoryTree.travel) }
                               .map { [NowButton(NowAction(.start, $0.title), $0.title, $0.symbol)] } ?? [], ends: leave)
        return NowState(card: card, until: leave)
    }

    static func upNextState(_ x: NowInput) -> NowState? {
        guard let b = upNext(x) else { return nil }
        let title = b.itemId.flatMap { id in x.items.first { $0.id == id }?.title } ?? b.title
        // v1.6 C5: the planned session, or the next most urgent task instead.
        let instead = nextTask(x, besides: b.itemId).map { [taskButton($0)] } ?? []
        // v2.0 D1: only a session you pinned has a clock time; the queue's next item is a forecast.
        let pinned = b.sourceId?.hasPrefix("entry:") ?? false
        let card = NowCard(kind: .upNext, title: "\(title) · \(minutesLabel(b.minutes))" + (pinned ? " at \(hm(b.start, x))" : ""),
                           subtitle: "Up next",
                           buttons: (b.itemId.map { [NowButton(NowAction(.task, $0.uuidString), "Start", "play.fill")] } ?? []) + instead)
        return NowState(card: card, until: b.end)
    }

    struct FixedRun {
        var first: DayEntry
        var end: Date
        var count: Int
    }

    /// v1.7.4: the next fixed time (classes, calendar events) starting after `t` today (within `within` of it when
    /// given), and where its run of back-to-back fixed time ends.
    static func fixedRun(after t: Date, _ x: NowInput, within: TimeInterval? = nil) -> FixedRun? {
        let day = Days.dayInterval(t, x.calendar)
        guard day.end > t else { return nil }
        let gap = Double(untrackedAfter) * 60
        let fixed = Days.expand(x.entries, in: DateInterval(start: t, end: day.end), now: x.now, book: x.book, calendar: x.calendar)
            .filter { $0.start >= t && TimeLog.isFixed($0, tree: x.tree, schoolDay: x.schoolDay) }
            .sorted { $0.start < $1.start }
        guard let first = fixed.first, first.start <= t.addingTimeInterval(within ?? day.end.timeIntervalSince(t)) else { return nil }
        var run = FixedRun(first: first, end: first.end, count: 1)
        for o in fixed.dropFirst() {
            guard o.start <= run.end.addingTimeInterval(gap) else { break }
            if o.end > run.end { run.end = o.end; run.count += 1 }
        }
        return run
    }

    /// The open task that needs work soonest (it has planned time ahead), other than `besides`.
    static func nextTask(_ x: NowInput, besides: UUID?) -> WorkItem? {
        let planned = Set(x.plan.blocks.filter { $0.isStudy && $0.end > x.now }.compactMap(\.itemId))
        return x.items.filter { $0.isOpen && $0.id != besides && planned.contains($0.id) }.min { $0.due < $1.due }
    }

    static func taskButton(_ t: WorkItem) -> NowButton {
        let short = t.title.count > 18 ? String(t.title.prefix(17)).trimmingCharacters(in: .whitespaces) + "…" : t.title
        return NowButton(NowAction(.task, t.id.uuidString), short, "play")
    }

    /// v1.5 D1: a task session carries its countdown, what's next, and Done / +15 / Stop.
    static func session(_ r: Entry, task: UUID, _ x: NowInput, _ hm: (Date) -> String) -> NowState {
        let block = x.plan.blocks.filter { $0.itemId == task && $0.isStudy && $0.end > x.now && $0.start <= x.now.addingTimeInterval(15 * 60) }
            .min { $0.start < $1.start }
        let next = x.plan.blocks.filter { $0.isStudy && $0.itemId != task && $0.start >= (block?.end ?? x.now) }.min { $0.start < $1.start }
        // v2.0 D1: what's next in the queue, with no clock time (the block is only a forecast).
        let nextTitle = next.map { n in n.itemId.flatMap { id in x.items.first { $0.id == id }?.title } ?? n.title }
        // v1.6 C2: how much of today's ask is done ("45 of 80 min").
        let today = Days.dayInterval(x.now, x.calendar)
        let done = TaskProgress.loggedToday(task, entries: x.entries, now: x.now, calendar: x.calendar)
        let ahead = x.plan.blocks.filter { $0.itemId == task && $0.isStudy && $0.end > x.now && $0.start < today.end }
            .reduce(0) { $0 + Int($1.end.timeIntervalSince(max($1.start, x.now)) / 60) }
        let progress = ahead > 0 ? "\(done) of \(done + ahead) min" : nil
        let subtitle = [progress, block.map { "until \(hm($0.end))" }, nextTitle.map { "then \($0)" }].compactMap { $0 }
            .joined(separator: " · ")
        let buttons = [NowButton(NowAction(.pause), "Pause", "pause.fill"),
                       NowButton(NowAction(.done, task.uuidString), "Done", "checkmark"), NowButton(NowAction(.stop), "Stop", "stop.fill")]
        var card = NowCard(kind: .running, title: r.title, subtitle: subtitle.isEmpty ? x.goalLine : subtitle,
                           since: r.start, buttons: buttons, ends: block?.end)
        if let item = x.items.first(where: { $0.id == task }) {
            let due = DateFormatter.local("EEE MMM d", x.calendar).string(from: item.due)
            card.detail = [item.firstStep.map { "First: \($0)" }, "due \(due)"].compactMap { $0 }.joined(separator: " · ")
        }
        return NowState(card: card)
    }

    /// The start of the untracked stretch that runs up to now (≥ `untrackedAfter` minutes, awake, nothing planned to cover it).
    public static func untrackedSince(_ x: NowInput) -> Date? {
        guard !quiet(x.now, x) else { return nil }
        let today = Days.dayInterval(x.now, x.calendar)
        let slices = TimeLog.past(.init(entries: x.entries, book: x.book),
                                  in: DateInterval(start: today.start, end: x.now), now: x.now, calendar: x.calendar)
        guard let last = slices.last, last.entry == nil, last.end >= x.now.addingTimeInterval(-60),
              last.minutes >= untrackedAfter else { return nil }
        let wake = x.plan.wakePlans.first { x.calendar.isDate($0.wake, inSameDayAs: x.now) }?.wake
        return max(last.start, wake ?? last.start)
    }

    /// How long a finished automatic log stays on the card.
    public static let autoShownFor: TimeInterval = 15 * 60

    /// v1.8: the latest automatic log going on now or ended in the last 15 minutes that you haven't answered. Sleep and
    /// phone use after bedtime aren't shown (asleep, or already a night's question).
    static func automatic(_ x: NowInput) -> DayEntry? {
        guard !quiet(x.now, x) else { return nil }
        let window = DateInterval(start: x.now.addingTimeInterval(-autoShownFor), end: x.now)
        return Days.expand(x.entries, in: window, now: x.now, book: x.book, calendar: x.calendar)
            .filter { $0.entry.source == .sensor && $0.entry.marks.isEmpty && $0.entry.repeats == nil && $0.title != "Phone"
                && !x.tree.isUnder($0.category, CategoryTree.sleep) && $0.end >= window.start && $0.end.timeIntervalSince($0.start) >= 180 }
            .max { $0.end < $1.end }
    }

    /// An assumed occurrence of a series covering now (a class, School): "Still at School until 15:00?".
    static func currentAssumed(_ x: NowInput) -> DayEntry? {
        let window = DateInterval(start: x.now, duration: 60)
        return Days.expand(x.entries, in: window, now: x.now, book: x.book, calendar: x.calendar)
            .filter { $0.assumed && $0.entry.repeats != nil && $0.source != .plan && $0.start <= x.now && $0.end > x.now }
            .max { $0.end < $1.end }
    }

    static func upNext(_ x: NowInput) -> PlannedBlock? {
        let end = Days.dayInterval(x.now, x.calendar).end
        return x.plan.blocks.filter { $0.isStudy && $0.end > x.now && $0.start < end }.min { $0.start < $1.start }
    }

    /// Quiet time (`TrackPrompts.isQuiet`), study blocks aside: the card still shows during one.
    static func quiet(_ t: Date, _ x: NowInput) -> Bool {
        TrackPrompts.isQuiet(t, plan: x.plan, calendar: x.calendar, studyBlocks: false)
    }
}
