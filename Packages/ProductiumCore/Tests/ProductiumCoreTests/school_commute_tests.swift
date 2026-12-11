import XCTest
@testable import ProductiumCore

final class CommuteTests: XCTestCase {
    let cal = Fx.cal

    func testWalksBoundTheTripBothWays() {
        let walk = { (h: Int, m: Int, mins: Int) in
            MotionSpan(start: Fx.mon(h, m), end: Fx.mon(h, m).addingTimeInterval(Double(mins) * 60), kind: .walking, confidence: 2)
        }
        let motion = [walk(8, 0, 20), walk(12, 0, 6), walk(15, 10, 22), walk(15, 40, 3)]
        let w = SchoolCommute.walks(motion, day: Days.dayInterval(Fx.mon(12), cal), now: Fx.mon(17), schoolEnd: Fx.mon(15),
                                    leaving: { SchoolLeaveWindow().contains($0, calendar: self.cal) })
        XCTAssertEqual(w.toSchool?.start, Fx.mon(8))
        XCTAssertEqual(w.home?.start, Fx.mon(15, 10))
        var es: [Entry] = []
        SchoolCommute.record(from: w.home!.start, to: w.home!.end, towardSchool: false, entries: &es)
        XCTAssertEqual(es.first?.note, "From school")
    }

    func testTheUsualTripPicksTheWalkHome() {
        let walk = { (h: Int, m: Int, mins: Int) in
            MotionSpan(start: Fx.mon(h, m), end: Fx.mon(h, m).addingTimeInterval(Double(mins) * 60), kind: .walking, confidence: 2)
        }
        let motion = [walk(15, 5, 40), walk(15, 50, 18)]
        let walks = { (usual: ClosedRange<Int>?) in
            SchoolCommute.walks(motion, day: Days.dayInterval(Fx.mon(12), self.cal), now: Fx.mon(17), schoolEnd: Fx.mon(15),
                                leaving: { SchoolLeaveWindow().contains($0, calendar: self.cal) }, usual: (nil, usual))
        }
        XCTAssertEqual(walks(15...20).home?.start, Fx.mon(15, 50), "a 40-minute wander isn't the usual walk home")
        XCTAssertEqual(walks(nil).home?.start, Fx.mon(15, 5), "without a usual range, the longest")
    }

    func testATripHomeWithItsDirectionIsLearnedOutsideTheWindow() {
        var es = Fx.timetable
        for d in [1, 3] {
            es.append(Entry(title: "Commute", start: Fx.mon(15, 45, plusDays: d), end: Fx.mon(16, 3, plusDays: d),
                            category: CategoryTree.travel, note: "From school", source: .sensor, createdAt: Fx.mon(16, 3, plusDays: d)))
        }
        let r = Routine.fromLog(es, tree: CategoryTree(), now: Fx.mon(12, plusDays: 6), calendar: cal)
        XCTAssertEqual(r.first { $0.id == "from_school" }?.samples, [18, 18])
        XCTAssertEqual(r.first { $0.id == "to_school" }?.samples, [])
    }

    func testAWalkOwnsItsTimeWhenAnAppIsOpen() {
        let walk = Entry(title: "Commute", start: Fx.mon(15, 10), end: Fx.mon(15, 30), category: CategoryTree.travel, source: .sensor,
                         createdAt: Fx.mon(15, 30))
        let scroll = Entry(title: "Instagram", start: Fx.mon(15, 15), end: Fx.mon(15, 25), category: CategoryTree.scrolling, source: .sensor,
                           createdAt: Fx.mon(15, 40))
        let log = TimeLog.past(.plain([walk, scroll]), in: DateInterval(start: Fx.mon(15), end: Fx.mon(16)), now: Fx.mon(16), calendar: cal)
        XCTAssertFalse(log.contains { $0.entry?.entry.id == scroll.id })
        XCTAssertEqual(log.filter { $0.entry?.entry.id == walk.id }.reduce(0) { $0 + $1.minutes }, 20)
        let alone = TimeLog.past(.plain([scroll]), in: DateInterval(start: Fx.mon(15), end: Fx.mon(16)), now: Fx.mon(16), calendar: cal)
        XCTAssertTrue(alone.contains { $0.entry?.entry.id == scroll.id }, "phone use alone is still logged, no walk invented")
    }
}
