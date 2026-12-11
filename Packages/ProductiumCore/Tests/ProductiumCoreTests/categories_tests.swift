import XCTest
@testable import ProductiumCore

final class CategoriesTests: XCTestCase {
    func testAnErrandNeedsAnErrandKindNotJustAVerb() {
        func purpose(_ title: String, _ kind: TaskKind) -> TaskPurpose { TaskPurpose(WorkItem(title: title, kind: kind, due: Fx.mon(20))) }
        XCTAssertEqual(purpose("Book report", .essay), .project)
        XCTAssertEqual(purpose("Text analysis", .assignment), .study)
        XCTAssertEqual(purpose("Return of the Native reading", .reading), .study)
        XCTAssertEqual(purpose("Email Ms. Lee", .other), .errand)
        XCTAssertEqual(purpose("Laundry", .chore), .errand)
    }

    func testTaskWorkUnderAClassIsRefiled() {
        var tree = CategoryTree()
        let english = tree.add("English", under: CategoryTree.school)!.id
        var items = [WorkItem(title: "Hamlet", kind: .reading, due: Fx.mon(12, plusDays: 3)),
                     WorkItem(title: "Hamlet essay", kind: .essay, due: Fx.mon(12, plusDays: 3)),
                     WorkItem(title: "Ask Ms. Lee about the rubric", kind: .other, due: Fx.mon(12, plusDays: 1))]
        for i in items.indices { items[i].category = english }
        var es = [Entry(title: "Hamlet", start: Fx.mon(16), end: Fx.mon(17), category: english, taskId: items[0].id, source: .you),
                  Entry(title: "P3 English", start: Fx.mon(10), end: Fx.mon(11), category: english, repeats: .weekly([2]), source: .you),
                  Entry(title: "Hamlet essay", start: Fx.mon(18), end: Fx.mon(19), category: english, taskId: items[1].id, source: .you),
                  Entry(title: "Ask Ms. Lee", start: Fx.mon(12), end: Fx.mon(12, 5), category: english, taskId: items[2].id, source: .you)]
        XCTAssertEqual(tree.refileStudy(entries: &es, items: &items), 6)
        XCTAssertEqual(tree.pathText(es[0].category), "Work › Studying › English")
        XCTAssertEqual(es[1].category, english, "the class stays")
        XCTAssertEqual(tree.pathText(es[2].category), "Work › Projects", "v1.8: writing isn't studying")
        XCTAssertEqual(es[3].category, CategoryTree.essentials, "v1.8: asking a teacher is an errand")
    }

    func testOrderedListsParentsBeforeChildrenAndSiblingsByName() {
        var tree = CategoryTree()
        let english = tree.add("English", under: CategoryTree.school)!.id
        let art = tree.add("Art", under: CategoryTree.school)!.id
        let ids = tree.ordered().map(\.id)
        XCTAssertEqual(Set(ids), Set(tree.nodes.map(\.id)), "every node once")
        XCTAssertEqual(ids.count, tree.nodes.count)
        for n in tree.nodes { if let p = n.parentId { XCTAssertLessThan(ids.firstIndex(of: p)!, ids.firstIndex(of: n.id)!) } }
        XCTAssertLessThan(ids.firstIndex(of: art)!, ids.firstIndex(of: english)!)
    }
}

final class CategoryIdTests: XCTestCase {
    func testIdsAloneAgreeWithTheTreeForSeedRoots() {
        let tree = CategoryTree()
        XCTAssertTrue(CategoryTree.idIsUnder("travel.walk", CategoryTree.travel))
        XCTAssertTrue(CategoryTree.idIsUnder(CategoryTree.travel, CategoryTree.travel))
        XCTAssertFalse(CategoryTree.idIsUnder("travelling", CategoryTree.travel), "a prefix isn't a parent")
        XCTAssertEqual(CategoryTree.rootId(CategoryTree.scrolling), tree.path(CategoryTree.scrolling).first?.id)
        XCTAssertEqual(CategoryTree.rootId("work"), "work")
    }
}
