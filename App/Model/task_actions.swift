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
            let stepsLeft = item.parentId.map { p in state.items.filter { $0.parentId == p && $0.isOpen }.count } ?? 0
            let today = cal.startOfDay(for: Date())
            let daysEarly = max(0, cal.dateComponents([.day], from: today, to: cal.startOfDay(for: item.due)).day ?? 0)
            celebrate(.itemDone(title: item.title, isStep: item.parentId != nil, stepsLeft: stepsLeft, daysEarly: daysEarly))
            toast = StepProgress.make(items: state.items, history: state.taskHistory, now: Date(), calendar: cal).receipt(title: item.title)
            for (group, pick) in groupPicks where !pick.done && groupPickItem(pick)?.id == id { Task { await markGroupPickDone(group) } }
        } else {
            log(.log, "task_cleared", ["title": item.title, "why": why ?? ""])
            toast = "Cleared. It's counted, so Productium learns from it."
        }
        toastUndo = id
    }
}
