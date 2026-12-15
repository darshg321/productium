import Foundation
import SwiftUI
import WidgetKit
import ProductiumCore

// v2.0: the day as a budget and a queue. Where it stands, labelling a gap in pieces, closing the day, how a session
// felt, the runaway stop, and levels.

extension AppModel {
    /// Where today stands (one line, the forecast, the offer), kept until the state, the plan or the minute changes.
    func standing(now: Date) -> DayStanding {
        memo("standing", now: now, extra: "\(state.plan.generatedAt.timeIntervalSince1970)|\(running?.id.uuidString ?? "")") {
            dayStanding(now: now)
        }
    }

    func todayBudget(now: Date) -> DayBudget? { state.plan.budget(on: now, calendar: cal) }

    /// Something for Today's one alert: a setup problem, a build about to expire, or a deadline needing a decision.
    func hasAlert(now: Date) -> Bool {
        !setupProblems.isEmpty || !fitDecisions.isEmpty || (signatureExpiry.map { $0.timeIntervalSince(now) < 2 * 86400 } ?? false)
    }

    /// Open work, for "When you're ahead".
    var openWork: [QueueItem] { state.plan.open ?? [] }

    func startQueued(_ id: UUID) {
        guard let item = state.items.first(where: { $0.id == id }) else { return }
        startTask(item)
    }

    // MARK: Gaps (§5.1)

    func closing(now: Date) -> DayClosing {
        memo("closing", now: now) {
            CloseDay.make(now, log: TimeLog.Input(entries: state.entries, book: state.dayRules), now: now, calendar: cal)
        }
    }

    /// A gap as one piece, with what you usually do then as a guess to accept.
    func pieces(for gap: DateInterval) -> [GapPiece] {
        guessed([GapPiece(start: gap.start, end: gap.end)])
    }

    func guessed(_ pieces: [GapPiece]) -> [GapPiece] {
        let visits = state.visits, book = state.placeBook
        return GapPieces.guessed(pieces, entries: state.entries, tree: state.categories, place: { r in
            visits.first { $0.arrival < r.end && ($0.departure ?? .distantFuture) > r.start }.flatMap { book.place(for: $0)?.id }
        }, calendar: cal)
    }

    /// "shower 20, dinner 30, then asic" typed into a gap.
    func typedPieces(_ text: String, in gap: DateInterval) -> [GapPiece] {
        guessed(GapPieces.typed(text, in: gap))
    }

    /// Writes the answered pieces; the unanswered ones stay the gap they are.
    func labelGap(_ pieces: [GapPiece]) {
        let now = Date()
        let tiles = state.quickStarts, rules = state.categoryRules, tree = state.categories, apps = state.scrollingApps
        let receipt = GapPieces.apply(pieces, entries: &state.entries, now: now, calendar: cal) { title in
            tiles.button(for: title)?.category ?? rules.category(for: title, tree: tree, scrollingApps: apps)
        }
        afterLogChange()
        commit(.replan, log: LogLine(.log, "gap_labelled", ["pieces": "\(pieces.count)", "lines": receipt.lines.joined(separator: " | ")]))
    }

    /// "Not sure": the whole gap is Unlabelled on purpose (it is never counted as free time).
    func leaveUnlabelled(_ gap: DateInterval) {
        TimeLog.leaveUnlabelled(gap, now: Date(), entries: &state.entries, calendar: cal)
        commit(.replan, log: LogLine(.log, "gap_unlabelled", ["minutes": "\(Int(gap.duration / 60))"]))
    }

    // MARK: Close the Day (§5.1, §5.7)

    var closedToday: Bool { state.ledger.closed.contains(DayKeys.key(Date(), cal)) }

    var streak: Int { Streaks.current(state.ledger, today: Date(), calendar: cal) }
    /// v2.1 §6.1: today's flame is lit; a gold flame when no freeze or repair kept the streak.
    var litToday: Bool { Streaks.litToday(state.ledger, now: Date(), calendar: cal) }
    var perfectStreak: Bool { Streaks.isPerfect(state.ledger, today: Date(), calendar: cal) }
    /// v2.1 §6.2: today's XP and today's goal (a low-energy mood asks less).
    var xpToday: Int { Levels.today(state.ledger, now: Date(), calendar: cal) }
    var goalToday: Int { DailyGoal.today(state.prefs, moods: state.moods, now: Date(), calendar: cal) }

    func setDailyGoal(_ xp: Int) {
        state.prefs.dailyWorkTarget = xp
        commit(.save, log: LogLine(.log, "daily_goal", ["xp": "\(xp)"]))
    }

