import XCTest
@testable import ProductiumCore

/// A 28-day fixture: Math (9:00–10:00) and English (10:00–11:00) every weekday from `Fx.timetable`'s week, one absence
/// (Wed 25 Nov, Math skipped), three Math days confirmed, Math homework Mon / Wed evenings, scrolling Tue / Thu nights.
final class QueryTests: XCTestCase {
    let cal = Fx.cal
    var tree = CategoryTree()
    var entries: [Entry] = []
    var math = "", english = ""
    /// Sunday 13 Dec 2026, evening: the 28 days are Mon 16 Nov … Sun 13 Dec.
    let now = Fx.mon(20, plusDays: 27)

    override func setUp() {
        math = tree.add("Math", under: CategoryTree.school)!.id
        english = tree.add("English", under: CategoryTree.school)!.id
        var m = Entry(title: "Math", start: Fx.mon(9), end: Fx.mon(10), category: math, repeats: .weekly([2, 3, 4, 5, 6]), source: .you)
        m.marks["2026-11-25"] = .skipped
        for d in ["2026-11-16", "2026-11-17", "2026-11-18"] { m.marks[d] = .confirmed }
        let e = Entry(title: "English", start: Fx.mon(10), end: Fx.mon(11), category: english, repeats: .weekly([2, 3, 4, 5, 6]), source: .you)
        entries = [m, e]
        for week in 0..<4 {
            for dow in [0, 2] {   // Monday, Wednesday
                entries.append(Entry(title: "Math homework", start: Fx.mon(19, plusDays: week * 7 + dow), end: Fx.mon(19, 45, plusDays: week * 7 + dow),
                                     category: CategoryTree.studying, filedByYou: true, topics: ["math"], source: .you))
            }
            for dow in [1, 3] {   // Tuesday, Thursday
                entries.append(Entry(title: "TikTok", start: Fx.mon(22, plusDays: week * 7 + dow), end: Fx.mon(22, 30, plusDays: week * 7 + dow),
                                     category: CategoryTree.scrolling, filedByYou: true, topics: ["tiktok"], source: .you))
            }
        }
    }

    func run(_ q: TimeQuery) -> QueryResult {
        TimeQueryEngine.run(q, entries: entries, tree: tree, now: now, calendar: cal)
    }

    func testMathClassOnly() {
        let r = run(TimeQuery(id: "q1", range: .init(last: "28d"), filter: .init(categories: ["School › Math"])))
        XCTAssertEqual(r.total, 19 * 60, "20 weekdays, one absence")
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(r.coverage.days, 28)
        XCTAssertEqual(r.coverage.daysWithData, 19)
        XCTAssertEqual(QueryText.fill("{q1.total}", [r]), "19 hr")
    }

    func testAllMathAddsHomeworkToTheClass() {
        let r = run(TimeQuery(id: "q1", range: .init(last: "28d"), filter: .init(topics: ["math"]), groupBy: "category2"))
        XCTAssertEqual(r.total, 19 * 60 + 8 * 45)
        XCTAssertEqual(r.rows.first { $0.key == math }?.value, 19 * 60)
        XCTAssertEqual(r.rows.first { $0.key == CategoryTree.studying }?.value, 8 * 45)
    }

    func testByHourPutsMathInTheNineOClockHour() {
        let r = run(TimeQuery(id: "q1", range: .init(last: "28d"), filter: .init(categories: [math]), groupBy: "hour"))
        XCTAssertEqual(r.rows.count, 1)
        XCTAssertEqual(r.rows.first?.value, 19 * 60)
        let evening = run(TimeQuery(id: "q2", range: .init(last: "28d"), filter: .init(groups: ["unproductive"]), groupBy: "hour"))
        XCTAssertEqual(evening.total, 8 * 30, "scrolling, 22:00–22:30 eight times")
        XCTAssertEqual(evening.rows.map(\.value), [240])
    }

    func testWeekdaysFilter() {
        let mondays = run(TimeQuery(id: "q1", range: .init(last: "28d"), filter: .init(categories: [math], weekdays: [2])))
        XCTAssertEqual(mondays.total, 4 * 60)
        let wednesdays = run(TimeQuery(id: "q2", range: .init(last: "28d"), filter: .init(categories: [math], weekdays: [4])))
        XCTAssertEqual(wednesdays.total, 3 * 60, "one Wednesday was an absence")
    }

