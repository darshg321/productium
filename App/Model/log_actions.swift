import Foundation
import SwiftUI
import UIKit
import ProductiumCore

extension AppModel {
    // MARK: Applying

    /// A tap or swipe: applied as the box would (approved, since you did it), logged, replanned. No conversation turn.
    @discardableResult
    func applyUI(_ ops: [BoxOp], what: String, quiet: Bool = false) -> BoxReceipt {
        if !quiet { clearUndo() }
        let r = applyBoxOps(ops, now: Date(), approved: true)
        log(.log, "ui", ["what": what, "lines": r.lines.joined(separator: " | "), "problems": r.problems.joined(separator: " | ")])
        if !quiet { if let p = r.problems.first { toast = p } else if let l = r.lines.last { toast = l } }
        replan()
        return r
    }

    // MARK: Entries (B7, C4, O11)

    /// Every occurrence on a day, as every screen shows it (skipped ones too, for the sheet).
    func dayEntries(_ day: Date, includeSkipped: Bool = false) -> [DayEntry] {
        Days.on(day, state.entries, now: Date(), book: state.dayRules, calendar: cal, includeSkipped: includeSkipped)
            .filter { cal.isDate($0.start, inSameDayAs: day) || $0.end > cal.startOfDay(for: day) }
    }

    /// Swipe right: yes, it happened.
    func confirm(_ d: DayEntry) {
        applyUI([BoxOp(.entry, .confirm, ref: d.ref)], what: "confirm", quiet: true)
        Haptics.tap()
    }

    /// Swipe left: no, it didn't (then "what instead?").
    func reject(_ d: DayEntry) {
        applyUI([BoxOp(.entry, .skip, ref: d.ref)], what: "reject", quiet: true)
        Haptics.tap()
    }

    /// v1.8: takes back a rejection (the Undo after deleting an automatic log).
    func unreject(_ ref: String) {
        guard let parsed = EntryRef.parse(ref), let i = state.entries.firstIndex(where: { $0.id.uuidString.lowercased().hasPrefix(parsed.id) })
        else { return }
        let key = parsed.occurrence ?? DayKeys.key(state.entries[i].start, cal)
        guard state.entries[i].marks[key] == .skipped else { return }
        state.entries[i].marks[key] = nil
        afterLogChange()
        replan()
    }

    func confirmAll(in range: DateInterval) {
        let now = Date()
        let slices = TimeLog.past(state.entries, in: range, now: now, book: state.dayRules, calendar: cal)
        confirmAll(TimeLog.confirmationQueue(slices, now: now, tree: state.categories, schoolDay: isSchoolDay(range.start)))
    }

    func confirmAll(_ entries: [DayEntry]) {
        guard !entries.isEmpty else { return }
        applyUI(entries.map { BoxOp(.entry, .confirm, ref: $0.ref) }, what: "confirm all", quiet: true)
        toast = "Confirmed \(entries.count)"
        Haptics.success()
    }

    func movePlannedSession(_ entry: DayEntry, by minutes: Int, within day: DateInterval) {
        guard entry.isPlannedSession, entry.start > Date(),
              let item = state.items.first(where: { $0.id == entry.taskId && $0.isOpen }) else { return }
        let start = entry.start.addingTimeInterval(Double(minutes) * 60)
        let end = entry.end.addingTimeInterval(Double(minutes) * 60)
        guard start >= max(day.start, Date().addingTimeInterval(60), item.notBefore ?? day.start),
              end <= min(day.end, item.due) else {
            toast = "Choose a future time on this day before the deadline"
            return
        }
        let occupied = dayEntries(day.start).contains {
            $0.id != entry.id && !$0.entry.open && ($0.busy || state.categories.isUnder($0.category, CategoryTree.sleep))
                && $0.start < end && $0.end > start
        }
        guard !occupied else {
            toast = "That time is already booked"
            return
        }
        let fields = BoxFields(start: QuickParse.stamp(start, cal), end: QuickParse.stamp(end, cal))
        applyUI([BoxOp(.entry, .change, ref: entry.ref, fields)], what: "reschedule session")
    }

