import Foundation

// v2.0 §5.6: levels made of hours. 1 XP is one minute of tracked work, required or open, with no multipliers. Each
// goal is a skill that levels on its own hours along a rising curve; an overall level counts all work. Bonuses are
// small, shown apart and capped, so a level never drifts far from its hours. The streak counts closed days.

public enum SessionFeel: String, Codable, CaseIterable, Sendable {
    case easier, expected, harder

    public var title: String {
        switch self {
        case .easier: return "Easier"
        case .expected: return "As Expected"
        case .harder: return "Harder"
        }
    }
}

public struct XPBonus: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case budgetMet, getAhead, pick

        public var title: String {
            switch self {
            case .budgetMet: return "budget met"
            case .getAhead: return "got ahead"
            case .pick: return "a group pick"
            }
        }
        var xp: Int { 10 }
    }
    public var day: DayKey
    public var kind: Kind
    public var xp: Int
    public var goalId: UUID?

    /// "+10 bonus · budget met"
    public var line: String { "+\(xp) bonus · \(kind.title)" }
}

/// One day's hours, kept so levels don't re-read the whole log: `mark` says what it was computed from.
public struct DayXP: Codable, Hashable, Sendable {
    public var mark: UInt64
    public var work: Int
    public var goals: [UUID: Int]
    /// Minutes in each of the six groups (`DayGroup`), for Review's week and its trends.
    public var groups: [String: Int] = [:]
    /// Work on tasks with a deadline, and on ones without.
    public var required = 0, open = 0
    /// Time left Unlabelled on purpose, and gaps still open.
    public var unlabelled = 0, gaps = 0

    public init(mark: UInt64, work: Int, goals: [UUID: Int]) {
        self.mark = mark
        self.work = work
        self.goals = goals
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mark = c.lenient(.mark, 0)
        work = c.lenient(.work, 0)
        goals = c.lenient(.goals, [:])
        groups = c.lenient(.groups, [:])
        required = c.lenient(.required, 0)
        open = c.lenient(.open, 0)
        unlabelled = c.lenient(.unlabelled, 0)
        gaps = c.lenient(.gaps, 0)
    }
}

/// §5.7: what you said at Close the Day.
public struct DayReflection: Codable, Hashable, Sendable {
    public var mood: Int?
    public var energy: Int?
    /// "What got in the way?" Read by the weekly review and About You.
    public var note: String?

    public init(mood: Int? = nil, energy: Int? = nil, note: String? = nil) {
        self.mood = mood
        self.energy = energy
        self.note = note
    }
}

public struct DayLedger: Codable, Hashable, Sendable {
    /// Days you closed (§5.1). Stored, so a later sensor rebuild can't reopen one.
    @SortedSet public var closed: Set<DayKey> = []
    /// Days a freeze kept the streak over.
    @SortedSet public var frozen: Set<DayKey> = []
    public var freezes = 0
    /// Work minutes toward the next freeze.
    public var freezeMinutes = 0
    public var settledThrough: DayKey?
    public var bonuses: [XPBonus] = []
    public var days: [DayKey: DayXP] = [:]
    public var reflections: [DayKey: DayReflection] = [:]
    /// "goal:hours" already marked, so each milestone is shown once.
    @SortedSet public var milestones: Set<String> = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        closed = c.lenient(.closed, [])
        frozen = c.lenient(.frozen, [])
        freezes = c.lenient(.freezes, 0)
        freezeMinutes = c.lenient(.freezeMinutes, 0)
        settledThrough = c.lenient(.settledThrough, nil)
        bonuses = c.lenient(.bonuses, [])
        days = c.lenient(.days, [:])
        reflections = c.lenient(.reflections, [:])
        milestones = c.lenient(.milestones, [])
    }
}

public struct SkillLevel: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Minutes worked: the XP that comes from time.
    public var minutes: Int
    public var bonus: Int
    public var level: Int
    public var intoLevel: Int
    public var toNext: Int
    public var xp: Int { minutes + bonus }
    public var fraction: Double { intoLevel + toNext > 0 ? Double(intoLevel) / Double(intoLevel + toNext) : 0 }

    /// "Data Management · Level 7 · 41 h 20 m · 3 h 40 m to Level 8"
    public var line: String {
        "\(name) · Level \(level) · \(Levels.hours(minutes)) · \(Levels.hours(toNext)) to Level \(level + 1)"
    }

    /// The next fixed-hours milestone (10, 25, 50, 100 h…).
    public var nextMilestone: Int? { Levels.milestoneHours.first { $0 * 60 > minutes } }
}

public enum Levels {
    public static let overallId = "overall"
    public static let milestoneHours = [10, 25, 50, 100, 250, 500, 1000]

