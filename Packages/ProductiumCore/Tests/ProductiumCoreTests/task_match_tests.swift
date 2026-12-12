import XCTest
@testable import ProductiumCore

final class TaskMatchTests: XCTestCase {
    let items = [WorkItem(title: "Read Frankenstein", kind: .reading, due: Fx.mon(23)),
                 WorkItem(title: "Practice English presentation", kind: .other, due: Fx.mon(23)),
                 WorkItem(title: "Study for Data test", kind: .test, due: Fx.mon(23)),
                 WorkItem(title: "Data Test", kind: .test, due: Fx.mon(23))]

    func testStemsTyposAndTheBestCoveredTask() {
        XCTAssertEqual(TaskMatch.task(for: "reading frankenstein", in: items)?.title, "Read Frankenstein")
        XCTAssertEqual(TaskMatch.task(for: "Practice englsih lresentation", in: items)?.title, "Practice English presentation")
        XCTAssertEqual(TaskMatch.task(for: "study for data test", in: items)?.title, "Study for Data test")
        XCTAssertEqual(TaskMatch.task(for: "data test", in: items)?.title, "Data Test")
        XCTAssertNil(TaskMatch.task(for: "reading", in: items), "a generic button doesn't take a task")
        XCTAssertNil(TaskMatch.task(for: "english homework", in: items))
    }

    func testAStartNamedExactlyLikeATaskStartsItAndALookAlikeOnlyAsks() {
        var s = BoxState(items: items)
        _ = BoxApplier.apply([BoxOp(.entry, .start, BoxFields(title: "practice english presentation"))],
                             to: &s, now: Fx.mon(23, 21), calendar: Fx.cal)
        XCTAssertEqual(TimeLog.running(s.entries)?.taskId, items[1].id)
        XCTAssertEqual(TimeLog.running(s.entries)?.title, "Practice English presentation")

        var t = BoxState(items: items)
        let r = BoxApplier.apply([BoxOp(.entry, .start, BoxFields(title: "Practice englsih lresentation", category: CategoryTree.extracurricular))],
                                 to: &t, now: Fx.mon(23, 21), calendar: Fx.cal)
        let running = TimeLog.running(t.entries)
        XCTAssertNil(running?.taskId, "a typo is never linked by itself")
        XCTAssertEqual(r.links.map(\.taskId), [items[1].id])
        XCTAssertEqual(r.links.first?.question, "Count toward Practice English presentation?")
        XCTAssertTrue(TaskLink.confirm(r.links[0], entries: &t.entries, items: items, tree: t.categories))
        XCTAssertEqual(TimeLog.running(t.entries)?.taskId, items[1].id)
        XCTAssertNil(TaskLink.suggestion(for: running!, items: items, declined: [running!.id]), "No is remembered")
    }

    func testEachCourseIsOneRowOfClassAndStudyHours() {
        var tree = CategoryTree()
        let m11 = tree.add("Math 11", under: CategoryTree.school)!, m12 = tree.add("Math 12", under: CategoryTree.school)!
        let study = tree.add("Math 12", under: CategoryTree.studying)!
        let entries = [
            Entry(title: "Math 11", start: Fx.mon(9), end: Fx.mon(10), category: m11.id, source: .calendar),
            Entry(title: "Math 12", start: Fx.mon(10), end: Fx.mon(11, 30), category: m12.id, source: .calendar),
            Fx.told("Problem set", study.id, 16, minutes: 45),
            Fx.told("Reading", CategoryTree.free, 18, minutes: 30),
        ]
        let slices = TimeLog.past(.plain(entries), in: Days.dayInterval(Fx.mon(12), Fx.cal), now: Fx.mon(20), calendar: Fx.cal)
        let rows = Courses.rows(slices, tree: tree)
        XCTAssertEqual(rows.map(\.name), ["Math 12", "Math 11"])
        XCTAssertEqual(rows.map(\.classMinutes), [90, 60])
        XCTAssertEqual(rows.map(\.studyMinutes), [45, 0])
        XCTAssertEqual(rows.first?.total, 135)
    }

    func testTwoWordingsOfOneNameAreOneCategoryAndOneTile() {
        var tree = CategoryTree()
        let ready = tree.node(CategoryTree.gettingReady)!
        XCTAssertEqual(tree.find("Get ready")?.id, ready.id)
        XCTAssertEqual(tree.add("Get ready", under: ready.parentId)?.id, ready.id, "no twin is made")
        tree.nodes.append(CategoryNode(id: "essentials.getready", name: "Get ready", parentId: ready.parentId, symbol: ready.symbol, colour: ready.colour, group: ready.group))
        XCTAssertEqual(tree.mergeTwins(), ["essentials.getready": ready.id])
        XCTAssertNil(tree.node("essentials.getready"))

        var courses = CategoryTree()
        let a = courses.add("Math 11", under: CategoryTree.school)!, b = courses.add("Math 12", under: CategoryTree.school)!
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertTrue(courses.mergeTwins().isEmpty, "two courses are never merged")

        var grid = QuickStarts()
        let one = QuickStart(title: "Get ready", category: ready.id, createdAt: Fx.mon(8))
        let two = QuickStart(title: "Shower", category: ready.id, createdAt: Fx.mon(8))
        grid.buttons = [one, two]
        grid.rename(two.id, to: "Getting ready", at: Fx.mon(9))
        XCTAssertEqual(grid.live.map(\.title), ["Get ready"], "renamed onto another row: merged, not a twin")
        XCTAssertEqual(grid.button(for: "shower")?.id, one.id)
    }
}
