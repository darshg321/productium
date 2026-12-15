import Foundation

public struct SavedPlace: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var radius: Double = 120

    public init(id: String, name: String, latitude: Double, longitude: Double, radius: Double = 120) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
    }
}

public struct Integrations: Codable, Hashable, Sendable {
    public var health = false
    public var calendarImport = false
    public var calendarExport = false
    public var location = false
    public var alarms = false
    public var notifications = false
    public var motion = false
    public var healthNeedsRequest = false
    /// v1.2 M9: open tasks mirrored into a "Productium" list in Reminders.
    public var reminders = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        health = c.lenient(.health, false); calendarImport = c.lenient(.calendarImport, false); calendarExport = c.lenient(.calendarExport, false)
        location = c.lenient(.location, false); alarms = c.lenient(.alarms, false)
        notifications = c.lenient(.notifications, false); motion = c.lenient(.motion, false)
        healthNeedsRequest = c.lenient(.healthNeedsRequest, false)
        reminders = c.lenient(.reminders, false)
    }
}

/// What's typed in the Inbox but not sent yet. Images live as files under drafts/ in the container.
public struct Draft: Codable, Hashable, Sendable {
    public var text: String
    public var imageFiles: [String]

    public init(text: String = "", imageFiles: [String] = []) {
        self.text = text
        self.imageFiles = imageFiles
    }

    public var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && imageFiles.isEmpty }
}

public struct Feedback: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var at: Date
    public var text: String
    public var appVersion: String?

    public init(id: UUID = UUID(), at: Date, text: String, appVersion: String? = nil) {
        self.id = id
        self.at = at
        self.text = text
        self.appVersion = appVersion
    }
}

public struct AppState: Codable, Sendable {
    /// 8 = v1.6, the first of the new line (`Migrations`); older stored data is refused with `BeforeBaseline`.
    public static let schema = 24
    public var schema = AppState.schema
    public var onboarded = false
    /// v1.2 Part 0: everything timed (classes, events, sessions, sleep, the log, the plan's blocks).
    public var entries: [Entry] = []
    /// v1.2 Part 0: standing instructions in the AI's words.
    public var rules: [Rule] = []
    /// v1.2 Part C.
    public var categories = CategoryTree()
    /// v1.2: what each day's plan asked for, per task, kept as the plan changes during the day (`Accountability`).
    public var dayPlans: [DayKey: [UUID: Int]] = [:]
    /// v1.2 C5: the taxonomy pass's runs (each can be reverted).
    public var taxonomy = TaxonomyLog()
    /// v1.2 P2: the patterns the last insight pass chose (shown in Review → Today and the Weekly Note).
    public var patterns: [Pattern] = []
    /// v1.2 Part N: what the phone noticed, asked and learned.
    public var inference = InferenceState()
    /// v1.2 Part H: how every task ended (kept after the task is deleted).
    public var taskHistory = TaskHistory()
    /// v1.2 Part I: your goals and the AI's (the built-in tracking goal is `Goal.trackingGaps`, not stored).
    public var goals: [Goal] = []
    /// v1.2 D4 / A7: what the tracking prompts asked and when you answered.
    public var prompts = PromptLog()
    /// v1.2 D2: start buttons.
    public var quickStarts = QuickStarts()
    /// v1.2 A9: replies saved before they're sent; removed once applied.
    public var outbox = Outbox()
    /// v1.2 C2: learned title → category rules and your corrections.
    public var categoryRules = CategoryRules()
    /// v1.2 Part T: the development log, in every backup.
    public var telemetry = Telemetry()
    /// Groups you compare day scores with (Review → Leaderboard).
    public var leaderboard = LeaderboardState()
    public var prefs = Preferences()
    public var items: [WorkItem] = []
    public var taskApprovalReceipts: [String: TaskApprovalReceipt] = [:]
    public var planHistory: [String: [PlannedBlock]] = [:]
    /// Planned bedtime per night, keyed by the morning (for "in bed on time").
    public var plannedBedtimes: [String: Date] = [:]
    public var progress: [ProgressEntry] = []
    public var moods: [MoodEntry] = []
    public var health: [HealthDay] = []
    /// v1.2 A6: what the last Health reads did (errors, sample counts, the night's source).
    public var healthReads = HealthReadLog()
    public var motion: [MotionSpan] = []
    public var screen: [ScreenDay] = []
    public var screenAverages: [ScreenDay] = []
    public var scrollingApps: [String: Bool] = [:]
    /// Named day sequences (A/B rotations) and labels ("exam-week", "no-school").
    public var dayRules = DayRuleBook()
    /// v1.2 J: changes waiting for your Approve / Decline (risky box ops, alarms the insight pass proposes).
    public var approvals: [Approval] = []
    public var learned = LearnedModel()
    public var beliefs = Beliefs()
    public var policy = BehaviourPolicy()
    public var plan: Plan = .empty
    public var places: [SavedPlace] = []
    public var visits: [PlaceVisit] = []
    /// v1.2 Part E: places that name themselves, and the location history (180 days).
    public var placeBook = PlaceBook()
    public var trace = LocationTrace()
    public var integrations = Integrations()
    /// v2.0 §5.8: what the weekly review found (at most three), each with its evidence and one change to apply.
    public var findings: [ReviewFinding] = []
    public var reviewAt: Date?
    public var conversation = Conversation(startedAt: Date())
    public var archive = ConversationArchive()
    public var draft = Draft()
    @SortedSet public var dismissed: Set<String> = []
    /// What the insight pass changed.
    public var changes = ChangeLog()
    /// When the insight pass last ran.
    public var insightAt: Date?
    public var appOpens: [Date] = []
    public var usage = UsageLedger()
    public var snoozed: [UUID: Date] = [:]
    /// v1.3 H1: the daily backup's folder and last write.
    public var backup = BackupState()
    /// Notes you wrote for whoever builds Productium (Settings → Backup & Restore); they travel in the export.
    public var feedback: [Feedback] = []
    /// v1.6 C1: a session on pause (nil: nothing paused).
    public var paused: PausedSession?
    /// v2.0: a running entry the app ended by itself, until you say when it really ended.
    public var runaway: RunawayStop?
    /// v2.0 §5.6: closed days, the streak's freezes, bonuses and each day's hours (what levels are made of).
    public var ledger = DayLedger()
    /// v2.1 §11.1: the daily reality checks, what autopilot had and what you said.
    public var checks: [RealityCheck] = []
    /// v2.1 §6.4: what you told the group you'd do.
    public var commitments: [GroupCommitment] = []

