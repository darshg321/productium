import Foundation

/// v1.8: "how much is left?" after you stop task work. `minutes` nil: asked and skipped.
public struct ProgressReport: Codable, Hashable, Sendable {
    public var at: Date
    public var minutes: Int?
    /// Minutes logged on the task when you answered: work logged after it comes off `minutes`.
    public var loggedAt: Int

    public init(at: Date, minutes: Int?, loggedAt: Int) {
        self.at = at
        self.minutes = minutes
        self.loggedAt = loggedAt
    }
}

/// v1.8: what's left of a task. Time logged isn't progress, so after you stop unfinished work Today asks once how much
/// is done; until then, the estimate minus the time logged on it is the best guess.
public enum TaskProgress {
    /// Shortest stopped session worth asking about, and how long after it ends the question stays.
    public static let askAfter = 10, askWithin: TimeInterval = 3 * 3600
    /// What's planned of an open task whose logged time has passed its estimate, until you answer.
    public static let overrunMinutes = 15

    public enum Choice: String, CaseIterable, Sendable {
        case started, half, nearly

        public var title: String {
            switch self {
            case .started: return "Just Started"
            case .half: return "About Half"
            case .nearly: return "Nearly Done"
            }
        }

        var done: Double {
            switch self {
            case .started: return 0.15
            case .half: return 0.5
            case .nearly: return 0.85
            }
        }
    }

    static func sessions(_ id: UUID, entries: [Entry], now: Date) -> [Entry] {
        entries.filter { $0.taskId == id && $0.source == .you && $0.repeats == nil && $0.start < now
            && !Sessions.isUnworkedPlan($0) && !$0.marks.values.contains(.skipped) }
    }

    static func minutes(in sessions: [Entry], now: Date) -> Int {
        var until = Date.distantPast
        var seconds: TimeInterval = 0
        for e in sessions.sorted(by: { $0.start < $1.start }) {
            let end = min(e.end ?? now, now)
            let start = max(e.start, until)
            guard start < end else { continue }
            seconds += end.timeIntervalSince(start)
            until = end
        }
        return Int(seconds / 60)
    }

    /// Minutes you've logged on it so far (sessions placed ahead and never worked don't count).
    public static func logged(_ id: UUID, entries: [Entry], now: Date) -> Int {
        minutes(in: sessions(id, entries: entries, now: now), now: now)
    }

    /// Minutes logged on it since midnight, up to now (a session pinned for later doesn't count yet).
    public static func loggedToday(_ id: UUID, entries: [Entry], now: Date, calendar cal: Calendar) -> Int {
        let midnight = cal.startOfDay(for: now)
        return minutes(in: sessions(id, entries: entries, now: now).filter { ($0.end ?? now) > midnight }
            .map { e in var c = e; c.start = max(e.start, midnight); return c }, now: now)
    }

    public static func remaining(_ item: WorkItem, entries: [Entry], now: Date, conservative: Bool = false) -> Int {
        guard item.isOpen else { return 0 }
        let done = logged(item.id, entries: entries, now: now)
        let upper = item.estimateBounds?.upper ?? item.estimateMinutes
        let extra = conservative ? max(0, upper - item.estimateMinutes) : 0
        if let p = item.progress, let left = p.minutes {
            let remaining = left + extra - max(0, done - p.loggedAt)
            return remaining > 0 ? remaining : min(overrunMinutes, left)
        }
        let remaining = item.estimateMinutes + extra - done
        return remaining > 0 ? remaining : min(overrunMinutes, item.estimateMinutes)
    }

    /// The stopped session to ask about: yours, on an open task, at least 10 minutes, ended in the last 3 hours, nothing
    /// running on that task, and not answered since it ended.
    public static func toAsk(entries: [Entry], items: [WorkItem], now: Date) -> Entry? {
        let open = Dictionary(items.filter(\.isOpen).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let running = TimeLog.running(entries)
        return entries.filter { e in
            guard let id = e.taskId, let item = open[id], e.source == .you, e.repeats == nil, let end = e.end, end <= now,
                  now.timeIntervalSince(end) < askWithin, end.timeIntervalSince(e.start) >= Double(askAfter) * 60,
                  !Sessions.isUnworkedPlan(e), !e.marks.values.contains(.skipped), running?.taskId != id else { return false }
            return (item.progress?.at ?? .distantPast) < end
        }
        .max { ($0.end ?? $0.start) < ($1.end ?? $1.start) }
    }

    /// Records the answer. A choice keeps your estimate as the total unless the time it's taken says it's bigger; a
    /// typed time left is used as it is. The estimate becomes logged + left; the first one is kept.
    public static func answer(_ item: inout WorkItem, choice: Choice? = nil, left: Int? = nil, entries: [Entry], now: Date) {
        let done = logged(item.id, entries: entries, now: now)
        var minutes = left
        if let c = choice {
            let implied = c.done >= 0.25 && done > 0 ? Double(done) / c.done : 0
            minutes = Int((max(Double(item.estimateMinutes), implied) * (1 - c.done)).rounded())
        }
        guard let minutes else {
            if item.progress == nil { item.progress = ProgressReport(at: now, minutes: nil, loggedAt: done) }
            item.progress?.at = now
            return
        }
        let left = max(5, min(100_000, minutes))
        let total = min(100_000, done + left)
        let bounds = item.estimateBounds?.translated(from: item.estimateMinutes, to: total)
        item.reviseEstimate(total, bounds: bounds)
        item.progress = ProgressReport(at: now, minutes: left, loggedAt: done)
    }
}
