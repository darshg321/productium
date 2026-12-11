import XCTest
@testable import ProductiumCore

final class NextActionTests: XCTestCase {
    func testASessionPinnedForLaterIsntDoneToday() {
        let reading = WorkItem(title: "Reading", kind: .reading, due: Fx.mon(23, plusDays: 3), estimateMinutes: 120)
        let pinned = Entry(title: "Reading", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying, taskId: reading.id,
                           source: .you, createdAt: Fx.mon(8))
        let now = Fx.mon(10)
        XCTAssertEqual(TaskProgress.loggedToday(reading.id, entries: [pinned], now: now, calendar: Fx.cal), 0)
        let next = NextActions.make(plan: .empty, items: [reading], entries: [pinned], running: nil, now: now, calendar: Fx.cal)
        XCTAssertFalse(next.contains { $0.kind == .resume }, "\(next.map(\.reason))")
    }

    func testDueTomorrowMeansTheNextCalendarDay() {
        let item = WorkItem(title: "Lab", kind: .assignment, due: Fx.mon(8, plusDays: 2), estimateMinutes: 30)
        let r = NextActions.reason(item, block: nil, minutes: 30, doneToday: 0, anchors: [], now: Fx.mon(22), calendar: Fx.cal)
        XCTAssertNotEqual(r, "due tomorrow", "Mon 22:00 → Wed 08:00 is the day after tomorrow")
        let soon = WorkItem(title: "Lab", kind: .assignment, due: Fx.mon(23, plusDays: 1), estimateMinutes: 30)
        XCTAssertEqual(NextActions.reason(soon, block: nil, minutes: 30, doneToday: 0, anchors: [], now: Fx.mon(9), calendar: Fx.cal),
                       "due tomorrow")
    }
}

final class NextActionChoiceTests: XCTestCase {
    func testOneRecommendationWithAReasonAndAtMostTwoAlternates() {
        let items = (0..<4).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, plusDays: 1 + $0), estimateMinutes: 45) }
        let now = Fx.mon(15, 30)
        let plan = Planner.plan(Fx.input(now: now, items: items))
        let next = NextActions.make(plan: plan, items: items, entries: [], running: nil, now: now, calendar: Fx.cal)
        XCTAssertLessThanOrEqual(next.count, 3)
        XCTAssertFalse(try XCTUnwrap(next.first).reason.isEmpty)
        let skipped = NextActions.make(plan: plan, items: items, entries: [], running: nil, skipped: [next[0].itemId], now: now, calendar: Fx.cal)
        XCTAssertNotEqual(skipped.first?.itemId, next[0].itemId, "Not Now moves to the next one without changing the plan")
    }

    func testUnfinishedWorkFromEarlierTodayIsContinue() {
        let a = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 3), estimateMinutes: 120)
        let b = WorkItem(title: "Math", kind: .assignment, due: Fx.mon(23, plusDays: 1), estimateMinutes: 45)
        let worked = Entry(title: "Essay", start: Fx.mon(16), end: Fx.mon(16, 40), category: CategoryTree.studying, taskId: a.id,
                           source: .you, createdAt: Fx.mon(16, 40))
        let now = Fx.mon(17)
        var input = Fx.input(now: now, items: [a, b])
        input.entries.append(worked)
        let plan = Planner.plan(input)
        let next = NextActions.make(plan: plan, items: [a, b], entries: [worked], running: nil, now: now, calendar: Fx.cal)
        XCTAssertTrue(next.contains { $0.itemId == a.id && $0.kind == .resume })
    }
}
