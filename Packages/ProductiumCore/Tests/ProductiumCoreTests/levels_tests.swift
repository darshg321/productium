import XCTest
@testable import ProductiumCore

/// v2.0 §5.6: levels made of hours.
final class LevelsTests: XCTestCase {
    let cal = Fx.cal

    func testTheCurveRisesAndEveryLevelShowsItsHours() {
        XCTAssertEqual((0...7).map(Levels.step), [60, 120, 180, 300, 360, 480, 600, 660], "an hour, then two… later ones in tens")
        XCTAssertGreaterThanOrEqual(Levels.step(20), 45 * 60)
        XCTAssertEqual(Levels.level(xp: 0).level, 0)
        XCTAssertEqual(Levels.level(xp: 59).toNext, 1)
        XCTAssertEqual(Levels.level(xp: 60).level, 1)
        let s = Levels.make("g", "Data Management", minutes: 41 * 60 + 20, bonus: 0)
        XCTAssertEqual(s.line, "Data Management · Level 7 · 41 hr 20 min · 4 hr 40 min to Level 8")
        XCTAssertEqual(s.nextMilestone, 50)
        XCTAssertEqual(Levels.hours(45), "45 min")
    }

    func testOneMinuteOfWorkIsOneXPInItsGoalsSkillAndUnproductiveTimeEarnsNothing() {
        var tree = CategoryTree()
        let dataClass = tree.add("Data Management", under: CategoryTree.school)!, data = tree.add("Data Management", under: CategoryTree.studying)!
        let math = tree.add("Math", under: CategoryTree.studying)!
        let dataGoal = Goal(title: "Data Management", measure: .category(data.id), period: .week, target: 300, createdAt: Fx.mon(0))
        let mathGoal = Goal(title: "Math", measure: .category(math.id), period: .week, target: 300, createdAt: Fx.mon(0))
        let paint = Goal(title: "Painting", measure: .category(CategoryTree.free), period: .week, target: 120, createdAt: Fx.mon(0))
        let limit = Goal(title: "Scrolling", measure: .category(CategoryTree.scrolling), period: .day, target: 30, direction: .atMost, createdAt: Fx.mon(0))
        var asic = WorkItem(title: "asic", kind: .project, due: WorkItem.noDue)
        asic.undated = true
        asic.goalId = paint.id
        let entries = [
            Entry(title: "Data Management", start: Fx.mon(9), end: Fx.mon(10), category: dataClass.id, source: .calendar),
            Fx.told("Problem set", data.id, 16, minutes: 45),
            Fx.told("Math homework", math.id, 17, minutes: 30),
            Fx.told("asic", Fx.mon(18), Fx.mon(18, 40), CategoryTree.projects, task: asic.id),
            Fx.told("Scrolling", CategoryTree.scrolling, 19, minutes: 50),
            Fx.told("Painting", CategoryTree.free, 20, minutes: 20),
        ]
        var ledger = DayLedger()
        let goals = [dataGoal, mathGoal, paint, limit]
        XCTAssertEqual(Levels.refresh(&ledger, entries: entries, items: [asic], goals: goals, tiles: QuickStarts(), tree: tree, since: Fx.mon(8),
                                      now: Fx.mon(22), calendar: cal), 1)
        let day = ledger.days[DayKeys.key(Fx.mon(12), cal)]!
        XCTAssertEqual(day.work, 45 + 30 + 40, "work: required or open; a class isn't work you tracked")
        XCTAssertEqual(day.goals[dataGoal.id], 60 + 45, "a course is one skill: class and study hours together")
        XCTAssertEqual(day.goals[mathGoal.id], 30, "two courses stay two skills")
        XCTAssertEqual(day.goals[paint.id], 40 + 20, "a task's goal first; a non-work goal levels on its own hours")
        XCTAssertNil(day.goals[limit.id])
        let skills = Levels.skills(ledger, goals: goals)
        XCTAssertEqual(skills.map(\.name), ["Data Management", "Painting", "Math"], "a limit is not a skill")
        XCTAssertEqual(skills[0].level, 1)
        XCTAssertEqual(Levels.overall(ledger).minutes, 115)
        XCTAssertEqual(Levels.recent(ledger, now: Fx.mon(22), calendar: cal).today, 115)
        XCTAssertEqual(Levels.refresh(&ledger, entries: entries, items: [asic], goals: goals, tiles: QuickStarts(), tree: tree, since: Fx.mon(8),
                                      now: Fx.mon(23), calendar: cal), 0, "a day is re-read only when its entries change")
        XCTAssertEqual(Levels.refresh(&ledger, entries: entries + [Fx.told("Math homework", math.id, 21, minutes: 30)], items: [asic], goals: goals,
                                      tiles: QuickStarts(), tree: tree, since: Fx.mon(8), now: Fx.mon(23), calendar: cal), 1)
        XCTAssertEqual(Levels.overall(ledger).minutes, 145)
    }

