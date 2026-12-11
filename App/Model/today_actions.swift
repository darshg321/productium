import Foundation
import UIKit
import ProductiumCore

extension AppModel {
    // MARK: v1.5: how focused a session was

    /// 1 unfocused, 2 focused; 0 = you skipped the question.
    func rateFocus(_ id: UUID, _ focus: Int) {
        guard let i = state.entries.firstIndex(where: { $0.id == id }) else { return }
        state.entries[i].focus = focus
        log(.log, "focus_rated", ["title": state.entries[i].title, "focus": "\(focus)"])
        NotificationService.clearDelivered(prefixes: ["rate.\(id)"])
        Haptics.tap()
        save()
    }

    // MARK: v1.8: how much is left, after stopping task work

    var progressToAsk: (entry: Entry, item: WorkItem)? {
        guard let e = TaskProgress.toAsk(entries: state.entries, items: state.items, now: Date()), let id = e.taskId,
              let item = state.items.first(where: { $0.id == id }) else { return nil }
        return (e, item)
    }

    /// A choice, a typed time left, or neither (skipped: not asked again for this session).
    func answerProgress(_ id: UUID, choice: TaskProgress.Choice? = nil, left: Int? = nil) {
        guard let i = state.items.firstIndex(where: { $0.id == id }) else { return }
        let before = state.items[i].estimateMinutes
        TaskProgress.answer(&state.items[i], choice: choice, left: left, entries: state.entries, now: Date())
        let item = state.items[i]
        log(.log, "progress_answered", ["task": item.title, "choice": choice?.rawValue ?? (left == nil ? "skip" : "left"),
                                        "left": item.progress?.minutes.map(String.init) ?? "", "estimate": "\(before)→\(item.estimateMinutes)"])
        if let m = item.progress?.minutes { toast = "\(item.title): about \(minutesLabel(m)) left" }
        Haptics.tap()
        replan()
    }

    // MARK: D: the rings

    var ringLimit: Int { DayRings.limit(goals: state.goals, taper: state.taper, tree: state.categories) }

    func rings(_ day: Date) -> DayRings {
        let now = Date(), cal = cal
        let id = DayKeys.key(day, cal)
        let snapshot = state
        let minute = cal.isDate(day, inSameDayAs: now) ? Int(now.timeIntervalSince1970 / 60) : 0
        let key = memoKey(snapshot, minute: minute)
        let cached = ringResults[id]
        if cached?.key != key, ringRequests[id] == nil {
            ringRequests[id] = key
            Task { [weak self] in
                let value = await Task.detached(priority: .userInitiated) {
                    DayRings.make(day, state: snapshot, now: now, calendar: cal)
                }.value
                guard let self else { return }
                self.ringRequests.removeValue(forKey: id)
                self.ringResults[id] = (key, value)
                if self.ringResults.count > 35, let oldest = self.ringResults.keys.min() {
                    self.ringResults.removeValue(forKey: oldest)
                }
                if cal.isDateInToday(day) { self.syncNowActivity() }
            }
        }
        return cached?.value ?? DayRings(workMinutes: 0, workGoal: 0, wakingMinutes: 0, trackedMinutes: 0,
                                         gaps: 0, limitMinutes: 0, limitGoal: ringLimit)
    }

    /// F1: the days the rings page through (oldest first, up to 30, from when you started).
    var ringDays: [Date] {
        let today = cal.startOfDay(for: Date())
        let first = max(trackingStart, cal.date(byAdding: .day, value: -29, to: today) ?? today)
        let n = max(0, cal.dateComponents([.day], from: first, to: today).day ?? 0)
        return (0...n).compactMap { cal.date(byAdding: .day, value: $0 - n, to: today) }
    }

    /// Today's resolved log (Today's cards share one computation per minute).
    func todaySlices(_ now: Date) -> [LogSlice] {
        memo("todaySlices", now: now) {
            TimeLog.past(state.entries, in: Days.dayInterval(now, cal), now: now, book: state.dayRules, calendar: cal)
        }
    }

    /// The Work ring closing gets the goal celebration (once a day; the Tracked ring has the tracked-day one at bedtime).
    func checkRings() {
        let now = Date()
        let key = memoKey(state, minute: Int(now.timeIntervalSince1970 / 60))
        if let cached = ringResults[DayKeys.key(now, cal)], cached.key == key, cached.value.workClosed {
            celebrate(.goalClosed(title: "Work", weekly: false, daysThisMonth: nil))
        }
    }

    // MARK: A: the activity grid

    /// Onboarding: the templates, minus the ones you unticked.
    func seedGrid(skipping: Set<String>, schoolDefaults: Bool = true) {
        state.quickStarts.seedTemplates(at: Date(), skip: skipping)
        if !schoolDefaults,
           let i = state.quickStarts.buttons.firstIndex(where: { $0.title == "Commute" && $0.origin == .template }) {
            state.quickStarts.buttons[i].topics.removeAll { $0 == "To school" }
        }
        save()
    }

    func pinTile(_ b: QuickStart, at slot: Int?) {
        state.quickStarts.pin(b.id, at: slot)
        save()
    }

    func hideTile(_ b: QuickStart) {
        state.quickStarts.remove(b.id)
        log(.log, "tile_hidden", ["title": b.title])
        save()
    }
}
