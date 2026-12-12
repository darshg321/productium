import Foundation

public struct PlannerInput: Sendable {
    public var now: Date
    public var calendar: Calendar
    public var items: [WorkItem]
    public var preferences: Preferences
    public var learned: LearnedModel
    public var health: [HealthDay]
    public var moods: [MoodEntry]
    public var routines: [Routine]
    public var horizonDays: Int
    public var policy: BehaviourPolicy
    public var beliefs: Beliefs
    public var dayRules: DayRuleBook
    /// v1.2 O3: fixed Entries (classes, events, pinned task sessions) the plan works around, and past entries with a
    /// `taskId` (finished sessions, for numbering). `plan` entries are ignored: the plan is what this makes.
    public var entries: [Entry]
    /// v1.2: rules whose `limits` change the planner on their days.
    public var rules: [Rule]
    public var categories: CategoryTree
    /// v1.2 D7: things done on most days at a similar time get their slot (`Habits.detect`).
    public var habits: [Habit] = []
    /// v1.2 H3: tasks like ones you usually drop (`TaskHistory.atRisk`): a starter session first, early, and weighted up.
    public var atRisk: Set<UUID> = []
    /// v2.0: goals the queue is balanced across (each by its weekly target).
    public var goals: [Goal] = []
    /// v2.0 §5.10: the task a group member picked for today: it leads today's queue.
    public var first: UUID?
    var conservativeThrough: Date?
    var lightenToday = true

    public init(now: Date, calendar: Calendar = .current, items: [WorkItem],
                preferences: Preferences = Preferences(),
                learned: LearnedModel = LearnedModel(), health: [HealthDay] = [], moods: [MoodEntry] = [],
                routines: [Routine] = Routine.defaults,
                horizonDays: Int = 14, policy: BehaviourPolicy = BehaviourPolicy(),
                beliefs: Beliefs = Beliefs(), dayRules: DayRuleBook = DayRuleBook(),
                entries: [Entry] = [], rules: [Rule] = [], categories: CategoryTree = CategoryTree()) {
        self.entries = entries
        self.rules = rules
        self.categories = categories
        self.dayRules = dayRules
        self.policy = policy
        self.beliefs = beliefs
        self.now = now
        self.calendar = calendar
        self.items = items
        self.preferences = preferences
        self.learned = learned
        self.health = health
        self.moods = moods
        self.routines = routines
        self.horizonDays = max(1, min(42, horizonDays))
    }
}

public enum Planner {
    static let step: TimeInterval = 5 * 60
    static let morningRoutineMinutes = 40
    static let minChunk = 15
    /// v1.5 C2: the shortest session a task is cut into (reading tolerates a bit less). Leftovers can be shorter.
    static func minSession(_ kind: TaskKind) -> Int { kind == .reading ? 25 : 30 }

    public static func plan(_ input: PlannerInput) -> Plan { planned(input).plan }

    /// The plan and what `forecastEstimates(input, likely:)` gives for it, reusing the plan's conservative run.
    public static func planWithForecast(_ input: PlannerInput) -> (plan: Plan, forecast: EstimateForecast?) {
        let run = planned(input)
        return (run.plan, run.conservative.map { forecast(likely: run.plan, high: $0) })
    }

    /// The plan and the conservative plan it can be checked against.
    static func planned(_ input: PlannerInput) -> (plan: Plan, conservative: (plan: Plan, ids: Set<UUID>)?) {
        var plan = lightened(input)
        plan.blocks = Palette.paint(plan.blocks, items: input.items, colors: input.preferences.colors)
        return (plan, conservative(input))
    }

    /// How far a plan is from fitting: what's short, and what its days ask past their caps.
    static func squeeze(_ p: Plan) -> Int {
        p.shortfalls.values.reduce(0, +) + (p.days ?? []).reduce(0) { $0 + max(0, $1.share - $1.cap) }
    }

    /// A lighter hard day only when the week has room to take the work.
    static func lightened(_ input: PlannerInput) -> Plan {
        let plan = allocated(input)
        guard input.lightenToday, plan.loadFactor < input.learned.loadFactor else { return plan }
        var full = input
        full.lightenToday = false
        let unlightened = allocated(full)
        return squeeze(unlightened) < squeeze(plan) ? unlightened : plan
    }

    static func allocated(_ input: PlannerInput) -> Plan {
        var ctx = Context(input: input)
        ctx.buildDays()
        ctx.level()
        return ctx.finish()
    }

    public struct EstimateForecast: Sendable {
        public let likelyShortfalls: [UUID: Int]
        public let conservativeShortfalls: [UUID: Int]
    }

