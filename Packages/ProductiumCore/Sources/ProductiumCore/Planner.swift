import Foundation

public struct PlannerInput: Sendable {
    public var now: Date
    public var calendar: Calendar
    public var items: [WorkItem]
    public var preferences: Preferences
    public var learned: LearnedModel
    public var health: [HealthDay]
    public var moods: [MoodEntry]
    public var locked: [PlannedBlock]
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
    public var pullForwardMinutes = 0
    /// v1.8: the last plan's future work sessions; ones that still fit stay where they were.
    public var previous: [PlannedBlock] = []
    var conservativeThrough: Date?
    var lightenToday = true
    var margin: [UUID: Int] = [:]

    public init(now: Date, calendar: Calendar = .current, items: [WorkItem],
                preferences: Preferences = Preferences(),
                learned: LearnedModel = LearnedModel(), health: [HealthDay] = [], moods: [MoodEntry] = [],
                locked: [PlannedBlock] = [], routines: [Routine] = Routine.defaults,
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
        self.locked = locked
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
        let high = run.widened ? conservative(input) : run.conservative
        return (run.plan, high.map { forecast(likely: run.plan, high: $0) })
    }

    /// The plan, the conservative plan it was checked against, and whether it dropped the last plan's sessions.
    static func planned(_ input: PlannerInput) -> (plan: Plan, conservative: (plan: Plan, ids: Set<UUID>)?, widened: Bool) {
        var input = input
        var widened = false
        var plan = lightened(input)
        // v1.8: keep the last plan where it still works; widen to a fresh plan only if that fits better.
        if !input.previous.isEmpty, squeeze(plan) > 0 {
            var fresh = input
            fresh.previous = []
            let fresher = lightened(fresh)
            if squeeze(fresher) < squeeze(plan) {
                plan = fresher
                input = fresh
                widened = true
            }
        }
        // v1.8: when the week is short at the high estimates, today's spare capacity takes that work early.
        let conservativePlan = conservative(input)
        if let (high, ids) = conservativePlan {
            var short: [UUID: Int] = [:]
            for b in high.blocks where b.usesFreeTime || b.borrowsSleep {
                if let id = b.itemId, ids.contains(id) { short[id, default: 0] += b.minutes }
            }
            for (id, m) in high.shortfalls where ids.contains(id) { short[id, default: 0] += m }
            if !short.isEmpty {
                var pulled = input
                pulled.margin = short
                let early = lightened(pulled)
                if squeeze(early) <= squeeze(plan) { plan = early }
            }
        }
        plan.blocks = Palette.paint(plan.blocks, items: input.items,
                                    colors: input.preferences.colors)
        return (plan, conservativePlan, widened)
    }

    static func squeeze(_ p: Plan) -> Int {
        p.shortfalls.values.reduce(0, +) + p.sleepTradeoffMinutes + p.blocks.filter(\.usesFreeTime).reduce(0) { $0 + $1.minutes }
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
        ctx.allocate(ctx.buildDemands())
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
        trial.margin = [:]
        return (allocated(trial), ids)
    }

    public static func wakePlan(for day: Date, input: PlannerInput) -> WakePlan {
        let range = Days.dayInterval(day, input.calendar)
        return Context(input: input, range: range).wakePlan(on: range.start)
    }

