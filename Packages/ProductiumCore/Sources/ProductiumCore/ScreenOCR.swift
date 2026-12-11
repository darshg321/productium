import Foundation

// The box's Screen Time rows (E3), M9: the Reminders mirror's diff, and M2: start / stop toggles.

public enum ScreenOCR {
    /// E3: a row OCR made of a stray time or symbol (":2h", ">") isn't an app; "X" is.
    public static func isAppName(_ s: String) -> Bool {
        s.contains(where: \.isLetter) && s.range(of: #"^[\W\d_]*\d+\s*[hm]?[\W_]*$"#, options: .regularExpression) == nil
    }
}

// MARK: - M9: the Reminders mirror

public struct ReminderItem: Hashable, Sendable {
    public var id: String
    public var title: String
    public var completed: Bool
    /// The task it mirrors (kept in the reminder's URL, productium://task/<id>).
    public var taskId: UUID?
    public init(id: String, title: String, completed: Bool, taskId: UUID?) {
        self.id = id
        self.title = title
        self.completed = completed
        self.taskId = taskId
    }
}

public struct ReminderDiff: Hashable, Sendable {
    public var create: [(UUID, String)]
    public var retitle: [(String, String)]
    public var delete: [String]
    /// Ticked off in Reminders: complete these tasks here.
    public var completeTasks: [UUID]

    public static func == (a: ReminderDiff, b: ReminderDiff) -> Bool {
        a.create.map(\.0) == b.create.map(\.0) && a.retitle.map(\.0) == b.retitle.map(\.0) && a.delete == b.delete && a.completeTasks == b.completeTasks
    }
    public func hash(into h: inout Hasher) { h.combine(delete); h.combine(completeTasks) }
}

public enum ReminderMirror {
    /// "Gatsby essay · next Tue 16:00" (the next planned session), else "· due Fri".
    public static func title(_ t: WorkItem, next: Date?, calendar cal: Calendar) -> String {
        if let n = next { return "\(t.title) · next \(DateFormatter.local("EEE HH:mm", cal).string(from: n))" }
        return "\(t.title) · due \(DateFormatter.local("EEE", cal).string(from: t.due))"
    }

    /// Open tasks ↔ the "Productium" list: missing ones are made, titles follow the plan, deleted or finished tasks'
    /// reminders go, and a reminder ticked off in Reminders completes its task here.
    public static func diff(tasks: [WorkItem], reminders: [ReminderItem], next: [UUID: Date], calendar cal: Calendar) -> ReminderDiff {
        var d = ReminderDiff(create: [], retitle: [], delete: [], completeTasks: [])
        let open = tasks.filter { $0.isOpen && $0.parentId == nil }
        let byTask = Dictionary(reminders.compactMap { r in r.taskId.map { ($0, r) } }, uniquingKeysWith: { a, _ in a })
        for t in open {
            let want = title(t, next: next[t.id], calendar: cal)
            if let r = byTask[t.id] {
                if r.completed { d.completeTasks.append(t.id) } else if r.title != want { d.retitle.append((r.id, want)) }
            } else {
                d.create.append((t.id, want))
            }
        }
        let openIds = Set(open.map(\.id))
        for r in reminders where r.taskId.map({ !openIds.contains($0) }) ?? true {
            if let tid = r.taskId, r.completed, tasks.contains(where: { $0.id == tid && $0.isOpen }) { continue }
            d.delete.append(r.id)
        }
        return d
    }
}

// MARK: - M2: toggles

public enum ActivityToggle {
    /// "Toggle Shower" (an NFC sticker): stops it if it's what's running, otherwise starts it.
    public static func ops(_ title: String, running: Entry?) -> [BoxOp] {
        if let r = running, CategoryRules.key(r.title) == CategoryRules.key(title) { return [BoxOp(.entry, .stop)] }
        return [BoxOp(.entry, .start, BoxFields(title: title))]
    }
}
