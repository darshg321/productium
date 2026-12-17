import Foundation

// Sets and UUID-keyed dictionaries encode in a stable order, so an export round-trips byte for byte.
@propertyWrapper
public struct SortedSet<T: Hashable & Codable & Comparable & Sendable>: Codable, Hashable, Sendable {
    public var wrappedValue: Set<T>
    public init(wrappedValue: Set<T>) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws {
        wrappedValue = Set(try decoder.singleValueContainer().decode([T].self))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue.sorted())
    }
}

extension UUID: @retroactive CodingKeyRepresentable {
    public var codingKey: CodingKey { UUIDKey(stringValue: uuidString) }
    public init?<T: CodingKey>(codingKey: T) { self.init(uuidString: codingKey.stringValue) }
    struct UUIDKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

public struct TimeOfDay: Codable, Hashable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(_ hour: Int, _ minute: Int = 0) {
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
    }

    public init(minutes: Int) {
        let m = ((minutes % 1440) + 1440) % 1440
        self.init(m / 60, m % 60)
    }

    public var minutesFromMidnight: Int { hour * 60 + minute }

    public static func < (a: TimeOfDay, b: TimeOfDay) -> Bool { a.minutesFromMidnight < b.minutesFromMidnight }

    public var label: String { String(format: "%d:%02d", hour, minute) }

    enum CodingKeys: String, CodingKey { case hour, minute }

    /// `{hour, minute}`, or "HH:mm" / "9pm" as the model sometimes writes it.
    public init(from decoder: Decoder) throws {
        if let s = try? decoder.singleValueContainer().decode(String.self) {
            guard let t = ClockText.timeOfDay(s) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a time: \(s)"))
            }
            self = t
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Int.self, forKey: .hour), (try? c.decode(Int.self, forKey: .minute)) ?? 0)
    }
}

public enum TaskKind: String, Codable, CaseIterable, Sendable {
    case assignment, quiz, test, project, essay, application, reading, practice, chore, other

    public var isMemoryBased: Bool { self == .quiz || self == .test }

    public var isProduction: Bool {
        switch self {
        case .assignment, .project, .essay, .application, .chore: return true
        default: return false
        }
    }

    public var defaultEstimate: Int {
        switch self {
        case .quiz: return 60
        case .test: return 180
        case .assignment: return 60
        case .project: return 300
        case .essay: return 360
        case .application: return 600
        case .reading: return 45
        case .practice: return 30
        case .chore: return 30
        case .other: return 45
        }
    }

    public var symbol: String {
        switch self {
        case .assignment: return "doc.text"
        case .quiz: return "checklist"
        case .test: return "graduationcap"
        case .project: return "hammer"
        case .essay: return "pencil.line"
        case .application: return "building.columns"
        case .reading: return "book"
        case .practice: return "repeat"
        case .chore: return "checkmark.circle"
        case .other: return "circle"
        }
    }
}

public enum ItemSource: String, Codable, Sendable { case manual, calendar, ai }

