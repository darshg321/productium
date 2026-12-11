import XCTest
@testable import ProductiumCore

/// v1.3 Part D: the three rings from the `history` scenario.
final class DayRingsTests: XCTestCase {
    let cal = Fx.cal
    let now = Fx.mon(16, 40, plusDays: 2)

    func rings(_ st: AppState, _ day: Date) -> DayRings {
        DayRings.make(day, asked: st.dayPlans[DayKeys.key(day, cal)] ?? [:], entries: st.entries, items: st.items, tree: st.categories,
                      limit: DayRings.limit(goals: st.goals, taper: st.taper, tree: st.categories), now: now, calendar: cal)
    }

    func testHistoryDaysHaveThreeRings() {
        let h = Scenarios.make(.history, now: now, calendar: cal)
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        let r = rings(h, yesterday)
        XCTAssertEqual(r.workGoal, 120, "two sessions of an hour were asked")
        XCTAssertGreaterThan(r.workMinutes, 0)
        XCTAssertGreaterThan(r.wakingMinutes, 10 * 60)
        XCTAssertGreaterThan(r.tracked, 0.3)
        XCTAssertLessThanOrEqual(r.tracked, 1)
        XCTAssertEqual(r.limitGoal, DayRings.defaultLimit)
        XCTAssertGreaterThanOrEqual(r.limitMinutes, 20, "the scrolling each evening")
        // The same numbers the day score uses.
        let score = DayScore.make(yesterday, asked: h.dayPlans[DayKeys.key(yesterday, cal)] ?? [:], entries: h.entries, items: h.items,
                                  tree: h.categories, now: now, calendar: cal)
        XCTAssertEqual(r.workMinutes, score.workMinutes)
        XCTAssertEqual(r.workGoal, score.askedMinutes)
        XCTAssertEqual(r.wakingMinutes - r.trackedMinutes, score.untrackedMinutes)
        XCTAssertTrue(r.limitLabel.hasSuffix("of 60 min"))
    }

    func testProgressLabelsAndClosing() {
        let r = DayRings(workMinutes: 150, workGoal: 120, wakingMinutes: 900, trackedMinutes: 897, gaps: 0, limitMinutes: 18, limitGoal: 60)
        XCTAssertEqual(r.work, 1.25, accuracy: 0.001, "a second lap")
        XCTAssertTrue(r.workClosed)
        XCTAssertTrue(r.trackedClosed)
        XCTAssertFalse(r.limitClosed)
        XCTAssertEqual(r.limitLabel, "18 of 60 min")
        XCTAssertEqual(r.workLabel, "2h 30m of 2h")
        XCTAssertEqual(r.trackedSubtitle, "No gap over 15 min")
        let none = DayRings(workMinutes: 0, workGoal: 0, wakingMinutes: 0, trackedMinutes: 0, gaps: 0, limitMinutes: 0, limitGoal: 60)
        XCTAssertEqual(none.workLabel, "0m · nothing asked")
        XCTAssertFalse(none.workClosed)
    }

    func testTheLimitComesFromAGoalOrTheTaper() {
        let tree = CategoryTree()
        var taper = ScreenTaper()
        XCTAssertEqual(DayRings.limit(goals: [], taper: taper, tree: tree), 60)
        taper.targetMinutes = 75
        XCTAssertEqual(DayRings.limit(goals: [], taper: taper, tree: tree), 75)
        let g = Goal(title: "Scrolling", measure: .category(CategoryTree.scrolling), period: .day, target: 45, direction: .atMost,
                     origin: .you, createdAt: now)
        XCTAssertEqual(DayRings.limit(goals: [g], taper: taper, tree: tree), 45)
    }

    func testShortGapsDontCountAsUntracked() {
        let day = Fx.mon(0, plusDays: 1)
        let at = { (h: Int, m: Int) in Fx.mon(h, m, plusDays: 1) }
        let entries = [
            Fx.told("Sleep", Fx.mon(23, plusDays: 0), at(7, 0), CategoryTree.sleep),
            Fx.told("Scrolling", at(7, 0), at(8, 0), CategoryTree.scrolling),
            Fx.told("Work", at(8, 10), at(9, 0), CategoryTree.work),
            Fx.told("Free", at(9, 20), at(10, 0), CategoryTree.free),
        ]
        let r = DayRings.make(day, asked: [:], entries: entries, items: [], tree: CategoryTree(), limit: 60, now: at(10, 0), calendar: cal)
        XCTAssertEqual(r.wakingMinutes - r.trackedMinutes, 20, "the 10 min gap after scrolling is free, the 20 min one counts")
    }

    func testTheWorkRingAndWorkDoneAgree() {
        let day = Fx.mon(0, plusDays: 1)
        let at = { (h: Int, m: Int) in Fx.mon(h, m, plusDays: 1) }
        let entries = Fx.timetable + [
            Entry(title: "Film reel", start: at(16, 0), end: at(17, 30), category: CategoryTree.work, source: .you, createdAt: at(17, 30)),
            Entry(title: "Scrolling", start: at(17, 30), end: at(18, 0), category: CategoryTree.scrolling, source: .you, createdAt: at(18, 0)),
        ]
        let r = DayRings.make(day, asked: [:], entries: entries, items: [], tree: CategoryTree(), limit: 60, now: at(20, 0), calendar: cal)
        let done = WorkDone.minutes(on: day, entries: entries, tree: CategoryTree(), now: at(20, 0), progress: [], calendar: cal)
        XCTAssertEqual(r.workMinutes, 90, "work with no task counts; class doesn't")
        XCTAssertEqual(done, r.workMinutes)
    }

    func testWorkWithoutTasksUsesTargetAndLoggedSocialMediaCounts() {
        let now = Fx.mon(17)
        var s = AppState()
        s.prefs.dailyWorkTarget = 90
        let idle = Entry(title: "Free time", start: Fx.mon(0), end: now, category: CategoryTree.free, source: .you, createdAt: now)
        s.entries = [idle]
        let rest = DayScore.make(now, state: s, now: now, calendar: cal)
        XCTAssertLessThan(rest.score, 100)
        XCTAssertEqual(rest.deadlines, 15)
        s.entries = [
            Entry(title: "Film reel", start: Fx.mon(14), end: Fx.mon(15), category: CategoryTree.work, source: .you, createdAt: now),
            Entry(title: "Social media", start: Fx.mon(15), end: Fx.mon(15, 20), category: CategoryTree.other, source: .you, createdAt: now),
            Entry(title: "Scrolling", start: Fx.mon(15, 10), end: Fx.mon(15, 30), category: CategoryTree.scrolling, source: .sensor, createdAt: now),
        ]
        let score = DayScore.make(now, state: s, now: now, calendar: cal)
        let rings = DayRings.make(now, state: s, now: now, calendar: cal)
        XCTAssertEqual(score.workMinutes, 60)
        XCTAssertEqual(score.askedMinutes, 90)
        XCTAssertEqual(score.scrollingMinutes, 30)
        XCTAssertEqual(rings.workMinutes, score.workMinutes)
        XCTAssertEqual(rings.workGoal, score.askedMinutes)
        XCTAssertEqual(rings.limitMinutes, score.scrollingMinutes)
        XCTAssertEqual(rings.limitGoal, score.limitGoal)
        XCTAssertEqual(BoardDay(day: DayKeys.key(now, cal), score).work, score.workMinutes)
    }
}
