import Foundation

/// v2.0 §5.8: Review is one page that answers three questions: am I on pace, where did the time go (and is it
/// improving), and what did we learn. Built from the plan, the ledger's days (`Levels.refresh` first) and the log.
public struct ReviewPage: Sendable {
    public struct LoadDay: Hashable, Sendable {
        public var day: Date
        public var share: Int
        public var cap: Int
        public var isStretched: Bool { share > cap }
    }

    /// A deadline's runway: what's left, the days left, and whether it fits.
    public struct Runway: Hashable, Identifiable, Sendable {
        public var id: UUID
        public var title: String
        public var due: Date
        public var daysLeft: Int
        /// Minutes left (nil: open-ended, with no finish line to measure against).
        public var left: Int?
        /// Minutes put in so far.
        public var hoursIn: Int
        /// Minutes the plan can't fit before it's due.
        public var short: Int

        public var line: String {
            let days = daysLeft <= 0 ? "due today" : daysLeft == 1 ? "1 day left" : "\(daysLeft) days left"
            guard let left else { return "\(Levels.hours(hoursIn)) in · \(days)" }
            return "\(minutesLabel(left, .long)) left · \(days)" + (short > 0 ? " · \(minutesLabel(short, .long)) short" : "")
        }
    }

    public struct GroupRow: Hashable, Identifiable, Sendable {
        public var group: DayGroup
        public var minutes: Int
        /// The week before.
        public var previous: Int
        public var id: String { group.rawValue }
    }

    public struct Week: Hashable, Identifiable, Sendable {
        public var start: Date
        public var work: Int
        public var unproductive: Int
        /// Average sleep a night, in minutes.
        public var sleep: Int
        public var mood: Double?
        public var id: Date { start }
    }

    // 1. Am I on pace?
    public var paceLine: String
    public var load: [LoadDay]
    public var runways: [Runway]
    // 2. Where did the time go, and is it improving?
    public var groups: [GroupRow]
    public var courses: [CourseRow]
    public var previousCourses: [CourseRow]
    public var required: Int
    public var open: Int
    public var tally: TimeLog.Tally
    public var weeks: [Week]
    // 3. What did we learn?
    public var findings: [ReviewFinding]
}

public enum ReviewPages {
    public static func make(state: AppState, standing: DayStanding? = nil, now: Date, calendar cal: Calendar) -> ReviewPage {
        let today = cal.startOfDay(for: now)
        func keys(_ from: Int, _ through: Int) -> [DayKey] {
            (from...through).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.map { DayKeys.key($0, cal) }
        }
        let thisWeek = keys(0, 6).compactMap { state.ledger.days[$0] }, lastWeek = keys(7, 13).compactMap { state.ledger.days[$0] }
        let groups = DayGroup.allCases.map { g in
            ReviewPage.GroupRow(group: g, minutes: thisWeek.reduce(0) { $0 + ($1.groups[g.rawValue] ?? 0) },
                                previous: lastWeek.reduce(0) { $0 + ($1.groups[g.rawValue] ?? 0) })
        }
        let log = TimeLog.Input(entries: state.entries, book: state.dayRules)
        func courses(_ from: Int, _ through: Int) -> [CourseRow] {
            guard let start = cal.date(byAdding: .day, value: -through, to: today),
                  let end = cal.date(byAdding: .day, value: 1 - from, to: today) else { return [] }
            return Courses.rows(TimeLog.past(log, in: DateInterval(start: start, end: min(end, max(now, start))), now: now, calendar: cal),
                                tree: state.categories)
        }
        return ReviewPage(paceLine: standing?.line ?? (FitDecisions.make(plan: state.plan, items: state.items, now: now).isEmpty ? "On pace" : "Something doesn't fit"),
                          load: (state.plan.days ?? []).prefix(14).map { ReviewPage.LoadDay(day: $0.day, share: $0.share, cap: $0.cap) },
                          runways: runways(state: state, now: now, calendar: cal),
                          groups: groups, courses: courses(0, 6), previousCourses: courses(7, 13),
                          required: thisWeek.reduce(0) { $0 + $1.required }, open: thisWeek.reduce(0) { $0 + $1.open },
                          tally: TimeLog.Tally(tracked: thisWeek.reduce(0) { $0 + $1.groups.values.reduce(0, +) } - thisWeek.reduce(0) { $0 + $1.unlabelled },
                                               unlabelled: thisWeek.reduce(0) { $0 + $1.unlabelled }, open: thisWeek.reduce(0) { $0 + $1.gaps }),
                          weeks: weeks(state: state, now: now, calendar: cal),
                          findings: state.findings.filter(\.isOpen))
    }

    /// Each deadline's runway, soonest first: top-level required tasks with what their steps still need.
    static func runways(state: AppState, now: Date, calendar cal: Calendar) -> [ReviewPage.Runway] {
        let today = cal.startOfDay(for: now)
        return state.items.filter { $0.isOpen && $0.parentId == nil && $0.isRequired && $0.due > now }.sorted { $0.due < $1.due }.prefix(12).map { item in
            let steps = state.items.filter { $0.parentId == item.id && $0.isOpen }
            let parts = steps.isEmpty ? [item] : steps
            let ids = [item.id] + state.items.filter { $0.parentId == item.id }.map(\.id)
            let logged = ids.reduce(0) { $0 + TaskProgress.logged($1, entries: state.entries, now: now) }
            let left = item.isOpenEnded ? nil : parts.reduce(0) { $0 + TaskProgress.remaining($1, entries: state.entries, now: now) }
            return ReviewPage.Runway(id: item.id, title: item.title, due: item.due,
                                     daysLeft: cal.dateComponents([.day], from: today, to: cal.startOfDay(for: item.due)).day ?? 0,
                                     left: left, hoursIn: logged, short: ids.reduce(0) { $0 + (state.plan.shortfalls[$1] ?? 0) })
        }
    }

    /// The weeks since you started, oldest first (at most 26): work, unproductive time, sleep and mood.
    static func weeks(state: AppState, now: Date, calendar cal: Calendar) -> [ReviewPage.Week] {
        guard let first = state.ledger.days.keys.min().flatMap({ DayKeys.date($0, cal) }),
              var start = cal.dateInterval(of: .weekOfYear, for: first)?.start else { return [] }
        var out: [ReviewPage.Week] = []
        while start <= now {
            let end = cal.date(byAdding: .day, value: 7, to: start) ?? now
            let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.compactMap { state.ledger.days[DayKeys.key($0, cal)] }
            let nights = days.map { $0.groups[DayGroup.sleep.rawValue] ?? 0 }.filter { $0 > 0 }
            let moods = state.moods.filter { $0.at >= start && $0.at < end }.map { Double($0.mood) }
            out.append(ReviewPage.Week(start: start, work: days.reduce(0) { $0 + $1.work },
                                       unproductive: days.reduce(0) { $0 + ($1.groups[DayGroup.unproductive.rawValue] ?? 0) },
                                       sleep: nights.isEmpty ? 0 : nights.reduce(0, +) / nights.count,
                                       mood: moods.isEmpty ? nil : moods.reduce(0, +) / Double(moods.count)))
            start = end
        }
        return Array(out.suffix(26))
    }
}