public struct WorkItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var kind: TaskKind
    public var subject: String?
    /// A typed deadline goes when the date changes; a sourced one stays as provenance (`extendedFrom`).
    public var due: Date {
        didSet { if due != oldValue && !hasSourcedDeadline { deadline = nil } }
    }
    public var deadline: TaskDeadline?
    public var sourceLinks: [TaskSourceLink]?
    public var prerequisiteStep: UUID?
    public var requirement: TaskRequirement?
    public var estimateMinutes: Int
    public var importance: Int
    public var difficulty: Int
    /// v1.2: open / done / dropped. `isDone` reads and writes it.
    public var state: TaskState
    public var doneAt: Date?
    public var parentId: UUID?
    public var topics: [String]
    public var notes: String?
    public var source: ItemSource
    public var externalId: String?
    public var createdAt: Date
    public var color: String?
    public var deferralLog: [DeferralEvent]?
    /// v1.2: where its time is filed (nil: `CategoryRules` picks, usually Work › Studying › subject).
    public var category: CategoryID?
    /// v1.2 A2: not scheduled before this ("not today", "start Thursday").
    public var notBefore: Date?
    /// v1.2: at most this much of it in one day ("no more than 45 min of reading a day").
    public var maxMinutesPerDay: Int?
    /// v1.2 H: the first concrete step, named in reminders (instead of a separate "starter" task).
    public var firstStep: String?
    /// v1.6 B5: every session is this long ("each Hamlet session 1.5 hours exactly"); nil lets the planner choose.
    public var sessionMinutes: Int?
    /// v1.8: chosen in a doesn't-fit decision: up to this much less sleep a night before it's due (never under 5.5 h).
    public var sleepCutMinutes: Int?
    /// v1.8: chosen in a doesn't-fit decision: meals planned this long on days before it's due.
    public var mealMinutes: Int?
    /// v1.8: your last answer to "how much is left?" after stopping work on it (`TaskProgress`).
    public var progress: ProgressReport?
    /// v1.8: the estimate before your first revision, kept for calibration.
    public var originalEstimate: Int?
    public var estimateBounds: EstimateBounds?
    /// v1.8: a background second look at its steps (`TaskRefinements`).
    public var refinement: TaskRefinement?
    /// v2.0 §5.4 #10: no deadline. Open work: outside the budget, offered when required work is in good shape.
    public var undated: Bool?
    /// v2.0 §5.4 #9: no estimate (a project whose length nobody can name); `estimateMinutes` isn't read.
    public var openEnded: Bool?
    /// v2.0: what an open-ended task with a deadline takes a day ("about an hour"); nil: its own recent pace.
    public var dailyMinutes: Int?
    /// v2.0: the goal its hours count toward (a step uses its parent's).
    public var goalId: UUID?
    /// v2.1 §4.3: what it is, answered after it was added; `needsDetails` until then.
    public var details: TaskDetails?
    public var needsDetails: Bool?

    /// Has a deadline: leveled into the days before it, and part of each day's budget.
    public var isRequired: Bool { undated != true }
    public var isOpenEnded: Bool { openEnded == true }
    /// What an undated task's `due` holds, so nothing reads it as late.
    public static let noDue = Date(timeIntervalSince1970: 4_102_444_800)

    public var isDone: Bool {
        get { state == .done }
        set { state = newValue ? .done : (state == .done ? .open : state) }
    }

    public init(id: UUID = UUID(), title: String, kind: TaskKind, subject: String? = nil, due: Date,
                estimateMinutes: Int? = nil, importance: Int = 3,
                difficulty: Int = 2, isDone: Bool = false, doneAt: Date? = nil, parentId: UUID? = nil,
                topics: [String] = [], notes: String? = nil, source: ItemSource = .manual,
                externalId: String? = nil, createdAt: Date = Date(), color: String? = nil) {
        self.id = id
        self.title = title
        self.kind = kind
        self.subject = subject
        self.due = due
        self.estimateMinutes = max(5, estimateMinutes ?? kind.defaultEstimate)
        self.importance = max(1, min(5, importance))
        self.difficulty = max(1, min(3, difficulty))
        self.state = isDone ? .done : .open
        self.doneAt = doneAt
        self.parentId = parentId
        self.topics = topics
        self.notes = notes
        self.source = source
        self.externalId = externalId
        self.createdAt = createdAt
        self.color = color
    }

    /// A step of `parent`, inheriting what places it (due, weights, topics, category, colour, not-before).
    public static func step(of parent: WorkItem, title: String, minutes: Int, after: UUID?, notes: String? = nil,
                            source: ItemSource = .manual, createdAt: Date) -> WorkItem {
        var step = WorkItem(title: title, kind: parent.kind, subject: parent.subject, due: parent.due, estimateMinutes: minutes,
                            importance: parent.importance, difficulty: parent.difficulty, parentId: parent.id,
                            topics: parent.topics, notes: notes, source: source, createdAt: createdAt, color: parent.color)
        step.category = parent.category
        step.goalId = parent.goalId
        step.notBefore = parent.notBefore
        step.prerequisiteStep = after
        return step
    }

    /// The order steps are done in: as created, then by due.
    public static func stepOrder(_ a: WorkItem, _ b: WorkItem) -> Bool { (a.createdAt, a.due) < (b.createdAt, b.due) }
}

public enum CommitmentKind: String, Codable, CaseIterable, Sendable {
    case school, extracurricular, job, family, other
}

public struct ActivityPeriod: Codable, Hashable, Sendable {
    public var title: String
    public var start: TimeOfDay
    public var end: TimeOfDay
    @SortedSet public var weekdays: Set<Int>
    /// Extra condition besides `weekdays` ("only on B days"). Evaluated where the day's activities are resolved.
    public var when: DayRule?