    public static func forecastEstimates(_ input: PlannerInput, likely: Plan) -> EstimateForecast? {
        conservative(input).map { forecast(likely: likely, high: $0) }
    }

    static func forecast(likely: Plan, high: (plan: Plan, ids: Set<UUID>)) -> EstimateForecast {
        EstimateForecast(likelyShortfalls: likely.shortfalls.filter { high.ids.contains($0.key) },
                         conservativeShortfalls: high.plan.shortfalls.filter { high.ids.contains($0.key) })
    }

    /// The plan at the high estimates of what's due in the next seven days, and those tasks.
    static func conservative(_ input: PlannerInput) -> (plan: Plan, ids: Set<UUID>)? {
        guard let end = input.calendar.date(byAdding: .day, value: min(7, input.horizonDays),
                                            to: input.calendar.startOfDay(for: input.now)) else { return nil }
        let due = input.items.filter { $0.isOpen && $0.due > input.now && $0.due < end }
        guard due.contains(where: { ($0.estimateBounds?.upper ?? 0) > $0.estimateMinutes }) else { return nil }
        let ids = Set(due.map(\.id))
        var trial = input
        trial.conservativeThrough = end
        return (allocated(trial), ids)
    }

    public static func wakePlan(for day: Date, input: PlannerInput) -> WakePlan {
        let range = Days.dayInterval(day, input.calendar)
        return Context(input: input, range: range).wakePlan(on: range.start)
    }

    /// Today's past blocks stay, except forecast work nobody did: the queue is asked in minutes, so a session that
    /// didn't happen at its forecast time hasn't been missed (v2.0 §5.4 #6).
    public static func merge(previous: Plan, new: Plan, entries: [Entry] = [], now: Date, calendar: Calendar) -> Plan {
        let keep = previous.blocks.filter { b in
            guard b.end <= now, calendar.isDate(b.start, inSameDayAs: now) else { return false }
            return !b.isStudy || Sessions.isWorked(b, entries: entries, now: now)
        }
        let keptIds = Set(keep.map(\.id))
        var merged = new
        merged.blocks = (keep + new.blocks.filter { !keptIds.contains($0.id) && $0.end > now })
            .sorted { $0.start < $1.start }
        return merged
    }

    struct Interval: Hashable {
        var start: Date
        var end: Date
        /// Inside open time (a spare, lunch): only light tasks go here.
        var light = false
        var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
    }

    struct Day {
        let index: Int
        let start: Date
        let isSchoolDay: Bool
        let wake: Date
        var workEnd: Date
        let bedtime: Date
        let nextWake: Date
        var free: [Interval]
        var fixed: [PlannedBlock]
        let studyCap: Int
        let freeFloor: Int
        let freeTotal: Int
        var maxBlock = Int.max
        var studyUsed = 0
        var consumed = 0
        var borrowed = 0
        var itemCounts: [UUID: Int] = [:]
        var itemMinutes: [UUID: Int] = [:]
    }

    struct Demand {
        var item: WorkItem
        var minutes: Int
        var earliest: Date
        var latest: Date
        var preferredDay: Int?
        var isReview: Bool
        var title: String
        var hint: String
        /// The earliest it can really start; `earliest` may be later to spread the work out.
        var floor: Date?
        /// An open-ended task's share of one day: it stays on its day or isn't asked.
        var daily = false
        /// A group member picked this for today.
        var picked = false
        var value: Double { Double(item.importance) * (1 + 0.15 * Double(item.difficulty)) }
    }

    enum Mode {
        case normal(span: Int), today, wide, crunch

        var isCrunch: Bool { if case .crunch = self { return true } else { return false } }
        var isNormal: Bool { if case .normal = self { return true } else { return false } }
    }

    struct Context {
        let input: PlannerInput
        let cal: Calendar
        let prefs: Preferences
        let chronotype: Chronotype
        let nowRounded: Date
        var days: [Day] = []
        var blocks: [PlannedBlock] = []
        var warnings: [PlanWarning] = []
        var shortfalls: [UUID: Int] = [:]
        var lastNightDebt = 0
        var todayFactor = 1.0
        var wakePlans: [WakePlan] = []
        let evaluator: DayRuleEvaluator
        /// Occurrences of the non-plan entries over the horizon, by day key.
        let entryDays: [DayKey: [DayEntry]]
        let overnightEntries: [DayEntry]
        let orderedSteps: Set<UUID>
        let timetableInEntries: Bool
        var budgets: [DayBudget] = []
        var openWork: [QueueItem] = []

