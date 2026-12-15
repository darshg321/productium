import XCTest
@testable import ProductiumCore

final class TimeTextTests: XCTestCase {
    // These strings reach prompts, notifications and Inference questions: keep them exact.
    func testClock24() {
        XCTAssertEqual(TimeText.clock(Fx.mon(9, 5), Fx.cal), "9:05")
        XCTAssertEqual(TimeText.clock(Fx.mon(18, 30), Fx.cal), "18:30")
        XCTAssertEqual(TimeText.clock(Fx.mon(0, 0), Fx.cal), "0:00")
        XCTAssertEqual(TimeText.clock(minutes: 402), "6:42")
        XCTAssertEqual(TimeText.clock(minutes: 18 * 60 + 5), "18:05")
    }

    func testClock12() {
        XCTAssertEqual(TimeText.clock12(Fx.mon(21, 5), Fx.cal), "9:05 PM")
        XCTAssertEqual(TimeText.clock12(Fx.mon(0, 0), Fx.cal), "12:00 AM")
        XCTAssertEqual(TimeText.clock12(Fx.mon(12, 0), Fx.cal), "12:00 PM")
        XCTAssertEqual(TimeText.clock12(Fx.mon(21, 0), Fx.cal, compact: true), "9")
        XCTAssertEqual(TimeText.clock12(Fx.mon(21, 5), Fx.cal, compact: true), "9:05")
        XCTAssertEqual(TimeText.clock12(Fx.mon(0, 30), Fx.cal, compact: true), "12:30")
    }

    func testMinutesLabel() {
        XCTAssertEqual([0, 45, 60, 90, 125].map { minutesLabel($0) }, ["0 min", "45 min", "1 hr", "1 hr 30 min", "2 hr 5 min"])
        XCTAssertEqual([0, 45, 60, 90, 125].map { minutesLabel($0) }, ["0 min", "45 min", "1 hr", "1 hr 30 min", "2 hr 5 min"])
    }

    // One median everywhere: the upper of the two middle values for an even count (a real sample, not a mean).
    func testMedian() {
        XCTAssertNil([Int]().median)
        XCTAssertEqual([3, 1, 2].median, 2)
        XCTAssertEqual([4, 1, 3, 2].median, 3)
        XCTAssertEqual([2.5, 1.0].median, 2.5)
    }
}