    public init(title: String, start: TimeOfDay, end: TimeOfDay, weekdays: Set<Int> = [], when: DayRule? = nil) {
        self.title = title
        self.start = start
        self.end = end
        self.weekdays = weekdays
        self.when = when
    }

    /// An empty weekday set means every day the activity runs.
    public func applies(on weekday: Int) -> Bool { weekdays.isEmpty || weekdays.contains(weekday) }
}

public struct Commitment: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var kind: CommitmentKind
    @SortedSet public var weekdays: Set<Int>
    public var start: TimeOfDay
    public var end: TimeOfDay
    public var bufferMinutes: Int
    public var validFrom: Date?
    public var validUntil: Date?
    public var color: String?
    public var periods: [ActivityPeriod]?
    /// Extra condition besides `weekdays` (A/B days, odd weeks, exam-week). v1.1 A2.
    public var when: DayRule?

    public init(id: UUID = UUID(), title: String, kind: CommitmentKind, weekdays: Set<Int>,
                start: TimeOfDay, end: TimeOfDay, bufferMinutes: Int = 10,
                validFrom: Date? = nil, validUntil: Date? = nil, color: String? = nil, periods: [ActivityPeriod]? = nil,
                when: DayRule? = nil) {
        self.when = when
        self.periods = periods
        self.id = id
        self.title = title
        self.kind = kind
        self.weekdays = weekdays
        self.start = start
        self.end = end
        self.bufferMinutes = bufferMinutes
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.color = color
    }
}

public struct FixedEvent: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var kind: CommitmentKind
    public var color: String?

    public init(id: String, title: String, start: Date, end: Date, kind: CommitmentKind = .other, color: String? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = max(end, start)
        self.kind = kind
        self.color = color
    }
}

public enum Chronotype: String, Codable, CaseIterable, Sendable {
    case early, intermediate, late

    public static func nearest(shiftHours h: Double) -> Chronotype {
        allCases.min { abs($0.shiftHours - h) < abs($1.shiftHours - h) } ?? .intermediate
    }

    public var shiftHours: Double {
        switch self {
        case .early: return -1.5
        case .intermediate: return 0
        case .late: return 1.5
        }
    }
}

public struct Preferences: Codable, Hashable, Sendable {
    public var sleepNeedMinutes: Int
    /// The Box warns when a logged night is shorter; the planner's floor is `SleepPolicy.hardFloorMinutes`.
    public var sleepFloorMinutes: Int
    public var schoolDayWake: TimeOfDay
    public var freeDayWake: TimeOfDay
    public var windDownMinutes: Int
    public var assumeRoutines: Bool?
    public var planSleep: Bool?
    public var dailyWorkTarget: Int?
    public var schoolLeaveWindow: SchoolLeaveWindow?
    @SortedSet public var schoolDays: Set<Int>
    public var autoWake: Bool
    public var nudges: NudgeSettings
    public var colors: [String: String]
    /// v1.3 E: what each kind of prompt does (`.wake` set to Alarm is the morning alarm; it also needs the permission).
    public var prompts: PromptSettings
    /// v2.1 §11.4: school terms, typed in once: each is a season.
    public var terms: [Term]?
    /// v2.1 §11.3: the group sees your sleep streak (off unless you turn it on).
    public var shareSleep: Bool?