    /// The entry sheet's Save: one change, as the box would make it. A new category is a correction (C4).
    func save(_ d: DayEntry, title: String, start: Date, end: Date?, category: CategoryID, topics: [String], note: String?) {
        var f = BoxFields()
        if title != d.title { f.title = title }
        if start != d.start { f.start = QuickParse.stamp(start, cal) }
        if let end, end != d.end, !d.running { f.end = QuickParse.stamp(end, cal) }
        if category != d.category { f.category = category }
        if topics != d.entry.topics { f.topics = topics }
        if note != d.entry.note { f.note = note ?? "" }
        let r = applyUI([BoxOp(.entry, .change, ref: d.ref, f)], what: "edit")
        if category != d.category {
            state.categoryRules.correct(title, from: d.category, to: category, at: Date())
            let changed = Set(r.before.keys)
            for i in state.entries.indices where changed.contains(state.entries[i].id) && state.entries[i].category == category {
                state.entries[i].filedByYou = true
            }
            save()
        }
    }

    /// "Also move the 14 other 'Shower' entries?" Returns how many moved.
    @discardableResult
    func moveSimilar(title: String, to category: CategoryID) -> Int {
        let k = CategoryRules.key(title)
        var n = 0
        for i in state.entries.indices where CategoryRules.key(state.entries[i].title) == k && state.entries[i].category != category
            && state.entries[i].source != .plan {
            state.entries[i].category = category
            state.entries[i].filedByYou = true
            n += 1
        }
        state.categoryRules.learn(title, category, byYou: true, at: Date())
        log(.log, "move_similar", ["title": title, "count": "\(n)"])
        replan()
        return n
    }

    func similarCount(_ title: String, besides id: UUID, category: CategoryID) -> Int {
        let k = CategoryRules.key(title)
        return state.entries.filter { $0.id != id && $0.source != .plan && CategoryRules.key($0.title) == k && $0.category != category }.count
    }

    func remove(_ d: DayEntry) { applyUI([BoxOp(.entry, .remove, ref: d.ref)], what: "remove") }

    // MARK: Tasks (D3, H5)

    /// Starting a task = starting an entry with its id (D3).
    func startTask(_ item: WorkItem) {
        applyUI([BoxOp(.task, .start, ref: Ref.task(item.id))], what: "start task", quiet: true)
        Haptics.start()
    }

    /// What the track record says about a task like this (H2), for its sheet and the add-task reply.
    func trackWarning(for item: WorkItem) -> String? { state.taskHistory.warning(for: item) }

    // MARK: Goals (I)

    var goalsAll: [Goal] { Goals.all(state.goals) }

    func progress(_ g: Goal, at day: Date? = nil) -> GoalProgress {
        Goals.progress(g, entries: state.entries, tree: state.categories, items: state.items, now: Date(), book: state.dayRules,
                       calendar: cal, at: day)
    }

    var suggestedGoals: [Goal] {
        Goals.suggest(entries: state.entries, tree: state.categories, existing: state.goals, now: Date(), book: state.dayRules, calendar: cal)
    }

    func addGoal(_ g: Goal) {
        var g = g
        g.origin = g.origin == .builtIn ? .you : g.origin
        state.goals.removeAll { $0.measure == g.measure && $0.period == g.period && $0.direction == g.direction }
        state.goals.append(g)
        log(.log, "goal_added", ["title": g.title, "target": "\(g.target)", "origin": g.origin.rawValue])
        save()
    }

    func removeGoal(_ id: UUID) { state.goals.removeAll { $0.id == id }; save() }

    /// Closing a goal, keeping a limit, a fully tracked day, beating your usual: checked after each replan, each once a day.
    func checkGoalMoments() {
        let now = Date()
        let month = cal.dateInterval(of: .month, for: now)
        let days = (month.map { m in stride(from: m.start, to: min(m.end, now), by: 86400).map { $0 } } ?? []).filter(isTracked)
        for g in state.goals where g.active && g.direction == .atLeast {
            let p = progress(g)
            if p.met {
                let n = g.period == .day ? Goals.daysMet(g, days: days, entries: state.entries, tree: state.categories, items: state.items,
                                                        now: now, book: state.dayRules, calendar: cal) : nil
                celebrate(.goalClosed(title: g.title, weekly: g.period == .week, daysThisMonth: n))
            }
        }
        // At bedtime: limits kept and the tracking goal.
        guard let bed = state.plan.blocks.first(where: { $0.kind == .sleep && cal.isDate($0.start, inSameDayAs: now) })?.start,
              now >= bed.addingTimeInterval(-20 * 60), now < bed.addingTimeInterval(3 * 3600) else { return }
        for g in state.goals where g.active && g.direction == .atMost && g.period == .day {
            let p = progress(g)
            if p.met { celebrate(.limitKept(title: g.title, minutes: p.value, limit: g.target)) }
        }
        if progress(Goal.trackingGaps).met {
            let n = Goals.daysMet(Goal.trackingGaps, days: days, entries: state.entries, tree: state.categories, items: state.items,
                                  now: now, book: state.dayRules, calendar: cal)
            celebrate(.trackedDay(daysThisMonth: max(1, n)))
        }
    }

