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
