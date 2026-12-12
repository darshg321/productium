import Foundation

// v2.0 §5.1: Close the Day. The gaps still open, each to label in pieces or leave unlabelled. A day is closed when no
// gap is open, and closed days are what the streak counts (§5.6).

public struct DayClosing: Hashable, Sendable {
    public var day: DayKey
    /// The gaps still open, oldest first.
    public var gaps: [DateInterval]
    public var tally: TimeLog.Tally
    public var canClose: Bool { gaps.isEmpty }
}

public enum CloseDay {
    /// What `day` still needs, up to `now`.
    public static func make(_ day: Date, log: TimeLog.Input, now: Date, calendar cal: Calendar) -> DayClosing {
        let slices = TimeLog.past(log, in: Days.dayInterval(day, cal), now: now, calendar: cal)
        return DayClosing(day: DayKeys.key(day, cal), gaps: slices.filter(TimeLog.countsAsUntracked).map { DateInterval(start: $0.start, end: $0.end) },
                          tally: TimeLog.tally(slices))
    }

    /// "Leave the rest unlabelled": every gap still open on `day` becomes Unlabelled.
    @discardableResult
    public static func leaveRest(_ day: Date, entries: inout [Entry], book: DayRuleBook, now: Date, calendar cal: Calendar) -> Int {
        let gaps = make(day, log: .init(entries: entries, book: book), now: now, calendar: cal).gaps
        for g in gaps { TimeLog.leaveUnlabelled(g, now: now, entries: &entries, calendar: cal) }
        return gaps.count
    }

    /// Marks `day` closed when nothing is open. Stored, so a sensor rebuild later can't reopen a day you closed.
    @discardableResult
    public static func close(_ day: Date, closed: inout Set<DayKey>, log: TimeLog.Input, now: Date, calendar cal: Calendar) -> Bool {
        guard make(day, log: log, now: now, calendar: cal).canClose else { return false }
        closed.insert(DayKeys.key(day, cal))
        return true
    }

    /// Closed days in a row up to today (today not yet closed doesn't break it). `frozen` days count as kept.
    public static func streak(closed: Set<DayKey>, frozen: Set<DayKey> = [], today: Date, calendar cal: Calendar) -> Int {
        var n = 0
        var day = cal.startOfDay(for: today)
        if !closed.contains(DayKeys.key(day, cal)) { day = cal.date(byAdding: .day, value: -1, to: day) ?? day }
        while n < 3660 {
            let k = DayKeys.key(day, cal)
            if closed.contains(k) { n += 1 } else if !frozen.contains(k) { break }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return n
    }
}
