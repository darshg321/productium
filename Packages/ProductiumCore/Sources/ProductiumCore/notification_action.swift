import Foundation

/// A notification button: registered with iOS by `NotificationService`, handled by `AppDelegate`. Ids never change.
public enum NotificationAction: Hashable, Sendable {
    case focusStart, focusSnooze, notToday
    case scrollYes, scrollStop, scrollGap
    case itemFocus, itemDone, endTomorrow, runPause
    case sleepYes, sleepReply
    /// The check-in's text field.
    case reply
    /// The nth start button on "What are you up to?", and its text field.
    case track(Int), trackReply
    case questionYes, questionSick, questionNoSchool, questionSkipped, questionReply
    /// A one-tap mood on the check-in, 1–5.
    case mood(Int)
    /// v2.1 §9: a mood quadrant, the morning notification's buttons.
    case feel(MoodQuadrant)
    /// v2.1 §11.1: the nth answer on the reality check.
    case check(Int)

    static let fixed: [NotificationAction] = [
        .focusStart, .focusSnooze, .notToday, .scrollYes, .scrollStop, .scrollGap, .itemFocus, .itemDone, .endTomorrow,
        .runPause, .sleepYes, .sleepReply, .reply, .trackReply, .questionYes, .questionSick, .questionNoSchool,
        .questionSkipped, .questionReply,
    ]

    public var id: String {
        switch self {
        case .focusStart: return "focus.start"
        case .focusSnooze: return "focus.snooze"
        case .notToday: return "task.notToday"
        case .scrollYes: return "scroll.yes"
        case .scrollStop: return "scroll.stop"
        case .scrollGap: return "scroll.gap"
        case .itemFocus: return "item.focus"
        case .itemDone: return "item.done"
        case .endTomorrow: return "end.tomorrow"
        case .runPause: return "run.pause"
        case .sleepYes: return "sleep.yes"
        case .sleepReply: return "sleep.reply"
        case .reply: return "reply"
        case .track(let i): return "track.\(i)"
        case .trackReply: return "track.reply"
        case .questionYes: return "q.yes"
        case .questionSick: return "q.sick"
        case .questionNoSchool: return "q.noSchool"
        case .questionSkipped: return "q.skipped"
        case .questionReply: return "q.reply"
        case .mood(let m): return "mood\(m)"
        case .feel(let q): return "feel.\(q.rawValue)"
        case .check(let i): return "check.\(i)"
        }
    }

    public init?(id: String) {
        if let a = Self.fixed.first(where: { $0.id == id }) { self = a; return }
        if id.hasPrefix("track."), let i = Int(id.dropFirst(6)) { self = .track(i); return }
        if id.hasPrefix("mood"), let m = Int(id.dropFirst(4)) { self = .mood(m); return }
        if id.hasPrefix("feel."), let q = MoodQuadrant(rawValue: String(id.dropFirst(5))) { self = .feel(q); return }
        if id.hasPrefix("check."), let i = Int(id.dropFirst(6)) { self = .check(i); return }
        return nil
    }

    /// An answer to an inference question, handled by `AppModel.answerQuestion`.
    public var isQuestion: Bool {
        switch self {
        case .questionYes, .questionSick, .questionNoSchool, .questionSkipped, .questionReply: return true
        default: return false
        }
    }
}
