import Foundation

/// The task editor's estimate hint from your own finished tasks of the same kind: "Your last 4 essays took 1.5× your
/// first estimate." with "Use 540 min". Only offered, never applied.
public struct EstimateSuggestion: Hashable, Sendable {
    public var line: String
    /// The estimate to offer, or nil when your estimates have been about right (or it equals what's entered).
    public var minutes: Int?

    public static let minimumTasks = 3
    static let recent = 5

    /// `likely`: the estimate entered (nil: the kind's default). `excluding`: the task being edited.
    public static func make(history: TaskHistory, kind: TaskKind, likely: Int?, excluding: UUID? = nil) -> EstimateSuggestion? {
        guard kind != .other else { return nil }
        let past = Array(history.records.filter { r in
            r.kind == kind && r.id != excluding && r.outcome == .done && r.actual >= 5
        }.sorted { $0.closedAt < $1.closedAt }.suffix(recent))
        guard past.count >= minimumTasks else { return nil }
        let first = past.reduce(0) { $0 + ($1.originalEstimate ?? $1.estimate) }
        let actual = past.reduce(0) { $0 + $1.actual }
        guard first > 0 else { return nil }
        let ratio = Double(actual) / Double(first)
        let noun = "\(past.count) \(plural(kind))"
        guard abs(ratio - 1) >= 0.15 else {
            return EstimateSuggestion(line: "Your last \(noun) took about what you first estimated.", minutes: nil)
        }
        let base = likely ?? kind.defaultEstimate
        let suggested = max(5, min(100_000, Int((Double(base) * ratio / 5).rounded()) * 5))
        return EstimateSuggestion(line: "Your last \(noun) took \(times(ratio)) your first estimate.",
                                  minutes: suggested == base ? nil : suggested)
    }

    /// "1.5×", "0.8×".
    static func times(_ r: Double) -> String {
        let v = (r * 10).rounded() / 10
        return (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) + "×"
    }

    static func plural(_ kind: TaskKind) -> String {
        switch kind {
        case .quiz: return "quizzes"
        case .reading: return "reading tasks"
        case .practice: return "practice tasks"
        default: return kind.rawValue + "s"
        }
    }
}
