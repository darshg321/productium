import XCTest
@testable import ProductiumCore

final class KnobsTests: XCTestCase {

    func testOneMinutesParser() {
        XCTAssertEqual(Knobs.minutes(in: "45"), 45)
        XCTAssertEqual(Knobs.minutes(in: "90 min"), 90)
        XCTAssertEqual(Knobs.minutes(in: "1.5 h"), 90)
        XCTAssertEqual(Knobs.minutes(in: "9"), 9)
        XCTAssertEqual(Knobs.minutes(in: "9", bareHours: true), 540)
        XCTAssertEqual(Knobs.minutes(in: "500", bareHours: true), 500)
        XCTAssertEqual(Knobs.minutes(in: "-3"), -3)
        XCTAssertNil(Knobs.minutes(in: "soon"))
    }

    func testSleepNeedHasOneSetter() {
        var s = Fx.state()
        guard case .changed(let line) = Knobs.set("sleep", "9", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.sleepNeedMinutes, 540)
        XCTAssertEqual(line, "Sleep need → 9 hr")
        guard case .changed = Knobs.set("sleepNeedMinutes", "8.5 h", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.sleepNeedMinutes, 510, "half hours aren't dropped")
        guard case .changed = Knobs.set("sleepFloorMinutes", "7", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.sleepFloorMinutes, 420)
        guard case .refused = Knobs.set("sleep", "10h", by: .reflection, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        guard case .refused = Knobs.set("sleep", "lots", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.sleepNeedMinutes, 510)
    }

    func testPlanSleepIsAKnob() {
        XCTAssertEqual(Registry.knob("planSleep")?.key, "planSleep")
        var s = Fx.state()
        guard case .changed = Knobs.set("planSleep", "off", by: .student, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.planSleep, false)
        guard case .refused = Knobs.set("planSleep", "on", by: .reflection, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.planSleep, false)
    }

    func testMinuteKnobsClampAndUnknownOnesAreRefused() {
        var s = Fx.state()
        guard case .changed = Knobs.set("windDownMinutes", "2 h", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.windDownMinutes, 90)
        guard case .changed = Knobs.set("dinner", "19:30", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        guard case .refused = Knobs.set("warpDrive", "on", by: .student, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        guard case .refused = Knobs.set("planner.maxBlockMinutes", "40", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else {
            return XCTFail("behaviour knobs are Productium's to tune, not the box's")
        }
    }

    func testRotationIsSetFromTheGivenDay() {
        var s = Fx.state()
        guard case .changed(let line) = Knobs.set("rotation", "tomorrow 2", by: .student, in: &s, now: Fx.mon(9), calendar: Fx.cal) else {
            return XCTFail()
        }
        XCTAssertEqual(line, "Tue 17 Nov is a Day 2")
    }

    func testDinnerIsOneSetting() {
        var d = AppState().dumpState
        guard case .changed = Knobs.set("dinner", "19:30", by: .student, in: &d, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(d.beliefs.minutes("routines.dinnerTime"), 19 * 60 + 30)
    }
}
