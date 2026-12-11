import XCTest
@testable import ProductiumCore

final class PauseTests: XCTestCase {
    func testPauseResumeKeepsTheTimeLeftAndStopEndsAtThePause() {
        let task = UUID()
        var es = [Entry(title: "Essay", start: Fx.mon(16), end: nil, category: CategoryTree.studying, taskId: task, source: .you,
                        createdAt: Fx.mon(16))]
        let p = PausedSession.pause(entries: &es, plannedEnd: Fx.mon(16, 40), now: Fx.mon(16, 25), calendar: Fx.cal)!
        XCTAssertNil(TimeLog.running(es))
        XCTAssertEqual(es[0].end, Fx.mon(16, 25), "the time ends at the pause")
        XCTAssertEqual(p.left, 15 * 60)
        let r = p.resume(now: Fx.mon(17))
        XCTAssertEqual(r.op.noun, .task)
        XCTAssertEqual(r.ends, Fx.mon(17, 15), "the countdown carries on")
        let item = WorkItem(id: task, title: "Essay", kind: .essay, due: Fx.mon(12, plusDays: 3))
        let card = NowActivity.make(NowInput(now: Fx.mon(16, 40), calendar: Fx.cal, entries: es, plan: .empty, items: [item],
                                             tree: CategoryTree(), paused: p))!.card
        XCTAssertEqual(card.title, "Paused: Essay")
        XCTAssertEqual(card.kind, .paused)
        XCTAssertNil(card.since)
        XCTAssertNil(card.ends)
        XCTAssertEqual(card.buttons.map(\.action), ["resume", "stop"])
    }
}
