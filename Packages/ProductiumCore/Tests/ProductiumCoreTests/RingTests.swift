import XCTest
@testable import ProductiumCore

/// A four-week log: school days with homework after school and some scrolling, weekends with gaming.
enum Week4 {
    static let cal = Fx.cal
    /// School Mon–Fri 8:30–15:00, running since five weeks before the test's Monday.
    static let timetable: [Entry] = Fx.timetable.filter { $0.title == "School" }.map { e in
        var x = e
        x.repeats?.from = Fx.mon(0, plusDays: -35)
        return x
    }

    static func e(_ t: String, _ c: CategoryID, _ d: Int, _ h: Int, _ m: Int, _ h2: Int, _ m2: Int, src: EntrySource = .you) -> Entry {
        let s = Fx.mon(h, m, plusDays: d), end = Fx.mon(h2, m2, plusDays: d)
        return Entry(title: t, start: s, end: end, category: c, source: src, createdAt: end)
    }

    /// Days -28 … -1 before Monday 16 Nov (plus `extra` for today).
    static func log(scrollWeekday: Int = 60) -> [Entry] {
        var out = timetable
        for d in -28 ..< 0 {
            let day = Fx.mon(12, plusDays: d)
            let wd = cal.component(.weekday, from: day)
            out.append(e("Sleep", CategoryTree.sleep, d, 0, 0, 7, 0, src: .health))
            if (2...6).contains(wd) {
                out.append(e("Getting ready", CategoryTree.gettingReady, d, 7, 0, 7, 40))
                out.append(e("Walk", CategoryTree.travel, d, 8, 0, 8, 25, src: .sensor))
                out.append(e("Homework", CategoryTree.studying, d, 16, 0, 17, 30))
                out.append(e("Dinner", CategoryTree.meals, d, 18, 0, 18, 30))
                out.append(e("Scrolling", CategoryTree.scrolling, d, 21, 0, 21, scrollWeekday))
                out.append(e("Sleep", CategoryTree.sleep, d, 23, 0, 23, 59, src: .health))
            } else {
                out.append(e("Gaming", CategoryTree.free, d, 13, 0, 16, 0))
                out.append(e("Scrolling", CategoryTree.scrolling, d, 20, 0, 22, 0))
            }
        }
        return out
    }
}

final class GoalTests: XCTestCase {
    let cal = Fx.cal

    func testA16MinuteGapFailsTheTrackingGoal() {
        let es = Week4.timetable + [Week4.e("Homework", CategoryTree.studying, 0, 15, 16, 17, 0)]
        let p = Goals.progress(Goal.trackingGaps, entries: es, tree: CategoryTree(), items: [], now: Fx.mon(17), book: DayRuleBook(), homeArrivals: [], calendar: cal)
        // Midnight–8:30 is untracked too here (no sleep entry), so that's one; 15:00–15:16 is the other.
        XCTAssertEqual(p.value, 2)
        XCTAssertFalse(p.met)
        let ok = Week4.timetable + [Week4.e("Sleep", CategoryTree.sleep, 0, 0, 0, 7, 0, src: .health),
                                    Week4.e("Walk", CategoryTree.travel, 0, 7, 0, 8, 15, src: .sensor),
                                    Week4.e("Homework", CategoryTree.studying, 0, 15, 15, 17, 0)]
        let p2 = Goals.progress(Goal.trackingGaps, entries: ok, tree: CategoryTree(), items: [], now: Fx.mon(17), book: DayRuleBook(), homeArrivals: [], calendar: cal)
        XCTAssertEqual(p2.value, 0, "8:15–8:30 and 15:00–15:15 are exactly 15: fine. School, sleep and sensor time count as tracked")
        XCTAssertTrue(p2.met)
    }

    func testDayWeekUpperLimitAndTaskCount() {
        let log = Week4.log()
        let study = Goal(title: "Studying", measure: .category(CategoryTree.studying), period: .day, target: 120, createdAt: Fx.mon(0))
        let p = Goals.progress(study, entries: log, tree: CategoryTree(), items: [], now: Fx.mon(23, plusDays: -1), book: DayRuleBook(), homeArrivals: [], calendar: cal,
                               at: Fx.mon(12, plusDays: -3))
        XCTAssertEqual(p.value, 90)
        XCTAssertFalse(p.met)
        XCTAssertEqual(p.line, "Studying 1h 30m of 2h")
        let week = Goal(title: "Studying", measure: .category(CategoryTree.studying), period: .week, target: 360, createdAt: Fx.mon(0))
        let w = Goals.progress(week, entries: log, tree: CategoryTree(), items: [], now: Fx.mon(12, plusDays: -1), book: DayRuleBook(), homeArrivals: [], calendar: cal)
        XCTAssertEqual(w.value, 5 * 90)
        XCTAssertTrue(w.met)
        let scroll = Goal(title: "Scrolling", measure: .category(CategoryTree.scrolling), period: .day, target: 60, direction: .atMost,
                          createdAt: Fx.mon(0))
        XCTAssertTrue(Goals.progress(scroll, entries: log, tree: CategoryTree(), items: [], now: Fx.mon(12, plusDays: -3), book: DayRuleBook(), homeArrivals: [], calendar: cal,
                                     at: Fx.mon(12, plusDays: -3)).met)
        XCTAssertFalse(Goals.progress(scroll, entries: log, tree: CategoryTree(), items: [], now: Fx.mon(12, plusDays: -1), book: DayRuleBook(), homeArrivals: [], calendar: cal,
                                      at: Fx.mon(23, plusDays: -2)).met, "Saturday: 2h")
        var a = WorkItem(title: "A", kind: .chore, due: Fx.mon(20)); a.isDone = true; a.doneAt = Fx.mon(10)
        var b = WorkItem(title: "B", kind: .chore, due: Fx.mon(20)); b.isDone = true; b.doneAt = Fx.mon(11)
        let tasks = Goal(title: "Tasks", measure: .tasksDone, period: .day, target: 3, createdAt: Fx.mon(0))
        let t = Goals.progress(tasks, entries: [], tree: CategoryTree(), items: [a, b], now: Fx.mon(12), book: DayRuleBook(), homeArrivals: [], calendar: cal)
        XCTAssertEqual(t.line, "2 of 3 tasks")
        XCTAssertEqual(Goals.daysMet(study, days: (1...7).map { Fx.mon(12, plusDays: -$0) }, entries: log, tree: CategoryTree(),
                                     items: [], now: Fx.mon(8), book: DayRuleBook(), homeArrivals: [], calendar: cal), 0)
    }

