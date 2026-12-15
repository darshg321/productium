import Foundation

// v2.0 §5.6: levels made of hours. 1 XP is one minute of tracked work, required or open, with no multipliers. Each
// goal is a skill that levels on its own hours along a rising curve; an overall level counts all work. Bonuses are
// small, shown apart and capped, so a level never drifts far from its hours. v2.1 §6.1: the streak counts lit days.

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
        /// v2.1 §6.3–6.4: a daily quest (its id in `key`), all three of a day's, a weekly friend quest, studying together.
        case quest, quests, friendQuest, together

        public var title: String {
            switch self {
            case .budgetMet: return "queue done"
            case .getAhead: return "got ahead"
            case .pick: return "a group pick"
            case .quest: return "a quest"
            case .quests: return "all three quests"
            case .friendQuest: return "the friend quest"
            case .together: return "studying together"
            }
        }
        var xp: Int { self == .friendQuest ? 20 : 10 }
        var isGame: Bool { [.quest, .quests, .friendQuest, .together].contains(self) }
    }
    public var day: DayKey
    public var kind: Kind
    public var xp: Int
    public var goalId: UUID?
    /// What it was for, when one kind can be earned more than once a day (a quest's id).
    public var key: String?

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
    /// v2.1 §6.1: days the streak counts (`Streaks.LitBy`). Stored, so a later rebuild can't put one out.
    @SortedSet public var lit: Set<DayKey> = []
    /// Days a freeze kept the streak over.
    @SortedSet public var frozen: Set<DayKey> = []
    /// v2.1: a missed day, and the day within two after it that saved it with double the minimum.
    public var repaired: [DayKey: DayKey] = [:]
    /// v2.1: days off planned in advance; they keep the streak without counting.
    @SortedSet public var daysOff: Set<DayKey> = []
    /// v2.1: the streak you committed to (7, 14, 30, 100 days).
    public var streakGoal: Int?
    /// v2.1 §11.3: mornings after a night on target (`SleepGame`).
    @SortedSet public var sleepLit: Set<DayKey> = []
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
        lit = c.lenient(.lit, [])
        frozen = c.lenient(.frozen, [])
        repaired = c.lenient(.repaired, [:])
        daysOff = c.lenient(.daysOff, [])
        streakGoal = c.lenient(.streakGoal, nil)
        sleepLit = c.lenient(.sleepLit, [])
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
            fnv(&h, "\(Int(e.start.timeIntervalSince1970))|\(Int((e.end ?? (range.end > now ? now : range.end)).timeIntervalSince1970))|\(e.category)|\(e.taskId?.uuidString ?? "")|\(e.marks.count)|\(e.focus ?? 0)".utf8)
        }
        return h
    }

    static func setupMark(goals: [Goal], items: [WorkItem], tiles: QuickStarts) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        fnv(&h, "rollup 3".utf8)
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
                let drift = DeskCards.drift(entries, in: range)
                let tally = TimeLog.tally(slices)
                xp.unlabelled = tally.unlabelled
                xp.gaps = tally.open
                for s in slices {
                    guard let e = s.entry else { continue }
                    if let group = tree.dayGroup(s.category, source: e.source) { xp.groups[group.rawValue, default: 0] += s.minutes }
                    guard !s.assumed || e.source == .calendar || e.entry.repeats != nil else { continue }
                    if TimeLog.isWork(s, tree: tree) {
                        // v2.1 §6.2: drifting on the laptop inside a work session earns nothing.
                        let lost = drift.reduce(0.0) { sum, d in
                            sum + max(0, min(d.end, s.end).timeIntervalSince(max(d.start, s.start)))
                        }
                        xp.work += max(0, s.minutes - Int((lost / 60).rounded()))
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

    /// v2.1 §6.2: today's XP, work and bonuses, against the daily goal (`DailyGoal`).
    public static func today(_ ledger: DayLedger, now: Date, calendar cal: Calendar) -> Int {
        let key = DayKeys.key(now, cal)
        return (ledger.days[key]?.work ?? 0) + ledger.bonuses.filter { $0.day == key }.reduce(0) { $0 + $1.xp }
    }

    /// v2.1 §6.2: what a stopped session earned, shown where it was earned:
    /// "+42 XP · Chem lab report · Data Management Lv 7 · 41 h 20 m". Nil when it wasn't work.
    public static func sessionLine(_ e: Entry, ledger: DayLedger, goals: [Goal], items: [WorkItem], tiles: QuickStarts,
                                   tree: CategoryTree, now: Date) -> String? {
        let end = e.end ?? now, minutes = Int(end.timeIntervalSince(e.start) / 60)
        let work = e.taskId != nil || (tree.group(e.category) == .productive && !tree.isUnder(e.category, CategoryTree.school))
        guard work, minutes >= 1 else { return nil }
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let d = DayEntry(entry: e, occurrence: nil, start: e.start, end: end, running: false, mark: nil)
        let skill = goal(for: d, goals: goals, items: byId, tiles: tiles, tree: tree)
            .flatMap { g in skills(ledger, goals: goals).first { $0.id == g.uuidString } } ?? overall(ledger)
        return "+\(minutes) XP · \(e.title) · \(skill.name) Lv \(skill.level) · \(hours(skill.minutes))"
    }

    /// A normal day's XP: the median of the last 14 days that had work.
    public static func normalDay(_ ledger: DayLedger) -> Int {
        ledger.days.sorted { $0.key > $1.key }.prefix(21).map(\.value.work).filter { $0 > 0 }.prefix(14).sorted().median ?? 120
    }

    /// A bonus, once a day per kind, all of a day's together capped near a tenth of a normal day's XP.
    @discardableResult
    public static func award(_ kind: XPBonus.Kind, on day: Date, goalId: UUID? = nil, key what: String? = nil, ledger: inout DayLedger,
                             calendar cal: Calendar) -> XPBonus? {
        let key = DayKeys.key(day, cal)
        let today = ledger.bonuses.filter { $0.day == key }
        guard !today.contains(where: { $0.kind == kind && $0.key == what }) else { return nil }
        // v2.1: quests and the group's bonuses have room beside v2.0's, still small next to a normal day.
        let cap = max(kind.isGame ? 40 : 10, normalDay(ledger) / (kind.isGame ? 4 : 10))
        let give = min(kind.xp, cap - today.filter { $0.kind.isGame == kind.isGame }.reduce(0) { $0 + $1.xp })
        guard give > 0 else { return nil }
        var b = XPBonus(day: key, kind: kind, xp: give, goalId: goalId)
        b.key = what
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

/// v2.1 §6.2: the daily goal you pick, in XP (minutes of work). It is `Preferences.dailyWorkTarget`, today's ring.
public enum DailyGoal {
    public static let presets: [(name: String, xp: Int)] = [("Casual", 30), ("Regular", 60), ("Serious", 120), ("Intense", 180)]
    public static let standard = 60

    public static func xp(_ prefs: Preferences) -> Int { prefs.dailyWorkTarget ?? standard }

    /// v2.1 §9: today's goal: low energy or a rough day (today's latest mood) asks three quarters of it.
    public static func today(_ prefs: Preferences, moods: [MoodEntry], now: Date, calendar cal: Calendar) -> Int {
        adjusted(xp(prefs), for: moods.filter { cal.isDate($0.at, inSameDayAs: now) }.max { $0.at < $1.at })
    }

    public static func adjusted(_ base: Int, for mood: MoodEntry?) -> Int {
        guard let mood, (mood.energy ?? 3) <= 2 || mood.mood <= 2 else { return base }
        return max(Streaks.litMinutes, Int((Double(base) * 0.75 / 5).rounded()) * 5)
    }

    /// "Regular · 60 XP", or "75 XP" for one set by hand.
    public static func title(_ xp: Int) -> String {
        presets.first { $0.xp == xp }.map { "\($0.name) · \(xp) XP" } ?? "\(xp) XP"
    }
}

/// v2.1 §6.1: the streak counts lit days. One real thing lights a day: 15 minutes of focused work, a queue item done,
/// or the evening deck confirmed. A missed day is saved by double the minimum within two days, else by a freeze
/// (earned per six hours of work, two held at most); days off planned ahead keep it without counting. A day is
/// settled once those two days are over, so neither today nor the two before it break the streak yet.
public enum Streaks {
    public static let freezeMinutes = 360, maxFreezes = 2
    /// The focused minutes that light a day; double it repairs a missed one.
    public static let litMinutes = 15
    public static let repairDays = 2
    /// The streaks you can commit to, in order.
    public static let goals = [7, 14, 30, 100]

    public enum LitBy: String, Sendable {
        case work, queue, deck

        public var title: String {
            switch self {
            case .work: return "\(Streaks.litMinutes) minutes of work"
            case .queue: return "a queue item done"
            case .deck: return "the day confirmed"
            }
        }
    }

    /// Lights a day. True the first time, for the animation.
    @discardableResult
    public static func light(_ day: Date, ledger: inout DayLedger, calendar cal: Calendar) -> Bool {
        ledger.lit.insert(DayKeys.key(day, cal)).inserted
    }

    /// Lights every day whose work reached the minimum; returns the days lit just now.
    @discardableResult
    public static func lightFromWork(_ ledger: inout DayLedger) -> [DayKey] {
        ledger.days.filter { $0.value.work >= litMinutes }.keys.sorted().filter { ledger.lit.insert($0).inserted }
    }

    /// A queue item of today's is done: a task it asks for finished today, or worked for all of today's ask.
    public static func queueItemDone(_ budget: DayBudget?, items: [WorkItem], entries: [Entry], now: Date, calendar cal: Calendar) -> Bool {
        guard let budget, cal.isDate(budget.day, inSameDayAs: now) else { return false }
        return budget.asks.contains { id, ask in
            if let item = items.first(where: { $0.id == id }), item.isDone, let at = item.doneAt, cal.isDate(at, inSameDayAs: now) { return true }
            return ask > 0 && TaskProgress.loggedToday(id, entries: entries, now: now, calendar: cal) >= ask
        }
    }

    static func keyDays(_ key: DayKey, _ n: Int, _ cal: Calendar) -> DayKey? {
        DayKeys.date(key, cal).flatMap { cal.date(byAdding: .day, value: n, to: $0) }.map { DayKeys.key($0, cal) }
    }

    /// A day the streak goes over without counting it.
    static func bridges(_ k: DayKey, _ ledger: DayLedger) -> Bool {
        ledger.frozen.contains(k) || ledger.repaired[k] != nil || ledger.daysOff.contains(k)
    }

    public static func settle(_ ledger: inout DayLedger, today: Date, calendar cal: Calendar) {
        let start = cal.startOfDay(for: today)
        guard let last = cal.date(byAdding: .day, value: -(repairDays + 1), to: start) else { return }
        let first = ledger.settledThrough.flatMap { DayKeys.date($0, cal) }.flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
            ?? (ledger.lit.min() ?? ledger.days.keys.min()).flatMap { DayKeys.date($0, cal) }
        guard var day = first, day <= last else { return }
        var used = Set(ledger.repaired.values)
        while day <= last {
            let key = DayKeys.key(day, cal)
            ledger.freezeMinutes += ledger.days[key]?.work ?? 0
            while ledger.freezeMinutes >= freezeMinutes {
                ledger.freezeMinutes -= freezeMinutes
                ledger.freezes = min(maxFreezes, ledger.freezes + 1)
            }
            let alive = keyDays(key, -1, cal).map { ledger.lit.contains($0) || bridges($0, ledger) } ?? false
            if alive, !ledger.lit.contains(key), !bridges(key, ledger) {
                let by = (1...repairDays).compactMap { keyDays(key, $0, cal) }
                    .first { (ledger.days[$0]?.work ?? 0) >= 2 * litMinutes && !used.contains($0) }
                if let by {
                    ledger.repaired[key] = by
                    used.insert(by)
                } else if ledger.freezes > 0 {
                    ledger.freezes -= 1
                    ledger.frozen.insert(key)
                }
            }
            ledger.settledThrough = key
            day = cal.date(byAdding: .day, value: 1, to: day) ?? last.addingTimeInterval(86400)
        }
    }

    /// Lit days in a row. Days not settled yet (today and the two before) can still be lit or saved, so they don't
    /// break it.
    public static func current(_ ledger: DayLedger, today: Date, calendar cal: Calendar) -> Int {
        run(ledger, today: today, calendar: cal).count
    }

    /// The run up to today: its length and whether a freeze or a repair kept it (else it's a perfect streak).
    public static func run(_ ledger: DayLedger, today: Date, calendar cal: Calendar) -> (count: Int, saved: Bool) {
        var day = cal.startOfDay(for: today), n = 0, saved = false
        let pending = cal.date(byAdding: .day, value: -repairDays, to: day) ?? day
        while n < 3660 {
            let k = DayKeys.key(day, cal)
            if ledger.lit.contains(k) {
                n += 1
            } else if bridges(k, ledger) {
                if !ledger.daysOff.contains(k) { saved = true }
            } else if day < pending {
                break
            }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return (n, saved)
    }

    /// A gold flame: a streak no freeze or repair had to keep.
    public static func isPerfect(_ ledger: DayLedger, today: Date, calendar cal: Calendar) -> Bool {
        let r = run(ledger, today: today, calendar: cal)
        return r.count > 0 && !r.saved
    }

    public static func litToday(_ ledger: DayLedger, now: Date, calendar cal: Calendar) -> Bool {
        ledger.lit.contains(DayKeys.key(now, cal))
    }

    /// The commitment after this one ("Commit to 14 days"), nil past the last.
    public static func nextGoal(after goal: Int?) -> Int? {
        guard let goal else { return goals.first }
        return goals.first { $0 > goal }
    }

    /// §5.10, v2.1: the shared streak counts days both of you lit (today and yesterday can still be lit).
    public static func shared(_ mine: Set<DayKey>, _ theirs: Set<DayKey>, today: Date, calendar cal: Calendar) -> Int {
        var day = cal.startOfDay(for: today), n = 0, grace = 2
        let both = mine.intersection(theirs)
        while n < 3660 {
            if both.contains(DayKeys.key(day, cal)) { n += 1; grace = 0 } else if grace > 0 { grace -= 1 } else { break }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return n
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
