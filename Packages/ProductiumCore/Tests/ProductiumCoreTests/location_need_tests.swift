import XCTest
@testable import ProductiumCore

final class LocationNeedTests: XCTestCase {
    let cal = Fx.cal
    static let home = SavedPlace(id: "home", name: "Home", latitude: 49.2800, longitude: -123.1200)
    static let school = SavedPlace(id: "school", name: "School", latitude: 49.2600, longitude: -123.1000)

    func state(at place: SavedPlace? = nil, since: Date = Fx.mon(0), left: Date? = nil, entries: [Entry] = Fx.timetable,
               leaveBy: Date? = nil) -> AppState {
        var s = AppState()
        s.places = [Self.home, Self.school]
        s.entries = entries
        if let p = place {
            s.trace.visits = [PlaceVisit(latitude: p.latitude, longitude: p.longitude, arrival: since, departure: left)]
        }
        s.plan.wakePlans = [WakePlan(day: Fx.day(0), wake: Fx.mon(7), leaveBy: leaveBy, firstCommitment: Fx.mon(8, 30), reason: "")]
        return s
    }

    func need(_ s: AppState, _ now: Date) -> LocationNeed { LocationNeed.decide(s, now: now, calendar: cal) }

    func testFreeRunningOvernightAtHomePauses() {
        var s = state(at: Self.home, since: Fx.mon(18, plusDays: -1))
        s.entries.append(Fx.told("Free", Fx.mon(21, plusDays: -1), nil))
        let n = need(s, Fx.mon(1))
        XCTAssertFalse(n.continuous)
        XCTAssertEqual(n.reason, "asleep")
    }

    func testTravellingRunsEvenAtNight() {
        var s = state()
        s.entries.append(Fx.told("Drive home", Fx.mon(0, 30), nil, CategoryTree.travel))
        XCTAssertTrue(need(s, Fx.mon(1)).continuous)
    }

    func testAtSchoolPausesUntilNearDismissal() {
        let s = state(at: Self.school, since: Fx.mon(8, 20))
        XCTAssertEqual(need(s, Fx.mon(11)).reason, "at school")
        XCTAssertFalse(need(s, Fx.mon(14, 45)).continuous)
        let near = need(s, Fx.mon(14, 55))
        XCTAssertTrue(near.continuous)
        XCTAssertEqual(near.until, Fx.mon(15, 30))
    }

    func testAtHomeWaitsForTheLeaveBy() {
        let s = state(at: Self.home, since: Fx.mon(18, plusDays: -1), leaveBy: Fx.mon(8, 5))
        XCTAssertEqual(need(s, Fx.mon(7, 30)).reason, "at home")
        XCTAssertTrue(need(s, Fx.mon(7, 55)).continuous)
        XCTAssertEqual(need(s, Fx.mon(16, 30)).reason, "at home")
    }

    func testPlannedTripStartsGPSShortlyBefore() {
        var s = state(at: Self.home, since: Fx.mon(15, 30))
        s.entries.append(Entry(title: "Bus to the dentist", start: Fx.mon(17), end: Fx.mon(17, 30), category: CategoryTree.travel, source: .you))
        XCTAssertFalse(need(s, Fx.mon(16, 30)).continuous)
        XCTAssertTrue(need(s, Fx.mon(16, 50)).continuous)
        XCTAssertFalse(need(s, Fx.mon(17, 40)).continuous)
    }

    func testLeavingAPlaceWakesItUp() {
        let s = state(at: Self.home, since: Fx.mon(15, 30), left: Fx.mon(16))
        XCTAssertTrue(need(s, Fx.mon(16, 5)).continuous)
        XCTAssertEqual(need(s, Fx.mon(16, 5)).until, Fx.mon(16, 20))
        XCTAssertEqual(need(s, Fx.mon(16, 25)).reason, "nothing planned")
    }

    func testRunningEntryLooksForItsPlaceOnlyAwayFromKnownOnes() {
        var s = state(at: SavedPlace(id: "x", name: "Field", latitude: 49.3, longitude: -123.2), since: Fx.mon(16))
        s.entries.append(Fx.told("Soccer", Fx.mon(16), nil, CategoryTree.extracurricular))
        XCTAssertEqual(need(s, Fx.mon(16, 10)).reason, "finding where")
        s.placeBook.cluster([PlaceVisit(latitude: 49.3, longitude: -123.2, arrival: Fx.mon(16, plusDays: -7),
                                        departure: Fx.mon(18, plusDays: -7))], now: Fx.mon(16))
        XCTAssertEqual(need(s, Fx.mon(16, 10)).reason, "at a known place")
    }

    func testSessionCapsAWindowAndHonoursUntil() {
        var session = LocationSession()
        let need = LocationNeed(mode: .continuous, reason: "trip", key: "trip.1", until: Fx.mon(18))
        XCTAssertTrue(session.allows(need, now: Fx.mon(16)))
        XCTAssertFalse(session.allows(LocationNeed(mode: .significant, reason: "at home", key: "at home"), now: Fx.mon(16, 10)))
        XCTAssertTrue(session.allows(need, now: Fx.mon(16, 20)), "a resumed window keeps its first start")
        XCTAssertFalse(session.allows(need, now: Fx.mon(16, 50)), "45 minutes is the cap")
        XCTAssertNil(session.key)
        var other = LocationSession()
        XCTAssertFalse(other.allows(need, now: Fx.mon(18)))
    }
}
