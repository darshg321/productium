import Foundation

public struct DayRecord: Hashable, Sendable {
    public var day: Date
    public var isSchoolDay: Bool
    public var planned: Int
    public var done: Int
    public var eveningFree: Int?

    public init(day: Date, isSchoolDay: Bool, planned: Int, done: Int, eveningFree: Int? = nil) {
        self.day = day
        self.isSchoolDay = isSchoolDay
        self.planned = planned
        self.done = done
        self.eveningFree = eveningFree
    }

    public var followed: Bool { planned > 0 && Double(done) >= 0.8 * Double(planned) }
}

public enum CapacityLearner {
    public static let window = 21
    public static let priorWeight = 5.0

    static func shrink(prior: Double, observed: Double, n: Int, bounds: ClosedRange<Double>) -> Double {
        let v = (prior * priorWeight + observed * Double(n)) / (priorWeight + Double(n))
        return max(bounds.lowerBound, min(bounds.upperBound, (v * 10).rounded() / 10))
    }

    static func set(_ b: inout Beliefs, _ id: String, observed: Double, n: Int, bounds: ClosedRange<Double>,
                    evidence: String, now: Date) {
        guard n > 0, var x = b[id] else { return }
        let value = shrink(prior: x.prior, observed: observed, n: n, bounds: bounds)
        if abs(value - x.value) >= 1 { x.before = x.value }
        x.value = value
        x.samples = n
        x.source = "learner"
        x.updatedAt = now
        x.evidence = [evidence] + x.evidence.filter { $0.hasPrefix("You said") }
        b[id] = x
    }

    public static func learn(_ beliefs: Beliefs, days: [DayRecord], entries: [Entry] = [], tree: CategoryTree = CategoryTree(),
                             book: DayRuleBook = DayRuleBook(), now: Date, calendar cal: Calendar) -> Beliefs {
        var b = beliefs
        let since = cal.date(byAdding: .day, value: -window, to: cal.startOfDay(for: now)) ?? now
        let recent = days.filter { $0.day >= since && $0.day < cal.startOfDay(for: now) && ($0.planned > 0 || $0.done > 0) }

        for (school, id) in [(true, "study.schoolDayCapacity"), (false, "study.freeDayCapacity")] {
            let done = recent.filter { $0.isSchoolDay == school }.map { Double($0.done) }
            guard !done.isEmpty else { continue }
            let p75 = percentile(done, 0.75)
            set(&b, id, observed: p75, n: done.count, bounds: 30...480,
                evidence: "On \(done.count) \(school ? "school" : "free") days you did up to \(Int(p75)) min (75th percentile)", now: now)
        }
        for (school, id) in [(true, "study.schoolDayFreeTime"), (false, "study.freeDayFreeTime")] {
            let free = recent.filter { $0.isSchoolDay == school && $0.followed }.compactMap(\.eveningFree).map(Double.init)
            guard !free.isEmpty else { continue }
            let med = percentile(free, 0.5)
            set(&b, id, observed: med, n: free.count, bounds: 30...360,
                evidence: "On \(free.count) days you followed the plan, you kept about \(Int(med)) min free", now: now)
        }
        let tracked = Days.expand(entries.filter { $0.source != .plan }, in: DateInterval(start: since, end: max(since, now)), now: now,
                                  book: book, calendar: cal).filter { !$0.assumed && !$0.isPlannedSession }
        let blocks = tracked.filter { $0.taskId != nil && $0.minutes >= 10 && !$0.running }.map { Double($0.minutes) }
        if !blocks.isEmpty {
            let med = percentile(blocks, 0.5)
            set(&b, "study.focusMinutes", observed: med, n: blocks.count, bounds: 20...60,
                evidence: "\(blocks.count) finished blocks lasted about \(Int(med)) min", now: now)
        }
        // Meals you logged (anything under Food: "Eating", "Lunch", "Dinner"), by when they started.
        let meals = tracked.filter { !$0.running && tree.isUnder($0.category, CategoryTree.meals) && $0.minutes >= 5 && $0.minutes <= 180 }
        for (meal, window, bounds) in [("lunch", 11 * 60...14 * 60 + 30, 11 * 60...14 * 60 + 30),
                                       ("dinner", 16 * 60...22 * 60 + 59, 16 * 60...22 * 60)] {
            let mins = { (d: DayEntry) in cal.component(.hour, from: d.start) * 60 + cal.component(.minute, from: d.start) }
            let ones = meals.filter { window.contains(mins($0)) }
            guard !ones.isEmpty else { continue }
            let name = meal.prefix(1).uppercased() + meal.dropFirst()
            let med = percentile(ones.map { Double(mins($0)) }, 0.5)
            set(&b, "routines.\(meal)Time", observed: med, n: ones.count, bounds: Double(bounds.lowerBound)...Double(bounds.upperBound),
                evidence: "\(name) started around \(TimeOfDay(minutes: Int(med)).label) on \(ones.count) days", now: now)
            let length = percentile(ones.map { Double($0.minutes) }, 0.5)
            set(&b, "routines.\(meal)Minutes", observed: length, n: ones.count, bounds: 10...120,
                evidence: "\(name) took about \(Int(length)) min", now: now)
        }
        return b
    }

    public static func records(days: [Date], planHistory: [String: [PlannedBlock]] = [:], dayPlans: [DayKey: [UUID: Int]] = [:],
                               entries: [Entry], tree: CategoryTree = CategoryTree(), book: DayRuleBook = DayRuleBook(), now: Date,
                               progress: [ProgressEntry], isSchoolDay: (Date) -> Bool, eveningFree: (Date) -> Int? = { _ in nil },
                               calendar cal: Calendar) -> [DayRecord] {
        days.map { d in
            let key = dayKey(d, cal)
            let fromHistory = planHistory[key]?.filter(\.isStudy).reduce(0) { $0 + $1.minutes }
            let planned = fromHistory ?? dayPlans[key]?.values.reduce(0, +) ?? 0
            let done = WorkDone.minutes(on: d, entries: entries, tree: tree, now: now, book: book, progress: progress, calendar: cal)
            return DayRecord(day: cal.startOfDay(for: d), isSchoolDay: isSchoolDay(d), planned: planned, done: done, eveningFree: eveningFree(d))
        }
    }

    public static func dayKey(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
