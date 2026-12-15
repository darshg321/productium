import Foundation

public enum NudgeLevel: String, Codable, CaseIterable, Sendable {
    case gentle, standard, persistent

    public var title: String {
        switch self {
        case .gentle: return "Gentle"
        case .standard: return "Standard"
        case .persistent: return "Persistent"
        }
    }

    public var summary: String {
        switch self {
        case .gentle:
            return "Block starts, “how did it go?”, wind-down, and the evening before something is due."
        case .standard:
            return "Adds a 10-minute heads-up before work, one follow-up if you haven't started, a leave-soon warning and bedtime."
        case .persistent:
            return "Adds more follow-ups, a “still up?” after bedtime, a same-day deadline reminder, and more scrolling check-ins."
        }
    }

    public var followUps: [Int] {
        switch self {
        case .gentle: return []
        case .standard: return [7]
        case .persistent: return [5, 12, 20]
        }
    }

    public var scrollCheckIns: [Int] {
        switch self {
        case .gentle: return [15]
        case .standard: return [10, 20]
        case .persistent: return [10, 20, 30]
        }
    }
}

/// How many follow-ups to send; each kind's on/off is in `PromptSettings`.
public struct NudgeSettings: Codable, Hashable, Sendable {
    public var level: NudgeLevel

    public init(level: NudgeLevel = .standard) {
        self.level = level
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = c.lenient(.level, NudgeSettings().level)
    }
}

public enum PlanMoment: String, Codable, CaseIterable, Sendable {
    case focus, breakTime, busy, free, windDown, sleep

    public var title: String {
        switch self {
        case .focus: return "Focus"
        case .breakTime: return "Break"
        case .busy: return "Busy"
        case .free: return "Free"
        case .windDown: return "Wind-down"
        case .sleep: return "Sleep"
        }
    }
}

extension Plan {
    public func moment(at now: Date) -> PlanMoment {
        guard let b = blocks.first(where: { $0.start <= now && now < $0.end }) else { return .free }
        switch b.kind {
        case .work, .review: return .focus
        case .breakTime: return .breakTime
        case .free, .gap: return .free
        case .commitment, .event, .meal, .routine: return .busy
        case .windDown: return .windDown
        case .sleep: return .sleep
        }
    }
}

public enum NudgeKind: String, Codable, CaseIterable, Sendable {
    case leadUp, start, followUp, windDown, bedtime, stillUp, leaveSoon, leaveNow, deadline, checkIn, morning, intention
    case daylight
    /// v1.2 D4: "What are you up to?" (live) or "Nothing logged 3:10–4:30" (past).
    case untracked
    /// v1.2 A7: "Slept about 11:20–7:05?"
    case sleepConfirm
    /// v1.2 N7: a question from what the phone noticed ("You're home, but school's on until 3").
    case question
    /// Not sent since 1.9 (the Live Activity shows the running entry); kept so stored rule mutes still decode.
    case running
    /// v1.5 B4 / D4: the session you're in reached its planned end (+15 · +30 · Tomorrow · Done, and a stand-up).
    case sessionEnd
    /// v1.8: Sunday's weekly review.
    case weeklyReview
    /// v2.0 §5.9: at wind-down, "Close the day".
    case closeDay
    /// v2.1 §11.1: once a day, "What are you doing right now?"
    case realityCheck

    /// v1.2 A8: the notification category each kind uses. Only these have actions; the text-input ones say so.
    public var category: NotificationCategory? {
        switch self {
        case .start, .followUp: return .start
        case .leadUp: return .lead
        case .checkIn: return .checkIn
        case .deadline: return .deadline
        case .untracked: return .untracked
        case .sleepConfirm: return .sleepConfirm
        case .question: return .question
        case .sessionEnd: return .sessionEnd
        case .morning: return .morning
        case .realityCheck: return .realityCheck
        default: return nil
        }
    }
}

