import Foundation
import ProductiumCore

extension AppModel {
    func reopen(_ id: UUID) {
        guard let item = state.items.first(where: { $0.id == id }), !item.isOpen else { return }
        let receipt = applyUI([BoxOp(.task, .change, ref: Ref.task(id), BoxFields(text: "reopen"))], what: "reopen task", quiet: true)
        guard !receipt.lines.isEmpty else { return }
        log(.log, "task_reopened", ["title": item.title])
    }

    func complete(_ id: UUID) {
        finishTask(id, as: .done)
    }

    func clear(_ id: UUID, why: String?) {
        finishTask(id, as: .drop, why: why)
    }

    private func finishTask(_ id: UUID, as verb: BoxOp.Verb, why: String? = nil) {
        guard let item = state.items.first(where: { $0.id == id }) else { return }
        let previous = running
        let receipt = applyUI([BoxOp(.task, verb, ref: Ref.task(id), BoxFields(note: why))], what: "task \(verb.rawValue)", quiet: true)
        guard !receipt.lines.isEmpty else { return }
        if let previous, previous.id != running?.id {
            if verb == .drop { stoppedTracking(previous) }
        }
        if verb == .done {
            guard state.items.first(where: { $0.id == id })?.isDone == true else {
                toast = receipt.lines.last
                return
            }
            toast = StepProgress.make(items: state.items, history: state.taskHistory, now: Date(), calendar: cal).receipt(title: item.title)
        } else {
            log(.log, "task_cleared", ["title": item.title, "why": why ?? ""])
            toast = "Cleared. It's counted, so Productium learns from it."
        }
        toastUndo = id
    }

    func approveTask(_ item: WorkItem, replacing: Bool, steps: [TaskApprovalStep], source: TaskSourceLink?) throws {
        var next = state
        try TaskApproval.save(item, replacing: replacing, steps: steps, source: source, in: &next, now: Date(), calendar: cal)
        let root = item.parentId ?? item.id
        if let i = next.items.firstIndex(where: { $0.id == root }), !steps.isEmpty {
            _ = TaskRefinements.request(&next.items[i], items: next.items, now: Date())
        }
        if source != nil { try persistApproval(next) } else { state = next }
        commit(.replan)
        Task { await refinePass() }
    }

    func dismissTaskRequest(_ source: TaskSourceLink) throws {
        guard state.taskApprovalReceipts[source.key] == nil else { return }
        var next = state
        next.taskApprovalReceipts[source.key] = TaskApprovalReceipt()
        try persistApproval(next)
    }

    private func persistApproval(_ next: AppState) throws {
        saveTask?.cancel()
        if Persistence.save(next) != nil {
            save()
            throw CocoaError(.fileWriteUnknown)
        }
        state = next
    }

    /// A task from outside the box, unless one with its title is due the same day.
    func add(_ item: WorkItem) {
        guard insertNew(item) else { return }
        commit(.replan, log: LogLine(.log, "task_added", ["title": item.title]))
    }

    /// `add` without the replan, for a sync that adds several and replans once.
    @discardableResult
    func insertNew(_ item: WorkItem) -> Bool {
        let dup = state.items.contains {
            $0.title.lowercased() == item.title.lowercased() && cal.isDate($0.due, inSameDayAs: item.due)
        }
        guard !dup else { return false }
        state.items.append(item)
        followUp(new: item)
        return true
    }

    /// v2.0 §5.4 #7: one splitter, at intake, for anything 90 minutes or more or with a source document.
    func followUp(new item: WorkItem) {
        if TaskSplit.isNeeded(item, items: state.items) { Task { await decompose(item.id) } }
    }

    /// The task sheet's edits. Done, cleared and reopened go through the box, so the track record follows.
    func update(_ item: WorkItem) {
        guard let i = state.items.firstIndex(where: { $0.id == item.id }) else { return }
        let was = state.items[i]
        var edited = item
        edited.state = was.state
        edited.doneAt = was.doneAt
        state.items[i] = edited
        guard item.state != was.state else { return commit(.replan) }
        switch item.state {
        case .done: complete(item.id)
        case .dropped: clear(item.id, why: nil)
        case .open: reopen(item.id)
        }
    }

    /// Not before tomorrow (it keeps its due), counted as put off. `blockId`: Not Today on that block's notification.
    func finishTomorrow(_ id: UUID, blockId: UUID? = nil) {
        if running?.taskId == id { stopRunning(source: "tomorrow") }
        guard let i = state.items.firstIndex(where: { $0.id == id }) else { return }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let title = state.items[i].title, later = state.items[i].due > tomorrow
        if later { state.items[i].notBefore = tomorrow }
        Avoidance.record(.cantToday, itemId: id, in: &state.items, at: Date(), reason: blockId == nil ? "Finish tomorrow" : "Not today",
                         blockId: blockId)
        commit(.replan, log: LogLine(blockId == nil ? .log : .notification, blockId == nil ? "finish_tomorrow" : "not_today", ["task": title]),
               toast: later ? "\(title): the rest is planned from tomorrow" : "\(title) is due today, so it stays on today's plan")
    }

    /// A past-due task is due at the end of tomorrow, so it's planned again.
    func moveToTomorrow(_ id: UUID) {
        guard let i = state.items.firstIndex(where: { $0.id == id }),
              let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) else { return }
        state.items[i].due = Days.endOfDay(tomorrow, cal)
        commit(.replan, log: LogLine(.log, "task_moved_tomorrow", ["task": state.items[i].title]), toast: "\(state.items[i].title): due tomorrow")
    }

    func delete(_ id: UUID) {
        // A deleted calendar import isn't imported again on the next sync.
        for t in state.items where (t.id == id || t.parentId == id) && t.externalId?.hasPrefix("cal:") == true {
            state.dismissed.insert(t.externalId!)
        }
        applyUI([BoxOp(.task, .remove, ref: Ref.task(id))], what: "delete task")
    }

    func decompose(_ id: UUID) async {
        guard let item = state.items.first(where: { $0.id == id }), aiAllowed(.breakdown),
              TaskSplit.isNeeded(item, items: state.items) else { return }
        busy.insert(.decompose)
        defer { busy.remove(.decompose) }
        let user = TaskSplit.request(item, history: state.taskHistory, focusMinutes: Int(state.learned.focusMinutes.rounded()),
                                     aboutMe: aboutMe, now: Date(), calendar: cal)
        do {
            let reply = try await ClaudeClient.shared.structured(feature: .breakdown, system: TaskSplit.system, user: user,
                                                                 schema: TaskSplit.schema, as: TaskSplit.Reply.self, maxTokens: 1500,
                                                                 accept: { $0.steps.count >= 2 })
            let added = TaskSplit.apply(reply, to: id, items: &state.items, now: Date())
            guard added > 0 else { return }
            commit(.replan, log: LogLine(.ai, "task_split", ["task": Ref.task(id), "steps": "\(added)"]),
                   toast: "Split “\(item.title)” into \(added) steps.")
        } catch {
            log(.ai, "split_failed", level: .warn, ["task": Ref.task(id), "error": error.localizedDescription])
        }
    }
}
