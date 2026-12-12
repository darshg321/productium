import XCTest
@testable import ProductiumCore

final class ScrollFrictionTests: XCTestCase {
    func testCheckInsWaitTheGapBetweenStepsThenStop() {
        let steps = [5, 15, 30]
        XCTAssertEqual(ScrollFriction.nextCheckIn(index: 0, steps: steps), .init(wait: 5, total: 5, last: false, nextIndex: 1))
        XCTAssertEqual(ScrollFriction.nextCheckIn(index: 2, steps: steps), .init(wait: 15, total: 30, last: true, nextIndex: 3))
        XCTAssertNil(ScrollFriction.nextCheckIn(index: 3, steps: steps))
        XCTAssertNil(ScrollFriction.nextCheckIn(index: 0, steps: []))
    }

    func testGraceAndWhenCheckInsRun() {
        let now = Fx.mon(20)
        XCTAssertTrue(ScrollFriction.inGrace(until: now.timeIntervalSince1970 + 60, now: now))
        XCTAssertFalse(ScrollFriction.inGrace(until: 0, now: now))
        XCTAssertTrue(ScrollFriction.startsCheckIns(paused: false, measuresClosing: true, wasScrolling: false))
        XCTAssertFalse(ScrollFriction.startsCheckIns(paused: true, measuresClosing: true, wasScrolling: false))
        XCTAssertFalse(ScrollFriction.startsCheckIns(paused: false, measuresClosing: true, wasScrolling: true))
        XCTAssertTrue(ScrollFriction.continuesCheckIns(open: true, stillScrolling: true))
        XCTAssertFalse(ScrollFriction.continuesCheckIns(open: false, stillScrolling: true))
    }
}