/// v1.2 A8: notification categories. Copy may invite a reply only when its category takes text.
/// Ids of the notifications core plans; the app replaces all of them on each schedule.
public enum NudgeID {
    public static let ownedPrefixes = ["plan.", "track.", "intent."]
}

public enum NotificationCategory: String, CaseIterable, Sendable {
    case start = "BLOCK_START", lead = "LEAD_UP", checkIn = "CHECK_IN", deadline = "DEADLINE", scroll = "SCROLL"
    case untracked = "UNTRACKED", sleepConfirm = "SLEEP_CONFIRM", question = "QUESTION"
    case sessionEnd = "SESSION_END"
    /// v2.1 §9: the morning's mood quadrants.
    case morning = "MORNING"
    /// v2.1 §11.1: the reality check's three answers (registered with each day's).
    case realityCheck = "REALITY_CHECK"

    public var takesText: Bool {
        switch self {
        case .checkIn, .untracked, .sleepConfirm, .question: return true
        default: return false
        }
    }

    /// Words that invite typing an answer. A body with any of them needs a text field (`takesText`).
    public static let replyWords = ["reply", "answer", "type", "tell me", "say", "write"]

    public static func invitesReply(_ text: String) -> Bool {
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        return replyWords.contains { w in w.contains(" ") ? text.lowercased().contains(w) : words.contains(w) }
    }
}

public struct PlannedNudge: Hashable, Sendable {
    public var id: String
    public var kind: NudgeKind
    public var at: Date
    public var title: String
    public var body: String
    public var blockId: UUID?
    public var itemId: UUID?
    public var deeplink: String?
    public var urgent: Bool
    /// Delivered without a sound (the morning brief).
    public var silent = false
    /// One-tap answers shown as actions (start buttons for "What are you up to?").
    public var actions: [String]
    /// The stretch a question is about (an untracked stretch, a night).
    public var window: DateInterval?

    public init(id: String, kind: NudgeKind, at: Date, title: String, body: String, blockId: UUID? = nil,
                itemId: UUID? = nil, deeplink: String? = nil, urgent: Bool = false, actions: [String] = [],
                window: DateInterval? = nil) {
        self.actions = actions
        self.window = window
        self.id = id
        self.kind = kind
        self.at = at
        self.title = title
        self.body = body
        self.blockId = blockId
        self.itemId = itemId
        self.deeplink = deeplink
        self.urgent = urgent
    }
}

public struct PlannedAlarm: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case wake, bedtime, leave, missedStart
        /// v1.2 O4: an approved alarm `Alert` on an Entry (`EntryAlerts`).
        case entry
        /// v1.3 E: any other prompt set to Alarm.
        case prompt
    }
    public var key: String
    public var kind: Kind
    public var at: Date
    public var title: String
    public var blockId: UUID?

    public init(key: String, kind: Kind, at: Date, title: String, blockId: UUID? = nil) {
        self.key = key
        self.kind = kind
        self.at = at
        self.title = title
        self.blockId = blockId
    }
}

public struct NudgeInput {
    public var now: Date
    public var calendar: Calendar
    public var plan: Plan
    public var items: [WorkItem]
    public var settings: NudgeSettings
    public var startedBlockId: UUID?
    public var answeredBlockIds: Set<UUID>
    public var snoozedBlockIds: Set<UUID>
    /// What's running now (H4: no "hasn't started" follow-up while you're tracking something else).
    public var running: Entry?
    public var tree: CategoryTree
    public var limit: Int
    public var timeLabel: ((Date) -> String)?
    public var policy: BehaviourPolicy
    public var dayRules: DayRuleBook
    /// v1.3 E: what each kind of prompt does (nil: from the v1.2 toggles in `settings`).
    public var prompts: PromptSettings
    public var alarmsAllowed: Bool
    /// The Now activity is on the Lock Screen.
    public var liveActivity: Bool
    /// v1.8: work in the 7 days before this Sunday (nil: no weekly review notification).
    public var weekWorkMinutes: Int?
    /// The log, for what's left of each task (`TaskProgress`).
    public var entries: [Entry] = []
    /// v2.0: when today's Free Now was set to fire (it fires once a day).
    public var freeNowAt: Date?
    /// v2.0: until when the Live Activity shows; a prompt it carries is pushed once iOS has ended it.
    public var liveUntil: Date?
    /// Decisions already acknowledged or snoozed (`FitDecisions.showing`).
    public var dismissed: Set<String> = []