    func commitToStreak(_ days: Int?) {
        state.ledger.streakGoal = days
        commit(.save, log: LogLine(.log, "streak_goal", ["days": days.map(String.init) ?? "none"]))
    }

    /// A day off planned ahead keeps the streak without counting.
    func toggleDayOff(_ day: Date) {
        let key = DayKeys.key(day, cal)
        if state.ledger.daysOff.contains(key) { state.ledger.daysOff.remove(key) } else { state.ledger.daysOff.insert(key) }
        commit(.save, log: LogLine(.log, "day_off", ["day": key, "on": "\(state.ledger.daysOff.contains(key))"]))
    }

    /// The flame lights the moment one real thing happens, with the animation and a haptic.
    func streakLit(_ by: Streaks.LitBy, at now: Date) {
        log(.log, "streak_lit", ["by": by.rawValue, "streak": "\(streak)"])
        present(LevelMoment(title: "Streak lit · \(streak) day\(streak == 1 ? "" : "s")", detail: "Lit by \(by.title)",
                            at: now, flame: true))
        if let goal = state.ledger.streakGoal, streak == goal {
            toast = "You kept your \(goal)-day commitment" + (Streaks.nextGoal(after: goal).map { ". Next: \($0) days?" } ?? ".")
        }
    }

    /// In the evening (from 8 pm, or wind-down when that's earlier), until the day is closed.
    func canCloseDay(now: Date) -> Bool {
        guard !closedToday else { return false }
        let eight = cal.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? now
        let wind = state.plan.blocks.first { $0.kind == .windDown && cal.isDate($0.start, inSameDayAs: now) }?.start
        return now >= min(eight, wind ?? eight)
    }

    /// Leaves what's still open Unlabelled, keeps what you said, and closes the day. The streak counts it.
    func closeDay(mood: Int?, energy: Int?, note: String?) {
        let now = Date()
        let key = DayKeys.key(now, cal)
        let left = CloseDay.leaveRest(now, entries: &state.entries, book: state.dayRules, now: now, calendar: cal)
        let said = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if mood != nil || energy != nil || !(said ?? "").isEmpty {
            state.ledger.reflections[key] = DayReflection(mood: mood, energy: energy, note: (said ?? "").isEmpty ? nil : String(said!.prefix(300)))
        }
        if let mood { state.moods.append(MoodEntry(at: now, mood: mood, energy: energy, note: said)) }
        var closed = state.ledger.closed
        let done = CloseDay.close(now, closed: &closed, log: TimeLog.Input(entries: state.entries, book: state.dayRules), now: now, calendar: cal)
        state.ledger.closed = closed
        if done, Streaks.light(now, ledger: &state.ledger, calendar: cal) { streakLit(.deck, at: now) }
        NotificationService.clearDelivered(prefixes: ["plan.close."])
        commit(.replan, log: LogLine(.log, "day_closed", ["closed": "\(done)", "unlabelled": "\(left)", "streak": "\(streak)"]),
               toast: done ? "Day closed · \(streak) in a row" : nil)
    }

    // MARK: How a session felt (§5.7)

    /// The task session you just stopped (in the last 3 hours) that hasn't been rated yet.
    var feelToAsk: Entry? {
        let now = Date()
        return state.entries.filter { e in
            guard e.taskId != nil, e.source == .you, e.feel == nil, let end = e.end else { return false }
            return end <= now && now.timeIntervalSince(end) < 3 * 3600 && end.timeIntervalSince(e.start) >= 600
        }.max { ($0.end ?? $0.start) < ($1.end ?? $1.start) }
    }

    func recordFeel(_ feel: SessionFeel, for entryId: UUID) {
        var entries = state.entries, items = state.items
        let lines = SessionFeels.record(feel, for: entryId, entries: &entries, items: &items, now: Date())
        state.entries = entries
        if items != state.items { state.items = items }
        commit(.replan, log: LogLine(.log, "session_feel", ["feel": feel.rawValue, "resized": lines.joined(separator: " | ")]),
               toast: lines.first)
    }

    // MARK: The runaway stop (§5.1)

    /// A running entry far past any plausible length is ended by itself; the real end is asked once, on the next open.
    func stopRunaway() {
        guard state.runaway == nil, let stop = Runaway.stop(&state.entries, visits: state.trace.visits, now: Date()) else { return }
        state.runaway = stop
        afterLogChange()
        commit(.replan, log: LogLine(.log, "runaway_stopped", ["title": stop.title, "minutes": "\(Int(stop.stoppedAt.timeIntervalSince(stop.start) / 60))"]))
    }

    func answerRunaway(end: Date?) {
        guard let stop = state.runaway else { return }
        if let end { Runaway.answer(stop, end: end, entries: &state.entries) }
        state.runaway = nil
        commit(.replan, log: LogLine(.log, "runaway_answered", ["kept": "\(end == nil)"]))
    }

