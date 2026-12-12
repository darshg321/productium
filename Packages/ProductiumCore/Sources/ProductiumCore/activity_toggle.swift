import Foundation

// M2: start / stop toggles.

public enum ActivityToggle {
    /// "Toggle Shower" (an NFC sticker): stops it if it's what's running, otherwise starts it.
    public static func ops(_ title: String, running: Entry?) -> [BoxOp] {
        if let r = running, CategoryRules.key(r.title) == CategoryRules.key(title) { return [BoxOp(.entry, .stop)] }
        return [BoxOp(.entry, .start, BoxFields(title: title))]
    }
}
