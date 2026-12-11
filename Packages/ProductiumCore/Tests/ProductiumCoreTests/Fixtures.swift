import Foundation
@testable import ProductiumCore

enum Fx {
    static var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Vancouver")!
        c.firstWeekday = 2
        return c
    }()

    static func calendar(_ tz: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c
    }

    /// Toronto, where the 2026-11-18 backup was made.
    static let toronto = calendar(TimeZone(identifier: "America/Toronto")!)

    static func mon(_ h: Int, _ m: Int = 0, plusDays d: Int = 0) -> Date {
        let base = cal.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: h, minute: m))!
        return cal.date(byAdding: .day, value: d, to: base)!
    }

    /// Midnight starting Monday 16 Nov 2026 + `d` days.
    static func day(_ d: Int) -> Date { mon(0, plusDays: d) }

    /// An entry you logged, created when it ended (or started, while running).
    static func told(_ title: String, _ s: Date, _ e: Date?, _ c: CategoryID = CategoryTree.free, task: UUID? = nil) -> Entry {
        Entry(title: title, start: s, end: e, category: c, taskId: task, source: .you, createdAt: e ?? s)
    }

    /// An entry you logged, `minutes` long from `h:m` on Monday + `day`.
    static func told(_ title: String, _ c: CategoryID, day: Int = 0, _ h: Int, _ m: Int = 0, minutes: Int = 30,
                     place: UUID? = nil) -> Entry {
        let s = mon(h, m, plusDays: day)
        return Entry(title: title, start: s, end: s.addingTimeInterval(Double(minutes) * 60), category: c, placeId: place,
                     source: .you, createdAt: s)
    }

    /// Study minutes the plan puts on Monday.
    static func monday(_ p: Plan) -> Int { p.blocks(on: mon(12), calendar: cal).filter(\.isStudy).reduce(0) { $0 + $1.minutes } }

    static func state(items: [WorkItem] = []) -> DumpState { DumpState(items: items, moods: [], screen: [], prefs: Preferences()) }

    static let school = Commitment(title: "School", kind: .school, weekdays: [2, 3, 4, 5, 6],
                                   start: TimeOfDay(8, 30), end: TimeOfDay(15, 0))
    static let soccer = Commitment(title: "Soccer practice", kind: .extracurricular, weekdays: [2, 4],
                                   start: TimeOfDay(16, 0), end: TimeOfDay(17, 30))

    /// The same week as `school` + `soccer`, as v1.2 entries (Mon–Fri school 8:30–15:00, Mon / Wed soccer 16:00–17:30).
    static var timetable: [Entry] { timetable(in: cal) }

    /// The same, with its clock times in another calendar (a phone in another time zone).
    static func timetable(in c: Calendar) -> [Entry] {
        func at(_ h: Int, _ m: Int = 0) -> Date { c.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: h, minute: m))! }
        return [Entry(title: "School", start: at(8, 30), end: at(15), category: CategoryTree.school,
                      repeats: .weekly([2, 3, 4, 5, 6]), source: .you),
                Entry(title: "Soccer practice", start: at(16), end: at(17, 30), category: CategoryTree.extracurricular,
                      repeats: .weekly([2, 4]), source: .you)]
    }

    static var schoolEntries: [Entry] { [timetable[0]] }

    /// `NudgeInput` with `v12Prompts` unless the test sets its own.
    static func nudgeInput(now: Date, calendar: Calendar, plan: Plan, items: [WorkItem], settings: NudgeSettings,
                           startedBlockId: UUID? = nil, answeredBlockIds: Set<UUID> = [], snoozedBlockIds: Set<UUID> = [],
                           running: Entry? = nil, limit: Int = 52, timeLabel: ((Date) -> String)? = nil,
                           policy: BehaviourPolicy = BehaviourPolicy(), dayRules: DayRuleBook = DayRuleBook(),
                           prompts: PromptSettings? = nil, alarmsAllowed: Bool = true, liveActivity: Bool = true,
                           tree: CategoryTree = CategoryTree()) -> NudgeInput {
        NudgeInput(now: now, calendar: calendar, plan: plan, items: items, settings: settings, startedBlockId: startedBlockId,
                   answeredBlockIds: answeredBlockIds, snoozedBlockIds: snoozedBlockIds, running: running, limit: limit,
                   timeLabel: timeLabel, policy: policy, dayRules: dayRules, prompts: prompts ?? v12Prompts,
                   alarmsAllowed: alarmsAllowed, liveActivity: liveActivity, tree: tree)
    }

    /// What the v1.2 toggles gave every kind (the tests' default before prompts had their own defaults).
    static var v12Prompts: PromptSettings {
        var p = PromptSettings()
        p[.wake] = .alarm
        for k in [PromptKind.sessionStart, .deadline, .sleepCheck, .scrollCheckIns, .checkIn, .movement, .daylight,
                  .bedtime, .leave, .missedStart] { p[k] = .notification }
        return p
    }

    /// Planner input driven by entries and rules (no commitments).
    static func input(now: Date, items: [WorkItem], entries: [Entry], rules: [Rule] = [], categories: CategoryTree? = nil,
                      prefs: Preferences = Preferences(), learned: LearnedModel = LearnedModel(),
                      moods: [MoodEntry] = [], health: [HealthDay] = [], routines: [Routine] = [],
                      horizon: Int = 7) -> PlannerInput {
        var i = PlannerInput(now: now, calendar: cal, items: items, preferences: prefs, learned: learned, health: health,
                             moods: moods, routines: routines, horizonDays: horizon, entries: entries, rules: rules)
        if let categories { i.categories = categories }
        return i
    }

    static func input(now: Date, items: [WorkItem], prefs: Preferences = Preferences(), learned: LearnedModel = LearnedModel(),
                      moods: [MoodEntry] = [], health: [HealthDay] = [], routines: [Routine] = Routine.defaults,
                      horizon: Int = 14) -> PlannerInput {
        PlannerInput(now: now, calendar: cal, items: items, preferences: prefs,
                     learned: learned, health: health, moods: moods, routines: routines, horizonDays: horizon,
                     entries: timetable)
    }
}

extension Plan {
    func study(for id: UUID) -> [PlannedBlock] { blocks.filter { $0.itemId == id && $0.isStudy } }
    func minutes(for id: UUID) -> Int { study(for: id).reduce(0) { $0 + $1.minutes } }
}
