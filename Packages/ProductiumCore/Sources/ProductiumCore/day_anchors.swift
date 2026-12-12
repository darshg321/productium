import Foundation

/// The rest of today's fixed points in one line for Today's Next card: "Chem 13:10 · free from 19:40 · bed 22:30".
public enum DayAnchors {
    /// Classes and events still to start (at most `limit`), when the day's work and classes are over, and bedtime.
    /// nil when nothing is left.
    public static func line(plan: Plan, now: Date, calendar cal: Calendar, limit: Int = 2) -> String? {
        let dayEnd = Days.dayInterval(now, cal).end
        let rest = plan.blocks.filter { $0.end > now }.sorted { $0.start < $1.start }
        let wind = rest.first { $0.kind == .windDown && $0.start < dayEnd }
        let sleep = rest.first { $0.kind == .sleep && $0.start < dayEnd.addingTimeInterval(6 * 3600) }
        let cutoff = min(wind?.start ?? sleep?.start ?? dayEnd, dayEnd)
        let fixed: Set<BlockKind> = [.commitment, .event]
        var parts = rest.filter { fixed.contains($0.kind) && $0.start > now && $0.start < cutoff }.prefix(limit)
            .map { "\($0.title) \(TimeText.clock($0.start, cal))" }
        let busyEnd = rest.filter { ($0.isStudy || fixed.contains($0.kind)) && $0.start < cutoff }.map(\.end).max()
        if busyEnd != nil || wind != nil || sleep != nil, cutoff.timeIntervalSince(max(busyEnd ?? now, now)) >= 25 * 60 {
            parts.append(busyEnd.map { $0 > now ? "free from \(TimeText.clock($0, cal))" : "free now" } ?? "free now")
        }
        if let sleep, sleep.start > now { parts.append("bed \(TimeText.clock(sleep.start, cal))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
