import XCTest
@testable import ProductiumCore

final class TaskEstimatesTests: XCTestCase {
    func testRevisionSupersedesProgressWithoutAskingAboutSameSessionAgain() {
        let now = Fx.mon(16)
        var item = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(22), estimateMinutes: 120)
        let entry = Entry(title: item.title, start: Fx.mon(15), end: now, category: CategoryTree.work,
                          taskId: item.id, source: .you, createdAt: now)
        TaskProgress.answer(&item, left: 40, entries: [entry], now: now)
        TaskProgress.answer(&item, entries: [entry], now: now.addingTimeInterval(60))
        XCTAssertEqual(TaskProgress.remaining(item, entries: [entry], now: now), 40)
        item.reviseEstimate(150, bounds: EstimateBounds(lower: 100, likely: 150, upper: 200))
        XCTAssertEqual(item.originalEstimate, 120)
        XCTAssertEqual(TaskProgress.remaining(item, entries: [entry], now: now), 90)
        XCTAssertEqual(TaskProgress.remaining(item, entries: [entry], now: now, conservative: true), 140)
        XCTAssertNil(TaskProgress.toAsk(entries: [entry], items: [item], now: now.addingTimeInterval(120)))
    }

    func testOverlapCountsOnceInPlanningAndCompletionHistory() {
        let now = Fx.mon(16)
        var item = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(22), estimateMinutes: 70)
        let entries = [Fx.mon(14, 50), Fx.mon(15, 10)].map { start in
            Entry(title: item.title, start: start, end: start.addingTimeInterval(45 * 60), category: CategoryTree.work,
                  taskId: item.id, source: .you, createdAt: now)
        }
        XCTAssertEqual(TaskProgress.remaining(item, entries: entries, now: now), 5)
        item.isDone = true
        let record = TaskHistory.record(item, cleared: false, entries: entries, now: now, calendar: Fx.cal)
        XCTAssertEqual(record.actual, 65)
    }

    func testShadowForecastDoesNotChangeLikelyPlan() {
        let now = Fx.mon(16)
        var quiz = WorkItem(title: "Quiz", kind: .quiz, due: Fx.mon(17), estimateMinutes: 30)
        quiz.estimateBounds = EstimateBounds(lower: 20, likely: 30, upper: 120)
        let input = Fx.input(now: now, items: [quiz], entries: [])
        let plan = Planner.plan(input)
        let forecast = Planner.forecastEstimates(input, likely: plan)
        XCTAssertEqual(plan.study(for: quiz.id).reduce(0) { $0 + $1.minutes }, 30)
        XCTAssertNil(forecast?.likelyShortfalls[quiz.id])
        XCTAssertGreaterThanOrEqual(forecast?.conservativeShortfalls[quiz.id] ?? 0, 60)
        XCTAssertEqual(Planner.plan(input).minutes(for: quiz.id), plan.minutes(for: quiz.id))
    }

    func testSleepOptionCannotScheduleOverALateAnchor() {
        let now = Fx.mon(18)
        var item = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(23), estimateMinutes: 60)
        item.sleepCutMinutes = 60
        let event = Entry(title: "Event", start: now, end: item.due, category: CategoryTree.essentials, source: .you)
        let plan = Planner.plan(Fx.input(now: now, items: [item], entries: [event]))
        XCTAssertTrue(plan.study(for: item.id).isEmpty)
        XCTAssertEqual(plan.shortfalls[item.id], 60)
    }

    func testOvernightAnchorBlocksWorkAfterMidnight() {
        let now = Fx.mon(7, plusDays: 1)
        let item = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(10, plusDays: 1), estimateMinutes: 60)
        let event = Entry(title: "Overnight event", start: Fx.mon(22), end: item.due,
                          category: CategoryTree.essentials, source: .you)
        let plan = Planner.plan(Fx.input(now: now, items: [item], entries: [event]))
        XCTAssertTrue(plan.study(for: item.id).isEmpty)
        XCTAssertEqual(plan.shortfalls[item.id], 60)
    }

    func testInvalidStartRestrictionIsReportedInsteadOfHidingTask() {
        let now = Fx.mon(15)
        var item = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(18), estimateMinutes: 60)
        item.notBefore = Fx.mon(19)
        let plan = Planner.plan(Fx.input(now: now, items: [item], entries: []))
        XCTAssertTrue(plan.study(for: item.id).isEmpty)
        XCTAssertEqual(plan.shortfalls[item.id], 60)
    }

    func testBoundsRejectInvalidRangesAndRoundTripWithTask() throws {
        XCTAssertNil(EstimateBounds(lower: 60, likely: 45, upper: 90))
        XCTAssertNil(EstimateBounds(lower: 15, likely: 45, upper: 40))
        var task = WorkItem(title: "Assignment", kind: .assignment, due: Fx.mon(17), estimateMinutes: 45)
        task.estimateBounds = EstimateBounds(lower: 30, likely: 45, upper: 90)
        XCTAssertEqual(try JSONDecoder().decode(WorkItem.self, from: JSONEncoder().encode(task)), task)
    }
}
