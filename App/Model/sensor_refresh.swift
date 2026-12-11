import Foundation
import SwiftUI
import UIKit
import ProductiumCore

extension AppModel {
    // MARK: M7: filing with Apple's on-device model when no rule fits

    func fileOnDevice(_ id: UUID) async {
        guard let e = state.entries.first(where: { $0.id == id }) else { return }
        let tree = state.categories
        let paths = tree.nodes.filter { !tree.isUnder($0.id, CategoryTree.school) }.map { tree.pathText($0.id) }
        guard let path = await OnDeviceModel.categorise(e.title, paths: paths),
              let node = tree.nodes.first(where: { tree.pathText($0.id) == path }),
              let i = state.entries.firstIndex(where: { $0.id == id }), state.entries[i].category == CategoryTree.other else { return }
        state.entries[i].category = node.id
        state.categoryRules.learn(e.title, node.id, byYou: false, at: Date())
        if let b = state.quickStarts.buttons.first(where: { $0.key == CategoryRules.key(e.title) }) {
            state.quickStarts.recategorise(b.id, to: node.id)
        }
        commit(.save, log: LogLine(.ai, "on_device_filed", ["title": e.title, "path": path]))
    }

    // MARK: Apps (the "Opened an App" / "Closed an App" automations)

    /// An app opened (any app, from the automation): its session starts, the log updates now, not at the next refresh.
    func appOpened(_ app: String) {
        let name = app.trimmingCharacters(in: .whitespacesAndNewlines)
        // Shortcut Input sends nothing or the word "App": the old every-app automation is still on (v1.7.4 replaces it).
        if AppKinds.isPlaceholder(name) {
            LocalStore.defaults.set(Date().timeIntervalSince1970, forKey: LocalStore.Key.appLiteralAt)
            return
        }
        guard !name.lowercased().hasPrefix("productium") else { return }
        ScrollingApps.register([(name, nil)], into: &state.scrollingApps)
        let scrolling = ScrollingApps.isScrolling(name, state.scrollingApps)
        Friction.update { $0.seen(name, at: Date(), scrolling: scrolling) }
        rebuildAppEntries()
    }

