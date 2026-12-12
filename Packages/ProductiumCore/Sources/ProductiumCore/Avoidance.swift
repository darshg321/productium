import Foundation

public enum DeferralKind: String, Codable, Sendable {
    case snoozed, cantToday, skipped, neverStarted, dueMoved
}

public struct DeferralEvent: Codable, Hashable, Sendable {
    public var at: Date
    public var kind: DeferralKind
    public var reason: String?
    public var blockId: UUID?

    public init(at: Date, kind: DeferralKind, reason: String? = nil, blockId: UUID? = nil) {
        self.at = at
        self.kind = kind
        self.reason = reason
        self.blockId = blockId
    }
}

extension WorkItem {
    public var deferrals: [DeferralEvent] { deferralLog ?? [] }
    public var deferralCount: Int { deferrals.count }
    public var lastDeferredAt: Date? { deferrals.map(\.at).max() }
    public var deferralReasons: [String] { deferrals.compactMap(\.reason) }

    /// "Put off 3×", shown on the task row and given to the box.
    public var putOffLabel: String? { deferralCount > 0 ? "Put off \(deferralCount)×" : nil }
}

public enum Avoidance {
    public static let keep = 30

    static func clean(_ reason: String?) -> String? {
        let t = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : String(t.prefix(120))
    }

    /// Records one deferral. A block counts once per kind: skipping or missing the same block twice is one put-off.
    @discardableResult
    public static func record(_ kind: DeferralKind, itemId: UUID?, in items: inout [WorkItem], at: Date,
                              reason: String? = nil, blockId: UUID? = nil) -> Bool {
        guard let itemId, let i = items.firstIndex(where: { $0.id == itemId }), items[i].isOpen else { return false }
        var log = items[i].deferrals
        if kind != .snoozed, let b = blockId, log.contains(where: { $0.blockId == b && $0.kind == kind }) { return false }
        log.append(DeferralEvent(at: at, kind: kind, reason: clean(reason), blockId: blockId))
        items[i].deferralLog = Array(log.suffix(keep))
        return true
    }

    /// A due date moved later counts as putting it off, with what the student said as the reason.
    public static func recordDueMoves(before: [WorkItem], after items: inout [WorkItem], at: Date, reason: String?) {
        let was = Dictionary(before.map { ($0.id, $0.due) }, uniquingKeysWith: { a, _ in a })
        for item in items where item.isOpen {
            if let old = was[item.id], item.due > old.addingTimeInterval(3600) {
                record(.dueMoved, itemId: item.id, in: &items, at: at, reason: reason)
            }
        }
    }

    /// A finished day that asked for time on a task and got none: one put-off per task per day, however often the
    /// plan moved it. A task you moved yourself (Not Today) was already counted.
    public static func recordMissed(asked: [DayKey: [UUID: Int]], entries: [Entry], in items: inout [WorkItem], tree: CategoryTree,
                                    now: Date, calendar cal: Calendar, days: Int = 2) {
        let today = cal.startOfDay(for: now)
        for back in 1...max(1, days) {
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            let key = DayKeys.key(day, cal), range = Days.dayInterval(day, cal)
            let worked = Set(AdherenceLearner.work(entries, day: range, tree: tree, now: now).compactMap(\.task))
            for (task, minutes) in asked[key] ?? [:] where minutes >= Planner.minChunk && !worked.contains(task) {
                guard let item = items.first(where: { $0.id == task }), (item.notBefore ?? .distantPast) < range.end else { continue }
                record(.neverStarted, itemId: task, in: &items, at: range.end, blockId: Planner.stableUUID("missed|\(task)|\(key)"))
            }
        }
    }
}
