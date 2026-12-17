import Foundation

/// v2.1 §11.4: a season is a school term, typed in once (Settings). Season XP and its level start at zero each term;
/// lifetime levels, skills and hours never reset. A few badges per term, earned by what the term asks for, and a recap
/// mid-season and at its end. The term's last two weeks are exam season, with their own quest.
public struct Term: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var start: Date
    public var end: Date

    public init(id: UUID = UUID(), name: String, start: Date, end: Date) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
    }

    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

public struct SeasonBadge: Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var symbol: String
}

public struct SeasonRecap: Hashable, Sendable {
    public var term: Term
    public var week: Int
    public var weeks: Int
    public var xp: Int
    public var level: SkillLevel
    public var lastXP: Int?
    /// Hours per skill this term, the most first.
    public var hours: [(name: String, minutes: Int)]
    public var bestWeek: (start: Date, minutes: Int)?
    public var longestStreak: Int
    public var sleepNights: Int
    public var badges: [SeasonBadge]

    public static func == (a: SeasonRecap, b: SeasonRecap) -> Bool { a.term == b.term && a.xp == b.xp && a.week == b.week }
    public func hash(into h: inout Hasher) { h.combine(term); h.combine(xp); h.combine(week) }
}

public enum Seasons {
    public static let examDays = 14

    public static func current(_ terms: [Term], now: Date) -> Term? { terms.first { $0.interval.contains(now) } }

    public static func previous(_ terms: [Term], before term: Term) -> Term? {
        terms.filter { $0.end <= term.start }.max { $0.end < $1.end }
    }

    public static func isExamSeason(_ term: Term, now: Date) -> Bool {
        term.end.timeIntervalSince(now) <= Double(examDays) * 86400 && now < term.end
    }

    static func days(_ term: Term, through now: Date, calendar cal: Calendar) -> [DayKey] {
        var out: [DayKey] = [], day = cal.startOfDay(for: term.start)
        while day < min(term.end, now), out.count < 400 {
            out.append(DayKeys.key(day, cal))
            day = cal.date(byAdding: .day, value: 1, to: day) ?? term.end
        }
        return out
    }

    /// Work and bonuses inside the term.
    public static func xp(_ ledger: DayLedger, term: Term, now: Date, calendar cal: Calendar) -> Int {
        let keys = Set(days(term, through: now, calendar: cal))
        return keys.reduce(0) { $0 + (ledger.days[$1]?.work ?? 0) } + ledger.bonuses.filter { keys.contains($0.day) }.reduce(0) { $0 + $1.xp }
    }

    /// The longest run of lit days inside the term.
    static func longestStreak(_ ledger: DayLedger, term: Term, now: Date, calendar cal: Calendar) -> Int {
        var best = 0, run = 0
        for k in days(term, through: now, calendar: cal) {
            if ledger.lit.contains(k) { run += 1; best = max(best, run) } else if !Streaks.bridges(k, ledger) { run = 0 }
        }
        return best
    }

    public static func recap(state: AppState, term: Term, now: Date, calendar cal: Calendar) -> SeasonRecap {
        let keys = days(term, through: now, calendar: cal)
        let xp = xp(state.ledger, term: term, now: now, calendar: cal)
        let level = Levels.make("season", term.name, minutes: xp, bonus: 0)
        let last = previous(state.prefs.terms ?? [], before: term).map { Seasons.xp(state.ledger, term: $0, now: now, calendar: cal) }
        let skills = Levels.skillGoals(state.goals).map { g in (g.title, keys.reduce(0) { $0 + (state.ledger.days[$1]?.goals[g.id] ?? 0) }) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        var weeks: [Date: Int] = [:]
        for k in keys {
            guard let d = DayKeys.date(k, cal), let w = cal.dateInterval(of: .weekOfYear, for: d)?.start else { continue }
            weeks[w, default: 0] += state.ledger.days[k]?.work ?? 0
        }
        let best = weeks.max { $0.value < $1.value }.flatMap { $0.value > 0 ? ($0.key, $0.value) : nil }
        let streak = longestStreak(state.ledger, term: term, now: now, calendar: cal)
        let nights = state.ledger.sleepLit.filter { keys.contains($0) }.count
        var badges: [SeasonBadge] = []
        if streak >= 14 { badges.append(SeasonBadge(id: "streak", title: "\(streak)-day streak", symbol: "flame.fill")) }
        if nights >= 20 { badges.append(SeasonBadge(id: "sleep", title: "\(nights) nights on target", symbol: "moon.stars.fill")) }
        for (name, minutes) in skills where minutes >= 20 * 60 {
            badges.append(SeasonBadge(id: "hours.\(name)", title: "\(minutes / 60) hr of \(name)", symbol: "graduationcap.fill"))
        }
        let exams = state.taskHistory.records.filter { [.test, .quiz].contains($0.kind) && term.interval.contains($0.due)
            && $0.outcome == .done && $0.closedAt <= $0.due && $0.actual >= 30 }
        if exams.count >= 3 { badges.append(SeasonBadge(id: "exams", title: "\(exams.count) tests prepared on time", symbol: "checkmark.seal.fill")) }
        let total = max(1, Int((term.end.timeIntervalSince(term.start) / (7 * 86400)).rounded(.up)))
        let week = min(total, max(1, Int(now.timeIntervalSince(term.start) / (7 * 86400)) + 1))
        return SeasonRecap(term: term, week: week, weeks: total, xp: xp, level: level, lastXP: last, hours: skills, bestWeek: best,
                           longestStreak: streak, sleepNights: nights, badges: badges)
    }
}
