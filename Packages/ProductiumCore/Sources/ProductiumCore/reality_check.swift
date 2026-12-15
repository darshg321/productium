import Foundation

// v2.1 §11.1: the BeReal check. Once a day at a random waking minute (never in class, asleep or in a running
// session), "What are you doing right now?" with autopilot's guess and two other likely answers, two minutes to
// answer (a late answer still counts, marked late). Each answer is compared with what autopilot had for that
// minute, so Review can say how often it's right, per source; a wrong guess is a correction. It replaces every other
// "what are you doing?" prompt.

public struct RealityCheck: Codable, Hashable, Identifiable, Sendable {
    public var day: DayKey
    public var at: Date
    /// What autopilot had for that minute, and where it came from (`RealityChecks.Source`).
    public var autopilot: String?
    public var source: String?
    public var answer: String?
    public var answeredAt: Date?
    /// The three buttons it was sent with (`NotificationAction.check(n)` is the nth).
    public var choices: [String]

    public var id: DayKey { day }

    public init(day: DayKey, at: Date, autopilot: String? = nil, source: String? = nil, answer: String? = nil, answeredAt: Date? = nil,
                choices: [String] = []) {
        self.day = day
        self.at = at
        self.choices = choices
        self.autopilot = autopilot
        self.source = source
        self.answer = answer
        self.answeredAt = answeredAt
    }

    public var late: Bool { answeredAt.map { $0.timeIntervalSince(at) > RealityChecks.answerWithin } ?? false }
    /// Autopilot had it right (nil until answered).
    public var right: Bool? {
        answer.map { a in autopilot.map { ActivityIdentity.key($0) == ActivityIdentity.key(a) } ?? false }
    }
}

public enum RealityChecks {
    public static let answerWithin: TimeInterval = 120
    /// The window it can fall in: half an hour after waking to half an hour before bed.
    public static let margin: TimeInterval = 30 * 60
    public static let kept = 120

    public enum Source: String, Sendable {
        case phone, laptop, sensor, routine, calendar, health, you, usual, none

        public var title: String {
            switch self {
            case .phone: return "phone"
            case .laptop: return "laptop"
            case .sensor: return "sensors"
            case .routine: return "routines"
            case .calendar: return "calendar"
            case .health: return "Health"
            case .you: return "you"
            case .usual: return "usual at this hour"
            case .none: return "nothing"
            }
        }
    }

    /// The day's minute, the same on every replan (seeded by the day): awake, not in fixed time (class) or planned sleep.
    public static func time(on day: Date, plan: Plan, entries: [Entry], book: DayRuleBook, tree: CategoryTree, schoolDay: Bool,
                            calendar cal: Calendar) -> Date? {
        let range = Days.dayInterval(day, cal)
        guard let wake = plan.wakePlans.first(where: { cal.isDate($0.wake, inSameDayAs: day) })?.wake
                ?? cal.date(bySettingHour: 8, minute: 0, second: 0, of: day) else { return nil }
        let bed = plan.blocks.filter { $0.kind == .sleep && $0.start > wake }.map(\.start).min()
            ?? cal.date(bySettingHour: 22, minute: 0, second: 0, of: day) ?? range.end
        let from = wake.addingTimeInterval(margin), to = min(bed, range.end).addingTimeInterval(-margin)
        guard to > from else { return nil }
        let busy = Days.expand(entries, in: DateInterval(start: from, end: to), now: from, book: book, calendar: cal)
            .filter { TimeLog.isFixed($0, tree: tree, schoolDay: schoolDay) }.map { DateInterval(start: $0.start, end: $0.end) }
            + plan.blocks.filter { $0.kind == .sleep }.map { DateInterval(start: $0.start, end: $0.end) }
        var minutes: [Date] = []
        var t = from
        while t < to {
            if !busy.contains(where: { $0.start <= t && t < $0.end }) { minutes.append(t) }
            t = t.addingTimeInterval(5 * 60)
        }
        guard !minutes.isEmpty else { return nil }
        let seed = Planner.stableUUID("check|\(DayKeys.key(day, cal))").uuid
        let n = Int(seed.0) << 8 | Int(seed.1)
        return minutes[n % minutes.count]
    }

    /// What autopilot had for `t`: the log's entry then and its source, else what you usually do then.
    public static func autopilot(at t: Date, entries: [Entry], book: DayRuleBook, tree: CategoryTree, now: Date,
                                 calendar cal: Calendar) -> (title: String, source: Source)? {
        let slice = TimeLog.past(.init(entries: entries, book: book), in: DateInterval(start: t, duration: 60), now: max(now, t.addingTimeInterval(60)),
                                 calendar: cal).first
        if let e = slice?.entry {
            let source: Source
            switch e.source {
            case .sensor: source = e.entry.confidence == Autopilot.appConfidence ? .phone : e.entry.note?.hasPrefix(Autopilot.laptop) == true ? .laptop : .sensor
            case .plan: source = .routine
            case .calendar: source = .calendar
            case .health: source = .health
            case .you: source = e.assumed ? .routine : .you
            }
            return (e.title, source)
        }
        return GapPieces.candidates(DateInterval(start: t, duration: 60), entries: entries, tree: tree, calendar: cal)
            .first { $0.why != .often }.map { ($0.title, .usual) }
    }

    /// The three buttons: autopilot's guess first, then the likeliest others.
    public static func choices(guess: String?, likely: [String]) -> [String] {
        var out: [String] = [], seen = Set<String>()
        for t in [guess].compactMap({ $0 }) + likely where seen.insert(ActivityIdentity.key(t)).inserted {
            out.append(t)
            if out.count == 3 { break }
        }
        return out
    }

    /// "Autopilot was right 27 of 30 times", overall and per source, over the checks answered since `since`.
    public static func accuracy(_ checks: [RealityCheck], since: Date) -> (right: Int, total: Int, bySource: [String: (right: Int, total: Int)]) {
        var right = 0, total = 0, by: [String: (right: Int, total: Int)] = [:]
        for c in checks where c.at >= since {
            guard let r = c.right else { continue }
            total += 1
            if r { right += 1 }
            let s = c.source ?? Source.none.rawValue
            by[s, default: (0, 0)].total += 1
            if r { by[s, default: (0, 0)].right += 1 }
        }
        return (right, total, by)
    }

    /// The day's check as a notification; its buttons are `choices` (`NotificationAction.check`).
    public static func nudge(_ c: RealityCheck, choices: [String]) -> PlannedNudge {
        PlannedNudge(id: "track.check.\(c.day)", kind: .realityCheck, at: c.at, title: "What are you doing right now?",
                     body: "Two minutes to answer" + (choices.isEmpty ? "." : ": \(choices.joined(separator: ", ")), or something else."),
                     deeplink: "productium://check")
    }

    /// "Autopilot was right 27 of 30 times this month"
    public static func line(_ checks: [RealityCheck], since: Date) -> String? {
        let a = accuracy(checks, since: since)
        guard a.total > 0 else { return nil }
        return "Autopilot was right \(a.right) of \(a.total) time\(a.total == 1 ? "" : "s") this month"
    }
}
