import XCTest
@testable import ProductiumCore

final class CalendarEntriesTests: XCTestCase {
    func testEventsGoWithTheirClassOrTaskAndATestIsntATwin() {
        var tree = CategoryTree()
        let data = tree.add("Data Management", under: CategoryTree.school)!.id
        let english = tree.add("English", under: CategoryTree.school)!.id
        let studyEnglish = tree.studyNode(for: english)
        let p4 = Entry(title: "P4 Data Management", start: Fx.mon(13, 30), end: Fx.mon(14, 45), category: data,
                       repeats: .weekly([2, 3, 4, 5, 6]), source: .you)
        var hamlet = WorkItem(title: "Prepare for Hamlet in-class write", kind: .essay, due: Fx.mon(12, plusDays: 4))
        hamlet.category = studyEnglish
        let classify = CalendarEntries.classifier(rules: CategoryRules(), tree: tree, entries: [p4], items: [hamlet])
        XCTAssertEqual(classify("Data Test"), data)
        XCTAssertEqual(classify("Hamlet Act 1-2 Analysis"), english)
        var es = [p4]
        CalendarEntries.merge([FixedEvent(id: "x", title: "Data Test", start: Fx.mon(13, 30), end: Fx.mon(14, 45), kind: .other)],
                              into: &es, window: DateInterval(start: Fx.mon(0), duration: 86400 * 7), now: Fx.mon(9), calendar: Fx.cal,
                              classify: classify)
        XCTAssertTrue(es.first { $0.source == .calendar }?.marks.isEmpty ?? false, "a test in its class isn't hidden")
    }
}
