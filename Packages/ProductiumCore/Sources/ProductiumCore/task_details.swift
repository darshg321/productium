import Foundation

/// v2.1 §4.3: what a task is, asked after it's added (on the Board, the iPad, the laptop or the phone) instead of as a
/// gate before it: 2–4 questions by kind, each with a default from your history. Answers are kept on the task, so
/// estimates learn per unit (minutes per page, per question), which is where accuracy comes from.
public struct TaskDetails: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case written, problems, test, project, reading, other

        public var title: String {
            switch self {
            case .written: return "Essay / Written"
            case .problems: return "Problem Set"
            case .test: return "Test / Quiz"
            case .project: return "Project"
            case .reading: return "Reading"
            case .other: return "Other"
            }
        }

        /// What `units` counts.
        public var unit: String? {
            switch self {
            case .written, .reading: return "page"
            case .problems: return "question"
            case .project: return "part"
            case .test, .other: return nil
            }
        }

        /// Minutes per unit before your history says otherwise.
        var defaultRate: Double {
            switch self {
            case .written: return 45
            case .problems: return 8
            case .reading: return 4
            case .project: return 60
            case .test, .other: return 0
            }
        }

        public init(_ kind: TaskKind) {
            switch kind {
            case .essay, .application: self = .written
            case .assignment, .practice: self = .problems
            case .test, .quiz: self = .test
            case .project: self = .project
            case .reading: self = .reading
            case .chore, .other: self = .other
            }
        }
    }

    public var kind: Kind
    /// Pages, questions or parts.
    public var units: Int?
    /// 1–3 (problem sets: how hard).
    public var difficulty: Int?
    /// 1–5 (tests: how ready you feel).
    public var readiness: Int?
    /// Essays: sources needed.
    public var sources: Int?
    /// Essays: a final copy (true) or a draft.
    public var final: Bool?
    /// Which unit, or the units a test covers.
    public var covers: String?
    /// Other: free text; projects: what done looks like.
    public var note: String?

    public init(kind: Kind, units: Int? = nil, difficulty: Int? = nil, readiness: Int? = nil, sources: Int? = nil, final: Bool? = nil,
                covers: String? = nil, note: String? = nil) {
        self.kind = kind
        self.units = units
        self.difficulty = difficulty
        self.readiness = readiness
        self.sources = sources
        self.final = final
        self.covers = covers
        self.note = note
    }
}

public enum TaskDetailEstimates {
    /// Finished tasks of a kind with details needed before your own rate replaces the default.
    public static let minimumTasks = 2

    /// Minutes per unit for a kind: the median of your finished tasks with details, else the default.
    public static func rate(_ kind: TaskDetails.Kind, history: TaskHistory) -> (minutes: Double, tasks: Int) {
        let rates = history.records.filter { $0.outcome == .done && $0.detailKind == kind && ($0.units ?? 0) > 0 && $0.actual >= 5 }
            .suffix(10).map { Double($0.actual) / Double($0.units!) }.sorted()
        guard rates.count >= minimumTasks else { return (kind.defaultRate, 0) }
        return (rates[rates.count / 2], rates.count)
    }

    /// The estimate the answers give (nil when they don't say how much there is), and the line saying why:
    /// "Your last 4 essays took 1.5× what you guessed: 2 h → 3 h", or "6 pages at 40 min a page: 2 h → 4 h".
    public static func estimate(_ d: TaskDetails, item: WorkItem, history: TaskHistory) -> (minutes: Int, line: String)? {
        let was = item.estimateMinutes
        var minutes: Double?
        var why = ""
        if let units = d.units, units > 0, let unit = d.kind.unit {
            let r = rate(d.kind, history: history)
            var m = r.minutes * Double(units)
            if d.kind == .problems, let h = d.difficulty { m *= [0.8, 1, 1.3][max(1, min(3, h)) - 1] }
            if d.kind == .written {
                m += Double(d.sources ?? 0) * 15
                if d.final == true { m *= 1.2 }
            }
            minutes = m
            why = "\(units) \(unit)\(units == 1 ? "" : "s") at \(Int(r.minutes.rounded())) min a \(unit)"
                + (r.tasks > 0 ? " (your last \(r.tasks))" : "")
        } else if d.kind == .test, let ready = d.readiness {
            let m = Double(was) * [1.5, 1.25, 1, 0.8, 0.6][max(1, min(5, ready)) - 1]
            minutes = m
            why = "ready \(ready) of 5"
        }
        if minutes == nil, let s = EstimateSuggestion.make(history: history, kind: item.kind, likely: was, excluding: item.id), let m = s.minutes {
            minutes = Double(m)
            why = String(s.line.dropLast())
        }
        guard let m = minutes else { return nil }
        let next = max(5, Int((m / 5).rounded()) * 5)
        return (next, "\(why): \(Levels.hours(was)) → \(Levels.hours(next))")
    }

    /// Answers the details: stored on the task, the estimate redone (and the first estimate kept for calibration).
    @discardableResult
    public static func apply(_ d: TaskDetails, to item: inout WorkItem, history: TaskHistory) -> String? {
        item.details = d
        item.needsDetails = nil
        guard !item.isOpenEnded, let e = estimate(d, item: item, history: history), e.minutes != item.estimateMinutes else { return nil }
        if item.originalEstimate == nil { item.originalEstimate = item.estimateMinutes }
        item.estimateMinutes = e.minutes
        item.estimateBounds = nil
        return e.line
    }

    /// Kinds worth asking about: everything but chores.
    public static func asks(_ item: WorkItem) -> Bool { item.kind != .chore && item.parentId == nil && item.details == nil }

    /// Today's one mention: open tasks without details that today's or tomorrow's queue starts.
    public static func missing(items: [WorkItem], plan: Plan, now: Date, calendar cal: Calendar) -> [WorkItem] {
        let soon = [now, cal.date(byAdding: .day, value: 1, to: now) ?? now].compactMap { plan.budget(on: $0, calendar: cal) }
        let asked = Set(soon.flatMap { $0.asks.keys })
        return items.filter { $0.isOpen && $0.needsDetails == true && asked.contains($0.id) }
    }
}
