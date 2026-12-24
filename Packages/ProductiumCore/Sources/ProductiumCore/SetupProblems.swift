import Foundation

/// v1.6 E3 / F1: something that's on but isn't working (a permission iOS took away or never gave after a reinstall,
/// an automation sending "App"). Today shows them first in Heads Up, once a day each, with a way to fix it.
public struct SetupProblem: Hashable, Identifiable, Sendable {
    public enum Fix: String, Sendable { case settings, shortcutsGuide, health, backupSettings, board }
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
        /// v1.8: recovery is the keyed server copy; an export folder is optional.
        public var serverConnected = false
        public var serverBackupAt: Date?
        public var hasFolder = false
        /// The folder's last write failed (`BackupState.failing`): it doesn't count as a copy.
        public var folderFailing = false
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
        /// v2.1 §5: when each Shortcuts automation was last heard ("Scrolling", "Charger Connected").
        public var automationsHeard: [String: Date] = [:]
        /// When the server last heard from a paired laptop (it checks in every 5 minutes while it's on).
        public var laptopSeen: Date?
        public var now: Date
        public init(now: Date) { self.now = now }
    }

    /// Old automation runs in a day that mean some weren't replaced.
    public static let oldRunsToFlag = 5

    /// Days of silence from the laptop worth a card: fewer may be a weekend away, and more is a laptop you don't use.
    public static let laptopQuietDays = 3..<8

    public static func find(_ x: Input) -> [SetupProblem] {
        var out: [SetupProblem] = []
        if let message = Recovery.problem(serverConnected: x.serverConnected, serverAt: x.serverBackupAt,
                                          hasFolder: x.hasFolder && !x.folderFailing, now: x.now) {
            out.append(SetupProblem(id: "backups", title: "No Recent Backup Off This Phone", message: message,
                                    fix: .backupSettings, fixTitle: "Open Backup"))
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
        for (name, heard) in x.automationsHeard.sorted(by: { $0.key < $1.key })
            where x.now.timeIntervalSince(heard) >= PhoneTriggers.silentAfter {
            let days = Int(x.now.timeIntervalSince(heard) / 86400)
            out.append(SetupProblem(id: "silent.\(name)", title: "\(name) Automation Is Quiet",
                                    message: "It hasn't run in \(days) days. Check it's still on in Shortcuts → Automation.",
                                    fix: .shortcutsGuide, fixTitle: "Open the Guide"))
        }
        if let seen = x.laptopSeen, case let days = Int(x.now.timeIntervalSince(seen) / 86400), laptopQuietDays.contains(days) {
            out.append(SetupProblem(id: "laptop", title: "Your Laptop Went Quiet",
                                    message: "Nothing from it in \(days) days. If you've used it, open the Board there and run Track This Laptop again.",
                                    fix: .board, fixTitle: "Open Board"))
        }
        return out
    }

    /// The ones not dismissed today.
    public static func showing(_ all: [SetupProblem], dismissed: Set<String>, today: DayKey) -> [SetupProblem] {
        all.filter { !dismissed.contains($0.dismissKey(on: today)) }
    }
}

/// v1.8: whether the data can be recovered after an uninstall. The keyed server copy is the standard path.
public enum Recovery {
    /// A server copy older than this no longer counts as recoverable.
    public static let staleAfter: TimeInterval = 3 * 86400

    public enum Status: Equatable, Sendable { case current(Date), stale(Date), never, notConnected }

    public static func status(serverConnected: Bool, serverAt: Date?, now: Date) -> Status {
        guard serverConnected else { return .notConnected }
        guard let at = serverAt else { return .never }
        return now.timeIntervalSince(at) < staleAfter ? .current(at) : .stale(at)
    }

    /// Nil when a recent server copy or a working export folder exists.
    public static func problem(serverConnected: Bool, serverAt: Date?, hasFolder: Bool, now: Date) -> String? {
        guard !hasFolder else { return nil }
        switch status(serverConnected: serverConnected, serverAt: serverAt, now: now) {
        case .current: return nil
        case .notConnected: return "Add your Productium API key so a sealed copy is kept on the server."
        case .never: return "No copy has reached the Productium server yet. Open Backup and tap Back Up Now."
        case .stale: return "The last server copy is more than 3 days old. Open Backup and tap Back Up Now."
        }
    }
}
