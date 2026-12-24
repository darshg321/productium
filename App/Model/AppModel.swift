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
    /// Each group's last fetched live day, and when your name was last sent to it.
    var groupBoards: [String: GroupActivityBoard] = [:]
    @ObservationIgnored var groupPostedAt: [String: (post: BoardPost, at: Date)] = [:]
    var groupQuests: [String: GroupQuest] = [:]
    /// v2.1 §6.4: this week's friend quest per group.
    var friendQuests: [String: FriendQuest] = [:]
    /// v1.8: tasks you said Not Now to on Today (cleared at midnight), and today's last material plan change.
    var skippedNext: (day: Date, ids: Set<UUID>) = (.distantPast, [])
    var planChanges: (at: Date, lines: [String])?
    /// Dev test runner: the card id a screen should scroll to (`scroll <card>`).
    var scrollTarget: String?
    // 6: v2.1's four-screen setup; people already set up see its last screen (widgets, autopilot, the laptop) once.
    static let setupVersion = 6
    var setupDone = LocalStore.defaults.integer(forKey: LocalStore.Key.setupVersion)
    /// v1.8: setup only reopens when an update adds setup pages, not on every release.
    var needsSetup: Bool { setupDone < Self.setupVersion }

    func finishSetup() {
        setupDone = Self.setupVersion
        LocalStore.defaults.set(setupDone, forKey: LocalStore.Key.setupVersion)
    }

    /// v1.6 F1: iOS said no to notifications (checked at launch and in front).
    var notificationsDenied = false
    /// v1.6 G10: why the last box message didn't go out (kept on its outbox item).
    var lastDumpError: String?
    var serverReset: Date? = LocalStore.defaults.object(forKey: LocalStore.Key.serverReset) as? Date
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
    var busy: Set<BusyJob> = []
    /// v1.8: where the last Box message is: saved, being read, waiting on a choice, done or failed.
    enum BoxPhase: Equatable { case saved, working, needsChoice, done(String), failed(String) }
    var boxPhase: BoxPhase?
    /// v2.0 §5.5: the message just sent, shown at once, and the reply's words as they arrive.
    /// v2.0: Close the Day is open (the evening card, or its notification).
    var showCloseDay = false
    /// v2.1 §11.2: the Voice widget or control asked to start listening (productium://voice).
    var voiceRequested = false
    /// The test runner's Dynamic Type (`textsize largest`); nil: the phone's own.
    var testTextSize: DynamicTypeSize?
    /// The test runner's onboarding page (`setup N`).
    var testSetupPage: Int?
    /// The Board's page: nil until it opens, then "loading", "ready" or "error: …" (the test runner's `board` waits on it).
    var boardStatus: String?
    var boxEcho: String?
    var boxStream: String?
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
    var callLogRevision = 0
    @ObservationIgnored var lastBoxCall: (id: UUID, at: Date, ok: Bool)?
    var aboutMe: AboutMe {
        didSet { AboutMeStore.save(aboutMe) }
    }
    var deepLink: String?
    var questionReplyID: String?
    /// The phone's calendar now: plans follow the current time zone (`followTimeZone`).
    nonisolated var cal: Calendar { Calendar.current }
    @ObservationIgnored var saveTask: Task<Void, Never>?
    @ObservationIgnored var lastRefresh: Date = .distantPast
    @ObservationIgnored var refreshing: Task<Void, Never>?
    /// When `refreshing` began and the step it's on, for `refresh_stuck`.
    @ObservationIgnored var refreshStarted = Date.distantPast
    @ObservationIgnored var refreshStep = ""
    @ObservationIgnored var memoInputs: MemoInputs?
    @ObservationIgnored var memoRevision = 0
    @ObservationIgnored var memos: [String: (key: MemoKey, value: Any)] = [:]
    var ringResults: [DayKey: (key: MemoKey, value: DayRings)] = [:]
    @ObservationIgnored var ringRequests: [DayKey: MemoKey] = [:]
    @ObservationIgnored var lastHealthRead = Date.distantPast
    @ObservationIgnored var lastMotionRead = Date.distantPast
    @ObservationIgnored var lastCalendarRead = Date.distantPast
    @ObservationIgnored var inferenceSteps: (at: Date, values: [StepBucket]) = (.distantPast, [])
    @ObservationIgnored var inferenceWorkouts: (at: Date, values: [WorkoutSample]) = (.distantPast, [])
    @ObservationIgnored var lastPlanInput: Int?
    /// What `applyPlanEffects` last handed to iOS (0: cleared because notifications are off).
    @ObservationIgnored var lastScheduled: Int?
    @ObservationIgnored var lastEffects: Int?
    @ObservationIgnored var lastLocationNeed: LocationNeed?
    var whiteboardPending: [WhiteboardRequest] = []
    var whiteboardBoard: String?
    var whiteboardSyncing = false
    /// A note arrived while the Board was syncing: sync once more after.
    @ObservationIgnored var whiteboardAgain = false
    @ObservationIgnored var devicesPulledAt = Date.distantPast
    var whiteboardError = false
    @ObservationIgnored var perfLogged: [String: Date] = [:]

    @ObservationIgnored var draftImageCache: [String: (UIImage, AIImage)] = [:]

    /// The celebration being shown now (cleared by `RootView` after a few seconds).
    var rewardMoment: LevelMoment?
    var pendingReward: LevelMoment?

    // MARK: The box (O6)

    var undoTurnId: UUID?
    /// v2.0 §5.3: entries the last turn made that look like an open task ("Count toward …?").
    var taskLinks: [TaskLinkSuggestion] = []
    @ObservationIgnored var undoReceipt: BoxReceipt?
    @ObservationIgnored var undoSide: SideSnapshot?

    /// What the side ops (`BoxSideOps`) can change; the receipt covers the rest.
    struct SideSnapshot {
        var moods: [MoodEntry], screen: [ScreenDay], screenAverages: [ScreenDay], scrollingApps: [String: Bool]
        var prefs: Preferences, policy: BehaviourPolicy, aboutMe: AboutMe, quickStarts: QuickStarts
    }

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
}
