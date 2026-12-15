import Foundation

/// v2.1 §11.3: sleep is part of the game. A night (keyed by its morning) is on target when you were in bed within
/// `onTimeMinutes` of the planned bedtime and asleep at least the sleep you need, so neither oversleeping nor lying in
/// bed scrolling counts. Nights on target make the sleep streak and the Sleep skill, and pay a fixed bonus kept apart
/// from work XP (work hours stay the level's currency).
public enum SleepGame {
    public static let onTimeMinutes = 15
    public static let nightXP = 30
    public static let milestones = [7, 30, 100]

    /// Tonight's target bedtime: the plan's next sleep block.
    public static func target(plan: Plan, now: Date) -> Date? {
        plan.blocks.filter { $0.kind == .sleep && $0.end > now }.map(\.start).min()
    }

    /// When you went to bed and how long you slept the night before `morning`: Health first, else the Sleep entry.
    static func night(_ morning: DayKey, entries: [Entry], health: [HealthDay], tree: CategoryTree, calendar cal: Calendar)
        -> (bed: Date, asleep: Int)? {
        guard let day = DayKeys.date(morning, cal) else { return nil }
        if let h = health.first(where: { cal.isDate($0.day, inSameDayAs: day) }), let bed = h.bedtime, let m = h.sleepMinutes {
            return (bed, m)
        }
        let sleep = entries.filter { e in
            guard let end = e.end, e.repeats == nil, e.source != .plan, tree.isUnder(e.category, CategoryTree.sleep) else { return false }
            return cal.isDate(end, inSameDayAs: day)
        }.max { $0.minutes() < $1.minutes() }
        return sleep.map { ($0.start, $0.minutes()) }
    }

    /// Lights the nights on target from `since` up to this morning; returns the mornings lit just now.
    @discardableResult
    public static func settle(_ ledger: inout DayLedger, bedtimes: [String: Date], entries: [Entry], health: [HealthDay], need: Int,
                              tree: CategoryTree, now: Date, calendar cal: Calendar) -> [DayKey] {
        var lit: [DayKey] = []
        for (morning, target) in bedtimes where !ledger.sleepLit.contains(morning) {
            guard let day = DayKeys.date(morning, cal), day <= now,
                  let n = night(morning, entries: entries, health: health, tree: tree, calendar: cal) else { continue }
            if n.bed.timeIntervalSince(target) <= Double(onTimeMinutes) * 60, n.bed > target.addingTimeInterval(-3 * 3600), n.asleep >= need {
                ledger.sleepLit.insert(morning)
                lit.append(morning)
            }
        }
        return lit.sorted()
    }

    /// Nights on target in a row up to this morning (last night not known yet doesn't break it).
    public static func streak(_ ledger: DayLedger, now: Date, calendar cal: Calendar) -> Int {
        var day = cal.startOfDay(for: now), n = 0, grace = 1
        while n < 3660 {
            if ledger.sleepLit.contains(DayKeys.key(day, cal)) { n += 1; grace = 0 } else if grace > 0 { grace -= 1 } else { break }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return n
    }

    /// The Sleep skill: a level made of nights on target (one night counts as an hour of the curve).
    public static func skill(_ ledger: DayLedger) -> SkillLevel {
        Levels.make("sleep", "Sleep", minutes: ledger.sleepLit.count * 60, bonus: 0)
    }

    /// "Sleep +30", shown apart from work XP.
    public static func xp(_ ledger: DayLedger) -> Int { ledger.sleepLit.count * nightXP }

    /// "In bed by 22:45"
    public static func line(_ target: Date, calendar cal: Calendar) -> String { "In bed by \(TimeText.clock(target, cal))" }
}
