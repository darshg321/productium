import Foundation

/// v1.8: how much a replan changed what you'd see: future task sessions added, removed or moved 15+ minutes.
/// Telemetry uses it to count meaningful replans instead of every recompute.
public enum PlanChange {
    public static func moved(from old: Plan, to new: Plan, now: Date) -> Int {
        func sessions(_ p: Plan) -> [UUID: [Date]] {
            Dictionary(grouping: p.blocks.filter { $0.isStudy && $0.end > now && $0.itemId != nil }, by: { $0.itemId! })
                .mapValues { $0.map(\.start).sorted() }
        }
        let a = sessions(old), b = sessions(new)
        return Set(a.keys).union(b.keys).reduce(0) { total, id in
            var left = a[id] ?? []
            var unmatched = 0
            for s in b[id] ?? [] {
                if let i = left.firstIndex(where: { abs($0.timeIntervalSince(s)) < 15 * 60 }) { left.remove(at: i) } else { unmatched += 1 }
            }
            return total + unmatched + left.count
        }
    }
}

public extension PlanChange {
    /// The tasks whose sessions today moved, were added or removed, one line each ("Essay: 16:00 → 19:30").
    static func today(from old: Plan, to new: Plan, items: [WorkItem], now: Date, calendar cal: Calendar) -> [String] {
        let end = Days.dayInterval(now, cal).end
        func sessions(_ p: Plan) -> [UUID: [Date]] {
            Dictionary(grouping: p.blocks.filter { $0.isStudy && $0.start > now && $0.start < end && $0.itemId != nil }, by: { $0.itemId! })
                .mapValues { $0.map(\.start).sorted() }
        }
        let a = sessions(old), b = sessions(new)
        let f = DateFormatter.local("HH:mm", cal)
        let titles = Dictionary(items.map { ($0.id, $0.title) }, uniquingKeysWith: { x, _ in x })
        func times(_ ds: [Date]) -> String { ds.isEmpty ? "not today" : ds.map(f.string).joined(separator: ", ") }
        return Set(a.keys).union(b.keys).compactMap { id -> (Date, String)? in
            let was = a[id] ?? [], now = b[id] ?? []
            let same = was.count == now.count && zip(was, now).allSatisfy { abs($0.timeIntervalSince($1)) < 15 * 60 }
            guard !same, let title = titles[id] else { return nil }
            return ((now + was).min() ?? end, "\(title): \(times(was)) → \(times(now))")
        }
        .sorted { $0.0 < $1.0 }.map(\.1)
    }
}
