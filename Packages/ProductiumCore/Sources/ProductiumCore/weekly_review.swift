import Foundation

/// v1.8 §7: Review leads with one finding, what got better or harder, and one optional experiment, all computed by
/// code from the log with sample sizes. Thin data says so instead of guessing.
public struct WeekFinding: Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case lastMinute, estimates, heavyDay, moodPacked, workChange, thin }
    public let kind: Kind
    public let title: String
    public let detail: String
    public let evidence: String
}

public struct ReviewExperiment: Codable, Hashable, Sendable {
    public let kind: WeekFinding.Kind
    public let text: String
    public let startedAt: Date
    /// The measure before the experiment (share, ratio or minutes, by kind).
    public let baseline: Double

    public init(kind: WeekFinding.Kind, text: String, startedAt: Date, baseline: Double) {
        self.kind = kind
        self.text = text
        self.startedAt = startedAt
        self.baseline = baseline
    }
}

/// Review's week as code computes it from the log (the AI's written note is `WeeklyReview`).
public struct WeekSummary: Hashable, Sendable {
    public let range: DateInterval
    public let workMinutes: Int
    public let previousWorkMinutes: Int?
    public let finding: WeekFinding
    public let changes: [String]
    public let suggestion: String?
    public let followUp: String?
    public let gaps: String?
}

/// Builds `WeekSummary` and judges experiments; not `WeeklyReview`, the insight pass's note.
public enum WeekReview {
    public struct Input {
        /// Getting home, from location (`AppState.homeArrivals`), for Mixed Home Time.
        public var homeArrivals: [Date] = []
        public var now: Date
        public var calendar: Calendar
        public var entries: [Entry]
        public var items: [WorkItem]
        public var history: TaskHistory
        public var moods: [MoodEntry]
        public var tree: CategoryTree
        /// The day's work total, the same one the Sunday notification and day scores use.
        public var dayWork: (Date) -> Int
        /// Minutes untracked that day (data gaps).
        public var dayUntracked: (Date) -> Int
        public var trackedSince: Date?
        public var experiment: ReviewExperiment?
        public var book = DayRuleBook()

        public init(now: Date, calendar: Calendar, entries: [Entry], items: [WorkItem], history: TaskHistory, moods: [MoodEntry],
                    tree: CategoryTree, dayWork: @escaping (Date) -> Int, dayUntracked: @escaping (Date) -> Int,
                    trackedSince: Date?, experiment: ReviewExperiment?) {
            self.now = now
            self.calendar = calendar
            self.entries = entries
            self.items = items
            self.history = history
            self.moods = moods
            self.tree = tree
            self.dayWork = dayWork
            self.dayUntracked = dayUntracked
            self.trackedSince = trackedSince
            self.experiment = experiment
        }
    }

    /// The 7 finished days before today, and the 7 before those.
    public static func make(_ x: Input) -> WeekSummary {
        let w = Week(x)
        let m = measures(x, range: w.range)
        let prevM = measures(x, range: DateInterval(start: w.prevStart, end: w.range.start))
        let candidates = [lastMinuteFinding(m), estimatesFinding(m), heavyDayFinding(w, x.calendar), moodPackedFinding(x, days: w.days),
                          workChangeFinding(w)].compactMap { $0 }
        let best = candidates.max { $0.score < $1.score }
        let finding = best?.finding ?? WeekFinding(kind: .thin, title: "Not enough to go on yet",
                                                   detail: "A finding needs a few finished tasks or moods in a week. Keep logging as usual.",
                                                   evidence: "\(w.days.count) days, \(m.estimated) finished tasks")
        let gaps = w.untracked >= 300 ? "\(minutesLabel(w.untracked)) of waking time was untracked, so these numbers miss some of the week." : nil
        return WeekSummary(range: w.range, workMinutes: w.total, previousWorkMinutes: w.previous, finding: finding,
                           changes: Array(changes(w, m, prevM).prefix(3)),
                           suggestion: best.flatMap { $0.suggestion.isEmpty ? nil : $0.suggestion },
                           followUp: followUp(x, current: m, total: w.total, days: w.days), gaps: gaps)
    }

    /// The week's days (since tracking began) and their work, against the week before.
    struct Week {
        let range: DateInterval
        let prevStart: Date
        let days: [Date]
        let work: [Int]
        let total: Int
        /// The week before's work, when all 7 of its days were tracked.
        let previous: Int?
        let untracked: Int

