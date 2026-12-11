import Foundation
import SwiftUI
import ProductiumCore

/// What views show that walks the log, kept until the state (or the minute) changes instead of redone each redraw.
extension AppModel {
    func taskRowFacts(now: Date) -> [UUID: TaskRowFacts] {
        memo("taskRowFacts", now: now) { TaskBoard.rowFacts(items: state.items, entries: state.entries, now: now) }
    }

    func goalSummaries(now: Date) -> [GoalSummary] {
        memo("goalSummaries", now: now) { state.goalSummaries(now: now, calendar: cal) }
    }

    func goalSuggestions(now: Date) -> [Goal] {
        memo("goalSuggestions", now: now) { suggestedGoals }
    }

    /// Unchanged while the picker is open: only a change to the state recomputes it.
    func gapActivities() -> [GapActivityGroup] {
        memo("gapActivities", now: .distantPast) { state.gapActivities() }
    }

    func ring(in range: DateInterval, now: Date) -> RingModel {
        memo("whereRing", now: now, extra: "\(range.start.timeIntervalSince1970)|\(range.end.timeIntervalSince1970)") {
            RingModel.make(entries: state.entries, tree: state.categories, range: range, now: now, forecast: [:],
                           book: state.dayRules, homeArrivals: state.homeArrivals(in: range), calendar: cal)
        }
    }

    func coverage(in range: DateInterval, now: Date) -> TimeLog.Coverage {
        memo("coverage", now: now, extra: "\(range.start.timeIntervalSince1970)|\(range.end.timeIntervalSince1970)") {
            TimeLog.coverage(state.past(in: range, now: now, calendar: cal))
        }
    }

    /// The next notifications, recomputed when the plan, the state or the minute changes.
    func comingUpNudges(now: Date) -> [PlannedNudge] {
        let extra = "\(state.plan.generatedAt.timeIntervalSince1970)|\(state.integrations.alarms)|\(state.snoozed.count)"
        return memo("comingUpNudges", now: now, extra: extra) { Array(NudgePlanner.plan(nudgeInput(now: now)).prefix(10)) }
    }

    /// Main-thread time of a Today computation, logged when slow (at most once per name per 10 minutes).
    private func threadCPUTime() -> Int {
        var t = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return t.tv_sec * 1000 + t.tv_nsec / 1_000_000
    }

    func notePerf(_ name: String, since started: Int) {
        let ms = threadCPUTime() - started
        guard ms >= 100, Date().timeIntervalSince(perfLogged[name] ?? .distantPast) > 600 else { return }
        perfLogged[name] = Date()
        let detail = ["what": name, "ms": "\(ms)", "entries": "\(state.entries.count)",
                      "foreground": "\(UIApplication.shared.applicationState == .active)"]
        Task { @MainActor in self.log(.lifecycle, "perf", level: .warn, detail) }
    }

    /// A Today computation, kept until the log (or the minute) changes. Array equality is O(1) when unchanged.
    func memo<T>(_ name: String, now: Date, extra: String = "", _ make: () -> T) -> T {
        let key = memoKey(state, minute: Int(now.timeIntervalSince1970 / 60), extra: extra)
        if let m = memos[name], m.key == key, let v = m.value as? T { return v }
        let started = threadCPUTime()
        let v = make()
        notePerf(name, since: started)
        memos[name] = (key: key, value: v as Any)
        return v
    }

    func memoKey(_ state: AppState, minute: Int, extra: String = "") -> MemoKey {
        let inputs = MemoInputs(state)
        if memoInputs != inputs {
            memoInputs = inputs
            memoRevision &+= 1
        }
        return MemoKey(revision: memoRevision, minute: minute, extra: extra)
    }

    func releaseCaches() {
        log(.lifecycle, "memory_warning")
        memos.removeAll()
        memoInputs = nil
        ringResults.removeAll()
        draftImageCache.removeAll()
    }
}

/// What Today's computations read; compared before reusing a memo.
struct MemoKey: Equatable {
    let revision: Int
    let minute: Int
    let extra: String
}

struct MemoInputs: Equatable {
    let entries: [Entry]
    let items: [WorkItem]
    let categories: CategoryTree
    let dayRules: DayRuleBook
    let dayPlans: [DayKey: [UUID: Int]]
    let planHistory: [DayKey: [PlannedBlock]]
    let quickStarts: QuickStarts
    let goals: [Goal]
    let taper: ScreenTaper
    let prefs: Preferences

    init(_ state: AppState) {
        entries = state.entries; items = state.items; categories = state.categories; dayRules = state.dayRules
        dayPlans = state.dayPlans; planHistory = state.planHistory; quickStarts = state.quickStarts; goals = state.goals; taper = state.taper
        prefs = state.prefs
    }
}
