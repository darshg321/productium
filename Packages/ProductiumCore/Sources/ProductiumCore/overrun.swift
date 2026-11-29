import Foundation

public struct EntryOverrun: Hashable, Sendable {
    public let usualEnd: Date
    public let askAt: Date

    public static func estimate(_ running: Entry, entries: [Entry], tree: CategoryTree, plannedEnd: Date? = nil) -> Self? {
        guard running.isRunning, !tree.isUnder(running.category, CategoryTree.sleep) else { return nil }
        let fast = [CategoryTree.meals, CategoryTree.travel, CategoryTree.gettingReady].contains {
            tree.isUnder(running.category, $0)
        }
        let since = running.start.addingTimeInterval(-28 * 86_400)
        let matches = entries.compactMap { e -> Int? in
            guard e.source == .you, e.repeats == nil, e.start >= since, let end = e.end, end <= running.start,
                  !e.marks.values.contains(.skipped), !Sessions.isUnworkedPlan(e),
                  (running.taskId != nil && running.taskId == e.taskId) || e.title.plainKey == running.title.plainKey else { return nil }
            let mins = e.minutes()
            return (3...240).contains(mins) ? mins : nil
        }
        let planned = plannedEnd.map { max(10, Int($0.timeIntervalSince(running.start) / 60)) }
        let usual = matches.median ?? planned ?? (fast ? 35 : 60)
        return Self(usualEnd: running.start.addingTimeInterval(Double(usual) * 60),
                    askAt: running.start.addingTimeInterval(Double(usual) * (fast ? 1.5 : 2) * 60))
    }

    public static func dismissalKey(_ id: UUID) -> String { "overrun:\(id)" }
}
