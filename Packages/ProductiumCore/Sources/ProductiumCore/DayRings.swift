import Foundation

// v1.3 Part D: three concentric rings like the Fitness app, each a goal that closes: Work (minutes worked on tasks vs
// what today's plan asked), Tracked (share of waking time that's an entry) and Limit (unproductive minutes vs your
// limit; good when it's not closed). Shown on Home, in Review's Day and week strip, and in the Now Live Activity.

public struct DayRings: Codable, Hashable, Sendable {
    public var workMinutes: Int
    /// What today's plan asked or the daily work target.
    public var workGoal: Int
    public var wakingMinutes: Int
    public var trackedMinutes: Int
    /// Waking stretches over 15 min with nothing logged (the Tracked ring's subtitle).
    public var gaps: Int
    public var limitMinutes: Int
    public var limitGoal: Int

    public init(workMinutes: Int, workGoal: Int, wakingMinutes: Int, trackedMinutes: Int, gaps: Int, limitMinutes: Int, limitGoal: Int) {
        self.workMinutes = workMinutes
        self.workGoal = workGoal
        self.wakingMinutes = wakingMinutes
        self.trackedMinutes = trackedMinutes
        self.gaps = gaps
        self.limitMinutes = limitMinutes
        self.limitGoal = limitGoal
    }

    /// Progress past 1 is a second lap (drawn darker, as in Fitness).
    public var work: Double { workGoal == 0 ? (workMinutes > 0 ? 1 : 0) : Double(workMinutes) / Double(workGoal) }
    public var tracked: Double { wakingMinutes == 0 ? 0 : min(1, Double(trackedMinutes) / Double(wakingMinutes)) }
    public var limit: Double { limitGoal == 0 ? 0 : Double(limitMinutes) / Double(limitGoal) }

    public var workClosed: Bool { workGoal > 0 && workMinutes >= workGoal }
    /// Tracked closes when no waking minute is missing (a few stray minutes at the edges don't count).
    public var trackedClosed: Bool { wakingMinutes >= 60 && wakingMinutes - trackedMinutes <= 5 }
    public var limitClosed: Bool { limitGoal > 0 && limitMinutes >= limitGoal }

    /// The words beside each ring (never colour alone, D3).
    public var workLabel: String { workGoal == 0 ? "\(minutesLabel(workMinutes)) · nothing asked" : "\(minutesLabel(workMinutes)) of \(minutesLabel(workGoal))" }
    public var trackedLabel: String { "\(Int((tracked * 100).rounded()))%" }
    public var trackedSubtitle: String {
        gaps == 0 ? "No gap over \(TrackPrompts.goalMinutes) min" : "\(gaps) gap\(gaps == 1 ? "" : "s") over \(TrackPrompts.goalMinutes) min"
    }
    public var limitLabel: String { "\(limitMinutes) of \(limitGoal) min" }

    public static let defaultLimit = 60

    /// The limit: a daily at-most goal on unproductive time or scrolling, else this week's taper limit, else an hour.
    public static func limit(goals: [Goal], taper: ScreenTaper, tree: CategoryTree) -> Int {
        let g = goals.first { g in
            guard g.active, g.period == .day, g.direction == .atMost else { return false }
            switch g.measure {
            case .category(let c): return tree.isUnder(c, CategoryTree.unproductive)
            case .group(let grp): return grp == .unproductive
            default: return false
            }
        }
        return g?.target ?? taper.targetMinutes ?? defaultLimit
    }

    public static func make(_ day: Date, asked: [UUID: Int], entries: [Entry], items: [WorkItem], tree: CategoryTree, limit: Int,
                            now: Date, book: DayRuleBook = DayRuleBook(), homeArrivals: [Date] = [], workTarget: Int = 60,
                            calendar cal: Calendar) -> DayRings {
        let day = DayAccountFacts(day, asked: asked, entries: entries, items: items, tree: tree, now: now, book: book,
                                  homeArrivals: homeArrivals, calendar: cal)
        let asked = day.account.asked
        return DayRings(workMinutes: day.workMinutes, workGoal: asked > 0 ? asked : max(1, workTarget), wakingMinutes: day.wakingMinutes,
                        trackedMinutes: max(0, day.wakingMinutes - day.untrackedMinutes), gaps: Goals.gaps(day.slices).count,
                        limitMinutes: day.limitMinutes, limitGoal: limit)
    }

    public static func make(_ day: Date, state: AppState, now: Date, calendar cal: Calendar) -> DayRings {
        make(day, asked: Accountability.asked(on: day, state: state, calendar: cal), entries: state.entries,
             items: state.items, tree: state.categories, limit: limit(goals: state.goals, taper: state.taper, tree: state.categories),
             now: now, book: state.dayRules, homeArrivals: state.homeArrivals(in: Days.dayInterval(day, cal)),
             workTarget: state.prefs.dailyWorkTarget ?? 60, calendar: cal)
    }
}
