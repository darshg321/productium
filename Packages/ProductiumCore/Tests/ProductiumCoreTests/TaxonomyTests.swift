import XCTest
@testable import ProductiumCore

/// v1.2 C5–C6: duplicate leaves merge with their time; your nodes, filings and corrections are never undone; revert.
final class TaxonomyTests: XCTestCase {
    func fixture() -> (CategoryTree, [Entry], CategoryRules) {
        var tree = CategoryTree()
        let bball = tree.add("Bball", under: CategoryTree.extracurricular)!
        let basketball = tree.add("Basketball practice", under: CategoryTree.extracurricular)!
        let hoops = tree.add("Hoops", under: CategoryTree.free)!
        let mine = tree.add("Making App", under: CategoryTree.free, yours: true)!
        let gaming = tree.add("Gaming", under: CategoryTree.work)!
        var es: [Entry] = []
        for (i, c) in [bball.id, basketball.id, hoops.id, basketball.id, mine.id, gaming.id].enumerated() {
            es.append(Entry(title: tree.node(c)!.name, start: Fx.mon(16, plusDays: -i), end: Fx.mon(17, plusDays: -i), category: c,
                            source: .you, createdAt: Fx.mon(17, plusDays: -i)))
        }
        return (tree, es, CategoryRules())
    }

    func testDuplicatesMergeWithTheirTimeYoursUntouchedAndRevertRestores() {
        var (tree, es, rules) = fixture()
        let total = es.reduce(0) { $0 + $1.minutes() }
        let ops = [
            TaxonomyOp(op: "merge", id: "work.extracurricular.bball", into: "work.extracurricular.basketballpractice", reason: "same"),
            TaxonomyOp(op: "merge", id: "free.hoops", into: "work.extracurricular.basketballpractice", reason: "same"),
            TaxonomyOp(op: "rename", id: "work.extracurricular.basketballpractice", name: "Basketball", reason: "clearer"),
            TaxonomyOp(op: "move", id: "work.gaming", under: CategoryTree.free, reason: "not work"),
            TaxonomyOp(op: "merge", id: "free.makingapp", into: CategoryTree.free, reason: "x"),
            TaxonomyOp(op: "merge", id: CategoryTree.scrolling, into: CategoryTree.free, reason: "x"),
        ]
        let before = tree
        let (run, refused) = TaxonomyPass.apply(ops, tree: &tree, entries: &es, rules: &rules, now: Fx.mon(20))
        XCTAssertEqual(run?.lines.count, 4)
        XCTAssertEqual(refused.count, 2, "\(refused)")
        XCTAssertTrue(refused.contains("merge: Making App is yours"))
        XCTAssertTrue(refused.contains("merge: Scrolling is fixed"))
        XCTAssertEqual(tree.pathText("work.extracurricular.basketballpractice"), "Work › Extracurricular › Basketball")
        XCTAssertEqual(es.filter { $0.category == "work.extracurricular.basketballpractice" }.count, 4)
        XCTAssertEqual(es.reduce(0) { $0 + $1.minutes() }, total, "no time lost")
        XCTAssertEqual(tree.pathText("work.gaming"), "Free Time › Gaming")
        XCTAssertTrue(tree.nodes.count < before.nodes.count)
        TaxonomyPass.revert(run!, tree: &tree, entries: &es, rules: &rules)
        XCTAssertEqual(tree, before)
        XCTAssertEqual(es.filter { $0.category == "work.extracurricular.bball" }.count, 1)
    }

    func testFiledByYouAndCorrectionsAreNeverUndone() {
        var (tree, es, rules) = fixture()
        es[0].filedByYou = true
        rules.correct("Hoops", from: CategoryTree.free, to: "free.hoops", at: Fx.mon(9))
        let (run, refused) = TaxonomyPass.apply([
            TaxonomyOp(op: "merge", id: "work.extracurricular.bball", into: "work.extracurricular.basketballpractice", reason: "same"),
            TaxonomyOp(op: "merge", id: "free.hoops", into: "work.extracurricular.basketballpractice", reason: "same"),
        ], tree: &tree, entries: &es, rules: &rules, now: Fx.mon(20))
        XCTAssertNil(run)
        XCTAssertEqual(refused, ["merge: you filed time under Bball", "merge: a correction of yours points at Hoops"])
    }

    func testThePromptAsksForNoMoreOpsThanAreApplied() {
        XCTAssertTrue(TaxonomyPass.system().contains("at most \(TaxonomyPass.maxOps);"))
    }

