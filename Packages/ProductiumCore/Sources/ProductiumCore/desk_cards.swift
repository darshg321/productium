import Foundation

/// v2.1 §3: a stretch the laptop tracked (`productium-desk`), as the server hands it to the phone. Only what was
/// tracked: no images, window titles or URLs ever reach the phone, the server or a backup.
public struct DeskCard: Codable, Hashable, Sendable {
    public var id: String
    /// Seconds since 1970.
    public var start: Double
    public var end: Double
    public var activity: String
    /// A category path ("Work › Studying") or id.
    public var category: String
    /// focused, drifting or passive.
    public var focus: String?
    public var confidence: Double?
    /// An open task the window named (linked only when the task exists).
    public var task: String?

    public init(id: String, start: Double, end: Double, activity: String, category: String, focus: String? = nil,
                confidence: Double? = nil, task: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.activity = activity
        self.category = category
        self.focus = focus
        self.confidence = confidence
        self.task = task
    }
}

public struct DeskCardList: Codable, Sendable {
    public var cards: [DeskCard]
    public var cursor: Int
}

public enum DeskCards {
    /// What the laptop says when it gives no confidence: a weak sensor, so a draft.
    public static let defaultConfidence = 0.6

    static func isLaptop(_ e: Entry) -> Bool { e.source == .sensor && e.note?.hasPrefix(Autopilot.laptop) == true }

    /// Writes each card as a `sensor` entry (logged at `Autopilot.strong` and up, else a draft), one per stretch so a
    /// grown stretch updates its entry. What you corrected keeps your title and category. Returns how many changed.
    @discardableResult
    public static func apply(_ cards: [DeskCard], entries: inout [Entry], tree: CategoryTree, rules: CategoryRules,
                             items: [WorkItem], now: Date) -> Int {
        var n = 0
        for c in cards where c.end > c.start {
            let id = Entry.sensorId("desk|\(c.id)")
            let category = tree.resolve(c.category)?.id ?? rules.category(for: c.activity, tree: tree, scrollingApps: [:])
            let task = c.task.flatMap(UUID.init(uuidString:)).flatMap { t in items.contains { $0.id == t && $0.isOpen } ? t : nil }
            var e = Entry(id: id, title: c.activity, start: Date(timeIntervalSince1970: c.start), end: Date(timeIntervalSince1970: c.end),
                          category: category, note: [Autopilot.laptop, c.focus].compactMap { $0 }.joined(separator: " · "),
                          taskId: task, source: .sensor, createdAt: now)
            e.confidence = min(1, max(0, c.confidence ?? defaultConfidence))
            e.focus = c.focus.map { $0 == "focused" ? 2 : 1 }
            if let j = entries.firstIndex(where: { $0.id == id }) {
                let old = entries[j]
                guard old.source == .sensor else { continue }
                e.marks = old.marks
                if old.filedByYou { e.title = old.title; e.category = old.category; e.filedByYou = true }
                guard old != e else { continue }
                entries[j] = e
            } else {
                entries.append(e)
            }
            n += 1
        }
        return n
    }

    /// Laptop time that wasn't focused (drifting or passive): it earns no XP inside a work session (§6.2).
    public static func drift(_ entries: [Entry], in range: DateInterval) -> [DateInterval] {
        entries.compactMap { e in
            guard isLaptop(e), e.focus == 1, let end = e.end, end > range.start, e.start < range.end else { return nil }
            return DateInterval(start: max(e.start, range.start), end: min(end, range.end))
        }
    }
}

/// v2.1 §3.1: what the laptop needs to know about today, posted by the phone: when it's in class, free or asleep,
/// what's running, the categories to file under and the open tasks a window might name.
public struct DeskDay: Codable, Hashable, Sendable {
    public struct Block: Codable, Hashable, Sendable {
        public var start: Double
        public var end: Double
        /// class, sleep, free or work.
        public var kind: String
        public var title: String
    }

    public struct Running: Codable, Hashable, Sendable {
        public var title: String
        public var category: String
        public var start: Double
        public var task: String?
        public var isWork: Bool
    }

    public struct Task: Codable, Hashable, Sendable {
        public var id: String
        public var title: String
        /// v2.1 §4.3: for a task waiting for details, its kind (`TaskDetails.Kind`) and estimate.
        public var detailKind: String?
        public var minutes: Int?
    }

    public struct Queued: Codable, Hashable, Sendable {
        public var title: String
        public var minutes: Int
    }

    /// A top-level category's tracked time today.
    public struct Tracked: Codable, Hashable, Sendable {
        public var title: String
        public var minutes: Int
        /// A `Palette` colour.
        public var colour: String
    }

    /// Today's budget as `BudgetCard` shows it.
    public struct Budget: Codable, Hashable, Sendable {
        public var share: Int
        public var done: Int
        public var line: String
        public var onPace: Bool
    }

