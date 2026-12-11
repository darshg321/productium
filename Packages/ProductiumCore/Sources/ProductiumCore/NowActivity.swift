import Foundation

// v1.3 Part B: one "Now" Live Activity, always there, as the main prompt. Its state is one of running > question >
// untracked > assumed > up next (the first that applies wins). A prompt kind shows here only when its severity is
// Live Activity (Part E); otherwise it's a notification. Buttons are actions the app's LiveActivityIntent runs.
// A Live Activity can't update itself without a push, so a card that ends at a known time (assumed School until 15:00,
// a session at 19:00) carries the card to show after it (`then`, shown once the content is stale).

public enum NowKind: String, Codable, Sendable {
    case running, paused, question, untracked, assumed, upNext
    /// v1.8: something logged automatically (a walk, a commute, app use) that's going on or just ended: Delete · Keep.
    case auto
}

public struct NowButton: Codable, Hashable, Sendable {
    /// What the intent does: `stop`, `start:<title>`, `answer:<inference id>:<answer>`, `yes:<ref>`, `no:<ref>`, `task:<id>`.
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
    /// Getting home, from location (`AppState.homeArrivals`), for Mixed Home Time.
    public var homeArrivals: [Date] = []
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
            .filter { x.tree.group($0.category) == .productive && $0.key != running && !shown.contains("start:\($0.title)")
                && seen.insert($0.key).inserted }
            .prefix(startsShown).map { NowButton("start:\($0.title)", $0.title, $0.symbol) }
    }

    static func card(_ x: NowInput) -> NowState? {
        let hm = DateFormatter.local("H:mm", x.calendar)
        let on = { (k: PromptKind) in x.prompts[k] == .liveActivity }
        if let r = TimeLog.running(x.entries) {
            if let task = r.taskId, x.items.contains(where: { $0.id == task && $0.isOpen }) {
                var s = session(r, task: task, x, hm)
                if let e = x.resumedEnds, e > x.now { s.card.ends = e }
                return s
            }
            return NowState(card: NowCard(kind: .running, title: r.title, subtitle: x.goalLine ?? x.tree.pathText(r.category),
                                                   since: r.start, buttons: [NowButton("pause", "Pause", "pause.fill"),
                                                                             NowButton("stop", "Stop", "stop.fill")], other: true))
        }
        if let p = x.paused {
            return NowState(card: NowCard(kind: .paused, title: "Paused: \(p.title)", subtitle: "Paused at \(hm.string(from: p.pausedAt))",
                                          buttons: [NowButton("resume", "Resume", "play.fill"),
                                                                       NowButton("stop", "Stop", "stop.fill")]))
        }
        if on(.questions), let q = x.question, q.isToday(x.now, x.calendar), let text = q.question {
            var buttons = q.answers.filter { $0.plainKey != "somethingelse" }.prefix(3).map { NowButton("answer:\(q.id):\($0)", $0) }
            if buttons.count < 2 { buttons.append(NowButton("answer:\(q.id):No", "No")) }
            let question = NowCard(kind: .question, title: text, subtitle: q.evidence.first, buttons: buttons, other: true)
            return NowState(card: question, then: NowCard(kind: .upNext, title: "Productium", buttons: []),
                            until: Days.dayInterval(x.now, x.calendar).end)
        }
        if let a = automatic(x) {
            let span = a.end > x.now.addingTimeInterval(-60) ? "since \(hm.string(from: a.start))"
                : "\(hm.string(from: a.start))–\(hm.string(from: a.end))"
            let card = NowCard(kind: .auto, title: a.title, subtitle: "Logged automatically · \(span)", since: a.start,
                               buttons: [NowButton("no:\(a.ref)", "Delete", "trash"), NowButton("yes:\(a.ref)", "Keep", "checkmark")])
            return NowState(card: card, until: a.end.addingTimeInterval(autoShownFor))
        }
        let urgent = nextTask(x, besides: upNext(x)?.itemId)
        let untracked = { (since: Date) in
            NowCard(kind: .untracked, title: "What are you doing?", subtitle: "Untracked since \(hm.string(from: since))", since: since,
                    buttons: (urgent.map { [taskButton($0)] } ?? [])
                        + x.tiles.prefix(startsShown - (urgent == nil ? 0 : 1)).map { NowButton("start:\($0.title)", $0.title, $0.symbol) },
                    other: true)
        }
        let assumed = currentAssumed(x)
        // v1.7.4: the Live Activity can't update itself, so the card after this one is the next class when it follows
        // on, never "What are you doing?" in the middle of class.
        let fixedCard = { (run: FixedRun) -> NowCard in
            NowCard(kind: .assumed, title: run.count > 1 ? "\(run.first.title), then more until \(hm.string(from: run.end))"
                                                        : "\(run.first.title) until \(hm.string(from: run.end))",
                    subtitle: x.tree.pathText(run.first.category), buttons: urgent.map { [taskButton($0)] } ?? [])
        }
        if on(.untracked), let since = untrackedSince(x), assumed == nil {
            if let next = fixedRun(after: x.now, x) {
                return NowState(card: untracked(since), then: fixedCard(next), until: next.first.start)
            }
            return NowState(card: untracked(since))
        }
        if on(.assumed), let a = assumed {
            // v1.6 E4: fixed time (classes, calendar events) counts as happened; it's shown, not asked about.
            let fixed = TimeLog.isFixed(a, tree: x.tree, schoolDay: x.schoolDay)
            let card = fixed
                ? NowCard(kind: .assumed, title: "\(a.title) until \(hm.string(from: a.end))", subtitle: x.tree.pathText(a.category),
                          buttons: urgent.map { [taskButton($0)] } ?? [])
                : NowCard(kind: .assumed, title: "Still at \(a.title) until \(hm.string(from: a.end))?", subtitle: x.tree.pathText(a.category),
                          buttons: [NowButton("yes:\(a.ref)", "Yes", "checkmark"), NowButton("no:\(a.ref)", "No", "xmark")])
            if let next = fixedRun(after: a.end, x, within: Double(untrackedAfter) * 60) {
                return NowState(card: card, then: fixedCard(next), until: a.end)
            }
            return NowState(card: card, then: on(.untracked) && !quiet(a.end, x) ? untracked(a.end) : nil, until: a.end)
        }
        // v1.6 C3: in the 30 minutes before leaving for school, the card counts down to it (instead of notifications).
        if let leave = x.plan.wakePlans.compactMap(\.leaveBy).filter({ $0 > x.now && $0.timeIntervalSince(x.now) <= 30 * 60 }).min() {
            let card = NowCard(kind: .upNext, title: "Leave at \(hm.string(from: leave))", subtitle: "Time to go to school",
                               buttons: x.tiles.first { $0.category == CategoryTree.travel || x.tree.isUnder($0.category, CategoryTree.travel) }
                                   .map { [NowButton("start:\($0.title)", $0.title, $0.symbol)] } ?? [], ends: leave)
            return NowState(card: card, until: leave)
        }
        if let b = upNext(x) {
            let title = b.itemId.flatMap { id in x.items.first { $0.id == id }?.title } ?? b.title
            // v1.6 C5: the planned session, or the next most urgent task instead.
            let instead = nextTask(x, besides: b.itemId).map { [taskButton($0)] } ?? []
            let card = NowCard(kind: .upNext, title: "\(title) · \(minutesLabel(b.minutes)) at \(hm.string(from: b.start))",
                               subtitle: "Up next",
                               buttons: (b.itemId.map { [NowButton("task:\($0.uuidString)", "Start", "play.fill")] } ?? []) + instead)
            return NowState(card: card, until: b.end)
        }
        return nil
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
        return NowButton("task:\(t.id.uuidString)", short, "play")
    }

    /// v1.5 D1: a task session carries its countdown, what's next, and Done / +15 / Stop.
    static func session(_ r: Entry, task: UUID, _ x: NowInput, _ hm: DateFormatter) -> NowState {
        let block = x.plan.blocks.filter { $0.itemId == task && $0.isStudy && $0.end > x.now && $0.start <= x.now.addingTimeInterval(15 * 60) }
            .min { $0.start < $1.start }
        let next = x.plan.blocks.filter { $0.isStudy && $0.itemId != task && $0.start >= (block?.end ?? x.now) }.min { $0.start < $1.start }
        let nextTitle = next.map { n in (n.itemId.flatMap { id in x.items.first { $0.id == id }?.title } ?? n.title) + " at " + hm.string(from: n.start) }
        // v1.6 C2: how much of today's ask is done ("45 of 80 min").
        let today = Days.dayInterval(x.now, x.calendar)
        let done = TaskProgress.loggedToday(task, entries: x.entries, now: x.now, calendar: x.calendar)
        let ahead = x.plan.blocks.filter { $0.itemId == task && $0.isStudy && $0.end > x.now && $0.start < today.end }
            .reduce(0) { $0 + Int($1.end.timeIntervalSince(max($1.start, x.now)) / 60) }
        let progress = ahead > 0 ? "\(done) of \(done + ahead) min" : nil
        let subtitle = [progress, block.map { "until \(hm.string(from: $0.end))" }, nextTitle.map { "then \($0)" }].compactMap { $0 }
            .joined(separator: " · ")
        let buttons = [NowButton("pause", "Pause", "pause.fill"),
                       NowButton("done:\(task.uuidString)", "Done", "checkmark"), NowButton("stop", "Stop", "stop.fill")]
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
        let slices = TimeLog.past(x.entries, in: DateInterval(start: today.start, end: x.now), now: x.now, book: x.book, homeArrivals: x.homeArrivals, calendar: x.calendar)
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

    /// Asleep, winding down, or before the planned wake: nothing asks.
    static func quiet(_ t: Date, _ x: NowInput) -> Bool {
        if let b = x.plan.blocks.first(where: { $0.start <= t && t < $0.end }), b.kind == .sleep || b.kind == .windDown { return true }
        if let w = x.plan.wakePlans.first(where: { x.calendar.isDate($0.wake, inSameDayAs: t) }), t < w.wake { return true }
        let h = x.calendar.component(.hour, from: t)
        return h < 6 || h >= 23
    }
}
