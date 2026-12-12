import XCTest
@testable import ProductiumCore

final class TimelineTests: XCTestCase {
    func testScreenshotMinutesOnlyMoveFromFreeTime() {
        let seg = Segment(start: Fx.mon(18), end: Fx.mon(19), category: .free, label: "Free", inferred: false)
        let t = TimelineBuilder.totals([seg], screen: ScreenDay(day: Fx.mon(0), distractingMinutes: 120))
        XCTAssertEqual(t[.free], 0)
        XCTAssertEqual(t[.screen], 60, "no more than the free time it came out of")
        XCTAssertEqual(t.values.reduce(0, +), 60)
    }
}
