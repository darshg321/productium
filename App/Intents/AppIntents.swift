import AppIntents
import ProductiumCore

struct TellProductiumIntent: AppIntent {
    static var title: LocalizedStringResource = "Tell Productium"
    static var description = IntentDescription("Add a deadline, check in, or log how you feel, in plain words.")
    @Parameter(title: "What's new?") var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppModel.shared.log(.intent, "TellProductiumIntent")
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "Nothing to send.") }
        let model = AppModel.shared
        let sent = await model.submit(t, source: .shortcut)
        let queued = model.state.outbox.items.contains { $0.text == t && $0.images == nil }
        let reply = sent ? model.state.conversation.turns.last?.reply ?? "Done."
            : queued ? AppModel.queuedReply : "Couldn't save your message."
        return .result(dialog: "\(reply)")
    }
}

// MARK: - v1.2 M1–M4: start and stop the time log from anywhere

/// A start button as Siri, Spotlight and Shortcuts see it. Anything typed works too ("Start Laundry").
struct ActivityEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Activity"
    static var defaultQuery = ActivityQuery()
    var id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct ActivityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ActivityEntity] { identifiers.map { ActivityEntity(id: $0) } }

    @MainActor
    func entities(matching string: String) async throws -> [ActivityEntity] {
        let mine = AppModel.shared.state.quickStarts.buttons.filter { !$0.removed && $0.title.localizedCaseInsensitiveContains(string) }
        return [ActivityEntity(id: string)] + mine.map { ActivityEntity(id: $0.title) }.filter { $0.id != string }
    }

    @MainActor
    func suggestedEntities() async throws -> [ActivityEntity] {
        AppModel.shared.startButtons().row.map { ActivityEntity(id: $0.title) }
    }
}

/// "Start Shower": an NFC sticker, the Action button, a Focus automation, Siri. Runs in the app, no screen needed.
struct StartActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start Activity"
    static var description = IntentDescription("Starts tracking something (a start button, a task, or any name). Use it from an NFC sticker, the Action button, or a Focus turning on.")
    @Parameter(title: "Activity") var activity: ActivityEntity

    init() {}
    init(_ title: String) { activity = ActivityEntity(id: title) }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppModel.shared.log(.intent, "StartActivityIntent", ["activity": activity.id])
        AppModel.shared.start(title: activity.id, source: "intent")
        return .result(dialog: "Started \(activity.id).")
    }
}

/// One NFC sticker on the shower door: the first tap starts Shower, the next stops it.
struct ToggleActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start or Stop Activity"
    static var description = IntentDescription("Stops it if it's what's running, otherwise starts it. One NFC sticker per thing.")
    @Parameter(title: "Activity") var activity: ActivityEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = AppModel.shared
        m.log(.intent, "ToggleActivityIntent", ["activity": activity.id])
        if ActivityToggle.ops(activity.id, running: m.running).first?.verb == .stop {
            m.stopRunning(source: "toggle")
            return .result(dialog: "Stopped \(activity.id).")
        }
        m.start(title: activity.id, source: "toggle")
        return .result(dialog: "Started \(activity.id).")
    }
}

/// N4: an alarm stopped (Productium's own alarm's Stop, or the Shortcuts "When alarm is stopped" automation).
struct AlarmStoppedIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Alarm Stopped"
    static var description = IntentDescription("Tells Productium when you turned your alarm off, so it knows when you woke up.")
    @Parameter(title: "When it rang") var ringAt: Date?

    init() {}
    init(ringAt: Date) { self.ringAt = ringAt }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.log(.intent, "AlarmStoppedIntent")
        AppModel.shared.alarmStopped(ringAt: ringAt)
        return .result()
    }
}

/// M4: donate what you start and stop, so iOS can suggest it on the Lock Screen and in Spotlight at the usual time.
enum Donations {
    static func started(_ title: String) {
        Task { _ = try? await IntentDonationManager.shared.donate(intent: StartActivityIntent(title)) }
    }
    static func stopped() {
        Task { _ = try? await IntentDonationManager.shared.donate(intent: StopActivityIntent()) }
    }
}

