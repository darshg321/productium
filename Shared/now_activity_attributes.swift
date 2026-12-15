import Foundation
import ActivityKit
import AppIntents

/// v2.1 §8: the "Now" activity, only when useful: a work session, paused, a class ending, leaving, bedtime, Free Now.
/// A mirror of ProductiumCore's `NowCard` (the extension doesn't link the core).
struct NowAttributes: ActivityAttributes {
    struct Button: Codable, Hashable {
        /// Mirrors ProductiumCore's `NowAction.Verb`.
        enum Verb: String {
            case stop, pause, resume, start, answer, yes, no, task, done, mood
        }

        /// Run by `NowActionIntent` in the app: `stop`, `pause`, `resume`, or `<verb>:<argument>` (`NowAction`).
        var action: String
        var label: String
        var symbol: String?

        var verb: Verb? { Verb(rawValue: String(action.prefix { $0 != ":" })) }

        static func action(_ verb: Verb, _ argument: String) -> String { "\(verb.rawValue):\(argument)" }
    }

    struct Card: Codable, Hashable {
        /// `NowKind`: running, paused, classEnding, leave, bedtime, freeNow
        var kind: String
        var title: String
        var subtitle: String?
        var since: Date?
        var buttons: [Button]
        /// A countdown's end: the session's share of the queue, the class, leaving, bedtime.
        var ends: Date?
        /// v1.6 C2: a task's first step and due day, under the subtitle.
        var detail: String?
        /// v2.1 §6.2: today's XP before this session and the daily goal (the session adds a minute a minute).
        var xpBefore: Int?
        var xpGoal: Int?
    }

    struct ContentState: Codable, Hashable {
        var card: Card
        /// Shown once the content is stale (`ActivityContent.staleDate` = when `card` stops being true).
        var then: Card?
    }
}
