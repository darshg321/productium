import Foundation

public enum Ref {
    public static func task(_ id: UUID) -> String { "t" + short(id.uuidString) }

    static func short(_ s: String) -> String {
        if UUID(uuidString: s) != nil { return String(s.lowercased().filter(\.isHexDigit).prefix(6)) }
        // FNV-1a: `hashValue` changes every launch.
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(String(h, radix: 16).prefix(6))
    }

    public struct Parsed: Hashable, Sendable {
        public var prefix: Character
        /// Hex prefix (or the whole UUID string) to match against ids.
        public var id: String
        public var occurrence: DayKey?
    }

    /// `<prefix><hex>`, plus `@yyyy-MM-dd` for a prefix in `occurring`. Nil for any other prefix.
    public static func parse(_ raw: String, prefixes: Set<Character>, occurring: Set<Character> = []) -> Parsed? {
        let r = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard let p = r.first, prefixes.contains(p) else { return nil }
        let parts = r.dropFirst().split(separator: "@", maxSplits: 1).map(String.init)
        guard let id = parts.first, !id.isEmpty else { return nil }
        let occ = parts.count > 1 ? parts[1] : nil
        if let occ, occ.split(separator: "-").count != 3 || !occurring.contains(p) { return nil }
        return Parsed(prefix: p, id: id, occurrence: occ)
    }

    /// Whether a parsed ref names this id (full id, the 6-digit short ref, or an unambiguous ≥4-digit prefix).
    public static func matches(_ p: Parsed, full: String) -> Bool {
        if p.id == full.lowercased() { return true }
        return p.id.count >= 4 && p.id.allSatisfy(\.isHexDigit) && short(full).hasPrefix(p.id)
    }

    /// Lenient: also takes the full id or the hex without its prefix.
    static func matches(_ ref: String, prefix: Character, full: String) -> Bool {
        let r = ref.trimmingCharacters(in: .whitespaces).lowercased()
        guard !r.isEmpty else { return false }
        if r == full.lowercased() { return true }
        return matches(parse(r, prefixes: [prefix]) ?? Parsed(prefix: prefix, id: r), full: full)
    }
}
