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
    /// How to do it: the session's instruction from the planner, else the task's first step.
    public var how: String? = nil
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
        func add(_ item: WorkItem, block: PlannedBlock?, ask: Int? = nil) {
            guard !seen.contains(item.id), !parents.contains(item.id), !skipped.contains(item.id),
                  running?.taskId != item.id else { return }
            seen.insert(item.id)
            let left = item.isOpenEnded ? ask ?? block?.minutes ?? 45 : TaskProgress.remaining(item, entries: entries, now: now)
            let minutes = max(5, min(block?.minutes ?? ask ?? left, left))
            let done = resumed[item.id] ?? 0
            let kind: NextAction.Kind = done >= 5 ? .resume : .start
            let hint = (block ?? plan.blocks.first { $0.itemId == item.id && $0.isStudy && $0.end > now })?.hint
            out.append(NextAction(kind: kind, itemId: item.id, title: item.title, minutes: minutes,
                                  reason: reason(item, block: block, minutes: minutes, doneToday: done, anchors: anchors,
                                                 now: now, calendar: cal),
                                  blockId: block?.id, how: how(item, hint: hint, items: items)))
        }
        // v2.0: today's queue is the order; its forecast block (if it got one) only names the session's length.
        for q in plan.budget(on: now, calendar: cal)?.queue ?? [] {
            if let item = open[q.itemId] { add(item, block: today.first { $0.itemId == q.itemId }, ask: q.minutes) }
        }
        for b in today { if let id = b.itemId, let item = open[id] { add(item, block: b) } }
        let unfinished = resumed.keys.compactMap { open[$0] }.sorted { $0.due < $1.due }
        for item in unfinished { add(item, block: nil) }
        // Work you did earlier today and haven't finished comes first when nothing is planned right now.
        if let current = today.first(where: { $0.start <= now }), let first = out.first, first.blockId == current.id { return Array(out.prefix(3)) }
        if let i = out.firstIndex(where: { $0.kind == .resume }), i > 0 { out.insert(out.remove(at: i), at: 0) }
        return Array(out.prefix(3))
    }

    /// What the planner notes on a session you placed yourself: it says nothing about how to do it.
    static let pinnedHint = "You chose this time"

    /// The session's instruction ("Retrieval practice: …"), else the task's first step or its first open step.
    public static func how(_ item: WorkItem, hint: String?, items: [WorkItem]) -> String? {
        if let hint = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty, hint != pinnedHint { return hint }
        if let step = item.firstStep?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty { return "First step: \(step)" }
        guard let open = items.filter({ $0.parentId == item.id && $0.isOpen }).min(by: WorkItem.stepOrder) else { return nil }
        let prefix = item.title + ": "
        return "First step: " + (open.title.hasPrefix(prefix) ? String(open.title.dropFirst(prefix.count)) : open.title)
    }

    static func reason(_ item: WorkItem, block: PlannedBlock?, minutes: Int, doneToday: Int, anchors: [PlannedBlock],
                       now: Date, calendar cal: Calendar) -> String {
        if doneToday >= 5 { return "\(minutesLabel(doneToday)) done today, pick up where you left off" }
        if let next = anchors.first, now.addingTimeInterval(Double(minutes) * 60) <= next.start,
           next.start.timeIntervalSince(now) < 90 * 60 {
            return "fits before \(next.title) at \(TimeText.clock(next.start, cal))"
        }
        let hours = item.due.timeIntervalSince(now) / 3600
        if cal.isDate(item.due, inSameDayAs: now) { return "due today at \(TimeText.clock(item.due, cal))" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(item.due, inSameDayAs: tomorrow) { return "due tomorrow" }
        if let block, block.start <= now { return "planned now" }
        if hours < 24 * 6 { return "due \(DateFormatter.local("EEEE", cal).string(from: item.due)), keeps the week even" }
        return "a head start on \(DateFormatter.local("MMM d", cal).string(from: item.due))"
    }
}