    func testSuggestedGoalsAreJustAboveWhatYouDoAndOnlyAIGoalsMove() {
        let s = Goals.suggest(entries: Week4.log(), tree: CategoryTree(), existing: [], now: Fx.mon(8), book: DayRuleBook(), homeArrivals: [], calendar: cal)
        XCTAssertEqual(s.map(\.title), ["Studying", "Scrolling"])
        XCTAssertEqual(s[0].target, 105, "median day 90 × 1.1, rounded to 15")
        XCTAssertEqual(s[1].direction, .atMost)
        var ai = s[0]
        XCTAssertTrue(Goals.nudge(&ai, to: 200))
        XCTAssertEqual(ai.target, 116, "at most 10%")
        var mine = s[0]; mine.origin = .you
        XCTAssertFalse(Goals.nudge(&mine, to: 200))
        XCTAssertTrue(Goals.suggest(entries: Week4.timetable, tree: CategoryTree(), existing: [], now: Fx.mon(8), book: DayRuleBook(), homeArrivals: [], calendar: cal).isEmpty)
    }

    func testAWeekGoalSpansTheCalendarWeekAcrossADSTChange() {
        let nov2 = Fx.mon(12, plusDays: -14)
        let r = Goals.range(.week, now: nov2, calendar: Fx.cal)
        XCTAssertEqual(r, Fx.cal.dateInterval(of: .weekOfYear, for: nov2), "the calendar's week, not start + 7 × 24 h")
    }
}

final class RingTests: XCTestCase {
    let cal = Fx.cal

    func testTotalsAddUpAndUntrackedCounts() {
        let log = Week4.log() + [Week4.e("Sleep", CategoryTree.sleep, 0, 0, 0, 7, 0, src: .health)]
        let day = Days.dayInterval(Fx.mon(12), cal)
        let r = RingModel.make(entries: log, tree: CategoryTree(), range: day, now: Fx.mon(16), calendar: cal)
        XCTAssertEqual(r.actualMinutes, 16 * 60, "midnight to now")
        XCTAssertEqual(r.groups.reduce(0) { $0 + $1.minutes }, r.actualMinutes)
        XCTAssertEqual(r.categories.reduce(0) { $0 + $1.minutes }, r.actualMinutes)
        XCTAssertEqual(r.untrackedMinutes, 90 + 60, "7:00–8:30 and 15:00–16:00")
        XCTAssertEqual(r.trackingGaps, 2)
        XCTAssertEqual(r.categories.first { $0.id == CategoryTree.school }?.minutes, 390)
        XCTAssertTrue(r.forecastMinutes <= 8 * 60, "only the hours left")
    }

    func testDrillAndPreviousPeriod() {
        var tree = CategoryTree()
        let math = tree.add("Math", under: CategoryTree.studying)!
        var log = Week4.log()
        log.append(Week4.e("Math", math.id, -1, 19, 0, 20, 0))
        let week = DateInterval(start: Fx.mon(0, plusDays: -7), duration: 7 * 86400)
        let prev = DateInterval(start: Fx.mon(0, plusDays: -14), duration: 7 * 86400)
        let r = RingModel.make(entries: log, tree: tree, range: week, now: Fx.mon(0), previous: prev, calendar: cal)
        let studying = r.categories.first { $0.id == CategoryTree.studying }!
        XCTAssertEqual(studying.minutes, 5 * 90 + 60, "a leaf counts in its level-2 parent")
        XCTAssertEqual(studying.previous, 5 * 90)
    }
}

final class GoalRewardTests: XCTestCase {
    func testGoalsAreMomentsOncePerDay() {
        let cal = Fx.cal
        var log = RewardLog()
        let s = RewardSettings(level: .full, surpriseRate: 0)
        let a = Rewards.respond(to: .goalClosed(title: "Studying", weekly: false, daysThisMonth: 12), log: &log, settings: s, now: Fx.mon(19), calendar: cal)
        XCTAssertEqual(a?.title, "Studying goal reached")
        XCTAssertEqual(a?.detail, "12 days this month", "a count, never a streak")
        XCTAssertEqual(a?.intensity, .medium)
        XCTAssertNil(Rewards.respond(to: .goalClosed(title: "Studying", weekly: false, daysThisMonth: 12), log: &log, settings: s,
                                     now: Fx.mon(20), calendar: cal), "once a day")
        XCTAssertEqual(Rewards.respond(to: .goalClosed(title: "Extracurricular", weekly: true, daysThisMonth: nil), log: &log, settings: s,
                                       now: Fx.mon(20), calendar: cal)?.intensity, .big)
    }
}
