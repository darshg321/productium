import Foundation

/// A day the planner muted reminders on (read by `NudgePlanner`).
public struct NudgeMute: Codable, Hashable, Sendable {
    public var day: Date
    /// nil: every reminder that day.
    public var kind: NudgeKind?
    public init(day: Date, kind: NudgeKind?) {
        self.day = day
        self.kind = kind
    }
}
