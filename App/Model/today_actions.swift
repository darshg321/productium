import Foundation
import UIKit
import ProductiumCore

extension AppModel {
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
        commit(.replan)
    }

    // MARK: Today's fixed points and the Tomorrow card

    /// "Chem 13:10 · free from 19:40 · bed 22:30".
    func dayAnchors(now: Date) -> String? { DayAnchors.line(plan: state.plan, now: now, calendar: cal) }

    /// From tonight's wind-down on.
    func tomorrowBrief(now: Date) -> TomorrowBrief? {
        TomorrowBrief.make(plan: state.plan, items: state.items, windDownMinutes: state.prefs.windDownMinutes, now: now, calendar: cal)
    }

    /// How to do a planned task session: the planner's instruction for it, else the task's first step.
    func sessionHow(_ day: DayEntry) -> String? {
        guard day.isPlannedSession, let id = day.taskId, let item = state.items.first(where: { $0.id == id }) else { return nil }
        let hint = state.plan.blocks.first { $0.id == day.entry.id }?.hint ?? (day.source == .plan ? day.entry.note : nil)
        return NextActions.how(item, hint: hint, items: state.items)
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

    /// Today's resolved log (Today's cards share one computation per minute).
    func todaySlices(_ now: Date) -> [LogSlice] {
        memo("todaySlices", now: now) {
            state.past(in: Days.dayInterval(now, cal), now: now, calendar: cal)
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
        commit(.save)
    }

    func hideTile(_ b: QuickStart) {
        state.quickStarts.remove(b.id)
        commit(.save, log: LogLine(.log, "tile_hidden", ["title": b.title]))
    }
}
