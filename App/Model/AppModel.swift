import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var state: AppState
    var toast: String? {
        didSet { toastUndo = nil; toastAction = nil }
    }
    /// The toast's Undo (finishing a task can be taken back).
    var toastUndo: UUID?
    /// v1.8: any other Undo (an automatic log deleted from the Live Activity).
    @ObservationIgnored var toastAction: (() -> Void)?
    var pendingInvite: String?
    @ObservationIgnored var groupActivityTask: Task<Void, Never>?
    @ObservationIgnored var groupActivityPending = false
    @ObservationIgnored var groupActivitySentAt = Date.distantPast
    @ObservationIgnored var groupActivityEntries: [Entry] = []
    @ObservationIgnored var refreshingLeaderboards = false
    var leavingGroup: String?
    /// v1.8: today's task a group member picked for you, and each group's shared quest (by group id).
    var groupPicks: [String: GroupPick] = [:]
    var groupQuests: [String: GroupQuest] = [:]
    /// v1.8: tasks you said Not Now to on Today (cleared at midnight), and today's last material plan change.
    var skippedNext: (day: Date, ids: Set<UUID>) = (.distantPast, [])
    var planChanges: (at: Date, lines: [String])?
    /// Dev test runner: the card id a screen should scroll to (`scroll <card>`).
    var scrollTarget: String?
    static let setupVersion = 5
    var setupDone = LocalStore.defaults.integer(forKey: "setup.version")
    /// v1.8: setup only reopens when an update adds setup pages, not on every release.
    var needsSetup: Bool { setupDone < Self.setupVersion }

    func finishSetup() {
        setupDone = Self.setupVersion
        LocalStore.defaults.set(setupDone, forKey: "setup.version")
    }

    /// v1.6 F1: iOS said no to notifications (checked at launch and in front).
    var notificationsDenied = false
    /// v1.6 G10: why the last box message didn't go out (kept on its outbox item).
    var lastDumpError: String?
    var serverReset: Date? = LocalStore.defaults.object(forKey: "box.serverReset") as? Date
    /// v1.6 G2: a backup is being written (Back Up Now waits), and the size of the last one.
    var backingUp = false
    var backupProposal: ServerBackupProposal?
    var checkingBackupProposal = false
    var restoringBackupProposal = false
    var lastBackupBytes: Int?
    /// v1.6 C1: a resumed session's countdown end (the time left when it was paused).
    var resumedEnds: Date?
    /// Today's "Fix It" for the Screen Time automation opens the Shortcuts guide.
    var showShortcutsGuide = false
    /// The box has the keyboard: Today holds its clock so typing never waits on the cards below.
    var boxFocused = false
    /// v1.3 E: prompts set to Alarm, from the last scheduling pass.
    @ObservationIgnored var promptAlarms: [PlannedAlarm] = []
    var busy: Set<String> = []
    /// v1.8: where the last Box message is: saved, being read, waiting on a choice, done or failed.
    enum BoxPhase: Equatable { case saved, working, needsChoice, done(String), failed(String) }
    var boxPhase: BoxPhase?
    @ObservationIgnored var providerMs: Int?
    /// Claude working in the background ("Sorting categories"), shown on Today and the Live Activity.
    var aiWorking: String? {
        didSet { if aiWorking != oldValue { syncNowActivity() } }
    }
    var serverOnline: Bool?
    var serverUsage: ServerUsage?
    /// Where Claude runs (Settings → AI Usage); kept in standard defaults by `ClaudeClient`.
    var aiProvider: AIProvider = ClaudeClient.shared.provider {
        didSet { ClaudeClient.shared.provider = aiProvider }
    }
    var subscription: SubscriptionStatus?
    private(set) var callLogRevision = 0
    @ObservationIgnored private var lastBoxCall: (id: UUID, at: Date, ok: Bool)?
    var aboutMe: AboutMe {
        didSet { AboutMeStore.save(aboutMe) }
    }
    var deepLink: String?
    var questionReplyID: String?
    let cal = Calendar.current
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh: Date = .distantPast
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var memoInputs: MemoInputs?
    @ObservationIgnored private var memoRevision = 0
    @ObservationIgnored var memos: [String: (key: MemoKey, value: Any)] = [:]
    var ringResults: [DayKey: (key: MemoKey, value: DayRings)] = [:]
    @ObservationIgnored var ringRequests: [DayKey: MemoKey] = [:]
    @ObservationIgnored private var lastHealthRead = Date.distantPast
    @ObservationIgnored private var lastMotionRead = Date.distantPast
    @ObservationIgnored private var lastCalendarRead = Date.distantPast
    @ObservationIgnored var inferenceSteps: (at: Date, values: [StepBucket]) = (.distantPast, [])
    @ObservationIgnored var inferenceWorkouts: (at: Date, values: [WorkoutSample]) = (.distantPast, [])
    @ObservationIgnored private var lastPlanInput: Int?
    /// What `applyPlanEffects` last handed to iOS (0: cleared because notifications are off).
    @ObservationIgnored private var lastScheduled: Int?
    @ObservationIgnored private var estimateForecastTask: Task<Void, Never>?
    var whiteboardPending: [WhiteboardRequest] = []
    var whiteboardBoard: String?
    var whiteboardSyncing = false
    var whiteboardError = false
    @ObservationIgnored var perfLogged: [String: Date] = [:]

    init() {
        state = Persistence.load()
        aboutMe = AboutMeStore.load()
        if let e = Persistence.loadError {
            state.telemetry.record(.storage, "decode_failed", level: .error, ["error": e])
            Persistence.loadError = nil
        }
        if Persistence.setAside {
            LocalStore.defaults.removeObject(forKey: LocalStore.Key.runActive)
            state.telemetry.record(.storage, "set_aside", ["file": "state-pre-1.6.json"])
        }
    }

    /// One line in the development log (Part T). Call at decisions and boundaries, not in loops.
    func log(_ area: TelemetryEvent.Area, _ name: String, level: TelemetryEvent.Level = .info, _ detail: [String: String] = [:]) {
        state.telemetry.record(area, name, level: level, at: Date(), detail)
    }

    // The Inbox draft survives tab changes, backgrounding and relaunch: text in state, images as files.
    static var draftsURL: URL { LocalStore.containerURL.appendingPathComponent("drafts", isDirectory: true) }
    @ObservationIgnored private var draftImageCache: [String: (UIImage, AIImage)] = [:]

    var draftText: String {
        get { state.draft.text }
        set { state.draft.text = newValue; save() }
    }

    struct DraftImage: Identifiable {
        let file: String
        let image: UIImage
        let ai: AIImage
        var id: String { file }
    }

    var draftImages: [DraftImage] {
        state.draft.imageFiles.compactMap { file in
            if let c = draftImageCache[file] { return DraftImage(file: file, image: c.0, ai: c.1) }
            guard let data = try? Data(contentsOf: Self.draftsURL.appendingPathComponent(file)), let img = UIImage(data: data) else { return nil }
            let ai = AIImage(mediaType: "image/jpeg", base64: data.base64EncodedString())
            draftImageCache[file] = (img, ai)
            return DraftImage(file: file, image: img, ai: ai)
        }
    }

    func addDraftImages(_ jpegs: [Data]) {
        try? FileManager.default.createDirectory(at: Self.draftsURL, withIntermediateDirectories: true)
        for data in jpegs {
            let file = UUID().uuidString + ".jpg"
            guard (try? data.write(to: Self.draftsURL.appendingPathComponent(file), options: .atomic)) != nil else { continue }
            state.draft.imageFiles.append(file)
        }
        saveNow()
    }

    func removeDraftImage(_ file: String) {
        state.draft.imageFiles.removeAll { $0 == file }
        draftImageCache[file] = nil
        try? FileManager.default.removeItem(at: Self.draftsURL.appendingPathComponent(file))
        save()
    }

    /// Only after a successful send.
    func clearDraft() {
        for f in state.draft.imageFiles { try? FileManager.default.removeItem(at: Self.draftsURL.appendingPathComponent(f)) }
        draftImageCache = [:]
        state.draft = Draft()
        save()
    }

    /// Writes now (backgrounding, an export): a pending debounced save of an older snapshot is cancelled first.
    @discardableResult
    func saveNow(replacingTelemetry: Bool = false) -> String? {
        saveTask?.cancel()
        saveTask = nil
        return Persistence.save(state, replacingTelemetry: replacingTelemetry)
    }

    func save() {
        if !state.leaderboard.groups.isEmpty, groupActivityEntries != state.entries {
            groupActivityEntries = state.entries
            queueGroupActivity()
        }
        saveTask?.cancel()
        let snapshot = state, now = Date()
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            if let e = Persistence.save(snapshot, now: now, cancellable: true) {
                if Persistence.blocked { return }
                await MainActor.run { AppModel.shared.log(.storage, "save_failed", level: .error, ["error": e]) }
            } else if !Task.isCancelled {
                await MainActor.run { [weak self] in
                    guard !Task.isCancelled, let self else { return }
                    let cutoff = Telemetry.memoryCutoff(now)
                    if self.state.telemetry.events.contains(where: { $0.at < cutoff }) {
                        self.state.telemetry.events.removeAll { $0.at < cutoff }
                    }
                }
            }
        }
    }

    func launch() {
        ClaudeClient.shared.onUsage = { [weak self] feature, model, tokens, callId in
            self?.recordUsage(feature, model: model, tokens: tokens, callId: callId)
        }
        ClaudeClient.shared.onCall = { [weak self] call in self?.logCall(call) }
        ClaudeClient.shared.overBudget = { [weak self] in (self?.dollarsToday ?? 0) >= HackClubAI.dailyDollars }
        NotificationService.register()
        LocationService.shared.onTransition = { [weak self] place, entered in
            Task { @MainActor in self?.handleGeofence(place, entered: entered) }
        }
        observeSleepIfOn()
        // A6: Health can't be read while the phone is locked; read again the moment it unlocks.
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.reloadIfBlocked()
                // A locked read comes back empty: read again on unlock, unless a refresh ran in the last 30 minutes.
                guard UIApplication.shared.applicationState == .active || Date().timeIntervalSince(self.lastRefresh) > 30 * 60 else { return }
                self.log(.health, "unlocked")
                await self.refresh(full: false)
            }
        }
        LocationService.shared.onVisit = { [weak self] visit in
            Task { @MainActor in self?.noteVisit(visit) }
        }
        LocationService.shared.onPoint = { [weak self] point in
            Task { @MainActor in if self?.state.trace.add(point) == true { self?.save() } }
        }
        if state.integrations.location {
            LocationService.shared.monitor(state.places)
            LocationService.shared.visitsWanted = true
            LocationService.shared.monitorVisits(true)
        }
        noteUncleanExit()
        // Before 1.9 every scrolling pause wrote a per-day counter nothing read.
        for k in LocalStore.defaults.dictionaryRepresentation().keys where k.hasPrefix("friction.pauses.") {
            LocalStore.defaults.removeObject(forKey: k)
        }
        if state.onboarded { Task { await checkPermissions() } }
        log(.lifecycle, "launch", ["onboarded": "\(state.onboarded)", "entries": "\(state.entries.count)"])
        Task { await UpdateChecker.shared.checkIfDue() }
        if state.onboarded {
            Task { await backupIfDue() }
            Task { await refresh() }
        }
    }

    /// Health's sleep observer, once Health is on (at launch, or when it's turned on later).
    func observeSleepIfOn() {
        guard state.integrations.health else { return }
        HealthService.shared.observeSleep { [weak self] in Task { @MainActor in await self?.refresh(full: false) } }
    }

    /// A launch before first unlock couldn't read state.json (saves were refused); adopt it once it can be read.
    func reloadIfBlocked() {
        guard let s = Persistence.reloadIfBlocked() else { return }
        state = s
        log(.storage, "reloaded", Persistence.loadError.map { ["error": $0] } ?? [:])
        Persistence.loadError = nil
        replan()
    }

    func foreground() {
        reloadIfBlocked()
        LocalStore.defaults.set(true, forKey: LocalStore.Key.runActive)
        let pausing = Date().timeIntervalSince(Friction.pausedAt) < 20
            || (LocalStore.defaults.string(forKey: LocalStore.Key.pendingDeepLink)?.hasSuffix("gap") ?? false)
        if !pausing { Friction.ended(by: .productium) }
        rebuildAppEntries()
        state.appOpens.append(Date())
        log(.lifecycle, "foreground")
        showPendingReward()
        syncNowActivity()
        foregroundFix()
        Task { await backupIfDue() }
        Task { await checkBackupProposal() }
        Task { await checkNotificationsDenied() }
        if let link = LocalStore.defaults.string(forKey: LocalStore.Key.pendingDeepLink) {
            deepLink = link
            LocalStore.defaults.removeObject(forKey: LocalStore.Key.pendingDeepLink)
        }
        if Date().timeIntervalSince(lastRefresh) > 5 * 60 {
            Task { await refresh() }
        } else if refreshing == nil {
            replan()
            if !state.outbox.items.isEmpty { Task { await flushOutbox() } }
        }
    }

    /// One refresh at a time, at most every 15 s (`force`: pull-to-refresh, the test runner): foregrounding, unlocking
    /// and Health's observer used to run it 3–4 times in the same second.
    func refresh(full: Bool = true, force: Bool = false) async {
        if let running = refreshing { await running.value; return }
        guard force || Date().timeIntervalSince(lastRefresh) > 15 else { return }
        lastRefresh = Date()
        let task = Task { await runRefresh(full: full, force: force) }
        refreshing = task
        await task.value
        refreshing = nil
    }

    /// Pull-to-refresh: waits for the phone's own data (sensors, the log, the plan), not the network. The backup,
    /// outbox and Claude passes carry on after the spinner stops.
    func pullToRefresh() async {
        guard refreshing == nil else { replan(); return }
        lastRefresh = Date()
        let local = Task { await runLocalRefresh(force: true) }
        let task = Task { await local.value; await runSlowRefresh(full: false) }
        refreshing = task
        Task { await task.value; if refreshing == task { refreshing = nil } }
        await local.value
    }

    /// A3: the last run didn't reach the background (a crash or a freeze kill): log it with what led up to it.
    private func noteUncleanExit() {
        let d = LocalStore.defaults
        guard d.bool(forKey: LocalStore.Key.runActive) else { return }
        let last = state.telemetry.events.suffix(20).map { e in
            let detail = e.detail.keys.sorted().map { k in "\(k)=\(e.detail[k]?.prefix(80) ?? "")" }.joined(separator: " ")
            return "\(e.at.formatted(.iso8601)) \(e.area.rawValue).\(e.name) \(detail)"
        }
        log(.lifecycle, "unclean_exit", level: .error, ["last": last.joined(separator: "\n")])
        d.set(false, forKey: LocalStore.Key.runActive)
    }

    /// Main-thread time of a Today computation, logged when slow (at most once per name per 10 minutes).
    private func threadCPUTime() -> Int {
        var t = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return t.tv_sec * 1000 + t.tv_nsec / 1_000_000
    }

    func notePerf(_ name: String, since started: Int) {
        let ms = threadCPUTime() - started
        guard ms >= 100, Date().timeIntervalSince(perfLogged[name] ?? .distantPast) > 600 else { return }
        perfLogged[name] = Date()
        let detail = ["what": name, "ms": "\(ms)", "entries": "\(state.entries.count)",
                      "foreground": "\(UIApplication.shared.applicationState == .active)"]
        Task { @MainActor in self.log(.lifecycle, "perf", level: .warn, detail) }
    }

    private func runRefresh(full: Bool, force: Bool) async {
        await runLocalRefresh(force: force)
        await runSlowRefresh(full: full)
    }

    private func runLocalRefresh(force: Bool) async {
        let now = Date()
        if UIApplication.shared.isProtectedDataAvailable && (force || now.timeIntervalSince(lastHealthRead) >= 900) {
            if state.integrations.health { lastHealthRead = now }
            await syncHealth()
        }
        if force || now.timeIntervalSince(lastMotionRead) >= 900 {
            if state.integrations.motion { lastMotionRead = now }
            await syncMotion()
        }
        estimateSleep()
        if force || now.timeIntervalSince(lastCalendarRead) >= 900 {
            if state.integrations.calendarImport { lastCalendarRead = now }
            syncCalendar()
        }
        var tree = state.categories, buttons = state.quickStarts
        var es = state.entries, items = state.items
        let refiled = tree.refileStudy(entries: &es, items: &items)
        if refiled > 0 {
            state.categories = tree
            state.entries = es
            state.items = items
            log(.log, "study_refiled", ["count": "\(refiled)"])
        }
        if buttons.hideFinishedTaskButtons(items: state.items) > 0 { state.quickStarts = buttons; log(.log, "task_buttons_hidden") }
        if !buttons.seedSubjects(tree: &tree, at: Date()).isEmpty {
            state.categories = tree
            state.quickStarts = buttons
            log(.log, "subject_buttons")
        }
        syncScreen()
        await refreshLog(forceSensors: force)
        learnCapacities()
        learnAdherence()
        // v1.8: the weekly scrolling taper only runs for a scrolling limit you set; it's never on by default.
        let scrollingGoal = state.goals.contains { g in
            guard g.active, g.origin == .you, g.direction == .atMost else { return false }
            if case .category(let c) = g.measure { return state.categories.isUnder(c, CategoryTree.unproductive) }
            if case .group(let group) = g.measure { return group == .unproductive }
            return false
        }
        if scrollingGoal, let note = state.taper.update(days: state.screen, now: Date(), calendar: cal) {
            toast = note
        }
        state.prune(now: Date())
        recordMissedBlocks()
        replan()
        await logDailyMetrics()
    }

    private func runSlowRefresh(full: Bool) async {
        await backupIfDue()
        if !state.outbox.items.isEmpty { await flushOutbox() }
        if full { await refreshRemote() } else { await taxonomyPass() }
    }

    /// The server half of a refresh (Claude passes, usage, leaderboards): slow, so pull-to-refresh doesn't wait for it.
    func refreshRemote() async {
        serverOnline = await ClaudeClient.shared.ping()
        await insightPass()
        await refinePass()
        await taxonomyPass()
        await refreshServerUsage()
        await refreshSubscription()
        await refreshLeaderboards()
    }

    /// The log as instants (starts and ends) over the last `days` days, for the estimators that work on instants.
    func recentCheckIns(days: Int = 21) -> [CheckIn] {
        let now = Date()
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now)) ?? now
        return CheckIns.derive(state.entries, tree: state.categories, in: DateInterval(start: start, end: now), now: now,
                               book: state.dayRules, calendar: cal)
    }

    /// How long getting ready and the trips to and from school take, read from the log (O4: not stored).
    var routines: [Routine] {
        Routine.fromLog(state.entries, tree: state.categories, now: Date(), book: state.dayRules, calendar: cal)
    }

    var itemsById: [UUID: WorkItem] { Dictionary(uniqueKeysWithValues: state.items.map { ($0.id, $0) }) }

    func replan() {
        let now = Date()
        let started = SuspendingClock.now
        var locked: [PlannedBlock] = []
        if var b = Sessions.block(for: running, in: state.plan, now: now) {
            b.end = max(b.end, now.addingTimeInterval(60))
            locked = [b]
        } else if let cur = state.plan.current(at: now), cur.isStudy, !Sessions.isWorked(cur, entries: state.entries, now: now) {
            locked = [cur]
        }
        let entries = state.entries.filter { $0.source != .plan }
        var hash = Hasher()
        hash.combine(Int(now.timeIntervalSince1970 / 900))
        hash.combine(entries)
        hash.combine(state.items)
        hash.combine(state.rules)
        hash.combine(state.prefs)
        hash.combine(state.categories)
        hash.combine(state.dayRules)
        hash.combine(state.learned)
        hash.combine(state.health)
        hash.combine(state.moods)
        hash.combine(state.policy)
        hash.combine(state.beliefs)
        hash.combine(state.taskHistory)
        hash.combine(locked.map(\.id))
        let key = hash.finalize()
        guard key != lastPlanInput else {
            LocationService.shared.tracking(running != nil)
            syncNowActivity()
            applyPlanEffects()
            save()
            return
        }
        lastPlanInput = key
        var input = plannerInput(now: now, locked: locked)
        let todayEnd = Days.dayInterval(now, cal).end
        let askedToday = state.dayPlans[DayKeys.key(now, cal)] ?? [:]
        input.pullForwardMinutes = state.items.filter { $0.isOpen && ($0.notBefore ?? now) >= todayEnd }
            .reduce(0) { $0 + (askedToday[$1.id] ?? 0) }
        input.previous = state.plan.blocks.filter { $0.isStudy && $0.start >= now }
        let previousPlan = state.plan
        PlanHistory.record(previous: state.plan, into: &state.planHistory, now: now, calendar: cal)
        PlanHistory.recordBedtimes(plan: state.plan, into: &state.plannedBedtimes, now: now, calendar: cal)
        let likely = Planner.plan(input)
        state.plan = Planner.merge(previous: state.plan, new: likely, now: now, calendar: cal)
        forecastEstimates(input, likely: likely, key: key)
        // O3: the plan's future blocks are `plan` entries; what each day asked for is kept at its first plan.
        let assumeRoutines = state.prefs.assumeRoutines != false
        let planSleep = state.prefs.planSleep ?? assumeRoutines
        if !assumeRoutines || !planSleep {
            state.entries.removeAll { e in
                guard e.source == .plan, (e.end ?? now) > now else { return false }
                if e.category == CategoryTree.sleep { return !planSleep }
                return !assumeRoutines && [CategoryTree.windDown, CategoryTree.gettingReady].contains(e.category)
            }
        }
        PlanEntries.replace(in: &state.entries, with: PlanEntries.from(state.plan, items: state.items, now: now, calendar: cal), now: now)
        // N / B2: phone use during planned Sleep becomes sensor entries, and Sleep starts after the last pickup.
        let uses = Friction.log.sessions.compactMap { s in s.endedAt.map { EntryBuilder.PhoneUse(start: s.openedAt, end: $0) } }
        let written = EntryBuilder.phoneAfterBedtime(uses, entries: &state.entries, now: now)
        if !written.isEmpty { log(.sensor, "phone_after_bedtime", ["entries": "\(written.count)"]) }
        let todayKey = DayKeys.key(now, cal)
        state.dayPlans[todayKey] = Accountability.asked(on: now, state: state, calendar: cal)
        let took = started.duration(to: .now)
        let changed = PlanChange.today(from: previousPlan, to: state.plan, items: state.items, now: now, calendar: cal)
        if !changed.isEmpty { planChanges = (now, changed) }
        log(.planner, "replan", [
            "ms": "\(Int(took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000))",
            "blocks": "\(state.plan.blocks.count)", "warnings": "\(state.plan.warnings.count)",
            "decisions": FitDecisions.make(plan: state.plan, items: state.items, now: now)
                .map { "\(Ref.task($0.id)) \($0.minutes)m b\($0.band)" }.joined(separator: ", "),
            "moved": "\(PlanChange.moved(from: previousPlan, to: state.plan, now: now))",
            "shortfalls": state.plan.shortfalls.map { "\(Ref.task($0.key)) \($0.value)m" }.sorted().joined(separator: ", "),
        ].filter { !$0.value.isEmpty })
        checkGoalMoments()
        LocationService.shared.tracking(running != nil)
        syncNowActivity()
        applyPlanEffects()
        save()
    }

    private func forecastEstimates(_ input: PlannerInput, likely: Plan, key: Int) {
        estimateForecastTask?.cancel()
        guard input.items.contains(where: { $0.isOpen && ($0.estimateBounds?.upper ?? 0) > $0.estimateMinutes }) else { return }
        let job = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil as Planner.EstimateForecast? }
            return Planner.forecastEstimates(input, likely: likely)
        }
        estimateForecastTask = Task { [weak self] in
            let result = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled, let self, self.lastPlanInput == key, let result else { return }
            self.log(.planner, "estimate_forecast", [
                "likelyMinutesShort": "\(result.likelyShortfalls.values.reduce(0, +))",
                "conservativeMinutesShort": "\(result.conservativeShortfalls.values.reduce(0, +))",
            ])
        }
    }

    /// A Today computation, kept until the log (or the minute) changes. Array equality is O(1) when unchanged.
    func memo<T>(_ name: String, now: Date, extra: String = "", _ make: () -> T) -> T {
        let key = memoKey(state, minute: Int(now.timeIntervalSince1970 / 60), extra: extra)
        if let m = memos[name], m.key == key, let v = m.value as? T { return v }
        let started = threadCPUTime()
        let v = make()
        notePerf(name, since: started)
        memos[name] = (key: key, value: v as Any)
        return v
    }

    func memoKey(_ state: AppState, minute: Int, extra: String = "") -> MemoKey {
        let inputs = MemoInputs(state)
        if memoInputs != inputs {
            memoInputs = inputs
            memoRevision &+= 1
        }
        return MemoKey(revision: memoRevision, minute: minute, extra: extra)
    }

    func releaseCaches() {
        log(.lifecycle, "memory_warning")
        memos.removeAll()
        memoInputs = nil
        ringResults.removeAll()
        draftImageCache.removeAll()
    }

    func plannerInput(now: Date, locked: [PlannedBlock] = []) -> PlannerInput {
        PlannerInput(now: now, calendar: cal, items: state.items,
                     preferences: state.prefs, learned: state.learned,
                     health: state.health, moods: state.moods, locked: locked, routines: routines,
                     horizonDays: 14, policy: state.policy, beliefs: state.beliefs,
                     dayRules: state.dayRules,
                     entries: state.entries, rules: state.rules, categories: state.categories)
            .with(habits: Habits.detect(state.entries, tree: state.categories, now: now, calendar: cal),
                  atRisk: Set(state.items.filter { $0.isOpen && state.taskHistory.atRisk($0) }.map(\.id)))
    }

    func applyPlanEffects() {
        let plan = state.plan
        let now = Date()
        let nudges = nudgeInput(now: now)
        if state.integrations.notifications {
            state.prompts.roll(now: now)
            let buttons = startButtons(now: now).top.map(\.title)
            var planned = NudgePlanner.plan(nudges)
            // D4: "What are you up to?" timed by the 30-minute goal; A7: the morning sleep check. v1.8: both only when set
            // to notify, and no repeating running-entry notification (the Live Activity and Today show it).
            var promptInput = TrackPromptInput(now: now, calendar: cal, entries: state.entries, plan: plan,
                                               book: state.dayRules, log: state.prompts, buttons: buttons)
            promptInput.homeArrivals = state.homeArrivals(in: Days.dayInterval(now, cal))
            let prompts = TrackPrompts.plan(promptInput)
            state.prompts.scheduled = prompts.map {
                PromptLog.Asked(at: $0.at, stretchStart: $0.window?.start ?? $0.at, past: $0.id == "track.past")
            }
            planned += prompts
            if let q = TrackPrompts.sleepQuestion(entries: state.entries, now: now, log: state.prompts, book: state.dayRules, calendar: cal) {
                planned.append(q)
            }
            planned += questionNudges(now: now)
            planned = state.prefs.prompts.filter(planned)
            // v1.6 C1: while a session is paused, nothing about it (or untracked time) is sent.
            if let p = state.paused {
                let blocks = Set(state.plan.blocks.filter { $0.itemId != nil && $0.itemId == p.taskId }.map(\.id))
                planned.removeAll { $0.kind == .untracked || ($0.blockId.map(blocks.contains) ?? false) }
            }
            // v1.6 C3: leaving shows on the Live Activity's card; as notifications only without it.
            if let until = RunningActivity.showingUntil {
                planned.removeAll { ($0.kind == .leaveSoon || $0.kind == .leaveNow) && $0.at < until }
            }
            // D2: at most 8 a day; alarms ring on their own and aren't counted.
            let ringing = Set(state.prefs.prompts.alarms(from: planned, alarmsAllowed: state.integrations.alarms).compactMap { $0.key.split(separator: ".", maxSplits: 1).last.map(String.init) })
            planned = NudgePlanner.quietWhileWorking(planned, running: running, tree: state.categories)
            let (kept, dropped) = NudgePlanner.capped(planned.filter { !ringing.contains($0.id) }, cap: NudgePlanner.dailyCap,
                                                     liveActivity: RunningActivity.showing, liveUntil: RunningActivity.showingUntil,
                                                     calendar: cal)
            planned = kept + planned.filter { ringing.contains($0.id) }
            promptAlarms = state.prefs.prompts.alarms(from: planned, alarmsAllowed: state.integrations.alarms)
            let quiet = NudgePlanner.isWorking(running, tree: state.categories)
            var h = Hasher()
            h.combine(buttons)
            h.combine(planned)
            h.combine(quiet)
            let key = h.finalize()
            // Most replans change nothing that's scheduled; only a different set is handed to iOS.
            if key != lastScheduled {
                lastScheduled = key
                NotificationService.register(buttons: buttons)
                log(.notification, "scheduled", ["count": "\(planned.count)", "prompts": "\(prompts.count)",
                                                 "dropped": dropped.map { "\($0.kind.rawValue) \($0.title) at \($0.at.hm)" }.joined(separator: " | "),
                                                 "next": planned.min { $0.at < $1.at }.map { "\($0.title) at \($0.at)" } ?? "none"]
                    .filter { !$0.value.isEmpty })
                NotificationService.schedule(planned, quietWhileWorking: quiet)
                NotificationService.scheduleHousekeeping()
            }
        } else if lastScheduled != 0 {
            lastScheduled = 0
            promptAlarms = []
            NotificationService.clearScheduled()
        }
        let n = state.prefs.nudges
        LocalStore.defaults.set(state.prefs.prompts.notifies(.scrollCheckIns) && state.integrations.notifications ? n.level.scrollCheckIns : [],
                                  forKey: LocalStore.Key.scrollCheckIns)
        syncAlarms(nudges)
        if state.integrations.calendarExport { CalendarService.shared.export(plan: plan) }
    }

    // MARK: Start buttons (D2)

    func startButtons(now: Date = Date()) -> QuickStarts.Ranked {
        memo("startButtons", now: now, extra: currentPlaceId?.uuidString ?? "") { rankButtons(now: now) }
    }

    private func rankButtons(now: Date) -> QuickStarts.Ranked {
        let covered = QuickStarts.covered(today: now, items: state.items, planned: state.entries.filter { $0.source == .plan }, calendar: cal)
        return state.quickStarts.ranked(entries: state.entries, now: now, place: currentPlaceId, covered: covered,
                                        book: state.dayRules, schoolDays: state.prefs.schoolDays, calendar: cal)
    }

    /// One tap: starts it with no AI call (the same path as "starting X" typed). B1: a long press can start it earlier.
    func start(_ b: QuickStart, at: Date? = nil) {
        let f = BoxFields(title: b.title, start: at.map { QuickParse.stamp(min($0, Date()), cal) }, category: b.category,
                          topics: b.topics.isEmpty ? nil : b.topics)
        applyUI([BoxOp(.entry, .start, f)], what: "button \(b.title)" + (at == nil ? "" : " earlier"), quiet: true)
        Haptics.start()
    }

    /// B2: "Started 10:05" on the running row, corrected.
    func moveRunningStart(to at: Date) {
        guard let r = running else { return }
        let f = BoxFields(start: QuickParse.stamp(min(at, Date()), cal))
        applyUI([BoxOp(.entry, .change, ref: EntryRef.entry(r.id, occurrence: nil), f)], what: "running start", quiet: true)
        Haptics.tap()
    }

    /// Starts something by name (a notification's start button, Siri, a Shortcut): the button's filing if there's one.
    func start(title: String, at: Date? = nil, source: String) {
        var f = BoxFields(title: title)
        if let b = state.quickStarts.button(for: title), !b.removed {
            f.title = b.title
            f.category = b.category
            f.topics = b.topics.isEmpty ? nil : b.topics
        } else if let task = QuickParse.task(named: title, in: state.items) {
            applyUI([BoxOp(.task, .start, ref: Ref.task(task.id))], what: "start \(task.title) (\(source))", quiet: true)
            return
        } else {
            f.category = state.categoryRules.category(for: title, tree: state.categories, scrollingApps: state.scrollingApps)
        }
        if let at { f.start = QuickParse.stamp(at, cal) }
        log(.intent, "start", ["title": title, "source": source])
        applyUI([BoxOp(.entry, .start, f)], what: "start \(title) (\(source))", quiet: true)
    }

    /// Stops the running entry (a notification's Done, Siri, a Shortcut, the Stop button).
    func stopRunning(source: String) {
        if running == nil, state.paused != nil { return clearPause() }
        guard let r = running else { return }
        resumedEnds = nil
        log(.intent, "stop", ["source": source])
        applyUI([BoxOp(.entry, .stop)], what: "stop (\(source))", quiet: true)
        stoppedTracking(r)
    }

    func stoppedTracking(_ r: Entry) {
        Haptics.stop()
        // I: a work session that just ended gets its moment (minutes, or a new focus-hour milestone).
        if r.taskId != nil {
            let before = state.entries.filter { $0.taskId != nil && $0.id != r.id && $0.source != .plan && $0.start < Date() }
                .reduce(0) { $0 + max(0, Int((($1.end ?? $1.start).timeIntervalSince($1.start)) / 60)) }
            celebrate(.focusEnded(status: .done, minutes: Int(Date().timeIntervalSince(r.start) / 60), title: r.title,
                                  percentBefore: nil, percentAfter: nil, freeAfterMinutes: nil, totalFocusMinutesBefore: before))
        }
    }

    /// "What were you doing 3:10–4:30?" answered with a button: that stretch becomes a told entry.
    func logStretch(_ title: String, _ window: DateInterval, category: CategoryID? = nil) {
        let f = BoxFields(title: title, start: QuickParse.stamp(window.start, cal), end: QuickParse.stamp(min(window.end, Date()), cal),
                          category: category ?? state.quickStarts.button(for: title)?.category
                              ?? state.categoryRules.category(for: title, tree: state.categories, scrollingApps: state.scrollingApps))
        applyUI([BoxOp(.entry, .add, f)], what: "stretch \(title)")
    }

    /// An untracked stretch was work on a task.
    func logStretch(_ item: WorkItem, _ window: DateInterval) {
        let f = BoxFields(title: item.title, start: QuickParse.stamp(window.start, cal), end: QuickParse.stamp(min(window.end, Date()), cal),
                          task: Ref.task(item.id))
        applyUI([BoxOp(.entry, .add, f)], what: "stretch task")
    }

    /// The place you're at now (the last open visit's place), for ranking buttons and filing entries.
    var currentPlaceId: UUID? {
        guard let v = state.visits.last, v.departure == nil else { return nil }
        return state.placeBook.place(for: v)?.id
    }

    /// "Study 1h 10 of 2h" for the running entry's notification (I3), when a goal covers it.
    func goalLine(for e: Entry?) -> String? {
        guard let e else { return nil }
        return Goals.line(for: e, goals: state.goals, entries: state.entries, tree: state.categories, items: state.items,
                          now: Date(), book: state.dayRules, calendar: cal)
    }

    /// Answers to "Slept about …?" (A7): yes confirms the estimate as yours.
    func confirmSleep(_ window: DateInterval) {
        state.prompts.sleepAnswered.insert(DayKeys.key(window.end, cal))
        let f = BoxFields(title: "Sleep", start: QuickParse.stamp(window.start, cal), end: QuickParse.stamp(window.end, cal),
                          category: CategoryTree.sleep)
        applyUI([BoxOp(.entry, .add, f)], what: "slept")
    }

    /// Both alarm toggles feed one wanted list; an off toggle means its alarms are cancelled, not left behind.
    func syncAlarms(_ input: NudgeInput? = nil) {
        // O4: the wake alarm is the planned Sleep's alert; your own alarms are entries' alerts (approved only, J).
        let entryAlarms = AlarmPlanner.entryAlarms(state.entries, now: Date(), allowed: state.integrations.alarms,
                                                   wake: state.prefs.prompts[.wake] == .alarm, book: state.dayRules, calendar: cal)
        AlarmService.sync(AlarmPlanner.desired(input ?? nudgeInput(), entryAlarms: entryAlarms + promptAlarms))
    }

    func nudgeInput(now: Date = Date()) -> NudgeInput {
        let answered = Sessions.worked(plan: state.plan, entries: state.entries, now: now)
        let snoozed = Set(state.snoozed.filter { $0.value > now }.map(\.key))
        var input = NudgeInput(now: now, calendar: cal, plan: state.plan, items: state.items, settings: state.prefs.nudges,
                               startedBlockId: Sessions.block(for: running, in: state.plan, now: now)?.id, answeredBlockIds: answered, snoozedBlockIds: snoozed,
                               running: running, timeLabel: { $0.formatted(date: .omitted, time: .shortened) },
                               policy: state.policy, dayRules: state.dayRules, prompts: state.prefs.prompts,
                               alarmsAllowed: state.integrations.alarms, liveActivity: RunningActivity.showing, tree: state.categories)
        input.entries = state.entries
        // v1.8: Sunday's review uses the same work total as Review, over the 7 finished days before today.
        if NudgePlanner.weeklyReviewAt(now: now, calendar: cal) != nil {
            let today = cal.startOfDay(for: now)
            input.weekWorkMinutes = (1...7).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
                .reduce(0) { $0 + dayScore($1).workMinutes }
        }
        return input
    }


    /// Study blocks that ended in the last 36 hours with no time tracked on them and no answer ("No") yet.
    var pendingOutcomes: [PlannedBlock] {
        Sessions.pending(plan: state.plan, entries: state.entries, now: Date()).filter { state.snoozed[$0.id] == nil }
    }

    // MARK: Running entry (D3: starting a task is starting an entry with its id)

    var running: Entry? { TimeLog.running(state.entries) }

    func startFocus(_ b: PlannedBlock) {
        let now = Date()
        let item = b.itemId.flatMap { id in state.items.first { $0.id == id } }
        let e = Entry(title: b.title, start: now, end: nil, category: item?.category ?? CategoryTree.studying,
                      topics: item?.topics ?? [], taskId: b.itemId, source: .you, createdAt: now)
        var entries = state.entries
        TimeLog.start(e, at: now, now: now, entries: &entries, calendar: cal)
        state.entries = entries
        state.snoozed[b.id] = nil
        NotificationService.cancel(blockId: b.id)
        log(.log, "focus_start", ["block": b.title])
        afterLogChange()
        replan()
    }

    func startNowOrNext() {
        guard running?.taskId == nil else { return }
        let now = Date()
        if let b = state.plan.current(at: now), b.isStudy { startFocus(b); return }
        // The next study session, not just the next block (that's often dinner or wind-down).
        guard let n = state.plan.blocks.first(where: { $0.isStudy && $0.start > now }) else { return }
        if n.start.timeIntervalSince(now) < 90 * 60 { startFocus(n); return }
        if let item = n.itemId.flatMap({ id in state.items.first { $0.id == id } }) { startTask(item) }
    }

    func startFocus(blockId: UUID) {
        guard running?.taskId == nil else { return }
        if let b = state.plan.blocks.first(where: { $0.id == blockId }), b.isStudy, b.end > Date() { startFocus(b) }
        else { startNowOrNext() }
    }

    func recordMissedBlocks() {
        Avoidance.recordMissed(pendingOutcomes.filter { !state.snoozed.keys.contains($0.id) }, in: &state.items, at: Date())
    }

    func snooze(blockId: UUID, minutes: Int = 10) {
        guard let b = state.plan.blocks.first(where: { $0.id == blockId }) else { return }
        state.snoozed[blockId] = Date().addingTimeInterval(Double(minutes) * 60)
        Avoidance.record(.snoozed, itemId: b.itemId, in: &state.items, at: Date(), blockId: blockId)
        NotificationService.snooze(blockId: blockId, title: b.title, minutes: minutes)
        syncAlarms()
        save()
    }

    /// "Not Today" on a task notification (H.1): not before tomorrow (it keeps its due), counted as put off.
    func notToday(blockId: UUID) {
        guard let b = state.plan.blocks.first(where: { $0.id == blockId }), let id = b.itemId,
              let i = state.items.firstIndex(where: { $0.id == id }) else { return }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        if state.items[i].due > tomorrow { state.items[i].notBefore = tomorrow }
        Avoidance.record(.cantToday, itemId: id, in: &state.items, at: Date(), reason: "Not today", blockId: blockId)
        NotificationService.cancel(blockId: blockId)
        log(.notification, "not_today", ["task": state.items[i].title])
        replan()
    }

    /// A moment for something the student did toward their goals (never for opening the app). `Rewards.respond`
    /// decides whether there is one, how big, and keeps the budget. Shown by `RootView`, and Off means nothing.
    func celebrate(_ event: RewardEvent) {
        guard let m = Rewards.respond(to: event, log: &state.rewards, settings: state.rewardSettings, now: Date(), calendar: cal) else { return }
        present(m)
        save()
    }

    /// Shows a moment now, or when the app is next opened if it happened from the Lock Screen or in the background.
    func present(_ m: RewardMoment) {
        if UIApplication.shared.applicationState == .active { rewardMoment = m } else { pendingReward = m }
    }

    /// A moment from the last 3 hours that wasn't seen yet.
    private func showPendingReward() {
        guard let m = pendingReward else { return }
        pendingReward = nil
        if Date().timeIntervalSince(m.at) < 3 * 3600 { rewardMoment = m }
    }

    func approveTask(_ item: WorkItem, replacing: Bool, steps: [TaskApprovalStep], source: TaskSourceLink?) throws {
        var next = state
        try TaskApproval.save(item, replacing: replacing, steps: steps, source: source, in: &next, now: Date(), calendar: cal)
        let root = item.parentId ?? item.id
        if let i = next.items.firstIndex(where: { $0.id == root }), !steps.isEmpty {
            _ = TaskRefinements.request(&next.items[i], items: next.items, now: Date())
        }
        if source != nil { try persistApproval(next) } else { state = next }
        replan()
        Task { await refinePass() }
    }

    func dismissTaskRequest(_ source: TaskSourceLink) throws {
        guard state.taskApprovalReceipts[source.key] == nil else { return }
        var next = state
        next.taskApprovalReceipts[source.key] = TaskApprovalReceipt()
        try persistApproval(next)
    }

    private func persistApproval(_ next: AppState) throws {
        saveTask?.cancel()
        if Persistence.save(next) != nil {
            save()
            throw CocoaError(.fileWriteUnknown)
        }
        state = next
    }

    func add(_ item: WorkItem) {
        let dup = state.items.contains {
            $0.title.lowercased() == item.title.lowercased() && cal.isDate($0.due, inSameDayAs: item.due)
        }
        guard !dup else { return }
        state.items.append(item)
        followUp(new: item)
    }

    private func followUp(new item: WorkItem) {
        if [.application, .essay, .project].contains(item.kind), item.due.timeIntervalSinceNow > 10 * 86400, item.parentId == nil {
            Task { await decompose(item.id) }
        }
    }

    func update(_ item: WorkItem) {
        guard let i = state.items.firstIndex(where: { $0.id == item.id }) else { return }
        state.items[i] = item
        replan()
    }

    func finishTomorrow(_ id: UUID) {
        guard let i = state.items.firstIndex(where: { $0.id == id }) else { return }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        if running?.taskId == id { stopRunning(source: "tomorrow") }
        if state.items[i].due > tomorrow {
            state.items[i].notBefore = tomorrow
            toast = "\(state.items[i].title): the rest is planned from tomorrow"
        } else {
            toast = "\(state.items[i].title) is due today, so it stays on today's plan"
        }
        Avoidance.record(.cantToday, itemId: id, in: &state.items, at: Date(), reason: "Finish tomorrow", blockId: nil)
        replan()
    }

    /// A past-due task is due at the end of tomorrow, so it's planned again.
    func moveToTomorrow(_ id: UUID) {
        guard let i = state.items.firstIndex(where: { $0.id == id }),
              let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) else { return }
        state.items[i].due = Days.endOfDay(tomorrow, cal)
        log(.log, "task_moved_tomorrow", ["task": state.items[i].title])
        toast = "\(state.items[i].title): due tomorrow"
        replan()
    }

    func delete(_ id: UUID) {
        // A deleted calendar import isn't imported again on the next sync.
        for t in state.items where (t.id == id || t.parentId == id) && t.externalId?.hasPrefix("cal:") == true {
            state.dismissed.insert(t.externalId!)
        }
        applyUI([BoxOp(.task, .remove, ref: Ref.task(id))], what: "delete task")
    }

    /// The celebration being shown now (cleared by `RootView` after a few seconds).
    var rewardMoment: RewardMoment?
    private var pendingReward: RewardMoment?

    /// A saved region's enter / exit is a visit's arrival / departure (Part E: places are visits, not check-ins).
    private func handleGeofence(_ place: String, entered: Bool) {
        log(.sensor, "geofence", ["place": place, "entered": "\(entered)"])
        guard let p = state.places.first(where: { $0.id == place }) else { return }
        if entered {
            noteVisit(PlaceVisit(latitude: p.latitude, longitude: p.longitude, arrival: Date()))
        } else if let v = state.trace.visits.last(where: { $0.departure == nil
            && PlaceSuggester.meters($0.latitude, $0.longitude, p.latitude, p.longitude) < max(150, p.radius) }) {
            var closed = v
            closed.departure = Date()
            noteVisit(closed)
        }
        if place == "home" || place == "school" {
            let now = Date()
            if entered {
                recordSchoolArrival(place, at: now)
            } else {
                LocalStore.defaults.set(now.timeIntervalSince1970, forKey: "commute.departure.\(place)")
            }
        }
        if place == "home" && entered { arrivedHome() }
        Task { await runInferences(); replan() }
    }

    private func arrivedHome() {
        guard !NudgePlanner.isWorking(running, tree: state.categories) else { return }
        if state.integrations.notifications, let intent = state.policy.intentions.first(where: {
            $0.trigger == .arriveHome && ($0.weekdays.isEmpty || $0.weekdays.contains(cal.component(.weekday, from: Date())))
        }) {
            NotificationService.notify("You're home", intent.text, deeplink: "productium://now")
            return
        }
        guard state.integrations.notifications, state.prefs.nudges.arrivingHome, state.prefs.nudges.level != .gentle,
              running == nil else { return }
        let now = Date()
        if let b = state.plan.current(at: now), b.isStudy, !Sessions.isWorked(b, entries: state.entries, now: now) {
            NotificationService.notify("Welcome home", "\(b.title) is on now, until \(b.end.hm). Start when you're in the door.",
                                       deeplink: "productium://now", blockId: b.id)
        } else if let n = state.plan.blocks.first(where: { $0.isStudy && $0.start > now && $0.start < now.addingTimeInterval(2 * 3600) }) {
            let mins = Int(n.start.timeIntervalSince(now) / 60)
            NotificationService.notify("Welcome home", "\(mins) minutes free, then \(n.title) at \(n.start.hm). Snack, change, then start.",
                                       deeplink: "productium://now", blockId: n.id)
        }
    }

    var signatureExpiry: Date? { Signature.expiry }

    func logMood(_ mood: Int, energy: Int?, note: String?) {
        state.moods.append(MoodEntry(mood: mood, energy: energy, note: note))
        if state.integrations.health { HealthService.shared.logStateOfMind(mood) }
        replan()
    }


    var todayMood: MoodEntry? { state.moods.filter { cal.isDateInToday($0.at) }.max { $0.at < $1.at } }

    private func syncHealth() async {
        // Health data is locked while the phone is; a read then fails and is retried at the next unlock.
        guard state.integrations.health, UIApplication.shared.isProtectedDataAvailable else { return }
        state.integrations.healthNeedsRequest = await HealthService.shared.requestNeeded()
        let (days, report) = await HealthService.shared.days(back: 21, calendar: cal)
        let now = Date()
        log(.health, "read", level: report.error == nil ? .info : .warn,
            ["days": "\(days.count)", "needsRequest": "\(state.integrations.healthNeedsRequest)",
             "sleepSamples": "\(report.sleepSamples)", "nights": "\(days.filter { $0.sleepMinutes != nil }.count)",
             "source": report.sleepSource ?? "none", "error": report.error ?? ""].filter { !$0.value.isEmpty })
        if let e = report.error {
            state.healthReads.lastError = e
            state.healthReads.lastErrorAt = now
        } else {
            state.healthReads.lastSuccess = now
            state.healthReads.lastSleepSamples = report.sleepSamples
            if let src = report.sleepSource { state.healthReads.lastSleepSource = src }
        }
        guard !days.isEmpty else { return }
        // A6: field by field, never clearing what an earlier read found.
        state.health = state.health.merging(fresh: days, calendar: cal)
        // Moods logged elsewhere (Apple Watch, the Health app) come in once, unless one is already there within 10 minutes.
        for (at, mood) in await HealthService.shared.stateOfMind(back: 14)
        where !state.moods.contains(where: { abs($0.at.timeIntervalSince(at)) < 600 }) {
            state.moods.append(MoodEntry(at: at, mood: mood, note: "From Health"))
        }
        state.moods.sort { $0.at < $1.at }
        let mids = HealthService.freeDayMidpoints(Array(state.health.suffix(28)), prefs: state.prefs, cal: cal)
        if let c = LearnedModel.chronotype(fromFreeDaySleepMidpointsHours: mids) { state.learned.inferredChronotype = c }
    }

    private func syncMotion() async {
        guard state.integrations.motion else { return }
        let now = Date()
        let from = now.addingTimeInterval(-7 * 86400)
        let samples = await MotionService.shared.samples(from: from, to: now)
        log(.sensor, "motion_read", ["samples": "\(samples.count)"])
        guard !samples.isEmpty else { return }
        let fresh = MotionTimeline.spans(samples, until: now, previous: state.motion)
        state.motion = MotionTimeline.merge(state.motion, with: fresh, from: samples.map(\.at).min() ?? from)
        recordSchoolWalks(now: now)
    }

    func isSchoolDay(_ d: Date) -> Bool {
        Days.isSchoolDay(d, entries: state.entries, tree: state.categories, prefs: state.prefs, book: state.dayRules, calendar: cal)
    }

    /// The last `n` finished days: planned and done study, and the free time kept after school.
    func dayRecords(back n: Int) -> [DayRecord] {
        let today = cal.startOfDay(for: Date())
        let days = (1...n).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        return CapacityLearner.records(days: days, planHistory: state.planHistory, dayPlans: state.dayPlans, entries: state.entries,
                                       tree: state.categories, book: state.dayRules, now: Date(), progress: state.progress,
                                       isSchoolDay: isSchoolDay,
                                       eveningFree: { d in
                                           let segs = self.segments(on: d)
                                           guard let end = segs.filter({ [.school, .activities].contains($0.category) }).map(\.end).max() else { return nil }
                                           return segs.filter { $0.category == .free && $0.start >= end }.reduce(0) { $0 + $1.minutes }
                                       }, calendar: cal)
    }

    /// Moments the phone was in use: app opens, scrolling, and check-ins typed or tapped.
    var phoneUse: [Date] {
        state.appOpens + Friction.log.sessions.flatMap { [$0.openedAt] + ($0.endedAt.map { [$0] } ?? []) }
            + state.entries.filter { $0.source == .you && $0.repeats == nil && $0.createdAt > Date().addingTimeInterval(-21 * 86400) }.map(\.createdAt)
    }

    /// v1.6 A5: when tracked time ended (you were up then), for the estimated night.
    var trackedEnds: [Date] {
        state.entries.filter { $0.source == .you && $0.repeats == nil && !Sessions.isUnworkedPlan($0)
            && $0.start > Date().addingTimeInterval(-21 * 86400) && !$0.marks.values.contains(.skipped) }.map { $0.end ?? Date() }
    }

    /// Changes the state the box and the insight pass work on, about-me included.
    @discardableResult
    func editDumpState<T>(_ change: (inout DumpState) -> T) -> T {
        var ds = state.dumpState
        ds.aboutMe = aboutMe
        let result = change(&ds)
        state.dumpState = ds
        if ds.aboutMe != aboutMe { aboutMe = ds.aboutMe }
        return result
    }

    private func learnCapacities() {
        state.beliefs = CapacityLearner.learn(state.beliefs, days: dayRecords(back: CapacityLearner.window), entries: state.entries,
                                              tree: state.categories, book: state.dayRules, now: Date(), calendar: cal)
    }

    /// Follow-through and good hours from each finished day's log (planner energy curve, weekly note, Review).
    func learnAdherence() {
        var learned = state.learned
        let read = AdherenceLearner.learn(&learned, history: state.planHistory, entries: state.entries, items: state.items,
                                          tree: state.categories, now: Date(), calendar: cal)
        guard learned != state.learned else { return }
        state.learned = learned
        log(.planner, "adherence_learned", ["sessions": "\(read.count)", "done": "\(read.filter { $0.status == .done }.count)",
                                            "adherence": "\(Int(learned.adherence * 100))%",
                                            "goodHours": learned.goodHours().map(String.init).joined(separator: ",")])
    }

    var healthStatus: HealthStatus {
        HealthStatus.resolve(wantsHealth: state.integrations.health, requestNeeded: state.integrations.healthNeedsRequest,
                             days: state.health)
    }

    func estimateSleep() {
        let today = cal.startOfDay(for: Date())
        let days = (0..<14).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        // First Pickup from Screen Time screenshots: you woke at or before it.
        var pickups: [Date: Date] = [:]
        for d in state.screen {
            if let m = d.firstPickup, d.source == "screenshot" {
                pickups[cal.startOfDay(for: d.day)] = cal.date(byAdding: .minute, value: m, to: cal.startOfDay(for: d.day))
            }
        }
        // The last time the charger went in between 6 pm the evening before and 3 am.
        let plugs = (LocalStore.defaults.array(forKey: LocalStore.Key.chargingTimes) as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }
        var charging: [Date: Date] = [:]
        for d in days.map({ cal.startOfDay(for: $0) }) {
            let from = d.addingTimeInterval(-6 * 3600), to = d.addingTimeInterval(3 * 3600)
            if let t = plugs.filter({ $0 >= from && $0 <= to }).max() { charging[d] = t }
        }
        state.health = SleepEstimator.fill(state.health, days: days, markers: recentCheckIns(), motion: state.motion,
                                           phoneUse: phoneUse, sleepNeedMinutes: state.prefs.sleepNeedMinutes, calendar: cal,
                                           firstPickups: pickups, charging: charging, awake: trackedEnds,
                                           yours: SleepEstimator.yours(state.entries, calendar: cal, now: Date()))
        // A5 / B2: nights (measured or estimated) and naps are Sleep entries in the log.
        let written = EntryBuilder.sleep(state.health, entries: &state.entries, now: Date(), calendar: cal)
        if !written.isEmpty { log(.health, "sleep_entries", level: .debug, ["count": "\(written.count)"]) }
    }

    private func syncCalendar() {
        guard state.integrations.calendarImport, CalendarService.shared.authorized else { return }
        let events = CalendarService.shared.events(days: 14)
        let start = cal.startOfDay(for: Date())
        let classify = CalendarEntries.classifier(rules: state.categoryRules, tree: state.categories, entries: state.entries,
                                                  items: state.items, scrollingApps: state.scrollingApps)
        CalendarEntries.merge(events, into: &state.entries,
                              window: DateInterval(start: start, end: start.addingTimeInterval(14 * 86400)),
                              book: state.dayRules, now: Date(), calendar: cal, classify: classify)
        log(.sensor, "calendar_read", ["events": "\(events.count)"])
        // v1.6 B1: a test in Calendar is the due date of one study task (yours, if you already made it).
        let fresh = CalendarDeadlines.merge(CalendarService.shared.deadlineCandidates(days: 30), into: &state.items,
                                            dismissed: state.dismissed)
        for var cand in fresh {
            let filed = classify(cand.title)
            if filed != CategoryTree.other { cand.category = state.categories.studyNode(for: filed) }
            if cand.kind.isMemoryBased && !cand.title.lowercased().hasPrefix("study") { cand.title = "Study for \(cand.title)" }
            if let j = TaskMatch.twin(of: cand, in: state.items, calendar: cal) {
                state.items[j].externalId = cand.externalId
                if state.items[j].category == nil { state.items[j].category = cand.category }
            } else {
                add(cand)
            }
        }
    }

    private func syncScreen() {
        let screen = state.screen, now = Date(), cal = self.cal
        ScrollingApps.register(Friction.log.sessions.map { ($0.app, nil) }, into: &state.scrollingApps)
        let measured = Friction.update { log in
            log.resolve(now: now)
            log.calibrate(with: screen, calendar: cal)
            return log.screenDays(before: now, calendar: cal)
        }
        if !measured.isEmpty {
            state.screen = state.screen.merging(measured: measured, calendar: cal).map { $0.recomputed(state.scrollingApps) }
        }
        Friction.update { $0.prune(now: now) }
    }

    /// The weekly note and the quiet insight pass (v1.1 D.2): one Sonnet call. The note is shown; the changes are
    /// applied at once and only listed in What Productium Thinks → Changes. `force` is pull-to-refresh.
    func insightPass(force: Bool = false, asked question: String? = nil) async {
        let now = Date()
        guard !busy.contains("review") else { return }
        let deferrals = InsightPass.deferrals(items: state.items, since: now.addingTimeInterval(-14 * 86400))
        let days = dayRecords(back: 14)
        let weeklyDue: Bool
        if let at = state.reviewAt {
            weeklyDue = now.timeIntervalSince(at) > (force ? 600 : 6.5 * 86400)
        } else {
            weeklyDue = force || state.entries.filter { $0.taskId != nil && $0.source != .plan }.count >= 5
        }
        guard let trigger = InsightPass.trigger(now: now, lastRun: state.insightAt, deferrals: deferrals, days: days,
                                                weeklyDue: weeklyDue, asked: question != nil, budgetAllows: aiAllowed(.review),
                                                calendar: cal) else { return }
        // The attempt counts as a run, so a failed call waits for the next turn instead of retrying on every refresh.
        state.insightAt = now
        busy.insert("review")
        aiWorking = "Writing your weekly note"
        defer { busy.remove("review"); aiWorking = nil }
        let convos = state.archive.conversations.suffix(5).compactMap(\.title) + state.conversation.turns.suffix(5).map { String($0.text.prefix(120)) }
        let input = InsightInput(now: now, calendar: cal, trigger: trigger, question: question, aboutMe: aboutMe,
                                 beliefs: state.beliefs, routines: routines, deferrals: deferrals, days: days,
                                 summary: Insights.summarize(dayTotals(last: 7), learned: state.learned), policy: state.policy,
                                 feedback: state.changes.feedback, changes: state.changes.changeSummary(now: now),
                                 conversations: convos, items: state.items, plan: state.plan, moods: state.moods,
                                 taper: state.taper, learned: state.learned,
                                 dayRules: state.dayRules,
                                 metrics: MetricsExport.summary(metricSeries(), now: now, calendar: cal))
        var x = input
        let candidates = PatternFinder.find(entries: state.entries, tree: state.categories, now: now, book: state.dayRules,
                                            homeArrivals: state.homeArrivals(in: DateInterval(start: now.addingTimeInterval(-29 * 86400), end: now)),
                                            calendar: cal)
        x.patterns = candidates
        x.entries = state.entries
        x.trackRecord = state.taskHistory.summary()
        x.goals = goalsAll.map { progress($0).line }
        x.aiGoals = state.goals.filter { $0.origin == .ai }
        x.grid = GridTidy.summary(state.quickStarts, entries: state.entries, now: now)
        x.focus = TimeLog.focusStats(state.entries, in: DateInterval(start: now.addingTimeInterval(-14 * 86400), end: now), calendar: cal)
            .line(days: 14)
        x.answers = state.inference.answers.suffix(8).map { "\($0.answer) (\($0.kind.rawValue), \($0.at.formatted(.dateTime.weekday(.abbreviated))))" }
        guard let out = try? await ClaudeClient.shared.structured(
            feature: .review, system: InsightPass.system(), user: InsightPass.request(x), schema: InsightPass.schema,
            as: InsightPass.Output.self, maxTokens: 1500, accept: { !ModelText.clean($0.headline).isEmpty }) else { return }
        state.insightAt = now
        state.review = out.review
        state.reviewAt = now
        let model = AIFeature.review.route.model
        let run = InsightRun(at: now, note: out.review.headline, model: model)
        var drafts = InsightPass.drafts(out, runId: run.id, items: state.items, now: now, model: model, calendar: cal)
        // F6: with four weeks of data, celebrations that made no difference to the next day's focus are turned down.
        let impact = RewardImpact.evaluate(log: state.rewards, entries: state.entries, tree: state.categories, now: now, calendar: cal)
        if let level = RewardImpact.turnDown(impact, settings: state.rewardSettings), let i = impact {
            drafts.append(LoggedChange(runId: run.id, change: .celebrations(to: level, from: state.rewardSettings.level),
                                       reason: "Focus the day after a celebration was \(Int(i.withMoments.rounded())) min, and \(Int(i.without.rounded())) min after none, over \(i.daysWith + i.daysWithout) days",
                                       evidence: [], model: "code", at: now))
        }
        editDumpState { state.changes.apply(run, drafts, to: &$0, now: now) }
        // P2: the patterns it chose (code's numbers); I2: its own goals moved ±10%.
        state.patterns = InsightPass.patterns(out, candidates: candidates)
        for line in InsightPass.goalChanges(out, goals: &state.goals) { log(.ai, "goal_nudged", ["change": line]) }
        // J4: alarms are only proposed; they wait in Review and Settings → Alarms for Allow.
        let proposed = InsightPass.proposals(out, items: state.items, now: now, calendar: cal)
        state.approvals += proposed
        if !proposed.isEmpty { log(.ai, "alarm_proposed", ["why": proposed.map(\.why).joined(separator: " | ")]) }
        replan()
    }

    func removeReminder(_ id: UUID) {
        state.policy.intentions.removeAll { $0.id == id }
        replan()
    }

    func revertChange(_ id: UUID) {
        let now = Date()
        guard editDumpState({ state.changes.revert(id, in: &$0, now: now) }) else { return }
        replan()
    }

    func neverChange(_ id: UUID) {
        let now = Date()
        editDumpState { state.changes.neverChange(id, in: &$0, now: now) }
        replan()
    }

    func unpin(_ target: String) {
        state.changes.unpin(target)
        save()
    }

    func dayInputs(_ day: Date) -> DayInputs {
        let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
        var x = DayInputs(day: day, entries: state.entries, categories: state.categories,
                         routines: routines, itemsById: itemsById,
                         health: state.health.first { cal.isDate($0.day, inSameDayAs: day) },
                         nextHealth: state.health.first { cal.isDate($0.day, inSameDayAs: next) },
                         screen: state.screen.first { cal.isDate($0.day, inSameDayAs: day) }, prefs: state.prefs,
                         motion: state.motion, scrollSessions: Friction.log.sessions,
                         scrollingApps: state.scrollingApps, progress: state.progress, dayRules: state.dayRules)
        x.homeArrivals = state.homeArrivals(in: Days.dayInterval(day, cal))
        return x
    }

    func setScrolling(_ app: String, _ on: Bool) {
        state.scrollingApps[app] = on
        state.screen = state.screen.map { $0.recomputed(state.scrollingApps) }
        state.screenAverages = state.screenAverages.map { $0.recomputed(state.scrollingApps) }
        rebuildAppEntries(save: false)
        replan()
    }

    /// Every Life Metric as a daily series (Part G). Built on demand; it's a few hundred points.
    func metricSeries(days n: Int = 120) -> [MetricID: MetricSeries] {
        let today = cal.startOfDay(for: Date())
        let days = (0..<n).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        var planned: [Date: Int] = [:]
        for d in days {
            let m = PlanHistory.plannedMinutes(on: d, history: state.planHistory, plan: state.plan, calendar: cal)
            if m > 0 { planned[d] = m }
        }
        let x = MetricsInput(days: days, screen: ScreenSeries.daily(screen: state.screen, averages: state.screenAverages, days: days, calendar: cal),
                             screenDays: state.screen, health: state.health, moods: state.moods, items: state.items,
                             progress: state.progress, entries: state.entries, categories: state.categories, now: Date(),
                             dayRules: state.dayRules, planned: planned,
                             sleepNeed: state.prefs.sleepNeedMinutes,
                             away: PlaceTime.awayMinutes(visits: state.visits, home: state.places.first { $0.id == "home" },
                                                         now: Date(), calendar: cal),
                             plannedBed: state.plannedBedtimes)
        return MetricsBuilder.series(x, calendar: cal)
    }

    func dayTotals(last n: Int, includeToday: Bool = false) -> [DayTotals] {
        let today = cal.startOfDay(for: Date())
        return (0..<n).reversed().compactMap { i -> DayTotals? in
            guard let d = cal.date(byAdding: .day, value: -(i + (includeToday ? 0 : 1)), to: today) else { return nil }
            let planned = PlanHistory.plannedMinutes(on: d, history: state.planHistory, plan: state.plan, calendar: cal)
            return Insights.dayTotals(dayInputs(d), plannedStudy: planned, moods: state.moods,
                                      screenTarget: state.taper.targetMinutes, calendar: cal, now: Date())
        }
    }

    func segments(on day: Date) -> [Segment] {
        TimelineBuilder.segments(dayInputs(day), calendar: cal, now: Date())
    }

    func recordUsage(_ feature: AIFeature, model: String, tokens: TokenCount, callId: UUID? = nil) {
        state.usage.record(UsageRecord(at: Date(), feature: feature, model: model, tokens: tokens, callId: callId))
        save()
    }

    func logCall(_ call: AICall) {
        if call.feature == .box { lastBoxCall = (call.id, call.at, call.ok) }
        do {
            try CallLogStore.append(call)
            callLogRevision &+= 1
        } catch {
            log(.storage, "call_log_write_failed", level: .error, ["error": error.localizedDescription])
        }
    }

    func loadCallLog() async -> AICallLog {
        await Task.detached(priority: .utility) { CallLogStore.load() }.value
    }

    func replaceCallLog(_ log: AICallLog) {
        do {
            try CallLogStore.replace(log)
            lastBoxCall = nil
            callLogRevision &+= 1
        } catch {
            self.log(.storage, "call_log_write_failed", level: .error, ["error": error.localizedDescription])
        }
    }

    func clearCallLog() { replaceCallLog(AICallLog()) }

    func call(_ id: UUID?) -> AICall? { id.flatMap(CallLogStore.call) }

    func refreshSubscription() async {
        guard ClaudeClient.shared.serverConfigured else { return }
        if let s = await ClaudeClient.shared.subscription() { subscription = s }
    }

    func aiAllowed(_ feature: AIFeature) -> Bool {
        guard ClaudeClient.shared.isConfigured, activeServerReset == nil else { return false }
        if paysInDollars { return dollarsToday < HackClubAI.dailyDollars }
        return state.usage.allows(feature, now: Date(), calendar: cal)
    }

    /// v1.7.4: on Hack Club AI the budget is $1 a day of what the calls cost, not tokens.
    var paysInDollars: Bool { aiProvider == .hackClub }
    var dollarsToday: Double { state.usage.dollars(on: Date(), calendar: cal) }

    var tokensToday: Int { state.usage.total(on: Date(), calendar: cal).counted }
    var usageFraction: Double {
        paysInDollars ? dollarsToday / HackClubAI.dailyDollars : state.usage.fractionUsed(now: Date(), calendar: cal)
    }
    /// Today's use, as the meter shows it: dollars on Hack Club AI, output tokens on the server.
    var usageLabel: String { paysInDollars ? dollarsLabel(dollarsToday) : tokensLabel(tokensToday) }

    func refreshServerUsage() async {
        guard ClaudeClient.shared.serverConfigured else { return }
        if let u = await ClaudeClient.shared.usage() { serverUsage = u }
    }

    func decompose(_ id: UUID) async {
        guard let item = state.items.first(where: { $0.id == id }), aiAllowed(.breakdown),
              !state.items.contains(where: { $0.parentId == id }) else { return }
        busy.insert("decompose")
        defer { busy.remove("decompose") }
        guard let d = try? await ClaudeClient.shared.structured(
            feature: .breakdown, system: Prompts.decomposition(),
            user: Prompts.decompositionRequest(item: item, now: Date(), timeZone: cal.timeZone, aboutMe: aboutMe),
            schema: Schemas.decomposition, as: Decomposition.self, maxTokens: 700,
            accept: { !$0.steps.isEmpty }) else { return }
        var added = 0
        for s in d.steps {
            let p = ParsedItem(title: "\(item.title): \(s.title)", kind: s.kind, subject: item.subject, due: s.due,
                               estimateMinutes: s.estimateMinutes, importance: item.importance, difficulty: item.difficulty, topics: nil)
            if var child = AIMapper.item(p, timeZone: cal.timeZone, parentId: item.id) {
                child.due = min(child.due, item.due)
                state.items.append(child)
                added += 1
            }
        }
        guard added > 0 else { return }
        toast = "Broke “\(item.title)” into \(added) steps."
        replan()
    }

    // MARK: The box (O6)

    var undoTurnId: UUID?
    @ObservationIgnored private var undoReceipt: BoxReceipt?
    @ObservationIgnored private var undoSide: SideSnapshot?

    /// What the side ops (`BoxSideOps`) can change; the receipt covers the rest.
    private struct SideSnapshot {
        var moods: [MoodEntry], screen: [ScreenDay], screenAverages: [ScreenDay], scrollingApps: [String: Bool]
        var prefs: Preferences, policy: BehaviourPolicy, aboutMe: AboutMe, quickStarts: QuickStarts
    }

    func clearUndo() {
        undoReceipt = nil
        undoSide = nil
        undoTurnId = nil
    }

    /// "school days Mon–Fri, sleep need 8h, sleep floor 7h, wake 6:45 on school days, notifications standard".
    var settingsLine: String {
        let p = state.prefs
        let names = cal.shortWeekdaySymbols
        let days = p.schoolDays.sorted()
        func name(_ d: Int) -> String { names[(d - 1) % 7] }
        var contiguous = days.count > 2
        for (x, y) in zip(days, days.dropFirst()) where y != x + 1 { contiguous = false }
        let school = days.isEmpty ? "none" : contiguous ? "\(name(days.first!))–\(name(days.last!))" : days.map(name).joined(separator: ", ")
        func hours(_ m: Int) -> String { m % 60 == 0 ? "\(m / 60)h" : String(format: "%.1fh", Double(m) / 60) }
        return "school days \(school), sleep need \(hours(p.sleepNeedMinutes)), sleep floor \(hours(p.sleepFloorMinutes)), "
            + "wake \(p.autoWake ? "worked back from the first class, else " : "")\(p.schoolDayWake.label) on school days, \(p.freeDayWake.label) on free days, "
            + "assumeRoutines \(p.assumeRoutines != false), planSleep \(p.planSleep != false), notifications \(p.nudges.level.rawValue), "
            + "start buttons: " + state.quickStarts.live.map(\.title).joined(separator: ", ")
    }

    private var boxState: BoxState {
        var b = BoxState(entries: state.entries.filter { $0.source != .plan }, rules: state.rules, items: state.items,
                         categories: state.categories, dayRules: state.dayRules, sleepFloorMinutes: state.prefs.sleepFloorMinutes)
        b.planned = state.entries.filter { $0.source == .plan }
        b.quickStarts = state.quickStarts
        b.taskHistory = state.taskHistory
        b.learned = state.learned
        b.goals = state.goals
        b.places = state.placeBook
        b.categoryRules = state.categoryRules
        if let v = state.visits.last, v.departure == nil { b.here = v }
        return b
    }

    private func absorb(_ b: BoxState) {
        if state.items != b.items {
            let previous = Dictionary(state.items.map { ($0.id, $0.state) }, uniquingKeysWith: { first, _ in first })
            let closed = Set(b.items.filter { !$0.isOpen && previous[$0.id] != $0.state }.map(\.id))
            if !closed.isEmpty { state.plan.blocks.removeAll { $0.itemId.map(closed.contains) ?? false } }
        }
        state.entries = b.entries + b.planned
        state.taskHistory = b.taskHistory
        state.learned = b.learned
        state.goals = b.goals
        state.placeBook = b.places
        state.items = b.items
        state.rules = b.rules
        state.categories = b.categories
        state.categoryRules = b.categoryRules
        state.dayRules = b.dayRules
        if state.quickStarts != b.quickStarts { state.quickStarts = b.quickStarts }
    }

    func applyBoxOps(_ ops: [BoxOp], now: Date, approved: Bool = false) -> BoxReceipt {
        let (box, side) = BoxSideOps.split(ops)
        var bs = boxState
        let entriesBefore = bs.entries
        let runningBefore = TimeLog.running(entriesBefore)
        var receipt = BoxApplier.apply(box, to: &bs, now: now, calendar: cal, approved: approved)
        if !box.isEmpty { absorb(bs) }
        let held = approved ? [] : side.filter(BoxSideOps.routineSetting)
        receipt.held += held.map { op in
            let name = op.fields.title?.plainKey == "plansleep" ? "Plan sleep" : "Assume daily routines"
            return HeldOp(op: op, why: "Set \(name) to \(op.fields.text ?? "")")
        }
        let ready = approved ? side : side.filter { !BoxSideOps.routineSetting($0) }
        if !ready.isEmpty {
            var me = aboutMe
            let result = BoxSideOps.apply(ready, to: &state, aboutMe: &me, now: now, calendar: cal, approved: approved)
            receipt.lines += result.lines
            receipt.problems += result.problems
            if me != aboutMe { aboutMe = me }
        }
        if bs.entries != entriesBefore {
            if runningBefore?.id != running?.id { resumedEnds = nil }
            let sleep = { (es: [Entry]) in Set(es.filter { $0.category == CategoryTree.sleep && $0.source != .plan }) }
            if sleep(entriesBefore) != sleep(state.entries) { estimateSleep() }
            afterLogChange()
        }
        return receipt
    }

    private func snapshotSide() -> SideSnapshot {
        SideSnapshot(moods: state.moods, screen: state.screen, screenAverages: state.screenAverages,
                     scrollingApps: state.scrollingApps, prefs: state.prefs, policy: state.policy, aboutMe: aboutMe, quickStarts: state.quickStarts)
    }

    @discardableResult
    private func dump(_ item: OutboxItem) async -> Bool {
        let raw = item.boxText(now: Date(), calendar: cal)
        let images = item.images ?? []
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !images.isEmpty else { return false }
        busy.insert("dump")
        defer { busy.remove("dump") }
        let now = Date()
        let previous = state.conversation.turns.last
        let revisionId = previous.flatMap { turn in
            turn.id == undoTurnId && (0...600).contains(item.at.timeIntervalSince(turn.at)) && undoReceipt != nil
                ? turn.id : nil
        }
        let bs = boxState
        var input = BoxContextInput(now: now, calendar: cal, state: bs,
                                    aboutMe: aboutMe.markdown, settings: settingsLine)
        let context = BoxContext.make(input)
        let route = AIFeature.box.route
        let (req, content) = BoxTurn.request(state.conversation, context: context, text: text, images: images,
                                             model: route.model, effort: route.effort, canRevise: revisionId != nil)
        do {
            let tz = cal.timeZone
            let sent = SuspendingClock.now
            let (result, res, tokens) = try await ClaudeClient.shared.send(req, feature: .box) { BoxResult.read($0, timeZone: tz) }
            let took = sent.duration(to: .now)
            providerMs = Int(took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000)
            guard state.outbox.items.contains(where: { $0.id == item.id }) else { return false }
            let turnId = UUID()
            let callId = lastBoxCall.flatMap { $0.ok ? $0.id : nil }
            let revised = result.revisePrevious && revisionId != nil && revisionId == undoTurnId
                && revisionId == state.conversation.turns.last?.id
            if revised { undo(replanAfter: false) }
            let side = snapshotSide()
            let itemsBefore = state.items
            let beforeIds = Set(itemsBefore.map(\.id))
            let proposed = !result.revisePrevious || revised ? result.ops : []
            let entries = state.entries
            let completion = item.context == nil && images.isEmpty ? item.text : ""
            let ops = proposed.compactMap { BoxTurn.completedActivity($0, text: completion, entries: entries, now: now) }
            var receipt = applyBoxOps(ops, now: now)
            if ops.count != proposed.count { receipt.problems.append("Couldn't log that without changing another entry.") }
            if revised { receipt.lines.insert("Undid the previous turn.", at: 0) }
            if result.revisePrevious && !revised { receipt.problems.append("The previous turn can no longer be undone.") }
            if !result.revisePrevious || revised { clearUndo() }
            var me = aboutMe
            for f in result.revisePrevious ? [] : result.facts {
                switch me.apply(f, by: .box, now: now) {
                case .success(let line): if line.hasPrefix("Noted") { receipt.lines.append(line) }
                case .failure(let why): receipt.problems.append("Didn't note “\(f.text.prefix(60))”: \(why)")
                }
            }
            if me != aboutMe { aboutMe = me }
            // Queries: the app computes every number; the reply's {q1.total} etc. are filled from the results.
            var reply = result.reply
            if !result.queries.isEmpty {
                let results = result.queries.map {
                    TimeQueryEngine.run($0, entries: state.entries, items: state.items, tree: state.categories, now: now,
                                        book: state.dayRules, homeArrivals: state.homeArrivals(in: .init(start: .distantPast, end: now)),
                                        calendar: cal)
                }
                reply = QueryText.fill(reply, results)
                receipt.problems += results.flatMap(\.problems)
            }
            // H2: the facts for a kind they usually drop are the app's own numbers.
            let added = state.items.filter { !beforeIds.contains($0.id) }
            if let note = state.taskHistory.note(for: added, reply: reply) { reply += (reply.isEmpty ? "" : " ") + note }
            if reply.isEmpty {
                reply = receipt.lines.isEmpty && receipt.held.isEmpty ? "I couldn't find anything to change in that. Try saying it another way." : "Done."
            }
            reply = receipt.honest(reply, asked: result.ops.count)
            if res.isTruncated { reply += " That was a lot at once, so I may have missed the end. Check the list and send the rest again." }
            askForAlarmsIfWanted()
            Avoidance.recordDueMoves(before: itemsBefore, after: &state.items, at: now, reason: text)
            estimateSleep()
            BoxTurn.record(&state.conversation, at: now, text: text, content: content, response: res, result: result,
                           receipt: receipt, context: context, turnId: turnId, callId: callId, reply: reply)
            if let i = state.conversation.turns.lastIndex(where: { $0.id == turnId }) {
                state.conversation.turns[i].images = images
                state.conversation.turns[i].tokens = tokens
            }
            state.telemetry.boxTurn(receipt, turnId: turnId, message: text, ops: ops, at: now)
            for bad in result.unreadable { log(.gap, "unreadable_op", level: .warn, ["turn": turnId.uuidString, "op": bad]) }
            if let g = result.gap { state.telemetry.gap(g, said: reply, turnId: turnId, at: now) }
            if receipt.lines.count > (revised ? 1 : 0) || !receipt.held.isEmpty || !receipt.before.isEmpty
                || !receipt.tasksBefore.isEmpty || !receipt.rulesBefore.isEmpty {
                undoTurnId = turnId
                undoReceipt = receipt
                undoSide = side
            }
            state.approvals += Approvals.from(receipt.held, turnId: turnId, at: now)
            state.outbox.sent(item.id)
            replan()
            for item in state.items where !beforeIds.contains(item.id) { followUp(new: item) }
            return true
        } catch {
            let ai = error as? AIError
            if case .subscriptionLimit(let reset)? = ai {
                serverReset = reset
                LocalStore.defaults.set(reset, forKey: "box.serverReset")
                BackgroundRefresh.schedule(outboxAt: reset)
            }
            log(.box, "failed", level: .error, ["message": text, "error": ai?.detail ?? error.localizedDescription])
            lastDumpError = ai?.errorDescription ?? error.localizedDescription
            save()
            if let d = ai?.detail {
                try? Data(d.utf8).write(to: Persistence.url.deletingLastPathComponent().appendingPathComponent("last-ai-error.txt"))
            }
            return false
        }
    }

    // MARK: Outbox

    static let queuedReply = "Saved, will send when online."

    @discardableResult
    func submit(_ raw: String, images: [AIImage] = [], source: OutboxItem.Source = .app, context: String? = nil) async -> Bool {
        let tapped = SuspendingClock.now
        func ms(_ since: SuspendingClock.Instant) -> String {
            let d = since.duration(to: .now)
            return "\(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)"
        }
        if images.isEmpty, context == nil, let command = LocalCommand.parse(raw, grid: state.quickStarts, running: running) {
            switch command {
            case .start(let b): start(b)
            case .stop: stopRunning(source: "box")
            }
            boxPhase = .done(toast ?? "Done.")
            log(.box, "timing", ["lane": "local", "receiptMs": ms(tapped)])
            return true
        }
        let count = state.outbox.items.count
        guard let id = state.outbox.add(raw, images: images, source: source, context: context, at: Date()),
              let item = state.outbox.items.first(where: { $0.id == id }) else { return false }
        if let error = saveNow() {
            log(.storage, "save_failed", level: .error, ["error": error])
            if state.outbox.items.count > count { state.outbox.sent(id) }
            toast = "Couldn't save your message. Try again."
            boxPhase = .failed("Couldn't save your message. Try again.")
            return false
        }
        let savedMs = ms(tapped)
        boxPhase = .saved
        providerMs = nil
        let ok = await sendQueued(item)
        if ok {
            let turn = state.conversation.turns.last
            boxPhase = approvals.contains { $0.turnId == turn?.id && turn != nil } ? .needsChoice
                : .done(turn?.applied.changes.last ?? turn?.reply ?? "Done.")
        } else {
            boxPhase = .failed(state.outbox.items.first { $0.id == id }?.lastError ?? "Couldn't send. It's saved and will retry.")
        }
        log(.box, "timing", ["lane": "model", "savedMs": savedMs, "providerMs": providerMs.map(String.init) ?? "",
                             "receiptMs": ms(tapped), "ok": "\(ok)"].filter { !$0.value.isEmpty })
        if source != .app {
            let turn = ok ? state.conversation.turns.last : nil
            NotificationService.receipt(turn?.applied.changes.last ?? turn?.reply ?? Self.queuedReply, body: turn?.reply)
        }
        if !busy.contains("dump"), !state.outbox.untried(now: Date()).isEmpty {
            Task { await flushOutbox() }
        }
        log(.box, "submitted", ["source": source.rawValue, "ok": "\(ok)", "outbox": "\(state.outbox.items.count)"])
        return ok
    }

    /// Something was started, stopped or logged: it answers any tracking prompt, the start gets a button (D2), and
    /// iOS learns the pattern (M4 donations). The Live Activity is renewed by the replan that follows.
    func afterLogChange() {
        let now = Date()
        state.quickStarts.suggestFromLog(state.entries, now: now)
        state.prompts.answered.append(now)
        NotificationService.clearDelivered(prefixes: ["track."])
        if let r = running {
            state.paused = nil
            state.quickStarts.noteStart(r, at: Date())
            Donations.started(r.title)
            if r.category == CategoryTree.other, !r.filedByYou, OnDeviceModel.available { Task { await fileOnDevice(r.id) } }
        } else {
            Donations.stopped()
        }
    }

    var activeServerReset: Date? {
        guard aiProvider == .server, let reset = serverReset, reset > Date() else { return nil }
        return reset
    }

    private func failOutbox(_ id: UUID) {
        let reset = activeServerReset
        let error = (lastDumpError ?? "Couldn't reach Claude.") + (reset == nil ? "" : " Your message is saved and will be sent then.")
        state.outbox.failed(id, error: error, at: Date(), retryAt: reset)
        save()
    }

    func sendQueued(_ item: OutboxItem) async -> Bool {
        guard !busy.contains("dump"), state.outbox.items.contains(where: { $0.id == item.id }) else { return false }
        if let reset = activeServerReset {
            let message = AIError.subscriptionLimit(reset).localizedDescription + " Your message is saved and will be sent then."
            state.outbox.deferUntil(reset, error: message, for: item.id)
            save()
            return false
        }
        boxPhase = .working
        let bg = UIApplication.shared.beginBackgroundTask(withName: "box") { }
        defer { UIApplication.shared.endBackgroundTask(bg) }
        if await dump(item) { return true }
        failOutbox(item.id)
        return false
    }

    /// Replies saved while offline go out now (launch, foreground, background refresh).
    func flushOutbox() async {
        for item in state.outbox.due(now: Date()) {
            guard state.outbox.items.contains(where: { $0.id == item.id }) else { continue }
            log(.box, "outbox_retry", ["attempts": "\(item.attempts)", "age": "\(Int(Date().timeIntervalSince(item.at) / 60))m"])
            if !(await sendQueued(item)) { break }
        }
    }

    /// The student has an alarm of their own: make sure iOS has been asked to allow alarms.
    private func askForAlarmsIfWanted() {
        guard state.entries.contains(where: { $0.source != .plan && $0.alert?.kind == .alarm }) else { return }
        Task { _ = await AlarmService.requestAuthorization() }
    }

    // MARK: Charts (F3)

    func run(_ q: TimeQuery) -> QueryResult {
        TimeQueryEngine.run(q, entries: state.entries, items: state.items, tree: state.categories, now: Date(),
                            book: state.dayRules, homeArrivals: state.homeArrivals(in: .init(start: .distantPast, end: Date())), calendar: cal)
    }

    /// Changes waiting for Approve / Decline (risky box ops, alarms the insight pass proposed), newest first.
    var approvals: [Approval] { Approvals.live(state.approvals, now: Date()).sorted { $0.at > $1.at } }

    /// Approve: applies the ops as they were asked (they were held, not changed). An alarm turns Full-Screen
    /// Alarms on if it was off (J2: Allow is the one tap).
    func approve(_ id: UUID) {
        guard let a = state.approvals.first(where: { $0.id == id }) else { return }
        state.approvals.removeAll { $0.id == id }
        let receipt = applyBoxOps(a.ops, now: Date(), approved: true)
        if a.addsAlarm {
            if !state.integrations.alarms {
                state.integrations.alarms = true
                log(.alarm, "turned_on_by_allow")
            }
            Task { _ = await AlarmService.requestAuthorization() }
        }
        log(.box, "approved", ["source": a.source.rawValue, "why": a.why, "lines": receipt.lines.joined(separator: " | "),
                               "problems": receipt.problems.joined(separator: " | ")])
        toast = receipt.lines.first ?? "Done."
        replan()
    }

    func decline(_ id: UUID) {
        guard let a = state.approvals.first(where: { $0.id == id }) else { return }
        state.approvals.removeAll { $0.id == id }
        log(.box, "declined", ["source": a.source.rawValue, "why": a.why])
        save()
    }

    func undo(replanAfter: Bool = true) {
        guard let receipt = undoReceipt, let id = undoTurnId else { return }
        var bs = boxState
        BoxApplier.undo(receipt, in: &bs)
        absorb(bs)
        if let s = undoSide {
            state.moods = s.moods; state.screen = s.screen; state.screenAverages = s.screenAverages
            state.scrollingApps = s.scrollingApps; state.prefs = s.prefs; state.policy = s.policy
            state.quickStarts = s.quickStarts
            if aboutMe != s.aboutMe { aboutMe = s.aboutMe }
        }
        if let i = state.conversation.turns.firstIndex(where: { $0.id == id }) {
            state.conversation.turns[i].applied.problems.append("The student undid all of these changes")
            state.conversation.turns[i].applied.changes = state.conversation.turns[i].applied.changes.map { "(undone) " + $0 }
        }
        state.approvals.removeAll { $0.turnId == id }
        log(.box, "undo", ["turn": id.uuidString])
        clearUndo()
        if replanAfter { replan() }
    }

    func clearConversation() {
        state.archive.archive(state.conversation, now: Date())
        state.conversation = Conversation(startedAt: Date())
        clearUndo()
        save()
    }

    func resumeConversation(_ id: UUID) {
        guard var c = state.archive.remove(id) else { return }
        state.archive.archive(state.conversation, now: Date())
        c.archivedAt = nil
        state.conversation = c
        clearUndo()
        save()
    }

    func deleteArchivedConversation(_ id: UUID) {
        _ = state.archive.remove(id)
        save()
    }

    func saveAboutMe(editedText: String) {
        aboutMe = AboutMe.studentEdited(old: aboutMe.markdown, new: editedText)
    }

    func exportFiles() throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("productium-export", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let days = dayTotals(last: 60, includeToday: true)
        let segs = (0..<30).flatMap { i -> [Segment] in
            guard let d = cal.date(byAdding: .day, value: -i, to: cal.startOfDay(for: Date())) else { return [] }
            return segments(on: d)
        }.sorted { $0.start < $1.start }
        let files: [(String, Data)] = [
            ("daily-summary.csv", Data(Exporter.dailyCSV(days).utf8)),
            ("timeline.csv", Data(Exporter.segmentsCSV(segs).utf8)),
            ("tasks.csv", Data(Exporter.itemsCSV(state.items, entries: state.entries, now: Date()).utf8)),
            ("entries.csv", Data(Exporter.entriesCSV(state.entries, tree: state.categories).utf8)),
            ("locations.csv", Data(Where.csv(state.trace, book: state.placeBook).utf8)),
            ("moods.csv", Data(Exporter.moodsCSV(state.moods).utf8)),
            ("metrics.csv", Data(MetricsExport.csv(metricSeries(days: 365), calendar: cal).utf8)),
            ("plan.ics", Data(Exporter.ics(state.plan).utf8)),
        ]
        return try files.map { name, data in
            let url = dir.appendingPathComponent(name)
            try data.write(to: url)
            return url
        }
    }

    /// The bundle is gathered here; the ~10 MB encode runs off the main thread so the app doesn't stall.
    func backupData() async throws -> Data {
        let bundle = await ExportService.make(self)
        return try await Task.detached(priority: .utility) { try ExportBundle.encoder().encode(bundle) }.value
    }

    var backupFilename: String {
        "Productium Export \(Date().formatted(.iso8601.year().month().day()))"
    }

    func readBackup(from url: URL) throws -> RestorePreview {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        // Coordinated so a file in iCloud Drive that isn't on the phone yet is downloaded first.
        var coordinated: NSError?
        var read: Result<Data, Error> = .failure(ExportBundle.ReadError.unreadable("the file couldn't be opened"))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinated) { u in
            read = Result { try Data(contentsOf: u, options: .mappedIfSafe) }
        }
        if let coordinated { throw ExportBundle.ReadError.unreadable(coordinated.localizedDescription) }
        let data: Data
        do { data = try read.get() } catch let e as ExportBundle.ReadError { throw e } catch {
            throw ExportBundle.ReadError.unreadable(error.localizedDescription)
        }
        let b = try ExportBundle.read(data)
        return RestorePreview(exportedAt: b.exportedAt, summary: b.summary, bundle: b)
    }

    func applyRestore(_ p: RestorePreview) {
        saveTask?.cancel()
        ExportService.restore(p.bundle, into: self)
        clearUndo()
        Task { await checkPermissions() }
        if state.integrations.location { LocationService.shared.monitor(state.places) }
        replan()
        toast = "Restored from the export."
    }

    func deleteEverything() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        clearCallLog()
        aboutMe = .empty
        // Defaults hold the scroll log, the alarm ledger and setup progress; left behind, the next launch rebuilds from them.
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        try? FileManager.default.removeItem(at: Self.draftsURL)
        draftImageCache = [:]
        setupDone = 0
        state = AppState()
        saveNow(replacingTelemetry: true)
    }
}

enum Signature {
    static var expiry: Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let key = text.range(of: "<key>ExpirationDate</key>"),
              let open = text.range(of: "<date>", range: key.upperBound..<text.endIndex),
              let close = text.range(of: "</date>", range: open.upperBound..<text.endIndex) else { return nil }
        return ISO8601DateFormatter().date(from: String(text[open.upperBound..<close.lowerBound]))
    }
}

/// What Today's computations read; compared before reusing a memo.
struct MemoKey: Equatable {
    let revision: Int
    let minute: Int
    let extra: String
}

private struct MemoInputs: Equatable {
    let entries: [Entry]
    let items: [WorkItem]
    let categories: CategoryTree
    let dayRules: DayRuleBook
    let dayPlans: [DayKey: [UUID: Int]]
    let planHistory: [DayKey: [PlannedBlock]]
    let quickStarts: QuickStarts
    let goals: [Goal]
    let taper: ScreenTaper
    let prefs: Preferences

    init(_ state: AppState) {
        entries = state.entries; items = state.items; categories = state.categories; dayRules = state.dayRules
        dayPlans = state.dayPlans; planHistory = state.planHistory; quickStarts = state.quickStarts; goals = state.goals; taper = state.taper
        prefs = state.prefs
    }
}