    public init(now: Date, calendar: Calendar, plan: Plan, items: [WorkItem], settings: NudgeSettings,
                startedBlockId: UUID? = nil, answeredBlockIds: Set<UUID> = [], snoozedBlockIds: Set<UUID> = [],
                running: Entry? = nil, limit: Int = 52, timeLabel: ((Date) -> String)? = nil,
                policy: BehaviourPolicy = BehaviourPolicy(), dayRules: DayRuleBook = DayRuleBook(),
                prompts: PromptSettings? = nil, alarmsAllowed: Bool = true, liveActivity: Bool = true,
                tree: CategoryTree = CategoryTree()) {
        self.prompts = prompts ?? PromptSettings()
        self.alarmsAllowed = alarmsAllowed
        self.liveActivity = liveActivity
        self.dayRules = dayRules
        self.policy = policy
        self.now = now
        self.calendar = calendar
        self.plan = plan
        self.items = items
        self.settings = settings
        self.startedBlockId = startedBlockId
        self.answeredBlockIds = answeredBlockIds
        self.snoozedBlockIds = snoozedBlockIds
        self.running = running
        self.tree = tree
        self.limit = limit
        self.timeLabel = timeLabel
    }
}

public enum NudgePlanner {
    public static let horizon: TimeInterval = 86400

    public static func quietWhileWorking(_ nudges: [PlannedNudge], running: Entry?, tree: CategoryTree) -> [PlannedNudge] {
        guard isWorking(running, tree: tree) else { return nudges }
        return nudges.filter { [.leaveSoon, .leaveNow, .sessionEnd].contains($0.kind) }
    }

    public static func isWorking(_ running: Entry?, tree: CategoryTree) -> Bool {
        guard let running else { return false }
        return running.taskId != nil || tree.isUnder(running.category, CategoryTree.work) || tree.isUnder(running.category, CategoryTree.school)
    }

    /// v2.0 §5.9: three notifications a day by default: Morning at wake (silent), Free Now (once), and Close the Day
    /// at wind-down. A deadline is only announced when it needs a decision. What's happening now is on the Live
    /// Activity; bedtime and leaving are pushed only if you set them to, or once iOS has ended the activity.
    public static func plan(_ input: NudgeInput) -> [PlannedNudge] {
        let now = input.now
        let end = now.addingTimeInterval(horizon)
        func time(_ d: Date) -> String { input.timeLabel?(d) ?? TimeText.clock12(d, input.calendar) }
        var all: [PlannedNudge] = []
        if let w = input.plan.wakePlans.first(where: { $0.wake > now && $0.wake < end }), let brief = morning(w, input: input) {
            all.append(brief)
        }
        if let free = freeNow(input) { all.append(free) }
        all += closeDay(input, end: end) + decision(input) + evening(input, end: end) + leaving(input, end: end, time: time)
        if let review = weeklyReview(input) { all.append(review) }
        let out = all.filter { $0.at > now.addingTimeInterval(30) && $0.at < end }
        let kept = input.prompts.filter(out, liveUntil: input.liveUntil)
            .filter { !input.plan.isMuted($0.kind, at: $0.at, calendar: input.calendar) }
        return Array(dedupe(kept).sorted { $0.at < $1.at }.prefix(input.limit))
    }

