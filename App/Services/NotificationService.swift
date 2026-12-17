import Foundation
import UserNotifications
import ProductiumCore

enum NotificationService {
    static let scrollCategory = NotificationCategory.scroll.rawValue
    /// N7: a plan-vs-reality question ("You're home, but school's on until 3") has its own fixed answers.
    static let planQuestionCategory = "QUESTION_PLAN"

    /// The last start buttons offered on "What are you up to?" (its actions are re-registered with them).
    private static var buttons: [String] = []
    /// v2.1 §11.1: today's reality check answers (`AppModel.realityCheckNudge`), registered with the rest.
    static var checkChoices: [String] = []

    /// Categories, with the current top start buttons as the untracked prompt's one-tap answers (A8: every question
    /// has a text field *and* one-tap answers).
    static func register(buttons new: [String]? = nil) {
        if let new { buttons = Array(new.prefix(3)) }
        func a(_ action: NotificationAction, _ title: String, _ symbol: String? = nil, foreground: Bool = false,
               destructive: Bool = false) -> UNNotificationAction {
            var o: UNNotificationActionOptions = []
            if foreground { o.insert(.foreground) }
            if destructive { o.insert(.destructive) }
            return UNNotificationAction(identifier: action.id, title: title, options: o,
                                        icon: symbol.map { UNNotificationActionIcon(systemImageName: $0) })
        }
        func text(_ action: NotificationAction, _ title: String, _ placeholder: String) -> UNTextInputNotificationAction {
            UNTextInputNotificationAction(identifier: action.id, title: title, options: [], textInputButtonTitle: "Send",
                                          textInputPlaceholder: placeholder)
        }
        func cat(_ c: NotificationCategory, _ actions: [UNNotificationAction]) -> UNNotificationCategory {
            UNNotificationCategory(identifier: c.rawValue, actions: actions, intentIdentifiers: [], options: [])
        }
        let start = cat(.start, [a(.focusStart, "Start", "play.fill"), a(.focusSnooze, "10 Min Later", "clock.arrow.circlepath"),
                                  a(.notToday, "Not Today", "arrow.uturn.forward", destructive: true)])
        let lead = cat(.lead, [a(.focusStart, "Start Now", "play.fill")])
        let checkIn = cat(.checkIn, [text(.reply, "Reply", "e.g. good day, bio quiz thursday"), a(.mood(5), "😊 Good"),
                                     a(.mood(3), "😐 Okay"), a(.mood(1), "😔 Rough")])
        let scroll = cat(.scroll, [a(.scrollYes, "Yes"), a(.scrollStop, "No, I Stopped"), a(.scrollGap, "Something Better", foreground: true)])
        let deadline = cat(.deadline, [a(.itemFocus, "Start It Now", "play.fill"), a(.itemDone, "It's Done", "checkmark")])
        let untracked = cat(.untracked, buttons.enumerated().map { a(.track($0.offset), $0.element) }
                            + [text(.trackReply, "Something Else", "e.g. gym with Sam, homework")])
        let sleep = cat(.sleepConfirm, [a(.sleepYes, "Yes"), text(.sleepReply, "Change", "e.g. 11:40 to 7:10")])
        let question = cat(.question, [a(.questionYes, "Yes"), text(.questionReply, "Something Else", "What happened?")])
        let planQ = UNNotificationCategory(identifier: planQuestionCategory, actions: [
            a(.questionSick, "Sick"), a(.questionNoSchool, "No School Today"), a(.questionSkipped, "Skipped"),
            text(.questionReply, "Something Else", "What happened?"),
        ], intentIdentifiers: [], options: [])
        let end = cat(.sessionEnd, [a(.runPause, "Pause", "pause.fill"),
                                    a(.endTomorrow, "Finish Tomorrow", "arrow.uturn.forward"), a(.itemDone, "It's Done", "checkmark")])
        let morning = cat(.morning, MoodQuadrant.allCases.map { a(.feel($0), "\($0.emoji) \($0.title)") })
        let check = cat(.realityCheck, checkChoices.enumerated().map { a(.check($0.offset), $0.element) })
        UNUserNotificationCenter.current().setNotificationCategories([start, lead, checkIn, scroll, deadline, untracked, sleep,
                                                                      question, planQ, end, morning, check])
    }

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// The last replace still running: replaces go one at a time, so an older one can't leave a stale nudge behind.
    @MainActor private static var replacing: Task<Void, Never>?

    @MainActor private static func replace(_ remove: @escaping (String) -> Bool, with nudges: [PlannedNudge]) {
        let previous = replacing
        replacing = Task {
            await previous?.value
            let center = UNUserNotificationCenter.current()
            let ours = await center.pendingNotificationRequests().map(\.identifier).filter(remove)
            center.removePendingNotificationRequests(withIdentifiers: ours)
            for n in nudges { add(center, n.id, content(n), at: n.at, silent: n.silent) }
        }
    }

    /// Replaces everything Productium scheduled (plan nudges, tracking prompts, intentions).
    @MainActor static func schedule(_ nudges: [PlannedNudge], quietWhileWorking: Bool = false) {
        replace({ id in NudgeID.ownedPrefixes.contains { id.hasPrefix($0) } || (quietWhileWorking && id.hasPrefix("snooze.")) },
                with: nudges)
    }

