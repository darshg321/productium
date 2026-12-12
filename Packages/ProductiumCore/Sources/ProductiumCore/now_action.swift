import Foundation

/// A Now activity button's `action`: `stop`, or `<verb>:<argument>`, run by the app's `NowActionIntent`.
/// The widget can't see the core: `NowAttributes.Button.Verb` mirrors `Verb`.
public struct NowAction: Hashable, Sendable {
    public enum Verb: String, CaseIterable, Sendable {
        case stop, pause, resume, start, answer, yes, no, task, done, mood

        public var takesArgument: Bool { ![.stop, .pause, .resume].contains(self) }
    }

    public var verb: Verb
    /// A title, an entry ref, a task id, `<question id>:<answer>` or a mood 1–5.
    public var argument: String

    public init(_ verb: Verb, _ argument: String = "") {
        self.verb = verb
        self.argument = argument
    }

    public init?(_ raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, let verb = Verb(rawValue: String(first)) else { return nil }
        self.init(verb, parts.count > 1 ? String(parts[1]) : "")
    }

    public static func answer(_ questionId: String, _ answer: String) -> NowAction { NowAction(.answer, "\(questionId):\(answer)") }

    /// The question id and the answer of an `answer` action.
    public var answer: (questionId: String, text: String)? {
        guard verb == .answer else { return nil }
        let bits = argument.split(separator: ":", maxSplits: 1).map(String.init)
        return bits.count == 2 ? (bits[0], bits[1]) : nil
    }

    public var raw: String { verb.takesArgument ? "\(verb.rawValue):\(argument)" : verb.rawValue }
}

extension NowButton {
    public init(_ action: NowAction, _ label: String, _ symbol: String? = nil) {
        self.init(action.raw, label, symbol)
    }
}
