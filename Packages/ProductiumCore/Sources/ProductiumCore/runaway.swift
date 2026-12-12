import Foundation

/// A running entry that has plainly outlived itself (a shower still running after two days) is ended at the likeliest
/// moment and the end marked as estimated. The app then asks once for the real end (`AppState.runaway`).
public struct RunawayStop: Codable, Hashable, Sendable {
    public struct Option: Codable, Hashable, Sendable {
        public var at: Date
        /// "usual length", "left", "fell asleep".
        public var why: String
    }

    public var entryId: UUID
    public var title: String
    public var start: Date
    public var stoppedAt: Date
    public var noticedAt: Date
    public var options: [Option]

    public var question: String {
        "\(title) was still running after \(minutesLabel(Int(noticedAt.timeIntervalSince(start) / 60))). When did it end?"
    }
}

public enum Runaway {
    public static let note = "End estimated"
    /// With no history of the activity, it is a runaway after this long.
    static let capMinutes = 12 * 60
    static let leftFor: TimeInterval = 30 * 60

    /// The median length of finished entries of yours named like `title` (3 or more), else of everything you tracked.
    static func usualMinutes(_ title: String, entries: [Entry], now: Date) -> (minutes: Int, known: Bool) {
        let since = now.addingTimeInterval(-60 * 86400)
        let done = entries.filter { $0.source == .you && $0.repeats == nil && !$0.saidAhead && $0.end != nil && $0.start > since
            && $0.note != note }
        let key = ActivityIdentity.key(title)
        let same = done.filter { ActivityIdentity.key($0.title) == key }.map { $0.minutes() }
        if same.count >= 3, let m = same.median { return (max(5, m), true) }
        return (max(5, done.map { $0.minutes() }.median ?? 60), false)
    }

    /// The likely ends of the running entry, earliest first; empty while it may well still be going.
    public static func options(for running: Entry, entries: [Entry], visits: [PlaceVisit], now: Date) -> [RunawayStop.Option] {
        guard running.isRunning else { return [] }
        var out: [RunawayStop.Option] = []
        if running.category != CategoryTree.sleep {
            let nights = entries.filter { e in
                guard e.id != running.id, e.category == CategoryTree.sleep, e.repeats == nil, e.start > running.start,
                      let end = e.end else { return false }
                return e.source == .plan ? end <= now : end.timeIntervalSince(e.start) >= 3 * 3600
            }
            if let night = nights.map(\.start).min() { out.append(.init(at: night, why: "fell asleep")) }
        }
        if !TimeLog.isTrip(running) {
            let here = visits.first { $0.arrival <= running.start.addingTimeInterval(300) && ($0.departure ?? .distantFuture) > running.start }
            if let left = here?.departure, left > running.start.addingTimeInterval(600), left <= now.addingTimeInterval(-leftFor) {
                out.append(.init(at: left, why: "left"))
            }
        }
        let elapsed = Int(now.timeIntervalSince(running.start) / 60)
        let usual = usualMinutes(running.title, entries: entries, now: now)
        if usual.known ? elapsed > 3 * usual.minutes && elapsed >= 60 : out.isEmpty && elapsed > capMinutes {
            out.append(.init(at: running.start.addingTimeInterval(Double(usual.minutes) * 60), why: "usual length"))
        }
        return out.filter { $0.at > running.start && $0.at < now }.sorted { $0.at < $1.at }
    }

    /// Ends a runaway at its earliest likely end and returns what to ask. Nil when nothing ran away.
    public static func stop(_ entries: inout [Entry], visits: [PlaceVisit], now: Date) -> RunawayStop? {
        guard let running = TimeLog.running(entries), let i = entries.firstIndex(where: { $0.id == running.id }) else { return nil }
        let options = options(for: running, entries: entries, visits: visits, now: now)
        guard let first = options.first else { return nil }
        entries[i].end = first.at
        entries[i].note = [entries[i].note, note].compactMap { $0 }.joined(separator: " · ")
        return RunawayStop(entryId: running.id, title: running.title, start: running.start, stoppedAt: first.at, noticedAt: now,
                           options: options)
    }

    /// The answer to "When did it end?": the entry ends there and loses its estimated mark. Time after it is a gap.
    public static func answer(_ stop: RunawayStop, end: Date, entries: inout [Entry]) {
        guard let i = entries.firstIndex(where: { $0.id == stop.entryId }) else { return }
        entries[i].end = max(end, entries[i].start.addingTimeInterval(60))
        let parts = (entries[i].note ?? "").components(separatedBy: " · ").filter { $0 != note && !$0.isEmpty }
        entries[i].note = parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
