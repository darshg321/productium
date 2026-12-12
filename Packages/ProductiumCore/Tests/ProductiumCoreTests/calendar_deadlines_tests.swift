import XCTest
@testable import ProductiumCore

final class CalendarDeadlinesTests: XCTestCase {
    func candidate(_ day: Int, due: Date) -> WorkItem {
        let key = CalendarDeadlines.key(eventId: "EV1", start: Fx.mon(9, plusDays: day), calendar: Fx.cal)
        var c = WorkItem(title: "Bio quiz", kind: .quiz, due: due, source: .calendar, externalId: key)
        c.deadline = TaskDeadline(date: due, timeZone: Fx.cal.timeZone, sourceKey: key)
        return c
    }

    func testEachOccurrenceIsItsOwnTaskAndAMovedDueStays() {
        var items: [WorkItem] = []
        items += CalendarDeadlines.merge([candidate(0, due: Fx.mon(9)), candidate(7, due: Fx.mon(9, plusDays: 7))], into: &items, dismissed: [])
        XCTAssertEqual(items.count, 2, "a weekly quiz is two tasks, not one")
        XCTAssertTrue(CalendarDeadlines.merge([candidate(0, due: Fx.mon(10))], into: &items, dismissed: []).isEmpty)
        XCTAssertEqual(items[0].due, Fx.mon(10), "the calendar moved it")
        items[0].due = Fx.mon(12)
        _ = CalendarDeadlines.merge([candidate(0, due: Fx.mon(11))], into: &items, dismissed: [])
        XCTAssertEqual(items[0].due, Fx.mon(12), "you moved it: the calendar doesn't move it back")
        items[1].isDone = true
        _ = CalendarDeadlines.merge([candidate(7, due: Fx.mon(11, plusDays: 7))], into: &items, dismissed: [])
        XCTAssertEqual(items[1].due, Fx.mon(9, plusDays: 7), "a done task isn't rewritten")
    }

    func testADeletedImportStaysDeleted() {
        var items: [WorkItem] = []
        let c = candidate(0, due: Fx.mon(9))
        XCTAssertTrue(CalendarDeadlines.merge([c], into: &items, dismissed: [c.externalId!]).isEmpty)
    }
}
