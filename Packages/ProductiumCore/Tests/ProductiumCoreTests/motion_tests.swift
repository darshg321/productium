import XCTest
@testable import ProductiumCore

final class MotionTests: XCTestCase {
    let cal = Fx.cal

    func samples(_ list: [(Int, Int, MotionKind)]) -> [MotionSample] {
        list.map { MotionSample(at: Fx.mon($0.0, $0.1), kind: $0.2, confidence: 2) }
    }

    func testSpansPaintSegmentsAndTeachTheWalk() {
        let recs = samples([(7, 0, .stationary), (8, 2, .walking), (8, 9, .walking), (8, 16, .stationary),
                            (12, 0, .walking), (12, 3, .stationary), (15, 5, .automotive), (15, 27, .stationary)])
        let spans = MotionTimeline.spans(recs, until: Fx.mon(18))
        let walk = spans.first { $0.kind == .walking }!
        XCTAssertEqual(walk.start, Fx.mon(8, 2))
        XCTAssertEqual(walk.end, Fx.mon(8, 16), "records of the same kind merge")
        let home = Entry(title: "Home from school", start: Fx.mon(15), end: Fx.mon(15, 30), category: CategoryTree.travel,
                         topics: ["from_school"], source: .you, createdAt: Fx.mon(15, 30))
        let segs = TimelineBuilder.segments(DayInputs(day: Fx.mon(12), entries: Fx.schoolEntries + [home], routines: Routine.defaults,
                                                      health: nil, screen: nil, prefs: Preferences(), motion: spans),
                                            calendar: cal, now: Fx.mon(18))
        XCTAssertEqual(segs.first { $0.label == "Walk" }?.start, Fx.mon(8, 2))
        XCTAssertEqual(segs.first { $0.label == "Walk" }?.end, Fx.mon(8, 16))
        XCTAssertFalse(segs.contains { $0.label == "Walk" && $0.start == Fx.mon(12) }, "3 minutes isn't a walk")
        XCTAssertFalse(segs.contains { $0.label == "In a vehicle" }, "the check-in covers the ride home")
        XCTAssertTrue(segs.contains { $0.label == "Home from school" && !$0.inferred })
        XCTAssertFalse(segs.contains { $0.label == "To school" && $0.inferred && $0.start < Fx.mon(8, 16) && $0.end > Fx.mon(8, 2) },
                       "the walk beats the assumed routine")

    }

    func testOvernightStillnessIsFound() {
        let recs = [MotionSample(at: Fx.mon(0, 30), kind: .stationary, confidence: 2), MotionSample(at: Fx.mon(7, 20), kind: .walking, confidence: 2)]
        let spans = MotionTimeline.spans(recs, until: Fx.mon(8))
        XCTAssertEqual(MotionTimeline.overnightStill(spans, morningOf: Fx.mon(0), calendar: cal)?.minutes, 410)
    }
}
