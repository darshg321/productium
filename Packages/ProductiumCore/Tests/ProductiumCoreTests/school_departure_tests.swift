import XCTest
@testable import ProductiumCore

final class SchoolDepartureTests: XCTestCase {
    let home = SavedPlace(id: "home", name: "Home", latitude: 49.25, longitude: -123.1, radius: 120)

    func testTheLaterOfTheGeofenceExitAndTheLastVisitBeforeArriving() {
        let arrival = Fx.mon(8, 20)
        let visits = [PlaceVisit(latitude: 49.25, longitude: -123.1, arrival: Fx.mon(0, plusDays: -1), departure: Fx.mon(7, 55)),
                      PlaceVisit(latitude: 49.30, longitude: -123.1, arrival: Fx.mon(8), departure: Fx.mon(8, 10)),
                      PlaceVisit(latitude: 49.25, longitude: -123.1, arrival: Fx.mon(8, 30), departure: Fx.mon(9))]
        XCTAssertEqual(SchoolCommute.departure(from: home, visits: visits, geofenceExit: Fx.mon(7, 50), arrival: arrival), Fx.mon(7, 55))
        XCTAssertEqual(SchoolCommute.departure(from: home, visits: visits, geofenceExit: Fx.mon(8, 0), arrival: arrival), Fx.mon(8))
        XCTAssertEqual(SchoolCommute.departure(from: home, visits: [], geofenceExit: Fx.mon(8, 30), arrival: arrival), .distantPast)
        XCTAssertEqual(SchoolCommute.departure(from: nil, visits: visits, geofenceExit: nil, arrival: arrival), .distantPast)
    }
}