    /// When the old "Opened an App" automation last ran without an app's name: it should be deleted.
    var appLiteralSeen: Date? {
        let t = LocalStore.defaults.double(forKey: LocalStore.Key.appLiteralAt)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// v1.7.4: the "App Opened" automation for one kind of app.
    func appOpened(_ kind: AppKind, app: String?) {
        if let a = app?.trimmingCharacters(in: .whitespacesAndNewlines), !AppKinds.isPlaceholder(a), AppKind.named(a) == nil {
            if kind.isScrolling { ScrollingApps.register([(a, nil)], into: &state.scrollingApps) }
        }
        let wasScrolling = Friction.log.open?.isScrolling ?? false
        Friction.update { $0.opened(kind, app: app, at: Date()) }
        if wasScrolling && !kind.isScrolling { NotificationService.cancelScrollCheckIns() }
        rebuildAppEntries()
    }

    /// App sessions as sensor entries: Scrolling › the app, Messaging, or nothing (it still counts as screen time).
    /// Assumed until you say yes; what you track yourself wins over them.
    @discardableResult
    func rebuildAppEntries(save shouldSave: Bool = true) -> [UUID] {
        let now = Date()
        var tree = state.categories
        let list = state.scrollingApps, rules = state.categoryRules
        var entries = state.entries
        let ids = EntryBuilder.apps(Friction.log.sessions, entries: &entries, now: now, since: now.addingTimeInterval(-3 * 86400)) {
            AppKinds.category(for: $0.app, list: list, rules: rules, tree: &tree, pausedApp: $0.scrolling == nil, kind: $0.kind)
        }
        EntryBuilder.mergeScrolling(&entries, tree: tree)
        if tree != state.categories { state.categories = tree }
        if entries != state.entries { state.entries = entries }
        if shouldSave { save() }
        return ids
    }

    /// Today's minutes per app from the automations (every app once "Opened an App" is set up).
    func appMinutesToday() -> [(app: String, minutes: Int)] {
        Friction.log.minutes(on: Date(), calendar: cal).filter { $0.value > 0 }.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    func appKind(_ app: String) -> CategoryID? {
        if let k = AppKind.named(app) ?? Friction.log.sessions.last(where: { $0.app.plainKey == app.plainKey && $0.kind != nil })?.kind {
            return k.isScrolling ? CategoryTree.scrolling : k == .messaging ? CategoryTree.messaging : nil
        }
        if ScrollingApps.isScrolling(app, state.scrollingApps) { return CategoryTree.scrolling }
        return AppKinds.isMessaging(app) ? CategoryTree.messaging : nil
    }

    func setScrollingApps(_ ticked: Set<String>) {
        for app in ScrollingApps.common { state.scrollingApps[app] = ticked.contains(app) }
        for app in ticked { state.scrollingApps[app] = true }
        state.screen = state.screen.map { $0.recomputed(state.scrollingApps) }
        state.screenAverages = state.screenAverages.map { $0.recomputed(state.scrollingApps) }
        commit(.save)
    }

    // MARK: The daily pipeline (called from refresh)

    func refreshLog(forceSensors: Bool = false) async {
        let now = Date()
        // B2: scroll sessions, places on entries, nights; H1: tasks past due end as dropped.
        let scrolled = rebuildAppEntries(save: false)
        let placed = EntryBuilder.places(&state.entries, visits: state.trace.visits, book: state.placeBook,
                                         since: now.addingTimeInterval(-3 * 86400), now: now, points: state.trace.points,
                                         home: state.savedHome, tree: state.categories, calendar: cal)
        Task { await fillAddresses() }
        let named = state.placeBook.nameFromEntries(state.entries, tree: state.categories)
        mergeSameNamedPlaces()
        let expired = state.taskHistory.expire(state.items, entries: state.entries, now: now, calendar: cal)
        log(.log, "rebuild", level: .debug,
            ["scroll": "\(scrolled.count)", "placed": "\(placed)", "named": "\(named.count)", "expired": "\(expired.count)"])
        await runInferences(forceSensors: forceSensors)
        await ReminderService.shared.sync(self)
    }

    /// A saved region's enter / exit is a visit's arrival / departure (Part E: places are visits, not check-ins).
    func handleGeofence(_ place: String, entered: Bool) {
        log(.sensor, "geofence", ["place": place, "entered": "\(entered)"])
        guard let p = state.places.first(where: { $0.id == place }) else { return }
        if entered {
            noteVisit(PlaceVisit(latitude: p.latitude, longitude: p.longitude, arrival: Date()))
        } else if let v = state.trace.visits.last(where: { $0.departure == nil
            && PlaceTime.distance($0.latitude, $0.longitude, p.latitude, p.longitude) < max(150, p.radius) }) {
            var closed = v
            closed.departure = Date()
            noteVisit(closed)
        }
        if place == "home" || place == "school" {
            let now = Date()
            if entered {
                recordSchoolArrival(place, at: now)
            } else {
                LocalStore.defaults.set(now.timeIntervalSince1970, forKey: LocalStore.Key.commuteDeparture(place))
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

    func syncHealth() async {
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

    func syncMotion() async {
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

    var healthStatus: HealthStatus {
        HealthStatus.resolve(wantsHealth: state.integrations.health, requestNeeded: state.integrations.healthNeedsRequest,
                             days: state.health)
    }

    func estimateSleep() {
        let today = cal.startOfDay(for: Date())
        let days = (0..<14).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        let pickups = SleepMarkers.firstPickups(state.screen, calendar: cal)
        let plugs = (LocalStore.defaults.array(forKey: LocalStore.Key.chargingTimes) as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }
        let charging = SleepMarkers.charging(plugs, days: days, calendar: cal)
        state.health = SleepEstimator.fill(state.health, days: days, markers: recentCheckIns(), motion: state.motion,
                                           phoneUse: phoneUse, sleepNeedMinutes: state.prefs.sleepNeedMinutes, calendar: cal,
                                           firstPickups: pickups, charging: charging, awake: trackedEnds,
                                           yours: SleepEstimator.yours(state.entries, calendar: cal, now: Date()))
        // A5 / B2: nights (measured or estimated) and naps are Sleep entries in the log.
        let written = EntryBuilder.sleep(state.health, entries: &state.entries, now: Date(), calendar: cal)
        if !written.isEmpty { log(.health, "sleep_entries", level: .debug, ["count": "\(written.count)"]) }
    }

    func syncCalendar() {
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
                insertNew(cand)
            }
        }
    }

    func syncScreen() {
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

    func setScrolling(_ app: String, _ on: Bool) {
        state.scrollingApps[app] = on
        state.screen = state.screen.map { $0.recomputed(state.scrollingApps) }
        state.screenAverages = state.screenAverages.map { $0.recomputed(state.scrollingApps) }
        rebuildAppEntries(save: false)
        commit(.replan)
    }

    /// F4: with Location only While Using there are no visits, so a fix each time the app comes to the front (at most
    /// every 10 min) goes in the trace; a finished stay of 20 min or more becomes a visit, and places follow.
    func foregroundFix() {
        guard state.integrations.location, LocationService.shared.status == .authorizedWhenInUse,
              Date().timeIntervalSince(state.trace.points.last?.at ?? .distantPast) > 10 * 60 else { return }
        Task {
            guard let loc = await LocationService.shared.currentLocation() else { return }
            state.trace.add(TracePoint(at: Date(), latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                                       accuracy: loc.horizontalAccuracy))
            let last = state.trace.points.last?.at
            for v in state.trace.stays(since: Date().addingTimeInterval(-12 * 3600)) where v.departure != last
                && !state.trace.visits.contains(where: { abs($0.arrival.timeIntervalSince(v.arrival)) < 60 }) {
                noteVisit(v)
            }
            commit(.save)
        }
    }
}