    public var at: Double
    public var blocks: [Block]
    public var running: Running?
    public var categories: [String]
    public var tasks: [Task]
    /// v2.1 §4.2: for the Board's side panel: today's queue, the streak and today's XP, and tasks waiting for details.
    public var queue: [Queued] = []
    public var streak = 0
    public var litToday = false
    public var xpToday = 0
    public var xpGoal = DailyGoal.standard
    public var needsDetails: [Task] = []
    /// The Board's numbers: today's time by category, what's still untracked, the budget and the rest of the schedule.
    public var tracked: [Tracked] = []
    public var untracked = 0
    public var budget: Budget?
    public var anchors: String?

    public static func make(entries: [Entry], plan: Plan, items: [WorkItem], book: DayRuleBook, tree: CategoryTree, schoolDay: Bool,
                            ledger: DayLedger = DayLedger(), xpGoal: Int = DailyGoal.standard, standing: DayStanding? = nil,
                            now: Date, calendar cal: Calendar) -> DeskDay {
        let range = Days.dayInterval(now, cal)
        let fixed = Days.expand(entries, in: range, now: now, book: book, calendar: cal)
            .filter { TimeLog.isFixed($0, tree: tree, schoolDay: schoolDay) }
            .map { Block(start: $0.start.timeIntervalSince1970, end: $0.end.timeIntervalSince1970, kind: "class", title: $0.title) }
        let planned = plan.blocks.filter { $0.end > range.start && $0.start < range.end }.compactMap { b -> Block? in
            let kind: String
            switch b.kind {
            case .sleep: kind = "sleep"
            case .free, .gap, .breakTime: kind = "free"
            case .work, .review: kind = "work"
            default: return nil
            }
            return Block(start: b.start.timeIntervalSince1970, end: b.end.timeIntervalSince1970, kind: kind, title: b.title)
        }
        let running = TimeLog.running(entries).map {
            Running(title: $0.title, category: tree.pathText($0.category), start: $0.start.timeIntervalSince1970, task: $0.taskId?.uuidString,
                    isWork: $0.taskId != nil || tree.group($0.category) == .productive)
        }
        var day = DeskDay(at: now.timeIntervalSince1970, blocks: (fixed + planned).sorted { $0.start < $1.start }, running: running,
                          categories: tree.nodes.map { tree.pathText($0.id) }.sorted().prefix(300).map { $0 },
                          tasks: items.filter(\.isOpen).prefix(100).map { Task(id: $0.id.uuidString, title: $0.title) })
        if let budget = plan.budget(on: now, calendar: cal), budget.left > 0 {
            day.queue = budget.queue.map { Queued(title: $0.title, minutes: $0.minutes) }
        }
        day.streak = Streaks.current(ledger, today: now, calendar: cal)
        day.litToday = Streaks.litToday(ledger, now: now, calendar: cal)
        day.xpToday = Levels.today(ledger, now: now, calendar: cal)
        day.xpGoal = xpGoal
        day.needsDetails = items.filter { $0.isOpen && $0.needsDetails == true }.sorted { $0.due < $1.due }.prefix(30).map {
            Task(id: $0.id.uuidString, title: $0.title, detailKind: TaskDetails.Kind($0.kind).rawValue, minutes: $0.estimateMinutes)
        }
        let slices = TimeLog.past(TimeLog.Input(entries: entries, book: book), in: range, now: now, calendar: cal)
        day.tracked = tracked(slices, tree: tree)
        day.untracked = TimeLog.tally(slices).open
        day.budget = standing.map { Budget(share: $0.share, done: $0.done, line: $0.line, onPace: $0.onPace) }
        day.anchors = DayAnchors.line(plan: plan, now: now, calendar: cal)
        return day
    }

    private static func tracked(_ slices: [LogSlice], tree: CategoryTree) -> [Tracked] {
        var byRoot: [CategoryID: Int] = [:]
        for (id, minutes) in TimeLog.totals(slices.filter { $0.entry != nil && $0.category != CategoryTree.unlabelled }) {
            byRoot[tree.path(id).first?.id ?? id, default: 0] += minutes
        }
        return byRoot.filter { $0.value > 0 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { id, minutes in
            Tracked(title: tree.node(id)?.name ?? "Other", minutes: minutes, colour: tree.node(id)?.colour ?? "gray")
        }
    }

    /// v2.1 §4.3: an answer from the Board's Details panel, as the server hands it to the phone.
    public struct DetailsAnswer: Codable, Hashable, Sendable {
        public var taskId: String
        public var details: TaskDetails
    }

    public struct DetailsAnswers: Codable, Sendable {
        public var answers: [DetailsAnswer]
        public var cursor: Int
    }
}