    // MARK: Day score and the forecast (G.0a, G.0c)

    /// The first day you used Productium (see `AppState.trackingSince`).
    var trackingStart: Date { cal.startOfDay(for: state.trackingSince ?? Date()) }

    /// A day the log can say something about. Health and Screen Time from before it still count; the log doesn't.
    func isTracked(_ day: Date) -> Bool { cal.startOfDay(for: day) >= trackingStart }

    /// The day's score, or nil for a day before you used Productium.
    func trackedScore(_ day: Date) -> DayScore? { isTracked(day) ? dayScore(day) : nil }

    func dayScore(_ day: Date) -> DayScore {
        DayScore.make(day, state: state, now: Date(), calendar: cal)
    }

    /// Today's score against the median of your similar days (the last 4 same weekdays): (score, usual, label, top differences).
    func scoreVsUsual(_ now: Date) -> (Int, Int, String, [String])? {
        let today = cal.startOfDay(for: now)
        let weekday = cal.component(.weekday, from: today)
        let same = (1...28).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
            .filter { cal.component(.weekday, from: $0) == weekday && isTracked($0) }.prefix(4)
        let scores = same.map { dayScore($0).score }.sorted()
        guard scores.count >= 3 else { return nil }
        let usual = scores[scores.count / 2]
        let minutes = { (d: Date) in
            DayCompare.minutes(d, entries: self.state.entries, tree: self.state.categories, now: Date(), book: self.state.dayRules, calendar: self.cal)
        }
        let diffs = DayCompare.changes(today: minutes(today), usual: same.map(minutes), tree: state.categories)
            .map { "\($0.name) \($0.minutes >= 0 ? "+" : "−")\(minutesLabel(abs($0.minutes)))" }
        return (dayScore(today).score, usual, "usual \(DateFormatter.local("EEEE", cal).string(from: today))", diffs)
    }

    func addFeedback(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        state.feedback.append(Feedback(at: Date(), text: t, appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String))
        log(.lifecycle, "feedback", ["chars": "\(t.count)"])
        save()
    }

    /// Edits a note's text (its date and version stay); an empty text deletes it.
    func updateFeedback(_ id: UUID, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = state.feedback.firstIndex(where: { $0.id == id }) else { return }
        if t.isEmpty { state.feedback.remove(at: i) } else { state.feedback[i].text = t }
        save()
    }

    func deleteFeedback(_ id: UUID) {
        state.feedback.removeAll { $0.id == id }
        save()
    }

    /// How much of `day` (awake) has something in it already.
    func plannedShare(_ day: Date) -> PlannedShare {
        PlannedShare.make(day, entries: state.entries, tree: state.categories, now: Date(), book: state.dayRules, calendar: cal)
    }

    /// The last 7 days, for Review → Your Week.
    func weekRecap() async -> WeekRecap? {
        let snapshot = state, cal = cal, now = Date(), first = trackingStart
        let key = memoKey(snapshot, minute: Int(now.timeIntervalSince1970 / 60))
        if let cache = recapCache, cache.key == key, cache.moods == snapshot.moods, cache.first == first { return cache.value }
        let value = await Task.detached(priority: .userInitiated) {
            let today = cal.startOfDay(for: now)
            func days(_ offsets: [Int]) -> [Date] {
                offsets.compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.filter { $0 >= first }
            }
            func score(_ day: Date) -> DayScore {
                DayScore.make(day, state: snapshot, now: now, calendar: cal)
            }
            let week = days(Array((0..<7).reversed()))
            return WeekRecap.make(days: week, scores: week.map(score), before: days(Array(7..<35)).map(score),
                                  entries: snapshot.entries, tree: snapshot.categories, moods: snapshot.moods,
                                  now: now, book: snapshot.dayRules, taper: snapshot.taper, calendar: cal)
        }.value
        recapCache = (key, snapshot.moods, first, value)
        return value
    }
}

enum Haptics {
    static func start() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func stop() {
        let g = UIImpactFeedbackGenerator(style: .light)
        g.impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { g.impactOccurred() }
    }
    static func tap() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}
