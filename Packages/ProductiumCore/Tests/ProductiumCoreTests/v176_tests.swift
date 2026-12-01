import XCTest
@testable import ProductiumCore

final class V176Tests: XCTestCase {
    func testOldAutomationsThatKeepRunningAreShownNextToNewOnes() {
        let now = Fx.mon(12)
        var x = SetupProblems.Input(now: now)
        x.oldAutomationSeen = now.addingTimeInterval(-60)
        x.categoryAutomationSeen = now.addingTimeInterval(-600)
        x.oldAutomationRuns = SetupProblems.oldRunsToFlag - 1
        XCTAssertFalse(SetupProblems.find(x).contains { $0.fix == .shortcutsGuide }, "a stray old run")
        x.oldAutomationRuns = 97
        x.oldAutomationNames = ["Opened an App", "Closed a Distracting App"]
        let card = SetupProblems.find(x).first { $0.fix == .shortcutsGuide }
        XCTAssertNotNil(card)
        XCTAssertTrue(card?.message.contains("Closed a Distracting App, Opened an App") ?? false)
    }
}

final class V176TaxonomyTests: XCTestCase {
    func testTheTidyPassTakesNamesForIdsAndSeesRecentTitles() {
        var tree = CategoryTree()
        var rules = CategoryRules()
        var es = [Entry(title: "Post Icey reel", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.work, source: .you,
                        createdAt: Fx.mon(17))]
        let reels = tree.add("Reels", under: CategoryTree.work)!
        let text = TaxonomyPass.request(tree: tree, entries: es, rules: rules, now: Fx.mon(18), calendar: Fx.cal)
        XCTAssertTrue(text.contains("\"Post Icey reel\" → Work"), text)
        let (run, refused) = TaxonomyPass.apply([TaxonomyOp(op: "file", into: "Work › Reels", name: "Post Icey reel", reason: "r")],
                                                tree: &tree, entries: &es, rules: &rules, now: Fx.mon(18))
        XCTAssertNotNil(run, refused.joined())
        XCTAssertEqual(es[0].category, reels.id)
    }
}
