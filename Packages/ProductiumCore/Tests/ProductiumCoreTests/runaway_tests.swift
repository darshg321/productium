import XCTest
@testable import ProductiumCore

final class RunawayTests: XCTestCase {
    func shower(_ day: Int) -> Entry { Fx.told("Shower", "essentials.shower", day: day, 21, minutes: 15) }

    func testAnEntryFarPastItsUsualLengthIsEndedThereAndAsked() throws {
        let running = Fx.told("Showering", Fx.mon(21), nil, "essentials.shower")
        var entries = [shower(-3), shower(-2), shower(-1), running]
        XCTAssertNil(Runaway.stop(&entries, visits: [], now: Fx.mon(21, 40)), "40 minutes isn't a runaway")
        let stop = try XCTUnwrap(Runaway.stop(&entries, visits: [], now: Fx.mon(2, plusDays: 2)))
        XCTAssertEqual(stop.stoppedAt, Fx.mon(21, 15))
        XCTAssertEqual(stop.options.map(\.why), ["usual length"])
        XCTAssertNil(TimeLog.running(entries))
        XCTAssertEqual(entries.last?.note, Runaway.note)
        Runaway.answer(stop, end: Fx.mon(21, 25), entries: &entries)
        XCTAssertEqual(entries.last?.end, Fx.mon(21, 25))
        XCTAssertNil(entries.last?.note)
    }

    func testANightOrLeavingEndsItEarlier() throws {
        let running = Fx.told("Homework", Fx.mon(17), nil, CategoryTree.studying)
        let night = Entry(title: "Sleep", start: Fx.mon(23), end: Fx.mon(7, plusDays: 1), category: CategoryTree.sleep, source: .health)
        let home = PlaceVisit(latitude: 49, longitude: -123, arrival: Fx.mon(15, 30), departure: Fx.mon(19))
        var entries = [running, night]
        let stop = try XCTUnwrap(Runaway.stop(&entries, visits: [home], now: Fx.mon(8, plusDays: 1)))
        XCTAssertEqual(stop.options.map(\.why), ["left", "fell asleep"])
        XCTAssertEqual(entries.first?.end, Fx.mon(19))
    }

    func testAnUnknownActivityRunsUntilTheCap() {
        var entries = [Fx.told("Hackathon", Fx.mon(9), nil, CategoryTree.work)]
        XCTAssertNil(Runaway.stop(&entries, visits: [], now: Fx.mon(20)))
        XCTAssertNotNil(Runaway.stop(&entries, visits: [], now: Fx.mon(22)))
    }
}