    public var dumpState: DumpState {
        get {
            var ds = DumpState(items: items, moods: moods, screen: screen, prefs: prefs, policy: policy,
                      progress: progress, beliefs: beliefs, scrollingApps: scrollingApps, screenAverages: screenAverages)
            ds.dayRules = dayRules
            ds.alarmsAllowed = integrations.alarms
            ds.quickStarts = quickStarts
            ds.quickStartUse = quickStarts.lastUse(entries)
            ds.categories = categories
            return ds
        }
        set {
            items = newValue.items
            moods = newValue.moods
            screen = newValue.screen
            prefs = newValue.prefs
            policy = newValue.policy
            progress = newValue.progress
            beliefs = newValue.beliefs
            scrollingApps = newValue.scrollingApps
            screenAverages = newValue.screenAverages
            dayRules = newValue.dayRules
            quickStarts = newValue.quickStarts
        }
    }

    public init() {}

    /// When you started using Productium: the first thing you told it, planned, typed or opened. Days before it have
    /// Health and Screen Time data (comparable) but no log, so nothing log-based (scores, work, tracked, categories)
    /// counts them.
    public var trackingSince: Date? {
        let told = entries.lazy.filter { $0.source == .you || $0.source == .plan }.map(\.createdAt).min()
        let archived = archive.conversations.lazy.flatMap(\.turns).map(\.at).min()
        let said = conversation.turns.lazy.map(\.at).min()
        return [told, archived, said, appOpens.min(), items.lazy.map(\.createdAt).min()].compactMap { $0 }.min()
    }