    public init(sleepNeedMinutes: Int = 540, sleepFloorMinutes: Int = 420,
                schoolDayWake: TimeOfDay = TimeOfDay(6, 45), freeDayWake: TimeOfDay = TimeOfDay(8, 30),
                windDownMinutes: Int = 30,
                schoolDays: Set<Int> = [2, 3, 4, 5, 6], autoWake: Bool = true,
                nudges: NudgeSettings = NudgeSettings(), colors: [String: String] = [:],
                prompts: PromptSettings = PromptSettings()) {
        self.prompts = prompts
        self.sleepNeedMinutes = sleepNeedMinutes
        self.sleepFloorMinutes = sleepFloorMinutes
        self.schoolDayWake = schoolDayWake
        self.freeDayWake = freeDayWake
        self.windDownMinutes = windDownMinutes
        self.schoolDays = schoolDays
        self.autoWake = autoWake
        self.nudges = nudges
        self.colors = colors
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        sleepNeedMinutes = c.lenient(.sleepNeedMinutes, d.sleepNeedMinutes)
        sleepFloorMinutes = c.lenient(.sleepFloorMinutes, d.sleepFloorMinutes)
        schoolDayWake = c.lenient(.schoolDayWake, d.schoolDayWake)
        freeDayWake = c.lenient(.freeDayWake, d.freeDayWake)
        windDownMinutes = c.lenient(.windDownMinutes, d.windDownMinutes)
        assumeRoutines = c.lenient(.assumeRoutines, d.assumeRoutines)
        planSleep = c.lenient(.planSleep, d.planSleep)
        dailyWorkTarget = c.lenient(.dailyWorkTarget, d.dailyWorkTarget)
        schoolLeaveWindow = c.lenient(.schoolLeaveWindow, d.schoolLeaveWindow)
        schoolDays = c.lenient(.schoolDays, d.schoolDays)
        autoWake = c.lenient(.autoWake, d.autoWake)
        nudges = c.lenient(.nudges, d.nudges)
        colors = c.lenient(.colors, d.colors)
        prompts = c.lenient(.prompts, d.prompts)
        terms = c.lenient(.terms, d.terms)
        shareSleep = c.lenient(.shareSleep, d.shareSleep)
    }

    enum CodingKeys: String, CodingKey {
        case sleepNeedMinutes, sleepFloorMinutes, schoolDayWake, freeDayWake, windDownMinutes
        case schoolDays, autoWake, nudges, colors, prompts, assumeRoutines, schoolLeaveWindow
        case planSleep, dailyWorkTarget, terms, shareSleep
    }
}

public struct HealthDay: Codable, Hashable, Sendable {
    public var day: Date
    public var steps: Int?
    public var sleepMinutes: Int?
    public var bedtime: Date?
    public var wake: Date?
    public var daylightMinutes: Int?
    public var restingHeartRate: Double?
    public var sleepSource: SleepSource?
    /// Apple's exercise minutes (rings), and the minutes of logged workouts. v1.1 H3.
    public var exerciseMinutes: Int?
    public var workoutMinutes: Int?
    /// v1.2 A5: which source the night came from ("Apple Watch", "iPhone (in bed, no stages)").
    public var sleepDevice: String?
    /// v1.2 A5: daytime sleep (each ≥20 minutes), apart from the night.
    public var naps: [DateInterval]?

    public init(day: Date, steps: Int? = nil, sleepMinutes: Int? = nil, bedtime: Date? = nil,
                wake: Date? = nil, daylightMinutes: Int? = nil, restingHeartRate: Double? = nil, sleepSource: SleepSource? = nil,
                exerciseMinutes: Int? = nil, workoutMinutes: Int? = nil, sleepDevice: String? = nil, naps: [DateInterval]? = nil) {
        self.sleepDevice = sleepDevice
        self.naps = naps
        self.exerciseMinutes = exerciseMinutes
        self.workoutMinutes = workoutMinutes
        self.sleepSource = sleepSource
        self.day = day
        self.steps = steps
        self.sleepMinutes = sleepMinutes
        self.bedtime = bedtime
        self.wake = wake
        self.daylightMinutes = daylightMinutes
        self.restingHeartRate = restingHeartRate
    }
}

public struct MoodEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var at: Date
    public var mood: Int
    public var energy: Int?
    public var note: String?

    public init(id: UUID = UUID(), at: Date = Date(), mood: Int, energy: Int? = nil, note: String? = nil) {
        self.id = id
        self.at = at
        self.mood = max(1, min(5, mood))
        self.energy = energy.map { max(1, min(5, $0)) }
        self.note = note
    }
}

public struct AppUsage: Codable, Hashable, Sendable {
    public var name: String
    public var minutes: Int
    public var distracting: Bool
    /// From a Screen Time screenshot's per-app Pickups / Notifications, when shown.
    public var pickups: Int?
    public var notifications: Int?
    public init(name: String, minutes: Int, distracting: Bool, pickups: Int? = nil, notifications: Int? = nil) {
        self.name = name
        self.minutes = minutes
        self.distracting = distracting
        self.pickups = pickups
        self.notifications = notifications
    }
}

