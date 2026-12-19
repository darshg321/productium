import Foundation
import EventKit
import ProductiumCore

@MainActor
final class ReminderService {
    static let shared = ReminderService()
    private let store = EKEventStore()

    var authorized: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    func requestAccess() async -> Bool { (try? await store.requestFullAccessToReminders()) ?? false }

    private func list() -> EKCalendar? {
        if let id = LocalStore.defaults.string(forKey: LocalStore.Key.reminderList), let c = store.calendar(withIdentifier: id) { return c }
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = AppInfo.name
        c.source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first { $0.sourceType == .local }
        guard (try? store.saveCalendar(c, commit: true)) != nil else { return nil }
        LocalStore.defaults.set(c.calendarIdentifier, forKey: LocalStore.Key.reminderList)
        return c
    }

    /// nil when EventKit never answers (its handler can go missing; refresh awaits this).
    private func fetch(_ cal: EKCalendar) async -> [EKReminder]? {
        let store = self.store
        var request: Any?
        let got: [EKReminder]? = await awaitCallback(timeout: 15, fallback: nil) { done in
            request = store.fetchReminders(matching: store.predicateForReminders(in: [cal])) { done($0 ?? []) }
        }
        if got == nil, let request { store.cancelFetchRequest(request) }
        return got
    }

    /// Two-way: titles follow the plan, missing tasks are added, gone ones removed, ticked-off ones complete the task.
    func sync(_ model: AppModel) async {
        guard model.state.integrations.reminders, authorized, let cal = list() else { return }
        guard let rs = await fetch(cal) else {
            model.log(.sensor, "reminders_timeout", level: .error)
            return
        }
        let items = rs.map { r in
            ReminderItem(id: r.calendarItemIdentifier, title: r.title ?? "", completed: r.isCompleted,
                         taskId: r.url.flatMap { $0.host == "task" ? UUID(uuidString: $0.lastPathComponent) : nil })
        }
        var next: [UUID: Date] = [:]
        for b in model.state.plan.blocks where b.isStudy && b.start > Date() {
            if let id = b.itemId, next[id] == nil { next[id] = b.start }
        }
        let d = ReminderMirror.diff(tasks: model.state.items, reminders: items, next: next, calendar: model.cal)
        for id in d.completeTasks { model.complete(id) }
        for (taskId, title) in d.create {
            let r = EKReminder(eventStore: store)
            r.calendar = cal
            r.title = title
            r.url = AppInfo.url("task/\(taskId.uuidString)")
            if let t = model.state.items.first(where: { $0.id == taskId }) {
                r.dueDateComponents = model.cal.dateComponents([.year, .month, .day, .hour, .minute], from: t.due)
            }
            try? store.save(r, commit: false)
        }
        for (id, title) in d.retitle {
            if let r = rs.first(where: { $0.calendarItemIdentifier == id }) { r.title = title; try? store.save(r, commit: false) }
        }
        for id in d.delete {
            if let r = rs.first(where: { $0.calendarItemIdentifier == id }) { try? store.remove(r, commit: false) }
        }
        try? store.commit()
        if !(d.create.isEmpty && d.retitle.isEmpty && d.delete.isEmpty && d.completeTasks.isEmpty) {
            model.log(.sensor, "reminders", ["add": "\(d.create.count)", "retitle": "\(d.retitle.count)", "delete": "\(d.delete.count)",
                                             "completed": "\(d.completeTasks.count)"])
        }
    }
}
