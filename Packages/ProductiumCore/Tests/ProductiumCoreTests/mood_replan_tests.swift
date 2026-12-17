import XCTest
@testable import ProductiumCore

final class MoodReplanTests: XCTestCase {
    let now = Fx.mon(15, 30)
    let items = [WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 2), estimateMinutes: 600),
                 WorkItem(title: "Math", kind: .assignment, due: Fx.mon(23, plusDays: 1), estimateMinutes: 90)]

    func testARoughDaySaysWhatGotLighterCauseFirst() {
        let before = Planner.plan(Fx.input(now: now, items: items))
        let rough = MoodEntry(at: now, mood: 1)
        let after = Planner.plan(Fx.input(now: now, items: items, moods: [rough]))
        let m = MoodReplan.effect(rough, goal: 60, before: before, after: after, now: now, calendar: Fx.cal)
        XCTAssertTrue(m.hasPrefix("Rough day → today's goal 45 XP"), m)
    }

    func testLowEnergyPutsLightItemsFirst() throws {
        let quick = WorkItem(title: "Sign form", kind: .assignment, due: Fx.mon(23, 30, plusDays: 1), estimateMinutes: 15)
        let all = items + [quick]
        let before = Planner.plan(Fx.input(now: now, items: all))
        let tired = MoodQuadrant.drained.entry(word: "tired", at: now)
        let after = Planner.plan(Fx.input(now: now, items: all, moods: [tired]))
        let queue = try XCTUnwrap(after.budget(on: now, calendar: Fx.cal)?.queue)
        XCTAssertEqual(queue.first?.title, "Sign form")
        XCTAssertNotEqual(before.budget(on: now, calendar: Fx.cal)?.queue.first?.title, "Sign form", "it wasn't first before")
        XCTAssertTrue(MoodReplan.effect(tired, goal: 60, before: before, after: after, now: now, calendar: Fx.cal).hasSuffix("lighter items first."))
    }

    func testNothingChangedIsJustNoted() {
        let plan = Planner.plan(Fx.input(now: now, items: items))
        let good = MoodEntry(at: now, mood: 5)
        let after = Planner.plan(Fx.input(now: now, items: items, moods: [good]))
        XCTAssertEqual(MoodReplan.effect(good, goal: 60, before: plan, after: after, now: now, calendar: Fx.cal), "Noted. Today's plan stays as it is.")
    }

    func testLowEnergyOrARoughDayAsksThreeQuartersOfTheGoal() {
        XCTAssertEqual(DailyGoal.adjusted(60, for: MoodQuadrant.drained.entry(at: now)), 45)
        XCTAssertEqual(DailyGoal.adjusted(60, for: MoodQuadrant.excited.entry(at: now)), 60)
        XCTAssertEqual(DailyGoal.adjusted(30, for: MoodEntry(at: now, mood: 1)), 25)
        var prefs = Preferences()
        prefs.dailyWorkTarget = 120
        XCTAssertEqual(DailyGoal.today(prefs, moods: [MoodQuadrant.drained.entry(at: now.addingTimeInterval(-86400))], now: now, calendar: Fx.cal), 120,
                       "yesterday's mood doesn't count")
    }

    func testTheFourQuadrants() {
        XCTAssertEqual(MoodQuadrant.allCases.map { MoodQuadrant($0.entry(at: now)) }, MoodQuadrant.allCases)
        XCTAssertEqual(MoodQuadrant(MoodEntry(at: now, mood: 5)), .calm, "no energy said: not high")
        XCTAssertEqual(MoodQuadrant.stressed.entry(word: "anxious", at: now).note, "anxious")
    }
}