        init(input: PlannerInput, range: DateInterval? = nil) {
            self.input = input
            let ev = DayRuleEvaluator(book: input.dayRules, calendar: input.calendar)
            self.evaluator = ev
            let today = input.calendar.startOfDay(for: input.now)
            let end = input.calendar.date(byAdding: .day, value: input.horizonDays + 1, to: today) ?? today
            let occ = Days.expand(input.entries.filter { $0.source != .plan }, in: range ?? DateInterval(start: today, end: end),
                                  now: input.now, book: input.dayRules, calendar: input.calendar, evaluator: ev)
            self.entryDays = Dictionary(grouping: occ, by: { DayKeys.key($0.start, input.calendar) })
            self.overnightEntries = occ.filter { !input.calendar.isDate($0.start, inSameDayAs: $0.end) }
            self.orderedSteps = Set(input.items.flatMap { item in item.prerequisiteStep.map { [$0, item.id] } ?? [] })
            self.timetableInEntries = Days.hasTimetable(input.entries, tree: input.categories)
            self.cal = input.calendar
            self.prefs = input.preferences
            self.chronotype = input.learned.inferredChronotype ?? Chronotype.nearest(shiftHours: input.beliefs.value("sleep.chronotype"))
            let t = input.now.timeIntervalSinceReferenceDate
            self.nowRounded = Date(timeIntervalSinceReferenceDate: (t / Planner.step).rounded(.up) * Planner.step)
        }

        func at(_ day: Date, _ tod: TimeOfDay) -> Date {
            cal.date(bySettingHour: tod.hour, minute: tod.minute, second: 0, of: day) ?? day
        }

        var routines: [Routine] {
            input.routines.filter { $0.id != "get_ready" || prefs.assumeRoutines != false }
        }

        func entries(on day: Date) -> [DayEntry] { entryDays[DayKeys.key(day, cal)] ?? [] }

        /// What the plan works around that day: everything that isn't the plan's own or open time, including task
        /// sessions you put at a time.
        func fixedEntries(on day: Date) -> [DayEntry] {
            entries(on: day).filter { $0.busy && !$0.running && $0.end > input.now }
        }

        /// Open time (spares, lunch): light work only.
        func openEntries(on day: Date) -> [DayEntry] {
            entries(on: day).filter { $0.entry.open && $0.source != .plan && $0.end > input.now }
        }

        func limits(_ day: Date) -> PlannerLimits { Rules.limits(input.rules, on: day, evaluator) }

        func isSchoolDay(_ day: Date) -> Bool {
            if timetableInEntries {
                return entries(on: day).contains { input.categories.isUnder($0.category, CategoryTree.school) }
            }
            return prefs.schoolDays.contains(cal.component(.weekday, from: day))
        }

        func wakePlan(on day: Date) -> WakePlan {
            let fromEntries = fixedEntries(on: day).filter { $0.taskId == nil }.map {
                FixedEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end,
                           kind: input.categories.isUnder($0.category, CategoryTree.school) ? .school : .other)
            }
            var base = WakePlanner.plan(for: day, events: fromEntries,
                                        routines: routines, prefs: prefs, calendar: cal,
                                        isSchoolDay: timetableInEntries ? isSchoolDay(day) : nil)
            if let w = limits(day).wake {
                let wake = at(day, w)
                base = WakePlan(day: base.day, wake: wake, leaveBy: base.leaveBy.flatMap { $0 > wake ? $0 : nil },
                                firstCommitment: base.firstCommitment, reason: "A rule you set")
            }
            return base
        }

        func capacity(_ school: Bool) -> Int {
            input.beliefs.minutes(school ? "study.schoolDayCapacity" : "study.freeDayCapacity")
        }

        var breakMinutes: Int { input.beliefs.minutes("study.breakMinutes") }
        var sleepMinutes: Int { max(SleepPolicy.hardFloorMinutes, prefs.sleepNeedMinutes) }

        func routine(_ id: String, on day: Date) -> Routine? { routines.first { $0.id == id && $0.enabled } }

        func dayIndex(of date: Date) -> Int {
            let d = cal.dateComponents([.day], from: cal.startOfDay(for: input.now), to: cal.startOfDay(for: date)).day ?? 0
            return d
        }

