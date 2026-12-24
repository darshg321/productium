import Foundation

/// Where the app keeps its small settings and its files: the standard defaults and Application Support.
enum LocalStore {
    static var defaults: UserDefaults { .standard }

    static var containerURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support
    }

    enum Key {
        static let pendingDeepLink = "app.pendingDeepLink"
        static let frictionGraceUntil = "friction.graceUntil"
        static let scrollLog = "friction.scrollLog"
        static let scrollCheckIns = "friction.checkIns"
        static let scrollCheckInIndex = "friction.checkInIndex"
        /// When the charger was connected (from the "Probably Stopped Scrolling" automation), newest last; a sleep-start signal.
        static let chargingTimes = "sleep.chargingTimes"
        /// Set while the app is in front; still set at launch means the last run crashed or was killed frozen.
        static let runActive = "app.runActive"
        /// When "Opened an App" last sent the literal "App" (its App field isn't Shortcut Input).
        static let appLiteralAt = "apps.literalAt"
        static let setupVersion = "setup.version"
        /// v2.1 §10.2: the one-time Keep It Installed card on Today was dismissed.
        static let keepInstalledSeen = "setup.keepInstalledSeen"
        static let serverReset = "box.serverReset"
        /// Before 1.9, per-day scrolling pause counters; cleared at launch.
        static let oldPausesPrefix = "friction.pauses."
        static func commuteDeparture(_ place: String) -> String { "commute.departure.\(place)" }
        static let oldScreenAutomation = "screenTime.oldAutomation"
        static let categoryScreenAutomation = "screenTime.categoryAutomation"
        static let oldScreenRuns = "screenTime.oldRuns"
        static let oldScreenNames = "screenTime.oldNames"
        static let metricsDay = "metrics.day"
        static let serverBackupAt = "backup.serverAt"
        static let serverBackupError = "backup.serverError"
        static let serverBackupLastTry = "server.backup.lastTry"
        static func backupProposal(_ account: String) -> String { "backup.proposal.\(account)" }
        static let activityStartedAt = "now.activityStartedAt"
        static let aiProvider = "ai.provider"
        static let askedAlwaysLocation = "location.askedAlways"
        static let alarmLedger = "alarms.ledger"
        static let reminderList = "reminders.listId"
        static let latestRelease = "update.latestRelease"
        /// v2.1 §2.5: the last day whose unanswered gaps became their guess.
        static let deckGuessed = "deck.guessed"
        /// v2.1 §5: when each Shortcuts trigger last ran, by its title.
        static let automationsHeard = "automations.heard"
        /// v2.1 §3: the last laptop card pulled (`DeskCardList.cursor`).
        static let deskCursor = "desk.cursor"
        /// When the server last heard from a paired laptop.
        static let laptopSeen = "desk.laptopSeen"
        /// Board notes already in the Inbox whose answer the server doesn't have yet: their line, by note.
        static let boardNotes = "board.notes"
        /// Off: opening a scrolling app is counted without the pause (the one-pair automations of iOS 27.2).
        static let pauseOnOpen = "friction.pauseOnOpen"
        /// v2.1 §4.3: the last details answer pulled from the Board.
        static let detailsCursor = "desk.detailsCursor"
    }
}