    public static func merge(previous: Plan, new: Plan, now: Date, calendar: Calendar) -> Plan {
        let keep = previous.blocks.filter { $0.end <= now && calendar.isDate($0.start, inSameDayAs: now) }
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
        let kept: [UUID: [PlannedBlock]]
        var keptUsed: [UUID: Int] = [:]
        var marginLeft: [UUID: Int]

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
            self.kept = Dictionary(grouping: input.previous.filter { $0.isStudy && $0.itemId != nil && !$0.usesFreeTime && !$0.borrowsSleep },
                                   by: { $0.itemId! }).mapValues { $0.sorted { $0.start > $1.start } }
            self.marginLeft = input.margin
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

        mutating func allocate(_ demands: [Demand]) {
            let steps = Dictionary(grouping: input.items.filter { $0.isOpen && $0.parentId != nil }, by: \.parentId)
            let byItem = Dictionary(grouping: demands, by: { $0.item.id })
            var eligible = demands.filter { $0.item.parentId == nil }
            var chains = steps.values.map { $0.sorted(by: WorkItem.stepOrder) }
            var after: [UUID: Date] = [:]
            var released = input.pullForwardMinutes
            while !eligible.isEmpty || !chains.isEmpty {
                for chain in chains {
                    let step = chain[0]
                    let work = byItem[step.id] ?? []
                    if let prior = step.prerequisiteStep, (shortfalls[prior] ?? 0) > 0 {
                        shortfalls[step.id, default: 0] += work.reduce(0) { $0 + $1.minutes }
                        continue
                    }
                    eligible += work.map { demand in
                        var d = demand
                        d.earliest = max(d.earliest, after[step.id] ?? input.now)
                        d.floor = max(d.floor ?? input.now, after[step.id] ?? input.now)
                        if orderedSteps.contains(step.id) { d.preferredDay = dayIndex(of: d.earliest) }
                        return d
                    }
                }
                allocateBatch(eligible, released: &released)
                eligible.removeAll()
                // v1.8: a step that's short or has nothing left doesn't hide the steps after it.
                chains = chains.compactMap { chain in
                    guard chain.count > 1 else { return nil }
                    after[chain[1].id] = lastSessionEnd(chain[0].id) ?? after[chain[0].id] ?? input.now
                    return Array(chain.dropFirst())
                }
            }
        }

        /// Puts the demand where the last plan had this task's sessions, latest first, so work done early frees
        /// the nearest session rather than a later one.
        mutating func keepPrevious(_ d: inout Demand) {
            for b in kept[d.item.id] ?? [] where d.minutes > 0 {
                let used = keptUsed[b.id] ?? 0
                let take = min(d.minutes, b.minutes - used)
                guard take >= Planner.minChunk, d.minutes == take || d.minutes - take >= Planner.minChunk,
                      d.item.sessionMinutes.map({ $0 == take }) ?? true else { continue }
                let start = b.start.addingTimeInterval(Double(used) * 60)
                let end = start.addingTimeInterval(Double(take) * 60)
                guard d.isReview ? start >= d.earliest && end <= d.latest : start >= (d.floor ?? d.earliest) && end <= d.item.due,
                      start >= nowRounded else { continue }
                let di = dayIndex(of: start)
                guard days.indices.contains(di) else { continue }
                let day = days[di]
                if let maxDay = d.item.maxMinutesPerDay, (day.itemMinutes[d.item.id] ?? 0) + take > maxDay { continue }
                guard day.studyUsed + take <= day.studyCap, take <= day.maxBlock,
                      day.freeTotal - day.consumed - take >= day.freeFloor,
                      let ii = day.free.firstIndex(where: { $0.start <= start && end <= $0.end && (!$0.light || d.item.isLight) })
                else { continue }
                commit(demand: d, length: take, dayIndex: di, intervalIndex: ii, start: start, usesFreeTime: false, borrowsSleep: false)
                keptUsed[b.id] = used + take
                d.minutes -= take
            }
        }

        func lastSessionEnd(_ id: UUID) -> Date? {
            let fixed = entryDays.values.flatMap { $0 }.filter { $0.taskId == id && $0.source == .you && $0.end > input.now && !$0.running }
            return (fixed.map(\.end) + (blocks + input.locked).filter { $0.itemId == id }.map(\.end)).max()
        }

        mutating func allocateBatch(_ demandsIn: [Demand], released: inout Int) {
            let demands = demandsIn.sorted {
                if $0.latest != $1.latest { return $0.latest < $1.latest }
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.item.id.uuidString < $1.item.id.uuidString
            }
            let pending = placeEarlyOrKept(demands, released: &released)
            let unplaced = pending.compactMap { placeWithFallbacks($0, modes: [.normal(span: 3), .wide]) }
            let crunched = placeCrunched(unplaced)
            let afterSleep = crunched.compactMap { borrowSleep(for: $0) }
            displaceOrFallShort(afterSleep)
        }

        /// Pass 1: pulled-forward work and margin go today; the rest keeps the last plan's slots where it can.
        mutating func placeEarlyOrKept(_ demands: [Demand], released: inout Int) -> [Demand] {
            var pending: [Demand] = []
            let todayEnd = Days.dayInterval(input.now, cal).end
            for var d in demands {
                if released >= d.minutes, !d.isReview, (d.item.notBefore ?? input.now) < todayEnd {
                    var early = d
                    early.earliest = max(d.item.parentId == nil ? input.now : d.earliest, d.item.notBefore ?? input.now)
                    if place(&early, length: d.minutes, mode: .today) {
                        released -= d.minutes
                        continue
                    }
                }
                if marginLeft[d.item.id, default: 0] > 0, !d.isReview {
                    var early = d
                    early.earliest = d.floor ?? d.earliest
                    if place(&early, length: d.minutes, mode: .today) {
                        marginLeft[d.item.id, default: 0] -= d.minutes
                        continue
                    }
                }
                keepPrevious(&d)
                if d.minutes > 0 { pending.append(d) }
            }
            return pending
        }

        /// Pass 3: what still doesn't fit uses free time, most valuable first.
        mutating func placeCrunched(_ unplaced: [Demand]) -> [Demand] {
            var stillUnplaced: [Demand] = []
            for d in unplaced.sorted(by: { $0.value > $1.value }) {
                guard var leftover = placeWithFallbacks(d, modes: [.crunch]) else { continue }
                // v1.8: work spread over later days starts earlier rather than not fit.
                if let floor = leftover.floor, floor < leftover.earliest {
                    leftover.earliest = floor
                    guard let rest = placeWithFallbacks(leftover, modes: [.wide, .crunch]) else { continue }
                    leftover = rest
                }
                stillUnplaced.append(leftover)
            }
            return stillUnplaced
        }

        /// Pass 5: takes less important work's time, or records the shortfall.
        mutating func displaceOrFallShort(_ demands: [Demand]) {
            let horizonEnd = days.last.flatMap { cal.date(byAdding: .day, value: 1, to: $0.start) } ?? input.now
            for d in demands {
                if d.latest >= horizonEnd && d.item.parentId == nil { continue }
                if let leftover = displace(for: d) {
                    shortfalls[leftover.item.id, default: 0] += leftover.minutes
                }
            }
        }

        mutating func placeWithFallbacks(_ d: Demand, modes: [Mode]) -> Demand? {
            var demand = d
            for mode in modes {
                if mode.isCrunch { demand.latest = demand.item.due }
                while demand.minutes > 0 {
                    if place(&demand, length: demand.minutes, mode: mode) { return nil }
                    if demand.item.sessionMinutes != nil { break }
                    if mode.isCrunch {
                        let minutes = demand.minutes
                        if minutes > Planner.minChunk, stride(from: minutes - 1, through: Planner.minChunk, by: -1)
                            .contains(where: { place(&demand, length: $0, mode: mode) }) { continue }
                    } else {
                        let half = max(Planner.minSession(demand.item.kind), demand.minutes / 2)
                        if half < demand.minutes, place(&demand, length: half, mode: mode) { continue }
                    }
                    break
                }
            }
            return demand.minutes > 0 ? demand : nil
        }

        mutating func place(_ d: inout Demand, length: Int, mode: Mode) -> Bool {
            let earliestDay = max(0, dayIndex(of: d.earliest))
            let latestDay = min(days.count - 1, dayIndex(of: d.latest))
            guard earliestDay <= latestDay else { return false }
            var lastDay = latestDay
            if case .normal(let span) = mode { lastDay = min(latestDay, earliestDay + span) }
            if case .today = mode {
                guard earliestDay == 0 else { return false }
                lastDay = 0
            }

            var best: (score: Double, day: Int, interval: Int, start: Date)?
            let len = Double(length) * 60
            let mine = blocks.filter { $0.itemId == d.item.id }
            let spaced = mode.isNormal
            for di in earliestDay...lastDay {
                let day = days[di]
                let (cap, minFree): (Int, Int)
                switch mode {
                case .crunch: (cap, minFree) = (Int.max, 0)
                default: (cap, minFree) = (day.studyCap, day.freeFloor)
                }
                if let maxDay = d.item.maxMinutesPerDay, (day.itemMinutes[d.item.id] ?? 0) + length > maxDay { continue }
                guard day.studyUsed + length <= cap, length <= day.maxBlock,
                      day.freeTotal - day.consumed - length >= minFree else { continue }
                for (ii, iv) in day.free.enumerated() {
                    if iv.light && !d.item.isLight { continue }
                    var s = max(iv.start, d.earliest)
                    let hardEnd = min(iv.end, d.latest)
                    // At most 24 candidate starts, spread over the whole interval (15 minutes apart, wider for a long
                    // free day) so a 12-hour Saturday's evening is scored too.
                    let room = hardEnd.timeIntervalSince(s) - len
                    let step = max(900, (room / 23 / 900).rounded(.up) * 900)
                    var tries = 0
                    while s.addingTimeInterval(len) <= hardEnd && tries < 24 {
                        // v1.7.4: two sessions of one task less than an hour apart only when nothing else fits.
                        if spaced, mine.contains(where: { $0.start < s.addingTimeInterval(len + 3600) && $0.end > s.addingTimeInterval(-3600) }) {
                            s = s.addingTimeInterval(step)
                            tries += 1
                            continue
                        }
                        let sc = score(start: s, length: length, day: day, demand: d, earliestDay: earliestDay,
                                       atIntervalStart: s == iv.start, intervalEnd: iv.end, mine: mine)
                        if best == nil || sc > best!.score { best = (sc, di, ii, s) }
                        let t = s.timeIntervalSinceReferenceDate
                        s = Date(timeIntervalSinceReferenceDate: (floor(t / 900) * 900) + step)
                        tries += 1
                    }
                }
            }
            guard let b = best else { return false }
            commit(demand: d, length: length, dayIndex: b.day, intervalIndex: b.interval, start: b.start,
                   usesFreeTime: mode.isCrunch, borrowsSleep: false)
            d.minutes -= length
            return true
        }

        func score(start: Date, length: Int, day: Day, demand: Demand, earliestDay: Int,
                   atIntervalStart: Bool, intervalEnd: Date, mine: [PlannedBlock] = []) -> Double {
            if orderedSteps.contains(demand.item.id) { return -start.timeIntervalSince(demand.earliest) }
            let hour = cal.component(.hour, from: start.addingTimeInterval(Double(length) * 30))
            let alert = EnergyModel.alertness(hour: hour, chronotype: chronotype, learned: input.learned)
            let difficulty = Double(demand.item.difficulty) / 3.0
            var s = alert * (0.4 + difficulty)
            if let p = demand.preferredDay {
                s -= Double(abs(day.index - p)) * 0.7
            } else {
                s -= Double(day.index - earliestDay) * 0.12
            }
            s -= Double(day.itemCounts[demand.item.id] ?? 0) * 1.2
            // v1.7.4: a second session of the same task the same day needs at least an hour between them.
            let end = start.addingTimeInterval(Double(length) * 60)
            if mine.contains(where: { $0.start < end.addingTimeInterval(3600) && $0.end > start.addingTimeInterval(-3600) }) { s -= 0.8 }
            s -= Double(day.studyUsed) / Double(max(1, day.studyCap)) * 0.35
            if day.workEnd.timeIntervalSince(start.addingTimeInterval(Double(length) * 60)) < 45 * 60 { s -= 0.15 }
            if atIntervalStart { s += 0.05 }
            if intervalEnd.timeIntervalSince(start) / 60 - Double(length) < 10 { s += 0.03 }
            return s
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

        mutating func borrowSleep(for d: Demand) -> Demand? {
            var demand = d
            let latestDay = min(days.count - 1, dayIndex(of: d.latest))
            let earliestDay = max(0, dayIndex(of: d.earliest))
            guard earliestDay <= latestDay else { return demand }
            for di in stride(from: latestDay, through: earliestDay, by: -1) where demand.minutes > 0 {
                let day = days[di]
                let borrowedNights = Set(days.filter { $0.borrowed > 0 }.map(\.index))
                let nextDayStart = cal.date(byAdding: .day, value: 1, to: day.start) ?? day.start
                let nextDayEnd = cal.date(byAdding: .day, value: 2, to: day.start) ?? day.start
                let memoryNext = input.items.contains {
                    $0.isOpen && $0.kind.isMemoryBased && $0.due >= nextDayStart && $0.due < nextDayEnd
                }
                let night = SleepPolicy.NightContext(dayIndex: di, workEnd: day.workEnd, alreadyBorrowed: day.borrowed,
                                                     memoryDueNextDay: memoryNext, borrowedNightIndices: borrowedNights,
                                                     lastNightDebtMinutes: lastNightDebt)
                let allow = SleepPolicy.allowance(item: d.item, now: input.now, night: night, prefs: prefs)
                let start = day.workEnd
                guard start >= d.earliest, start >= nowRounded else { continue }
                let ruleEnd = limits(day.start).noStudyAfter.map { at(day.start, $0) } ?? d.item.due
                let deadline = d.isReview ? min(d.latest, d.item.due) : d.item.due
                var end = min(deadline, ruleEnd)
                for b in day.fixed where b.end > start { end = min(end, b.start) }
                for e in overnightEntries where e.start < day.start && e.end > start && e.busy && !e.running {
                    end = min(end, e.start)
                }
                for e in fixedEntries(on: nextDayStart) where e.end > start { end = min(end, e.start) }
                let take = d.item.sessionMinutes.map { min(allow, $0) } ?? min(allow, demand.minutes)
                let available = max(0, Int(end.timeIntervalSince(start) / 60))
                let length = min(take, available, day.maxBlock,
                                 (d.item.maxMinutesPerDay ?? Int.max) - (day.itemMinutes[d.item.id] ?? 0))
                guard length >= Planner.minChunk, d.item.sessionMinutes.map({ $0 == length }) ?? true else { continue }
                var copy = demand
                copy.hint = SleepPolicy.recoveryAdvice(minutes: length)
                commit(demand: copy, length: length, dayIndex: di, intervalIndex: 0, start: start,
                       usesFreeTime: false, borrowsSleep: true)
                days[di].borrowed += length
                days[di].workEnd = start.addingTimeInterval(Double(length) * 60)
                demand.minutes -= length
            }
            return demand.minutes > 0 ? demand : nil
        }

        mutating func displace(for d: Demand) -> Demand? {
            var demand = d
            let items = Dictionary(uniqueKeysWithValues: input.items.map { ($0.id, $0) })
            while demand.minutes >= Planner.minChunk {
                let candidates = blocks.indices.filter { i in
                    let b = blocks[i]
                    guard b.isStudy, !b.borrowsSleep, let id = b.itemId, id != d.item.id, let other = items[id],
                          other.parentId == nil, other.importance <= d.item.importance - 2,
                          b.start >= d.earliest, b.end <= d.latest else { return false }
                    let di = dayIndex(of: b.start)
                    guard days.indices.contains(di) else { return false }
                    let take = min(b.minutes, demand.minutes)
                    guard take >= Planner.minChunk, take <= days[di].maxBlock,
                          d.item.sessionMinutes.map({ $0 == take }) ?? true,
                          other.sessionMinutes == nil || take == b.minutes,
                          (d.item.maxMinutesPerDay ?? Int.max) - (days[di].itemMinutes[d.item.id] ?? 0) >= take else { return false }
                    return d.item.isLight || !openEntries(on: days[di].start).contains { $0.start < b.end && b.start < $0.end }
                }
                guard let idx = candidates.min(by: {
                    (items[blocks[$0].itemId!]?.importance ?? 0, blocks[$0].start) <
                    (items[blocks[$1].itemId!]?.importance ?? 0, blocks[$1].start)
                }), let oldId = blocks[idx].itemId, let oldItem = items[oldId] else { break }
                let old = blocks[idx]
                let take = min(old.minutes, demand.minutes)
                let di = dayIndex(of: old.start)
                days[di].itemMinutes[oldId, default: 0] -= take
                days[di].itemMinutes[d.item.id, default: 0] += take
                days[di].itemCounts[d.item.id, default: 0] += 1
                blocks[idx].id = Planner.stableUUID("b|\(d.item.id)|\(Int(old.start.timeIntervalSince1970))")
                blocks[idx].itemId = d.item.id
                blocks[idx].title = d.title
                blocks[idx].hint = d.hint
                blocks[idx].kind = d.isReview ? .review : .work
                if take < old.minutes {
                    blocks[idx].end = old.start.addingTimeInterval(Double(take) * 60)
                    var rest = old
                    rest.id = Planner.stableUUID("b|\(oldId)|\(Int(blocks[idx].end.timeIntervalSince1970))")
                    rest.start = blocks[idx].end
                    blocks.append(rest)
                } else {
                    days[di].itemCounts[oldId, default: 0] -= 1
                }
                shortfalls[oldId, default: 0] += take
                demand.minutes -= take
                warnings.append(PlanWarning(level: .caution,
                    message: "Moved \(take) min from “\(oldItem.title)” to “\(d.item.title)” because it matters more.", itemId: oldId))
            }
            return demand.minutes > 0 ? demand : nil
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

            let borrowed = days.reduce(0) { $0 + $1.borrowed }
            if borrowed > 0 {
                warnings.append(PlanWarning(level: .info, message: "As you chose, this plan has \(borrowed) min less sleep."))
            }
            for day in days where day.studyUsed > Int(Double(capacity(day.isSchoolDay)) * 1.1) {
                let f = DateFormatter.local("EEEE", cal)
                warnings.append(PlanWarning(level: .caution, message: "\(f.string(from: day.start)) is heavy (\(minutesLabel(day.studyUsed)) of work). Starting earlier this week makes it lighter."))
            }
            var mutes: [NudgeMute] = []
            for day in days {
                let lim = limits(day.start)
                if lim.muteAll == true { mutes.append(NudgeMute(day: day.start, kind: nil)) }
                let kinds = lim.mute ?? []
                for k in kinds.sorted(by: { $0.rawValue < $1.rawValue }) { mutes.append(NudgeMute(day: day.start, kind: k)) }
            }
            return Plan(generatedAt: input.now, blocks: all, warnings: warnings, shortfalls: shortfalls,
                        sleepTradeoffMinutes: borrowed, loadFactor: input.learned.loadFactor * todayFactor,
                        wakePlans: wakePlans, mutes: input.rules.isEmpty ? nil : mutes)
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
