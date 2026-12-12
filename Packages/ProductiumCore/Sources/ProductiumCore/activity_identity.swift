import Foundation

/// v1.8: one activity however it's worded. "Get ready" and "Getting ready" are the same activity: each word is reduced
/// to its stem (`TaskMatch.stem`), never matched by similar spelling. Buttons, habits and arrival guesses use it;
/// entries keep the words you used.
public enum ActivityIdentity {
    public static func key(_ title: String) -> String {
        CategoryRules.key(title).split(separator: " ").map { TaskMatch.stem(String($0)) }.joined(separator: " ")
    }

    /// Buttons that are one activity merge into the one you shaped (edited or pinned), else the template, else the
    /// most used. The others are hidden and their titles kept as aliases, so starting either name starts the same one.
    /// Returns the titles merged, as "from → into".
    @discardableResult
    public static func mergeDuplicates(_ grid: inout QuickStarts, entries: [Entry]) -> [String] {
        let titles = Dictionary(grouping: entries.filter { $0.repeats == nil && $0.source == .you }, by: { CategoryRules.key($0.title) })
            .mapValues(\.count)
        var merged: [String] = []
        let groups = Dictionary(grouping: grid.buttons.indices.filter { !grid.buttons[$0].removed }, by: { key(grid.buttons[$0].title) })
        for (k, idx) in groups.sorted(by: { $0.key < $1.key }) where idx.count > 1 && !k.isEmpty {
            func rank(_ i: Int) -> (Int, Int, Int, Int) {
                let b = grid.buttons[i]
                return (b.isPinned || b.edited ? 0 : 1, b.origin == .template ? 0 : 1, -(titles[b.key] ?? 0), i)
            }
            let ordered = idx.sorted { rank($0) < rank($1) }
            let into = ordered[0]
            for i in ordered.dropFirst() {
                let from = grid.buttons[i]
                for alias in [from.title] + from.aliases where !grid.buttons[into].keys.contains(CategoryRules.key(alias)) {
                    grid.buttons[into].aliases.append(alias)
                }
                if grid.buttons[into].pin == nil, let p = from.pin { grid.buttons[into].pin = p }
                grid.buttons[i].removed = true
                grid.buttons[i].pin = nil
                merged.append("\(from.title) → \(grid.buttons[into].title)")
            }
        }
        return merged
    }
}

/// v1.8: a merge you chose; undoing it shows the button again and removes the aliases it added.
public struct ActivityMerge: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID { from }
    public let from: UUID
    public let into: UUID
    public let aliases: [String]
    public let at: Date
}

public struct MergeSuggestion: Hashable, Identifiable, Sendable {
    public var id: String { pair }
    public let from: QuickStart
    public let into: QuickStart
    /// Log entries worded like `from` (they keep their words; they count as `into` after the merge).
    public let entries: Int
    let pair: String
}

public extension ActivityIdentity {
    /// Buttons in one category whose names look like one activity ("Math HW" / "Math homework"). Only suggestions:
    /// spelling alone never merges anything.
    static func suggestions(_ grid: QuickStarts, entries: [Entry]) -> [MergeSuggestion] {
        let counts = Dictionary(grouping: entries.filter { $0.repeats == nil }, by: { CategoryRules.key($0.title) }).mapValues(\.count)
        let live = grid.live
        let apart = Set(grid.keptApart ?? [])
        var out: [MergeSuggestion] = []
        for (i, a) in live.enumerated() {
            for b in live[(i + 1)...] where a.category == b.category {
                let ka = key(a.title), kb = key(b.title)
                // Never proposed: rows with different goals (two names of one thing share theirs).
                if let ga = a.goalId, let gb = b.goalId, ga != gb { continue }
                guard ka != kb, looksAlike(ka, kb) else { continue }
                let pair = [ka, kb].sorted().joined(separator: "|")
                guard !apart.contains(pair) else { continue }
                let used = { (q: QuickStart) in q.keys.reduce(0) { $0 + (counts[$1] ?? 0) } }
                let (from, into) = (b.edited || b.isPinned) && !(a.edited || a.isPinned) || used(b) > used(a) ? (a, b) : (b, a)
                out.append(MergeSuggestion(from: from, into: into, entries: used(from), pair: pair))
            }
        }
        return out
    }

    static func looksAlike(_ a: String, _ b: String) -> Bool {
        let wa = a.split(separator: " "), wb = b.split(separator: " ")
        if wa.count == wb.count, zip(wa, wb).filter({ $0 != $1 }).count == 1,
           let (x, y) = zip(wa, wb).first(where: { $0 != $1 }), x.first == y.first,
           x.hasPrefix(y.prefix(2)) || abbreviation(String(x), of: String(y)) || abbreviation(String(y), of: String(x)) { return true }
        return Set(wa).isSubset(of: Set(wb)) || Set(wb).isSubset(of: Set(wa))
    }

    /// "hw" for "homework": the short word's letters appear in order in the long one, starting with its first letter.
    static func abbreviation(_ short: String, of long: String) -> Bool {
        guard short.count >= 2, short.count < long.count, short.first == long.first else { return false }
        var rest = Substring(long)
        for c in short {
            guard let i = rest.firstIndex(of: c) else { return false }
            rest = rest[rest.index(after: i)...]
        }
        return true
    }

    @discardableResult
    static func merge(_ from: UUID, into: UUID, in grid: inout QuickStarts, at: Date) -> Bool {
        guard from != into, let f = grid.buttons.firstIndex(where: { $0.id == from }),
              let t = grid.buttons.firstIndex(where: { $0.id == into }) else { return false }
        var added: [String] = []
        for alias in [grid.buttons[f].title] + grid.buttons[f].aliases where !grid.buttons[t].keys.contains(CategoryRules.key(alias)) {
            grid.buttons[t].aliases.append(alias)
            added.append(alias)
        }
        grid.buttons[f].removed = true
        grid.merges = (grid.merges ?? []) + [ActivityMerge(from: from, into: into, aliases: added, at: at)]
        return true
    }

    static func undo(_ merge: ActivityMerge, in grid: inout QuickStarts) {
        if let t = grid.buttons.firstIndex(where: { $0.id == merge.into }) {
            let drop = Set(merge.aliases.map(CategoryRules.key))
            grid.buttons[t].aliases.removeAll { drop.contains(CategoryRules.key($0)) }
        }
        if let f = grid.buttons.firstIndex(where: { $0.id == merge.from }) { grid.buttons[f].removed = false }
        grid.merges?.removeAll { $0.from == merge.from && $0.at == merge.at }
    }

    static func keepApart(_ s: MergeSuggestion, in grid: inout QuickStarts) {
        grid.keptApart = (grid.keptApart ?? []) + [s.pair]
    }
}

/// v1.8 §9: how often automatic (sensor) logs are kept, the precision gate before logging more automatically.
public struct AutoLogAudit: Hashable, Sendable {
    public let total: Int
    public let deleted: Int
    public var precision: Double? { total >= 10 ? Double(total - deleted) / Double(total) : nil }
    public static let target = 0.95

    public static func make(_ entries: [Entry], since: Date) -> AutoLogAudit {
        let auto = entries.filter { $0.source == .sensor && $0.repeats == nil && $0.start >= since && $0.end != nil }
        return AutoLogAudit(total: auto.count, deleted: auto.filter { $0.marks.values.contains(.skipped) }.count)
    }
}
