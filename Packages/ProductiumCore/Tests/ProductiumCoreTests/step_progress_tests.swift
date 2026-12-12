import XCTest
@testable import ProductiumCore

final class StepProgressTests: XCTestCase {
    func testFinishedStepsCountInAnyOrderTowardPermanentMilestones() {
        var items = (0..<6).map { WorkItem(title: "Step \($0)", kind: .assignment, due: Fx.mon(23, plusDays: 3)) }
        for i in [4, 1, 2] { items[i].isDone = true; items[i].doneAt = Fx.mon(18) }
        let p = StepProgress.make(items: items, history: TaskHistory(), now: Fx.mon(20), calendar: Fx.cal)
        XCTAssertEqual(p.total, 3)
        XCTAssertEqual(p.thisWeek, 3)
        XCTAssertEqual(p.milestone, 5)
        XCTAssertEqual(p.toNext, 2)
    }
}