public struct ScreenDay: Codable, Hashable, Sendable {
    public var day: Date
    public var distractingMinutes: Int
    public var unlockRequests: Int
    public var totalMinutes: Int?
    public var apps: [AppUsage]?
    public var source: String?
    public var partial: Bool?
    /// From a Screen Time screenshot (a day view; a week view's daily average goes to `screenAverages`).
    public var pickups: Int?
    /// Minutes after midnight of the first pickup shown ("First Pickup 6:42 AM" = 402).
    public var firstPickup: Int?
    public var notifications: Int?

    public init(day: Date, distractingMinutes: Int, unlockRequests: Int = 0, totalMinutes: Int? = nil,
                apps: [AppUsage]? = nil, source: String? = nil, partial: Bool? = nil,
                pickups: Int? = nil, firstPickup: Int? = nil, notifications: Int? = nil) {
        self.partial = partial
        self.pickups = pickups
        self.firstPickup = firstPickup
        self.notifications = notifications
        self.day = day
        self.distractingMinutes = distractingMinutes
        self.unlockRequests = unlockRequests
        self.totalMinutes = totalMinutes
        self.apps = apps
        self.source = source
    }
}

public enum BlockKind: String, Codable, Sendable {
    case work, review, breakTime, free, gap, commitment, event, meal, routine, windDown, sleep
}

public struct PlannedBlock: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: BlockKind
    public var start: Date
    public var end: Date
    public var title: String
    public var itemId: UUID?
    public var hint: String?
    public var borrowsSleep: Bool
    public var usesFreeTime: Bool
    public var color: String?
    public var sourceId: String?

    public init(id: UUID = UUID(), kind: BlockKind, start: Date, end: Date, title: String,
                itemId: UUID? = nil, hint: String? = nil, borrowsSleep: Bool = false, usesFreeTime: Bool = false,
                color: String? = nil, sourceId: String? = nil) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.title = title
        self.itemId = itemId
        self.hint = hint
        self.borrowsSleep = borrowsSleep
        self.usesFreeTime = usesFreeTime
        self.color = color
        self.sourceId = sourceId
    }

    public var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    public var isStudy: Bool { kind == .work || kind == .review }
}

public enum WarningLevel: String, Codable, Sendable { case info, caution, critical }

public struct PlanWarning: Codable, Hashable, Sendable {
    public var level: WarningLevel
    public var message: String
    public var itemId: UUID?
    /// v1.5 C5: minutes of the task (in your terms) that don't fit before it's due.
    public var shortfall: Int?

    public init(level: WarningLevel, message: String, itemId: UUID? = nil, shortfall: Int? = nil) {
        self.level = level
        self.message = message
        self.itemId = itemId
        self.shortfall = shortfall
    }

    /// What Dismiss remembers: a task's shortfall once (its minutes change with every replan), anything else by its words.
    public var dismissKey: String { shortfall != nil ? "shortfall:\(itemId?.uuidString ?? message)" : message }
}

/// v2.0 §5.4: one thing on a day's queue: a task or step and how long to put into it. No clock time.
public struct QueueItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var itemId: UUID
    public var title: String
    public var minutes: Int
    public var isReview: Bool
    public var hint: String?

    public init(id: UUID, itemId: UUID, title: String, minutes: Int, isReview: Bool = false, hint: String? = nil) {
        self.id = id
        self.itemId = itemId
        self.title = title
        self.minutes = minutes
        self.isReview = isReview
        self.hint = hint
    }
}

/// v2.0 §5.4: what a day asks for: a number of minutes of required work and the order to take it in.
public struct DayBudget: Codable, Hashable, Sendable {
    public var day: Date
    /// Required work leveled into the day. Today's is as the day began, so it doesn't move as you work.
    public var share: Int
    /// Today: required work already done.
    public var done: Int
    /// What the day can take.
    public var cap: Int
    public var queue: [QueueItem]
    /// The share by task (today's: as the day began). What the day is judged against, in minutes.
    public var asks: [UUID: Int]
    /// Today: required minutes moved to later days because the day took free time it had (§13 Q5). Not stored: the
    /// next replan works it out again.
    public var moved = 0

    enum CodingKeys: String, CodingKey { case day, share, done, cap, queue, asks }

    public init(day: Date, share: Int, done: Int = 0, cap: Int, queue: [QueueItem], asks: [UUID: Int] = [:], moved: Int = 0) {
        self.day = day
        self.share = share
        self.done = done
        self.cap = cap
        self.queue = queue
        self.asks = asks
        self.moved = moved
    }

