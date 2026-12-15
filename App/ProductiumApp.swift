import SwiftUI
import UserNotifications
import ProductiumCore

@main
struct ProductiumApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.deepLink = AppInfo.normalised($0) }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    model.releaseCaches()
                }
                .task(id: phase) {
                    guard phase == .active else { return }
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                    model.syncNowActivity()
                }
                .task(id: model.serverReset) {
                    guard let reset = model.activeServerReset else { return }
                    do { try await Task.sleep(for: .seconds(max(0, reset.timeIntervalSinceNow))) } catch { return }
                    guard phase == .active else { return }
                    await model.flushOutbox()
                }
        }
        .onChange(of: phase) { _, p in
            if p == .active {
                model.foreground()
                if model.state.onboarded { Task { await model.refreshWhiteboard() } }
            }
            if p == .inactive { model.syncNowActivity() }
            if p == .background {
                BackgroundRefresh.schedule(outboxAt: model.activeServerReset)
                model.saveNow()
                LocalStore.defaults.set(false, forKey: LocalStore.Key.runActive)
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BackgroundRefresh.register {
            await AppModel.shared.refresh(full: false)
        }
        BackgroundRefresh.schedule()
        Task { @MainActor in AppModel.shared.launch() }
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let r = NotificationReply(response)
        await MainActor.run {
            AppModel.shared.log(.notification, "answered", ["action": r.actionId, "id": r.id, "kind": r.kind ?? "",
                                                            "typed": r.text.isEmpty ? "" : "\(r.text.count) chars"].filter { !$0.value.isEmpty })
            Self.handle(r)
            AppModel.shared.saveNow()
        }
        guard !r.text.isEmpty, r.action?.isQuestion != true else { return }
        await Self.submitTyped(r)
        await MainActor.run { _ = AppModel.shared.saveNow() }
    }

    @MainActor private static func handle(_ r: NotificationReply) {
        let model = AppModel.shared
        guard let action = r.action else {
            if r.actionId == UNNotificationDefaultActionIdentifier, let link = r.deeplink { model.deepLink = link }
            return
        }
        switch action {
        case .focusStart: if let id = r.blockId { model.startFocus(blockId: id) } else { model.startNowOrNext() }
        case .focusSnooze: if let id = r.blockId { model.snooze(blockId: id) }
        case .notToday: if let id = r.blockId { model.notToday(blockId: id) }
        case .scrollGap: scrolledToSomethingBetter(model)
        case .scrollYes: Friction.answered(stillScrolling: true)
        case .scrollStop: Friction.answered(stillScrolling: false)
        case .itemDone: if let id = r.itemId { model.complete(id) }
        case .endTomorrow: if let id = r.itemId { model.finishTomorrow(id) }
        case .itemFocus: startItem(r.itemId, model)
        case .runPause: model.pauseRunning(source: "notification")
        case .sleepYes: if let w = r.window { model.confirmSleep(w) }
        case .mood(let m): model.logMood(m, energy: nil, note: nil)
        case .feel(let q): model.logMood(q)
        case .check(let i):
            if let c = model.openCheck ?? model.state.checks.last, c.choices.indices.contains(i) { model.answerCheck(c.choices[i]) }
        case .track(let i): startTracked(i, r, model)
        case .questionYes, .questionSick, .questionNoSchool, .questionSkipped, .questionReply:
            model.answerQuestion(action, id: r.id, text: r.text)
        case .reply, .trackReply, .sleepReply: break
        }
    }

    @MainActor private static func scrolledToSomethingBetter(_ model: AppModel) {
        Friction.answered(stillScrolling: false)
        model.deepLink = "productium://today"
    }

    @MainActor private static func startItem(_ itemId: UUID?, _ model: AppModel) {
        if let id = itemId, let item = model.state.items.first(where: { $0.id == id }) { model.startTask(item) }
    }

    /// A start button on "What are you up to?": now, or the past stretch it asked about.
    @MainActor private static func startTracked(_ i: Int, _ r: NotificationReply, _ model: AppModel) {
        guard i >= 0, i < r.titles.count else { return }
        if let w = r.window, r.kind == NudgeKind.untracked.rawValue, r.id == "track.past" {
            model.logStretch(r.titles[i], w)
        } else {
            model.start(title: r.titles[i], at: r.window.map { max($0.start, Date().addingTimeInterval(-3600)) }, source: "prompt")
        }
    }

    /// Text typed into a notification goes to the box, with what was asked as context.
    private static func submitTyped(_ r: NotificationReply) async {
        switch r.action {
        case .sleepReply?:
            await MainActor.run { _ = r.window.map { AppModel.shared.state.prompts.sleepAnswered.insert(DayKeys.key($0.end, AppModel.shared.cal)) } }
            await AppModel.shared.submit("I slept \(r.text)", source: .notification, context: r.question)
        case .trackReply?:
            let what = r.window.map { w in "\(r.question ?? "What were you doing") (\(w.start.hm)–\(min(w.end, Date()).hm))" } ?? r.question
            await AppModel.shared.submit(r.text, source: .notification, context: what)
        default:
            await AppModel.shared.submit(r.text, source: .notification, context: r.question)
        }
    }
}

/// What a notification answer carries, read once off the response.
private struct NotificationReply: Sendable {
    let actionId: String
    let action: NotificationAction?
    /// The request's identifier.
    let id: String
    let text: String
    let window: DateInterval?
    let question: String?
    let kind: String?
    let blockId: UUID?
    let itemId: UUID?
    let deeplink: String?
    /// The start buttons offered on "What are you up to?".
    let titles: [String]

    init(_ response: UNNotificationResponse) {
        let info = response.notification.request.content.userInfo
        actionId = response.actionIdentifier
        action = NotificationAction(id: actionId)
        id = response.notification.request.identifier
        text = (response as? UNTextInputNotificationResponse)?.userText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let s = info["start"] as? Double, let e = info["end"] as? Double, e > s {
            window = DateInterval(start: Date(timeIntervalSince1970: s), end: Date(timeIntervalSince1970: e))
        } else {
            window = nil
        }
        question = info["question"] as? String
        kind = info["kind"] as? String
        blockId = (info["blockId"] as? String).flatMap(UUID.init(uuidString:))
        itemId = (info["itemId"] as? String).flatMap(UUID.init(uuidString:))
        deeplink = info["deeplink"] as? String
        titles = info["actions"] as? [String] ?? []
    }
}