struct LogMoodIntent: AppIntent {
    static var title: LocalizedStringResource = "Log mood"
    @Parameter(title: "Mood (1–5)", inclusiveRange: (1, 5)) var mood: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppModel.shared.log(.intent, "LogMoodIntent")
        AppModel.shared.logMood(mood, energy: nil, note: nil)
        return .result(dialog: "Thanks. Today's plan has adjusted.")
    }
}

/// v1.7.4: the kinds of app the open / close automations report (Shortcut Input never passes the app's name).
enum AppKindEnum: String, AppEnum {
    case scrolling, messaging, video, games, other

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Kind of app"
    static var caseDisplayRepresentations: [AppKindEnum: DisplayRepresentation] = [
        .scrolling: "Scrolling", .messaging: "Messaging", .video: "Video", .games: "Games", .other: "Other Apps",
    ]

    var kind: AppKind { AppKind(rawValue: rawValue) ?? .other }
}

extension AppIntent {
    /// A scrolling app opened: its session starts and, when a pause is due, Productium comes forward with it (iOS 26;
    /// before that the automation opens productium://gap itself). Whether it paused.
    @MainActor
    func pause(_ app: String, kind: AppKind) async -> Bool {
        guard Friction.opened(app, kind: kind) else { return false }
        Friction.pausedAt = Date()
        if #available(iOS 26.0, *), systemContext.currentMode.canContinueInForeground {
            if (try? await continueInForeground(alwaysConfirm: false)) != nil {
                AppModel.shared.deepLink = "productium://gap"
            }
        }
        return true
    }
}

struct PauseBeforeScrollingIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause Before Scrolling"
    static var description = IntentDescription("Opens a short pause in Productium, unless you chose to continue in the last few minutes. Use it in an “App is opened” automation with your scrolling apps ticked. It also starts counting their time. Returns whether it paused.")
    @Parameter(title: "App", default: "Scrolling app") var app: String
    @Parameter(title: "Kind") var kind: AppKindEnum?

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        AppModel.shared.log(.intent, "PauseBeforeScrollingIntent", ["kind": kind?.rawValue ?? ""])
        AppModel.shared.noteScreenAutomation(old: kind == nil ? "Pause Before Scrolling (no kind)" : nil)
        defer { AppModel.shared.rebuildAppEntries() }
        return .result(value: await pause(app, kind: kind?.kind ?? .scrolling))
    }
}

struct ShouldPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Should I pause?"
    static var description = IntentDescription("True unless you chose to continue in the last few minutes. Use it with If and Open URLs (productium://gap) in an “App is opened” automation.")
    @Parameter(title: "App", default: "Scrolling app") var app: String

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        await AppModel.shared.log(.intent, "ShouldPauseIntent")
        await AppModel.shared.noteScreenAutomation(old: "Should I Pause?")
        let pause = Friction.opened(app, kind: .scrolling)
        await AppModel.shared.rebuildAppEntries()
        return .result(value: pause)
    }
}

struct ClosedDistractingAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Closed a Distracting App"
    /// Older: kept running for automations made with it, hidden from the action list (App Closed / App Opened replace it).
    static var isDiscoverable = false
    static var description = IntentDescription("Use it in an “App is closed” automation with the same apps as the pause, and in an “App is opened” automation for the other apps you use (Messages, Safari, Camera…): opening any other app ends the session. Productium counts the minutes and stops the check-ins.")
    @Parameter(title: "App (leave empty for “any”)") var app: String?

    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        await AppModel.shared.log(.intent, "ClosedDistractingAppIntent")
        await AppModel.shared.noteScreenAutomation(old: "Closed a Distracting App")
        let minutes = Friction.closed(app)
        await AppModel.shared.rebuildAppEntries()
        return .result(value: minutes)
    }
}