        mutating func commit(demand d: Demand, length: Int, dayIndex di: Int, intervalIndex ii: Int,
                             start: Date, usesFreeTime: Bool, borrowsSleep: Bool) {
            let end = start.addingTimeInterval(Double(length) * 60)
            let block = PlannedBlock(id: Planner.stableUUID("b|\(d.item.id)|\(Int(start.timeIntervalSince1970))"),
                                     kind: d.isReview ? .review : .work, start: start, end: end, title: d.title,
                                     itemId: d.item.id, hint: d.hint, borrowsSleep: borrowsSleep, usesFreeTime: usesFreeTime)
            blocks.append(block)
            var day = days[di]
            day.studyUsed += length
            day.consumed += length
            day.itemCounts[d.item.id, default: 0] += 1
            day.itemMinutes[d.item.id, default: 0] += length
            if !borrowsSleep {
                let iv = day.free[ii]
                var pieces: [Interval] = []
                if start > iv.start { pieces.append(Interval(start: iv.start, end: start, light: iv.light)) }
                var after = end
                if iv.end.timeIntervalSince(end) >= Double(breakMinutes + 5) * 60 {
                    let bEnd = end.addingTimeInterval(Double(breakMinutes) * 60)
                    blocks.append(PlannedBlock(id: Planner.stableUUID("k|\(Int(end.timeIntervalSince1970))"),
                                               kind: .breakTime, start: end, end: bEnd, title: "Break",
                                               hint: "Stand up, water, look out a window. Not your feed: scrolling doesn't let attention rest."))
                    day.consumed += breakMinutes
                    after = bEnd
                }
                if iv.end > after { pieces.append(Interval(start: after, end: iv.end, light: iv.light)) }
                day.free.replaceSubrange(ii...ii, with: pieces.filter { $0.minutes >= 5 })
            }
            days[di] = day
        }

        mutating func finish() -> Plan {
            var all = blocks
            all += lastNight()
            for day in days {
                all += day.fixed
                let windStart = day.workEnd
                let sleepStart = day.bedtime.addingTimeInterval(Double(day.borrowed) * 60)
                if prefs.assumeRoutines != false && sleepStart > windStart {
                    all.append(PlannedBlock(id: stableId("w", "wind", day.start), kind: .windDown, start: windStart, end: sleepStart,
                                            title: "Wind down", hint: "Screens off, lights low. Phone stays out of the bedroom."))
                }
                if prefs.planSleep ?? (prefs.assumeRoutines != false) {
                    all.append(PlannedBlock(id: stableId("s", "sleep", day.start), kind: .sleep, start: sleepStart, end: day.nextWake,
                                            title: "Sleep", hint: "\(minutesLabel(Int(day.nextWake.timeIntervalSince(sleepStart) / 60))) of sleep"))
                }
                for iv in day.free {
                    if iv.minutes >= 25 {
                        all.append(PlannedBlock(kind: .free, start: iv.start, end: iv.end, title: "Free"))
                    } else if iv.minutes >= 5 {
                        all.append(PlannedBlock(kind: .gap, start: iv.start, end: iv.end, title: "Short window",
                                                hint: "A few minutes. Quick review or a short read instead of scrolling."))
                    }
                }
            }
            let dayCaps = days.map { ($0.start, $0.maxBlock) }
            let fixedLength = Set(input.items.filter { $0.sessionMinutes != nil }.map(\.id))
            all = Planner.mergeAdjacent(all.filter { $0.end > input.now }.sorted { $0.start < $1.start }, fixed: fixedLength) { start in
                min(75, dayCaps.last { $0.0 <= start }?.1 ?? Int.max)
            }

            var mutes: [NudgeMute] = []
            for day in days {
                let lim = limits(day.start)
                if lim.muteAll == true { mutes.append(NudgeMute(day: day.start, kind: nil)) }
                let kinds = lim.mute ?? []
                for k in kinds.sorted(by: { $0.rawValue < $1.rawValue }) { mutes.append(NudgeMute(day: day.start, kind: k)) }
            }
            return Plan(generatedAt: input.now, blocks: all, warnings: warnings, shortfalls: shortfalls,
                        sleepTradeoffMinutes: 0, loadFactor: input.learned.loadFactor * todayFactor,
                        wakePlans: wakePlans, mutes: input.rules.isEmpty ? nil : mutes, days: budgets, open: openWork)
        }

        /// After midnight, before today's wake: last night's wind-down and sleep (same ids as yesterday's plan).
        func lastNight() -> [PlannedBlock] {
            guard let first = days.first, first.index == 0, input.now < first.wake,
                  let prev = cal.date(byAdding: .day, value: -1, to: first.start) else { return [] }
            let sleepStart = first.wake.addingTimeInterval(-Double(sleepMinutes) * 60)
            let windStart = sleepStart.addingTimeInterval(-Double(limits(prev).windDownMinutes ?? prefs.windDownMinutes) * 60)
            var out: [PlannedBlock] = []
            if prefs.assumeRoutines != false && sleepStart > windStart {
                out.append(PlannedBlock(id: stableId("w", "wind", prev), kind: .windDown, start: windStart, end: sleepStart,
                                        title: "Wind down", hint: "Screens off, lights low. Phone stays out of the bedroom."))
            }
            if prefs.planSleep ?? (prefs.assumeRoutines != false) {
                out.append(PlannedBlock(id: stableId("s", "sleep", prev), kind: .sleep, start: sleepStart, end: first.wake,
                                        title: "Sleep", hint: "\(minutesLabel(sleepMinutes)) of sleep"))
            }
            return out
        }

