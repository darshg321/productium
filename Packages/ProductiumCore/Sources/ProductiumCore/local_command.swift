import Foundation

/// v1.8 §5: what the Box can do without a model: start, switch to or stop an activity named exactly (by a button's
/// name or alias). Anything else, or a name that matches nothing, goes to the model.
public enum LocalCommand: Equatable, Sendable {
    case start(QuickStart)
    case stop

    public static func parse(_ text: String, grid: QuickStarts, running: Entry?) -> LocalCommand? {
        let words = CategoryRules.key(text)
        guard !words.isEmpty, words.count <= 40 else { return nil }
        if ["stop", "stopped", "stop it", "stop timer", "stop tracking"].contains(words) { return running == nil ? nil : .stop }
        for verb in ["switch to ", "starting ", "start ", "begin ", "now "] where words.hasPrefix(verb) {
            let name = String(words.dropFirst(verb.count))
            guard !name.isEmpty, let b = grid.live.first(where: { $0.keys.contains(name) }) else { return nil }
            return .start(b)
        }
        return nil
    }
}