    /// Morning, at wake, silent: today's budget and the first item, and (v2.1 §9) how you feel, one tap on its
    /// buttons: the day's first tap. On a day with nothing asked, just the mood.
    static func morning(_ w: WakePlan, input: NudgeInput) -> PlannedNudge? {
        let key = Int(input.calendar.startOfDay(for: w.wake).timeIntervalSince1970)
        let day = input.plan.budget(on: w.wake, calendar: input.calendar).flatMap { $0.left > 0 && !$0.queue.isEmpty ? $0 : nil }
        let title = day.map { "Today: \(minutesLabel($0.left, .long))" } ?? "Good morning"
        let body = day.map { d in
            "First: \(d.queue[0].title) (\(minutesLabel(d.queue[0].minutes, .long)))" + (d.queue.count > 1 ? ", then \(d.queue.count - 1) more." : ".")
        }.map { $0 + " How are you feeling?" } ?? "How are you feeling?"
        var brief = PlannedNudge(id: "plan.morning.\(key)", kind: .morning, at: w.wake, title: title, body: body,
                                 itemId: day?.queue[0].itemId, deeplink: "productium://today")
        brief.silent = true
        return brief
    }

    /// Free Now, once a day: when a free window opens with budget left and nothing running, the top of the queue
    /// with a Start button. The queue's forecast is where the next free window is.
    static func freeNow(_ input: NudgeInput) -> PlannedNudge? {
        let now = input.now, cal = input.calendar
        guard let today = input.plan.budget(on: now, calendar: cal), today.left > 0, let top = today.queue.first else { return nil }
        if let sent = input.freeNowAt, cal.isDate(sent, inSameDayAs: now), sent <= now { return nil }
        let ahead = queueForecast(input.plan, now: now, calendar: cal)
        guard let window = ahead.first else { return nil }
        if window.start <= now, input.running != nil { return nil }
        let block = ahead.first { $0.itemId == top.itemId } ?? window
        let session = min(top.minutes, max(block.minutes, 5))
        return PlannedNudge(id: "plan.free.\(DayKeys.key(now, cal))", kind: .start, at: max(window.start, now.addingTimeInterval(60)),
                            title: "Free now: \(top.title)",
                            body: "\(minutesLabel(session, .long)) of today's \(minutesLabel(today.left, .long)).",
                            blockId: block.id, itemId: top.itemId, deeplink: "productium://now")
    }

    /// Today's queue as the plan forecasts it into free time, in order; the first is where the next free window is.
    static func queueForecast(_ plan: Plan, now: Date, calendar cal: Calendar) -> [PlannedBlock] {
        let dayEnd = Days.dayInterval(now, cal).end
        return plan.blocks.filter { $0.isStudy && $0.itemId != nil && !($0.sourceId?.hasPrefix("entry:") ?? false)
            && $0.end > now && $0.start < dayEnd }.sorted { $0.start < $1.start }
    }

    /// Close the Day, at wind-down (before bed when no wind-down is planned).
    static func closeDay(_ input: NudgeInput, end: Date) -> [PlannedNudge] {
        let now = input.now, cal = input.calendar, plan = input.plan
        let starts = plan.blocks.filter { $0.kind == .windDown && $0.start > now && $0.start < end }.map(\.start)
        let fallback = plan.blocks.filter { $0.kind == .sleep && $0.start > now && $0.start < end }.map { $0.start.addingTimeInterval(-30 * 60) }
        return (starts.isEmpty ? fallback : starts).prefix(1).map { at in
            let day = plan.budget(on: at.addingTimeInterval(-3 * 3600), calendar: cal)
            let body = day.map { $0.share == 0 ? "Swipe through today's drafts, about a minute."
                : $0.isMet ? "Today's queue is done. Swipe through today's drafts, about a minute."
                : "Swipe through today's drafts, about a minute. What's left of the queue is already spread over the days ahead." }
                ?? "Swipe through today's drafts, about a minute."
            return PlannedNudge(id: "plan.close.\(DayKeys.key(at.addingTimeInterval(-3 * 3600), cal))", kind: .closeDay, at: at,
                                title: "Confirm today", body: body, deeplink: "productium://close")
        }
    }

