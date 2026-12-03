import Foundation

public enum QuickParse {
    public static func stamp(_ d: Date, _ cal: Calendar) -> String {
        DateFormatter.local("yyyy-MM-dd HH:mm", cal).string(from: d)
    }

    public static func endsInTimeWord(_ title: String) -> Bool {
        guard let last = title.lowercased().split(separator: " ").last else { return false }
        return ["since", "from", "ago", "at", "until", "till", "now"].contains(String(last)) || last.contains(":")
    }

    public static func task(named title: String, in items: [WorkItem]) -> WorkItem? {
        let key = CategoryRules.key(title)
        let open = items.filter(\.isOpen)
        let exact = open.filter { CategoryRules.key($0.title) == key }
        if exact.count == 1 { return exact[0] }
        let partial = open.filter { " \(CategoryRules.key($0.title)) ".contains(" \(key) ") }
        if partial.count == 1 && key.count >= 4 { return partial[0] }
        return partial.isEmpty ? TaskMatch.task(for: title, in: open) : nil
    }
}