    /// XP from `level` to the next: an hour, then two, three… and tens by the twenties.
    public static func step(_ level: Int) -> Int {
        let n = Double(max(0, level))
        return 60 * Int((1 + n + 0.07 * n * n).rounded())
    }

    public static func level(xp: Int) -> (level: Int, into: Int, toNext: Int) {
        var level = 0, left = max(0, xp)
        while left >= step(level) {
            left -= step(level)
            level += 1
        }
        return (level, left, step(level) - left)
    }

    /// "41 h 20 m", "3 h", "40 m".
    public static func hours(_ minutes: Int) -> String {
        let (h, m) = (minutes / 60, minutes % 60)
        return h == 0 ? "\(m) m" : m == 0 ? "\(h) h" : "\(h) h \(m) m"
    }

    /// The goals that are skills: time to put in, not a limit to stay under.
    public static func skillGoals(_ goals: [Goal]) -> [Goal] {
        goals.filter { $0.active && $0.direction == .atLeast && !$0.isCount }
    }

    /// The one skill a stretch of the log counts toward: its task's goal, else its activity's, else the goal whose
    /// category holds it (the deepest; a course's class and its study subject are one). Unproductive time earns nothing.
    public static func goal(for e: DayEntry, goals: [Goal], items: [UUID: WorkItem], tiles: QuickStarts, tree: CategoryTree) -> UUID? {
        guard tree.group(e.category) != .unproductive else { return nil }
        let skills = skillGoals(goals)
        func known(_ id: UUID?) -> UUID? { id.flatMap { g in skills.contains { $0.id == g } ? g : nil } }
        if let item = e.taskId.flatMap({ items[$0] }), let g = known(item.goalId ?? item.parentId.flatMap { items[$0] }?.goalId) { return g }
        if e.taskId == nil, let g = known(tiles.button(for: e.title)?.goalId) { return g }
        let course = Courses.course(of: e.category, tree: tree)?.name.plainKey
        var best: (goal: UUID, depth: Int)?
        for g in skills {
            switch g.measure {
            case .category(let c):
                let same = tree.isUnder(e.category, c)
                    || (course != nil && Courses.course(of: c, tree: tree)?.name.plainKey == course && tree.node(c).map { Courses.isCourseNode($0.id, tree: tree) } == true)
                if same, tree.depth(c) > (best?.depth ?? -1) { best = (g.id, tree.depth(c)) }
            case .group(let group):
                if tree.group(e.category) == group, best == nil { best = (g.id, 0) }
            default: break
            }
        }
        return best?.goal
    }

    static func fnv(_ h: inout UInt64, _ bytes: some Sequence<UInt8>) {
        for b in bytes { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    }

    /// What a day's hours depend on: the entries that touch it and how goals are set up.
    static func mark(_ range: DateInterval, entries: [Entry], setup: UInt64, now: Date) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325 ^ setup
        for e in entries where e.source != .plan && (e.repeats != nil || (e.start < range.end && (e.end ?? now) > range.start)) {
            fnv(&h, e.id.uuidString.utf8)
            fnv(&h, "\(Int(e.start.timeIntervalSince1970))|\(Int((e.end ?? (range.end > now ? now : range.end)).timeIntervalSince1970))|\(e.category)|\(e.taskId?.uuidString ?? "")|\(e.marks.count)".utf8)
        }
        return h
    }

