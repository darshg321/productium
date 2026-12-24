import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    func launch() {
        ClaudeClient.shared.onUsage = { [weak self] feature, model, tokens, callId in
            self?.recordUsage(feature, model: model, tokens: tokens, callId: callId)
        }
        ClaudeClient.shared.onCall = { [weak self] call in self?.logCall(call) }
        ClaudeClient.shared.overBudget = { [weak self] in self?.overDollarLimit ?? false }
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
            Task { @MainActor in if self?.state.trace.add(point) == true { self?.save(); self?.applyLocationNeed() } }
        }
        LocationService.shared.onNeedLapsed = { [weak self] in
            Task { @MainActor in self?.applyLocationNeed() }
        }
        // Travel and DST: plans follow the phone's zone; a zone, day or clock change replans and reschedules.
        for name in [UIApplication.significantTimeChangeNotification, NSNotification.Name.NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let by = note.name.rawValue
                Task { @MainActor in
                    guard let self else { return }
                    self.log(.lifecycle, "time_changed", ["by": by])
                    self.followTimeZone()
                    if self.state.onboarded { self.commit(.replan) }
                }
            }
        }
        followTimeZone()
        if state.integrations.location {
            LocationService.shared.monitor(state.places)
            LocationService.shared.visitsWanted = true
            LocationService.shared.monitorVisits(true)
        }
        noteUncleanExit()
        // Before 1.9 every scrolling pause wrote a per-day counter nothing read.
        for k in LocalStore.defaults.dictionaryRepresentation().keys where k.hasPrefix(LocalStore.Key.oldPausesPrefix) {
            LocalStore.defaults.removeObject(forKey: k)
        }
        if state.onboarded { Task { await checkPermissions() } }
        log(.lifecycle, "launch", ["onboarded": "\(state.onboarded)", "entries": "\(state.entries.count)"])
        Task { await UpdateChecker.shared.checkIfDue() }
        if state.onboarded { Task { await refresh() } }
    }

    /// Health's sleep observer, once Health is on (at launch, or when it's turned on later).
    func observeSleepIfOn() {
        guard state.integrations.health else { return }
        HealthService.shared.observeSleep { [weak self] in await self?.refresh(full: false); self?.saveNow() }
    }

    /// A launch before first unlock couldn't read state.json (saves were refused); adopt it once it can be read.
    func reloadIfBlocked() {
        guard let s = Persistence.reloadIfBlocked() else { return }
        state = s
        log(.storage, "reloaded", Persistence.loadError.map { ["error": $0] } ?? [:])
        Persistence.loadError = nil
        commit(.replan)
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
        Task { await checkBackupProposal() }
        Task { await checkNotificationsDenied() }
        if let link = LocalStore.defaults.string(forKey: LocalStore.Key.pendingDeepLink) {
            deepLink = link
            LocalStore.defaults.removeObject(forKey: LocalStore.Key.pendingDeepLink)
        }
        followTimeZone()
        if Date().timeIntervalSince(lastRefresh) > 5 * 60 {
            Task { await refresh() }
        } else if refreshing == nil {
            commit(.replan)
            if !state.outbox.items.isEmpty { Task { await flushOutbox() } }
        }
    }

    /// One refresh at a time, at most every 15 s (`force`: pull-to-refresh, the test runner): foregrounding, unlocking
    /// and Health's observer used to run it 3–4 times in the same second.
    func refresh(full: Bool = true, force: Bool = false) async {
        guard canAct else { return }
        if let running = refreshing, !abandonStuckRefresh() { await running.value; return }
        guard force || Date().timeIntervalSince(lastRefresh) > 15 else { return }
        lastRefresh = Date()
        let task = Task { await runRefresh(full: full, force: force) }
        startedRefresh(task)
        await task.value
        if refreshing == task { refreshing = nil }
    }

    /// A refresh still running after `refreshStuckAfter` is waiting on something that isn't coming (Dec 12-18: a
    /// lost CoreMotion / EventKit callback held every refresh, so no backups, Claude passes or laptop sync). It's
    /// logged with the step it stopped at and left behind, so the next refresh runs.
    private func abandonStuckRefresh() -> Bool {
        let seconds = Date().timeIntervalSince(refreshStarted)
        guard refreshing != nil, seconds > Self.refreshStuckAfter else { return false }
        log(.lifecycle, "refresh_stuck", level: .error, ["step": refreshStep, "seconds": "\(Int(seconds))"])
        refreshing = nil
        return true
    }

    static let refreshStuckAfter: TimeInterval = 5 * 60

    private func startedRefresh(_ task: Task<Void, Never>) {
        refreshing = task
        refreshStarted = Date()
        refreshStep = "start"
    }

    /// Pull-to-refresh: waits for the phone's own data (sensors, the log, the plan), not the network. The backup,
    /// outbox and Claude passes carry on after the spinner stops.
    func pullToRefresh() async {
        guard refreshing == nil || abandonStuckRefresh() else { replan(); return }
        lastRefresh = Date()
        let local = Task { await runLocalRefresh(force: true) }
        let task = Task { await local.value; await runSlowRefresh(full: false) }
        startedRefresh(task)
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

    private func runRefresh(full: Bool, force: Bool) async {
        let started = Date()
        await runLocalRefresh(force: force)
        await runSlowRefresh(full: full)
        refreshStep = "done"
        log(.lifecycle, "refresh_done", level: .debug, ["full": "\(full)", "ms": "\(Int(Date().timeIntervalSince(started) * 1000))"])
    }

    private func runLocalRefresh(force: Bool) async {
        let now = Date()
        if UIApplication.shared.isProtectedDataAvailable && (force || now.timeIntervalSince(lastHealthRead) >= 900) {
            if state.integrations.health { lastHealthRead = now }
            refreshStep = "health"
            await syncHealth()
        }
        if force || now.timeIntervalSince(lastMotionRead) >= 900 {
            if state.integrations.motion { lastMotionRead = now }
            refreshStep = "motion"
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
        refreshStep = "log"
        await refreshLog(forceSensors: force)
        refreshStep = "learn"
        learnCapacities()
        learnAdherence()
        // v2.0 §5.1: an entry left running far past any plausible length is ended; the real end is asked once.
        stopRunaway()
        state.prune(now: Date())
        recordMissedBlocks()
        followTimeZone()
        commit(.replan)
        refreshStep = "metrics"
        await logDailyMetrics()
    }

    private func runSlowRefresh(full: Bool) async {
        // First, and in the background too: the laptop's time and the Board's notes shouldn't wait on a backup or Claude.
        refreshStep = "devices"
        await pullDevices()
        refreshStep = "backup"
        await backupIfDue()
        refreshStep = "outbox"
        if !state.outbox.items.isEmpty { await flushOutbox() }
        if full { await refreshRemote() } else { refreshStep = "taxonomy"; await taxonomyPass() }
    }

    /// The server half of a refresh (Claude passes, usage, leaderboards): slow, so pull-to-refresh doesn't wait for it.
    func refreshRemote() async {
        refreshStep = "remote: ping"
        serverOnline = await ClaudeClient.shared.ping()
        refreshStep = "remote: insights"
        await insightPass()
        refreshStep = "remote: refine"
        await refinePass()
        refreshStep = "remote: taxonomy"
        await taxonomyPass()
        refreshStep = "remote: usage"
        await refreshServerUsage()
        await refreshSubscription()
        refreshStep = "remote: leaderboards"
        await refreshLeaderboards()
    }

    /// What the laptop tracked and what was put on the Board.
    func pullDevices() async {
        devicesPulledAt = Date()
        await syncDesk()
        await refreshWhiteboard()
    }

    /// The app automations wake Productium all day: that's when the Board's notes and the laptop's time come in while
    /// it's closed, at most every 10 minutes.
    func pullInPassing() {
        guard state.onboarded, UIApplication.shared.applicationState != .active, refreshing == nil,
              Date().timeIntervalSince(devicesPulledAt) > 10 * 60 else { return }
        Task {
            // What isn't done when iOS's half minute is up is in the outbox or still on the server.
            let time = BackgroundTime("devices") { _ = AppModel.shared.saveNow() }
            await pullDevices()
            saveNow()
            time.end()
        }
    }

    var signatureExpiry: Date? { Signature.expiry }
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