    // Lenient so a build that adds a field never wipes stored data; one bad element never empties an array.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppState()
        let report = decoder.userInfo[DecodeReport.key] as? DecodeReport
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { c.lenient(k, def) { report?.unreadKeys.append($0.stringValue) } }
        func list<T: Decodable>(_ k: CodingKeys, _ def: [T]) -> [T] { c.lossy(k, def) { report?.unreadKeys.append($0) } }
        let stored = v(.schema, 0)
        guard stored >= Migrations.oldest else { throw BeforeBaseline(schema: stored) }
        guard stored <= AppState.schema else { throw NewerSchema(schema: stored) }
        onboarded = v(.onboarded, d.onboarded)
        entries = list(.entries, d.entries)
        rules = list(.rules, d.rules)
        categories = v(.categories, d.categories)
        dayPlans = v(.dayPlans, d.dayPlans)
        telemetry = v(.telemetry, d.telemetry)
        leaderboard = v(.leaderboard, d.leaderboard)
        outbox = v(.outbox, d.outbox)
        prompts = v(.prompts, d.prompts)
        goals = list(.goals, d.goals)
        taskHistory = v(.taskHistory, d.taskHistory)
        inference = v(.inference, d.inference)
        taxonomy = v(.taxonomy, d.taxonomy)
        patterns = list(.patterns, d.patterns)
        quickStarts = v(.quickStarts, d.quickStarts)
        categoryRules = v(.categoryRules, d.categoryRules)
        prefs = v(.prefs, d.prefs)
        items = list(.items, d.items)
        taskApprovalReceipts = v(.taskApprovalReceipts, d.taskApprovalReceipts)
        planHistory = v(.planHistory, d.planHistory)
        plannedBedtimes = v(.plannedBedtimes, d.plannedBedtimes)
        progress = list(.progress, d.progress)
        moods = list(.moods, d.moods)
        health = list(.health, d.health)
        healthReads = v(.healthReads, d.healthReads)
        motion = list(.motion, d.motion)
        screen = list(.screen, d.screen)
        screenAverages = list(.screenAverages, d.screenAverages)
        scrollingApps = v(.scrollingApps, d.scrollingApps)
        dayRules = v(.dayRules, d.dayRules)
        approvals = list(.approvals, d.approvals)
        learned = v(.learned, d.learned)
        beliefs = v(.beliefs, d.beliefs)
        policy = v(.policy, d.policy)
        plan = v(.plan, d.plan)
        places = list(.places, d.places)
        visits = list(.visits, d.visits)
        placeBook = v(.placeBook, d.placeBook)
        trace = v(.trace, d.trace)
        integrations = v(.integrations, d.integrations)
        findings = list(.findings, d.findings)
        reviewAt = v(.reviewAt, d.reviewAt)
        conversation = v(.conversation, d.conversation)
        archive = v(.archive, d.archive)
        draft = v(.draft, d.draft)
        dismissed = v(.dismissed, d.dismissed)
        changes = v(.changes, d.changes)
        insightAt = v(.insightAt, d.insightAt)
        appOpens = list(.appOpens, d.appOpens)
        usage = v(.usage, d.usage)
        snoozed = v(.snoozed, d.snoozed)
        backup = v(.backup, d.backup)
        feedback = list(.feedback, d.feedback)
        paused = v(.paused, d.paused)
        runaway = v(.runaway, d.runaway)
        ledger = v(.ledger, d.ledger)
        checks = list(.checks, d.checks)
        commitments = list(.commitments, d.commitments)
        if stored < AppState.schema { Migrations.upgrade(&self, from: stored) }
    }

    /// v1.6 G3: what an export or backup carries: everything, with the development log cut to its last 7 days.
    public func forExport(now: Date) -> AppState {
        var s = self
        s.telemetry.events.removeAll { $0.at < Telemetry.exportCutoff(now) }
        return s
    }

    public mutating func prune(now: Date) {
        snoozed = snoozed.filter { $0.value > now.addingTimeInterval(-3600) }
        checks = Array(checks.suffix(RealityChecks.kept))
        motion.removeAll { $0.end < now.addingTimeInterval(-14 * 86400) }
        prompts.prune(now: now)
        trace.prune(now: now)
        inference.prune(now: now)
        approvals = Approvals.live(approvals, now: now)
        // The first open dates the start of tracking; the rest only matter for recent phone use (sleep estimates).
        let recent = now.addingTimeInterval(-21 * 86400)
        if let first = appOpens.min() { appOpens = [first] + appOpens.filter { $0 > recent && $0 != first } }
        let oldestPlan = DayKeys.key(now.addingTimeInterval(-90 * 86400), Calendar(identifier: .gregorian))
        dayPlans = dayPlans.filter { $0.key >= oldestPlan }
        // Per-day dismissals ("setup:<id>:<day>", "fit:<id>:snooze:<day>") are only checked on their day.
        let yesterday = DayKeys.key(now.addingTimeInterval(-86400), Calendar(identifier: .gregorian))
        dismissed = dismissed.filter { key in
            guard let day = key.split(separator: ":").last, day.count == 10, day.first == "2" else { return true }
            return String(day) >= yesterday
        }
    }

    public mutating func restore(full s: AppState, keepingDevice: Bool = true) {
        let device = integrations
        self = s
        guard keepingDevice else { return }
        integrations = device
        onboarded = true
    }
}