    static func setupMark(goals: [Goal], items: [WorkItem], tiles: QuickStarts) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        fnv(&h, "rollup 2".utf8)
        for g in skillGoals(goals) { fnv(&h, "\(g.id)|\(g.measure)".utf8) }
        for i in items where i.goalId != nil { fnv(&h, "\(i.id)|\(i.goalId!)".utf8) }
        for t in tiles.buttons where t.goalId != nil { fnv(&h, "\(t.id)|\(t.goalId!)".utf8) }
        return h
    }

    /// Brings the ledger's days up to date from the log: every day since `since`, re-reading only the days whose
    /// entries or goals changed. Returns how many were re-read.
    @discardableResult
    public static func refresh(_ ledger: inout DayLedger, entries: [Entry], items: [WorkItem], goals: [Goal], tiles: QuickStarts,
                               tree: CategoryTree, book: DayRuleBook = DayRuleBook(), since: Date?, now: Date, calendar cal: Calendar) -> Int {
        guard let since else { return 0 }
        let setup = setupMark(goals: goals, items: items, tiles: tiles)
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let log = TimeLog.Input(entries: entries, book: book)
        var day = cal.startOfDay(for: since), read = 0
        var keys = Set<DayKey>()
        while day <= now {
            let range = Days.dayInterval(day, cal), key = DayKeys.key(day, cal)
            keys.insert(key)
            let m = mark(range, entries: entries, setup: setup, now: now)
            if ledger.days[key]?.mark != m {
                var xp = DayXP(mark: m, work: 0, goals: [:])
                let slices = TimeLog.past(log, in: range, now: now, calendar: cal)
                let tally = TimeLog.tally(slices)
                xp.unlabelled = tally.unlabelled
                xp.gaps = tally.open
                for s in slices {
                    guard let e = s.entry else { continue }
                    if let group = tree.dayGroup(s.category, source: e.source) { xp.groups[group.rawValue, default: 0] += s.minutes }
                    guard !s.assumed || e.source == .calendar || e.entry.repeats != nil else { continue }
                    if TimeLog.isWork(s, tree: tree) {
                        xp.work += s.minutes
                        if e.taskId.flatMap({ byId[$0] })?.isRequired == false { xp.open += s.minutes } else if e.taskId != nil { xp.required += s.minutes }
                    }
                    if let g = goal(for: e, goals: goals, items: byId, tiles: tiles, tree: tree) { xp.goals[g, default: 0] += s.minutes }
                }
                ledger.days[key] = xp
                read += 1
            }
            day = range.end
        }
        ledger.days = ledger.days.filter { keys.contains($0.key) }
        return read
    }

    static func make(_ id: String, _ name: String, minutes: Int, bonus: Int) -> SkillLevel {
        let l = level(xp: minutes + bonus)
        return SkillLevel(id: id, name: name, minutes: minutes, bonus: bonus, level: l.level, intoLevel: l.into, toNext: l.toNext)
    }

    /// Each goal's level, the most hours first.
    public static func skills(_ ledger: DayLedger, goals: [Goal]) -> [SkillLevel] {
        skillGoals(goals).map { g in
            make(g.id.uuidString, g.title, minutes: ledger.days.values.reduce(0) { $0 + ($1.goals[g.id] ?? 0) },
                 bonus: ledger.bonuses.filter { $0.goalId == g.id }.reduce(0) { $0 + $1.xp })
        }
        .sorted { ($0.minutes, $1.name) > ($1.minutes, $0.name) }
    }

    /// The overall level: all work, whatever it was on.
    public static func overall(_ ledger: DayLedger) -> SkillLevel {
        make(overallId, "Overall", minutes: ledger.days.values.reduce(0) { $0 + $1.work }, bonus: ledger.bonuses.reduce(0) { $0 + $1.xp })
    }

    /// Work minutes today and in the seven days up to today.
    public static func recent(_ ledger: DayLedger, now: Date, calendar cal: Calendar) -> (today: Int, week: Int) {
        let today = cal.startOfDay(for: now)
        let week = (0..<7).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.map { DayKeys.key($0, cal) }
        return (ledger.days[week[0]]?.work ?? 0, week.reduce(0) { $0 + (ledger.days[$1]?.work ?? 0) })
    }

    /// A normal day's XP: the median of the last 14 days that had work.
    public static func normalDay(_ ledger: DayLedger) -> Int {
        ledger.days.sorted { $0.key > $1.key }.prefix(21).map(\.value.work).filter { $0 > 0 }.prefix(14).sorted().median ?? 120
    }

    /// A bonus, once a day per kind, all of a day's together capped near a tenth of a normal day's XP.
    @discardableResult
    public static func award(_ kind: XPBonus.Kind, on day: Date, goalId: UUID? = nil, ledger: inout DayLedger, calendar cal: Calendar) -> XPBonus? {
        let key = DayKeys.key(day, cal)
        let today = ledger.bonuses.filter { $0.day == key }
        guard !today.contains(where: { $0.kind == kind }) else { return nil }
        let cap = max(10, normalDay(ledger) / 10)
        let give = min(kind.xp, cap - today.reduce(0) { $0 + $1.xp })
        guard give > 0 else { return nil }
        let b = XPBonus(day: key, kind: kind, xp: give, goalId: goalId)
        ledger.bonuses.append(b)
        return b
    }

    /// Milestones reached and not yet shown (10, 25, 50, 100 h… of a skill): each is marked so it shows once.
    public static func newMilestones(_ ledger: inout DayLedger, goals: [Goal]) -> [(skill: SkillLevel, hours: Int)] {
        var out: [(SkillLevel, Int)] = []
        for s in skills(ledger, goals: goals) {
            for h in milestoneHours where s.minutes >= h * 60 && ledger.milestones.insert("\(s.id):\(h)").inserted { out.append((s, h)) }
        }
        return out
    }
}

/// §5.6: the streak counts closed days. A freeze is earned per six hours of real work and spent by itself on a day
/// left open, a day after there was still time to close it.
public enum Streaks {
    public static let freezeMinutes = 360, maxFreezes = 3

