import XCTest
@testable import ProductiumCore

/// v1.2 E2–E5: places from visits, names from entries, a renamed place keeps its visits, entries get their place.
final class PlaceBookTests: XCTestCase {
    let gym = (49.2606, -123.2460)
    let home = (49.2500, -123.1000)

    func visit(_ p: (Double, Double), _ d: Int, _ h: Int, _ h2: Int, jitter: Double = 0) -> PlaceVisit {
        PlaceVisit(latitude: p.0 + jitter, longitude: p.1, arrival: Fx.mon(h, plusDays: d), departure: Fx.mon(h2, plusDays: d))
    }

    func testClustersNamingAndRenameKeepsVisits() {
        var book = PlaceBook()
        let visits = (0..<6).map { visit(gym, -$0, 16, 18, jitter: Double($0) * 0.0003) } + [visit(home, 0, 19, 23)]
            + [PlaceVisit(latitude: 49.3, longitude: -123.2, arrival: Fx.mon(12), departure: Fx.mon(12, 5))]
        let made = book.cluster(visits, now: Fx.mon(23))
        XCTAssertEqual(made.count, 2, "the gym (6 visits within 150 m) and home; 5 minutes isn't a place")
        var entries = (0..<6).map { d in
            Entry(title: "Volleyball", start: Fx.mon(16, 5, plusDays: -d), end: Fx.mon(17, 50, plusDays: -d),
                  category: CategoryTree.extracurricular, source: .you)
        }
        XCTAssertEqual(EntryBuilder.places(&entries, visits: visits, book: book, since: Fx.mon(0, plusDays: -10), now: Fx.mon(23)), 6)
        let gymId = book.place(for: visits[0])!.id
        XCTAssertTrue(entries.allSatisfy { $0.placeId == gymId })
        XCTAssertEqual(book.suggestedName(gymId, entries: entries, tree: CategoryTree())?.count, 6)
        XCTAssertEqual(book.nameFromEntries(entries, tree: CategoryTree()), [gymId])
        XCTAssertEqual(book.places.first { $0.id == gymId }?.name, "Extracurricular")
        book.name(gymId, "Gym")
        XCTAssertEqual(book.place(for: visits[3])?.title, "Gym", "a renamed place keeps its visits")
        XCTAssertEqual(book.nameFromEntries(entries, tree: CategoryTree()), [], "your name is never replaced")
        let rows = Where.rows(visits: visits, book: book, entries: entries, range: DateInterval(start: Fx.mon(0, plusDays: -7), end: Fx.mon(23, 59)),
                              now: Fx.mon(23, 59))
        XCTAssertEqual(rows.first?.name, "Gym")
        XCTAssertEqual(rows.first?.minutes, 6 * 120)
        XCTAssertEqual(rows.first?.top.first?.0, CategoryTree.extracurricular)
        XCTAssertTrue(Where.csv(LocationTrace(), book: book).hasPrefix("arrival,departure"))
    }

    func testMergeAndForget() {
        var book = PlaceBook()
        book.cluster([visit(gym, 0, 16, 18)], now: Fx.mon(18))
        let a = book.places[0].id
        let b = Place(latitude: gym.0 + 0.01, longitude: gym.1, createdAt: Fx.mon(18))
        book.places.append(b)
        var es = [Entry(title: "x", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.other, placeId: b.id, source: .you)]
        book.merge(a, b.id, entries: &es)
        XCTAssertEqual(es[0].placeId, a)
        XCTAssertEqual(book.places.count, 1)
        book.forget(a, entries: &es)
        XCTAssertNil(es[0].placeId)
        XCTAssertTrue(book.places.isEmpty)
    }

    func testSameNamedPlacesNearbyMergeIntoYours() {
        var book = PlaceBook()
        var mall = Place(name: "Erin Mills Town Centre", latitude: gym.0, longitude: gym.1, named: .map, createdAt: Fx.mon(8))
        mall.visits = 4
        var yours = Place(name: "erin mills town centre", latitude: gym.0 + 0.002, longitude: gym.1, named: .you, createdAt: Fx.mon(9))
        yours.visits = 2
        let far = Place(name: "Erin Mills Town Centre", latitude: gym.0 + 0.1, longitude: gym.1, named: .map, createdAt: Fx.mon(9))
        let unnamed = [Place(latitude: home.0, longitude: home.1, createdAt: Fx.mon(8)), Place(latitude: home.0, longitude: home.1 + 0.001, createdAt: Fx.mon(8))]
        book.places = [mall, yours, far] + unnamed
        var es = [Entry(title: "Shopping", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.other, placeId: mall.id, source: .you)]
        XCTAssertEqual(book.mergeSameNames(entries: &es), [mall.id])
        XCTAssertEqual(es[0].placeId, yours.id, "the one you named keeps its id")
        XCTAssertEqual(book.places.first { $0.id == yours.id }?.visits, 6)
        XCTAssertEqual(book.places.count, 4, "11 km away and unnamed places stay apart")
        XCTAssertEqual(book.mergeSameNames(entries: &es), [])
    }