        func stableId(_ prefix: String, _ key: String, _ day: Date) -> UUID {
            Planner.stableUUID("\(prefix)|\(key)|\(Int(day.timeIntervalSince1970))")
        }
    }

    /// v1.5 C2: two sessions of the same task with only a break between them are one session (the break goes).
    static func mergeAdjacent(_ sorted: [PlannedBlock], fixed: Set<UUID> = [], maxMinutes: (Date) -> Int = { _ in 75 }) -> [PlannedBlock] {
        var out: [PlannedBlock] = []
        var i = 0
        while i < sorted.count {
            var b = sorted[i]
            var j = i + 1
            while b.isStudy, let id = b.itemId, !fixed.contains(id) {
                var k = j
                while k < sorted.count && sorted[k].kind == .breakTime && sorted[k].start.timeIntervalSince(b.end) < 60 { k += 1 }
                guard k < sorted.count, sorted[k].itemId == id, sorted[k].kind == b.kind,
                      !(b.sourceId?.hasPrefix("entry:") ?? false), !(sorted[k].sourceId?.hasPrefix("entry:") ?? false),
                      sorted[k].start.timeIntervalSince(b.end) <= 20 * 60,
                      sorted[k].end.timeIntervalSince(b.start) <= Double(maxMinutes(b.start)) * 60 else { break }
                b.end = sorted[k].end
                j = k + 1
            }
            out.append(b)
            i = j
        }
        return out
    }

    /// Splits free intervals at open time and marks the parts inside it light.
    static func markLight(_ free: [Interval], _ opens: [Interval]) -> [Interval] {
        guard !opens.isEmpty else { return free }
        return free.flatMap { f -> [Interval] in
            var cuts = Set([f.start, f.end])
            for o in opens where o.start < f.end && o.end > f.start { cuts.insert(max(f.start, o.start)); cuts.insert(min(f.end, o.end)) }
            let pts = cuts.sorted()
            return zip(pts, pts.dropFirst()).map { a, b in
                Interval(start: a, end: b, light: f.light || opens.contains { $0.start <= a && $0.end >= b })
            }
        }
    }

    static func subtract(_ base: [Interval], _ busy: [Interval]) -> [Interval] {
        var result = base
        for b in busy {
            var next: [Interval] = []
            for r in result {
                if b.end <= r.start || b.start >= r.end { next.append(r); continue }
                if b.start > r.start { next.append(Interval(start: r.start, end: b.start, light: r.light)) }
                if b.end < r.end { next.append(Interval(start: b.end, end: r.end, light: r.light)) }
            }
            result = next
        }
        return result.sorted { $0.start < $1.start }
    }

    static func shownMinutes(_ planned: Int, for item: WorkItem) -> Int {
        max(1, min(item.estimateMinutes, planned))
    }

    public static func stableUUID(_ s: String) -> UUID {
        var h1: UInt64 = 0xcbf29ce484222325, h2: UInt64 = 0x84222325cbf29ce4
        for b in s.utf8 {
            h1 = (h1 ^ UInt64(b)) &* 0x100000001b3
            h2 = (h2 ^ UInt64(b)) &* 0x100000001b3 ^ (h2 >> 7)
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 { bytes[i] = UInt8((h1 >> (8 * UInt64(i))) & 0xff); bytes[8 + i] = UInt8((h2 >> (8 * UInt64(i))) & 0xff) }
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

public enum DurationStyle: Sendable { case short, long }

/// `.short` "45m", "1h 30m"; `.long` "45 min", "1 hr 30 min".
public func minutesLabel(_ m: Int, _ style: DurationStyle = .short) -> String {
    let (h, r) = (m / 60, m % 60)
    switch style {
    case .short: return h == 0 ? "\(m)m" : r == 0 ? "\(h)h" : "\(h)h \(r)m"
    case .long: return h == 0 ? "\(r) min" : r == 0 ? "\(h) hr" : "\(h) hr \(r) min"
    }
}

extension PlannerInput {
    /// The same input with D7's habits and H3's at-risk tasks.
    public func with(habits: [Habit], atRisk: Set<UUID>) -> PlannerInput {
        var x = self
        x.habits = habits
        x.atRisk = atRisk
        return x
    }
}