    func testBonusesAreSmallShownApartAndCapped() {
        var ledger = DayLedger()
        for d in 1...10 { ledger.days[DayKeys.key(Fx.mon(12, plusDays: -d), cal)] = DayXP(mark: 1, work: 150, goals: [:]) }
        XCTAssertEqual(Levels.normalDay(ledger), 150)
        let goal = UUID()
        XCTAssertEqual(Levels.award(.budgetMet, on: Fx.mon(20), ledger: &ledger, calendar: cal)?.line, "+10 bonus · queue done")
        XCTAssertNil(Levels.award(.budgetMet, on: Fx.mon(21), ledger: &ledger, calendar: cal), "once a day")
        XCTAssertEqual(Levels.award(.getAhead, on: Fx.mon(21), goalId: goal, ledger: &ledger, calendar: cal)?.xp, 5, "capped near a tenth of a normal day")
        XCTAssertNil(Levels.award(.pick, on: Fx.mon(21), ledger: &ledger, calendar: cal))
        XCTAssertEqual(Levels.overall(ledger).bonus, 15)
        XCTAssertEqual(Levels.overall(ledger).minutes, 1500, "hours and bonus are kept apart")
        let g = Goal(id: goal, title: "Math", measure: .category(CategoryTree.studying), period: .week, target: 60, createdAt: Fx.mon(0))
        XCTAssertEqual(Levels.skills(ledger, goals: [g]).first?.bonus, 5)
    }

    func testMilestonesAreMarkedOnce() {
        let g = Goal(title: "Math", measure: .category(CategoryTree.studying), period: .week, target: 60, createdAt: Fx.mon(0))
        var ledger = DayLedger()
        ledger.days["2026-11-10"] = DayXP(mark: 1, work: 0, goals: [g.id: 26 * 60])
        XCTAssertEqual(Levels.newMilestones(&ledger, goals: [g]).map(\.hours), [10, 25])
        XCTAssertTrue(Levels.newMilestones(&ledger, goals: [g]).isEmpty)
        ledger.days["2026-11-11"] = DayXP(mark: 1, work: 0, goals: [g.id: 24 * 60])
        XCTAssertEqual(Levels.newMilestones(&ledger, goals: [g]).map(\.hours), [50])
    }

    func key(_ back: Int) -> DayKey { DayKeys.key(Fx.mon(12, plusDays: -back), cal) }

    func testTheStreakCountsLitDaysAndAFreezeIsEarnedPerSixHours() {
        var ledger = DayLedger()
        ledger.lit = [key(7), key(6), key(5), key(3), key(1)]
        for d in [7, 6, 5] { ledger.days[key(d)] = DayXP(mark: 1, work: 130, goals: [:]) }
        ledger.days[key(3)] = DayXP(mark: 1, work: 20, goals: [:])
        XCTAssertEqual(Streaks.current(ledger, today: Fx.mon(12), calendar: cal), 2, "day 4 was missed")
        Streaks.settle(&ledger, today: Fx.mon(12), calendar: cal)
        XCTAssertEqual(ledger.frozen, [key(4)], "390 minutes by day 5 earned a freeze; it was spent on day 4")
        XCTAssertEqual(ledger.freezes, 0)
        XCTAssertEqual(ledger.settledThrough, key(3), "the last two days can still be lit or repaired")
        XCTAssertEqual(Streaks.current(ledger, today: Fx.mon(12), calendar: cal), 5, "day 2 is unsettled, so it doesn't break it")
        XCTAssertFalse(Streaks.isPerfect(ledger, today: Fx.mon(12), calendar: cal), "a freeze kept it")
        Streaks.settle(&ledger, today: Fx.mon(12), calendar: cal)
        XCTAssertEqual(ledger.freezeMinutes, 3 * 130 + 20 - 360, "settled once")
    }

