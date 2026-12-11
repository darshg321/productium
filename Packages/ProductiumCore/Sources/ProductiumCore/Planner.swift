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

    public static func plan(_ input: PlannerInput) -> Plan {
        var input = input
        var plan = lightened(input)
        // v1.8: keep the last plan where it still works; widen to a fresh plan only if that fits better.
        if !input.previous.isEmpty, squeeze(plan) > 0 {
            var fresh = input
            fresh.previous = []
            let widened = lightened(fresh)
            if squeeze(widened) < squeeze(plan) {
                plan = widened
                input = fresh
            }
        }
        // v1.8: when the week is short at the high estimates, today's spare capacity takes that work early.
        if let (high, ids) = conservative(input) {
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
        return plan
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
        guard let (high, ids) = conservative(input) else { return nil }
        return EstimateForecast(likelyShortfalls: likely.shortfalls.filter { ids.contains($0.key) },
                                conservativeShortfalls: high.shortfalls.filter { ids.contains($0.key) })
    }

    /// The plan at the high estimates of what's due in the next seven days, and those tasks.
    static func conservative(_ input: PlannerInput) -> (Plan, Set<UUID>)? {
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

    enum Mode { case normal(span: Int), today, wide, crunch }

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

        func routines(on day: Date) -> [Routine] {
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
                                        routines: routines(on: day), prefs: prefs, calendar: cal,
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

        func routine(_ id: String, on day: Date) -> Routine? { routines(on: day).first { $0.id == id && $0.enabled } }

        mutating func buildDays() {
            let today = cal.startOfDay(for: input.now)
            computeTodayModifiers(today: today)
            let loadFactor = input.learned.loadFactor

            for i in 0..<input.horizonDays {
                guard let day = cal.date(byAdding: .day, value: i, to: today),
                      let tomorrow = cal.date(byAdding: .day, value: 1, to: day) else { continue }
                let school = isSchoolDay(day)
                let dayRoutines = routines(on: day)
                let wp = wakePlan(on: day)
                if i > 0 || wp.wake > input.now { wakePlans.append(wp) }
                let wakeT = wp.wake
                let nextWake = wakePlan(on: tomorrow).wake
                let bedtime = nextWake.addingTimeInterval(-Double(sleepMinutes) * 60)
                let lim = limits(day)
                let windDown = prefs.assumeRoutines == false ? 0 : lim.windDownMinutes ?? prefs.windDownMinutes
                let workEnd = bedtime.addingTimeInterval(-Double(windDown) * 60)
                let ready = prefs.assumeRoutines == false ? 0 : routine("get_ready", on: day)?.minutes ?? Planner.morningRoutineMinutes
                var windowStart = wakeT.addingTimeInterval(Double(ready) * 60)
                if i == 0 { windowStart = max(windowStart, nowRounded) }

                var busy: [Interval] = []
                var fixed: [PlannedBlock] = []
                if let r = routine("get_ready", on: day) {
                    fixed.append(PlannedBlock(id: stableId("r", r.id, day), kind: .routine, start: wakeT,
                                              end: wakeT.addingTimeInterval(Double(r.minutes) * 60), title: r.name,
                                              sourceId: "routine:\(r.id)"))
                }
                let todays = fixedEntries(on: day).filter { $0.taskId == nil }.map {
                    (start: $0.start, end: $0.end,
                     kind: input.categories.isUnder($0.category, CategoryTree.school) ? CommitmentKind.school : .other)
                }
                for r in dayRoutines where r.enabled && r.anchor != .afterWake {
                    let anchored = todays.filter { r.anchorKind == nil || $0.kind == r.anchorKind }
                    var s: Date?, e: Date?
                    if r.anchor == .beforeFirstCommitment, let f = anchored.min(by: { $0.start < $1.start }) {
                        e = f.start; s = f.start.addingTimeInterval(-Double(r.minutes) * 60)
                    } else if r.anchor == .afterLastCommitment, let l = anchored.max(by: { $0.end < $1.end }) {
                        s = l.end; e = l.end.addingTimeInterval(Double(r.minutes) * 60)
                    }
                    if let s, let e {
                        busy.append(Interval(start: s, end: e))
                        fixed.append(PlannedBlock(id: stableId("r", r.id, day), kind: .routine, start: s, end: e, title: r.name,
                                                  sourceId: "routine:\(r.id)"))
                    }
                }
                for de in overnightEntries where de.start < day && de.end > day && de.end > input.now && de.busy && !de.running {
                    busy.append(Interval(start: de.start, end: de.end))
                }
                for de in fixedEntries(on: day) {
                    busy.append(Interval(start: de.start, end: de.end))
                    fixed.append(PlannedBlock(id: Planner.stableUUID("entry|\(de.id)"), kind: de.taskId != nil ? .work : .commitment,
                                              start: de.start, end: de.end, title: de.title, itemId: de.taskId,
                                              hint: de.taskId != nil ? "You chose this time" : nil, sourceId: "entry:\(de.id)"))
                }
                for b in input.locked where b.end > day && b.start < tomorrow {
                    busy.append(Interval(start: b.start, end: b.end))
                    fixed.append(b)
                }
                // v1.7.6: lunch and dinner every day at their learned times. A meal of yours near that time (logged,
                // or a timetable lunch) is that meal: the learned one steps aside.
                let beliefs = input.beliefs
                let meals = entries(on: day).filter { $0.source != .plan && input.categories.isUnder($0.category, CategoryTree.meals) }
                    + openEntries(on: day).filter { $0.title.plainKey.contains("lunch") }
                let mealCap = input.items.filter { $0.isOpen && $0.due > day }.compactMap(\.mealMinutes).min()
                for (meal, title) in [("lunch", "Lunch"), ("dinner", "Dinner")] where prefs.assumeRoutines != false {
                    let learned = beliefs.minutes("routines.\(meal)Minutes")
                    let minutes = mealCap.map { min(learned, max(10, $0)) } ?? learned
                    let s = at(day, TimeOfDay(minutes: beliefs.minutes("routines.\(meal)Time")))
                    let e = s.addingTimeInterval(Double(minutes) * 60)
                    guard minutes > 0, !meals.contains(where: { $0.start < e.addingTimeInterval(5400) && s.addingTimeInterval(-5400) < $0.end }),
                          !busy.contains(where: { $0.start < e && s < $0.end }) else { continue }
                    busy.append(Interval(start: s, end: e))
                    fixed.append(PlannedBlock(id: stableId("m", meal, day), kind: .meal, start: s, end: e, title: title))
                }

                // D7: habits keep their usual slot when it's free (planned and assumed, like any routine).
                for h in input.habits where !prefs.schoolDays.isEmpty
                    && (prefs.assumeRoutines != false || ![CategoryTree.windDown, CategoryTree.gettingReady].contains(h.category))
                    && ((prefs.planSleep ?? (prefs.assumeRoutines != false)) || h.category != CategoryTree.sleep) {
                    let s = at(day, h.start), e = s.addingTimeInterval(Double(h.minutes) * 60)
                    guard s >= wakeT, e <= bedtime, !busy.contains(where: { $0.start < e && s < $0.end }) else { continue }
                    busy.append(Interval(start: s, end: e))
                    fixed.append(PlannedBlock(id: stableId("h", h.key, day), kind: .routine, start: s, end: e, title: h.title,
                                              hint: Habits.note, sourceId: "habit:\(h.category)"))
                }

                let studyFrom = windowStart
                let studyTo = min(workEnd, lim.noStudyAfter.map { at(day, $0) } ?? workEnd)
                let window = studyFrom < studyTo ? [Interval(start: studyFrom, end: studyTo)] : []
                let opens = openEntries(on: day).map { Interval(start: $0.start, end: $0.end) }
                // v1.6 C3: no rushed session squeezed in between getting ready and leaving for school.
                let firstClass = todays.filter { $0.kind == .school }.map(\.start).min()
                let free = Planner.markLight(Planner.subtract(window, busy), opens).filter { iv in
                    iv.minutes >= 5 && !(firstClass.map { iv.end <= $0 && iv.minutes < 30 } ?? false)
                }
                let freeTotal = free.reduce(0) { $0 + $1.minutes }

                var cap = Double(capacity(school)) * loadFactor
                    * input.policy.capacityMultiplier * (lim.capacityFactor ?? 1)
                if i == 0 { cap *= todayFactor }
                let floor = Int(Double(input.beliefs.minutes(school ? "study.schoolDayFreeTime" : "study.freeDayFreeTime"))
                    * input.policy.freeTimeMultiplier)

                var d = Day(index: i, start: day, isSchoolDay: school, wake: wakeT, workEnd: workEnd,
                            bedtime: bedtime, nextWake: nextWake, free: free, fixed: fixed,
                            studyCap: Int(cap), freeFloor: floor, freeTotal: freeTotal)
                d.maxBlock = lim.maxBlockMinutes ?? Int.max
                days.append(d)
            }
        }

        mutating func computeTodayModifiers(today: Date) {
            defer {
                if !input.lightenToday && todayFactor < 1 {
                    todayFactor = 1
                    warnings.removeAll()
                    warnings.append(PlanWarning(level: .info, message: "Hard day, but the week has no room to move work. Start with the easiest part of the next step."))
                }
            }
            if let h = input.health.first(where: { cal.isDate($0.day, inSameDayAs: today) }),
               let slept = h.sleepMinutes {
                lastNightDebt = max(0, prefs.sleepNeedMinutes - slept)
                if lastNightDebt >= 120 {
                    todayFactor *= 0.8
                    warnings.append(PlanWarning(level: .info, message: "Short night (\(slept / 60)h \(slept % 60)m). Today's plan is lighter. No late studying, and bed on time beats catching up."))
                } else if lastNightDebt >= 60 {
                    todayFactor *= 0.9
                }
            }
            if let mood = input.moods.filter({ cal.isDate($0.at, inSameDayAs: today) }).max(by: { $0.at < $1.at }) {
                switch mood.mood {
                case ...2:
                    todayFactor *= 0.75
                    warnings.append(PlanWarning(level: .info, message: "Rough day, so today asks for less. Start with something small. A few minutes of progress usually lifts mood more than waiting until you feel like it."))
                case 3: todayFactor *= 0.95
                default: break
                }
                if let e = mood.energy, e <= 2 { todayFactor *= 0.9 }
            }
        }

        /// Minutes a situation has already placed for a task (they count toward it, so it isn't scheduled twice).
        func placedMinutes(_ item: UUID) -> Int {
            var total = 0
            for list in entryDays.values {
                for de in list where de.taskId == item && de.source == .you && !de.running && de.end > input.now {
                    total += Int(de.end.timeIntervalSince(max(de.start, input.now)) / 60)
                }
            }
            return total
        }

        func remainingMinutes(_ item: WorkItem) -> Int {
            let lockedMinutes = input.locked.filter { $0.itemId == item.id }
                .reduce(0) { $0 + Int(max(0, $1.end.timeIntervalSince(max($1.start, input.now))) / 60) } + placedMinutes(item.id)
            let conservative = input.conservativeThrough.map { item.due > input.now && item.due < $0 } ?? false
            return max(0, TaskProgress.remaining(item, entries: input.entries, now: input.now, conservative: conservative) - lockedMinutes)
        }

        func dayIndex(of date: Date) -> Int {
            let d = cal.dateComponents([.day], from: cal.startOfDay(for: input.now), to: cal.startOfDay(for: date)).day ?? 0
            return d
        }

        mutating func buildDemands() -> [Demand] {
            let parents = Set(input.items.filter { $0.isOpen }.compactMap(\.parentId))
            var out: [Demand] = []
            for original in input.items where original.isOpen && !parents.contains(original.id) {
                var item = original
                let left = remainingMinutes(item)
                guard left > 0 else { continue }
                let overdue = item.due <= input.now
                if overdue {
                    guard item.parentId != nil else { continue }
                    item.due = Days.dayInterval(max(input.now, item.notBefore ?? input.now), cal).end
                }
                var ds = item.kind.isMemoryBased && !overdue ? spacedSessions(item, minutes: left) : pacedChunks(item, minutes: left)
                // "Not today" / "start Thursday" (A2): nothing before notBefore.
                if let nb = item.notBefore, nb > input.now {
                    if nb >= item.due {
                        if dayIndex(of: item.due) < input.horizonDays { shortfalls[item.id, default: 0] += left }
                        continue
                    }
                    for k in ds.indices {
                        ds[k].earliest = max(ds[k].earliest, nb)
                        if ds[k].latest <= ds[k].earliest { ds[k].latest = item.due }
                        if ds[k].preferredDay.map({ $0 < dayIndex(of: nb) }) == true { ds[k].preferredDay = dayIndex(of: nb) }
                    }
                }
                // H3: a kind you usually drop gets a short starter as soon as possible (the first step named), and
                // the rest of it weighs more when slots are handed out.
                if input.atRisk.contains(item.id), !item.kind.isMemoryBased, let first = ds.first {
                    var boosted = item
                    boosted.importance = min(5, item.importance + 1)
                    for k in ds.indices { ds[k].item = boosted }
                    if ds[0].minutes >= Planner.minChunk * 2 { ds[0].minutes -= Planner.minChunk } else { ds.removeFirst() }
                    let from = max(input.now, item.notBefore ?? input.now)
                    let endOfTomorrow = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: from)) ?? item.due
                    let starter = Demand(item: boosted, minutes: Planner.minChunk, earliest: from, latest: min(item.due, endOfTomorrow),
                                         preferredDay: dayIndex(of: from), isReview: false, title: item.title,
                                         hint: "Starter: " + (item.firstStep ?? "just open it and do the first small part"))
                    _ = first
                    ds.insert(starter, at: 0)
                }
                let floor = max(input.now, item.notBefore ?? input.now)
                for k in ds.indices { ds[k].floor = floor }
                if overdue, let last = days.last {
                    for k in ds.indices {
                        ds[k].latest = Days.dayInterval(last.start, cal).end
                        ds[k].preferredDay = dayIndex(of: ds[k].earliest)
                    }
                }
                out += ds
            }
            return out
        }

        func spacedSessions(_ item: WorkItem, minutes: Int) -> [Demand] {
            let dueDay = dayIndex(of: item.due)
            let latest = item.due.addingTimeInterval(-30 * 60)
            let session = item.kind == .quiz ? 30 : 45
            var n = Int((Double(minutes) / Double(session)).rounded(.up))
            let offsets = [1, 2, 3, 5, 7, 10, 14, 21].filter { $0 <= dueDay }
            if offsets.isEmpty {
                return (fixed(item, minutes) ?? split(minutes, focus: 45)).map { chunk in
                    Demand(item: item, minutes: chunk, earliest: input.now, latest: item.due,
                           preferredDay: 0, isReview: true, title: item.title,
                           hint: "Quick self-test: answer practice questions from memory, then check only the ones you missed.")
                }
            }
            n = max(1, n)
            let per = max(Planner.minChunk, Int((Double(minutes) / Double(n)).rounded(.up)))
            var picked: [Int] = []
            if n >= offsets.count {
                picked = offsets
            } else {
                for k in 0..<n {
                    let idx = n == 1 ? 0 : Int((Double(k) * Double(offsets.count - 1) / Double(n - 1)).rounded())
                    picked.append(offsets[idx])
                }
            }
            picked = Array(Set(picked)).sorted(by: >)
            let sessionsMinutes = distribute(minutes, over: picked.count, maxEach: max(per, 75))
            var out: [Demand] = []
            for (k, off) in picked.enumerated() {
                let target = dueDay - off
                guard target < input.horizonDays else { continue }
                guard let dayDate = cal.date(byAdding: .day, value: target, to: cal.startOfDay(for: input.now)) else { continue }
                let windowStart = cal.date(byAdding: .day, value: -1, to: dayDate) ?? dayDate
                let windowEnd = min(latest, cal.date(byAdding: .day, value: 2, to: dayDate) ?? latest)
                let first = k == 0, last = k == picked.count - 1
                let hint: String
                if first && picked.count > 1 {
                    hint = "Organise the material, then close your notes and write down everything you remember. The gaps tell you what to study."
                } else if last {
                    hint = "Do a timed practice test, mark it, and fix only what you missed. Then sleep: it's when today's studying gets stored."
                } else {
                    hint = "Retrieval practice: answer questions from memory first, notes only to check."
                }
                for chunk in fixed(item, sessionsMinutes[k]) ?? split(sessionsMinutes[k], focus: min(50, input.policy.maxBlockMinutes)) {
                    out.append(Demand(item: item, minutes: chunk, earliest: max(input.now, windowStart),
                                      latest: windowEnd, preferredDay: target,
                                      isReview: true, title: item.title, hint: hint))
                }
            }
            return out
        }

        func pacedChunks(_ item: WorkItem, minutes: Int) -> [Demand] {
            let focus = Int(input.learned.focusMinutes.rounded())
            let chunks = fixed(item, minutes) ?? split(minutes, focus: max(Planner.minSession(item.kind), min(60, input.policy.maxBlockMinutes, focus)),
                                                      least: Planner.minSession(item.kind))
            let bufferDays = minutes > 240 ? 2 : (minutes > 90 ? 1 : 0)
            var target = cal.date(byAdding: .day, value: -bufferDays, to: item.due) ?? item.due
            let ordered = orderedSteps.contains(item.id)
            if ordered || target.timeIntervalSince(input.now) < Double(minutes) * 60 * 3 { target = item.due }
            let span = ordered ? 0 : max(0, dayIndex(of: target))
            let hint: String
            switch item.kind {
            case .essay, .application:
                hint = "Write first, edit later. Don't polish this draft."
            case .project:
                hint = "Pick one concrete deliverable for this block before you start."
            default:
                hint = "Phone in another room. Start with the easiest part to get going."
            }
            return chunks.enumerated().compactMap { i, len in
                let releaseDay = span >= 2 && chunks.count >= 2 ? (i * span) / chunks.count : 0
                guard releaseDay < input.horizonDays else { return nil }
                let earliest = releaseDay == 0 ? input.now
                    : (cal.date(byAdding: .day, value: releaseDay, to: cal.startOfDay(for: input.now)) ?? input.now)
                // v1.7.4: each chunk aims for its share of the days left, so the work is spread evenly up to the
                // buffer, not piled into the first free evenings.
                let preferred = ordered ? 0 : span >= 1 && chunks.count >= 2 ? min(span, (i * (span + 1)) / chunks.count) : nil
                let title = item.title
                return Demand(item: item, minutes: len, earliest: earliest, latest: target,
                              preferredDay: preferred, isReview: false, title: title, hint: hint)
            }
        }

        /// B5: a task with a set session length is planned in sessions of exactly that length.
        func fixed(_ item: WorkItem, _ minutes: Int) -> [Int]? {
            guard let len = item.sessionMinutes, len >= Planner.minChunk, minutes > 0 else { return nil }
            return Array(repeating: len, count: max(1, Int((Double(minutes) / Double(len)).rounded())))
        }

        func split(_ minutes: Int, focus: Int, least: Int = Planner.minChunk) -> [Int] {
            guard minutes > 0 else { return [] }
            let longest = max(least, min(focus + 15, input.policy.maxBlockMinutes))
            var n = max(1, Int((Double(minutes) / Double(longest)).rounded(.up)))
            while n > 1 && minutes / n < least { n -= 1 }
            let base = minutes / n
            return (0..<n).map { i in
                let m = base + (i < minutes - base * n ? 1 : 0)
                return m
            }
        }

        func distribute(_ minutes: Int, over n: Int, maxEach: Int) -> [Int] {
            guard n > 0 else { return [] }
            let base = minutes / n
            var arr = Array(repeating: base, count: n)
            arr[n - 1] += minutes - base * n
            return arr
        }

        mutating func allocate(_ demands: [Demand]) {
            let steps = Dictionary(grouping: input.items.filter { $0.isOpen && $0.parentId != nil }, by: \.parentId)
            let byItem = Dictionary(grouping: demands, by: { $0.item.id })
            var eligible = demands.filter { $0.item.parentId == nil }
            var chains = steps.values.map { chain in
                chain.sorted { ($0.createdAt, $0.due) < ($1.createdAt, $1.due) }
            }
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
            var unplaced: [Demand] = []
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
            for d in pending {
                if let leftover = placeWithFallbacks(d, modes: [.normal(span: 3), .wide]) {
                    unplaced.append(leftover)
                }
            }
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
            var afterSleep: [Demand] = []
            for d in stillUnplaced {
                if let leftover = borrowSleep(for: d) { afterSleep.append(leftover) }
            }
            let horizonEnd = days.last.flatMap { cal.date(byAdding: .day, value: 1, to: $0.start) } ?? input.now
            for d in afterSleep {
                if d.latest >= horizonEnd && d.item.parentId == nil { continue }
                if let leftover = displace(for: d) {
                    shortfalls[leftover.item.id, default: 0] += leftover.minutes
                }
            }
        }

        mutating func placeWithFallbacks(_ d: Demand, modes: [Mode]) -> Demand? {
            var demand = d
            for mode in modes {
                if case .crunch = mode { demand.latest = demand.item.due }
                while demand.minutes > 0 {
                    if place(&demand, length: demand.minutes, mode: mode) { return nil }
                    if demand.item.sessionMinutes != nil { break }
                    if case .crunch = mode {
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
            let spaced: Bool = { if case .normal = mode { return true } else { return false } }()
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
                    var tries = 0
                    while s.addingTimeInterval(len) <= hardEnd && tries < 24 {
                        // v1.7.4: two sessions of one task less than an hour apart only when nothing else fits.
                        if spaced, mine.contains(where: { $0.start < s.addingTimeInterval(len + 3600) && $0.end > s.addingTimeInterval(-3600) }) {
                            s = s.addingTimeInterval(900)
                            tries += 1
                            continue
                        }
                        let sc = score(start: s, length: length, day: day, demand: d, earliestDay: earliestDay,
                                       atIntervalStart: s == iv.start, intervalEnd: iv.end, mine: mine)
                        if best == nil || sc > best!.score { best = (sc, di, ii, s) }
                        let t = s.timeIntervalSinceReferenceDate
                        s = Date(timeIntervalSinceReferenceDate: (floor(t / 900) + 1) * 900)
                        tries += 1
                    }
                }
            }
            guard let b = best else { return false }
            commit(demand: d, length: length, dayIndex: b.day, intervalIndex: b.interval, start: b.start,
                   usesFreeTime: { if case .crunch = mode { return true } else { return false } }(), borrowsSleep: false)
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

    static func shownMinutes(_ planned: Int, for item: WorkItem) -> Int {
        max(1, min(item.estimateMinutes - item.completedMinutes, planned))
    }

    /// Fixed blocks with the freed ranges taken out (a block split in two keeps its id on the first part).
    static func cut(_ blocks: [PlannedBlock], _ frees: [Interval]) -> [PlannedBlock] {
        blocks.flatMap { b -> [PlannedBlock] in
            let parts = subtract([Interval(start: b.start, end: b.end)], frees).filter { $0.minutes >= 1 }
            return parts.enumerated().map { i, iv in
                var p = b
                if i > 0 { p.id = stableUUID("cut|\(b.id)|\(i)") }
                p.start = iv.start
                p.end = iv.end
                return p
            }
        }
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

public func minutesLabel(_ m: Int) -> String {
    if m < 60 { return "\(m)m" }
    return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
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
