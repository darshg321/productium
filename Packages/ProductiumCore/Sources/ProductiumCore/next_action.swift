import Foundation

/// v1.8 §4: Today's one recommended action with a reason, and up to two alternates. The plan's windows are
/// suggestions: doing an alternate first is fine and gets the same credit.
public struct NextAction: Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case start, resume }
    public let kind: Kind
    public let itemId: UUID
    public let title: String
    public let minutes: Int
    public let reason: String
    public let blockId: UUID?
    public var id: UUID { itemId }

    public var line: String { "\(minutesLabel(minutes)) · \(reason)" }
}

public enum NextActions {
    /// Recommended first; `skipped` are tasks you said Not Now to today.
    public static func make(plan: Plan, items: [WorkItem], entries: [Entry], running: Entry?, skipped: Set<UUID> = [],
                            now: Date, calendar cal: Calendar) -> [NextAction] {
        let dayEnd = Days.dayInterval(now, cal).end
        let open = Dictionary(items.filter(\.isOpen).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let parents = Set(items.filter(\.isOpen).compactMap(\.parentId))
        let today = plan.blocks.filter { $0.isStudy && $0.end > now && $0.start < dayEnd }.sorted { $0.start < $1.start }
        let anchors = plan.blocks.filter { [.commitment, .event, .meal, .routine, .windDown, .sleep].contains($0.kind) && $0.start > now }
            .sorted { $0.start < $1.start }
        let startOfDay = cal.startOfDay(for: now)
        var resumed: [UUID: Int] = [:]
        for id in Set(entries.filter { $0.source == .you && $0.end != nil && $0.end! > startOfDay }.compactMap(\.taskId)) where open[id] != nil {
            let m = TaskProgress.loggedToday(id, entries: entries.filter { $0.end != nil }, now: now, calendar: cal)
            if m > 0 { resumed[id] = m }
        }
        var out: [NextAction] = []
        var seen = Set<UUID>()
        func add(_ item: WorkItem, block: PlannedBlock?) {
            guard !seen.contains(item.id), !parents.contains(item.id), !skipped.contains(item.id),
                  running?.taskId != item.id else { return }
            seen.insert(item.id)
            let left = TaskProgress.remaining(item, entries: entries, now: now)
            let minutes = max(5, min(block?.minutes ?? left, left))
            let done = resumed[item.id] ?? 0
            let kind: NextAction.Kind = done >= 5 ? .resume : .start
            out.append(NextAction(kind: kind, itemId: item.id, title: item.title, minutes: minutes,
                                  reason: reason(item, block: block, minutes: minutes, doneToday: done, anchors: anchors,
                                                 now: now, calendar: cal),
                                  blockId: block?.id))
        }
        for b in today { if let id = b.itemId, let item = open[id] { add(item, block: b) } }
        let unfinished = resumed.keys.compactMap { open[$0] }.sorted { $0.due < $1.due }
        for item in unfinished { add(item, block: nil) }
        // Work you did earlier today and haven't finished comes first when nothing is planned right now.
        if let current = today.first(where: { $0.start <= now }), let first = out.first, first.blockId == current.id { return Array(out.prefix(3)) }
        if let i = out.firstIndex(where: { $0.kind == .resume }), i > 0 { out.insert(out.remove(at: i), at: 0) }
        return Array(out.prefix(3))
    }

    static func reason(_ item: WorkItem, block: PlannedBlock?, minutes: Int, doneToday: Int, anchors: [PlannedBlock],
                       now: Date, calendar cal: Calendar) -> String {
        if doneToday >= 5 { return "\(minutesLabel(doneToday)) done today, pick up where you left off" }
        if let next = anchors.first, now.addingTimeInterval(Double(minutes) * 60) <= next.start,
           next.start.timeIntervalSince(now) < 90 * 60 {
            return "fits before \(next.title) at \(next.start.hm(cal))"
        }
        let hours = item.due.timeIntervalSince(now) / 3600
        if cal.isDate(item.due, inSameDayAs: now) { return "due today at \(item.due.hm(cal))" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(item.due, inSameDayAs: tomorrow) { return "due tomorrow" }
        if let block, block.start <= now { return "planned now" }
        if hours < 24 * 6 { return "due \(DateFormatter.local("EEEE", cal).string(from: item.due)), keeps the week even" }
        return "a head start on \(DateFormatter.local("MMM d", cal).string(from: item.due))"
    }
}

private extension Date {
    func hm(_ cal: Calendar) -> String { DateFormatter.local("HH:mm", cal).string(from: self) }
}