    func testAMissedDayIsRepairedByDoubleTheMinimumWithinTwoDays() {
        var ledger = DayLedger()
        ledger.lit = [key(6), key(4), key(3)]
        ledger.days[key(4)] = DayXP(mark: 1, work: 2 * Streaks.litMinutes, goals: [:])
        ledger.days[key(3)] = DayXP(mark: 1, work: 2 * Streaks.litMinutes, goals: [:])
        Streaks.settle(&ledger, today: Fx.mon(12), calendar: cal)
        XCTAssertEqual(ledger.repaired, [key(5): key(4)])
        XCTAssertTrue(ledger.frozen.isEmpty, "no freeze spent")
        XCTAssertEqual(Streaks.current(ledger, today: Fx.mon(12), calendar: cal), 3)

        var two = DayLedger()
        two.lit = [key(7), key(4), key(3)]
        two.days[key(4)] = DayXP(mark: 1, work: 60, goals: [:])
        Streaks.settle(&two, today: Fx.mon(12), calendar: cal)
        XCTAssertEqual(two.repaired, [key(6): key(4)], "one day repairs one missed day")
        XCTAssertEqual(Streaks.current(two, today: Fx.mon(12), calendar: cal), 2, "day 5 broke it")
    }

    func testPlannedDaysOffKeepAPerfectStreak() {
        var ledger = DayLedger()
        ledger.lit = [key(5), key(4), key(2), key(1)]
        ledger.daysOff = [key(3)]
        Streaks.settle(&ledger, today: Fx.mon(12), calendar: cal)
        XCTAssertEqual(Streaks.current(ledger, today: Fx.mon(12), calendar: cal), 4)
        XCTAssertTrue(Streaks.isPerfect(ledger, today: Fx.mon(12), calendar: cal))
        XCTAssertEqual(Streaks.current(DayLedger(), today: Fx.mon(12), calendar: cal), 0)
        XCTAssertEqual(Streaks.nextGoal(after: nil), 7)
        XCTAssertEqual(Streaks.nextGoal(after: 14), 30)
        XCTAssertNil(Streaks.nextGoal(after: 100))
    }

    func testOneRealThingLightsTheDay() {
        var ledger = DayLedger()
        ledger.days[key(0)] = DayXP(mark: 1, work: Streaks.litMinutes - 1, goals: [:])
        XCTAssertTrue(Streaks.lightFromWork(&ledger).isEmpty)
        ledger.days[key(0)]?.work = Streaks.litMinutes
        XCTAssertEqual(Streaks.lightFromWork(&ledger), [key(0)])
        XCTAssertTrue(Streaks.lightFromWork(&ledger).isEmpty, "lit once")

        var task = WorkItem(title: "Chem lab", kind: .assignment, due: Fx.mon(12, plusDays: 3))
        task.estimateMinutes = 60
        let budget = DayBudget(day: Fx.mon(0), share: 20, cap: 120, queue: [], asks: [task.id: 10])
        XCTAssertFalse(Streaks.queueItemDone(budget, items: [task], entries: [], now: Fx.mon(17), calendar: cal))
        let session = Fx.told("Chem lab", Fx.mon(16), Fx.mon(16, 10), CategoryTree.studying, task: task.id)
        XCTAssertTrue(Streaks.queueItemDone(budget, items: [task], entries: [session], now: Fx.mon(17), calendar: cal),
                      "today's ask of 10 minutes is done")
    }

