import XCTest
@testable import ProductiumCore

final class TaskMatchTests: XCTestCase {
    let items = [WorkItem(title: "Read Frankenstein", kind: .reading, due: Fx.mon(23)),
                 WorkItem(title: "Practice English presentation", kind: .other, due: Fx.mon(23)),
                 WorkItem(title: "Study for Data test", kind: .test, due: Fx.mon(23)),
                 WorkItem(title: "Data Test", kind: .test, due: Fx.mon(23))]

    func testStemsTyposAndTheBestCoveredTask() {
        XCTAssertEqual(TaskMatch.task(for: "reading frankenstein", in: items)?.title, "Read Frankenstein")
        XCTAssertEqual(TaskMatch.task(for: "Practice englsih lresentation", in: items)?.title, "Practice English presentation")
        XCTAssertEqual(TaskMatch.task(for: "study for data test", in: items)?.title, "Study for Data test")
        XCTAssertEqual(TaskMatch.task(for: "data test", in: items)?.title, "Data Test")
        XCTAssertNil(TaskMatch.task(for: "reading", in: items), "a generic button doesn't take a task")
        XCTAssertNil(TaskMatch.task(for: "english homework", in: items))
    }

    func testAStartNamedLikeATaskStartsTheTask() {
        var s = BoxState(items: items)
        _ = BoxApplier.apply([BoxOp(.entry, .start, BoxFields(title: "Practice englsih lresentation", category: CategoryTree.extracurricular))],
                             to: &s, now: Fx.mon(23, 21), calendar: Fx.cal)
        let r = TimeLog.running(s.entries)
        XCTAssertEqual(r?.taskId, items[1].id)
        XCTAssertEqual(r?.title, "Practice English presentation")
    }
}
