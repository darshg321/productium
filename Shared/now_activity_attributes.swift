import Foundation
import ActivityKit
import AppIntents

/// v1.3 B: the one "Now" activity, always there: running, a question, untracked time, assumed time, or up next.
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
        /// `NowKind`: running, paused, question, auto, untracked, assumed, upNext
        var kind: String
        var title: String
        var subtitle: String?
        var since: Date?
        var buttons: [Button]
        var other: Bool
        /// A task session's planned end: the timer counts down to it.
        var ends: Date?
        /// v1.6 C2: a task's first step and due day, under the subtitle.
        var detail: String?
        /// v1.7.6: mood buttons where the rings go (optional so older activities still decode).
        var mood: Bool?
        /// v1.7.6: a second row of things to start.
        var starts: [Button]?
    }

    /// D2: today's three rings, small, in the expanded view.
    struct Rings: Codable, Hashable {
        var work: Double
        var tracked: Double
        var limit: Double
        var workLabel: String
        var trackedLabel: String
        var limitLabel: String
    }

    struct ContentState: Codable, Hashable {
        var card: Card
        /// Shown once the content is stale (`ActivityContent.staleDate` = when `card` stops being true).
        var then: Card?
        var rings: Rings?
        /// "Sorting categories": Claude is working in the background.
        var busy: String?
    }
}