    func testTodaysXPAndTheSessionLine() {
        var ledger = DayLedger()
        let today = DayKeys.key(Fx.mon(12), cal)
        ledger.days[today] = DayXP(mark: 1, work: 42, goals: [:])
        ledger.bonuses = [XPBonus(day: today, kind: .budgetMet, xp: 10)]
        XCTAssertEqual(Levels.today(ledger, now: Fx.mon(12), calendar: cal), 52)
        let e = Fx.told("Chem lab report", Fx.mon(16), Fx.mon(16, 42), CategoryTree.studying)
        XCTAssertEqual(Levels.sessionLine(e, ledger: ledger, goals: [], items: [], tiles: QuickStarts(), tree: CategoryTree(), now: Fx.mon(17)),
                       "+42 XP · Chem lab report · Overall Lv 0 · 42 min")
        let scroll = Fx.told("TikTok", Fx.mon(16), Fx.mon(16, 42), CategoryTree.scrolling)
        XCTAssertNil(Levels.sessionLine(scroll, ledger: ledger, goals: [], items: [], tiles: QuickStarts(), tree: CategoryTree(), now: Fx.mon(17)))
        XCTAssertEqual(DailyGoal.title(120), "Serious · 120 XP")
    }

    func testClosingADayNeedsNoOpenGapAndIsStored() {
        var entries = [Fx.told("Sleep", Fx.mon(0), Fx.mon(7), CategoryTree.sleep), Fx.told("Work", Fx.mon(7), Fx.mon(20), CategoryTree.work)]
        var closed = Set<DayKey>()
        XCTAssertFalse(CloseDay.close(Fx.mon(12), closed: &closed, log: .plain(entries), now: Fx.mon(22), calendar: cal), "20:00–22:00 is open")
        XCTAssertEqual(CloseDay.leaveRest(Fx.mon(12), entries: &entries, book: DayRuleBook(), now: Fx.mon(22), calendar: cal), 1)
        XCTAssertTrue(CloseDay.close(Fx.mon(12), closed: &closed, log: .plain(entries), now: Fx.mon(22), calendar: cal))
        XCTAssertEqual(closed, [DayKeys.key(Fx.mon(12), cal)])
    }

    func testAHarderSessionSizesUpWhatIsLeftAndTheNextStep() {
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 30)
        var draft = WorkItem.step(of: parent, title: "Essay: Draft", minutes: 120, after: nil, createdAt: Fx.mon(8))
        draft.estimateBounds = EstimateBounds(lower: 90, likely: 120, upper: 200)
        let revise = WorkItem.step(of: parent, title: "Essay: Revise", minutes: 60, after: draft.id, createdAt: Fx.mon(8, 1))
        var items = [parent, draft, revise]
        var entries = [Fx.told("Essay: Draft", Fx.mon(16), Fx.mon(16, 40), CategoryTree.projects, task: draft.id)]
        let lines = SessionFeels.record(.harder, for: entries[0].id, entries: &entries, items: &items, now: Fx.mon(17))
        XCTAssertEqual(entries[0].feel, .harder)
        XCTAssertEqual(lines, ["Essay: Draft: 1 hr 20 min → 1 hr 30 min left", "Essay: Revise: 1 hr → 1 hr 10 min left"])
        XCTAssertEqual(items[1].estimateMinutes, 130)
        XCTAssertEqual(items[2].estimateMinutes, 70)
        XCTAssertTrue(SessionFeels.record(.expected, for: entries[0].id, entries: &entries, items: &items, now: Fx.mon(17)).isEmpty)
        var more = entries
        for h in 18...19 { more.append(Fx.told("Essay: Draft", Fx.mon(h), Fx.mon(h, 20), CategoryTree.projects, task: draft.id)) }
        for i in more.indices { more[i].feel = .harder }
        XCTAssertEqual(SessionFeels.kindRatio(.essay, entries: more, items: items), 1.15, accuracy: 0.001, "that kind's estimates run long")
        XCTAssertEqual(SessionFeels.kindRatio(.essay, entries: entries, items: items), 1, "not from one session")
    }
}
