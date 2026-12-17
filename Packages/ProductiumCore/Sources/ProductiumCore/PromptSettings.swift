import Foundation

// v1.3 Part E: every kind of prompt in one list (Settings → Notifications), each with a severity. Replaces the
// separate notification toggles and the alarm toggles; `NudgePlanner` and `AlarmPlanner` read it. Nothing becomes
// an Alarm unless alarms are allowed (the J rule: `Integrations.alarms`).

public enum Severity: String, Codable, CaseIterable, Comparable, Sendable {
    case off, quiet, liveActivity, notification, alarm

    var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .quiet: return "Quiet"
        case .liveActivity: return "Live Activity"
        case .notification: return "Notification"
        case .alarm: return "Alarm"
        }
    }

    public var detail: String {
        switch self {
        case .off: return "Nothing"
        case .quiet: return "Only in the app"
        case .liveActivity: return "In the Now activity when it's up, else a notification"
        case .notification: return "A normal notification"
        case .alarm: return "Full screen with sound, even on silent"
        }
    }
}

public enum PromptKind: String, Codable, CaseIterable, Sendable {
    case wake, bedtime, leave, sessionStart, missedStart, deadline, untracked, assumed, questions, sleepCheck
    case scrollCheckIns, checkIn, reminders, movement, daylight, celebrations, weeklyNote
    /// v1.8: before your planned wake, only the work today needs to keep pace (skipped when there's none).
    case paceBrief
    /// v1.8: Sunday's "Your weekly review is ready", with the week's work.
    case weeklyReview
    /// v2.0 §5.9: "Close the day" at wind-down.
    case closeDay
    /// v2.1 §11.1: the daily reality check.
    case realityCheck

    /// The kinds 2.0 still sends, in the order Settings lists them: the three defaults first.
    public static let shown: [PromptKind] = [.paceBrief, .sessionStart, .closeDay, .realityCheck, .deadline, .wake, .bedtime, .leave,
                                             .untracked, .assumed, .questions, .sleepCheck, .scrollCheckIns, .weeklyReview]

    public var title: String {
        switch self {
        case .wake: return "Wake Up"
        case .bedtime: return "Bedtime and Wind-Down"
        case .leave: return "Leave for School"
        case .sessionStart: return "Free Now"
        case .missedStart: return "Missed Start"
        case .deadline: return "A Deadline Needs a Decision"
        case .untracked: return "Untracked Time"
        case .assumed: return "Assumed Time"
        case .questions: return "Questions"
        case .sleepCheck: return "Sleep Check"
        case .scrollCheckIns: return "Scrolling Check-Ins"
        case .checkIn: return "Evening Check-In"
        case .reminders: return "Your Reminders"
        case .movement: return "Stand-Up Breaks"
        case .daylight: return "Morning Light"
        case .celebrations: return "Celebrations"
        case .weeklyNote: return "Weekly Note"
        case .paceBrief: return "Morning"
        case .weeklyReview: return "Weekly Review"
        case .closeDay: return "Close the Day"
        case .realityCheck: return "What Are You Doing?"
        }
    }

    public var symbol: String {
        switch self {
        case .wake: return "sunrise"
        case .bedtime: return "moon.zzz"
        case .leave: return "figure.walk.departure"
        case .sessionStart: return "play.circle"
        case .missedStart: return "exclamationmark.circle"
        case .deadline: return "calendar.badge.exclamationmark"
        case .untracked: return "questionmark.circle"
        case .assumed: return "checkmark.circle.badge.questionmark"
        case .questions: return "bubble.left.and.text.bubble.right"
        case .sleepCheck: return "bed.double"
        case .scrollCheckIns: return "hourglass"
        case .checkIn: return "text.bubble"
        case .reminders: return "bell"
        case .movement: return "figure.stand"
        case .daylight: return "sun.max"
        case .celebrations: return "sparkles"
        case .weeklyNote: return "doc.text"
        case .paceBrief: return "sun.horizon"
        case .weeklyReview: return "chart.bar.doc.horizontal"
        case .closeDay: return "checkmark.circle"
        case .realityCheck: return "camera.viewfinder"
        }
    }

