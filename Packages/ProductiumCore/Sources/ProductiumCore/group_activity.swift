import Foundation

public struct GroupActivity: Codable, Hashable, Sendable {
    public struct Block: Codable, Hashable, Sendable {
        public let title: String
        public let category: String
        public let start: Int
        public let end: Int?

        public init(title: String, category: String, start: Int, end: Int?) {
            self.title = title
            self.category = category
            self.start = start
            self.end = end
        }
    }

    public let dayStart: Int
    public let dayEnd: Int
    public let current: Block?
    public let last: Block?
    public let schedule: [Block]
    public var updatedAt: Int? = nil
    /// The day's Planned column.
    public let planned: [Block]
    /// v2.0 §5.10: budget progress, level, hours and closed days.
    public let progress: GroupProgress

    public static func make(state: AppState, now: Date, calendar cal: Calendar) -> Self {
        let day = Days.dayInterval(now, cal)
        let tree = state.categories
        func seconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }
        func block(_ entry: Entry, start: Date, end: Date?) -> Block? {
            let category = tree.node(entry.category)?.name ?? "Other"
            let raw = entry.source == .calendar || entry.source == .sensor ? category : entry.title
            let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = seconds(start), end = end.map(seconds)
            guard end.map({ $0 > start }) ?? true else { return nil }
            return Block(title: String((title.isEmpty ? "Activity" : title).unicodeScalars.prefix(120)),
                         category: String(category.unicodeScalars.prefix(80)), start: start, end: end)
        }
        func scheduled(_ slices: [LogSlice]) -> [Block] {
            slices.compactMap { s in
                guard let e = s.entry, !e.running else { return nil }
                return block(e.entry, start: s.start, end: s.end)
            }
        }
        let past = scheduled(state.past(in: day, now: now, calendar: cal))
        let upcoming = DateInterval(start: now, end: day.end)
        let occurrences = Days.expand(state.entries, in: upcoming, now: now, book: state.dayRules, calendar: cal)
            .filter { !$0.running && ($0.source == .plan || $0.start >= now) }
        let future = scheduled(TimeLog.resolve(occurrences, in: upcoming))
        let current = TimeLog.running(state.entries).flatMap { e in
            e.start <= now ? block(e, start: max(day.start, e.start), end: nil) : nil
        }
        let planned = Days.expand(state.entries, in: day, now: now, book: state.dayRules, calendar: cal, keepWorkedPlans: true)
            .filter(\.showsAsPlanned)
        return Self(dayStart: seconds(day.start), dayEnd: seconds(day.end), current: current, last: past.last,
                    schedule: Array(past.suffix(120 - min(60, future.count))) + future.prefix(60),
                    planned: Array(scheduled(TimeLog.resolve(planned, in: day)).prefix(120)),
                    progress: GroupProgress.make(state: state, now: now, calendar: cal))
    }
}

public struct GroupActivityBoard: Codable, Sendable {
    public struct Member: Codable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let activity: GroupActivity?
        /// v1.8: tasks other members picked for this member, by day (the last two weeks).
        public let picks: [GroupPick]?

        /// A day the server still holds in an earlier shape reads as nothing shared.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            activity = try? c.decode(GroupActivity.self, forKey: .activity)
            picks = try? c.decode([GroupPick].self, forKey: .picks)
        }
    }

    public let members: [Member]
}

/// v1.8 §7: one task a day another member picks for you. It's binding for the group's shared quest: it counts once
/// it's done, whoever finished first.
public struct GroupPick: Codable, Hashable, Sendable {
    public let day: String
    public let by: String
    public let byName: String
    public let title: String
    public let done: Bool

    public init(day: String, by: String, byName: String, title: String, done: Bool) {
        self.day = day
        self.by = by
        self.byName = byName
        self.title = title
        self.done = done
    }
}

public struct GroupQuest: Hashable, Sendable {
    public let done: Int
    public let picked: Int

    public init(done: Int, picked: Int) {
        self.done = done
        self.picked = picked
    }

    /// Picks done this week across the group (Monday on, by the pick's day).
    public static func make(_ board: GroupActivityBoard, now: Date, calendar cal: Calendar) -> GroupQuest {
        let week = cal.dateInterval(of: .weekOfYear, for: now) ?? Days.dayInterval(now, cal)
        let picks = board.members.flatMap { $0.picks ?? [] }.filter { DayKeys.date($0.day, cal).map(week.contains) ?? false }
        return GroupQuest(done: picks.filter(\.done).count, picked: picks.count)
    }

    public static func today(_ member: GroupActivityBoard.Member, now: Date, calendar cal: Calendar) -> GroupPick? {
        let day = DayKeys.key(now, cal)
        return member.picks?.first { $0.day == day }
    }
}
