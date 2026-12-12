import XCTest
@testable import ProductiumCore

final class SleepMarkersTests: XCTestCase {
    func testFirstPickupOnlyFromScreenshots() {
        let shot = ScreenDay(day: Fx.mon(12), distractingMinutes: 0, source: "screenshot", firstPickup: 402)
        let measured = ScreenDay(day: Fx.mon(12, plusDays: 1), distractingMinutes: 0, source: "measured", firstPickup: 300)
        let out = SleepMarkers.firstPickups([shot, measured], calendar: Fx.cal)
        XCTAssertEqual(out, [Fx.cal.startOfDay(for: Fx.mon(0)): Fx.mon(6, 42)])
    }

    func testChargingTakesTheLastPlugFrom6pmTo3am() {
        let plugs = [Fx.mon(17, plusDays: -1), Fx.mon(21, plusDays: -1), Fx.mon(23, 30, plusDays: -1), Fx.mon(4)]
        let out = SleepMarkers.charging(plugs, days: [Fx.mon(12), Fx.mon(12, plusDays: 1)], calendar: Fx.cal)
        XCTAssertEqual(out, [Fx.cal.startOfDay(for: Fx.mon(0)): Fx.mon(23, 30, plusDays: -1)])
    }
}
