import XCTest
@testable import ProductiumCore

final class GroupActivityTests: XCTestCase {
    let cal = Fx.cal

    func testGroupActivitySharesOnlyTodayAndRedactsImportedTitlesAndMetadata() throws {
        var state = AppState()
        state.entries = [
            Entry(title: "Yesterday", start: Fx.mon(17, plusDays: -1), end: Fx.mon(18, plusDays: -1),
                  category: CategoryTree.work, source: .you),
            Entry(title: "Private calendar title", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.work,
                  note: "Private note", source: .calendar),
            Entry(title: "Drawing", start: Fx.mon(11), end: nil, category: CategoryTree.work,
                  topics: ["Private topic"], placeId: UUID(), taskId: UUID(), source: .you),
            Entry(title: "Dinner", start: Fx.mon(18), end: Fx.mon(19), category: CategoryTree.meals, source: .plan),
        ]
        let activity = GroupActivity.make(state: state, now: Fx.mon(12), calendar: cal)
        XCTAssertEqual(activity.current?.title, "Drawing")
        XCTAssertNil(activity.current?.end)
        XCTAssertEqual(activity.last?.title, state.categories.node(CategoryTree.work)?.name)
        XCTAssertEqual(activity.schedule.map(\.title), [try XCTUnwrap(activity.last?.title), "Dinner"])
        XCTAssertEqual(activity.planned?.map(\.title), [try XCTUnwrap(activity.last?.title), "Dinner"], "the calendar event and the plan")
        let payload = try JSONEncoder().encode(activity)
        let json = try XCTUnwrap(String(data: payload, encoding: .utf8))
        for value in ["Private", "Yesterday", "placeId", "taskId", "topics", "note"] { XCTAssertFalse(json.contains(value)) }
        XCTAssertEqual(try JSONDecoder().decode(GroupActivity.self, from: payload), activity)
    }
}