    /// A deadline is announced only when it needs a decision (§5.4 #5): at 6 pm, with the numbers.
    static func decision(_ input: NudgeInput) -> [PlannedNudge] {
        let now = input.now, cal = input.calendar
        guard let at = cal.date(bySettingHour: 18, minute: 0, second: 0, of: now), at > now,
              let d = FitDecisions.showing(FitDecisions.make(plan: input.plan, items: input.items, now: now), dismissed: input.dismissed,
                                           today: DayKeys.key(now, cal)).first else { return [] }
        return [PlannedNudge(id: "plan.fit.\(d.id).\(d.band)", kind: .deadline, at: at, title: "\(d.title) needs a decision",
                             body: d.message(now: now, calendar: cal) + " Trim it, get more time, or drop it.",
                             itemId: d.id, deeplink: "productium://today")]
    }

    /// Bedtime (off by default: the Live Activity carries it).
    static func evening(_ input: NudgeInput, end: Date) -> [PlannedNudge] {
        input.plan.blocks.filter { $0.kind == .sleep && $0.start > input.now && $0.start < end }.map { s in
            PlannedNudge(id: "plan.bed.\(s.id)", kind: .bedtime, at: s.start, title: "Bedtime",
                         body: s.hint.map { "Lights out now for \($0)." } ?? "Lights out now.", urgent: true)
        }
    }

    /// "Time to go" before the first commitment (off by default: the Live Activity carries it).
    static func leaving(_ input: NudgeInput, end: Date, time: (Date) -> String) -> [PlannedNudge] {
        input.plan.wakePlans.compactMap { w in
            guard let leave = w.leaveBy, leave > input.now, leave < end else { return nil }
            return PlannedNudge(id: "plan.leave.now.\(Int(leave.timeIntervalSince1970))", kind: .leaveNow, at: leave,
                                title: "Time to go", body: w.firstCommitment.map { "Leave now to be there by \(time($0))." } ?? "Leave now.",
                                urgent: true)
        }
    }

    /// Sunday at 10:00, once the week (Monday to Saturday… the 7 days before Sunday) is complete.
    public static func weeklyReviewAt(now: Date, calendar cal: Calendar) -> Date? {
        guard cal.component(.weekday, from: now) == 1,
              let at = cal.date(bySettingHour: 10, minute: 0, second: 0, of: now), at > now else { return nil }
        return at
    }

    static func weeklyReview(_ input: NudgeInput) -> PlannedNudge? {
        guard let minutes = input.weekWorkMinutes, let at = weeklyReviewAt(now: input.now, calendar: input.calendar) else { return nil }
        let hours = Double(minutes) / 60
        let amount = hours >= 10 ? "\(Int(hours.rounded())) hours" : String(format: "%.1f hours", hours)
        return PlannedNudge(id: "plan.review.\(Int(at.timeIntervalSince1970))", kind: .weeklyReview, at: at,
                            title: "Your weekly review is ready",
                            body: "You spent \(amount) being productive this week.", deeplink: "productium://review")
    }

    public static let dailyCap = 8

    /// D2: at most `cap` notifications a day (alarms aren't counted). The least important go first. v1.6 C4: sleep
    /// (wind-down, bedtime, the sleep question) and the morning summary outrank leaving and session starts; with the Live
    /// Activity showing, session starts (which it already shows) go first, but only while it lasts (`liveUntil`: iOS
    /// ends it after 8 hours and can't start one from the background). What was already delivered today counts.
    public static func capped(_ xs: [PlannedNudge], cap: Int, delivered: (today: Date, count: Int)? = nil,
                              liveActivity: Bool = false, liveUntil: Date? = nil,
                              calendar cal: Calendar) -> (kept: [PlannedNudge], dropped: [PlannedNudge]) {
        guard cap > 0 else { return (xs, []) }
        var kept: [PlannedNudge] = [], dropped: [PlannedNudge] = []
        let priority = { (n: PlannedNudge) in
            liveActivity && n.kind == .start && (liveUntil.map { n.at < $0 } ?? true) ? 99 : capRank(n.kind)
        }
        for (start, day) in Dictionary(grouping: xs, by: { cal.startOfDay(for: $0.at) }) {
            let order = day.sorted { (priority($0), $0.at) < (priority($1), $1.at) }
            let used = delivered.map { cal.isDate($0.today, inSameDayAs: start) ? $0.count : 0 } ?? 0
            let keep = Set(order.prefix(max(0, cap - used)).map(\.id))
            for n in day { if keep.contains(n.id) { kept.append(n) } else { dropped.append(n) } }
        }
        return (kept.sorted { $0.at < $1.at }, dropped.sorted { $0.at < $1.at })
    }

