import XCTest
@testable import ProductiumCore

final class DayAnchorsTests: XCTestCase {
    func plan(_ blocks: [PlannedBlock]) -> Plan {
        Plan(generatedAt: Fx.mon(7), blocks: blocks, warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
    }

    var evening: [PlannedBlock] {
        [PlannedBlock(kind: .windDown, start: Fx.mon(22), end: Fx.mon(22, 30), title: "Wind down"),
         PlannedBlock(kind: .sleep, start: Fx.mon(22, 30), end: Fx.mon(6, 30, plusDays: 1), title: "Sleep")]
    }

    func testClassesFreeTimeAndBed() {
        let day = plan([
            PlannedBlock(kind: .commitment, start: Fx.mon(13, 10), end: Fx.mon(14), title: "Chem"),
            PlannedBlock(kind: .commitment, start: Fx.mon(14, 5), end: Fx.mon(15), title: "Math"),
            PlannedBlock(kind: .commitment, start: Fx.mon(16), end: Fx.mon(17), title: "Soccer"),
            PlannedBlock(kind: .meal, start: Fx.mon(18), end: Fx.mon(18, 30), title: "Dinner"),
            PlannedBlock(kind: .work, start: Fx.mon(18, 40), end: Fx.mon(19, 40), title: "Essay", itemId: UUID()),
        ] + evening)
        XCTAssertEqual(DayAnchors.line(plan: day, now: Fx.mon(12), calendar: Fx.cal), "Chem 13:10 · Math 14:05 · free from 19:40 · bed 22:30",
                       "two classes at most, meals aren't fixed points")
        XCTAssertEqual(DayAnchors.line(plan: day, now: Fx.mon(20), calendar: Fx.cal), "free now · bed 22:30")
        XCTAssertEqual(DayAnchors.line(plan: day, now: Fx.mon(22, 10), calendar: Fx.cal), "bed 22:30", "wind-down isn't free time")
    }

    func testNoFreeStretchWhenWorkRunsToWindDown() {
        let day = plan([PlannedBlock(kind: .work, start: Fx.mon(20), end: Fx.mon(21, 50), title: "Essay", itemId: UUID())] + evening)
        XCTAssertEqual(DayAnchors.line(plan: day, now: Fx.mon(19), calendar: Fx.cal), "bed 22:30")
    }

    func testNothingLeft() {
        XCTAssertNil(DayAnchors.line(plan: .empty, now: Fx.mon(12), calendar: Fx.cal))
    }
}