    func testConfirmedOnlyLeavesOutAssumedClasses() {
        let r = run(TimeQuery(id: "q1", range: .init(last: "28d"), filter: .init(categories: [math], confirmedOnly: true)))
        XCTAssertEqual(r.total, 3 * 60)
        let all = run(TimeQuery(id: "q2", range: .init(last: "28d"), filter: .init(categories: [math])))
        XCTAssertEqual(all.coverage.assumedMinutes, 16 * 60, "the other 16 classes are assumed")
    }

    func testComparePreviousPeriod() {
        let r = run(TimeQuery(id: "q1", range: .init(last: "14d"), filter: .init(categories: [math]), compare: "previous"))
        XCTAssertEqual(r.total, 10 * 60)
        XCTAssertEqual(r.previousTotal, 9 * 60, "the earlier fortnight has the absence")
        XCTAssertEqual(QueryText.fill("{q1.previous}", [r]), "9 hr")
    }

    func testCountAndAveragePerDay() {
        let count = run(TimeQuery(id: "q1", range: .init(last: "28d"), filter: .init(titles: ["homework"]), measure: "count"))
        XCTAssertEqual(count.total, 8)
        let avg = run(TimeQuery(id: "q2", range: .init(last: "28d"), filter: .init(categories: [math]), measure: "avgPerDay"))
        XCTAssertEqual(avg.total, Double(19 * 60) / 28, accuracy: 0.01)
        XCTAssertEqual(QueryText.fill("{q2.avgPerDay}", [avg]), "41 min", "divided once, not twice")
        XCTAssertEqual(QueryText.fill("{q1.avgPerDay}", [count]), "\(minutesLabel(Int((Double(8 * 45) / 28).rounded())))",
                       "minutes a day whatever the measure")
    }

    func testLastEndAfterMidnightIsTheNextMorning() {
        entries.append(Entry(title: "Party", start: Fx.mon(22, plusDays: 26), end: Fx.mon(1, 30, plusDays: 27), category: CategoryTree.free,
                             filedByYou: true, source: .you))
        let r = run(TimeQuery(id: "q", range: .init(last: "7d"), filter: .init(titles: ["party"]), measure: "lastEnd"))
        XCTAssertEqual(r.total, 25 * 60 + 30)
        XCTAssertEqual(QueryText.fill("{q.total}", [r]), "1:30")
        let f = run(TimeQuery(id: "q", range: .init(last: "7d"), filter: .init(titles: ["party"]), measure: "firstStart"))
        XCTAssertEqual(f.total, 22 * 60)
    }
}

final class QueryFillTests: XCTestCase {
    func result(_ id: String, total: Double, previous: Double? = nil, rows: [QueryResult.Row] = []) -> QueryResult {
        QueryResult(id: id, range: DateInterval(start: Fx.mon(0), duration: 7 * 86400), measure: "minutes", chart: "bar", rows: rows,
                    total: total, minutes: total, previousTotal: previous,
                    coverage: .init(days: 7, daysWithData: 5, assumedMinutes: 0, untrackedMinutes: 0), problems: [])
    }

    func testEveryPlaceholderIsFilledAndOthersAreLeft() {
        let rows = [QueryResult.Row(key: "math", label: "Math", value: 120), QueryResult.Row(key: "art", label: "Art", value: 30)]
        let r = result("q1", total: 150, previous: 180, rows: rows)
        XCTAssertEqual(QueryText.fill("{q1.total} ({q1.change} from {q1.previous}); top {q1.top}; {q1.rows}; {q1.days}", [r]),
                       "2 hr 30 min (−30 min from 3 hr); top Math (2 hr); Math 2 hr, Art 30 min; 5 of 7 days")
        XCTAssertEqual(QueryText.fill("{q1.change} {q2.total}", [result("q1", total: 60)]), "{q1.change} {q2.total}",
                       "no previous period, no change; an unknown query stays as written")
        XCTAssertEqual(QueryText.fill("{q1.top}", [result("q1", total: 0)]), "nothing")
    }

    func testCategoryPathsResolveLikeTheTree() {
        var tree = CategoryTree()
        let math = tree.add("Math", under: CategoryTree.school)!.id
        XCTAssertEqual(TimeQueryEngine.categoryId("School › Math", tree), math)
        XCTAssertEqual(TimeQueryEngine.categoryId("school/math", tree), math)
        XCTAssertEqual(TimeQueryEngine.categoryId("Math", tree), math)
        XCTAssertNil(TimeQueryEngine.categoryId("Work › Math", tree))
    }
}
