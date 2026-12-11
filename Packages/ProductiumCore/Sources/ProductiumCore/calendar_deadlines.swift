import Foundation

/// v1.6 B1: tests and due dates in Calendar become tasks. Each occurrence is its own task (a repeating event's id plus
/// its day); a calendar change moves the due date only while the task is open and its due is still the calendar's
/// (you didn't move it); a task you deleted stays deleted (its key is in `dismissed`).
public enum CalendarDeadlines {
    public static func key(eventId: String, start: Date, calendar: Calendar) -> String {
        "cal:\(eventId)@\(DayKeys.key(start, calendar))"
    }

    /// Updates tasks already imported; returns the candidates that are new.
    public static func merge(_ candidates: [WorkItem], into items: inout [WorkItem], dismissed: Set<String>) -> [WorkItem] {
        var new: [WorkItem] = []
        for c in candidates {
            guard let id = c.externalId, !dismissed.contains(id) else { continue }
            // Before 1.9 the key had no day.
            let legacy = id.range(of: "@", options: .backwards).map { String(id[..<$0.lowerBound]) } ?? id
            guard let i = items.firstIndex(where: { $0.externalId == id || $0.externalId == legacy }) else {
                if !items.contains(where: { $0.externalId == id }) { new.append(c) }
                continue
            }
            items[i].externalId = id
            guard items[i].isOpen, let d = items[i].deadline, d.sourceKey == id, d.date == items[i].due, c.due != items[i].due else { continue }
            items[i].due = c.due
            items[i].deadline = c.deadline
        }
        return new
    }
}
