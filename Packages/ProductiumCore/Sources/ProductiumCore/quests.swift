import Foundation

/// v2.1 §6.3: three daily quests from your own data, so they're doable. The same three all day (chosen by the day);
/// each pays a small bonus, and all three a small extra.
public struct DailyQuest: Hashable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case startOnTime, moodTwice, skillMinutes, noScrollingBefore, bedOnTime, checkInTime, reviewOnTime
    }

    public var kind: Kind
    public var title: String
    /// Minutes for `skillMinutes`, the hour for `noScrollingBefore`.
    public var target: Int = 0
    public var goalId: UUID?
    public var bedtime: Date?
    public var id: String { kind.rawValue }
}

public struct QuestStatus: Hashable, Sendable {
    public var quest: DailyQuest
    public var done: Bool
    /// "40 of 60 min", "1 of 2".
    public var progress: String?
}

public enum DailyQuests {
    public static let count = 3
    public static let noScrollingHour = 9

    /// Today's quests, from the ones your data makes doable.
    public static func make(state: AppState, now: Date, calendar cal: Calendar) -> [DailyQuest] {
        var pool: [DailyQuest] = [DailyQuest(kind: .moodTwice, title: "Log mood twice")]
        if state.plan.budget(on: now, calendar: cal).map({ $0.left > 0 || $0.done > 0 }) == true {
            pool.append(DailyQuest(kind: .startOnTime, title: "Start within 10 min of Free Now"))
        }
        if let top = topSkill(state: state, now: now, calendar: cal) {
            pool.append(DailyQuest(kind: .skillMinutes, title: "\(top.minutes) min on \(top.goal.title)", target: top.minutes, goalId: top.goal.id))
        }
        let weekAgo = now.addingTimeInterval(-7 * 86400)
        if state.entries.contains(where: { $0.start > weekAgo && state.categories.isUnder($0.category, CategoryTree.scrolling) }) {
            pool.append(DailyQuest(kind: .noScrollingBefore, title: "No scrolling before \(noScrollingHour)", target: noScrollingHour))
        }
        if let bed = SleepGame.target(plan: state.plan, now: cal.startOfDay(for: now)), cal.isDate(bed, inSameDayAs: now) {
            pool.append(DailyQuest(kind: .bedOnTime, title: SleepGame.line(bed, calendar: cal), bedtime: bed))
        }
        if state.checks.contains(where: { $0.day == DayKeys.key(now, cal) }) {
            pool.append(DailyQuest(kind: .checkInTime, title: "Answer the check in time"))
        }
        if let term = Seasons.current(state.prefs.terms ?? [], now: now), Seasons.isExamSeason(term, now: now),
           state.plan.budget(on: now, calendar: cal)?.queue.contains(where: \.isReview) == true {
            pool.append(DailyQuest(kind: .reviewOnTime, title: "Do today's review session"))
        }
        let day = DayKeys.key(now, cal)
        return Array(pool.sorted { Planner.stableUUID("quest|\(day)|\($0.id)").uuidString < Planner.stableUUID("quest|\(day)|\($1.id)").uuidString }
            .prefix(count))
    }

    /// The skill you put the most into this week, with a little more than its usual day as the target (30–120 min).
    static func topSkill(state: AppState, now: Date, calendar cal: Calendar) -> (goal: Goal, minutes: Int)? {
        let days = (1...7).compactMap { cal.date(byAdding: .day, value: -$0, to: now) }.map { DayKeys.key($0, cal) }
        let goals = Levels.skillGoals(state.goals)
        let best = goals.map { g in (g, days.reduce(0) { $0 + (state.ledger.days[$1]?.goals[g.id] ?? 0) }) }.max { $0.1 < $1.1 }
        guard let (goal, week) = best, week >= 60 else { return nil }
        let target = Int((Double(week) / 7 * 1.1 / 15).rounded()) * 15
        return (goal, min(120, max(30, target)))
    }

    public static func status(_ q: DailyQuest, state: AppState, now: Date, calendar cal: Calendar) -> QuestStatus {
        let today = Days.dayInterval(now, cal)
        switch q.kind {
        case .moodTwice:
            let n = state.moods.filter { today.contains($0.at) }.count
            return QuestStatus(quest: q, done: n >= 2, progress: "\(min(n, 2)) of 2")
        case .startOnTime:
            guard let free = state.prompts.freeNowAt, today.contains(free) else { return QuestStatus(quest: q, done: false) }
            let started = state.entries.contains { $0.taskId != nil && $0.source == .you && $0.start >= free.addingTimeInterval(-60)
                && $0.start <= free.addingTimeInterval(10 * 60) }
            return QuestStatus(quest: q, done: started, progress: started ? nil : "Free Now at \(TimeText.clock(free, cal))")
        case .skillMinutes:
            let m = q.goalId.flatMap { state.ledger.days[DayKeys.key(now, cal)]?.goals[$0] } ?? 0
            return QuestStatus(quest: q, done: m >= q.target, progress: "\(min(m, q.target)) of \(q.target) min")
        case .noScrollingBefore:
            guard let cutoff = cal.date(bySettingHour: q.target, minute: 0, second: 0, of: now) else { return QuestStatus(quest: q, done: false) }
            let scrolled = state.entries.contains { $0.start >= today.start && $0.start < cutoff
                && state.categories.isUnder($0.category, CategoryTree.scrolling) }
            return QuestStatus(quest: q, done: now >= cutoff && !scrolled, progress: scrolled ? "missed" : nil)
        case .bedOnTime:
            guard let bed = q.bedtime else { return QuestStatus(quest: q, done: false) }
            let inBed = state.entries.contains { $0.repeats == nil && $0.source != .plan && state.categories.isUnder($0.category, CategoryTree.sleep)
                && $0.start <= bed.addingTimeInterval(Double(SleepGame.onTimeMinutes) * 60) && $0.start > bed.addingTimeInterval(-3 * 3600) }
            return QuestStatus(quest: q, done: inBed)
        case .checkInTime:
            let c = state.checks.first { $0.day == DayKeys.key(now, cal) }
            return QuestStatus(quest: q, done: c.map { $0.answer != nil && !$0.late } ?? false)
        case .reviewOnTime:
            let reviews = state.plan.budget(on: now, calendar: cal)?.queue.filter(\.isReview).map(\.itemId) ?? []
            let done = !reviews.isEmpty && reviews.allSatisfy { id in
                TaskProgress.loggedToday(id, entries: state.entries, now: now, calendar: cal) > 0
            }
            return QuestStatus(quest: q, done: done)
        }
    }
}