    public static func settle(_ ledger: inout DayLedger, today: Date, calendar cal: Calendar) {
        let start = cal.startOfDay(for: today)
        guard let last = cal.date(byAdding: .day, value: -2, to: start) else { return }
        let first = ledger.settledThrough.flatMap { DayKeys.date($0, cal) }.flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
            ?? (ledger.closed.min() ?? ledger.days.keys.min()).flatMap { DayKeys.date($0, cal) }
        guard var day = first, day <= last else { return }
        while day <= last {
            let key = DayKeys.key(day, cal)
            ledger.freezeMinutes += ledger.days[key]?.work ?? 0
            while ledger.freezeMinutes >= freezeMinutes {
                ledger.freezeMinutes -= freezeMinutes
                ledger.freezes = min(maxFreezes, ledger.freezes + 1)
            }
            if !ledger.closed.contains(key), ledger.freezes > 0,
               let before = cal.date(byAdding: .day, value: -1, to: day).map({ DayKeys.key($0, cal) }),
               ledger.closed.contains(before) || ledger.frozen.contains(before) {
                ledger.freezes -= 1
                ledger.frozen.insert(key)
            }
            ledger.settledThrough = key
            day = cal.date(byAdding: .day, value: 1, to: day) ?? last.addingTimeInterval(86400)
        }
    }

    /// Closed days in a row. Today and yesterday can still be closed, so neither breaks it yet.
    public static func current(_ ledger: DayLedger, today: Date, calendar cal: Calendar) -> Int {
        current(closed: ledger.closed, frozen: ledger.frozen, today: today, calendar: cal)
    }

    public static func current(closed: Set<DayKey>, frozen: Set<DayKey> = [], today: Date, calendar cal: Calendar) -> Int {
        var day = cal.startOfDay(for: today), n = 0, grace = 2
        while n < 3660 {
            let k = DayKeys.key(day, cal)
            if closed.contains(k) { n += 1; grace = 0 } else if frozen.contains(k) { grace = 0 } else if grace > 0 { grace -= 1 } else { break }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return n
    }

    /// §5.10: the shared streak counts days both of you closed.
    public static func shared(_ mine: Set<DayKey>, _ theirs: Set<DayKey>, today: Date, calendar cal: Calendar) -> Int {
        current(closed: mine.intersection(theirs), today: today, calendar: cal)
    }
}

/// §5.7: how a session felt, told on stop. Harder than expected: the rest of that task and its next step are sized
/// up a little; easier: down. Always inside the step's own low–high range when it has one.
public enum SessionFeels {
    static func factor(_ feel: SessionFeel) -> Double { feel == .harder ? 1.15 : feel == .easier ? 0.9 : 1 }

    /// Records the feel on the entry and resizes what's left. Returns the lines to show ("Draft: 60 → 70 min").
    @discardableResult
    public static func record(_ feel: SessionFeel, for entryId: UUID, entries: inout [Entry], items: inout [WorkItem], now: Date) -> [String] {
        guard let i = entries.firstIndex(where: { $0.id == entryId }) else { return [] }
        entries[i].feel = feel
        guard feel != .expected, let task = entries[i].taskId, let t = items.firstIndex(where: { $0.id == task && $0.isOpen }),
              !items[t].isOpenEnded else { return [] }
        var lines: [String] = []
        func resize(_ k: Int, left: Int) {
            let item = items[k]
            var next = Int((Double(left) * factor(feel) / 5).rounded()) * 5
            if let b = item.estimateBounds { next = min(max(next, min(b.lower, left)), max(b.upper, left)) }
            guard next != left, next >= 5 else { return }
            let done = TaskProgress.logged(item.id, entries: entries, now: now)
            items[k].reviseEstimate(done + next, bounds: item.estimateBounds.map { EstimateBounds(lower: $0.lower, likely: done + next, upper: max($0.upper, done + next)) } ?? nil)
            lines.append("\(item.title): \(minutesLabel(left, .long)) → \(minutesLabel(next, .long)) left")
        }
        resize(t, left: TaskProgress.remaining(items[t], entries: entries, now: now))
        if let parent = items[t].parentId,
           let next = items.indices.filter({ items[$0].parentId == parent && items[$0].isOpen && items[$0].id != task })
            .min(by: { WorkItem.stepOrder(items[$0], items[$1]) }), WorkItem.stepOrder(items[t], items[next]) {
            resize(next, left: TaskProgress.remaining(items[next], entries: entries, now: now))
        }
        return lines
    }

    /// How that kind of task has felt lately, as a ratio for the next estimate of its kind (1 = as expected).
    public static func kindRatio(_ kind: TaskKind, entries: [Entry], items: [WorkItem]) -> Double {
        let kinds = Dictionary(items.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        let felt = entries.filter { $0.feel != nil && $0.taskId.flatMap { kinds[$0] } == kind }.suffix(10).compactMap(\.feel)
        guard felt.count >= 3 else { return 1 }
        return felt.map(factor).reduce(0, +) / Double(felt.count)
    }
}
