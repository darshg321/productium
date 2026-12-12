import XCTest
@testable import ProductiumCore

final class TaskProgressTests: XCTestCase {
    private func session(_ task: UUID, _ h: Int, _ mins: Int, end: Bool = true) -> Entry {
        Entry(title: "Hamlet", start: Fx.mon(h), end: end ? Fx.mon(h).addingTimeInterval(Double(mins) * 60) : nil,
              category: CategoryTree.studying, taskId: task, source: .you, createdAt: Fx.mon(h).addingTimeInterval(Double(mins) * 60))
    }

    func testLoggedWorkComesOffWhatsPlanned() {
        let item = WorkItem(title: "Hamlet", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 360)
        let es = [session(item.id, 16, 84)]
        XCTAssertEqual(TaskProgress.remaining(item, entries: es, now: Fx.mon(19)), 276)
        let plan = Planner.plan(Fx.input(now: Fx.mon(19), items: [item], entries: es))
        XCTAssertEqual(plan.study(for: item.id).reduce(0) { $0 + $1.minutes }, 276)
        let over = [session(item.id, 9, 400)]
        XCTAssertEqual(TaskProgress.remaining(item, entries: over, now: Fx.mon(19)), TaskProgress.overrunMinutes, "open means not finished")
    }

    func testAskedOnceAfterStoppingNeverWhileWorking() {
        var item = WorkItem(title: "Hamlet", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 360)
        XCTAssertNil(TaskProgress.toAsk(entries: [session(item.id, 16, 0, end: false)], items: [item], now: Fx.mon(16, 40)), "still working")
        let es = [session(item.id, 16, 60)]
        XCTAssertEqual(TaskProgress.toAsk(entries: es, items: [item], now: Fx.mon(17, 5))?.taskId, item.id)
        XCTAssertNil(TaskProgress.toAsk(entries: es, items: [item], now: Fx.mon(21)), "too long ago")
        TaskProgress.answer(&item, choice: nil, left: nil, entries: es, now: Fx.mon(17, 6))
        XCTAssertNil(TaskProgress.toAsk(entries: es, items: [item], now: Fx.mon(17, 10)), "skipped is answered")
        XCTAssertEqual(item.estimateMinutes, 360, "skipping changes nothing")
    }

    func testALongerAnswerIsUsedAndTheOriginalKept() {
        var item = WorkItem(title: "Hamlet", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 120)
        let es = [session(item.id, 16, 90)]
        TaskProgress.answer(&item, choice: .half, entries: es, now: Fx.mon(17, 35))
        XCTAssertEqual(item.progress?.minutes, 90, "half done after 90 min: 90 more, not the 30 the estimate says")
        XCTAssertEqual(item.estimateMinutes, 180)
        XCTAssertEqual(item.originalEstimate, 120)
        let later = es + [session(item.id, 19, 30)]
        XCTAssertEqual(TaskProgress.remaining(item, entries: later, now: Fx.mon(20)), 60, "work after the answer comes off it")
        TaskProgress.answer(&item, left: 200, entries: later, now: Fx.mon(20))
        XCTAssertEqual(item.estimateMinutes, 320, "a typed time left is used as it is")
        XCTAssertEqual(item.originalEstimate, 120)
    }
}
