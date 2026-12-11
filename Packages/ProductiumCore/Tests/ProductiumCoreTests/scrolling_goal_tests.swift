import XCTest
@testable import ProductiumCore

final class ScrollingGoalTests: XCTestCase {
    func testOnlyYourActiveLimitOnUnproductiveTimeCounts() {
        let tree = CategoryTree()
        let limit = Goal(title: "Scrolling", measure: .group(.unproductive), period: .day, target: 60, direction: .atMost, createdAt: Fx.mon(8))
        XCTAssertTrue(limit.limitsScrolling(tree: tree))
        var ai = limit
        ai.origin = .ai
        XCTAssertFalse(ai.limitsScrolling(tree: tree))
        var off = limit
        off.active = false
        XCTAssertFalse(off.limitsScrolling(tree: tree))
        var atLeast = limit
        atLeast.direction = .atLeast
        XCTAssertFalse(atLeast.limitsScrolling(tree: tree))
        let category = Goal(title: "Scrolling", measure: .category(CategoryTree.unproductive), period: .day, target: 60,
                            direction: .atMost, createdAt: Fx.mon(8))
        XCTAssertTrue(category.limitsScrolling(tree: tree))
        let study = Goal(title: "Study", measure: .category(CategoryTree.studying), period: .day, target: 60,
                         direction: .atMost, createdAt: Fx.mon(8))
        XCTAssertFalse(study.limitsScrolling(tree: tree))
    }
}