    // MARK: Levels (§5.6)

    var skills: [SkillLevel] { Levels.skills(state.ledger, goals: state.goals) }
    var overallLevel: SkillLevel { Levels.overall(state.ledger) }
    var recentWork: (today: Int, week: Int) { Levels.recent(state.ledger, now: Date(), calendar: cal) }
    func todaysBonuses(now: Date) -> [XPBonus] {
        let key = DayKeys.key(now, cal)
        return state.ledger.bonuses.filter { $0.day == key }
    }

    /// After each replan: the day's hours go into levels, the streak is settled, and a milestone or a met budget
    /// shows once.
    func updateLevels() {
        let now = Date()
        guessYesterday(now: now)
        Levels.refresh(&state.ledger, entries: state.entries, items: state.items, goals: state.goals, tiles: state.quickStarts,
                       tree: state.categories, book: state.dayRules, since: state.trackingSince, now: now, calendar: cal)
        let today = DayKeys.key(now, cal)
        if Streaks.lightFromWork(&state.ledger).contains(today) {
            streakLit(.work, at: now)
        } else if !litToday, Streaks.queueItemDone(state.plan.budget(on: now, calendar: cal), items: state.items, entries: state.entries,
                                                   now: now, calendar: cal), Streaks.light(now, ledger: &state.ledger, calendar: cal) {
            streakLit(.queue, at: now)
        }
        Streaks.settle(&state.ledger, today: now, calendar: cal)
        updateGame(now: now)
        for m in Levels.newMilestones(&state.ledger, goals: state.goals) {
            present(LevelMoment(title: "\(m.skill.name): \(m.hours) hours", detail: m.skill.line, at: now))
        }
        if let today = state.plan.budget(on: now, calendar: cal), today.share > 0, today.isMet {
            if let bonus = Levels.award(.budgetMet, on: now, ledger: &state.ledger, calendar: cal) {
                present(LevelMoment(title: "Today's queue is done", detail: bonus.line, at: now))
            }
            if today.done >= today.share + 15, let bonus = Levels.award(.getAhead, on: now, ledger: &state.ledger, calendar: cal) {
                toast = "You got ahead · \(bonus.line)"
            }
        }
        for pick in GroupPicks.finish(&state.leaderboard.picks, items: state.items) {
            if let bonus = Levels.award(.pick, on: now, ledger: &state.ledger, calendar: cal) { toast = "\(pick.byName)'s pick is done · \(bonus.line)" }
            Task { await markGroupPickDone(pick.group) }
        }
    }

    // MARK: Review (§5.8)

    func reviewPage(now: Date) -> ReviewPage {
        memo("reviewPage", now: now, extra: "\(state.plan.generatedAt.timeIntervalSince1970)|\(state.findings.count)|\(state.ledger.days.count)") {
            ReviewPages.make(state: state, standing: dayStanding(now: now), now: now, calendar: cal)
        }
    }

    func applyFinding(_ id: UUID) {
        let why = ReviewFindings.apply(id, in: &state, now: Date())
        commit(.replan, log: LogLine(.ai, "finding_applied", ["id": id.uuidString, "problem": why ?? ""]), toast: why ?? "Applied. It's in What Productium Thinks.")
    }

    func dismissFinding(_ id: UUID) {
        guard let i = state.findings.firstIndex(where: { $0.id == id }) else { return }
        state.findings[i].dismissed = true
        commit(.save)
    }
}

/// A milestone, a met budget or a lit streak, shown once at the top of the screen.
struct LevelMoment: Equatable {
    let title: String
    let detail: String?
    let at: Date
    var flame = false
}

extension AppModel {
    /// v2.1 §7: what the widgets show, written into the App Group when it changed.
    func writeWidgetSnapshot() {
        let now = Date()
        let top = state.plan.budget(on: now, calendar: cal).flatMap { $0.left > 0 ? $0.queue.first : nil }
        let r = running
        let snapshot = WidgetSnapshot(at: now, streak: streak, litToday: litToday, perfect: perfectStreak, freezes: state.ledger.freezes,
                                      xpToday: xpToday, xpGoal: goalToday,
                                      top: top.map { WidgetSnapshot.Item(id: $0.itemId, title: $0.title, minutes: $0.minutes) },
                                      running: r.map { WidgetSnapshot.Running(title: $0.title, since: $0.start,
                                                                              isWork: $0.taskId != nil || state.categories.group($0.category) == .productive) },
                                      mood: todayMood.map { MoodQuadrant($0).emoji })
        if snapshot.write() { WidgetCenter.shared.reloadAllTimelines() }
    }
}
