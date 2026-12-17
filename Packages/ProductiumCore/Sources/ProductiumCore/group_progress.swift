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
    /// v2.1 §6.4, §11.3–11.4: studying now, this week's work, the sleep streak, this and last season's XP, commitments.
    public var working: Bool? = nil
    public var weekMinutes: Int? = nil
    public var sleepStreak: Int? = nil
    public var seasonXP: Int? = nil
    public var lastSeasonXP: Int? = nil
    public var commitments: [GroupCommitment.Shared]? = nil

    public static func make(state: AppState, now: Date, calendar cal: Calendar) -> GroupProgress {
        let budget = state.plan.budget(on: now, calendar: cal)
        let overall = Levels.overall(state.ledger)
        let today = cal.startOfDay(for: now)
        let recent = (0..<14).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.map { DayKeys.key($0, cal) }
        var p = GroupProgress(share: budget?.share ?? 0, done: budget?.done ?? 0, level: overall.level, minutes: overall.minutes,
                              streak: Streaks.current(state.ledger, today: now, calendar: cal),
                              closed: recent.filter(state.ledger.lit.contains).sorted())
        p.working = TimeLog.running(state.entries).map { $0.taskId != nil || state.categories.group($0.category) == .productive } ?? false
        p.weekMinutes = FriendQuests.weekMinutes(state.ledger, now: now, calendar: cal)
        if state.prefs.shareSleep == true { p.sleepStreak = SleepGame.streak(state.ledger, now: now, calendar: cal) }
        if let term = Seasons.current(state.prefs.terms ?? [], now: now) {
            p.seasonXP = Seasons.xp(state.ledger, term: term, now: now, calendar: cal)
            p.lastSeasonXP = Seasons.previous(state.prefs.terms ?? [], before: term).map { Seasons.xp(state.ledger, term: $0, now: now, calendar: cal) }
        }
        p.commitments = state.commitments.filter { $0.due > now.addingTimeInterval(-7 * 86400) }.suffix(5)
            .map { GroupCommitment.Shared(text: $0.text, due: DayKeys.key($0.due, cal), kept: $0.kept) }
        return p
    }

    public var budgetLine: String {
        share == 0 ? "No queue today" : done >= share ? "Queue done (\(minutesLabel(share)))"
            : "\(minutesLabel(done)) of \(minutesLabel(share))"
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

/// v2.1 §6.4: a commitment the group sees ("I'll do 2 h of Chem by Thursday"), marked kept once the time is in, or not
/// kept when its day passes without it.
public struct GroupCommitment: Codable, Hashable, Identifiable, Sendable {
    public struct Shared: Codable, Hashable, Sendable {
        public var text: String
        public var due: String
        public var kept: Bool?
    }

    public var id: UUID
    public var text: String
    public var minutes: Int
    /// The skill it's for (nil: any work).
    public var goalId: UUID?
    public var made: Date
    public var due: Date
    public var kept: Bool?

    public init(id: UUID = UUID(), text: String, minutes: Int, goalId: UUID?, made: Date, due: Date) {
        self.id = id
        self.text = text
        self.minutes = minutes
        self.goalId = goalId
        self.made = made
        self.due = due
    }

    /// Minutes put toward it from the day it was made through its day.
    public func progress(_ ledger: DayLedger, calendar cal: Calendar) -> Int {
        var day = cal.startOfDay(for: made), sum = 0
        while day <= due {
            let d = ledger.days[DayKeys.key(day, cal)]
            sum += goalId.map { d?.goals[$0] ?? 0 } ?? (d?.work ?? 0)
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return sum
    }

    /// Marks each kept or not; returns the ones just kept.
    @discardableResult
    public static func settle(_ cs: inout [GroupCommitment], ledger: DayLedger, now: Date, calendar cal: Calendar) -> [GroupCommitment] {
        var kept: [GroupCommitment] = []
        for i in cs.indices where cs[i].kept == nil {
            if cs[i].progress(ledger, calendar: cal) >= cs[i].minutes { cs[i].kept = true; kept.append(cs[i]) }
            else if now >= Days.dayInterval(cs[i].due, cal).end { cs[i].kept = false }
        }
        return kept
    }
}

/// v2.1 §6.4: the weekly friend quest (Duolingo Friends Quests): a team a week on a shared target, five days.
/// Every phone works out the same teams from the member list and the week, so no server state is needed.
public struct FriendQuest: Hashable, Sendable {
    public struct Friend: Hashable, Sendable {
        public var id: String
        public var name: String
        public var minutes: Int
    }
    public var friends: [Friend]
    public var target: Int
    public var mine: Int
    public var theirs: Int { friends.reduce(0) { $0 + $1.minutes } }
    public var done: Bool { mine + theirs >= target }
    /// "Fei" / "Fei and Sam"
    public var names: String {
        let n = friends.map(\.name)
        return n.count < 2 ? n.joined() : n.dropLast().joined(separator: ", ") + " and " + n[n.count - 1]
    }
    /// "8 h together this week: 5 h 20 m so far"
    public var line: String { "\(Levels.hours(target)) together this week: \(Levels.hours(min(target, mine + theirs))) so far" }
}

public enum FriendQuests {
    /// The shared target is this much per member of the team: 8 h for two, 12 h for three.
    public static let perMember = 4 * 60
    public static let nudges = ["Your turn: an hour today gets us there.", "We're close. Want to study at the same time tonight?",
                                "Nice work today! I'm doing mine now."]

    /// Work minutes Monday through Friday of this week.
    public static func weekMinutes(_ ledger: DayLedger, now: Date, calendar cal: Calendar) -> Int {
        guard let week = cal.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: week.start) }
            .filter { !cal.isDateInWeekend($0) && $0 <= now }.reduce(0) { $0 + (ledger.days[DayKeys.key($1, cal)]?.work ?? 0) }
    }

    /// This week's teammates for each member (§13 Q3: groups of 2–4). Two: the same pair every week. Three: one team.
    /// Four: the three ways to pair up, in turn. Larger: pairs in an order seeded by the week, an odd one joining a pair.
    public static func teams(_ ids: [String], week: Int) -> [String: [String]] {
        let sorted = Array(Set(ids)).sorted()
        var groups: [[String]]
        switch sorted.count {
        case ..<2: return [:]
        case 2, 3: groups = [sorted]
        case 4:
            let k = 1 + ((week % 3) + 3) % 3
            groups = [[sorted[0], sorted[k]], sorted.indices.filter { $0 != 0 && $0 != k }.map { sorted[$0] }]
        default:
            let order = sorted.sorted { Planner.stableUUID("pair|\(week)|\($0)").uuidString < Planner.stableUUID("pair|\(week)|\($1)").uuidString }
            groups = stride(from: 0, to: order.count - 1, by: 2).map { [order[$0], order[$0 + 1]] }
            if order.count % 2 == 1, let odd = order.last { groups[groups.count - 1].append(odd) }
        }
        var out: [String: [String]] = [:]
        for g in groups { for id in g { out[id] = g.filter { $0 != id } } }
        return out
    }

    public static func make(_ board: GroupActivityBoard, me: String, myMinutes: Int, now: Date, calendar cal: Calendar) -> FriendQuest? {
        let week = cal.component(.weekOfYear, from: now) + 100 * cal.component(.yearForWeekOfYear, from: now)
        let friends = (teams(board.members.map(\.id), week: week)[me] ?? []).compactMap { id in
            board.members.first { $0.id == id }.map { FriendQuest.Friend(id: id, name: $0.name, minutes: $0.activity?.progress.weekMinutes ?? 0) }
        }
        guard !friends.isEmpty else { return nil }
        return FriendQuest(friends: friends, target: perMember * (friends.count + 1), mine: myMinutes)
    }

    /// Minutes today you worked while a friend was working too (their day's productive blocks against your work).
    public static func together(mine: [Entry], theirs: [GroupActivity.Block], now: Date) -> Int {
        let work = mine.compactMap { e -> DateInterval? in
            guard e.source == .you, let end = e.end ?? Optional(now), end > e.start else { return nil }
            return DateInterval(start: e.start, end: end)
        }
        let busy = theirs.compactMap { b -> DateInterval? in
            let s = Date(timeIntervalSince1970: Double(b.start)), e = b.end.map { Date(timeIntervalSince1970: Double($0)) } ?? now
            return e > s ? DateInterval(start: s, end: e) : nil
        }
        var seconds = 0.0
        for w in work { for b in busy { if let i = w.intersection(with: b) { seconds += i.duration } } }
        return Int(seconds / 60)
    }
}
