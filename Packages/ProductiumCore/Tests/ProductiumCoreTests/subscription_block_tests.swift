import XCTest
@testable import ProductiumCore

final class SubscriptionBlockTests: XCTestCase {
    func testReadsBothISOForms() {
        XCTAssertEqual(SubscriptionBlock.date("2026-11-16T20:00:00Z"), Date(timeIntervalSince1970: 1_794_859_200))
        XCTAssertEqual(SubscriptionBlock.date("2026-11-16T20:00:00.500Z"), Date(timeIntervalSince1970: 1_794_859_200.5))
        XCTAssertNil(SubscriptionBlock.date("soon"))
    }

    func testTheLatestFutureResetOfAFullLimitOrABlockedEvent() {
        let now = Fx.mon(20)
        let later = now.addingTimeInterval(3600), latest = now.addingTimeInterval(7200)
        XCTAssertEqual(SubscriptionBlock.until(limits: [(100, later), (50, latest), (100, now.addingTimeInterval(-60))],
                                               eventStatus: nil, eventReset: nil, now: now), later)
        XCTAssertEqual(SubscriptionBlock.until(limits: [(100, later)], eventStatus: "Rejected",
                                               eventReset: latest.timeIntervalSince1970 * 1000, now: now), latest)
        XCTAssertNil(SubscriptionBlock.until(limits: [], eventStatus: "allowed", eventReset: latest.timeIntervalSince1970, now: now))
    }
}
