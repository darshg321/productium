import Foundation

/// The one answer to "how much work did I do that day": `TimeLog.isWork` time (the Work ring's, without the focus
/// weighting), plus progress told to the box. The log is resolved, so time
/// two entries cover counts once.
public enum WorkDone {
    public static func minutes(on day: Date, entries: [Entry], tree: CategoryTree, now: Date, book: DayRuleBook = DayRuleBook(),
                               progress: [ProgressEntry], calendar cal: Calendar) -> Int {
        let slices = TimeLog.past(.init(entries: entries, book: book, homeArrivals: []), in: Days.dayInterval(day, cal), now: now,
                                  calendar: cal)
        let mins = slices.filter { TimeLog.isWork($0, tree: tree) }.reduce(0) { $0 + $1.minutes }
        return mins + progress.minutes(on: day, calendar: cal)
    }
}