    /// Notifications turned off in Settings: nothing of ours stays scheduled.
    @MainActor static func clearScheduled() {
        replace({ id in (NudgeID.ownedPrefixes + ["snooze.", "scroll.", "house."]).contains { id.hasPrefix($0) } }, with: [])
    }

    static func content(_ n: PlannedNudge) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.body = n.body
        var info: [String: Any] = ["kind": n.kind.rawValue, "question": n.title]
        if let b = n.blockId { info["blockId"] = b.uuidString }
        if let i = n.itemId { info["itemId"] = i.uuidString }
        if let d = n.deeplink { info["deeplink"] = d }
        if let w = n.window { info["start"] = w.start.timeIntervalSince1970; info["end"] = w.end.timeIntervalSince1970 }
        if !n.actions.isEmpty { info["actions"] = n.actions }
        c.userInfo = info
        if let cat = n.kind.category { c.categoryIdentifier = cat.rawValue }
        if n.kind == .question, n.id.hasPrefix("track.qplan.") { c.categoryIdentifier = planQuestionCategory }
        if let b = n.blockId { c.threadIdentifier = b.uuidString }
        c.interruptionLevel = n.silent ? .passive : .active
        c.relevanceScore = n.urgent ? 0.9 : 0.4
        return c
    }

    /// A quiet answer to a reply typed into a notification (A9): what was logged, or that it's saved for later.
    static func receipt(_ title: String, body: String?) {
        let c = UNMutableNotificationContent()
        c.title = title
        if let body { c.body = body }
        c.interruptionLevel = .passive
        c.threadIdentifier = "receipts"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "receipt.\(UUID().uuidString)", content: c, trigger: nil))
    }

    /// Drops delivered tracking prompts (after an answer, a start or a stop).
    static func clearDelivered(prefixes: [String]) {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let ids = delivered.map(\.request.identifier).filter { id in prefixes.contains { id.hasPrefix($0) } }
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    static func snooze(blockId: UUID, title: String, minutes: Int = 10) {
        let center = UNUserNotificationCenter.current()
        cancel(blockId: blockId)
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = "Snoozed. Start now, or tap Can't Today and it moves to a better slot."
        c.categoryIdentifier = NotificationCategory.start.rawValue
        c.userInfo = ["blockId": blockId.uuidString, "deeplink": "productium://now", "kind": "snooze"]
        c.threadIdentifier = blockId.uuidString
        c.interruptionLevel = .active
        add(center, "snooze.\(blockId)", c, at: Date().addingTimeInterval(Double(minutes) * 60))
    }

    static func cancel(blockId: UUID) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let ids = pending.map(\.identifier).filter {
                $0 == "plan.lead.\(blockId)" || $0 == "plan.start.\(blockId)" || $0.hasPrefix("plan.follow.\(blockId)")
                    || $0 == "snooze.\(blockId)"
            }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
        center.getDeliveredNotifications { delivered in
            let ids = delivered.filter { ($0.request.content.userInfo["blockId"] as? String) == blockId.uuidString }
                .map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    static func scheduleScrollCheckIn(after minutes: Int, total: Int, last: Bool) {
        let center = UNUserNotificationCenter.current()
        cancelScrollCheckIns()
        let c = UNMutableNotificationContent()
        c.title = last ? "\(total) minutes. Time to stop?" : "\(total) minutes in. Still scrolling?"
        c.body = last ? "Close the app now and the evening is still yours."
                      : "Tap Yes or No, I Stopped, so Productium counts it right. Something short beats it."
        c.categoryIdentifier = scrollCategory
        c.threadIdentifier = "scroll"
        c.userInfo = ["deeplink": "productium://gap", "kind": "scroll"]
        c.interruptionLevel = .active
        add(center, "scroll.0", c, at: Date().addingTimeInterval(Double(minutes) * 60))
    }

    static func cancelScrollCheckIns() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: (0..<4).map { "scroll.\($0)" })
    }

    /// The weekly Screen Time screenshot reminder is retired; one an older build scheduled is removed.
    static func scheduleHousekeeping() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["house.screenshot"])
    }

    private static func add(_ center: UNUserNotificationCenter, _ id: String, _ content: UNMutableNotificationContent, at date: Date,
                            silent: Bool = false) {
        content.sound = silent ? nil : .default
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        // The zone the plan was made in: after a zone change it still fires at the same moment (then it's replanned).
        comps.timeZone = cal.timeZone
        center.add(UNNotificationRequest(identifier: id, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }

    /// v2.0 §5.10: a group member's nudge: their name and the line they wrote.
    static func groupNudge(from name: String, text: String, group: String, id: String) {
        let c = UNMutableNotificationContent()
        c.title = name
        c.subtitle = group
        c.body = text
        c.sound = .default
        c.threadIdentifier = "group"
        c.userInfo = ["deeplink": "productium://group"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    static func notify(_ title: String, _ body: String, deeplink: String? = nil, blockId: UUID? = nil) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        var info: [String: String] = [:]
        if let deeplink { info["deeplink"] = deeplink }
        if let blockId { info["blockId"] = blockId.uuidString; c.categoryIdentifier = NotificationCategory.start.rawValue }
        c.userInfo = info
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
