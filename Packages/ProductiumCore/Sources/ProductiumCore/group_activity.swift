import Foundation

public struct GroupActivity: Codable, Hashable, Sendable {
    public struct Block: Codable, Hashable, Sendable {
        public let title: String
        public let category: String
        public let start: Int
        public let end: Int?
    }

    public let dayStart: Int
    public let dayEnd: Int
    public let current: Block?
    public let last: Block?
    public let schedule: [Block]
    public let rings: DayRings
    public var updatedAt: Int? = nil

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
        let past = scheduled(TimeLog.past(state.entries, in: day, now: now, book: state.dayRules, calendar: cal))
        let upcoming = DateInterval(start: now, end: day.end)
        let occurrences = Days.expand(state.entries, in: upcoming, now: now, book: state.dayRules, calendar: cal)
            .filter { !$0.running && ($0.source == .plan || $0.start >= now) }
        let future = scheduled(TimeLog.resolve(occurrences, in: upcoming))
        let current = TimeLog.running(state.entries).flatMap { e in
            e.start <= now ? block(e, start: max(day.start, e.start), end: nil) : nil
        }
        let rings = DayRings.make(day.start, asked: Accountability.asked(on: day.start, state: state, calendar: cal),
                                 entries: state.entries, items: state.items, tree: tree,
                                 limit: DayRings.limit(goals: state.goals, taper: state.taper, tree: tree), now: now,
                                 book: state.dayRules, calendar: cal)
        return Self(dayStart: seconds(day.start), dayEnd: seconds(day.end), current: current, last: past.last,
                    schedule: Array(past.suffix(120 - min(60, future.count))) + future.prefix(60), rings: rings)
    }
}

public struct GroupActivityBoard: Codable, Sendable {
    public struct Member: Codable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let activity: GroupActivity?
    }

    public let members: [Member]
}
