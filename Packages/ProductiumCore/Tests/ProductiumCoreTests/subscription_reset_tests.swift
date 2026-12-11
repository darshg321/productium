import XCTest
@testable import ProductiumCore

final class SubscriptionResetTests: XCTestCase {
    let cal = Fx.cal

    func testSubscriptionMessageUsesServerTimeZone() {
        let msg = "You've hit your 5-hour limit · resets 6pm (America/Toronto)"
        XCTAssertEqual(SubscriptionReset.fromMessage(msg, now: Fx.mon(14), timeZone: cal.timeZone), Fx.mon(15))
        XCTAssertEqual(SubscriptionReset.fromMessage(msg, now: Fx.mon(16), timeZone: cal.timeZone), Fx.mon(15, plusDays: 1))
        XCTAssertNil(SubscriptionReset.fromMessage("request limit: 30 per minute", now: Fx.mon(14), timeZone: cal.timeZone))
    }
}
