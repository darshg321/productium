import Foundation
import ProductiumCore

extension AppModel {
    /// v1.8: Opus's background second look at tasks whose steps were just approved, one at a time, after the Box.
    func refinePass() async {
        guard !busy.contains(.refine), aiAllowed(.refine) else { return }
        busy.insert(.refine)
        defer { busy.remove(.refine) }
        while let parent = state.items.first(where: { $0.isOpen && $0.refinement?.isPending == true }) {
            guard !busy.contains(.dump), aiAllowed(.refine) else { return }
            if Date().timeIntervalSince(parent.refinement?.requestedAt ?? Date()) > 3 * 86400 {
                finishRefinement(parent.id) { $0.failed = true }
                continue
            }
            let asked = TaskRefinements.numbered(parent, items: state.items).map(\.id)
            let user = TaskRefinements.prompt(parent, items: state.items, history: state.taskHistory, calendar: cal)
            do {
                let reply = try await ClaudeClient.shared.structured(feature: .refine, system: TaskRefinements.system, user: user,
                                                                     schema: RefinementReply.schema, as: RefinementReply.self,
                                                                     maxTokens: 1500)
                guard let current = state.items.first(where: { $0.id == parent.id }), current.isOpen,
                      var r = current.refinement, r.isPending else { continue }
                TaskRefinements.read(reply, into: &r, asked: asked, items: state.items, now: Date())
                finishRefinement(parent.id) { $0 = r }
                log(.ai, "refined", ["task": Ref.task(parent.id), "changes": "\(r.changes?.count ?? 0)", "added": "\(r.newSteps?.count ?? 0)"])
            } catch {
                log(.ai, "refine_failed", level: .warn, ["error": error.localizedDescription])
                return
            }
        }
    }

    private func finishRefinement(_ id: UUID, _ change: (inout TaskRefinement) -> Void) {
        guard let i = state.items.firstIndex(where: { $0.id == id }), var r = state.items[i].refinement else { return }
        change(&r)
        state.items[i].refinement = r
        commit(.save)
    }

    func applyRefinement(_ id: UUID) {
        let n = TaskRefinements.apply(id, in: &state, now: Date())
        commit(.replan, log: LogLine(.ai, "refinement_applied", ["task": Ref.task(id), "changes": "\(n)"]), toast: n == 0 ? "Nothing to change: the steps were edited since." : "Updated \(n) step\(n == 1 ? "" : "s").")
    }

    func dismissRefinement(_ id: UUID) {
        finishRefinement(id) { $0.dismissed = true }
    }
}
