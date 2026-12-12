import XCTest
@testable import ProductiumCore

final class QuickStartNamingTests: XCTestCase {
    let now = Fx.mon(18)

    func testTimeWordsAreNotButtonNames() {
        XCTAssertTrue(QuickParse.endsInTimeWord("Productium development since"))
        XCTAssertFalse(QuickParse.endsInTimeWord("Productium development"))
    }

    func testCategoryRulesLearnAndYourCorrectionsWin() {
        var rules = CategoryRules()
        let tree = CategoryTree()
        XCTAssertEqual(rules.category(for: "Bball", tree: tree), CategoryTree.unlabelled)
        rules.learn("Bball", CategoryTree.extracurricular, byYou: false, at: now)
        XCTAssertEqual(rules.category(for: "bball", tree: tree), CategoryTree.extracurricular)
        rules.correct("Shower", from: "essentials.shower", to: CategoryTree.free, at: now)
        XCTAssertEqual(rules.category(for: "Shower", tree: tree), CategoryTree.free, "your correction beats the fallback")
        rules.learn("Shower", "essentials.shower", byYou: false, at: now)
        XCTAssertEqual(rules.category(for: "Shower", tree: tree), CategoryTree.free, "and the box can't undo it")
        XCTAssertEqual(rules.corrections.count, 1)
        // Periods: a class name in the title is a topic; the task's subject is too.
        var t2 = tree
        let math = t2.add("Math", under: CategoryTree.school)!
        XCTAssertEqual(CategoryRules.topics(for: "P1 Math", category: math.id, tree: t2), ["math"])
        XCTAssertEqual(CategoryRules.topics(for: "math homework", category: CategoryTree.studying, tree: t2), ["math"])
        let bio = WorkItem(title: "Bio quiz", kind: .quiz, subject: "Biology", due: now, topics: ["cells"])
        XCTAssertEqual(CategoryRules.topics(for: "Bio quiz", category: CategoryTree.studying, task: bio, tree: t2), ["biology", "cells"])
        XCTAssertEqual(rules.category(for: "Bio quiz", task: bio, tree: t2), CategoryTree.studying)
    }
}