/// Screen time. On iOS 27.2 one automation covers every app: its App variable names the app, opened and closed (before,
/// only opened), so the kind is worked out here. Before that (v1.7.4) there's one automation per kind of app, its Kind
/// set; Kind used to default to Messaging, which is what an automation without a kind or a name still means.
struct AppOpenedIntent: AppIntent {
    static var title: LocalizedStringResource = "App Opened"
    static var description = IntentDescription("Use it in an “App is opened” automation with every app you want counted, and set App to the automation's App variable. Productium counts each app's time and fills in your day. On iOS 26 and earlier the automation can't name the app: make one per kind of app and set Kind.")
    @Parameter(title: "App") var app: String?
    @Parameter(title: "Kind (iOS 26 and earlier)") var kind: AppKindEnum?

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult {
        let model = AppModel.shared
        model.log(.intent, "AppOpenedIntent", ["kind": kind?.rawValue ?? "", "app": String((app ?? "").prefix(40))])
        model.noteScreenAutomation(old: nil)
        guard kind == nil, let name = AppKinds.realName(app) else {
            model.appOpened(kind?.kind ?? .messaging, app: app)
            return .result()
        }
        guard !name.lowercased().hasPrefix("productium") else { return .result() }
        let known = model.namedApp(name)
        if known.isScrolling, LocalStore.defaults.object(forKey: LocalStore.Key.pauseOnOpen) as? Bool ?? true {
            _ = await pause(name, kind: known)
            model.rebuildAppEntries()
        } else {
            model.appOpened(known, app: name)
        }
        return .result()
    }
}

struct AppClosedIntent: AppIntent {
    static var title: LocalizedStringResource = "App Closed"
    static var description = IntentDescription("Use it in an “App is closed” automation with the same apps as App Opened, and set App to the automation's App variable. Productium ends that app's session and stops the check-ins.")
    @Parameter(title: "App") var app: String?
    @Parameter(title: "Kind (iOS 26 and earlier)") var kind: AppKindEnum?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        AppModel.shared.log(.intent, "AppClosedIntent", ["kind": kind?.rawValue ?? "", "app": String((app ?? "").prefix(40))])
        AppModel.shared.noteScreenAutomation(old: nil)
        let name = kind == nil ? AppKinds.realName(app) : nil
        let minutes = name.map { Friction.closed($0) } ?? Friction.closed(kind?.kind ?? .messaging, app: app)
        AppModel.shared.rebuildAppEntries()
        AppModel.shared.pullInPassing()
        return .result(value: minutes)
    }
}

/// v1.3 "every app" (App = Shortcut Input). Shortcut Input never passes the name, so it's kept only for automations
/// that typed a real one; v1.7.4's App Opened replaces it.
struct OpenedAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Opened an App"
    /// Older: kept running for automations made with it, hidden from the action list (App Closed / App Opened replace it).
    static var isDiscoverable = false
    static var description = IntentDescription("Older: use App Opened instead. Logs the app named in App (Shortcut Input doesn't work).")
    @Parameter(title: "App") var app: String

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.log(.intent, "OpenedAppIntent", ["app": String(app.prefix(40))])
        AppModel.shared.noteScreenAutomation(old: "Opened an App")
        AppModel.shared.appOpened(app)
        return .result()
    }
}

enum StopSignal: String, AppEnum {
    case otherApp, charger, alarm, focus

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "What happened"
    static var caseDisplayRepresentations: [StopSignal: DisplayRepresentation] = [
        .otherApp: "Opened another app", .charger: "Charger connected", .alarm: "Alarm stopped", .focus: "A Focus turned on",
    ]

    var source: ScrollSession.EndSource { self == .otherApp ? .otherApp : .lockProxy }
}

struct StoppedScrollingIntent: AppIntent {
    static var title: LocalizedStringResource = "Probably Stopped Scrolling"
    static var description = IntentDescription("Ends a scrolling session that's still open. Use it in “Charger is connected”, “Alarm is stopped” and “Sleep/Work/Driving Focus turns on” automations.")
    @Parameter(title: "What happened", default: .charger) var signal: StopSignal

    func perform() async throws -> some IntentResult {
        await AppModel.shared.log(.intent, "StoppedScrollingIntent")
        Friction.ended(by: signal.source)
        await AppModel.shared.rebuildAppEntries()
        if signal == .charger {
            let d = LocalStore.defaults
            let times = (d.array(forKey: LocalStore.Key.chargingTimes) as? [Double] ?? []) + [Date().timeIntervalSince1970]
            d.set(Array(times.suffix(40)), forKey: LocalStore.Key.chargingTimes)
        }
        return .result()
    }
}

