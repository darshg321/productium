import Foundation

/// v1.6 E3 / F1: something that's on but isn't working (a permission iOS took away or never gave after a reinstall,
/// an automation sending "App"). Today shows them first in Heads Up, once a day each, with a way to fix it.
public struct SetupProblem: Hashable, Identifiable, Sendable {
    public enum Fix: String, Sendable { case settings, shortcutsGuide, health, backupFolder }
    public var id: String
    public var title: String
    public var message: String
    public var fix: Fix
    public var fixTitle: String

    /// Dismissed for the day: the key in `AppState.dismissed`.
    public func dismissKey(on day: DayKey) -> String { "setup:\(id):\(day)" }
}

public enum SetupProblems {
    public struct Input: Sendable {
        public var localBackupsOnly = false
        public var locationWanted = false
        /// iOS's answer: "always", "whenInUse", "denied", "notDetermined".
        public var location = "notDetermined"
        public var notificationsWanted = false
        public var notificationsDenied = false
        /// When the old "Opened an App" automation last ran without an app's name.
        public var appLiteralSeen: Date?
        public var oldAutomationSeen: Date?
        public var categoryAutomationSeen: Date?
        /// v1.7.6: how often old automations ran in the last 24 h, and which ones.
        public var oldAutomationRuns = 0
        public var oldAutomationNames: [String] = []
        public var healthWanted = false
        /// Health reads have worked but found nothing measured in the last 3 days.
        public var healthEmpty = false
        public var now: Date
        public init(now: Date) { self.now = now }
    }

    /// Old automation runs in a day that mean some weren't replaced.
    public static let oldRunsToFlag = 5

    public static func find(_ x: Input) -> [SetupProblem] {
        var out: [SetupProblem] = []
        if x.localBackupsOnly {
            out.append(SetupProblem(id: "backups", title: "Backups Are Deleted If You Uninstall",
                                    message: "Your backup files are inside Productium. Pick a folder in iCloud Drive to keep them after an uninstall.",
                                    fix: .backupFolder, fixTitle: "Fix"))
        }
        if x.locationWanted && x.location == "denied" {
            out.append(SetupProblem(id: "location", title: "Location Is Off",
                                    message: "Places, leave reminders and arriving home need Location set to Always.",
                                    fix: .settings, fixTitle: "Open Settings"))
        } else if x.locationWanted && x.location == "whenInUse" {
            out.append(SetupProblem(id: "location", title: "Location Is While Using",
                                    message: "School, walks and leaving home can't be detected in the background. In Settings, tap Location → Always.",
                                    fix: .settings, fixTitle: "Open Settings"))
        }
        if x.notificationsWanted && x.notificationsDenied {
            out.append(SetupProblem(id: "notifications", title: "Notifications Are Off",
                                    message: "Session starts, bedtime and questions can't reach you.", fix: .settings, fixTitle: "Open Settings"))
        }
        // v1.7.6: half moved over still counts: old automations that keep running are shown even when new ones run too.
        if let seen = [x.oldAutomationSeen, x.appLiteralSeen].compactMap({ $0 }).max(),
           x.now.timeIntervalSince(seen) < 2 * 86400,
           x.now.timeIntervalSince(x.categoryAutomationSeen ?? .distantPast) >= 86400 || x.oldAutomationRuns >= oldRunsToFlag {
            let names = x.oldAutomationNames.isEmpty ? "" : " Still running: " + x.oldAutomationNames.sorted().joined(separator: ", ") + "."
            out.append(SetupProblem(id: "apps", title: "Your Screen Time Automations Are the Old Kind",
                                    message: "Replace the old open and close actions with the ones for each kind of app." + names,
                                    fix: .shortcutsGuide, fixTitle: "Fix"))
        }
        if x.healthWanted && x.healthEmpty {
            out.append(SetupProblem(id: "health", title: "Productium Can't Read Health",
                                    message: "Nothing came from Health for 3 days. In Health, tap your picture → Apps → Productium and turn everything on.",
                                    fix: .health, fixTitle: "Open Health"))
        }
        return out
    }

    /// The ones not dismissed today.
    public static func showing(_ all: [SetupProblem], dismissed: Set<String>, today: DayKey) -> [SetupProblem] {
        all.filter { !dismissed.contains($0.dismissKey(on: today)) }
    }
}
