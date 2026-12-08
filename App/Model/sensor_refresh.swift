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
        log(.ai, "on_device_filed", ["title": e.title, "path": path])
        save()
    }

    // MARK: Screenshots (M5 / M6)

    /// A new screenshot, read on the phone. Screen Time: applied here, one receipt line; unreadable Screen Time: the box
    /// gets the image; homework-looking: offered as a task (Add sends it to the box).
    func screenshot(text: String, image: UIImage) {
        if let reading = ScreenOCR.parse(text),
           !reading.apps.isEmpty || reading.period == "week" || reading.pickups != nil || reading.notifications != nil {
            var me = aboutMe
            let r = BoxSideOps.apply([BoxOp(.screen_time, .add, BoxFields(screen: reading.box))], to: &state, aboutMe: &me, now: Date(), calendar: cal)
            log(.sensor, "screenshot_read", ["lines": r.lines.joined(separator: " | "), "problems": r.problems.joined(separator: " | ")])
            toast = "Read Screen Time from a screenshot" + (r.lines.first.map { ": \($0)" } ?? "")
            replan()
        } else if ScreenOCR.isScreenTime(text) || ScreenOCR.looksLikeAssignment(text) {
            guard let jpg = image.jpegData(compressionQuality: 0.7) else { return }
            let isScreen = ScreenOCR.isScreenTime(text)
            log(.sensor, "screenshot_offer", ["screenTime": "\(isScreen)"])
            if isScreen {
                Task { await submit("(A Screen Time screenshot the phone couldn't read.)",
                                    images: [AIImage(mediaType: "image/jpeg", base64: jpg.base64EncodedString())], source: .share) }
            } else {
                screenshotOffer = AIImage(mediaType: "image/jpeg", base64: jpg.base64EncodedString())
            }
        }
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
        save()
    }

    // MARK: The daily pipeline (called from refresh)

    func refreshLog(forceSensors: Bool = false) async {
        let now = Date()
        // B2: scroll sessions, places on entries, nights; H1: tasks past due end as dropped.
        let scrolled = rebuildAppEntries(save: false)
        let placed = EntryBuilder.places(&state.entries, visits: state.trace.visits, book: state.placeBook,
                                         since: now.addingTimeInterval(-3 * 86400), now: now, points: state.trace.points,
                                         home: state.places.first { $0.id == "home" }, tree: state.categories, calendar: cal)
        Task { await fillAddresses() }
        let named = state.placeBook.nameFromEntries(state.entries, tree: state.categories)
        mergeSameNamedPlaces()
        let expired = state.taskHistory.expire(state.items, entries: state.entries, now: now, calendar: cal)
        log(.log, "rebuild", level: .debug,
            ["scroll": "\(scrolled.count)", "placed": "\(placed)", "named": "\(named.count)", "expired": "\(expired.count)"])
        await runInferences(forceSensors: forceSensors)
        await ReminderService.shared.sync(self)
    }
}
