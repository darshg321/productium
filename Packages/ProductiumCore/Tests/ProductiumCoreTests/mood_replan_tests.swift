import XCTest
@testable import ProductiumCore

final class MoodReplanTests: XCTestCase {
    let now = Fx.mon(15, 30)
    let items = [WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 2), estimateMinutes: 600),
                 WorkItem(title: "Math", kind: .assignment, due: Fx.mon(23, plusDays: 1), estimateMinutes: 90)]

    func testARoughDaySaysWhatGotLighter() {
        let before = Planner.plan(Fx.input(now: now, items: items))
        let after = Planner.plan(Fx.input(now: now, items: items, moods: [MoodEntry(at: now, mood: 1)]))
        let next = NextActions.make(plan: after, items: items, entries: [], running: nil, now: now, calendar: Fx.cal).first
        let m = MoodReplan.message(before: before, after: after, next: next, now: now, calendar: Fx.cal)
        XCTAssertTrue(m.hasPrefix("Rough day, so today asks for less.") || m.hasPrefix("Hard day"), m)
        XCTAssertFalse(m.contains("A few minutes of progress"), "one sentence of the planner's line")
        if let next { XCTAssertTrue(m.contains("Next: \(next.title)"), m) }
        if MoodReplan.workLeft(after, now: now, calendar: Fx.cal) < MoodReplan.workLeft(before, now: now, calendar: Fx.cal) - 4 {
            XCTAssertTrue(m.contains("of work left today, was"), m)
        }
    }

    func testNothingChangedIsJustNoted() {
        let plan = Planner.plan(Fx.input(now: now, items: items))
        let after = Planner.plan(Fx.input(now: now, items: items, moods: [MoodEntry(at: now, mood: 5)]))
        XCTAssertEqual(MoodReplan.message(before: plan, after: after, next: nil, now: now, calendar: Fx.cal),
                       "Noted. Today's plan stays as it is.")
    }

    func testFirstSentence() {
        XCTAssertEqual(MoodReplan.firstSentence("Rough day, so today asks for less. Start small."), "Rough day, so today asks for less.")
        XCTAssertEqual(MoodReplan.firstSentence("One line"), "One line")
    }
}