    static func dedupe(_ xs: [PlannedNudge]) -> [PlannedNudge] {
        var byMinute: [Int: [PlannedNudge]] = [:]
        for n in xs { byMinute[Int(n.at.timeIntervalSince1970 / 60), default: []].append(n) }
        var out: [PlannedNudge] = []
        for (_, group) in byMinute {
            if let best = group.sorted(by: { rank($0.kind) < rank($1.kind) }).first { out.append(best) }
        }
        return out
    }

    /// What the daily cap keeps first.
    static func capRank(_ k: NudgeKind) -> Int {
        switch k {
        case .closeDay: return 0
        case .morning: return 1
        case .start: return 2
        case .deadline: return 3
        case .bedtime: return 4
        case .sleepConfirm: return 5
        case .leaveNow: return 6
        default: return 8 + rank(k)
        }
    }

    static func rank(_ k: NudgeKind) -> Int {
        switch k {
        case .leaveNow: return 0
        case .start: return 1
        case .leaveSoon: return 2
        case .bedtime: return 3
        case .followUp: return 4
        case .deadline: return 5
        case .leadUp: return 6
        case .sessionEnd: return 4
        case .windDown: return 7
        case .checkIn: return 9
        case .morning: return 10
        case .stillUp: return 11
        case .untracked, .sleepConfirm, .question, .running: return 12
        case .intention: return 6
        case .daylight: return 10
        case .weeklyReview: return 10
        case .closeDay: return 3
        case .realityCheck: return 8
        }
    }

    public static func alarms(_ input: NudgeInput, max: Int = 6) -> [PlannedAlarm] {
        let rings = { (k: PromptKind) in input.prompts.rings(k, alarmsAllowed: input.alarmsAllowed) }
        let now = input.now, end = now.addingTimeInterval(horizon)
        var out: [PlannedAlarm] = []
        if rings(.bedtime), let s = input.plan.blocks.first(where: { $0.kind == .sleep && $0.start > now && $0.start < end }) {
            out.append(PlannedAlarm(key: "bed.\(DayKeys.key(s.end, input.calendar))", kind: .bedtime, at: s.start, title: "Bedtime"))
        }
        for w in input.plan.wakePlans {
            if rings(.leave), let leave = w.leaveBy, leave > now, leave < end {
                out.append(PlannedAlarm(key: "leave.\(DayKeys.key(leave, input.calendar))", kind: .leave, at: leave, title: "Time to leave"))
            }
        }
        let kept = out.filter { a in
            let kind: NudgeKind = a.kind == .bedtime ? .bedtime : a.kind == .leave ? .leaveNow : .start
            return !input.plan.isMuted(kind, at: a.at, calendar: input.calendar)
        }
        return Array(kept.sorted { $0.at < $1.at }.prefix(max))
    }
}

extension Array where Element == ScreenDay {
    public func merging(measured: [ScreenDay], calendar cal: Calendar) -> [ScreenDay] {
        var byDay = Dictionary(map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { $1 })
        for m in measured {
            let d = cal.startOfDay(for: m.day)
            if let e = byDay[d], e.source != "shortcuts" { continue }
            byDay[d] = m
        }
        return byDay.values.sorted { $0.day < $1.day }
    }
}
