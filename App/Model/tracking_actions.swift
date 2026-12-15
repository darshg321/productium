import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    // MARK: Start buttons (D2)

    func startButtons(now: Date = Date()) -> QuickStarts.Ranked {
        memo("startButtons", now: now, extra: currentPlaceId?.uuidString ?? "") { rankButtons(now: now) }
    }

    private func rankButtons(now: Date) -> QuickStarts.Ranked {
        let covered = QuickStarts.covered(today: now, items: state.items, planned: state.entries.filter { $0.source == .plan }, calendar: cal)
        return state.quickStarts.ranked(entries: state.entries, now: now, place: currentPlaceId, covered: covered,
                                        book: state.dayRules, schoolDays: state.prefs.schoolDays, calendar: cal)
    }

    /// One tap: starts it with no AI call (the same path as "starting X" typed). B1: a long press can start it earlier.
    func start(_ b: QuickStart, at: Date? = nil) {
        let f = BoxFields(title: b.title, start: at.map { QuickParse.stamp(min($0, Date()), cal) }, category: b.category,
                          topics: b.topics.isEmpty ? nil : b.topics)
        applyUI([BoxOp(.entry, .start, f)], what: "button \(b.title)" + (at == nil ? "" : " earlier"), quiet: true)
        Haptics.start()
    }

    /// B2: "Started 10:05" on the running row, corrected.
    func moveRunningStart(to at: Date) {
        guard let r = running else { return }
        let f = BoxFields(start: QuickParse.stamp(min(at, Date()), cal))
        applyUI([BoxOp(.entry, .change, ref: EntryRef.entry(r.id, occurrence: nil), f)], what: "running start", quiet: true)
        Haptics.tap()
    }

    /// Starts something by name (a notification's start button, Siri, a Shortcut): the button's filing if there's one.
    func start(title: String, at: Date? = nil, source: String) {
        var f = BoxFields(title: title)
        if let b = state.quickStarts.button(for: title), !b.removed {
            f.title = b.title
            f.category = b.category
            f.topics = b.topics.isEmpty ? nil : b.topics
        } else if let task = QuickParse.task(named: title, in: state.items) {
            applyUI([BoxOp(.task, .start, ref: Ref.task(task.id))], what: "start \(task.title) (\(source))", quiet: true)
            return
        } else {
            f.category = state.categoryRules.category(for: title, tree: state.categories, scrollingApps: state.scrollingApps)
        }
        if let at { f.start = QuickParse.stamp(at, cal) }
        log(.intent, "start", ["title": title, "source": source])
        applyUI([BoxOp(.entry, .start, f)], what: "start \(title) (\(source))", quiet: true)
    }

    /// Stops the running entry (a notification's Done, Siri, a Shortcut, the Stop button).
    func stopRunning(source: String) {
        if running == nil, state.paused != nil { return clearPause() }
        guard let r = running else { return }
        resumedEnds = nil
        log(.intent, "stop", ["source": source])
        applyUI([BoxOp(.entry, .stop)], what: "stop (\(source))", quiet: true)
        stoppedTracking(r)
    }

    /// v2.1 §6.2: the XP shows where it was earned: "+42 XP · Chem lab report · Data Management Lv 7 · 41 h 20 m".
    func stoppedTracking(_ r: Entry) {
        Haptics.stop()
        guard let stopped = state.entries.first(where: { $0.id == r.id && $0.end != nil }),
              let line = Levels.sessionLine(stopped, ledger: state.ledger, goals: state.goals, items: state.items,
                                            tiles: state.quickStarts, tree: state.categories, now: Date()) else { return }
        toast = line
    }

    /// "What were you doing 3:10–4:30?" answered with a button: that stretch becomes a told entry.
    func logStretch(_ title: String, _ window: DateInterval, category: CategoryID? = nil) {
        let f = BoxFields(title: title, start: QuickParse.stamp(window.start, cal), end: QuickParse.stamp(min(window.end, Date()), cal),
                          category: category ?? state.quickStarts.button(for: title)?.category
                              ?? state.categoryRules.category(for: title, tree: state.categories, scrollingApps: state.scrollingApps))
        applyUI([BoxOp(.entry, .add, f)], what: "stretch \(title)")
    }

    /// An untracked stretch was work on a task.
    func logStretch(_ item: WorkItem, _ window: DateInterval) {
        let f = BoxFields(title: item.title, start: QuickParse.stamp(window.start, cal), end: QuickParse.stamp(min(window.end, Date()), cal),
                          task: Ref.task(item.id))
        applyUI([BoxOp(.entry, .add, f)], what: "stretch task")
    }

    /// The place you're at now (the last open visit's place), for ranking buttons and filing entries.
    var currentPlaceId: UUID? {
        guard let v = state.visits.last, v.departure == nil else { return nil }
        return state.placeBook.place(for: v)?.id
    }

    /// "Study 1h 10 of 2h" for the running entry's notification (I3), when a goal covers it.
    func goalLine(for e: Entry?) -> String? {
        guard let e else { return nil }
        return Goals.line(for: e, goals: state.goals, entries: state.entries, tree: state.categories, items: state.items,
                          now: Date(), book: state.dayRules,
                          calendar: cal)
    }

    /// Answers to "Slept about …?" (A7): yes confirms the estimate as yours.
    func confirmSleep(_ window: DateInterval) {
        state.prompts.sleepAnswered.insert(DayKeys.key(window.end, cal))
        let f = BoxFields(title: "Sleep", start: QuickParse.stamp(window.start, cal), end: QuickParse.stamp(window.end, cal),
                          category: CategoryTree.sleep)
        applyUI([BoxOp(.entry, .add, f)], what: "slept")
    }

    /// Study blocks that ended in the last 36 hours with no time tracked on them and no answer ("No") yet.
    var pendingOutcomes: [PlannedBlock] {
        Sessions.pending(plan: state.plan, entries: state.entries, now: Date()).filter { state.snoozed[$0.id] == nil }
    }

    // MARK: Running entry (D3: starting a task is starting an entry with its id)

    var running: Entry? { TimeLog.running(state.entries) }

    /// A planned session started from a notification or the Live Activity: its task starts as the box would (D3).
    func startFocus(_ b: PlannedBlock) {
        state.snoozed[b.id] = nil
        NotificationService.cancel(blockId: b.id)
        log(.log, "focus_start", ["block": b.title])
        if let item = b.itemId.flatMap({ id in state.items.first { $0.id == id } }) {
            startTask(item)
        } else {
            applyUI([BoxOp(.entry, .start, BoxFields(title: b.title, category: CategoryTree.studying))], what: "focus start", quiet: true)
        }
    }

    func startNowOrNext() {
        guard running?.taskId == nil else { return }
        let now = Date()
        // v2.0: the top of today's queue (Free Now's Start, the Live Activity's Start).
        if let top = todayBudget(now: now)?.queue.first { startQueued(top.itemId); return }
        if let b = state.plan.current(at: now), b.isStudy { startFocus(b); return }
        // The next study session, not just the next block (that's often dinner or wind-down).
        guard let n = state.plan.blocks.first(where: { $0.isStudy && $0.start > now }) else { return }
        if n.start.timeIntervalSince(now) < 90 * 60 { startFocus(n); return }
        if let item = n.itemId.flatMap({ id in state.items.first { $0.id == id } }) { startTask(item) }
    }

    func startFocus(blockId: UUID) {
        guard running?.taskId == nil else { return }
        if let b = state.plan.blocks.first(where: { $0.id == blockId }), b.isStudy, b.end > Date() { startFocus(b) }
        else { startNowOrNext() }
    }

    func recordMissedBlocks() {
        Avoidance.recordMissed(asked: state.dayPlans, entries: state.entries, in: &state.items, tree: state.categories,
                               now: Date(), calendar: cal)
    }

    func snooze(blockId: UUID, minutes: Int = 10) {
        guard let b = state.plan.blocks.first(where: { $0.id == blockId }) else { return }
        state.snoozed[blockId] = Date().addingTimeInterval(Double(minutes) * 60)
        Avoidance.record(.snoozed, itemId: b.itemId, in: &state.items, at: Date(), blockId: blockId)
        NotificationService.snooze(blockId: blockId, title: b.title, minutes: minutes)
        syncAlarms()
        commit(.save)
    }

    /// "Not Today" on a task notification (H.1): Finish Tomorrow for the block's task.
    func notToday(blockId: UUID) {
        guard let id = state.plan.blocks.first(where: { $0.id == blockId })?.itemId else { return }
        NotificationService.cancel(blockId: blockId)
        finishTomorrow(id, blockId: blockId)
    }

    /// Shows a moment now, or when the app is next opened if it happened from the Lock Screen or in the background.
    func present(_ m: LevelMoment) {
        if UIApplication.shared.applicationState == .active { rewardMoment = m } else { pendingReward = m }
    }

    /// A moment from the last 3 hours that wasn't seen yet.
    func showPendingReward() {
        guard let m = pendingReward else { return }
        pendingReward = nil
        if Date().timeIntervalSince(m.at) < 3 * 3600 { rewardMoment = m }
    }

    /// Re-plans, then a toast says what that changed today (or just acknowledges it).
    func logMood(_ mood: Int, energy: Int?, note: String?) {
        record(MoodEntry(mood: mood, energy: energy, note: note))
    }

    /// v2.1 §9: the two-axis check-in, with its optional word.
    func logMood(_ q: MoodQuadrant, word: String? = nil) {
        record(q.entry(word: word, at: Date()))
    }

    /// The word for the mood just logged ("tired"): kept as its note.
    func setMoodWord(_ word: String) {
        guard let i = state.moods.indices.last else { return }
        state.moods[i].note = word
        commit(.save, log: LogLine(.log, "mood_word", ["word": word]))
    }

    /// Logs a mood and says what it changed ("Low energy → today's goal 45 XP, lighter items first.").
    private func record(_ m: MoodEntry) {
        let before = state.plan, goal = goalToday
        state.moods.append(m)
        if state.integrations.health { HealthService.shared.logStateOfMind(m.mood) }
        commit(.replan, log: LogLine(.log, "mood", ["mood": "\(m.mood)", "energy": m.energy.map(String.init) ?? ""]))
        toast = MoodReplan.effect(m, goal: goal, before: before, after: state.plan, now: Date(), calendar: cal)
    }

    var todayMood: MoodEntry? { state.moods.filter { cal.isDateInToday($0.at) }.max { $0.at < $1.at } }

    // MARK: C1: Pause

    /// Ends what's running now and keeps it paused until Resume or Stop.
    func pauseRunning(source: String) {
        guard let r = running else { return }
        let end = resumedEnds ?? Sessions.block(for: r, in: state.plan, now: Date()).map(\.end)
        var es = state.entries
        state.paused = PausedSession.pause(entries: &es, plannedEnd: end, now: Date(), calendar: cal)
        state.entries = es
        resumedEnds = nil
        log(.intent, "pause", ["source": source, "title": r.title])
        Haptics.stop()
        afterLogChange()
        commit(.replan)
    }

    /// Starts the paused thing again; its countdown carries on from the time that was left.
    func resumePaused(source: String) {
        guard let p = state.paused else { return }
        let r = p.resume(now: Date())
        state.paused = nil
        log(.intent, "resume", ["source": source, "title": p.title])
        applyUI([r.op], what: "resume (\(source))", quiet: true)
        resumedEnds = r.ends
        Haptics.start()
        syncNowActivity()
    }

    /// Stop while paused: nothing after the pause is logged.
    func clearPause() {
        guard state.paused != nil else { return }
        state.paused = nil
        resumedEnds = nil
        commit(.replan)
    }
}