    func testDueAtMostDailyAndWhenThinLeavesFill() {
        var (tree, es, _) = fixture()
        var log = TaxonomyLog()
        XCTAssertFalse(TaxonomyPass.due(tree: tree, entries: [], log: log, now: Fx.mon(20)))
        let leaf = tree.add("Chess", under: CategoryTree.free)!
        for i in 0..<10 {
            es.append(Entry(title: "Chess \(i)", start: Fx.mon(10), end: Fx.mon(10, 10), category: leaf.id,
                            source: .you, createdAt: Fx.mon(10)))
        }
        XCTAssertTrue(TaxonomyPass.due(tree: tree, entries: es, log: log, now: Fx.mon(20)))
        log.lastRun = Fx.mon(12)
        let before = es.filter { $0.createdAt <= Fx.mon(12) }
        XCTAssertFalse(TaxonomyPass.due(tree: tree, entries: before, log: log, now: Fx.mon(20)), "nothing new since the last run")
        XCTAssertTrue(TaxonomyPass.due(tree: tree, entries: es, log: log, now: Fx.mon(20)), "v1.7.6: one new title in a thin leaf")
        log.lastRun = Fx.mon(18)
        for i in 0..<3 {
            es.append(Entry(title: "Thing \(i)", start: Fx.mon(18, 30), end: Fx.mon(18, 40), category: CategoryTree.unlabelled,
                            source: .you, createdAt: Fx.mon(18, 40)))
        }
        XCTAssertFalse(TaxonomyPass.due(tree: tree, entries: es, log: log, now: Fx.mon(20)), "at most every 4 hours")
        XCTAssertTrue(TaxonomyPass.due(tree: tree, entries: es, log: log, now: Fx.mon(22, 30)))
        var daily = TaxonomyLog()
        daily.lastRun = Fx.mon(8)
        let filed = [Entry(title: "Essay", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.studying, source: .you, createdAt: Fx.mon(10))]
        XCTAssertFalse(TaxonomyPass.due(tree: tree, entries: filed, log: daily, now: Fx.mon(20)))
        XCTAssertTrue(TaxonomyPass.due(tree: tree, entries: filed, log: daily, now: Fx.mon(8, plusDays: 1).addingTimeInterval(60)),
                      "anything new: daily")
        let text = TaxonomyPass.request(tree: tree, entries: es, rules: CategoryRules(), now: Fx.mon(20), calendar: Fx.cal)
        XCTAssertTrue(text.contains("free.makingapp Making App [yours]"))
        XCTAssertTrue(text.contains("unproductive.scrolling Scrolling [fixed]"))
    }

    func testFileMovesOtherTitlesAndLearns() {
        var (tree, es, rules) = fixture()
        es.append(Entry(title: "Data review", start: Fx.mon(15), end: Fx.mon(16), category: CategoryTree.unlabelled, source: .you))
        let (run, refused) = TaxonomyPass.apply([TaxonomyOp(op: "file", into: CategoryTree.studying, name: "data review", reason: "study")],
                                                tree: &tree, entries: &es, rules: &rules, now: Fx.mon(20))
        XCTAssertTrue(refused.isEmpty, refused.description)
        XCTAssertEqual(es.last?.category, CategoryTree.studying)
        XCTAssertEqual(rules.category(for: "Data review", tree: tree), CategoryTree.studying)
        TaxonomyPass.revert(run!, tree: &tree, entries: &es, rules: &rules)
        XCTAssertEqual(es.last?.category, CategoryTree.unlabelled)
    }

    func testOnlyTheNewestRunRevertsAndKeepsWhatWasMadeSince() {
        var (tree, es, rules) = fixture()
        var log = TaxonomyLog()
        let (first, _) = TaxonomyPass.apply([TaxonomyOp(op: "merge", id: "work.extracurricular.bball",
                                                        into: "work.extracurricular.basketballpractice", reason: "same")],
                                           tree: &tree, entries: &es, rules: &rules, now: Fx.mon(20))
        log.runs.append(first!)
        XCTAssertEqual(first?.merged, ["work.extracurricular.bball": "work.extracurricular.basketballpractice"])
        let (second, _) = TaxonomyPass.apply([TaxonomyOp(op: "create", name: "Pottery", under: CategoryTree.free, reason: "new")],
                                            tree: &tree, entries: &es, rules: &rules, now: Fx.mon(21))
        log.runs.append(second!)
        XCTAssertEqual(log.revertible, second!.id)
        let mine = tree.add("Chess", under: CategoryTree.free, yours: true)!
        let pottery = Entry(title: "Pottery", start: Fx.mon(10), end: Fx.mon(11), category: "free.pottery", source: .you, createdAt: Fx.mon(8))
        es.append(pottery)
        let gone = TaxonomyPass.revert(second!, tree: &tree, entries: &es, rules: &rules)
        XCTAssertNil(tree.node("free.pottery"))
        XCTAssertNotNil(tree.node(mine.id), "made since the run")
        XCTAssertNil(tree.node("work.extracurricular.bball"), "the older run stays")
        XCTAssertEqual(gone, ["free.pottery": CategoryTree.free])
        XCTAssertEqual(es.last?.category, CategoryTree.free)
    }
}

final class TaxonomyRequestTests: XCTestCase {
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