    func testTraceKeepsOnePointPerFiveMinutesAnd180Days() {
        var t = LocationTrace()
        XCTAssertTrue(t.add(TracePoint(at: Fx.mon(8), latitude: 1, longitude: 1, accuracy: 20)))
        XCTAssertFalse(t.add(TracePoint(at: Fx.mon(8, 3), latitude: 1, longitude: 1, accuracy: 20)))
        XCTAssertTrue(t.add(TracePoint(at: Fx.mon(8, 6), latitude: 1, longitude: 1, accuracy: 20)))
        t.add(PlaceVisit(latitude: 1, longitude: 1, arrival: Fx.mon(9)))
        t.add(PlaceVisit(latitude: 1, longitude: 1, arrival: Fx.mon(9), departure: Fx.mon(10)))
        XCTAssertEqual(t.visits.count, 1)
        XCTAssertEqual(t.visits[0].departure, Fx.mon(10))
        t.prune(now: Fx.mon(9, plusDays: 181))
        XCTAssertTrue(t.points.isEmpty && t.visits.isEmpty)
    }

    func testAnInvalidFixDoesntSplitAStay() {
        var t = LocationTrace()
        for m in stride(from: 0, through: 40, by: 10) {
            t.points.append(TracePoint(at: Fx.mon(15, m), latitude: 43.7, longitude: -79.4, accuracy: m == 20 ? -1 : 20))
        }
        t.points[2] = TracePoint(at: Fx.mon(15, 20), latitude: 44.9, longitude: -79.4, accuracy: -1)
        XCTAssertEqual(t.stays(since: Fx.mon(0)).count, 1)
    }
}

final class NeighborhoodTests: XCTestCase {
    func testDoingBFirstOnlyChangesBsSessions() {
        let a = WorkItem(title: "A", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 240)
        let b = WorkItem(title: "B", kind: .assignment, due: Fx.mon(23, plusDays: 3), estimateMinutes: 120)
        let before = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [a, b]))
        var input = Fx.input(now: Fx.mon(17), items: [a, b])
        input.entries.append(Entry(title: "B", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying,
                                   taskId: b.id, source: .you, createdAt: Fx.mon(17)))
        input.previous = before.blocks.filter { $0.isStudy && $0.start >= input.now }
        let after = Planner.plan(input)
        func starts(_ p: Plan, _ id: UUID) -> [Date] { p.study(for: id).filter { $0.start >= input.now }.map(\.start) }
        XCTAssertEqual(starts(after, a.id), starts(before, a.id))
        XCTAssertEqual(after.minutes(for: b.id), 60)
        XCTAssertTrue(Set(starts(after, b.id)).isSubset(of: starts(before, b.id)))
        XCTAssertFalse(starts(after, b.id).contains(starts(before, b.id).min()!), "the nearest B session is the one freed")
        XCTAssertLessThan(PlanChange.moved(from: before, to: after, now: input.now),
                          PlanChange.moved(from: before, to: Planner.plan({ var i = input; i.previous = []; return i }()), now: input.now))
    }

    func testANewUrgentTaskIsntCrowdedOutByTheOldPlan() {
        let a = WorkItem(title: "A", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 600)
        let before = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [a]))
        let urgent = WorkItem(title: "Urgent", kind: .assignment, due: Fx.mon(22), estimateMinutes: 120, importance: 5)
        var input = Fx.input(now: Fx.mon(15, 30), items: [a, urgent])
        input.previous = before.blocks.filter(\.isStudy)
        let fresh = Planner.plan({ var i = input; i.previous = []; return i }())
        XCTAssertLessThanOrEqual(Planner.squeeze(Planner.plan(input)), Planner.squeeze(fresh))
    }
}
