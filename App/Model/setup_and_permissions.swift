import Foundation
import UIKit
import UserNotifications
import ProductiumCore

// v1.6: setup problems on Today (E3, F1) and asking iOS again after a reinstall or restore.

extension AppModel {
    /// What's on but not working, not dismissed today.
    var setupProblems: [SetupProblem] {
        var x = SetupProblems.Input(now: Date())
        x.serverConnected = ClaudeClient.shared.serverConfigured
        x.serverBackupAt = ServerBackup.lastAt
        x.hasFolder = BackupService.hasFolder
        x.folderFailing = state.backup.failing
        x.locationWanted = state.integrations.location
        switch LocationService.shared.status {
        case .authorizedAlways: x.location = "always"
        case .authorizedWhenInUse: x.location = "whenInUse"
        case .denied, .restricted: x.location = "denied"
        default: x.location = "notDetermined"
        }
        x.notificationsWanted = state.integrations.notifications
        x.notificationsDenied = notificationsDenied
        x.appLiteralSeen = appLiteralSeen
        x.oldAutomationSeen = LocalStore.defaults.object(forKey: LocalStore.Key.oldScreenAutomation) as? Date
        x.categoryAutomationSeen = LocalStore.defaults.object(forKey: LocalStore.Key.categoryScreenAutomation) as? Date
        let dayAgo = Date().addingTimeInterval(-86400).timeIntervalSince1970
        x.oldAutomationRuns = (LocalStore.defaults.array(forKey: LocalStore.Key.oldScreenRuns) as? [Double] ?? []).filter { $0 > dayAgo }.count
        x.oldAutomationNames = (LocalStore.defaults.dictionary(forKey: LocalStore.Key.oldScreenNames) as? [String: Double] ?? [:])
            .filter { $0.value > dayAgo }.map(\.key)
        x.automationsHeard = automationsHeard
        x.laptopSeen = (LocalStore.defaults.object(forKey: LocalStore.Key.laptopSeen) as? Double).map(Date.init(timeIntervalSince1970:))
        return SetupProblems.showing(SetupProblems.find(x), dismissed: state.dismissed, today: DayKeys.key(Date(), cal))
    }

    /// `old`: the name of the old action that ran (nil for the per-kind ones).
    func noteScreenAutomation(old: String?) {
        let d = LocalStore.defaults
        d.set(Date(), forKey: old == nil ? LocalStore.Key.categoryScreenAutomation : LocalStore.Key.oldScreenAutomation)
        guard let old else { return }
        let now = Date().timeIntervalSince1970
        let runs = (d.array(forKey: LocalStore.Key.oldScreenRuns) as? [Double] ?? []).filter { $0 > now - 86400 }.suffix(200)
        d.set(Array(runs) + [now], forKey: LocalStore.Key.oldScreenRuns)
        var names = d.dictionary(forKey: LocalStore.Key.oldScreenNames) as? [String: Double] ?? [:]
        names[old] = now
        d.set(names, forKey: LocalStore.Key.oldScreenNames)
    }

    func dismissSetup(_ p: SetupProblem) {
        state.dismissed.insert(p.dismissKey(on: DayKeys.key(Date(), cal)))
        commit(.save)
    }

    func fix(_ p: SetupProblem) {
        switch p.fix {
        case .settings: if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        case .health: if let u = URL(string: "x-apple-health://") { UIApplication.shared.open(u) }
        case .shortcutsGuide: showShortcutsGuide = true
        case .backupSettings: deepLink = "productium://settings"
        case .board: deepLink = "productium://board"
        }
    }

    func checkNotificationsDenied() async {
        notificationsDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    /// F1: each integration that's on is checked against what iOS allows; anything this install never asked is asked.
    func checkPermissions() async {
        let n = await UNUserNotificationCenter.current().notificationSettings()
        notificationsDenied = n.authorizationStatus == .denied
        if state.integrations.notifications && n.authorizationStatus == .notDetermined {
            state.integrations.notifications = await NotificationService.requestAuthorization()
        }
        if state.integrations.location { LocationService.shared.requestAlways() }
        if state.integrations.health, await HealthService.shared.requestNeeded() {
            try? await HealthService.shared.requestAuthorization()
        }
        log(.lifecycle, "permissions", ["location": LocationService.shared.statusText, "notifications": "\(n.authorizationStatus.rawValue)"])
    }
}

extension AppModel {
    /// v2.1 §5: a trigger from a Shortcuts automation (`PhoneTriggerIntent`).
    func phoneTrigger(_ t: PhoneTrigger) {
        let now = Date(), d = LocalStore.defaults
        heard(t.title)
        if t == .chargerConnected {
            let times = (d.array(forKey: LocalStore.Key.chargingTimes) as? [Double] ?? []) + [now.timeIntervalSince1970]
            d.set(Array(times.suffix(40)), forKey: LocalStore.Key.chargingTimes)
        }
        let action = PhoneTriggers.action(t, now: now, plan: state.plan, running: running, tree: state.categories, calendar: cal)
        log(.intent, "phone_trigger", ["trigger": t.rawValue, "action": action.map { "\($0)" } ?? "none"])
        switch action {
        case .start(let title)?: start(title: title, source: "trigger")
        case .stop?: stopRunning(source: "trigger")
        case nil: break
        }
    }

    static let everyApp = "App Opened"

    func heard(_ automation: String) {
        var heard = LocalStore.defaults.dictionary(forKey: LocalStore.Key.automationsHeard) as? [String: Double] ?? [:]
        heard[automation] = Date().timeIntervalSince1970
        LocalStore.defaults.set(heard, forKey: LocalStore.Key.automationsHeard)
    }

    /// When each automation last ran: the app kinds' openings and the triggers.
    var automationsHeard: [String: Date] {
        let log = Friction.log
        var out = (LocalStore.defaults.dictionary(forKey: LocalStore.Key.automationsHeard) as? [String: Double] ?? [:])
            .mapValues { Date(timeIntervalSince1970: $0) }
        // One pair covers every app: a kind you haven't opened lately isn't an automation gone quiet.
        if out[Self.everyApp] == nil { for k in AppKind.allCases { if let at = log.lastHeard(k).opened { out[k.title] = at } } }
        return out
    }
}