        init(_ x: Input) {
            let cal = x.calendar
            let today = cal.startOfDay(for: x.now)
            let start = cal.date(byAdding: .day, value: -7, to: today) ?? today
            let prevStart = cal.date(byAdding: .day, value: -14, to: today) ?? today
            self.prevStart = prevStart
            range = DateInterval(start: start, end: today)
            let since = x.trackedSince.map { cal.startOfDay(for: $0) } ?? start
            days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.filter { $0 >= since }
            let prevDays = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: prevStart) }.filter { $0 >= since }
            work = days.map(x.dayWork)
            total = work.reduce(0, +)
            previous = prevDays.count == 7 ? prevDays.map(x.dayWork).reduce(0, +) : nil
            untracked = days.map(x.dayUntracked).reduce(0, +)
        }
    }

    /// A finding, how strongly it stands out, and the experiment it suggests ("" for none).
    typealias Candidate = (score: Double, finding: WeekFinding, suggestion: String)

    static func lastMinuteFinding(_ m: Measures) -> Candidate? {
        guard let s = m.lastMinute, m.lastMinuteTasks >= 2, s >= 0.5 else { return nil }
        return (s, WeekFinding(kind: .lastMinute, title: "Most task work came the day before it was due",
                               detail: "\(percent(s)) of the time on tasks due this week was in their last 24 hours.",
                               evidence: "\(m.lastMinuteTasks) tasks"),
                "Put the first session of your next big task three days before it's due.")
    }

    static func estimatesFinding(_ m: Measures) -> Candidate? {
        guard let r = m.estimateRatio, m.estimated >= 3, r >= 1.3 || r <= 0.7 else { return nil }
        let longer = r >= 1.3
        return (abs(r - 1), WeekFinding(kind: .estimates,
                                        title: longer ? "Tasks took longer than estimated" : "Tasks took less time than estimated",
                                        detail: "Finished tasks took \(percent(r)) of their first estimate, on the median.",
                                        evidence: "\(m.estimated) finished tasks"),
                longer ? "When you add a task this week, set its estimate \(percent(r - 1)) higher than your first guess."
                       : "Try smaller estimates this week; you've been finishing early.")
    }

    static func heavyDayFinding(_ w: Week, _ cal: Calendar) -> Candidate? {
        guard w.total >= 240, let heavy = w.work.max(), Double(heavy) / Double(w.total) >= 0.4, w.days.count >= 5 else { return nil }
        let day = w.days[w.work.firstIndex(of: heavy) ?? 0]
        let name = DateFormatter.local("EEEE", cal).string(from: day)
        return (Double(heavy) / Double(w.total), WeekFinding(kind: .heavyDay, title: "\(name) carried the week",
                                                             detail: "\(minutesLabel(heavy)) of \(minutesLabel(w.total)) of work was on \(name).",
                                                             evidence: "\(w.days.count) days"),
                "Start one task a day earlier so no single day holds more than a third of the week.")
    }

    static func moodPackedFinding(_ x: Input, days: [Date]) -> Candidate? {
        guard let mood = moodOnPacked(x, days: days), mood.packed.count >= 2, mood.other.count >= 2,
              avg(mood.other) - avg(mood.packed) >= 0.8 else { return nil }
        return (avg(mood.other) - avg(mood.packed), WeekFinding(kind: .moodPacked,
            title: "Mood was lower after packed afternoons",
            detail: String(format: "%.1f on afternoons with 3+ hours booked, %.1f on the others.", avg(mood.packed), avg(mood.other)),
            evidence: "\(mood.packed.count) packed and \(mood.other.count) other days with a mood"),
            "On days with room, keep a 15-minute buffer after school before the first task.")
    }

    static func workChangeFinding(_ w: Week) -> Candidate? {
        guard let previous = w.previous, previous >= 120, abs(w.total - previous) * 4 >= previous else { return nil }
        let up = w.total > previous
        return (Double(abs(w.total - previous)) / Double(previous) * 0.5,
                WeekFinding(kind: .workChange, title: up ? "More work than the week before" : "Less work than the week before",
                            detail: "\(minutesLabel(w.total)) this week, \(minutesLabel(previous)) the week before.",
                            evidence: "\(w.days.count) and 7 days"),
                up ? "" : "Pick one evening to start the next deadline's first step.")
    }

    /// What moved against the week before: work, how early tasks finished, last-day work.
    static func changes(_ w: Week, _ m: Measures, _ prevM: Measures) -> [String] {
        var changes: [String] = []
        if let previous = w.previous, previous > 0 {
            changes.append("Work: \(minutesLabel(w.total)) (\(w.total >= previous ? "+" : "−")\(minutesLabel(abs(w.total - previous))) vs the week before)")
        }
        if let a = m.leadHours, let b = prevM.leadHours, m.done >= 2, prevM.done >= 2 {
            changes.append("Tasks finished \(hoursLabel(a)) before they were due (\(hoursLabel(b)) the week before)")
        } else if let a = m.leadHours, m.done >= 2 {
            changes.append("Tasks finished \(hoursLabel(a)) before they were due, on the median")
        }
        if let s = m.lastMinute, let p = prevM.lastMinute, m.lastMinuteTasks >= 2, prevM.lastMinuteTasks >= 2 {
            changes.append("Last-day work: \(percent(s)) (\(percent(p)) the week before)")
        }
        return changes
    }

    /// The measure an experiment of this kind is judged by, for the week just finished.
    public static func baseline(_ kind: WeekFinding.Kind, summary: WeekSummary, x: Input) -> Double {
        let m = measures(x, range: summary.range)
        switch kind {
        case .lastMinute: return m.lastMinute ?? 0
        case .estimates: return m.estimateRatio ?? 1
        case .heavyDay, .workChange, .thin: return Double(summary.workMinutes)
        case .moodPacked: return moodOnPacked(x, days: days(in: summary.range, x.calendar)).map { avg($0.packed) } ?? 0
        }
    }

    struct Measures {
        var lastMinute: Double?
        var lastMinuteTasks = 0
        var estimateRatio: Double?
        var estimated = 0
        var leadHours: Double?
        var done = 0
    }

    static func measures(_ x: Input, range: DateInterval) -> Measures {
        var m = Measures()
        let finished = x.history.records.filter { $0.outcome == .done && range.contains($0.closedAt) }
        m.done = finished.count
        m.leadHours = finished.map { $0.due.timeIntervalSince($0.closedAt) / 3600 }.median
        let ratios = finished.filter { $0.actual >= 10 }.map { Double($0.actual) / Double(max(5, $0.originalEstimate ?? $0.estimate)) }
        m.estimated = ratios.count
        m.estimateRatio = ratios.median
        let dueIds = Set(x.items.filter { range.contains($0.due) }.map(\.id))
            .union(x.history.records.filter { range.contains($0.due) }.map(\.id))
        let due = Dictionary(x.items.map { ($0.id, $0.due) } + x.history.records.map { ($0.id, $0.due) }, uniquingKeysWith: { a, _ in a })
        var all = 0, late = 0
        var tasks = Set<UUID>()
        for e in x.entries where e.source == .you {
            guard let id = e.taskId, dueIds.contains(id), let d = due[id], let end = e.end else { continue }
            let minutes = max(0, Int(end.timeIntervalSince(e.start) / 60))
            guard minutes > 0 else { continue }
            all += minutes
            tasks.insert(id)
            if e.start >= d.addingTimeInterval(-86400) { late += minutes }
        }
        m.lastMinuteTasks = tasks.count
        if all >= 60 { m.lastMinute = Double(late) / Double(all) }
        return m
    }

    /// Evening moods on days with 3+ hours of afternoon commitments or work (12:00–18:00), and on the others.
    static func moodOnPacked(_ x: Input, days: [Date]) -> (packed: [Double], other: [Double])? {
        let cal = x.calendar
        var packed: [Double] = [], other: [Double] = []
        for day in days {
            guard let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: day),
                  let six = cal.date(bySettingHour: 18, minute: 0, second: 0, of: day) else { continue }
            let moods = x.moods.filter { $0.at >= noon && cal.isDate($0.at, inSameDayAs: day) }
            guard !moods.isEmpty else { continue }
            let window = DateInterval(start: noon, end: six)
            let busy = TimeLog.past(.init(entries: x.entries, book: x.book, homeArrivals: x.homeArrivals), in: window, now: x.now, calendar: cal)
                .filter { s in s.entry != nil && (TimeLog.isWork(s, tree: x.tree) || x.tree.isUnder(s.category, CategoryTree.school)
                    || x.tree.isUnder(s.category, CategoryTree.extracurricular)) }
                .reduce(0) { $0 + $1.minutes }
            let mood = Double(moods.reduce(0) { $0 + $1.mood }) / Double(moods.count)
            if busy >= 180 { packed.append(mood) } else { other.append(mood) }
        }
        return (packed, other)
    }

    static func followUp(_ x: Input, current m: Measures, total: Int, days: [Date]) -> String? {
        guard let e = x.experiment, e.startedAt < x.now.addingTimeInterval(-5 * 86400) else { return nil }
        switch e.kind {
        case .lastMinute:
            guard let s = m.lastMinute else { return "You tried: \(e.text) Not enough task work this week to tell." }
            return "You tried: \(e.text) Last-day work went from \(percent(e.baseline)) to \(percent(s))."
        case .estimates:
            guard let r = m.estimateRatio else { return "You tried: \(e.text) No finished tasks to compare yet." }
            return "You tried: \(e.text) Tasks took \(percent(r)) of the estimate (was \(percent(e.baseline)))."
        case .moodPacked:
            guard let mood = moodOnPacked(x, days: days), !mood.packed.isEmpty else { return "You tried: \(e.text) No packed afternoons with a mood this week." }
            return String(format: "You tried: %@ Mood after packed afternoons: %.1f (was %.1f).", e.text, avg(mood.packed), e.baseline)
        case .heavyDay, .workChange, .thin:
            return "You tried: \(e.text) Work: \(minutesLabel(total)) (was \(minutesLabel(Int(e.baseline))))."
        }
    }

    static func days(in r: DateInterval, _ cal: Calendar) -> [Date] {
        (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: r.start) }.filter { $0 < r.end }
    }

    static func avg(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    static func hoursLabel(_ h: Double) -> String { h >= 48 ? "\(Int((h / 24).rounded())) days" : "\(Int(h.rounded())) h" }
}