enum PlanMomentEnum: String, AppEnum {
    case focus, breakTime, busy, free, windDown, sleep

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Plan right now"
    static var caseDisplayRepresentations: [PlanMomentEnum: DisplayRepresentation] = [
        .focus: "Focus", .breakTime: "Break", .busy: "Busy", .free: "Free", .windDown: "Wind-down", .sleep: "Sleep",
    ]
}

struct CurrentPlanIntent: AppIntent {
    static var title: LocalizedStringResource = "What's the Plan Now?"
    static var description = IntentDescription("Returns Focus, Break, Busy, Free, Wind-down or Sleep, from today's plan.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<PlanMomentEnum> & ProvidesDialog {
        AppModel.shared.log(.intent, "CurrentPlanIntent")
        let m = AppModel.shared.state.plan.moment(at: Date())
        let value = PlanMomentEnum(rawValue: m.rawValue) ?? .free
        return .result(value: value, dialog: "\(m.title)")
    }
}

struct ScreensOffIntent: AppIntent {
    static var title: LocalizedStringResource = "Is It Screens-Off Time?"
    static var description = IntentDescription("True during wind-down and sleep in today's plan. Use it with If to turn on grayscale or log bedtime.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        AppModel.shared.log(.intent, "ScreensOffIntent")
        let m = AppModel.shared.state.plan.moment(at: Date())
        return .result(value: m == .windDown || m == .sleep)
    }
}

struct ProductiumShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TellProductiumIntent(), phrases: ["Tell \(.applicationName)", "Add to \(.applicationName)"],
                    shortTitle: "Tell Productium", systemImageName: "text.bubble")
        AppShortcut(intent: StartActivityIntent(), phrases: ["Start \(\.$activity) in \(.applicationName)",
                                                             "Track \(\.$activity) in \(.applicationName)"],
                    shortTitle: "Start Activity", systemImageName: "play.fill")
        AppShortcut(intent: StopActivityIntent(), phrases: ["Stop in \(.applicationName)", "I'm done in \(.applicationName)"],
                    shortTitle: "Stop Activity", systemImageName: "stop.fill")
        AppShortcut(intent: ToggleActivityIntent(), phrases: ["Toggle \(\.$activity) in \(.applicationName)"],
                    shortTitle: "Start or Stop", systemImageName: "playpause.fill")
        AppShortcut(intent: LogMoodIntent(), phrases: ["Log mood in \(.applicationName)"], shortTitle: "Log mood", systemImageName: "face.smiling")
        AppShortcut(intent: CurrentPlanIntent(), phrases: ["What's the plan in \(.applicationName)", "What should I do in \(.applicationName)"],
                    shortTitle: "Plan Now", systemImageName: "clock")
    }
}

/// Mirrors ProductiumCore's `PhoneTrigger` for Shortcuts.
enum PhoneTriggerEnum: String, AppEnum {
    case chargerConnected, sleepFocusOn, homeWiFi, schoolWiFi

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "What happened"
    static var caseDisplayRepresentations: [PhoneTriggerEnum: DisplayRepresentation] = [
        .chargerConnected: "Charger Connected", .sleepFocusOn: "Sleep Focus On", .homeWiFi: "Home Wi-Fi Joined",
        .schoolWiFi: "School Wi-Fi Joined",
    ]
}

/// v2.1 §2.2, §5: one automation per trigger. At night the charger and Sleep Focus start Sleep; joining home or school
/// Wi-Fi ends the trip. Runs without opening the app.
struct PhoneTriggerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Phone Trigger"
    static var description = IntentDescription("Use it in “Charger is connected”, “Sleep Focus turns on” and “Wi-Fi joins” automations (Run Immediately). At night the charger and Sleep Focus start Sleep; your home or school Wi-Fi ends the trip.")
    @Parameter(title: "What happened", default: .chargerConnected) var trigger: PhoneTriggerEnum

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.phoneTrigger(PhoneTrigger(rawValue: trigger.rawValue) ?? .chargerConnected)
        AppModel.shared.saveNow()
        return .result()
    }
}
