import Foundation

/// v2.0 §5.10: what a member shows besides their day: budget progress, level, hours and the days they closed. It
/// works for a tracking-only partner too (a zero budget).
public struct GroupProgress: Codable, Hashable, Sendable {
    public var share: Int
    public var done: Int
    public var level: Int
    public var minutes: Int
    public var streak: Int
    /// Days lit in the last two weeks (v2.1 §6.1; the name is v2.0's, when closing a day was the streak).
    public var closed: [String]

    public static func make(state: AppState, now: Date, calendar cal: Calendar) -> GroupProgress {
        let budget = state.plan.budget(on: now, calendar: cal)
        let overall = Levels.overall(state.ledger)
        let today = cal.startOfDay(for: now)
        let recent = (0..<14).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.map { DayKeys.key($0, cal) }
        return GroupProgress(share: budget?.share ?? 0, done: budget?.done ?? 0, level: overall.level, minutes: overall.minutes,
                             streak: Streaks.current(state.ledger, today: now, calendar: cal),
                             closed: recent.filter(state.ledger.lit.contains).sorted())
    }

    public var budgetLine: String {
        share == 0 ? "No budget today" : done >= share ? "Budget met (\(minutesLabel(share, .long)))"
            : "\(minutesLabel(done, .long)) of \(minutesLabel(share, .long))"
    }
    public var levelLine: String { "Level \(level) · \(Levels.hours(minutes))" }
    public func closedToday(_ now: Date, calendar: Calendar) -> Bool { closed.contains(DayKeys.key(now, calendar)) }
}

/// v2.0 §5.10: a nudge carries a message: pick anyone in the group, write a line, and they get a notification with
/// that text and your name. A few a day per sender (the server enforces it), and you can mute a person.
public struct GroupNudge: Codable, Hashable, Sendable {
    public var from: String
    public var fromName: String
    public var text: String
    public var at: Double
}

public struct GroupNudgeList: Codable, Sendable {
    public var nudges: [GroupNudge]
}

public enum GroupNudges {
    public static let perDay = 3, maxLength = 140

    /// The line as it will be sent, or nil when there's nothing to send.
    public static func clean(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(maxLength))
    }

    /// The nudges to show as notifications: newer than the last one shown, not from someone muted.
    public static func toShow(_ nudges: [GroupNudge], group: String, state: LeaderboardState) -> [GroupNudge] {
        let seen = state.nudgesSeen[group] ?? 0
        return nudges.filter { $0.at > seen && !state.muted.contains($0.from) }.sorted { $0.at < $1.at }
    }

    /// Marks everything fetched as seen (muted ones too, so unmuting doesn't replay them).
    public static func markSeen(_ nudges: [GroupNudge], group: String, state: inout LeaderboardState) {
        if let newest = nudges.map(\.at).max(), newest > (state.nudgesSeen[group] ?? 0) { state.nudgesSeen[group] = newest }
    }
}

/// A pick made for you, kept as a real item: it leads that day's queue and is worth bonus XP (§5.6).
public struct GroupTask: Codable, Hashable, Sendable {
    public var group: String
    public var day: String
    public var by: String
    public var byName: String
    public var title: String
    public var taskId: UUID
    public var done: Bool
}

public enum GroupPicks {
    /// Makes the pick a real item: the open task of that exact name, else a new one due that day.
    @discardableResult
    public static func adopt(_ pick: GroupPick, group: String, items: inout [WorkItem], stored: inout [GroupTask], now: Date,
                             calendar cal: Calendar) -> UUID? {
        if let have = stored.first(where: { $0.group == group && $0.day == pick.day }) {
            guard have.title != pick.title, !have.done else { return have.taskId }
            stored.removeAll { $0.group == group && $0.day == pick.day }
        }
        guard let day = DayKeys.date(pick.day, cal), !pick.done else { return nil }
        let id: UUID
        if let task = TaskLink.exact(pick.title, in: items) {
            id = task.id
        } else {
            let made = WorkItem(title: String(pick.title.prefix(120)), kind: .chore, due: Days.endOfDay(day, cal), estimateMinutes: 30,
                                notes: "Picked by \(pick.byName)", createdAt: now)
            items.append(made)
            id = made.id
        }
        stored.append(GroupTask(group: group, day: pick.day, by: pick.by, byName: pick.byName, title: pick.title, taskId: id, done: false))
        stored = Array(stored.suffix(60))
        return id
    }

    /// Today's pick still open: the task the queue leads with.
    public static func first(_ stored: [GroupTask], items: [WorkItem], now: Date, calendar cal: Calendar) -> UUID? {
        let day = DayKeys.key(now, cal)
        return stored.first { p in p.day == day && !p.done && items.contains { $0.id == p.taskId && $0.isOpen } }?.taskId
    }

    /// Picks whose task has just been finished: marked done here, for the bonus and the group's server.
    public static func finish(_ stored: inout [GroupTask], items: [WorkItem]) -> [GroupTask] {
        var out: [GroupTask] = []
        for i in stored.indices where !stored[i].done && items.contains(where: { $0.id == stored[i].taskId && $0.isDone }) {
            stored[i].done = true
            out.append(stored[i])
        }
        return out
    }
}