    /// v2.0 §5.9: three notifications a day by default (Morning, Free Now, Close the Day), a deadline only when it
    /// needs a decision, and your own alarms. v2.1 §8: leaving and bedtime are on the Live Activity when it's up, else
    /// pushed (`filter`); §2.3: untracked time, assumed time and questions are never asked about, only drafted.
    public var defaultSeverity: Severity {
        switch self {
        case .wake: return .alarm
        case .paceBrief, .sessionStart, .closeDay, .deadline, .realityCheck: return .notification
        case .leave, .bedtime: return .liveActivity
        default: return .quiet
        }
    }

    /// Which prompt kind a notification belongs to (nil: `.running`, no longer sent).
    public init?(_ k: NudgeKind) {
        switch k {
        case .leadUp, .start, .sessionEnd: self = .sessionStart
        case .followUp: self = .missedStart
        case .windDown, .bedtime, .stillUp: self = .bedtime
        case .leaveSoon, .leaveNow: self = .leave
        case .deadline: self = .deadline
        case .checkIn: self = .checkIn
        case .morning: self = .paceBrief
        case .weeklyReview: self = .weeklyReview
        case .closeDay: self = .closeDay
        case .realityCheck: self = .realityCheck
        case .intention: self = .reminders
        case .daylight: self = .daylight
        case .untracked: self = .untracked
        case .sleepConfirm: self = .sleepCheck
        case .question: self = .questions
        case .running: return nil
        }
    }
}

public struct PromptSettings: Codable, Hashable, Sendable {
    /// Only what differs from the defaults is stored, keyed by `PromptKind.rawValue`.
    public var severity: [String: Severity]

    public init(_ severity: [PromptKind: Severity] = [:]) {
        self.severity = Dictionary(severity.map { ($0.key.rawValue, $0.value) }, uniquingKeysWith: { $1 })
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw: [String: String] = c.lenient(.severity, [:])
        severity = raw.compactMapValues(Severity.init(rawValue:))
    }

    enum CodingKeys: String, CodingKey { case severity }

    public subscript(_ k: PromptKind) -> Severity {
        get { severity[k.rawValue] ?? k.defaultSeverity }
        set {
            severity[k.rawValue] = newValue == k.defaultSeverity ? nil : newValue
        }
    }

    /// What actually happens: an Alarm without alarms allowed is a notification.
    public func effective(_ k: PromptKind, alarmsAllowed: Bool) -> Severity {
        let s = self[k]
        if s == .alarm && !alarmsAllowed { return .notification }
        return s
    }

    /// Sends a notification (an Alarm also gets one, as before).
    public func notifies(_ k: PromptKind) -> Bool {
        effective(k, alarmsAllowed: true) >= .notification
    }

    public func rings(_ k: PromptKind, alarmsAllowed: Bool) -> Bool { effective(k, alarmsAllowed: alarmsAllowed) == .alarm }

    /// Notifications whose kind is set to Alarm also ring (the kinds `NudgePlanner.alarms` doesn't already cover).
    public func alarms(from xs: [PlannedNudge], alarmsAllowed: Bool) -> [PlannedAlarm] {
        let covered: Set<PromptKind> = [.wake, .bedtime, .leave, .missedStart]
        return xs.compactMap { n in
            guard let k = PromptKind(n.kind), !covered.contains(k), rings(k, alarmsAllowed: alarmsAllowed) else { return nil }
            return PlannedAlarm(key: "prompt.\(n.id)", kind: .prompt, at: n.at, title: n.title, blockId: n.blockId)
        }
    }

    /// Keeps the notifications whose kind is set to notify, and the Live Activity's ones when no activity is up or
    /// after iOS has ended it (`liveUntil`). v2.1 §8: there is usually none, so a push is the way they arrive.
    public func filter(_ xs: [PlannedNudge], liveUntil: Date? = nil) -> [PlannedNudge] {
        xs.filter { n in
            guard let k = PromptKind(n.kind) else { return true }
            return notifies(k) || (self[k] == .liveActivity && (liveUntil.map { n.at >= $0 } ?? true))
        }
    }
}
