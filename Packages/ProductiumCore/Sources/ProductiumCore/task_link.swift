import Foundation

/// v2.0 §5.3: an entry belongs to a task when it was started from the task, names it exactly, or you said yes to
/// the chip. A name that only looks like a task is a question, never a link.
public struct TaskLinkSuggestion: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID { entryId }
    public var entryId: UUID
    public var taskId: UUID
    /// "Count toward Study for Data test?"
    public var question: String
}

public enum TaskLink {
    /// The one open task with exactly this name.
    public static func exact(_ title: String, in items: [WorkItem]) -> WorkItem? {
        let key = CategoryRules.key(title)
        guard !key.isEmpty else { return nil }
        let hits = items.filter { $0.isOpen && CategoryRules.key($0.title) == key }
        return hits.count == 1 ? hits[0] : nil
    }

    /// The open task an untasked entry of yours looks like, to ask about once.
    public static func suggestion(for e: Entry, items: [WorkItem], declined: Set<UUID> = []) -> TaskLinkSuggestion? {
        guard e.taskId == nil, e.source == .you, e.repeats == nil, !declined.contains(e.id),
              let hit = TaskMatch.task(for: e.title, in: items) else { return nil }
        return TaskLinkSuggestion(entryId: e.id, taskId: hit.id, question: "Count toward \(hit.title)?")
    }

    /// Yes: the entry is that task's work, filed where the task is.
    @discardableResult
    public static func confirm(_ s: TaskLinkSuggestion, entries: inout [Entry], items: [WorkItem], tree: CategoryTree) -> Bool {
        guard let i = entries.firstIndex(where: { $0.id == s.entryId }), let item = items.first(where: { $0.id == s.taskId }) else { return false }
        entries[i].taskId = item.id
        if !entries[i].filedByYou {
            entries[i].category = tree.taskCategory(item, parent: item.parentId.flatMap { id in items.first { $0.id == id } })
        }
        return true
    }
}