    /// The budget: always the share less what's done.
    public var left: Int { max(0, share - done) }
    public var isMet: Bool { left == 0 }
    /// Asked for more than a normal day (unmet work spread onto it).
    public var isStretched: Bool { share > cap }
}

public struct Plan: Codable, Hashable, Sendable {
    public var generatedAt: Date
    /// Fixed things at their times, and the queue poured into the free time as a forecast.
    public var blocks: [PlannedBlock]
    public var warnings: [PlanWarning]
    public var shortfalls: [UUID: Int]
    public var sleepTradeoffMinutes: Int
    public var loadFactor: Double
    public var wakePlans: [WakePlan]
    /// Days a situation muted reminders on (v1.1 A.2). Nil in plans made before situations.
    public var mutes: [NudgeMute]?
    /// v2.0: each day's budget and queue, today first. Nil in plans made before 2.0.
    public var days: [DayBudget]?
    /// v2.0: open work (no deadline), in the order to offer it: "When you're ahead".
    public var open: [QueueItem]?

    public init(generatedAt: Date, blocks: [PlannedBlock], warnings: [PlanWarning],
                shortfalls: [UUID: Int], sleepTradeoffMinutes: Int, loadFactor: Double, wakePlans: [WakePlan] = [],
                mutes: [NudgeMute]? = nil, days: [DayBudget]? = nil, open: [QueueItem]? = nil) {
        self.days = days
        self.open = open
        self.mutes = mutes
        self.generatedAt = generatedAt
        self.blocks = blocks
        self.warnings = warnings
        self.shortfalls = shortfalls
        self.sleepTradeoffMinutes = sleepTradeoffMinutes
        self.loadFactor = loadFactor
        self.wakePlans = wakePlans
    }

    public static let empty = Plan(generatedAt: .distantPast, blocks: [], warnings: [], shortfalls: [:],
                                   sleepTradeoffMinutes: 0, loadFactor: 1)

    /// Whether a situation muted this kind of reminder on that day.
    public func isMuted(_ kind: NudgeKind, at d: Date, calendar: Calendar) -> Bool {
        (mutes ?? []).contains { calendar.isDate($0.day, inSameDayAs: d) && ($0.kind == nil || $0.kind == kind) }
    }

    public func blocks(on day: Date, calendar: Calendar) -> [PlannedBlock] {
        blocks.filter { calendar.isDate($0.start, inSameDayAs: day) }
    }

    public func budget(on day: Date, calendar: Calendar) -> DayBudget? {
        (days ?? []).first { calendar.isDate($0.day, inSameDayAs: day) }
    }

    /// Required work is in good shape: today's budget met, nothing short of its deadline, no day over its cap.
    public func isAhead(on day: Date, calendar: Calendar) -> Bool {
        (budget(on: day, calendar: calendar)?.isMet ?? true) && shortfalls.values.allSatisfy { $0 <= 0 }
            && !(days ?? []).contains { $0.isStretched }
    }

    public func current(at now: Date) -> PlannedBlock? {
        blocks.first { $0.start <= now && now < $0.end && $0.kind != .sleep }
    }

    public func next(after now: Date) -> PlannedBlock? {
        blocks.first { $0.start > now && $0.kind != .sleep }
    }
}

public enum OutcomeStatus: String, Codable, Sendable { case done, partial, skipped }

/// How a planned session went, judged from the log once its day is over (`AdherenceLearner`): what `LearnedModel`
/// learns adherence, good hours and focus length from. Not stored.
public struct SessionResult: Hashable, Sendable {
    public var itemId: UUID?
    public var kind: TaskKind?
    public var plannedStart: Date
    public var plannedMinutes: Int
    public var actualMinutes: Int
    public var status: OutcomeStatus
    /// How much of it happened at the planned hour (0–1); nil = same as `score`. What the hour learns from.
    public var onTimeScore: Double?

    public init(itemId: UUID?, kind: TaskKind?, plannedStart: Date, plannedMinutes: Int, actualMinutes: Int, status: OutcomeStatus) {
        self.itemId = itemId
        self.kind = kind
        self.plannedStart = plannedStart
        self.plannedMinutes = plannedMinutes
        self.actualMinutes = actualMinutes
        self.status = status
    }

    public var score: Double {
        switch status {
        case .done: return 1
        case .partial: return 0.5
        case .skipped: return 0
        }
    }
}
